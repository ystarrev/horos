"""Non-build checks for the Planar rectangle-based WL/WW command."""
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1] / "Horos/Sources/MetalViewer"
MODEL = (ROOT / "MetalViewerModels.swift").read_text()
RENDERER = (ROOT / "MetalViewerRenderer.swift").read_text()
VIEW = (ROOT / "MetalImageView.swift").read_text()
SHADER = (ROOT / "MetalShaders.metal").read_text()


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def run_swift(source, *, typecheck=False):
    swift = subprocess.check_output(["xcrun", "--find", "swiftc" if typecheck else "swift"], text=True).strip()
    sdk = subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip()
    with tempfile.TemporaryDirectory(prefix="horos-roi-window-") as directory:
        path = Path(directory) / "ROIWindow.swift"
        path.write_text(source)
        arguments = [swift, "-swift-version", "5", "-target", "arm64-apple-macosx27.0",
                     "-sdk", sdk, "-module-cache-path", "/tmp/horos-frame-module-cache"]
        arguments += ["-typecheck"] if typecheck else ["-Xfrontend", "-parse-as-library"]
        subprocess.run(arguments + [str(path)], check=True, timeout=90)


POLICY = declaration(MODEL, "enum MetalViewerROIWindow")
WINDOW = declaration(MODEL, "struct MetalViewerWindowLevel: Equatable")
SELECTION_STATE = declaration(RENDERER, "struct MetalViewerROIWindowSelectionState: Equatable")
DISPLAY_MODE = declaration(RENDERER, "enum MetalViewerDisplayMode")
REVISION_STUB = "struct SwiftDICOMFileRevision: Equatable { let cacheKey: String }\n"


