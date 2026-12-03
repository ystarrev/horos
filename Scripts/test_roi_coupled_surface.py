"""Read-only source contracts and synthetic reference fits, not Swift execution."""

from math import dist, floor, isfinite, sqrt
from pathlib import Path
import unittest

from test_roi_surface_relaxation import declaration

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "Horos/Sources/MetalViewer/MetalStudyROI.swift").read_text()


def kernel(distance, support):
    q = distance / support
    return (1 - q) ** 4 * (4 * q + 1) if q < 1 else 0


def fit(points, residuals, support):
    n = len(points)
    lower = [[0.0] * n for _ in range(n)]
    for row in range(n):
        for col in range(row + 1):
            value = kernel(dist(points[row], points[col]), support)
            value -= sum(lower[row][k] * lower[col][k] for k in range(col))
            if row == col:
                if value <= 1e-12:
                    return None
                lower[row][col] = sqrt(value)
            else:
                lower[row][col] = value / lower[col][col]
    forward = []
    for row in range(n):
        forward.append((residuals[row] - sum(lower[row][k] * forward[k]
                                           for k in range(row))) / lower[row][row])
    result = [0.0] * n
    for row in reversed(range(n)):
        result[row] = (forward[row] - sum(lower[k][row] * result[k]
                                         for k in range(row + 1, n))) / lower[row][row]
    return result


def fitted_value(point, points, coefficients, support, base):
    return base(point) + sum(c * kernel(dist(point, p), support)
                             for p, c in zip(points, coefficients))


def oriented_samples(anchors, normals, offsets, base):
    points, residuals = [], []
    for anchor, normal, offset in zip(anchors, normals, offsets):
        for sign in (0, -1, 1):
            point = tuple(a + sign * offset * n for a, n in zip(anchor, normal))
            points.append(point)
            residuals.append(sign * offset - base(point))
    return points, residuals


def metric_scales(values, n):
    limit = sqrt(3 * (n - 1) ** 2) + 1
    distances = [limit] * len(values)
    for z in range(n):
        for y in range(n):
            for x in range(n):
                index = (z * n + y) * n + x
                if values[index] >= 128 and (0 in (x, y, z) or n - 1 in (x, y, z)):
                    distances[index] = min(distances[index], 0.5)
                neighbors = ([index + 1] if x + 1 < n else [])
                neighbors += [index + n] if y + 1 < n else []
                neighbors += [index + n * n] if z + 1 < n else []
                for neighbor in neighbors:
                    if (values[index] >= 128) == (values[neighbor] >= 128):
                        continue
                    fraction = abs((127.5 - values[index]) / (values[neighbor] - values[index]))
                    distances[index] = min(distances[index], fraction)
                    distances[neighbor] = min(distances[neighbor], 1 - fraction)
    offsets = [(x, y, z, sqrt(x * x + y * y + z * z))
               for z in (-1, 0) for y in (-1, 0, 1) for x in (-1, 0, 1)
               if z < 0 or (z == 0 and (y < 0 or (y == 0 and x < 0)))]
    for direction in (1, -1):
        axis = range(n) if direction == 1 else range(n - 1, -1, -1)
        for z in axis:
            for y in axis:
                for x in axis:
                    index = (z * n + y) * n + x
                    for dx, dy, dz, cost in offsets:
                        nx, ny, nz = x + dx * direction, y + dy * direction, z + dz * direction
                        if not all(0 <= coordinate < n for coordinate in (nx, ny, nz)):
                            continue
                        neighbor = (nz * n + ny) * n + nx
                        distances[index] = min(distances[index], distances[neighbor] + cost)
    return [max(distance / max(abs(0.5 - value / 255), 1e-6), 0.01)
            for distance, value in zip(distances, values)]


def sample(values, point, n):
    c = [coordinate + (n - 1) / 2 for coordinate in point]
    if not all(0 <= coordinate <= n - 1 for coordinate in c):
        return None
    lower = [floor(coordinate) for coordinate in c]
    fraction = [coordinate - base for coordinate, base in zip(c, lower)]
    value = 0
    for z in range(2):
        for y in range(2):
            for x in range(2):
                weight = ((fraction[0] if x else 1 - fraction[0])
                          * (fraction[1] if y else 1 - fraction[1])
                          * (fraction[2] if z else 1 - fraction[2]))
                px, py, pz = [min(base + offset, n - 1) for base, offset in zip(lower, (x, y, z))]
                value += values[(pz * n + py) * n + px] * weight
    return value


class CoupledSurfaceReferenceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.n = 17
        cls.bytes = [round(min(max(0.5 - (dist((x - 8, y - 8, z - 8), (0, 0, 0)) - 5.5) / 1.5, 0), 1) * 255)
                     for z in range(17) for y in range(17) for x in range(17)]
        cls.scales = metric_scales(cls.bytes, cls.n)

    def test_sphere_moved_inward_has_one_boundary_not_two_copied_surfaces(self):
        # Pull a 25 mm sphere inward using points on a 19 mm sphere. Baselines
        # are not material correspondences; a scalar fit must not copy/fold them.
        base = lambda p: sqrt(sum(x * x for x in p)) - 25
        normals = [(0, 0, 1), (0.4, 0, sqrt(0.84)), (-0.4, 0, sqrt(0.84)),
                   (0, 0.4, sqrt(0.84)), (0, -0.4, sqrt(0.84))]
        anchors = [tuple(19 * n for n in normal) for normal in normals]
        points, residuals = oriented_samples(anchors, normals, [0.6] * len(anchors), base)
        coefficients = fit(points, residuals, 38)
        self.assertIsNotNone(coefficients)
        field = lambda p: fitted_value(p, points, coefficients, 38, base)
        for point, normal in zip(anchors, normals):
            self.assertLess(abs(field(point)), 1e-7)
            self.assertLess(field(tuple(x - 0.3 * n for x, n in zip(point, normal))), 0)
            self.assertGreater(field(tuple(x + 0.3 * n for x, n in zip(point, normal))), 0)
        samples = [field((0, 0, i * 0.1)) for i in range(501)]
        crossings = [i for i in range(len(samples) - 1) if (samples[i] <= 0) != (samples[i + 1] <= 0)]
        self.assertEqual(len(crossings), 1)
        self.assertAlmostEqual(crossings[0] * 0.1, 19, delta=0.1)

    def test_close_anchors_and_normal_constraints_are_satisfied_together(self):
        base = lambda p: p[2]
        anchors = [(0, 0, 3), (0.7, 0, 3.2), (1.5, 0, 3), (4, 0, 2)]
        normals = [(0, 0, 1)] * len(anchors)
        points, residuals = oriented_samples(anchors, normals, [0.14, 0.14, 0.16, 0.5], base)
        coefficients = fit(points, residuals, 10)
        self.assertIsNotNone(coefficients)
        for point, residual in zip(points, residuals):
            self.assertAlmostEqual(fitted_value(point, points, coefficients, 10, base),
                                   base(point) + residual, places=7)

    def test_coincident_conflicting_rows_fail_instead_of_creating_a_spike(self):
        self.assertIsNone(fit([(0, 0, 0), (0, 0, 0)], [0, 1], 10))

    def test_old_local_inverse_blend_can_reverse_the_coordinate_mapping(self):
        def old_displacement(z):
            weighted, total, uncovered = 0, 0, 1
            for anchor, displacement, priority in [(12, -8, 2.5), (20, 0, 1)]:
                distance = abs(z - anchor)
                if distance < 1e-6:
                    return displacement
                influence = kernel(distance, 12)
                weight = priority * influence / max(distance * distance, 1e-6)
                weighted += displacement * weight
                total += weight
                uncovered *= 1 - influence
            return weighted / total * (1 - uncovered) if total else 0
        mapped = [z - old_displacement(z) for z in (12 + 0.01 * i for i in range(801))]
        # Negative increments mean a fold, not a contour tessellation error.
        self.assertTrue(any(b < a - 1e-5 for a, b in zip(mapped, mapped[1:])))

    def test_a_zero_residual_is_exactly_the_original_surface(self):
        points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
        coefficients = fit(points, [0] * 3, 10)
        self.assertEqual(coefficients, [0] * 3)
        self.assertEqual(fitted_value((0.2, 0.3, 2), points, coefficients, 10, lambda p: p[2]), 2)

    def test_scaled_byte_mask_keeps_the_original_zero_set_and_inside_outside_sign(self):
        self.assertTrue(all(isfinite(scale) and scale > 0 for scale in self.scales))
        # The byte mask, not the approximate chamfer distance, determines sign.
        for x in (0, 3.8, 5.3, 5.5, 5.8, 7):
            probability = sample(self.bytes, (x, 0.2, -0.3), self.n) / 255
            scale = sample(self.scales, (x, 0.2, -0.3), self.n)
            self.assertEqual((0.5 - probability) <= 0, (0.5 - probability) * scale <= 0)
        left = sample(self.bytes, (5, 0, 0), self.n) / 255
        right = sample(self.bytes, (6, 0, 0), self.n) / 255
        zero = 5 + (0.5 - left) / (right - left)
        self.assertAlmostEqual((0.5 - sample(self.bytes, (zero, 0, 0), self.n) / 255)
                               * sample(self.scales, (zero, 0, 0), self.n), 0)

    def test_coupled_fit_on_a_quantized_3d_mask_preserves_all_six_manual_boundaries(self):
        normals = [(1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)]
        anchors = [tuple(4 * value for value in normal) for normal in normals]
        base = lambda p: ((0.5 - sample(self.bytes, p, self.n) / 255)
                          * sample(self.scales, p, self.n))
        points, residuals = oriented_samples(anchors, normals, [0.75] * 6, base)
        coefficients = fit(points, residuals, 16)
        self.assertIsNotNone(coefficients)
        field = lambda p: fitted_value(p, points, coefficients, 16, base)
        self.assertLess(field((0, 0, 0)), 0)
        for point, normal in zip(anchors, normals):
            self.assertAlmostEqual(field(point), 0, places=7)
            self.assertLess(field(tuple(a - 0.25 * n for a, n in zip(point, normal))), 0)
            self.assertGreater(field(tuple(a + 0.25 * n for a, n in zip(point, normal))), 0)
            values = [field(tuple(0.1 * i * n for n in normal)) for i in range(76)]
            self.assertEqual(sum((a <= 0) != (b <= 0) for a, b in zip(values, values[1:])), 1)

    def test_source_uses_coupled_scalar_constraints_not_inverse_coordinate_displacement(self):
        implicit = declaration("func implicitValue(", SOURCE)
        rebuild = declaration("private mutating func rebuildKernelState()", SOURCE)
        self.assertIn("voxelField.probability(at: point)", implicit)
        self.assertIn("let correction = fit.value(at: point)", implicit)
        self.assertIn("guard correction != 0 else { return base }", implicit)
        self.assertIn("correction / metric.scale(at: point)", implicit)
        self.assertNotIn("interpolatedSurfaceDisplacement", SOURCE)
        self.assertNotIn("interpolatedAnchorValue", SOURCE)
        self.assertIn("anchorKind(at: $0) == .manual", rebuild)
        self.assertIn("for sign in [0.0, -1.0, 1.0]", rebuild)
        self.assertIn("separations[position] * 0.2", rebuild)
        self.assertIn("residuals.append(sign * offset - base)", rebuild)
        self.assertIn("MetalStudyROISurfaceFit(points: points, residuals: residuals", rebuild)
        self.assertIn("maximumDisplacement > 1e-6", rebuild)
        self.assertIn("guard hasAnchorDeformation else { return }", rebuild)

    def test_source_validates_the_linear_solve_and_does_not_serialize_scratch_geometry(self):
        fit_source = declaration("private struct MetalStudyROISurfaceFit:", SOURCE)
        self.assertIn("value > 1e-12", fit_source)
        self.assertIn("abs(value(at: points[row]) - residuals[row]) <= 1e-5", fit_source)
        self.assertIn("coefficients.allSatisfy", fit_source)
        roi = declaration("struct MetalStudyROI:", SOURCE)
        self.assertEqual(roi.count("enum CodingKeys:"), 1)
        keys = declaration("private enum CodingKeys:", roi)
        for field in ("anchorBaselinePoints", "voxelField", "anchors", "modifiedAt", "id"):
            self.assertIn(field, keys)
        self.assertNotIn("kernelSurfaceMetric", keys)
        self.assertNotIn("kernelSurfaceFit", keys)
        encode = declaration("func encode(to encoder:", roi)
        decode = declaration("init(from decoder:", roi)
        self.assertIn("encoder.container(keyedBy: CodingKeys.self)", encode)
        self.assertIn("decoder.container(keyedBy: CodingKeys.self)", decode)
        self.assertNotIn("kernelSurfaceMetric", encode)
        self.assertNotIn("kernelSurfaceFit", encode)
        self.assertIn("rebuildKernelState()", decode)
        cache = declaration("private final class MetalStudyROISurfaceMetricCache:", SOURCE)
        self.assertIn("lock.lock()", cache)
        self.assertIn("defer { lock.unlock() }", cache)
        self.assertIn("entries.count > 3", cache)
        run = declaration("func run(\n        onAcceptedPass:", SOURCE)
        self.assertIn("MetalStudyROISurfaceMetricCache.shared.metric(for: field)", run)
        self.assertLess(run.index("MetalStudyROISurfaceMetricCache.shared.metric(for: field)"),
                        run.rindex("return MetalStudyROIRefinementResult("))

    def test_source_preserves_image_guidance_without_adding_hard_unapproved_edge_points(self):
        field = declaration("private func randomWalkerField(", SOURCE)
        self.assertIn("fixedValues[index] = baselineValues[index]", field)
        self.assertIn("prepared.gpuEdgeBuffers", field)
        self.assertNotIn("applyManualBoundaryPatch", SOURCE)
        self.assertNotIn("edgeLockedBoundaryPoint", SOURCE)
        self.assertIn("guard roi.anchorSurfaceFitIsValid", declaration("func run(\n        onAcceptedPass:", SOURCE))
        bounds = declaration("var conservativeBoundingRadiusMM:", SOURCE)
        self.assertIn("+ fit.supportMM", bounds)
        project = declaration("func deformedSurfacePoint(", SOURCE)
        self.assertIn("metricSurfaceValue(at:", project)
        self.assertNotIn("interpolatedSurfaceDisplacement", project)


if __name__ == "__main__":
    unittest.main()
