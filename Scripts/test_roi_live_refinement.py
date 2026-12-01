"""Read-only live-contour contracts and preview/commit lifecycle references.

Does not build, execute Swift/Metal, launch Horos, write files, or read images.
"""

from dataclasses import dataclass, field
from pathlib import Path
import unittest

from test_roi_refinement_correctness import declaration

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources/MetalViewer"
ROI = (SOURCES / "MetalStudyROI.swift").read_text()
IMAGE = (SOURCES / "MetalImageView.swift").read_text()
PANE = (SOURCES / "MetalViewerPaneView.swift").read_text()
CONTROLLER = (SOURCES / "MetalViewerWindowController.swift").read_text()
FIELD = declaration("private func randomWalkerField(", ROI)
DELIVER = declaration("private nonisolated static func deliverROIRefinementPreview(", CONTROLLER)
ENQUEUE = declaration("private func enqueueROIRefinement()", CONTROLLER)


@dataclass
class PreviewReference:
    committed: bytes = b"original"
    revision: int = 1
    generation: int = 1
    preview: tuple | None = None
    editing: bool = False
    undo: list = field(default_factory=list)
    saves: list = field(default_factory=list)
    frames: list = field(default_factory=list)

    def publish(self, token, values, source_revision=1, generation=1):
        if self.editing or source_revision != self.revision or generation != self.generation:
            return False
        self.preview = (token, source_revision, bytes(values))
        self.frames.append(self.displayed())
        return True

    def displayed(self):
        if self.preview and not self.editing and self.preview[1] == self.revision:
            return self.preview[2]
        return self.committed

    def clear(self, token=None):
        if self.preview and (token is None or token == self.preview[0]):
            self.preview = None

    def finish(self, token, result):
        current = self.preview and self.preview[0] == token and self.preview[1] == self.revision and not self.editing
        self.clear(token)
        if not current or result is None:
            return False
        self.undo.append(self.committed)
        self.committed = bytes(result)
        self.revision += 1
        self.saves.append(self.committed)
        return True