class PlanarROIWindowTests(unittest.TestCase):
    def test_range_and_retina_rectangle_math(self):
        run_swift("import Foundation\nimport CoreGraphics\n" + POLICY + "\n" + WINDOW + r'''
@main struct Test {
    static func main() {
        func window(_ pixels: [Float], width: Int? = nil, height: Int = 1, rowStride: Int? = nil) -> MetalViewerWindowLevel? {
            pixels.withUnsafeBufferPointer {
                MetalViewerROIWindow.window(pixels: $0, width: width ?? pixels.count,
                                            height: height, rowStride: rowStride ?? pixels.count)
            }
        }
        precondition(window([-1000, -300, 0, 1000]) == MetalViewerWindowLevel(level: 0, width: 2000))
        precondition(window([100, 200, 300]) == MetalViewerWindowLevel(level: 200, width: 200))
        precondition(window([-300, -100]) == MetalViewerWindowLevel(level: -200, width: 200))
        precondition(window([42, 42]) == MetalViewerWindowLevel(level: 42, width: 1))
        precondition(window([0.25, 0.75]) == MetalViewerWindowLevel(level: 0.5, width: 1))
        precondition(window([.nan, -.infinity, 100, 200, .infinity]) == MetalViewerWindowLevel(level: 150, width: 100))
        precondition(window([.nan, .infinity, -.infinity]) == nil)
        precondition(window([]) == nil)
        precondition(window([1], width: 2, rowStride: 2) == nil)
        // Ignore row padding: it is neither an image pixel nor part of the range.
        precondition(window([100, 200, -9999, 300, 400, 9999], width: 2, height: 2, rowStride: 3)
                     == MetalViewerWindowLevel(level: 250, width: 300))
        precondition(window([-.greatestFiniteMagnitude, .greatestFiniteMagnitude]) == nil)

        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let size = CGSize(width: 400, height: 200)
        func rect(_ selection: CGRect, flipped: Bool = false, bounds testBounds: CGRect? = nil) -> CGRect? {
            MetalViewerROIWindow.pixelRect(selection: selection, bounds: testBounds ?? bounds, drawableSize: size, isFlipped: flipped)
        }
        precondition(rect(CGRect(x: 10, y: 20, width: 30, height: 40)) == CGRect(x: 20, y: 80, width: 60, height: 80))
        precondition(rect(CGRect(x: 10, y: 20, width: 30, height: 40), flipped: true) == CGRect(x: 20, y: 40, width: 60, height: 80))
        precondition(rect(CGRect(x: 40, y: 60, width: -30, height: -40)) == CGRect(x: 20, y: 80, width: 60, height: 80))
        precondition(rect(CGRect(x: -10, y: -20, width: 50, height: 80)) == CGRect(x: 0, y: 80, width: 80, height: 120))
        precondition(rect(CGRect(x: 200, y: 0, width: 1, height: 10)) == nil)
        precondition(rect(.zero) == nil)
        precondition(rect(bounds, bounds: .zero) == nil)
        precondition(rect(CGRect(x: 10.25, y: 20.25, width: 30, height: 40)) == CGRect(x: 20, y: 79, width: 61, height: 81))
        precondition(rect(CGRect(x: 20, y: 40, width: 30, height: 40), bounds: CGRect(x: 10, y: 20, width: 200, height: 100))
                     == CGRect(x: 20, y: 80, width: 60, height: 80))
        print("ROI range, nonfinite pixels, stride, clipping, flipped views and Retina checks passed")
    }
}
''')

    def test_new_metal_and_appkit_apis_typecheck(self):
        request = declaration(RENDERER, "private struct MetalViewerROIWindowRequest")
        capture = declaration(RENDERER, "    func captureROIWindow(")
        cancel = declaration(RENDERER, "    func cancelROIWindowCapture(")
        encode = declaration(RENDERER, "    private func encodePendingROIWindow(")
        fields = VIEW.split("    private var roiWindowCompletion:", 1)[1].split("    var patientPointPlacementHandler:", 1)[0]
        interaction = VIEW.split("    func selectROIWindow(", 1)[1].split("    override func printView(", 1)[0]
        artwork = declaration(MODEL, "enum MetalViewerMouseTool:") + "\n" + declaration(MODEL, "enum MetalViewerMouseToolArtwork")
        retry = declaration(RENDERER, "    private func failPendingFrameCapture(")
        run_swift("import MetalKit\n" + artwork + "\n" + POLICY + "\n" + WINDOW + "\n" + request
                  + "\n" + REVISION_STUB + DISPLAY_MODE + "\n" + SELECTION_STATE + r'''
struct MetalPrintFrame {}
private struct MetalViewerFrameCaptureRequest { let completion: (MetalPrintFrame?) -> Void }
final class MetalPipelineCache {
    static func shared(for device: MTLDevice) throws -> MetalPipelineCache { fatalError() }
    func renderPipeline(vertex: String, fragment: String, colorPixelFormat: MTLPixelFormat,
                        depthPixelFormat: MTLPixelFormat) throws -> MTLRenderPipelineState { fatalError() }
}
final class MetalViewerRenderFrame {
    var vertexArguments: MTL4ArgumentTable { fatalError() }
    var fragmentArguments: MTL4ArgumentTable { fatalError() }
    var encodingFailed = false
    func retainResource(_ resource: MTLResource) {}
}
final class Renderer {
    var deviceRef: MTLDevice { fatalError() }
    var renderCommandBuffer: MTL4CommandBuffer { fatalError() }
    enum Mode { case stack2D, mpr }
    var displayMode = Mode.stack2D
    var isOverlayWindowLevelActive = false
    var roiWindowSelectionState: MetalViewerROIWindowSelectionState { fatalError() }
    func prepareROIWindowSelection() {}
    func updateMPRHover(at point: CGPoint?, in bounds: CGRect) {}
    private var pendingROIWindow: MetalViewerROIWindowRequest?
    private var pendingFrameCapture: MetalViewerFrameCaptureRequest?
''' + capture + "\n" + cancel + "\n" + encode + "\n" + retry + r'''
}
final class SelectionView: MTKView {
    let renderer = Renderer()
    let mprPreviewOverlayView = NSView()
    var windowLevelInteractionAllowedHandler: (() -> Bool)?
    var sliceDragAccumulator: CGFloat = 0
    var preciseScrollSliceAccumulator: CGFloat = 0
    func updateMouseToolCursor(modifierFlags: NSEvent.ModifierFlags) {}
    private var roiWindowCompletion:''' + fields + "    func selectROIWindow(" + interaction + "\n"
                  + declaration(VIEW, "    private func consumeROIWindowScrollEvent(") + "\n}", typecheck=True)

    def test_raw_values_are_taken_before_windowing_in_both_display_paths(self):
        for marker in ("fragment float4 metalViewerFragment(", "fragment float4 metalViewerMPRFragment("):
            shader = declaration(SHADER, marker)
            self.assertLess(shader.index("if (uniforms.roiWindowTarget == 1u)"), shader.index("const float baseMinValue"))
            self.assertLess(shader.index("return float4(overlayPixelValue,"), shader.index("const float overlayMinValue"))
            outside = shader.split("if (overlayCoord.x < 0.0", 1)[1].split("const float overlayPixelValue", 1)[0]
            self.assertIn("if (uniforms.roiWindowTarget == 2u) { discard_fragment(); }", outside)
        self.assertIn("if (!insideSource) { discard_fragment(); }", declaration(SHADER, "fragment float4 metalViewerMPRFragment("))
        for marker in ("private struct MetalUniforms", "private struct MetalMPRUniforms"):
            self.assertIn("var roiWindowTarget: UInt32 = 0", declaration(RENDERER, marker))

    def test_capture_is_asynchronous_and_resources_survive_gpu_completion(self):
        capture = declaration(RENDERER, "    private func encodePendingROIWindow(")
        self.assertIn("colorPixelFormat: .r32Float", capture)
        self.assertIn("MTLClearColorMake(.nan", capture)
        self.assertIn("frame.retainResource(texture)", capture)
        self.assertIn("frame.retainResource(depth)", capture)
        self.assertIn("frame.retainResource(buffer)", capture)
        self.assertIn("copy.barrier(afterQueueStages: .fragment, beforeStages: .blit", capture)
        self.assertIn("sourceSize: MTLSize(width: regionWidth, height: regionHeight, depth: 1)", capture)
        self.assertLess(capture.index("options.addFeedbackHandler"), capture.index("MetalViewerROIWindow.window(pixels:"))
        self.assertIn("DispatchQueue.global(qos: .userInitiated).async", capture)
        self.assertIn("DispatchQueue.main.async { request.completion(window) }", capture)
        self.assertNotRegex(capture, r"waitUntilCompleted|DispatchSemaphore|Thread.sleep")
        previews = declaration(RENDERER, "    private func drawMPRPreviewPanes(")
        self.assertLess(previews.index("if imagePipeline != nil { continue }"), previews.index("let intersectionVertices"))

    def test_selection_can_cancel_without_creating_a_study_roi(self):
        selection = VIEW.split("    func selectROIWindow(", 1)[1].split("    override func printView(", 1)[0]
        self.assertIn("self.roiWindowSelectionID == identifier", selection)
        self.assertIn("renderer.cancelROIWindowCapture()", selection)
        self.assertIn("override func resignFirstResponder()", selection)
        self.assertNotIn("studyROIStore", selection)
        self.assertIn("if event.keyCode == 53 { cancelROIWindowSelection() }", VIEW)
        self.assertIn("if roiWindowOwnsMouseGesture", declaration(VIEW, "    private func dragMouseInteraction("))
        self.assertIn("if !isSelectingROIWindow { updateMouseAnnotationState", declaration(VIEW, "    override func mouseMoved("))
        self.assertIn("if !isSelectingROIWindow { renderer.updateMPRHover", declaration(VIEW, "    override func mouseExited("))
        state_change = VIEW.split("renderer.stateDidChange =", 1)[1].split("renderer.mprRotationDidChange", 1)[0]
        self.assertIn("self.cancelROIWindowSelectionIfImageChanged()", state_change)
        self.assertNotIn("self.cancelROIWindowSelection()", state_change)
        controller = (ROOT / "MetalViewerWindowController.swift").read_text()
        toolbar = (ROOT / "MetalViewerToolbarView.swift").read_text()
        self.assertIn('"ROI WL/WW", comment: ""), command: .roiWindow', toolbar)
        self.assertIn("case .roiWindow:", controller)
        self.assertIn("activePaneView.selectROIWindow", controller)
        pane = (ROOT / "MetalViewerPaneView.swift").read_text()
        self.assertIn("self.applyWindowLevel(window)", declaration(pane, "    func selectROIWindow("))
        self.assertIn("renderer.applyWindowLevel(window, asCustom: true)", pane)

    def test_glass_hint_arms_immediately_and_disappears_on_mouse_down(self):
        controller = (ROOT / "MetalViewerWindowController.swift").read_text()
        command = controller.split("        case .roiWindow:", 1)[1].split("        case .preset(", 1)[0]
        self.assertIn("activePaneView.selectROIWindow", command)
        self.assertNotIn("NSAlert", command)
        self.assertNotIn("beginSheetModal", command)
        self.assertIn("showROIWindowHint()", declaration(VIEW, "    func selectROIWindow("))
        hint = declaration(VIEW, "    private func showROIWindowHint(")
        self.assertIn("roiWindowHintView.style = .regular", hint)
        self.assertIn("roiWindowHintView.effectIsInteractive = false", hint)
        self.assertIn("mprPreviewOverlayView.addSubview(roiWindowHintView)", hint)
        self.assertIn("cellSize(forBounds:", hint)
        overlay = declaration(VIEW, "private final class MetalMPRPreviewOverlayView")
        hit_test = declaration(overlay, "    override func hitTest(")
        self.assertIn("!owner.isSelectingROIWindow", hit_test)
        self.assertIn("return nil", hit_test)
        mouse_down = declaration(VIEW, "    private func beginMouseInteraction(")
        selection = mouse_down.split("        if roiWindowOwnsMouseGesture {", 1)[1]
        self.assertLess(selection.index("roiWindowHintView.isHidden = true"), selection.index("roiWindowAnchor = dragAnchor"))
        self.assertLess(mouse_down.index("roiWindowOwnsMouseGesture = isSelectingROIWindow"),
                        mouse_down.index("interactionEventHandler?()"))
        self.assertIn("roiWindowHintView.isHidden = true", declaration(VIEW, "    private func clearROIWindowSelection("))

    def test_selection_survives_status_updates_but_not_different_image_geometry(self):
        sampling = declaration(RENDERER, "    var roiWindowSelectionState:")
        invalidation = declaration(VIEW, "    private func cancelROIWindowSelectionIfImageChanged(")
        planes = declaration(RENDERER, "private enum MetalMPRPlane:").replace("private ", "")
        pivots = "\n".join(
            next(line for line in RENDERER.splitlines() if line.startswith(f"    private var {name} ="))
            .replace("private ", "")
            for name in ("mprAxialTiltPivot", "mprCoronalTiltPivot", "mprSagittalTiltPivot")
        )
        run_swift("import Foundation\nimport simd\n" + REVISION_STUB + DISPLAY_MODE + "\n" + planes
                  + "\n" + SELECTION_STATE + r'''
final class Pix {}
struct Pixels { var fileRevision: SwiftDICOMFileRevision? }
final class Renderer {
    var currentPix: Pix? = Pix()
    var overlayPixList = [Pix()]
    var currentSlicePixels: Pixels? = Pixels(fileRevision: SwiftDICOMFileRevision(cacheKey: "original"))
    var displayMode = MetalViewerDisplayMode.stack2D
    var isOverlayWindowLevelActive = false
    var zoomScale: Float = 1
    var panOffset = SIMD2<Float>.zero
    var stackRotationRadians: Float = 0
    var mprRotation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
    var mprPlaneVoxel = SIMD3<Float>.zero
    var mprAxialTilt = SIMD2<Float>.zero
    var mprCoronalTilt = SIMD2<Float>.zero
    var mprSagittalTilt = SIMD2<Float>.zero
''' + pivots + r'''
    var mprPreviewWidthFraction: Double = 0.25
    var baseVolumeDimensions = SIMD3<Int>(repeating: 100)
    var mpr3DPanOffsets: [MetalMPRPlane: SIMD2<Float>] = [:]
    var fixedVoxelToWorld = matrix_identity_float4x4
    var movingWorldToVoxel = matrix_identity_float4x4
    var overlayTranslationWorld = SIMD3<Float>.zero
    var overlayRotationRadians = SIMD3<Float>.zero
    var movingRotationCenterWorld = SIMD3<Float>.zero
    var registrationProgress: Float = 0
    var hoveredMPRPlane: MetalMPRPlane?
    var aspect: Float = 1
    func stackDisplayAspectRatio() -> Float { aspect }
''' + sampling + r'''
}
final class Selection {
    let renderer = Renderer()
    var roiWindowImageState: MetalViewerROIWindowSelectionState?
    var cancellations = 0
    func arm() { roiWindowImageState = renderer.roiWindowSelectionState }
    func cancelROIWindowSelection() { roiWindowImageState = nil; cancellations += 1 }
''' + invalidation.replace("private ", "") + r'''
}
@main struct Test {
    static func main() {
        let selection = Selection()
        let renderer = selection.renderer
        selection.arm()
        renderer.registrationProgress = 0.7
        renderer.hoveredMPRPlane = .sagittal
        selection.cancelROIWindowSelectionIfImageChanged()
        precondition(selection.cancellations == 0)
        func changed(_ mutate: () -> Void) {
            selection.arm()
            let before = selection.cancellations
            mutate()
            selection.cancelROIWindowSelectionIfImageChanged()
            precondition(selection.cancellations == before + 1)
        }
        changed { renderer.currentPix = Pix() }
        changed { renderer.currentSlicePixels?.fileRevision = SwiftDICOMFileRevision(cacheKey: "replaced") }
        changed { renderer.zoomScale = 2 }
        changed { renderer.panOffset.x = 3 }
        changed { renderer.stackRotationRadians = 0.2 }
        changed { renderer.aspect = 1.5 }
        changed { renderer.displayMode = .mpr }
        changed { renderer.mprPlaneVoxel.z = 4 }
        changed { renderer.mprAxialTilt.x = 0.1 }
        changed { renderer.mprAxialTiltPivot.y = 2 }
        changed { renderer.mprCoronalTiltPivot.x = 3 }
        changed { renderer.mprSagittalTiltPivot.y = 4 }
        changed { renderer.fixedVoxelToWorld.columns.3.x = 3 }
        changed { renderer.mprRotation = simd_quatf(angle: 0.3, axis: SIMD3<Float>(0, 0, 1)) }
        changed { renderer.mpr3DPanOffsets[.axial] = SIMD2(2, 3) }
        changed { renderer.mprPreviewWidthFraction = 0.3 }
        changed { renderer.displayMode = .mpr3D }
        changed { renderer.isOverlayWindowLevelActive = true }
        changed { renderer.overlayPixList = [Pix()] }
        changed { renderer.overlayTranslationWorld.x = 1 }
        changed { renderer.overlayRotationRadians.y = 0.2 }
        changed { renderer.movingWorldToVoxel.columns.3.z = 5 }
        print("ROI selection ignores status changes and rejects stale image, target and geometry")
    }
}
''')
        finish = declaration(VIEW, "    private func finishROIWindowSelection(")
        self.assertLess(finish.index("self.cancelROIWindowSelectionIfImageChanged()"),
                        finish.index("guard self.roiWindowSelectionID == identifier"))
        self.assertIn("roiWindowImageState = nil", declaration(VIEW, "    private func clearROIWindowSelection("))

    def test_capture_failure_and_replacement_complete_once_without_timer_retries(self):
        request = declaration(RENDERER, "private struct MetalViewerROIWindowRequest").replace("private ", "")
        methods = "\n".join(declaration(RENDERER, marker).replace("private ", "") for marker in (
            "    func captureROIWindow(", "    func cancelROIWindowCapture(",
            "    private func failPendingFrameCapture(",
        ))
        run_swift("import Foundation\nimport CoreGraphics\n" + POLICY + "\n" + WINDOW + "\n" + request + r'''
struct MetalPrintFrame {}
struct MetalViewerFrameCaptureRequest { let completion: (MetalPrintFrame?) -> Void }
final class MTKView {
    let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
    let drawableSize = CGSize(width: 200, height: 200)
    let isFlipped = false
    func draw() {}
}
final class Renderer {
    var pendingROIWindow: MetalViewerROIWindowRequest?
    var pendingFrameCapture: MetalViewerFrameCaptureRequest?
    let isOverlayWindowLevelActive = false
''' + methods + r'''
}
@main struct Test {
    static func main() {
        let renderer = Renderer()
        let view = MTKView()
        var completions = 0
        func capture() {
            renderer.captureROIWindow(in: view, selection: CGRect(x: 10, y: 10, width: 20, height: 20)) { _ in
                completions += 1
            }
        }
        capture()
        precondition(renderer.pendingROIWindow != nil && completions == 0)
        renderer.failPendingFrameCapture()
        precondition(renderer.pendingROIWindow == nil && completions == 1)
        renderer.failPendingFrameCapture()
        precondition(completions == 1)

        // Replacing a pending request completes the previous one, not the new one.
        capture()
        capture()
        precondition(renderer.pendingROIWindow != nil && completions == 2)
        renderer.cancelROIWindowCapture()
        precondition(renderer.pendingROIWindow == nil && completions == 3)
        renderer.cancelROIWindowCapture()
        precondition(completions == 3)
        print("ROI capture failure, cancellation and replacement finish once without timer retries")
    }
}
''')
        for marker in ("    func draw(in view:", "    private func drawMPR(in", "    private func drawMPR3D(in"):
            self.assertIn("failPendingFrameCapture()", declaration(RENDERER, marker))
        retry = declaration(RENDERER, "    private func failPendingFrameCapture(")
        self.assertNotRegex(retry, r"asyncAfter|retryCount|Thread.sleep|waitUntilCompleted|DispatchSemaphore")

    def test_roi_scroll_events_cannot_cancel_selection_or_move_slices(self):
        scroll = declaration(VIEW, "    override func scrollWheel(").replace("override ", "")
        finish = declaration(VIEW, "    private func finishROIWindowSelection(").replace("private ", "")
        marker = "    private func consumeROIWindowScrollEvent("
        gate = declaration(VIEW, marker).replace("private ", "")
        run_swift("import Foundation\nimport CoreGraphics\n" + POLICY + "\n" + WINDOW + r'''
enum NSSound { static func beep() { preconditionFailure("ROI capture failed") } }
final class Overlay { var needsDisplay = false }
struct NSEvent {
    struct Phase: OptionSet {
        let rawValue: Int
        static let began = Phase(rawValue: 1)
        static let changed = Phase(rawValue: 2)
        static let ended = Phase(rawValue: 4)
        static let cancelled = Phase(rawValue: 8)
    }
    var locationInWindow = CGPoint.zero
    var scrollingDeltaY: CGFloat = 72
    var scrollingDeltaX: CGFloat = 0
    var phase: Phase = []
    var momentumPhase: Phase = []
    var hasPreciseScrollingDeltas = true
}
final class Renderer {
    enum Mode {
        case stack2D, mpr
        var isMPRLike: Bool { self == .mpr }
    }
    var displayMode = Mode.stack2D
    var pixList = Array(0..<100)
    var captured: ((MetalViewerWindowLevel?) -> Void)?
    func captureROIWindow(in view: Selection, selection: CGRect,
                          completion: @escaping (MetalViewerWindowLevel?) -> Void) { captured = completion }
    func mprSlicePlaneAxis(at point: CGPoint, in bounds: CGRect) -> Int? { 0 }
}
final class Selection {
    let renderer = Renderer()
    var isSelectingROIWindow = true
    var roiWindowOwnsMouseGesture = false
    var roiWindowSuppressesScrollContinuation = false
    var isComputingROIWindow = false
    var roiWindowSelectionID: UUID? = UUID()
    var roiWindowAnchor: CGPoint? = .zero
    var roiWindowRect: CGRect? = CGRect(x: 5, y: 5, width: 20, height: 20)
    var roiWindowCompletion: ((MetalViewerWindowLevel?) -> Void)?
    var windowLevelInteractionAllowedHandler: (() -> Bool)?
    let mprPreviewOverlayView = Overlay()
    var preciseScrollSliceAccumulator: CGFloat = 0
    var mouseAnnotationPoint: CGPoint?
    var interactionEventHandler: (() -> Void)?
    let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
    static let preciseScrollPointsPerSlice: CGFloat = 18
    static let momentumScrollPointsPerSlice: CGFloat = 60
    static func stackMomentumPointsPerSlice(sliceCount: Int) -> CGFloat { 60 }
    var cancellations = 0
    var sliceSteps = 0
    var zooms = 0
    func cancelROIWindowSelection() { cancellations += 1; isSelectingROIWindow = false }
    func clearROIWindowSelection() { isSelectingROIWindow = false; roiWindowSelectionID = nil }
    func cancelROIWindowSelectionIfImageChanged() {}
    func updateROIWindowRectangle(to point: CGPoint) {}
    func convert(_ point: CGPoint, from: Any?) -> CGPoint { point }
    func updateMouseAnnotationState(from point: CGPoint) {}
    func zoomFromScrollWheel(delta: CGFloat) { zooms += 1 }
    func stepThroughCurrentMode(by delta: Int, event: NSEvent, at point: CGPoint) { sliceSteps += delta }
''' + gate + "\n" + scroll + "\n" + finish + r'''
}
@main struct Test {
    static func main() {
        let selection = Selection()
        // Wheel events can arrive while drawing and while the GPU calculates the range.
        selection.preciseScrollSliceAccumulator = 17
        selection.scrollWheel(with: NSEvent(phase: .changed))
        precondition(selection.isSelectingROIWindow, "Scroll cancelled ROI selection")
        precondition(selection.sliceSteps == 0 && selection.cancellations == 0)
        precondition(selection.preciseScrollSliceAccumulator == 0)
        selection.scrollWheel(with: NSEvent(momentumPhase: .began))
        precondition(selection.sliceSteps == 0)

        var appliedWindow: MetalViewerWindowLevel?
        var presetTitle = "Auto"
        selection.roiWindowCompletion = { window in
            appliedWindow = window
            presetTitle = "ROI WL/WW"
        }
        selection.finishROIWindowSelection(at: CGPoint(x: 25, y: 25))
        precondition(selection.isComputingROIWindow && selection.renderer.captured != nil)
        selection.scrollWheel(with: NSEvent(phase: .changed))
        selection.scrollWheel(with: NSEvent(momentumPhase: .changed))
        let expected = MetalViewerWindowLevel(level: 150, width: 100)
        selection.renderer.captured?(expected)
        precondition(appliedWindow == expected && presetTitle == "ROI WL/WW")
        precondition(!selection.isSelectingROIWindow && !selection.isComputingROIWindow)

        // A successful capture clears selection, but does not start a new scroll gesture.
        selection.scrollWheel(with: NSEvent(phase: .changed))
        selection.scrollWheel(with: NSEvent(momentumPhase: .changed))
        selection.scrollWheel(with: NSEvent(momentumPhase: .ended))
        precondition(selection.sliceSteps == 0 && selection.cancellations == 0)
        selection.scrollWheel(with: NSEvent(phase: .began))
        precondition(selection.sliceSteps == 4)
        selection.scrollWheel(with: NSEvent(phase: .changed))
        precondition(selection.sliceSteps == 8)

        // Cancellation must still consume the rest of the held ROI mouse gesture.
        selection.roiWindowOwnsMouseGesture = true
        selection.scrollWheel(with: NSEvent(phase: .began))
        precondition(selection.sliceSteps == 8)
        selection.roiWindowOwnsMouseGesture = false
        // Ordinary wheels without gesture phases must keep working, with no timeout.
        selection.scrollWheel(with: NSEvent(hasPreciseScrollingDeltas: false))
        precondition(selection.sliceSteps == 9 && selection.cancellations == 0)
        print("ROI drag/capture, momentum tails, cancelled drags and fresh wheel gestures passed")
    }
}
''')
        wheel = declaration(VIEW, "    override func scrollWheel(")
        self.assertLess(wheel.index("consumeROIWindowScrollEvent(event)"), wheel.index("interactionEventHandler?()"))
        self.assertNotIn("cancelROIWindowSelection()", wheel)
        magnify = declaration(VIEW, "    override func magnify(")
        self.assertLess(magnify.index("guard !isSelectingROIWindow, !roiWindowOwnsMouseGesture"),
                        magnify.index("renderer.zoom("))

    def test_selection_keeps_displayed_slice_when_an_old_load_completes(self):
        methods = "\n".join(declaration(RENDERER, marker).replace("private ", "") for marker in (
            "    func prepareROIWindowSelection(", "    private func cancelPendingSliceLoads(",
            "    private func requestScrollSlice(",
        ))
        run_swift("import Foundation\n" + r'''
struct Pixels { let fileRevision = 1 }
struct MetalPreparedStackSlice { let pixels = Pixels() }
struct Entry { let sourceRevisions: [String: Int] = [:] }
final class Pix { let srcFile: String? = nil }
final class Loader {
    var completions: [(MetalPreparedStackSlice?) -> Void] = []
    var cancellations = 0
    func cancel() { cancellations += 1 }
    func request(index: Int, pixList: [Pix], device: Int, volume: Entry?,
                 completion: @escaping (MetalPreparedStackSlice?) -> Void) {
        completions.append(completion)
    }
}
final class Renderer {
    enum Mode { case stack2D, mpr }
    var displayMode = Mode.stack2D
    var pixList = (0..<10).map { _ in Pix() }
    let deviceRef = 0
    let scrollSliceLoader = Loader()
    var stackVolumeTextureEntry: Entry?
    var overlayVolumeTexture: Int?
    var sliceRequestGeneration: UInt64 = 0
    var requestedSliceIndex: Int?
    var failedSliceIndex: Int?
    var currentSliceIndex = 3
    var sliceLoadFailureMessage: String?
    var stateDidChange: ((String) -> Void)?
    let stateDescription = ""
    var loads = 0
    func loadSlice(at index: Int, prepared: MetalPreparedStackSlice) { loads += 1 }
''' + methods + r'''
}
@main struct Test {
    static func main() {
        let renderer = Renderer()
        renderer.requestScrollSlice(at: 7)
        let oldCompletion = renderer.scrollSliceLoader.completions[0]
        let generation = renderer.sliceRequestGeneration
        renderer.prepareROIWindowSelection()
        precondition(renderer.currentSliceIndex == 3 && renderer.requestedSliceIndex == nil)
        precondition(renderer.sliceRequestGeneration != generation)
        oldCompletion(MetalPreparedStackSlice())
        precondition(renderer.currentSliceIndex == 3 && renderer.loads == 0,
                     "An old scroll completion replaced the ROI image")
        // Navigation after the ROI still uses the normal asynchronous loader.
        renderer.requestScrollSlice(at: 8)
        renderer.scrollSliceLoader.completions[1](MetalPreparedStackSlice())
        precondition(renderer.currentSliceIndex == 8 && renderer.loads == 1)

        let mpr = Renderer()
        mpr.displayMode = .mpr
        mpr.requestedSliceIndex = 6
        mpr.prepareROIWindowSelection()
        precondition(mpr.requestedSliceIndex == 6 && mpr.scrollSliceLoader.cancellations == 0)
        print("ROI selection rejects old slice loads, preserves the visible image and allows fresh navigation")
    }
}
''')
        arm = declaration(VIEW, "    func selectROIWindow(")
        self.assertLess(arm.index("renderer.prepareROIWindowSelection()"), arm.index("roiWindowImageState ="))
        self.assertIn("preciseScrollSliceAccumulator = 0", arm)
        self.assertIn("sliceDragAccumulator = 0", arm)


if __name__ == "__main__":
    unittest.main()
