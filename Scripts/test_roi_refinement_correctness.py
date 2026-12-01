"""Read-only source contracts and Python reference cases for ROI refinement.

Never builds, invokes a compiler, executes Swift/Metal, or writes files.
The reference cases check workspace generations and subvoxel geometry, not GPU
segmentation accuracy. Interactive follow-up: imported/multiframe images,
rejected refinements, rapid edits, undo/redo, and landmarks near voxel corners.
"""

from dataclasses import dataclass
from itertools import product
from pathlib import Path
import unittest

from test_roi_surface_relaxation import trilinear_pin

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources/MetalViewer"
SOURCE = (SOURCES / "MetalStudyROI.swift").read_text()


def declaration(marker, source=SOURCE):
    start = source.index(marker)
    opening = source.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


REQUEST = declaration("final class MetalStudyROIRefinementRequest:")
KEY = declaration("private func preparationCacheKey(", REQUEST)
PREPARE = declaration("private func preparedRandomWalkerData(", REQUEST)
FIELD = declaration("private func randomWalkerField(", REQUEST)
RUN = declaration("func run(", REQUEST)
PINS = declaration("private func boundaryPins(", REQUEST)


@dataclass
class ReferenceWorkspace:
    generation: int = 0
    probabilities: tuple = ()

    def begin(self, authored_probabilities):
        self.generation += 1
        self.probabilities = tuple(authored_probabilities)
        return self.generation

    def restore_accepted(self, generation, accepted_bytes, should_continue=True):
        if not should_continue or generation != self.generation:
            return False
        self.probabilities = tuple(byte / 255 for byte in accepted_bytes)
        return True


