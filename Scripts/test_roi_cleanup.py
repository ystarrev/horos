"""Read-only contracts for the explicit-only ROI refinement interface."""

from pathlib import Path
import unittest

from test_roi_refinement_correctness import declaration

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources/MetalViewer"
SOURCE = (SOURCES / "MetalStudyROI.swift").read_text()
CONTROLLER = (SOURCES / "MetalViewerWindowController.swift").read_text()
REQUEST = declaration("final class MetalStudyROIRefinementRequest:", SOURCE)
SOLVER = declaration("private final class MetalStudyROIGPUSolver:", SOURCE)
STORE = declaration("final class MetalStudyROIStore:", SOURCE)


class ROIRefinementCleanupTests(unittest.TestCase):
    def test_removed_solver_modes_and_dead_constraint_helpers_do_not_return(self):
        for removed in (
            "preservesEstablishedBoundary", "reusePreparedConstraints", "candidateField",
            "cacheValidatedCandidate", "randomWalkerConstraintBase",
            "applyAnchorRandomWalkerConstraints", "applyManualBoundaryPatch",
            "applyBoundaryConstraintPair", "func setConstraint(", "imageBoundaryNormal",
            "applyInteractiveImageRefinement", "applyAutomaticImageRefinement", "reuseProbability"
        ):
            self.assertNotIn(removed, SOURCE)
            self.assertNotIn(removed, CONTROLLER)
        grid = declaration("private struct RandomWalkerGrid", REQUEST)
        self.assertNotIn("nearestIndex", grid)
        self.assertNotIn("func intensity(", grid)

    def test_only_explicit_accepted_pass_callback_is_an_entrypoint_option(self):
        run = declaration("func run(", REQUEST)
        signature = run.split("{", 1)[0]
        self.assertIn("onAcceptedPass:", signature)
        self.assertNotIn("preview:", signature)
        self.assertNotIn("reuse", signature)
        field = declaration("private func randomWalkerField(", REQUEST)
        self.assertIn("let maximumPasses = 6", field)
        self.assertIn("for _ in 0..<maximumPasses", field)
        self.assertIn("maximumPasses: maximumPasses", field)
        self.assertIn("sweepCount: 4", run)
        self.assertIn("if acceptedIterationCount == 0", run)

    def test_generation_guard_and_gpu_workspace_reuse_are_preserved(self):
        state = declaration("final class ROIState:", REQUEST)
        self.assertIn("let lock = NSLock()", state)
        self.assertIn("let workspace: MetalStudyROIGPUSolver.Workspace", state)
        self.assertIn("var solutionGeneration: UInt64 = 0", state)
        self.assertIn("if let state = roiStates[identifier] { return state }", REQUEST)
        field = declaration("private func randomWalkerField(", REQUEST)
        self.assertIn("state.solutionGeneration &+= 1", field)
        after_delivery = field[field.index("let shouldContinue = onAcceptedPass(progress)"):]
        self.assertLess(after_delivery.index("state.solutionGeneration == solutionGeneration"),
                        after_delivery.index("solver.restoreProbabilities("))
        self.assertEqual(field.count("solver.restoreProbabilities("), 1)

    def test_numeric_settings_and_unconditional_manual_landmark_checks_are_unchanged(self):
        uniforms = declaration("private struct FairingUniforms", SOLVER)
        for setting in ("membraneWeight: Float = 0.12", "bendingWeight: Float = 0.02",
                        "fidelityWeight: Float = 0.25", "timeStep: Float = 0.04"):
            self.assertIn(setting, uniforms)
        self.assertIn("relaxation: 0.5", declaration("func solve(", SOLVER))
        field = declaration("private func randomWalkerField(", REQUEST)
        for gate in ("priorWeight: 2.0", "(0.98...1.02)", "(0.95...1.05)",
                     "bandWidthMM: max(1.0, grid.spacing)", "for backtrack in 0..<4"):
            self.assertIn(gate, field)
        update = declaration("static func dampedBoundaryUpdate(", REQUEST)
        self.assertIn("-0.03), 0.03", update)
        self.assertIn("reference[index] - 0.12", update)
        self.assertIn("reference[index] + 0.12", update)
        validate = declaration("private func manualLandmarksPreserved(", REQUEST)
        self.assertNotIn("requiresCrossing", validate)
        self.assertIn("abs($0 - 0.5) <= 2.0 / 255.0", validate)
        self.assertIn("inside > 0.5 && outside < 0.5", validate)

    def test_live_previews_and_final_only_undo_autosave_remain_connected(self):
        enqueue = declaration("private func enqueueROIRefinement()", CONTROLLER)
        self.assertIn("onAcceptedPass:", enqueue)
        self.assertEqual(enqueue.count("self.studyROIStore.applyImageRefinement("), 1)
        self.assertLess(enqueue.index("guard acceptedSteps > 0"),
                        enqueue.index("self.studyROIStore.applyImageRefinement("))
        delivery = declaration("private nonisolated static func deliverROIRefinementPreview(", CONTROLLER)
        self.assertIn("preview.applyPreviewField(progress.voxelField)", delivery)
        self.assertNotIn("studyROIStore.apply", delivery)
        self.assertNotIn("sourceStore.apply", delivery)
        apply = declaration("func applyImageRefinement(", STORE)
        self.assertIn("pushUndoState()", apply)
        self.assertIn("notifyChanged(schedulePersistence: true)", apply)


if __name__ == "__main__":
    unittest.main()
