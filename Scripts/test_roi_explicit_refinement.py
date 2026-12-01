"""Read-only contracts: image-guided ROI refinement is an explicit user action."""

from pathlib import Path
import unittest

from test_roi_refinement_correctness import declaration

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources/MetalViewer"
IMAGE = (SOURCES / "MetalImageView.swift").read_text()
PANE = (SOURCES / "MetalViewerPaneView.swift").read_text()
CONTROLLER = (SOURCES / "MetalViewerWindowController.swift").read_text()
TOOLBAR = (SOURCES / "MetalViewerToolbarView.swift").read_text()
ROI = (SOURCES / "MetalStudyROI.swift").read_text()


class ExplicitROIRefinementTests(unittest.TestCase):
    def test_anchor_callback_chain_and_delayed_preview_scheduler_are_absent(self):
        for source in (IMAGE, PANE, CONTROLLER):
            self.assertNotIn("studyROIRefinementHandler", source)
        for removed in ("scheduleInteractiveROIRefinement", "pendingStudyROIPreviewWorkItem",
                        "isStudyROIPreviewInFlight"):
            self.assertNotIn(removed, CONTROLLER)

    def test_anchor_drop_move_release_and_delete_still_edit_the_store_without_solving(self):
        drag = declaration("private func dragStudyROIInteraction(", IMAGE)
        release = declaration("private func endStudyROIInteraction(", IMAGE)
        self.assertIn("studyROIStore?.moveAnchor(", drag)
        for edit in ("studyROIStore?.addAnchor(", "studyROIStore?.moveAnchor(",
                     "studyROIStore?.finishMovingAnchor(", "studyROIStore?.removeAnchor("):
            self.assertIn(edit, release)
        for body in (drag, release):
            self.assertIn("refreshStudyROIOverlay()", body)
            self.assertNotIn("Refinement", body)
            self.assertNotIn("request.run", body)

    def test_only_explicit_command_constructs_an_image_refinement_request(self):
        self.assertNotIn("MetalStudyROIRefinementRequest(", IMAGE)
        self.assertNotIn("MetalStudyROIRefinementRequest(", PANE)
        self.assertEqual(CONTROLLER.count("MetalStudyROIRefinementRequest("), 1)
        self.assertEqual(CONTROLLER.count("enqueueROIRefinement()"), 2)  # declaration and explicit call
        action = declaration("private func refineSelectedROIFromImage()", CONTROLLER)
        self.assertIn("enqueueROIRefinement()", action)
        commands = declaration("private func applyROICommand(", CONTROLLER)
        self.assertIn("case .refineFromImage:\n            refineSelectedROIFromImage()", commands)

    def test_option_command_r_and_matching_menu_action_remain_available(self):
        shortcut = declaration("override func performKeyEquivalent(", CONTROLLER)
        self.assertIn("event.keyCode == 15", shortcut)
        self.assertIn("flags.contains([.command, .option])", shortcut)
        self.assertIn("roiRefinementHandler()", shortcut)
        self.assertIn("window.roiRefinementHandler = { [weak self] in\n"
                      "            self?.refineSelectedROIFromImage()", CONTROLLER)
        menu = TOOLBAR[TOOLBAR.index('NSLocalizedString("Refine ROI from Image"'):][:350]
        for expected in ("command: .refineFromImage", 'keyEquivalent: "r"',
                         "modifierMask: [.command, .option]"):
            self.assertIn(expected, menu)

    def test_explicit_solve_is_background_final_only_and_cannot_overwrite_an_active_edit(self):
        enqueue = declaration("private func enqueueROIRefinement()", CONTROLLER)
        self.assertIn("!isStudyROIRefinementInProgress", enqueue)
        self.assertGreaterEqual(enqueue.count("!self.studyROIStore.hasProvisionalEdits"), 2)
        self.assertIn("!studyROIStore.hasProvisionalEdits", enqueue)
        self.assertIn("onAcceptedPass:", enqueue)
        self.assertNotIn("preview:", enqueue)
        self.assertNotIn("reusePreparedConstraints", enqueue)
        self.assertLess(enqueue.index("studyROIRefinementQueue.async"), enqueue.index("request.run("))
        self.assertLess(enqueue.index("DispatchQueue.main.async"), enqueue.index("self.studyROIStore.applyImageRefinement("))
        self.assertLess(enqueue.index("currentROI.hasSameTrainingContent(as: storedROI)"),
                        enqueue.index("self.studyROIStore.applyImageRefinement("))
        self.assertIn("trainingRevision(for: storedROI.id) == roiRevision", enqueue)
        self.assertNotIn("applyInteractiveImageRefinement(", enqueue)
        self.assertNotIn("applyAutomaticImageRefinement(", enqueue)

    def test_successful_explicit_refinement_keeps_undo_autosave_and_training_guards(self):
        store = declaration("final class MetalStudyROIStore:", ROI)
        apply = declaration("func applyImageRefinement(", store)
        self.assertLess(apply.index("pushUndoState()"), apply.index("rois[roiIndex].applyImageRefinement("))
        self.assertIn("notifyChanged(schedulePersistence: true)", apply)
        enqueue = declaration("private func enqueueROIRefinement()", CONTROLLER)
        self.assertIn("studyROIFinalRefinementsInFlight += 1", enqueue)
        self.assertIn("self.studyROIFinalRefinementsInFlight -= 1", enqueue)
        approve = declaration("private func approveSelectedROIForTraining()", CONTROLLER)
        self.assertIn("studyROIFinalRefinementsInFlight == 0", approve)
        self.assertIn("!isStudyROIRefinementInProgress", approve)


if __name__ == "__main__":
    unittest.main()