class ROIRefinementCorrectnessTests(unittest.TestCase):
    def assert_order(self, source, *steps):
        positions = [source.index(step) for step in steps]
        self.assertEqual(positions, sorted(positions))

    def test_preparation_key_covers_every_ordered_source_frame_and_revision(self):
        key_type = declaration("private struct PreparationCacheKey:", REQUEST)
        frame_type = declaration("private struct SourceFrameIdentity:", REQUEST)
        for field in ("frames: [SourceFrameIdentity]", "centerX: Double", "centerY: Double",
                      "centerZ: Double", "halfExtent: Double", "transform: [Float]"):
            self.assertIn(field, key_type)
        self.assertIn("fileRevisionKey: String", frame_type)
        self.assertIn("frameNumber: Int", frame_type)
        for required in ("for pix in pixList", "SwiftDICOMFileRevision(contentsOfFile: path)",
                         "fileRevisionKey: revision.cacheKey", "frameNumber: max(Int(pix.frameNo), 0)",
                         "frames.append(SourceFrameIdentity", "centerX: roi.center.x", "transform: matrixValues"):
            self.assertIn(required, KEY)
        for forbidden in ("paths.first", "paths.last", "String(format:", "compactMap"):
            self.assertNotIn(forbidden, KEY)
        self.assertIn("var revisions: [String: SwiftDICOMFileRevision]", KEY)
        self.assertIn("revisions[path] = revision", KEY)
        self.assertIn("return nil", declaration("for pix in pixList", KEY))

    def test_source_changes_during_preparation_are_not_cached(self):
        self.assert_order(PREPARE, "guard let key = preparationCacheKey", "Self.preparationCache[key]",
                          "IntensityVolume(pixList: pixList)", "makeRandomWalkerGrid(",
                          "guard preparationCacheKey(halfExtent: halfExtent) == key",
                          "Self.preparationCache[key] = prepared")
        self.assertIn("return fail", PREPARE.split("guard preparationCacheKey", 1)[1].split("Self.preparationCacheLock.lock()", 1)[0])

    def test_reference_keys_distinguish_frames_middle_slices_revisions_and_geometry(self):
        frames = (("a:revision1", 0), ("b:revision1", 1), ("c:revision1", 2), ("d:revision1", 3))
        center = (1.001, 2.0, 3.0)
        transform = (1.0, 0.0, 0.0, 1.0)
        baseline = (frames, center, 20.0, transform)
        variants = [
            (frames[:1] + (("different-middle:revision1", 1),) + frames[2:], center, 20.0, transform),
            (frames[:1] + (("b:revision2", 1),) + frames[2:], center, 20.0, transform),
            (frames[:1] + (("b:revision1", 7),) + frames[2:], center, 20.0, transform),
            ((frames[0], frames[2], frames[1], frames[3]), center, 20.0, transform),
            (frames, (1.002, 2.0, 3.0), 20.0, transform),
            (frames, center, 20.0, (1.0, 0.000001, 0.0, 1.0)),
        ]
        for variant in variants:
            self.assertNotEqual(baseline, variant)
        self.assertEqual(len(set([baseline] + variants)), 7)
        self.assertNotEqual(tuple(("multiframe:revision1", index) for index in range(8)),
                            tuple(("multiframe:revision1", index) for index in range(8, 16)))

    def test_working_state_is_invalidated_before_any_new_solve(self):
        self.assert_order(FIELD, "state.lock.lock()", "defer { state.lock.unlock() }",
                          "state.solutionGeneration &+= 1",
                          "initialProbabilities(grid: grid)", "solver.initializeProbabilities(", "guard solveRandomWalker(")
        self.assertNotIn("reuseProbability", SOURCE)
        self.assertNotIn("candidateField", SOURCE)
        self.assertNotIn("hasWarmSolution", REQUEST)

    def test_only_fully_validated_results_reach_final_anchor_sampling_and_return(self):
        self.assert_order(RUN, "let field = fieldResult.field", "guard (0.95...1.05).contains(volumeRatio)",
                          "guard manualLandmarksPreserved", "if acceptedIterationCount == 0",
                          "let anchors = stableAutomaticBoundaryAnchors")
        self.assert_order(RUN[RUN.index("let anchors = stableAutomaticBoundaryAnchors"):],
                          "guard anchors.count >= 24", "MetalStudyROISurfaceMetricCache.shared.metric(for: field)",
                          "return MetalStudyROIRefinementResult(")
        self.assertNotIn("cacheValidatedCandidate", SOURCE)

    def test_restored_gpu_values_match_the_cleaned_field_returned_to_the_ui(self):
        restore = declaration("func restoreProbabilities(")
        for required in ("precondition(!Thread.isMainThread)", "probabilities.count == workspace.count",
                         "probabilities.withUnsafeBytes", "destination[index] = Float(source[index]) / 255"):
            self.assertIn(required, restore)
        self.assert_order(FIELD, "retainReferenceConnectedForeground(in: &bytes", "acceptedBytes = bytes",
                          "solver.restoreProbabilities(Data(acceptedBytes)", "field: field(acceptedBytes)")
        self.assertEqual(FIELD.count("solver.restoreProbabilities("), 1)
        self.assertNotIn("solver.restoreProbabilities(", RUN)
        self.assert_order(FIELD[FIELD.index("let shouldContinue = onAcceptedPass"):],
                          "state.lock.lock()", "state.solutionGeneration == solutionGeneration",
                          "solver.restoreProbabilities(")

    def test_reference_rejected_scratch_is_not_the_next_requests_prior(self):
        state = ReferenceWorkspace()
        original = (0.1, 0.5, 0.9)
        state.begin(original)
        state.probabilities = (1, 1, 1)
        state.begin(original)
        self.assertEqual(state.probabilities, original)

    def test_reference_each_command_reinitializes_from_current_authored_values(self):
        state = ReferenceWorkspace()
        generation = state.begin((0, 128 / 255, 1))
        self.assertTrue(state.restore_accepted(generation, bytes([0, 180, 255])))
        self.assertEqual(state.probabilities, (0, 180 / 255, 1))
        state.begin((0.1, 0.5, 0.9))
        self.assertEqual(state.probabilities, (0.1, 0.5, 0.9))
        state.begin((0, 128 / 255, 1))
        self.assertEqual(state.probabilities, (0, 128 / 255, 1))

    def test_reference_cancelled_live_delivery_does_not_restore_or_publish(self):
        state = ReferenceWorkspace()
        generation = state.begin((0, 128 / 255, 1))
        self.assertFalse(state.restore_accepted(generation, bytes([255, 255, 255]), should_continue=False))
        self.assertEqual(state.probabilities, (0, 128 / 255, 1))

    def test_reference_roi_workspaces_do_not_share_generations_or_probabilities(self):
        first, second = ReferenceWorkspace(), ReferenceWorkspace()
        old = first.begin((0, 0.5, 1))
        second.begin((1, 0.5, 0))
        self.assertTrue(first.restore_accepted(old, bytes([0, 128, 255])))
        self.assertEqual(second.probabilities, (1, 0.5, 0))
        self.assertIn("if let state = roiStates[identifier] { return state }", REQUEST)

    def test_reference_live_yield_cannot_restore_over_a_newer_generation(self):
        state = ReferenceWorkspace()
        first = state.begin((0, 0.5, 1))
        second = state.begin((1, 0.5, 0))
        self.assertTrue(state.restore_accepted(second, bytes([0, 255])))
        self.assertFalse(state.restore_accepted(first, bytes([128, 128])))
        self.assertEqual(state.probabilities, (0, 1))

    def test_manual_pins_use_the_actual_cell_and_reject_missing_data(self):
        for check in ("Int(floor(c.x))", "for z in 0...1", "for y in 0...1", "for x in 0...1",
                      "if weight <= 0.000_000_1 { continue }", "guard grid.valid[sample]",
                      "weights.map { $0 / total }"):
            self.assertIn(check, PINS)
        self.assertNotIn("nearestIndex(", REQUEST)

    def test_reference_subvoxel_landmarks_have_normalized_support_for_a_boundary_plane(self):
        dimensions = (9, 9, 9)
        for coordinate in product((3.0, 3.1, 3.5, 3.9, 4.0), repeat=3):
            pin = trilinear_pin(coordinate, dimensions)
            self.assertAlmostEqual(sum(weight for _, weight in pin), 1)
            self.assertTrue(all(weight > 0 for _, weight in pin))
            value = 0
            for index, weight in pin:
                z, remainder = divmod(index, 81)
                y, x = divmod(remainder, 9)
                probability = 0.5 + sum((v - c) * 0.1 for v, c in zip((x, y, z), coordinate))
                value += probability * weight
            self.assertAlmostEqual(value, 0.5)

    def test_accepted_pin_support_is_frozen_before_each_gpu_solve(self):
        self.assert_order(FIELD, "solver.projectBoundaryPins(pins", "let baselineValues = reference.map",
                          "fixedValues[index] = baselineValues[index]", "guard solveRandomWalker(")
        self.assertNotIn("setConstraint(", REQUEST)
        self.assertNotIn("applyBoundaryConstraintPair(", REQUEST)


if __name__ == "__main__":
    unittest.main()
