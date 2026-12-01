"""Read-only ROI contour source contracts and synthetic numerical references.

No compilation, Swift/Metal execution, application launch, or patient data.
"""

from math import exp, hypot, isfinite
from pathlib import Path
import unittest

from test_roi_surface_relaxation import declaration

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "Horos/Sources/MetalViewer/MetalStudyROI.swift").read_text()
CONTOUR = declaration("enum MetalStudyROIContourBuilder {", SOURCE)


def coordinates(count, anchors, extent_mm=200, screen_extent=800, spacing=1):
    result = [i / count for i in range(count + 1)]
    step = min(1 / count, 0.5 / max(screen_extent, 1),
               spacing * 0.25 / max(extent_mm, 0.001))
    for anchor in anchors:
        if isfinite(anchor) and 0 <= anchor <= 1:
            result.extend(min(max(anchor + offset * step, 0), 1)
                          for offset in range(-2, 3))
    unique = []
    for value in sorted(result):
        if not unique or value - unique[-1] > 1e-12:
            unique.append(value)
    return unique


def crossing(first, second, field):
    lower, upper = first, second
    for _ in range(12):
        if abs(lower[2]) < 1e-7:
            return lower[:2]
        if abs(upper[2]) < 1e-7:
            return upper[:2]
        if hypot((upper[0] - lower[0]) * 800, (upper[1] - lower[1]) * 800) <= 0.2:
            break
        x, y = (lower[0] + upper[0]) / 2, (lower[1] + upper[1]) / 2
        middle = (x, y, field(x, y))
        if (middle[2] <= 0) == (lower[2] <= 0):
            lower = middle
        else:
            upper = middle
    denominator = lower[2] - upper[2]
    fraction = lower[2] / denominator if abs(denominator) > 1e-12 else 0.5
    return tuple(a + (b - a) * fraction for a, b in zip(lower[:2], upper[:2]))


def segments(xs, ys, field):
    result = []
    values = [[field(x, y) for x in xs] for y in ys]
    for row in range(len(ys) - 1):
        for col in range(len(xs) - 1):
            left, right, top, bottom = xs[col], xs[col + 1], ys[row], ys[row + 1]
            corners = [(left, top, values[row][col]),
                       (right, top, values[row][col + 1]),
                       (right, bottom, values[row + 1][col + 1]),
                       (left, bottom, values[row + 1][col])]
            points = [crossing(a, b, field)
                      for a, b in zip(corners, corners[1:] + corners[:1])
                      if (a[2] <= 0) != (b[2] <= 0)]
            if len(points) == 2:
                result.append(points)
            elif len(points) == 4:
                center = field((left + right) / 2, (top + bottom) / 2)
                pairs = ([(0, 1), (2, 3)] if (center <= 0) == (corners[0][2] <= 0)
                         else [(0, 3), (1, 2)])
                result.extend([points[a], points[b]] for a, b in pairs)
    return result


def distance_to_segment(point, segment):
    a, b = segment
    axis = (b[0] - a[0], b[1] - a[1])
    squared = axis[0] ** 2 + axis[1] ** 2
    t = min(max(sum((p - v) * d for p, v, d in zip(point, a, axis)) / squared, 0), 1) if squared else 0
    return hypot(*(p - v - t * d for p, v, d in zip(point, a, axis)))


