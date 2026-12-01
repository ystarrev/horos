"""Read-only conservative-boundary contracts and small numerical reference cases.

No compiler, Swift/Metal execution, app launch, writes, or patient data.
"""

from itertools import product
from math import isfinite
from pathlib import Path
import unittest

from test_roi_refinement_correctness import declaration
from test_roi_surface_relaxation import project, trilinear_pin

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "Horos/Sources/MetalViewer/MetalStudyROI.swift").read_text()
CONTROLLER = (ROOT / "Horos/Sources/MetalViewer/MetalViewerWindowController.swift").read_text()
FIELD = declaration("private func randomWalkerField(", SOURCE)
SOLVER = declaration("private final class MetalStudyROIGPUSolver:", SOURCE)


def quantize(values):
    return [int(min(max(value * 255 + 0.5, 0), 255)) for value in values]


def damp(reference, current, proposal, fixed, damping=1):
    result = []
    for base, old, target, lock in zip(reference, current, proposal, fixed):
        if not all(isfinite(value) for value in (base, old, target)):
            return None
        if isfinite(lock):
            result.append(lock)
        else:
            delta = min(max(target - old, -0.03), 0.03) * damping
            result.append(min(max(old + delta, max(base - 0.12, 0)), min(base + 0.12, 1)))
    return quantize(result)


def retain_reference(values, reference, fallback, dimensions):
    width, height, depth = dimensions
    def index(x, y, z):
        return (z * height + y) * width + x
    connected = {i for i in range(len(values)) if values[i] >= 128 and reference[i] >= 128}
    queue = list(connected)
    for current in queue:
        z, remainder = divmod(current, width * height)
        y, x = divmod(remainder, width)
        for dx, dy, dz in product((-1, 0, 1), repeat=3):
            nx, ny, nz = x + dx, y + dy, z + dz
            if not (0 <= nx < width and 0 <= ny < height and 0 <= nz < depth):
                continue
            neighbor = index(nx, ny, nz)
            if values[neighbor] >= 128 and neighbor not in connected:
                connected.add(neighbor)
                queue.append(neighbor)
    for i in range(len(values)):
        if values[i] >= 128 and i not in connected:
            if fallback[i] >= 128:
                return False
            values[i] = fallback[i]
    return True


def energy(values, reference, edges):
    values, reference = [[value / 255 for value in sequence] for sequence in (values, reference)]
    return (sum((a - b) ** 2 for a, b in zip(values, reference))
            + 0.5 * sum(weight * (a - b) ** 2
                        for a, b, weight in zip(values, values[1:], edges)))


