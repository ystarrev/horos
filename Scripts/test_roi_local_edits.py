"""Read-only source checks and numerical references, not Swift/Metal execution."""

from math import cos, dist, pi, sin, sqrt
from pathlib import Path
import unittest

from test_roi_coupled_surface import fit, kernel
from test_roi_surface_relaxation import declaration

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "Horos/Sources/MetalViewer/MetalStudyROI.swift").read_text()
BUILDER = (ROOT / "Horos/Sources/MetalViewer/MetalStudyROIContourSeed.swift").read_text()


def influence(point, centers, radius):
    uncovered = 1
    for center in centers:
        uncovered *= 1 - kernel(dist(point, center), radius)
    return 1 - uncovered


def sparse_handles(points, maximum=12):
    if len(points) <= maximum:
        return points[:]
    selected = [points[0]]
    distances = [dist(p, points[0]) ** 2 for p in points]
    while len(selected) < maximum:
        index = max(range(len(points)), key=lambda i: distances[i])
        if distances[index] <= 0.25:
            break
        selected.append(points[index])
        distances = [min(value, dist(p, points[index]) ** 2)
                     for p, value in zip(points, distances)]
    return selected


def local_edit(anchors, baselines, normals, base, spacing=0.5):
    displacements = [dist(a, b) for a, b in zip(anchors, baselines)]
    centers = [a for a, d in zip(anchors, displacements) if d > 1e-6]
    support = max(8, spacing * 8, max(displacements) * 3 + spacing * 4)
    points, residuals = [], []
    for index, (anchor, normal) in enumerate(zip(anchors, normals)):
        separation = min((dist(anchor, other) for i, other in enumerate(anchors) if i != index), default=4)
        offset = max(min(spacing * 0.75, separation * 0.2), 0.02)
        for sign in (0, -1, 1):
            point = tuple(a + sign * offset * n for a, n in zip(anchor, normal))
            if influence(point, centers, support) == 0:
                continue
            points.append(point)
            residuals.append(sign * offset - base(point) if displacements[index] > 1e-6 else 0)
    weights = [influence(p, centers, support) for p in points]
    coefficients = fit(points, [r / w for r, w in zip(residuals, weights)], support)
    if coefficients is None:
        raise AssertionError("Reference fit failed")
    limit = max(abs(r) for r in residuals) * 1.25

    def correction(point):
        weight = influence(point, centers, support)
        if not weight:
            return 0
        value = sum(c * kernel(dist(point, p), support) for p, c in zip(points, coefficients)) * weight
        return min(max(value, -limit), limit)

    for point, residual in zip(points, residuals):
        if abs(correction(point) - residual) > 1e-5:
            raise AssertionError("Final weighted equations failed")
    return correction, points, support, limit