class ROIAnchorContourTests(unittest.TestCase):
    def test_source_samples_landmark_coordinates_without_changing_the_field(self):
        grid = declaration("private static func samplingCoordinates(", CONTOUR)
        self.assertIn("for offset in -2...2", grid)
        self.assertIn("fieldSpacingMM ?? 0.5", grid)
        self.assertIn("0.5 / max(screenExtent, 1)", grid)
        self.assertIn("coordinate - last <= 1e-12", grid)
        self.assertIn("roi.anchorKind(at: index) == .manual", CONTOUR)
        self.assertIn("slice.screenPoint(for: roi.anchors[index].vector)", CONTOUR)
        self.assertIn("roi.implicitValue(", CONTOUR)
        self.assertNotIn("values[row * columnCount + column] = 0", CONTOUR)

    def test_source_refines_actual_roots_and_resolves_both_saddle_polarities(self):
        interpolate = declaration("func interpolatedPoint(", CONTOUR)
        self.assertIn("roi.implicitValue(at: slice.worldPoint(", interpolate)
        self.assertIn("span <= 0.2", interpolate)
        self.assertIn("(value <= 0) == (lower.2 <= 0)", interpolate)
        self.assertIn("(centerValue <= 0) == (topLeft.2 <= 0)", CONTOUR)
        self.assertIn("? [(0, 1), (2, 3)] : [(0, 3), (1, 2)]", CONTOUR)
        self.assertNotIn("(topLeft.2 + topRight.2 + bottomRight.2 + bottomLeft.2)", CONTOUR)

    def test_validated_quantized_fields_are_not_subject_to_an_extra_warp(self):
        replacement = declaration("mutating func replaceAutomaticAnchors(", SOURCE)
        self.assertIn("abs(probability - 0.5) <= 2.0 / 255.0", replacement)
        self.assertIn("return anchor", replacement)
        self.assertNotIn("anchor.vector =", replacement)
        self.assertNotIn("localBoundaryPoint", SOURCE)
        self.assertNotIn("interpolatedSurfaceDisplacement", SOURCE)

    def test_narrow_dent_previously_missed_by_uniform_sampling_reaches_anchor(self):
        anchor = (0.4837, 0.38)
        field = lambda x, y: y - (0.78 - 0.4 * exp(-((x - anchor[0]) / 0.0015) ** 2))
        old = segments(coordinates(192, []), coordinates(192, []), field)
        new = segments(coordinates(192, [anchor[0]]), coordinates(192, [anchor[1]]), field)
        self.assertGreater(min(distance_to_segment(anchor, s) for s in old), 0.0015)
        self.assertLess(min(distance_to_segment(anchor, s) for s in new), 1e-7)

    def test_close_landmarks_are_distinct_and_grid_is_conforming_at_image_borders(self):
        anchors = [0, 1e-6, 0.4837, 0.4837001, 1, float("nan"), -1, 2]
        axis = coordinates(192, anchors)
        self.assertEqual(axis[0], 0)
        self.assertEqual(axis[-1], 1)
        self.assertTrue(all(a < b for a, b in zip(axis, axis[1:])))
        for anchor in anchors[:5]:
            self.assertIn(anchor, axis)
        self.assertLessEqual(len(axis), 193 + 5 * 5)

    def test_non_linear_edge_root_is_not_a_linear_interpolation(self):
        field = lambda x, y: x * x - 0.09
        root = crossing((0, 0, field(0, 0)), (1, 0, field(1, 0)), field)
        self.assertAlmostEqual(root[0], 0.3, places=6)
        self.assertGreater(abs(0.09 - root[0]), 0.2)

    def test_saddle_connectivity_is_invariant_under_inside_outside_reversal(self):
        field = lambda x, y: (x - 0.5) * (y - 0.5) - 0.02
        ordinary = segments([0, 1], [0, 1], field)
        reversed_sign = segments([0, 1], [0, 1], lambda x, y: -field(x, y))
        self.assertEqual(ordinary, reversed_sign)
        # Negative centre connects the negative top-right and bottom-left regions.
        self.assertTrue(any({(round(x, 2), round(y, 2)) for x, y in s}
                            == {(0.46, 0), (0, 0.46)} for s in ordinary))

    def test_nearby_off_plane_marker_does_not_pull_the_contour_to_itself(self):
        marker = (0.4837, 0.38)
        field = lambda x, y: y - 0.7
        contour = segments(coordinates(24, [marker[0]]), coordinates(24, [marker[1]]), field)
        self.assertAlmostEqual(min(distance_to_segment(marker, s) for s in contour), 0.32)

    def test_small_quantization_offset_is_covered_by_the_final_field_validation_tolerance(self):
        # In one dimension, p(x) goes from byte 129 to 125 in one mm.
        probability = lambda x: (129 - 4 * x) / 255
        target = 0.4
        baseline = (129 - 127.5) / 4
        self.assertLess(abs(target - baseline), 0.05)
        self.assertNotEqual(probability(target), 0.5)
        self.assertLess(abs(probability(target) - 0.5), 2 / 255)


if __name__ == "__main__":
    unittest.main()