class GentleROIRefinementTests(unittest.TestCase):
    def test_analytic_surface_sampling_does_not_begin_with_a_binary_landmark_error(self):
        anchor = (1.23, 1.41, 1.18)
        normal = (0.6, 0.8, 0)
        dimensions = (4, 4, 4)
        pin = trilinear_pin(anchor, dimensions)
        continuous, binary = [], []
        for z in range(4):
            for y in range(4):
                for x in range(4):
                    value = sum((c - a) * n for c, a, n in zip((x, y, z), anchor, normal))
                    continuous.append(min(max(0.5 - value / 4, 0), 1))
                    binary.append(float(value <= 0))
        self.assertAlmostEqual(sum(continuous[i] * w for i, w in pin), 0.5)
        self.assertGreater(abs(sum(binary[i] * w for i, w in pin) - 0.5), 2 / 255)
        sampled = declaration("private func initialProbabilities(", SOURCE)
        self.assertIn("transitionWidthMM = max(grid.spacing * 4, 1.0)", sampled)
        self.assertNotIn("signedValue <= 0 ? 1 : 0", sampled)

    def test_projection_then_center_only_cleanup_reproduces_the_landmark_loss(self):
        dimensions = (9, 3, 3)
        idx = lambda x: (1 * 3 + 1) * 9 + x
        reference = [0] * (9 * 3 * 3)
        reference[idx(1)] = reference[idx(6)] = 255
        pin = [(idx(5), 0.5), (idx(6), 0.5)]
        self.assertEqual(sum(reference[i] / 255 * w for i, w in pin), 0.5)
        old_center_only = list(reference)
        old_center_only[idx(6)] = 0
        self.assertEqual(sum(old_center_only[i] / 255 * w for i, w in pin), 0)
        candidate = list(reference)
        self.assertTrue(retain_reference(candidate, reference, reference, dimensions))
        self.assertEqual(sum(candidate[i] / 255 * w for i, w in pin), 0.5)

    def test_every_trilinear_support_byte_stays_identical_across_six_hostile_proposals(self):
        dimensions = (4, 4, 4)
        pins = [trilinear_pin(point, dimensions) for point in ((1.1, 1.2, 1.3), (1.7, 1.5, 1.2))]
        initial = [(i % 11) / 10 for i in range(64)]
        self.assertTrue(project(initial, pins))
        baseline_bytes = quantize(initial)
        reference = [value / 255 for value in baseline_bytes]
        fixed = [float("nan")] * 64
        support = {i for pin in pins for i, _ in pin}
        for i in support:
            fixed[i] = reference[i]
        current = reference
        for iteration in range(6):
            proposal = [float((i + iteration) % 2) for i in range(64)]
            result = damp(reference, current, proposal, fixed)
            for i in support:
                self.assertEqual(result[i], baseline_bytes[i])
            for pin in pins:
                self.assertLessEqual(abs(sum(result[i] / 255 * w for i, w in pin) - 0.5), 2 / 255)
            current = [value / 255 for value in result]

    def test_per_step_and_cumulative_trust_regions_hold_after_byte_quantization(self):
        reference = [51 / 255, 204 / 255]
        current = reference
        fixed = [float("nan")] * 2
        for _ in range(20):
            result = damp(reference, current, [1, 0], fixed)
            updated = [value / 255 for value in result]
            for base, old, new in zip(reference, current, updated):
                self.assertLessEqual(abs(new - old), 0.03 + 0.5 / 255 + 1e-12)
                self.assertLessEqual(abs(new - base), 0.12 + 0.5 / 255 + 1e-12)
            current = updated

    def test_halving_the_step_can_preserve_volume_and_still_lower_image_energy(self):
        baseline = [125, 140]
        reference = [value / 255 for value in baseline]
        accepted = None
        for backtrack in range(4):
            candidate = damp(reference, reference, [1, reference[1]], [float("nan"), reference[1]],
                             0.5 ** backtrack)
            if sum(value >= 128 for value in candidate) != 1:
                continue
            if energy(candidate, baseline, [1]) < energy(baseline, baseline, [1]):
                accepted = (backtrack, candidate)
                break
        self.assertIsNotNone(accepted)
        self.assertEqual(accepted[0], 2)
        self.assertEqual(accepted[1][0], 127)

    def test_new_island_reverts_to_previous_probability_instead_of_hard_zero(self):
        dimensions = (7, 1, 1)
        reference = [255, 0, 0, 125, 0, 0, 255]
        candidate = [255, 0, 0, 132, 0, 0, 255]
        self.assertTrue(retain_reference(candidate, reference, reference, dimensions))
        self.assertEqual(candidate, reference)
        previous = [255, 129, 129, 132, 0, 0, 255]
        disconnected = [255, 0, 0, 132, 0, 0, 255]
        self.assertFalse(retain_reference(disconnected, reference, previous, dimensions))

    def test_stationary_proposal_is_a_no_op_and_nonfinite_proposals_are_not_published(self):
        reference = [102 / 255, 153 / 255]
        baseline = quantize(reference)
        self.assertEqual(damp(reference, reference, reference, [float("nan")] * 2), baseline)
        self.assertEqual(energy(baseline, baseline, [1]), energy(baseline, baseline, [1]))
        self.assertIsNone(damp(reference, reference, [float("nan"), 1], [float("nan")] * 2))

    def test_source_uses_fresh_geometry_small_passes_and_protected_pin_support(self):
        for step in ("initialProbabilities(grid: grid)", "solver.initializeProbabilities(",
                     "solver.projectBoundaryPins(pins", "fixedValues[index] = baselineValues[index]",
                     "let maximumPasses = 6", "for _ in 0..<maximumPasses", "for backtrack in 0..<4",
                     "priorWeight: 2.0", "bandWidthMM: max(1.0, grid.spacing)"):
            self.assertIn(step, FIELD)
        self.assertNotIn("reusesWarmSolution", FIELD)
        self.assertNotIn("applyAnchorRandomWalkerConstraints(", FIELD)
        self.assertIn("relaxation: 0.5", declaration("func solve(", SOLVER))
        fair = declaration("func relaxSurface(", SOLVER)
        self.assertIn("let batchCount = 1", fair)
        self.assertIn("let batchSteps = 2", fair)
        run = declaration("func run(\n        onAcceptedPass:", SOURCE)
        self.assertIn("sweepCount: 4", run)
        self.assertIn("fieldResult.referenceInsideVoxelCount", run)
        self.assertNotIn("fieldResult.volumeMM3 / max(roi.volumeMM3", run)

    def test_source_gates_each_accepted_step_on_energy_volume_and_full_landmark_validation(self):
        for gate in ("(0.98...1.02)", "(0.95...1.05)",
                     "manualLandmarksPreserved(in: field(bytes))",
                     "energy < acceptedEnergy -", "if !acceptedStep { break }"):
            self.assertIn(gate, FIELD)
        self.assertLess(FIELD.index("energy < acceptedEnergy -"), FIELD.index("acceptedBytes = bytes"))
        self.assertLess(FIELD.index("acceptedBytes = bytes"), FIELD.index("acceptedIterationCount += 1"))
        strict = declaration("private func manualLandmarksPreserved(", SOURCE)
        self.assertIn("abs($0 - 0.5) <= 2.0 / 255.0", strict)
        self.assertIn("inside > 0.5 && outside < 0.5", strict)
        cleanup = declaration("private func retainReferenceConnectedForeground(", SOURCE)
        self.assertIn("reference[index] >= 128 && probabilities[index] >= 128", cleanup)
        self.assertIn("guard fallback[index] < 128", cleanup)
        self.assertIn("probabilities[index] = fallback[index]", cleanup)
        self.assertNotIn("roi.center", cleanup)

    def test_source_returns_last_accepted_field_and_does_not_autosave_no_op_attempts(self):
        self.assertIn("solver.restoreProbabilities(Data(acceptedBytes)", FIELD)
        self.assertIn("field: field(acceptedBytes)", FIELD)
        enqueue = declaration("private func enqueueROIRefinement()", CONTROLLER)
        self.assertIn("let acceptedSteps = request.acceptedIterationCount", enqueue)
        self.assertLess(enqueue.index("guard acceptedSteps > 0"),
                        enqueue.index("self.studyROIStore.applyImageRefinement("))
        self.assertIn("No safe image-boundary adjustment found; ROI unchanged.", enqueue)

    def test_source_serializes_gpu_and_cpu_access_to_shared_scratch_buffers(self):
        self.assertLess(FIELD.index("state.lock.lock()"), FIELD.index("solver.initializeProbabilities("))
        self.assertIn("defer { state.lock.unlock() }", FIELD)
        for name in ("func initializeProbabilities(", "func probabilities(", "func boundaryEnergy("):
            self.assertIn("precondition(!Thread.isMainThread)", declaration(name, SOLVER))
        fair = declaration("func relaxSurface(", SOLVER)
        self.assertLess(fair.index("workspace.completion.wait()"), fair.rindex("return true"))
        self.assertNotIn("projectBoundaryPins(", fair)


if __name__ == "__main__":
    unittest.main()