class LiveROIRefinementTests(unittest.TestCase):
    def test_passes_are_visible_without_persistence_and_final_commit_is_one_undo_step(self):
        view = PreviewReference()
        for values in (b"pass1", b"pass2", b"pass3"):
            self.assertTrue(view.publish("request", values))
            self.assertEqual(view.displayed(), values)
            self.assertEqual(view.committed, b"original")
            self.assertEqual(view.revision, 1)
            self.assertEqual(view.undo, [])
            self.assertEqual(view.saves, [])
        self.assertEqual(view.frames, [b"pass1", b"pass2", b"pass3"])
        self.assertTrue(view.finish("request", b"final"))
        self.assertEqual(view.undo, [b"original"])
        self.assertEqual(view.saves, [b"final"])
        self.assertIsNone(view.preview)
        view.committed = view.undo.pop()
        self.assertEqual(view.displayed(), b"original")

    def test_failure_after_preview_restores_original_without_new_history(self):
        view = PreviewReference()
        view.publish("request", b"pass1")
        self.assertFalse(view.finish("request", None))
        self.assertEqual(view.displayed(), b"original")
        self.assertEqual(view.undo, [])
        self.assertEqual(view.saves, [])

    def test_edit_undo_cycle_invalidates_preview_even_if_content_looks_original_again(self):
        view = PreviewReference()
        view.publish("request", b"pass1")
        view.revision += 2
        self.assertEqual(view.displayed(), b"original")
        self.assertFalse(view.publish("request", b"pass2"))
        self.assertFalse(view.finish("request", b"final"))
        self.assertEqual(view.committed, b"original")

    def test_old_completion_cannot_clear_new_preview_and_payload_is_immutable(self):
        view = PreviewReference()
        data = bytearray(b"pass1")
        view.publish("new", data)
        data[0] = ord("X")
        view.clear("old")
        self.assertEqual(view.displayed(), b"pass1")
        view.editing = True
        self.assertEqual(view.displayed(), b"original")
        self.assertFalse(view.publish("new", b"pass2"))

    def test_only_fully_accepted_steps_publish_and_shared_workspace_is_unlocked_for_delivery(self):
        accepted = FIELD[FIELD.index("energy < acceptedEnergy -"):]
        steps = ("acceptedBytes = bytes", "acceptedIterationCount += 1",
                 "if !acceptedStep { break }", "if let onAcceptedPass", "state.lock.unlock()",
                 "let shouldContinue = onAcceptedPass(progress)", "state.lock.lock()",
                 "guard shouldContinue, state.solutionGeneration == solutionGeneration")
        positions = [accepted.index(step) for step in steps]
        self.assertEqual(positions, sorted(positions))
        self.assertLess(accepted.index("guard shouldContinue"), accepted.index("solver.restoreProbabilities("))
        self.assertIn("defer { state.lock.unlock() }", FIELD)
        progress = declaration("struct MetalStudyROIRefinementProgress:", ROI)
        for name in ("acceptedPass", "maximumPasses", "voxelField", "volumeMM3"):
            self.assertIn("let " + name, progress)
        self.assertNotIn("MTLBuffer", progress)

    def test_delivery_is_main_thread_paced_but_never_waits_on_the_main_thread(self):
        self.assertIn("precondition(!Thread.isMainThread)", DELIVER)
        self.assertIn("DispatchQueue.main.async", DELIVER)
        self.assertIn("DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30.0)", DELIVER)
        self.assertIn("delivery.finish(false)", DELIVER)
        self.assertIn("delivery.finish(shouldContinue)", DELIVER)
        main_block = declaration("DispatchQueue.main.async {", DELIVER)
        self.assertNotIn("delivery.wait()", main_block)
        self.assertLess(DELIVER.index("DispatchQueue.main.async"), DELIVER.index("return delivery.wait()"))
        self.assertNotIn("Thread.sleep", DELIVER)
        delivery = declaration("private final class MetalROIRefinementPreviewDelivery:", CONTROLLER)
        wait = declaration("func wait()", delivery)
        self.assertIn("precondition(!Thread.isMainThread)", wait)
        self.assertIn("completion.wait()", wait)
        self.assertIn("lock.lock()", wait)
        callback = declaration("onAcceptedPass:", ENQUEUE)
        self.assertIn("controller: { [weak self] in self }", callback)
        self.assertNotIn("guard let self", callback)
        self.assertIn("guard let owner = controller()", DELIVER)

    def test_preview_changes_only_drawing_not_store_history_training_or_autosave(self):
        self.assertIn("var preview = sourceROI", DELIVER)
        self.assertIn("preview.applyPreviewField(progress.voxelField)", DELIVER)
        self.assertIn("preview.volumeMM3 = progress.volumeMM3", DELIVER)
        for forbidden in ("sourceStore.apply", "studyROIStore.apply", "notifyChanged(",
                          "persistenceHandler", "appendUndoState", "trainingRevisionByIdentifier"):
            self.assertNotIn(forbidden, DELIVER)
        self.assertEqual(ENQUEUE.count("self.studyROIStore.applyImageRefinement("), 1)
        self.assertIn("!isStudyROIRefinementInProgress",
                      declaration("private func approveSelectedROIForTraining()", CONTROLLER))

    def test_drawing_uses_current_preview_and_invalidates_its_contour_cache_on_each_frame(self):
        displayed = declaration("private var displayedStudyROI:", IMAGE)
        self.assertIn("preview.roi.id == selected.id", displayed)
        self.assertIn("!store.hasProvisionalEdits", displayed)
        self.assertIn("store.trainingRevision(for: selected.id) == preview.sourceRevision", displayed)
        self.assertIn("return preview.roi", displayed)
        draw = declaration("fileprivate func drawStudyROIOverlay()", IMAGE)
        self.assertIn("let roi = displayedStudyROI", draw)
        for method in ("func setStudyROIRefinementPreview(", "func clearStudyROIRefinementPreview("):
            self.assertIn("refreshStudyROIOverlay()", declaration(method, IMAGE))
        clear = declaration("func clearStudyROIRefinementPreview(", IMAGE)
        self.assertIn("preview.requestIdentifier == requestIdentifier", clear)
        refresh = declaration("func refreshStudyROIOverlay()", IMAGE)
        self.assertIn("studyROIContourCache = nil", refresh)
        self.assertIn("mprPreviewOverlayView.needsDisplay = true", refresh)

    def test_source_revision_context_and_close_events_cancel_or_clear_stale_frames(self):
        valid = declaration("private func canContinueROIRefinementPreview(", CONTROLLER)
        for guard in ("generation == studyROIRefinementGeneration", "studyROIStore === sourceStore",
                      "!sourceStore.hasProvisionalEdits",
                      "sourceStore.trainingRevision(for: sourceROI.id) == sourceRevision",
                      "current.hasSameTrainingContent(as: sourceROI)"):
            self.assertIn(guard, valid)
        self.assertEqual(DELIVER.count("canContinueROIRefinementPreview("), 2)
        self.assertIn("guard studyROIStore === store", declaration("func setStudyROIRefinementPreview(", PANE))
        self.assertIn("if studyROIStore !== store { studyROIRefinementPreview = nil }",
                      declaration("func configureStudyROI(", IMAGE))
        clear = ENQUEUE.index("clearStudyROIRefinementPreview(requestIdentifier: previewIdentifier)")
        self.assertLess(clear, ENQUEUE.index("guard generation == self.studyROIRefinementGeneration"))
        self.assertLess(clear, ENQUEUE.index("guard let result else"))
        observer = declaration("windowCloseObserver = NotificationCenter.default.addObserver(", CONTROLLER)
        self.assertIn("NSWindow.willCloseNotification", observer)
        # The observer callback is outside addObserver's argument parentheses.
        close = CONTROLLER[CONTROLLER.index("windowCloseObserver = NotificationCenter.default.addObserver("):][:550]
        self.assertIn("self.studyROIRefinementGeneration &+= 1", close)
        self.assertIn("clearStudyROIRefinementPreview()", close)
        self.assertIn("removeObserver(windowCloseObserver)", declaration("deinit {", CONTROLLER))


if __name__ == "__main__":
    unittest.main()