class LocalROIEditTests(unittest.TestCase):
    def test_dense_outline_is_not_discarded_when_handles_are_thinned(self):
        build = declaration("static func build(", BUILDER)
        self.assertIn("let polygons = ordered.map", declaration("private struct Profile", BUILDER))
        for text in ("let field = MetalStudyROIVoxelField",
                     "field.uniformlySampledBoundaryPoints(targetCount: 32)", "field: field, anchors: anchors"):
            self.assertIn(text, build)
        self.assertLess(build.index("let field = MetalStudyROIVoxelField"), build.index("field.uniformlySampledBoundaryPoints"))
        seed = declaration("init(contourSeed", SOURCE)
        self.assertIn("Array(repeating: .automatic", seed)
        self.assertIn("guard anchors.isEmpty", declaration("mutating func seedAutomaticBoundaryScaffoldIfNeeded(", SOURCE))

    def test_initial_metric_work_is_done_on_the_background_builder(self):
        build = declaration("static func build(", BUILDER)
        self.assertIn("precondition(!Thread.isMainThread)", BUILDER)
        self.assertIn("MetalStudyROI.prepareSurfaceMetric(for: field)", build)
        self.assertLess(build.index("prepareSurfaceMetric"), build.rindex("return .init"))

    def test_local_fit_preserves_stationary_values_and_limits_solve_work(self):
        rebuild = declaration("private mutating func rebuildKernelState()", SOURCE)
        self.assertIn("let localSupport = max(8, spacing * 8, maximumDisplacement * 3 + spacing * 4)", rebuild)
        self.assertIn("if voxelField != nil, !displaced", rebuild)
        self.assertIn("residuals.append(0)", rebuild)
        self.assertIn("influenceCenters: influenceCenters, influenceRadiusMM: localSupport", rebuild)
        model = declaration("private struct MetalStudyROISurfaceFit:", SOURCE)
        for text in ("count <= 384", "residual / weight", "value(at: points[row]) - residuals[row]",
                     "-maximumCorrectionMM", "guard weight > 0", "point.x >= minimum.x"):
            self.assertIn(text, model)
        self.assertNotIn("pow(", model)

    def test_invalid_edits_do_not_publish_or_create_undo_entries(self):
        for marker in ("func addAnchor(_ point: SIMD3<Double>, to", "func removeAnchor(at anchorIndex:"):
            action = declaration(marker, SOURCE)
            self.assertLess(action.index("guard edited.anchorSurfaceFitIsValid"), action.index("pushUndoState()"))
            self.assertLess(action.index("guard edited.anchorSurfaceFitIsValid"), action.index("] = edited"))
        move = declaration("func moveAnchor(at anchorIndex:", SOURCE)
        self.assertLess(move.index("guard edited.anchorSurfaceFitIsValid"), move.index("provisionalAnchorEditedROI = edited"))
        image = (ROOT / "Horos/Sources/MetalViewer/MetalImageView.swift").read_text()
        self.assertIn("The ROI has not been changed.", image)

    def test_exterior_scale_continues_the_crop_distance(self):
        scale = declaration("func scale(at point:", SOURCE)
        self.assertIn("let fraction = clipped -", scale)
        self.assertIn("+ 2 * simd_distance(c, clipped) * field.spacingMM", scale)
        # At a background crop face the metric is 0.5*scale. The old exterior
        # reset could create a new negative region just outside a positive face.
        face_scale, spacing, correction = 40, 0.5, -2.5
        for distance in (1e-8, 0.01, 0.5, 1):
            old = distance + spacing + correction
            new = 0.5 * (face_scale + 2 * distance) + correction
            self.assertLess(old, 0)
            self.assertGreater(new, 0)
        self.assertAlmostEqual(0.5 * (face_scale + 2e-8), face_scale / 2, places=6)

    def test_twelve_handles_cover_a_long_thin_outline_without_duplicates(self):
        points = [(80 * cos(2 * pi * i / 64), 6 * sin(2 * pi * i / 64), 0) for i in range(64)]
        handles = sparse_handles(points)
        self.assertEqual(len(handles), 12)
        self.assertEqual(len(set(handles)), 12)
        self.assertGreater(max(p[0] for p in handles), 79)
        self.assertLess(min(p[0] for p in handles), -79)
        self.assertLess(max(min(dist(p, h) for h in handles) for p in points), 15)
        self.assertEqual(len(sparse_handles(points[:8])), 8)

    def test_new_anchor_does_not_refit_unchanged_anisotropic_outline_slopes(self):
        base = lambda p: p[2] * (0.25 + 0.05 * cos(p[0]))
        stationary = [(float(i), 0, 0) for i in range(-60, 61, 3)]
        anchor, baseline = (0, 2, 2), (0, 2, 0)
        anchors = stationary + [anchor]
        correction, rows, radius, limit = local_edit(
            anchors, stationary + [baseline], [(0, 0, 1)] * len(anchors), base)
        self.assertLess(len(rows), 36)  # Not 126 equations for the complete ROI.
        self.assertAlmostEqual(base(anchor) + correction(anchor), 0, places=6)
        for point in stationary:
            for offset in (-0.375, 0, 0.375):
                p = (point[0], point[1], offset)
                self.assertAlmostEqual(correction(p), 0, places=6)
        self.assertLess(base((0, 2, 1.875)) + correction((0, 2, 1.875)), 0)
        self.assertGreater(base((0, 2, 2.125)) + correction((0, 2, 2.125)), 0)
        for x in range(-80, 81):
            for z in range(-10, 11):
                p = (x, 2, z)
                self.assertLessEqual(abs(correction(p)), limit)
                if dist(p, anchor) >= radius:
                    self.assertEqual(correction(p), 0)

    def test_overlapping_edit_regions_remain_coupled_and_remote_field_is_unchanged(self):
        base = lambda p: p[2]
        anchors = [(0, 0, 2), (4, 0, 1.5), (-3, 0, 0), (40, 0, 0)]
        baselines = [(0, 0, 0), (4, 0, 0), (-3, 0, 0), (40, 0, 0)]
        correction, _, _, _ = local_edit(anchors, baselines, [(0, 0, 1)] * 4, base)
        for point in anchors:
            self.assertAlmostEqual(base(point) + correction(point), 0, places=6)
        for p in ((-20, 0, 0), (20, 0, 3), (0, 30, 0), (0, 0, -20)):
            self.assertEqual(correction(p), 0)

    def test_local_edit_of_a_large_oblong_three_plane_seed_keeps_other_handles(self):
        axes = (80, 6, 40)
        base = lambda p: (sqrt(sum((p[i] / axes[i]) ** 2 for i in range(3))) - 1) * min(axes)

        def normal(p):
            gradient = tuple(p[i] / (axes[i] ** 2) for i in range(3))
            length = sqrt(sum(x * x for x in gradient))
            return tuple(x / length for x in gradient)

        handles = []
        for axis in range(3):
            remaining = [i for i in range(3) if i != axis]
            outline = []
            for i in range(64):
                point = [0, 0, 0]
                point[remaining[0]] = axes[remaining[0]] * cos(2 * pi * i / 64)
                point[remaining[1]] = axes[remaining[1]] * sin(2 * pi * i / 64)
                if all(dist(point, other) > 0.1 for other in handles):
                    outline.append(tuple(point))
            handles.extend(sparse_handles(outline))
        baseline = (axes[0] * cos(0.38), axes[1] * sin(0.38), 0)
        direction = normal(baseline)
        anchor = tuple(x + n for x, n in zip(baseline, direction))
        correction, rows, radius, _ = local_edit(
            handles + [anchor], handles + [baseline], [normal(p) for p in handles] + [direction], base)
        self.assertLess(len(rows), 40)
        for handle in handles:
            self.assertAlmostEqual(base(handle) + correction(handle), 0, places=6)
        self.assertAlmostEqual(base(anchor) + correction(anchor), 0, places=6)
        samples = []
        for step in range(-40, 41):
            p = tuple(x + step * 0.1 * n for x, n in zip(anchor, direction))
            samples.append(base(p) + correction(p))
        self.assertEqual(sum((a <= 0) != (b <= 0) for a, b in zip(samples, samples[1:])), 1)
        # The opposite end and the crop faces cannot acquire an extra contour.
        for point in ((-80, 0, 0), (84, 0, 0), (0, 10, 0), (0, 0, 44)):
            if dist(point, anchor) >= radius:
                self.assertEqual(correction(point), 0)


if __name__ == "__main__":
    unittest.main()
