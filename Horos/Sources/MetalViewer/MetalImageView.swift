import AppKit
import MetalKit
import simd

private struct MetalLegacyROI {
    enum Kind: String {
        case line
        case rectangle
        case oval
        case openPolygon
        case closedPolygon
        case angle
        case text
        case arrow
        case point
        case brush
        case layer
        case polyline
    }

    let sliceIndex: Int
    let kind: Kind
    let name: String
    let comments: String
    let points: [CGPoint]
    let rect: CGRect
    let color: NSColor
    let thickness: CGFloat
    let isSpline: Bool
    let displaysText: Bool
    let textLines: [String]
    let maskRect: CGRect?
    let maskData: Data?
    let maskImage: CGImage?
    let layerImage: NSImage?

    init?(dictionary: [String: Any]) {
        guard let sliceIndex = Self.number(dictionary["sliceIndex"])?.intValue,
              let kindName = dictionary["kind"] as? String,
              let kind = Kind(rawValue: kindName) else {
            return nil
        }

        self.sliceIndex = sliceIndex
        self.kind = kind
        name = dictionary["name"] as? String ?? ""
        comments = dictionary["comments"] as? String ?? ""

        let coordinates = (dictionary["points"] as? [Any] ?? []).compactMap(Self.number)
        var points: [CGPoint] = []
        points.reserveCapacity(coordinates.count / 2)
        for index in stride(from: 0, to: coordinates.count - 1, by: 2) {
            points.append(CGPoint(x: coordinates[index].doubleValue, y: coordinates[index + 1].doubleValue))
        }
        self.points = points

        let x = Self.number(dictionary["rectX"])?.doubleValue ?? 0
        let y = Self.number(dictionary["rectY"])?.doubleValue ?? 0
        let width = Self.number(dictionary["rectWidth"])?.doubleValue ?? 0
        let height = Self.number(dictionary["rectHeight"])?.doubleValue ?? 0
        if kind == .oval {
            // Legacy oval ROIs store their center in rect.origin and radii in rect.size.
            rect = CGRect(
                x: x - abs(width),
                y: y - abs(height),
                width: abs(width) * 2,
                height: abs(height) * 2
            )
        } else {
            rect = CGRect(
                x: min(x, x + width),
                y: min(y, y + height),
                width: abs(width),
                height: abs(height)
            )
        }

        let red = Self.number(dictionary["red"])?.doubleValue ?? 1
        let green = Self.number(dictionary["green"])?.doubleValue ?? 1
        let blue = Self.number(dictionary["blue"])?.doubleValue ?? 0
        let alpha = Self.number(dictionary["alpha"])?.doubleValue ?? 1
        color = NSColor(
            calibratedRed: min(max(red, 0), 1),
            green: min(max(green, 0), 1),
            blue: min(max(blue, 0), 1),
            alpha: min(max(alpha, 0), 1)
        )
        thickness = max(CGFloat(Self.number(dictionary["thickness"])?.doubleValue ?? 1), 1)
        isSpline = Self.number(dictionary["spline"])?.boolValue ?? false
        displaysText = Self.number(dictionary["displayText"])?.boolValue ?? true
        textLines = dictionary["textLines"] as? [String] ?? []

        if let maskWidth = Self.number(dictionary["maskWidth"])?.intValue,
           let maskHeight = Self.number(dictionary["maskHeight"])?.intValue,
           maskWidth > 0,
           maskHeight > 0,
           let data = Self.data(dictionary["maskData"]),
           data.count >= maskWidth * maskHeight,
           let provider = CGDataProvider(data: data as CFData) {
            let originX = Self.number(dictionary["maskOriginX"])?.doubleValue ?? 0
            let originY = Self.number(dictionary["maskOriginY"])?.doubleValue ?? 0
            maskRect = CGRect(
                x: CGFloat(originX),
                y: CGFloat(originY),
                width: CGFloat(maskWidth),
                height: CGFloat(maskHeight)
            )
            maskData = Data(data.prefix(maskWidth * maskHeight))
            maskImage = CGImage(
                maskWidth: maskWidth,
                height: maskHeight,
                bitsPerComponent: 8,
                bitsPerPixel: 8,
                bytesPerRow: maskWidth,
                provider: provider,
                decode: [1, 0],
                shouldInterpolate: false
            )
        } else {
            maskRect = nil
            maskData = nil
            maskImage = nil
        }

        if let data = Self.data(dictionary["layerImageData"]) {
            layerImage = NSImage(data: data)
        } else {
            layerImage = nil
        }
    }

    private static func number(_ value: Any?) -> NSNumber? {
        value as? NSNumber
    }

    private static func data(_ value: Any?) -> Data? {
        if let data = value as? Data {
            return data
        }
        return (value as? NSData).map { Data(referencing: $0) }
    }
}

private final class MetalMPRPreviewOverlayView: NSView {
    weak var owner: MetalImageView?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let owner else {
            return
        }
        defer { owner.drawROIWindowSelection(in: self) }

        owner.drawLegacyROIOverlay()

        guard owner.renderer.displayMode.isMPRLike,
              let layout = owner.renderer.mprPreviewOverlayLayout(in: bounds) else {
            return
        }

        if layout.dividerRect.width > 0, layout.dividerRect.height > 0 {
            NSColor(calibratedWhite: 0.18, alpha: 0.9).setFill()
            layout.dividerRect.fill()
            NSColor(calibratedWhite: 0.55, alpha: 0.8).setFill()
            CGRect(x: layout.dividerRect.midX - 0.5, y: layout.dividerRect.minY, width: 1, height: layout.dividerRect.height).fill()
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor(calibratedWhite: 0.95, alpha: 0.95),
            .shadow: {
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.85)
                shadow.shadowBlurRadius = 3
                shadow.shadowOffset = .zero
                return shadow
            }(),
        ]

        for pane in layout.previewPanes {
            if let borderColor = pane.borderColor {
                let backingScale = max(window?.backingScaleFactor ?? 1, 1)
                let pixelWidth = 1 / backingScale
                let outerBorderClearance: CGFloat = 4
                var borderRect = pane.rect
                if borderRect.minX <= bounds.minX {
                    borderRect.origin.x += outerBorderClearance
                    borderRect.size.width -= outerBorderClearance
                }
                if borderRect.maxX >= bounds.maxX {
                    borderRect.size.width -= outerBorderClearance
                }
                if borderRect.minY <= bounds.minY {
                    borderRect.origin.y += outerBorderClearance
                    borderRect.size.height -= outerBorderClearance
                }
                if borderRect.maxY >= bounds.maxY {
                    borderRect.size.height -= outerBorderClearance
                }
                borderRect = borderRect.insetBy(dx: pixelWidth * 0.5, dy: pixelWidth * 0.5)
                let path = NSBezierPath(rect: borderRect)
                path.lineWidth = pixelWidth
                borderColor.setStroke()
                path.stroke()
            }

            drawLabel(pane.left, at: CGPoint(x: pane.rect.minX + 8, y: pane.rect.midY), alignment: .left, attributes: attributes)
            drawLabel(pane.right, at: CGPoint(x: pane.rect.maxX - 8, y: pane.rect.midY), alignment: .right, attributes: attributes)
            drawLabel(pane.top, at: CGPoint(x: pane.rect.midX, y: pane.rect.minY + 8), alignment: .center, attributes: attributes)
            drawLabel(pane.bottom, at: CGPoint(x: pane.rect.midX, y: pane.rect.maxY - 8), alignment: .center, attributes: attributes)
        }

        owner.drawStudyROIOverlay()
        if let drawOverlay = owner.sliceOverlayDrawHandler {
            // Slice geometry uses the unflipped MTKView; annotation drawing is flipped.
            let flip = owner.isFlipped != isFlipped
            let slices = owner.renderer.mprROISliceGeometries(in: owner.bounds).map { slice in
                MetalMPRROISliceGeometry(
                    planeRawValue: slice.planeRawValue,
                    imageRect: convert(slice.imageRect, from: owner),
                    topLeftWorld: flip ? slice.bottomLeftWorld : slice.topLeftWorld,
                    topRightWorld: flip ? slice.bottomRightWorld : slice.topRightWorld,
                    bottomLeftWorld: flip ? slice.topLeftWorld : slice.bottomLeftWorld,
                    bottomRightWorld: flip ? slice.topRightWorld : slice.bottomRightWorld
                )
            }
            drawOverlay(slices)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let owner,
              !owner.isSelectingROIWindow,
              owner.renderer.displayMode.isMPRLike,
              let layout = owner.renderer.mprPreviewOverlayLayout(in: bounds),
              layout.dividerRect.width > 0,
              layout.dividerRect.insetBy(dx: -5, dy: 0).contains(point) else {
            return nil
        }
        return self
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let owner,
              !owner.isSelectingROIWindow,
              owner.renderer.displayMode.isMPRLike,
              let layout = owner.renderer.mprPreviewOverlayLayout(in: bounds) else {
            return
        }
        if layout.dividerRect.width > 0 {
            addCursorRect(layout.dividerRect.insetBy(dx: -5, dy: 0), cursor: .resizeLeftRight)
        }
    }

    override func mouseDown(with event: NSEvent) {
        owner?.beginMPRPreviewDividerDrag(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        owner?.dragMPRPreviewDivider(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        owner?.endMPRPreviewDividerDrag(with: event)
    }

    private enum LabelAlignment {
        case left
        case right
        case center
    }

    private func drawLabel(
        _ label: String,
        at point: CGPoint,
        alignment: LabelAlignment,
        attributes: [NSAttributedString.Key: Any]
    ) {
        let attributed = NSAttributedString(string: label, attributes: attributes)
        let size = attributed.size()
        let originX: CGFloat
        switch alignment {
        case .left:
            originX = point.x
        case .right:
            originX = point.x - size.width
        case .center:
            originX = point.x - size.width * 0.5
        }

        attributed.draw(at: CGPoint(x: originX, y: point.y - size.height * 0.5))
    }
}

final class MetalImageView: MTKView {
    struct MouseAnnotationState {
        let pixelPoint: CGPoint
        let pixelValue: Float
        let dicomPoint: SIMD3<Float>
    }

    private var dragAnchor: NSPoint = .zero
    private var wlAnchor: Float = 0
    private var wwAnchor: Float = 0
    private var panAnchor = SIMD2<Float>(repeating: 0)
    private var activeMPRPanAxis: Int?
    private var activeMouseButton: MetalViewerMouseButton = .left
    private var activeMouseTool: MetalViewerMouseTool = .windowLevel
    private var mprDragMode: MPRDragMode = .none
    private var mprScrollAxisOverride: Int?
    private var isDraggingMPRPreviewDivider = false
    private var didChangeWindowLevelDuringDrag = false
    private var didDragMouseInteraction = false
    private var sliceDragAccumulator: CGFloat = 0
    private var trackingAreaRef: NSTrackingArea?
    private var preciseScrollSliceAccumulator: CGFloat = 0
    private let mprPreviewOverlayView = MetalMPRPreviewOverlayView(frame: .zero)
    private var measurements: [MetalViewerMeasurement] = []
    private var activeMeasurementIdentifier: String?
    private var selectedMeasurementIdentifier: String?
    private var activeMeasurementDragMode: MeasurementDragMode?
    private var activeTumourSeedDeletion = false
    private var studyROIStore: MetalStudyROIStore?
    private var studyROIEditingMode: MetalStudyROIEditingMode = .inactive
    private var studyROISourceSeriesIdentifier = ""
    private var studyROISourceStudyIdentifier = ""
    private var studyROIFrameOfReferenceUID = ""
    private var studyROICurrentToCanonicalTransform = matrix_identity_float4x4
    private var legacyROIsBySlice: [Int: [MetalLegacyROI]] = [:]
    private var studyROIProjectionAvailable = true
    private var activeStudyROIGesture: StudyROIGesture = .none
    private var studyROIContourCache: StudyROIContourCache?
    private var studyROIRefinementPreview: StudyROIRefinementPreview?
    private var contourDraft: MetalStudyROIContourDraft?
    private var contourPreviewROI: MetalStudyROI?
    private var contourPreviewCache: StudyROIContourCache?
    private static let contourPanelSize = CGSize(width: 320, height: 108)
    private let contourControls = MetalStudyROIContourControls(frame: CGRect(origin: .zero, size: MetalImageView.contourPanelSize))
    private var contourROIGeneration = 0
    private var isBuildingContourROI = false
    private var isCommittingContourROI = false
    private var contourROICancellation: MetalStudyROIConstructionCancellation?
    private var contourROIError: String?
    private static let contourROIBuildQueue = DispatchQueue(label: "org.horosproject.horos.roi-contour-seed", qos: .userInitiated)

    private struct StudyROIRefinementPreview {
        let requestIdentifier: UUID
        let sourceRevision: UInt64
        let roi: MetalStudyROI
    }

    private var displayedStudyROI: MetalStudyROI? {
        guard let store = studyROIStore, let selected = store.selectedROI else { return nil }
        guard let preview = studyROIRefinementPreview, preview.roi.id == selected.id,
              !store.hasProvisionalEdits,
              store.trainingRevision(for: selected.id) == preview.sourceRevision else { return selected }
        return preview.roi
    }

    private enum StudyROIGesture {
        case none
        case sphere(identifier: UUID, center: SIMD3<Double>)
        case contourStroke(slice: MetalMPRROISliceGeometry, points: [SIMD3<Double>])
        case contourDepth(slice: MetalMPRROISliceGeometry, start: Double, limit: ContourDepthLimit)
        case translating(identifier: UUID, start: SIMD3<Double>, hasMoved: Bool)
        case pendingAnchorPlacement(identifier: UUID)
        case movingAnchor(identifier: UUID, anchorIndex: Int, hasMoved: Bool)
        case deletingAnchor(identifier: UUID, anchorIndex: Int)
    }

    private enum ContourDepthLimit { case lower, upper, range }

    private struct StudyROIContourCache {
        let storeRevision: Int
        let roiIdentifier: UUID
        let slices: [MetalMPRROISliceGeometry]
        let segments: [MetalStudyROIContourSegment]
    }

    private enum MeasurementHitComponent {
        case startHandle
        case endHandle
        case label
        case line
    }

    private struct MeasurementHit {
        let identifier: String
        let component: MeasurementHitComponent
    }

    private enum MeasurementDragMode {
        case create
        case startHandle
        case endHandle
        case label(startPoint: CGPoint, startOffset: CGPoint)
        case selectOnly
    }

    private enum MPRDragMode {
        case none
        case rotate
        case pan
        case plane
        case planeTilt
        case previewPlane
    }

    private struct MPRLineCursorKey: Equatable {
        let interaction: MetalMPRPreviewLineInteraction
        let lineAngleBucket: Int
        let actionAngleBucket: Int
    }

    private var mprLineCursorCache: (key: MPRLineCursorKey, cursor: NSCursor)?
    private var mprLineCursorContinuousAngle: CGFloat?

    private static let mprLineCursorAngleBucketsPerTurn = 1440

    private func mprLineCursor(for pointer: MetalMPRPreviewLinePointer) -> NSCursor {
        let lineAngle: CGFloat
        if pointer.interaction == .tilt,
           let actionAngleRadians = pointer.actionAngleRadians {
            lineAngle = actionAngleRadians
        } else {
            lineAngle = Self.mprLineCursorLineAngle(
                pointer.lineAngleRadians,
                closestTo: mprLineCursorContinuousAngle
            )
        }
        mprLineCursorContinuousAngle = lineAngle
        let key = Self.mprLineCursorKey(for: pointer, lineAngleRadians: lineAngle)
        if let cached = mprLineCursorCache, cached.key == key {
            return cached.cursor
        }

        let cursorLineAngle = Self.mprLineCursorLineAngle(for: key)
        let actionAngle = Self.mprLineCursorActionAngle(for: key)
        let cursor: NSCursor
        switch key.interaction {
        case .move:
            cursor = Self.makeMPRLineMoveCursor(
                lineAngleRadians: cursorLineAngle,
                translationAngleRadians: actionAngle
            )
        case .tilt:
            cursor = Self.makeMPRLineTiltCursor(
                lineAngleRadians: cursorLineAngle,
                radiusAngleRadians: actionAngle
            )
        }

        mprLineCursorCache = (key, cursor)
        return cursor
    }

    private static func mprLineCursorKey(
        for pointer: MetalMPRPreviewLinePointer,
        lineAngleRadians: CGFloat
    ) -> MPRLineCursorKey {
        let lineAngle = normalizedMPRLineCursorFullTurnAngle(lineAngleRadians)
        let actionAngle: CGFloat
        switch pointer.interaction {
        case .move:
            actionAngle = lineAngle + CGFloat.pi * 0.5
        case .tilt:
            actionAngle = pointer.actionAngleRadians ?? lineAngle
        }
        return MPRLineCursorKey(
            interaction: pointer.interaction,
            lineAngleBucket: mprLineCursorLineAngleBucket(lineAngle),
            actionAngleBucket: mprLineCursorActionAngleBucket(actionAngle)
        )
    }

    private static func mprLineCursorLineAngle(for key: MPRLineCursorKey) -> CGFloat {
        CGFloat(key.lineAngleBucket) * CGFloat.pi * 2 / CGFloat(mprLineCursorAngleBucketsPerTurn)
    }

    private static func mprLineCursorActionAngle(for key: MPRLineCursorKey) -> CGFloat {
        CGFloat(key.actionAngleBucket) * CGFloat.pi * 2 / CGFloat(mprLineCursorAngleBucketsPerTurn)
    }

    private static func mprLineCursorLineAngleBucket(_ angle: CGFloat) -> Int {
        mprLineCursorActionAngleBucket(angle)
    }

    private static func mprLineCursorLineAngle(_ angle: CGFloat, closestTo reference: CGFloat?) -> CGFloat {
        let baseAngle = normalizedMPRLineCursorHalfTurnAngle(angle)
        guard let reference else {
            return baseAngle
        }
        return baseAngle + ((reference - baseAngle) / CGFloat.pi).rounded() * CGFloat.pi
    }

    private static func mprLineCursorActionAngleBucket(_ angle: CGFloat) -> Int {
        let normalizedAngle = normalizedMPRLineCursorFullTurnAngle(angle)
        let bucketScale = CGFloat(mprLineCursorAngleBucketsPerTurn) / (CGFloat.pi * 2)
        return Int((normalizedAngle * bucketScale).rounded()) % mprLineCursorAngleBucketsPerTurn
    }

    private static func normalizedMPRLineCursorHalfTurnAngle(_ angle: CGFloat) -> CGFloat {
        var normalized = angle.truncatingRemainder(dividingBy: CGFloat.pi)
        if normalized < 0 {
            normalized += CGFloat.pi
        }
        return normalized
    }

    private static func normalizedMPRLineCursorFullTurnAngle(_ angle: CGFloat) -> CGFloat {
        let fullTurn = CGFloat.pi * 2
        var normalized = angle.truncatingRemainder(dividingBy: fullTurn)
        if normalized < 0 {
            normalized += fullTurn
        }
        return normalized
    }

    private static func makeMPRLineMoveCursor(
        lineAngleRadians: CGFloat,
        translationAngleRadians: CGFloat
    ) -> NSCursor {
        makeCursor { size in
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let lineHalfLength: CGFloat = 8
            let arrowHalfLength: CGFloat = 9
            let lineStart = cursorPoint(CGPoint(x: -lineHalfLength, y: 0), center: center, angle: lineAngleRadians)
            let lineEnd = cursorPoint(CGPoint(x: lineHalfLength, y: 0), center: center, angle: lineAngleRadians)
            let arrowStart = cursorPoint(CGPoint(x: -arrowHalfLength, y: 0), center: center, angle: translationAngleRadians)
            let arrowEnd = cursorPoint(CGPoint(x: arrowHalfLength, y: 0), center: center, angle: translationAngleRadians)

            drawCursorStrokes { width, color in
                strokeCursorLine(from: lineStart, to: lineEnd, width: width, color: color)
                strokeCursorDoubleArrow(from: arrowStart, to: arrowEnd, width: width, color: color)
            }
        }
    }

    private static func makeMPRLineTiltCursor(
        lineAngleRadians: CGFloat,
        radiusAngleRadians: CGFloat
    ) -> NSCursor {
        makeCursor { size in
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let lineHalfLength: CGFloat = 7
            let lineStart = cursorPoint(CGPoint(x: -lineHalfLength, y: 0), center: center, angle: lineAngleRadians)
            let lineEnd = cursorPoint(CGPoint(x: lineHalfLength, y: 0), center: center, angle: lineAngleRadians)
            let radius: CGFloat = 12
            let arcCenter = cursorPoint(CGPoint(x: radius, y: 0), center: center, angle: radiusAngleRadians)
            let startAngle = atan2(center.y - arcCenter.y, center.x - arcCenter.x)
            let arcSweep = CGFloat.pi * 0.42

            drawCursorStrokes { width, color in
                strokeCursorLine(from: lineStart, to: lineEnd, width: width, color: color)
                strokeCursorCircularArrow(
                    center: arcCenter,
                    radius: radius,
                    startAngle: startAngle,
                    endAngle: startAngle + arcSweep,
                    width: width,
                    color: color
                )
                strokeCursorCircularArrow(
                    center: arcCenter,
                    radius: radius,
                    startAngle: startAngle,
                    endAngle: startAngle - arcSweep,
                    width: width,
                    color: color
                )
            }
        }
    }

    private static func makeCursor(draw: @escaping (CGSize) -> Void) -> NSCursor {
        let size = CGSize(width: 32, height: 32)
        let image = NSImage(size: size, flipped: false) { _ in
            draw(size)
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
    }

    private static func strokeCursorLine(from start: CGPoint, to end: CGPoint, width: CGFloat, color: NSColor) {
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    private static func strokeCursorDoubleArrow(from start: CGPoint, to end: CGPoint, width: CGFloat, color: NSColor) {
        strokeCursorLine(from: start, to: end, width: width, color: color)
        strokeCursorArrowHead(at: start, from: end, width: width, color: color)
        strokeCursorArrowHead(at: end, from: start, width: width, color: color)
    }

    private static func strokeCursorArrowHead(at tip: CGPoint, from tail: CGPoint, width: CGFloat, color: NSColor) {
        let dx = tip.x - tail.x
        let dy = tip.y - tail.y
        let length = max(hypot(dx, dy), 0.0001)
        let unitX = dx / length
        let unitY = dy / length
        let headLength: CGFloat = 5
        let headWidth: CGFloat = 4
        let base = CGPoint(x: tip.x - unitX * headLength, y: tip.y - unitY * headLength)
        let normalX = -unitY
        let normalY = unitX
        let left = CGPoint(x: base.x + normalX * headWidth, y: base.y + normalY * headWidth)
        let right = CGPoint(x: base.x - normalX * headWidth, y: base.y - normalY * headWidth)
        strokeCursorLine(from: left, to: tip, width: width, color: color)
        strokeCursorLine(from: right, to: tip, width: width, color: color)
    }

    private static func strokeCursorCircularArrow(
        center: CGPoint,
        radius: CGFloat,
        startAngle: CGFloat,
        endAngle: CGFloat,
        width: CGFloat,
        color: NSColor
    ) {
        let points = cursorCircularArcPoints(
            center: center,
            radius: radius,
            startAngle: startAngle,
            endAngle: endAngle
        )
        guard points.count >= 2 else {
            return
        }

        let path = NSBezierPath()
        path.move(to: points[0])
        for point in points.dropFirst() {
            path.line(to: point)
        }
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()

        strokeCursorArrowHead(at: points[points.count - 1], from: points[points.count - 2], width: width, color: color)
    }

    private static func cursorCircularArcPoints(
        center: CGPoint,
        radius: CGFloat,
        startAngle: CGFloat,
        endAngle: CGFloat
    ) -> [CGPoint] {
        let steps = 24
        return (0...steps).map { index in
            let fraction = CGFloat(index) / CGFloat(steps)
            let angle = startAngle + (endAngle - startAngle) * fraction
            return CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
        }
    }

    private static func cursorPoint(_ local: CGPoint, center: CGPoint, angle: CGFloat) -> CGPoint {
        let cosine = cos(angle)
        let sine = sin(angle)
        return CGPoint(
            x: center.x + local.x * cosine - local.y * sine,
            y: center.y + local.x * sine + local.y * cosine
        )
    }

    private static func drawCursorStrokes(_ draw: (CGFloat, NSColor) -> Void) {
        draw(4, .black)
        draw(2, .white)
    }

    private func mouseTool(for button: MetalViewerMouseButton, event: NSEvent) -> MetalViewerMouseTool {
        mouseToolAssignments.resolvedTool(
            for: button,
            modifierFlags: event.modifierFlags
        )
    }

    private func updatePanAnchor(at point: CGPoint) {
        activeMPRPanAxis = renderer.displayMode == .mpr3D
            ? renderer.mprSlicePlaneAxis(at: point, in: bounds)
            : nil
        panAnchor = renderer.panOffset(forMPRPlaneAxis: activeMPRPanAxis)
    }

    private static let preciseScrollPointsPerSlice: CGFloat = 18
    private static let momentumScrollPointsPerSlice: CGFloat = 60

    private static func stackMomentumPointsPerSlice(sliceCount: Int) -> CGFloat {
        // A flick covers the same fraction of typical stacks. Bound the gain
        // so very short or exceptionally large series remain controllable.
        let boundedSliceCount = CGFloat(min(max(sliceCount, 10), 1_000))
        return momentumScrollPointsPerSlice * 100 / boundedSliceCount
    }

    private static let measurementLabelFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)

    let renderer: MetalViewerRenderer
    private var roiWindowCompletion: ((MetalViewerWindowLevel?) -> Void)?
    private var roiWindowSelectionID: UUID?
    private var roiWindowAnchor: CGPoint?
    private var roiWindowRect: CGRect?
    private var roiWindowBounds: CGRect?
    private var roiWindowImageState: MetalViewerROIWindowSelectionState?
    private var isComputingROIWindow = false
    private var roiWindowOwnsMouseGesture = false
    private var roiWindowSuppressesScrollContinuation = false
    private let roiWindowHintView = NSGlassEffectView()
    private let roiWindowHintLabel = NSTextField(wrappingLabelWithString: NSLocalizedString(
        "Drag a rectangle to maximize contrast in that area. Press Escape to cancel.", comment: "ROI WL/WW hint"))
    fileprivate var isSelectingROIWindow: Bool { roiWindowCompletion != nil }

    private static let roiWindowCursor = MetalViewerMouseToolArtwork.openCenterCrosshairCursor
    var patientPointPlacementHandler: ((SIMD3<Double>) -> Void)? {
        didSet { updateMouseToolCursor(modifierFlags: NSEvent.modifierFlags) }
    }
    var sliceOverlayDrawHandler: (([MetalMPRROISliceGeometry]) -> Void)?
    private var isPlacingPatientPoint = false
    var titleDidChange: ((String) -> Void)?
    var activateHandler: (() -> Void)?
    var interactionEventHandler: (() -> Void)?
    var annotationStateDidChange: (() -> Void)?
    var windowLevelInteractionHandler: (() -> Void)?
    var windowLevelInteractionAllowedHandler: (() -> Bool)?
    var tumourSeedPlacementHandler: ((MetalViewerTumourSeedPlacement) -> Void)?
    var tumourSeedDeletionHandler: ((String) -> Void)?
    var studyROIEditingModeDidChange: ((MetalStudyROIEditingMode) -> Void)?
    var studyROIMessageHandler: ((String) -> Void)?
    var mprRotationDidChange: ((simd_quatf) -> Void)?
    var measurementsDidChange: (([MetalViewerMeasurementOverlay]) -> Void)?
    var mouseToolAssignments = MetalViewerMouseToolAssignments() {
        didSet {
            window?.invalidateCursorRects(for: self)
        }
    }
    private(set) var mouseAnnotationState: MouseAnnotationState?
    private var mouseAnnotationPoint: CGPoint?

    init(
        frame frameRect: NSRect,
        pixList: [DCMPix],
        windowLevelState: MetalViewerWindowLevelState = MetalViewerWindowLevelState(),
        windowLevelStateDidChange: ((MetalViewerWindowLevelState) -> Void)? = nil,
        usesAutomaticWindowLevel: Bool = false,
        transferFunctionState: MetalViewerTransferFunctionState = MetalViewerTransferFunctionState(),
        transferFunctionStateDidChange: ((MetalViewerTransferFunctionState) -> Void)? = nil
    ) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal is not available on this Mac.")
        }

        renderer = MetalViewerRenderer(
            device: device,
            pixList: pixList,
            windowLevelState: windowLevelState,
            usesAutomaticWindowLevel: usesAutomaticWindowLevel,
            transferFunctionState: transferFunctionState
        )
        super.init(frame: frameRect, device: device)

        self.delegate = renderer
        self.framebufferOnly = false
        self.enableSetNeedsDisplay = true
        self.isPaused = true
        self.colorPixelFormat = .bgra8Unorm
        self.depthStencilPixelFormat = .depth32Float
        self.clearColor = MTLClearColorMake(0, 0, 0, 1)
        self.preferredFramesPerSecond = 60

        mprPreviewOverlayView.owner = self
        mprPreviewOverlayView.frame = bounds
        mprPreviewOverlayView.autoresizingMask = [.width, .height]
        addSubview(mprPreviewOverlayView)
        addSubview(contourControls, positioned: .above, relativeTo: mprPreviewOverlayView)
        contourControls.depthDidChange = { [weak self] depth in
            guard let self, var draft = self.contourDraft, draft.planeCount == 1, !self.isCommittingContourROI,
                  abs(draft.depth - depth) > 0.01 else { return }
            draft.setDepth(depth)
            self.contourDraft = draft
            self.requestContourROI()
        }
        contourControls.roundingDidChange = { [weak self] rounded in
            guard let self, var draft = self.contourDraft, draft.planeCount == 1, !self.isCommittingContourROI else { return }
            draft.roundEnds = rounded
            self.contourDraft = draft
            self.requestContourROI()
        }
        contourControls.createHandler = { [weak self] in self?.createContourROI() }
        contourControls.cancelHandler = { [weak self] in self?.setStudyROIEditingMode(.inactive) }
        contourControls.removeHandler = { [weak self] in self?.removeLastContour() }
        reloadLegacyROIs(for: pixList)

        renderer.stateDidChange = { [weak self] state in
            guard let self else { return }
            self.cancelROIWindowSelectionIfImageChanged()
            // Update the cursor value from the newly committed pixels before
            // publishing any labels for that slice.
            if self.renderer.displayMode == .stack2D, let point = self.mouseAnnotationPoint {
                self.updateMouseAnnotationState(from: point, notify: false)
            } else {
                self.mouseAnnotationState = nil
            }
            self.titleDidChange?(state)
            self.needsDisplay = true
            self.mprPreviewOverlayView.needsDisplay = true
            self.mprPreviewOverlayView.window?.invalidateCursorRects(for: self.mprPreviewOverlayView)
            self.publishMeasurementOverlays()
            self.annotationStateDidChange?()
        }
        renderer.mprRotationDidChange = { [weak self] rotation in
            self?.mprRotationDidChange?(rotation)
        }
        renderer.windowLevelStateDidChange = windowLevelStateDidChange
        renderer.transferFunctionStateDidChange = transferFunctionStateDidChange
        renderer.resetAndLoadInitialSlice()
        titleDidChange?(renderer.stateDescription)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    func selectROIWindow(completion: @escaping (MetalViewerWindowLevel?) -> Void) {
        cancelROIWindowSelection()
        guard windowLevelInteractionAllowedHandler?() ?? true else { completion(nil); return }
        renderer.prepareROIWindowSelection()
        sliceDragAccumulator = 0
        preciseScrollSliceAccumulator = 0
        roiWindowSuppressesScrollContinuation = true
        renderer.updateMPRHover(at: nil, in: bounds)
        window?.makeFirstResponder(self)
        roiWindowSelectionID = UUID()
        roiWindowCompletion = completion
        roiWindowBounds = bounds
        roiWindowImageState = renderer.roiWindowSelectionState
        showROIWindowHint()
        window?.invalidateCursorRects(for: mprPreviewOverlayView)
        updateMouseToolCursor(modifierFlags: NSEvent.modifierFlags)
    }

    func cancelROIWindowSelection() {
        guard let completion = roiWindowCompletion else { return }
        roiWindowCompletion = nil
        clearROIWindowSelection()
        renderer.cancelROIWindowCapture()
        completion(nil)
    }

    private func cancelROIWindowSelectionIfImageChanged() {
        guard let state = roiWindowImageState, state != renderer.roiWindowSelectionState else { return }
        cancelROIWindowSelection()
    }

    private func showROIWindowHint() {
        if roiWindowHintView.superview == nil {
            roiWindowHintView.style = .regular
            roiWindowHintView.cornerRadius = 20
            roiWindowHintView.effectIsInteractive = false
            roiWindowHintLabel.font = .systemFont(ofSize: 13, weight: .medium)
            roiWindowHintLabel.textColor = .labelColor
            roiWindowHintLabel.alignment = .center
            let content = NSView()
            content.autoresizingMask = [.width, .height]
            content.addSubview(roiWindowHintLabel)
            roiWindowHintView.contentView = content
            // The overlay's hit testing passes through to the image during selection.
            mprPreviewOverlayView.addSubview(roiWindowHintView)
        }
        let width = min(360, max(mprPreviewOverlayView.bounds.width - 24, 1))
        let textWidth = max(width - 32, 1)
        let textHeight = ceil(roiWindowHintLabel.cell?.cellSize(forBounds: NSRect(
            x: 0, y: 0, width: textWidth, height: .greatestFiniteMagnitude)).height ?? 32)
        roiWindowHintView.frame = NSRect(x: mprPreviewOverlayView.bounds.midX - width * 0.5,
                                        y: mprPreviewOverlayView.bounds.minY + 24,
                                        width: width, height: textHeight + 24)
        roiWindowHintView.contentView?.frame = roiWindowHintView.bounds
        roiWindowHintLabel.frame = roiWindowHintView.bounds.insetBy(dx: 16, dy: 12)
        roiWindowHintView.isHidden = false
    }

    fileprivate func drawROIWindowSelection(in overlay: NSView) {
        guard let rect = roiWindowRect, rect.width > 0, rect.height > 0 else { return }
        let path = NSBezierPath(rect: overlay.convert(rect, from: self))
        NSColor.black.setStroke()
        path.lineWidth = 3
        path.stroke()
        NSColor.white.setStroke()
        path.lineWidth = 1
        path.setLineDash([4, 3], count: 2, phase: 0)
        path.stroke()
    }

    private func updateROIWindowRectangle(to point: CGPoint) {
        guard let anchor = roiWindowAnchor else { return }
        roiWindowRect = CGRect(x: min(anchor.x, point.x), y: min(anchor.y, point.y),
                               width: abs(point.x - anchor.x), height: abs(point.y - anchor.y)).intersection(bounds)
        mprPreviewOverlayView.needsDisplay = true
    }

    private func finishROIWindowSelection(at point: CGPoint) {
        guard !isComputingROIWindow, let identifier = roiWindowSelectionID else { return }
        updateROIWindowRectangle(to: point)
        roiWindowAnchor = nil
        guard let rect = roiWindowRect, rect.width >= 2, rect.height >= 2 else {
            roiWindowRect = nil
            mprPreviewOverlayView.needsDisplay = true
            return
        }
        isComputingROIWindow = true
        renderer.captureROIWindow(in: self, selection: rect) { [weak self] window in
            guard let self else { return }
            self.cancelROIWindowSelectionIfImageChanged()
            guard self.roiWindowSelectionID == identifier else { return }
            self.isComputingROIWindow = false
            guard let window, self.windowLevelInteractionAllowedHandler?() ?? true else {
                self.roiWindowRect = nil
                self.mprPreviewOverlayView.needsDisplay = true
                NSSound.beep()
                return
            }
            let completion = self.roiWindowCompletion
            self.roiWindowCompletion = nil
            self.clearROIWindowSelection()
            completion?(window)
        }
    }

    private func clearROIWindowSelection() {
        roiWindowHintView.isHidden = true
        roiWindowSelectionID = nil
        roiWindowAnchor = nil
        roiWindowRect = nil
        roiWindowBounds = nil
        roiWindowImageState = nil
        isComputingROIWindow = false
        mprPreviewOverlayView.needsDisplay = true
        window?.invalidateCursorRects(for: mprPreviewOverlayView)
        updateMouseToolCursor(modifierFlags: NSEvent.modifierFlags)
    }

    override func resignFirstResponder() -> Bool {
        cancelROIWindowSelection()
        return super.resignFirstResponder()
    }

    override func printView(_ sender: Any?) {
        // NSView's print: intercepts File > Print before the window can render
        // the image. A Metal layer cannot be printed by AppKit's view drawing.
        window?.printWindow(sender)
    }

    func display(pixList: [DCMPix], preservingSliceIndex: Bool = true, preservingDisplayedImage: Bool = false) {
        renderer.setPixList(pixList, preservingSliceIndex: preservingSliceIndex, preservingDisplayedImage: preservingDisplayedImage)
        reloadLegacyROIs(for: pixList)
        needsDisplay = true
        mprPreviewOverlayView.needsDisplay = true
        publishMeasurementOverlays()
        annotationStateDidChange?()
    }

    func replaceSeries(
        pixList: [DCMPix],
        windowLevelState: MetalViewerWindowLevelState,
        windowLevelStateDidChange: ((MetalViewerWindowLevelState) -> Void)?,
        usesAutomaticWindowLevel: Bool,
        transferFunctionState: MetalViewerTransferFunctionState,
        transferFunctionStateDidChange: ((MetalViewerTransferFunctionState) -> Void)?
    ) {
        cancelROIWindowSelection()
        dragAnchor = .zero
        wlAnchor = 0
        wwAnchor = 0
        panAnchor = .zero
        activeMPRPanAxis = nil
        mprDragMode = .none
        mprScrollAxisOverride = nil
        isDraggingMPRPreviewDivider = false
        didChangeWindowLevelDuringDrag = false
        didDragMouseInteraction = false
        sliceDragAccumulator = 0
        preciseScrollSliceAccumulator = 0
        activeMeasurementIdentifier = nil
        selectedMeasurementIdentifier = nil
        activeMeasurementDragMode = nil
        activeTumourSeedDeletion = false
        measurements.removeAll()
        mouseAnnotationState = nil
        mouseAnnotationPoint = nil
        resetMPRLineCursor()

        renderer.replaceSeries(
            with: pixList,
            windowLevelState: windowLevelState,
            windowLevelStateDidChange: windowLevelStateDidChange,
            usesAutomaticWindowLevel: usesAutomaticWindowLevel,
            transferFunctionState: transferFunctionState,
            transferFunctionStateDidChange: transferFunctionStateDidChange
        )
        reloadLegacyROIs(for: pixList)
        needsDisplay = true
        mprPreviewOverlayView.needsDisplay = true
        mprPreviewOverlayView.window?.invalidateCursorRects(for: mprPreviewOverlayView)
        publishMeasurementOverlays()
        annotationStateDidChange?()
    }

    override func layout() {
        super.layout()
        let panelSize = Self.contourPanelSize
        contourControls.frame = CGRect(x: 12, y: 12, width: max(160, min(panelSize.width, bounds.width - 24)), height: panelSize.height)
        if let roiWindowBounds, roiWindowBounds != bounds { cancelROIWindowSelection() }
        mprPreviewOverlayView.needsDisplay = true
        mprPreviewOverlayView.window?.invalidateCursorRects(for: mprPreviewOverlayView)
        publishMeasurementOverlays()
    }

    func configureStudyROI(
        store: MetalStudyROIStore?,
        sourceSeriesIdentifier: String,
        sourceStudyIdentifier: String,
        frameOfReferenceUID: String,
        currentToCanonicalTransform: simd_float4x4? = matrix_identity_float4x4
    ) {
        let nextTransform = currentToCanonicalTransform ?? matrix_identity_float4x4
        let transformChanged = studyROICurrentToCanonicalTransform.columns.0 != nextTransform.columns.0
            || studyROICurrentToCanonicalTransform.columns.1 != nextTransform.columns.1
            || studyROICurrentToCanonicalTransform.columns.2 != nextTransform.columns.2
            || studyROICurrentToCanonicalTransform.columns.3 != nextTransform.columns.3
        if studyROIEditingMode == .createContour,
           studyROIStore !== store || studyROISourceSeriesIdentifier != sourceSeriesIdentifier
            || transformChanged {
            setStudyROIEditingMode(.inactive)
        }
        if studyROIStore !== store { studyROIRefinementPreview = nil }
        studyROIStore = store
        studyROISourceSeriesIdentifier = sourceSeriesIdentifier
        studyROISourceStudyIdentifier = sourceStudyIdentifier
        studyROIFrameOfReferenceUID = frameOfReferenceUID
        studyROIProjectionAvailable = currentToCanonicalTransform != nil
        studyROICurrentToCanonicalTransform = currentToCanonicalTransform ?? matrix_identity_float4x4
        studyROIContourCache = nil
        renderer.setStudyROISurfaceOpacity(MetalViewerMPRROIOverlayPreferences.opacity)
        needsDisplay = true
        mprPreviewOverlayView.needsDisplay = true
    }

    func setStudyROISurfaces(_ projections: [MetalStudyROISurfaceProjection]) {
        renderer.setStudyROISurfaces(projections)
        needsDisplay = true
    }

    func setStudyROIEditingMode(_ mode: MetalStudyROIEditingMode) {
        guard studyROIEditingMode != mode else { return }
        contourROIGeneration &+= 1
        contourROICancellation?.cancel()
        contourROICancellation = nil
        contourDraft = nil
        contourPreviewROI = nil
        contourPreviewCache = nil
        isBuildingContourROI = false
        isCommittingContourROI = false
        contourROIError = nil
        updateContourControls()
        if case .translating = activeStudyROIGesture {
            studyROIStore?.cancelTranslatingROI()
        }
        studyROIEditingMode = mode
        activeStudyROIGesture = .none
        studyROIEditingModeDidChange?(mode)
        mprPreviewOverlayView.needsDisplay = true
    }

    func refreshStudyROIOverlay() {
        studyROIContourCache = nil
        needsDisplay = true
        mprPreviewOverlayView.needsDisplay = true
    }

    func setStudyROIRefinementPreview(
        _ roi: MetalStudyROI,
        sourceRevision: UInt64,
        requestIdentifier: UUID
    ) {
        precondition(Thread.isMainThread)
        guard let store = studyROIStore, store.selectedROIIdentifier == roi.id,
              !store.hasProvisionalEdits, store.trainingRevision(for: roi.id) == sourceRevision else { return }
        studyROIRefinementPreview = StudyROIRefinementPreview(
            requestIdentifier: requestIdentifier, sourceRevision: sourceRevision, roi: roi
        )
        refreshStudyROIOverlay()
    }

    func clearStudyROIRefinementPreview(requestIdentifier: UUID? = nil) {
        precondition(Thread.isMainThread)
        guard let preview = studyROIRefinementPreview,
              requestIdentifier == nil || preview.requestIdentifier == requestIdentifier else { return }
        studyROIRefinementPreview = nil
        refreshStudyROIOverlay()
    }

    func setStudyROISurfaceOpacity(_ opacity: Float) {
        renderer.setStudyROISurfaceOpacity(opacity)
        needsDisplay = true
    }

    func updateMouseToolCursor(modifierFlags: NSEvent.ModifierFlags) {
        window?.invalidateCursorRects(for: self)
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(point) else { return }
        updatePointerCursor(at: point, modifierFlags: modifierFlags)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }

        let trackingAreaRef = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingAreaRef)
        self.trackingAreaRef = trackingAreaRef
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isSelectingROIWindow {
            addCursorRect(bounds, cursor: Self.roiWindowCursor)
            return
        }
        if patientPointPlacementHandler != nil {
            addCursorRect(bounds, cursor: MetalViewerMouseToolArtwork.openCenterCrosshairCursor)
            return
        }
        if studyROIEditingMode == .translate {
            addCursorRect(bounds, cursor: .openHand)
            return
        }
        let modifierFlags = NSApp.currentEvent?.modifierFlags ?? []
        let tool = mouseToolAssignments.resolvedTool(
            for: .left,
            modifierFlags: modifierFlags
        )
        addCursorRect(bounds, cursor: MetalViewerMouseToolArtwork.cursor(for: tool))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            cancelROIWindowSelection()
            if studyROIEditingMode == .createContour { setStudyROIEditingMode(.inactive) }
        }
        window?.makeFirstResponder(self)
    }

    override func scrollWheel(with event: NSEvent) {
        if case .contourStroke = activeStudyROIGesture { return }
        if case .contourDepth = activeStudyROIGesture { return }
        if isCommittingContourROI { return }
        if studyROIEditingMode == .createContour, !event.momentumPhase.isEmpty { return }
        guard !consumeROIWindowScrollEvent(event) else { return }
        interactionEventHandler?()
        let point = convert(event.locationInWindow, from: nil)
        mouseAnnotationPoint = point
        let delta = event.scrollingDeltaY == 0 ? event.scrollingDeltaX : event.scrollingDeltaY
        let phase = event.momentumPhase.isEmpty ? event.phase : event.momentumPhase

        if phase.contains(.began) {
            preciseScrollSliceAccumulator = 0
        }

        if renderer.displayMode.isMPRLike,
           renderer.mprSlicePlaneAxis(at: point, in: bounds) == nil {
            preciseScrollSliceAccumulator = 0
            zoomFromScrollWheel(delta: delta)
            updateMouseAnnotationState(from: point)
            return
        }

        if event.hasPreciseScrollingDeltas {
            preciseScrollSliceAccumulator += delta
            let momentumPointsPerSlice = renderer.displayMode == .stack2D
                ? Self.stackMomentumPointsPerSlice(sliceCount: renderer.pixList.count)
                : Self.momentumScrollPointsPerSlice
            let scrollPointsPerSlice = event.momentumPhase.isEmpty
                ? Self.preciseScrollPointsPerSlice : momentumPointsPerSlice
            let stepCount = Int(preciseScrollSliceAccumulator / scrollPointsPerSlice)
            if stepCount != 0 {
                stepThroughCurrentMode(by: stepCount, event: event, at: point)
                preciseScrollSliceAccumulator -= CGFloat(stepCount) * scrollPointsPerSlice
            }
        } else if delta != 0 {
            stepThroughCurrentMode(by: delta > 0 ? 1 : -1, event: event, at: point)
        }

        if phase.contains(.ended) || phase.contains(.cancelled) {
            preciseScrollSliceAccumulator = 0
        }
        updateMouseAnnotationState(from: point)
    }

    private func consumeROIWindowScrollEvent(_ event: NSEvent) -> Bool {
        if isSelectingROIWindow || roiWindowOwnsMouseGesture {
            roiWindowSuppressesScrollContinuation = true
            preciseScrollSliceAccumulator = 0
            return true
        }
        guard roiWindowSuppressesScrollContinuation else { return false }
        // A completed ROI does not turn the tail of an existing gesture into paging.
        // Phase-less wheels and a fresh trackpad gesture resume immediately.
        if event.momentumPhase.isEmpty, event.phase.isEmpty || event.phase.contains(.began) {
            roiWindowSuppressesScrollContinuation = false
            return false
        }
        preciseScrollSliceAccumulator = 0
        return true
    }

    override func magnify(with event: NSEvent) {
        if case .contourStroke = activeStudyROIGesture { return }
        if case .contourDepth = activeStudyROIGesture { return }
        if isCommittingContourROI { return }
        guard !isSelectingROIWindow, !roiWindowOwnsMouseGesture else { return }
        interactionEventHandler?()
        activateHandler?()
        window?.makeFirstResponder(self)
        let zoomFactor = min(max(1.0 + Float(event.magnification), 0.1), 10.0)
        renderer.zoom(by: zoomFactor)
        updateMouseAnnotationState(from: convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        beginMouseInteraction(with: event, button: .left)
    }

    override func mouseDragged(with event: NSEvent) {
        dragMouseInteraction(with: event, button: .left)
    }

    override func mouseUp(with event: NSEvent) {
        endMouseInteraction(with: event, button: .left)
    }

    override func rightMouseDown(with event: NSEvent) {
        beginMouseInteraction(with: event, button: .right)
    }

    override func rightMouseDragged(with event: NSEvent) {
        dragMouseInteraction(with: event, button: .right)
    }

    override func rightMouseUp(with event: NSEvent) {
        endMouseInteraction(with: event, button: .right)
    }

    private func beginMouseInteraction(with event: NSEvent, button: MetalViewerMouseButton) {
        // Activation can notify observers; claim the drag before any can cancel selection.
        roiWindowOwnsMouseGesture = isSelectingROIWindow
        interactionEventHandler?()
        activateHandler?()
        window?.makeFirstResponder(self)
        dragAnchor = convert(event.locationInWindow, from: nil)
        activeMouseButton = button
        if roiWindowOwnsMouseGesture {
            roiWindowHintView.isHidden = true
            guard button == .left else { cancelROIWindowSelection(); return }
            guard isSelectingROIWindow else { return }
            if !isComputingROIWindow {
                roiWindowAnchor = dragAnchor
                roiWindowRect = nil
                Self.roiWindowCursor.set()
            }
            return
        }
        if button == .left, let place = patientPointPlacementHandler,
           event.modifierFlags.intersection([.shift, .option, .control, .command]).isEmpty {
            isPlacingPatientPoint = true
            if let point = renderer.mprPlacementWorldPoint(at: dragAnchor, in: bounds) {
                place(point)
            }
            // A miss leaves placement armed; it must not start rotating the scene.
            return
        }
        activeMouseTool = mouseTool(for: button, event: event)
        MetalViewerMouseToolArtwork.cursor(for: activeMouseTool).set()
        if beginStudyROIInteraction(
            at: dragAnchor,
            tool: activeMouseTool,
            adjustContourDepth: event.modifierFlags.contains(.option),
            permitsSphereCreation: button == .left
        ) {
            updateMouseAnnotationState(from: dragAnchor)
            return
        }
        wlAnchor = renderer.activeWindowLevel
        wwAnchor = renderer.activeWindowWidth
        updatePanAnchor(at: dragAnchor)
        activeTumourSeedDeletion = activeMouseTool == .tumourSeed
            && event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.control)
        didChangeWindowLevelDuringDrag = false
        didDragMouseInteraction = false
        sliceDragAccumulator = 0
        mprScrollAxisOverride = nil
        if activeMouseTool == .measure {
            beginMeasurementInteraction(at: dragAnchor)
            mprDragMode = .none
            updateMouseAnnotationState(from: dragAnchor)
            return
        }
        if renderer.displayMode.isMPRLike {
            switch activeMouseTool {
            case .pan:
                mprDragMode = .pan
            case .windowLevel:
                mprDragMode = .none
            case .rotate:
                if renderer.beginMPRPreviewPlaneMoveDrag(at: dragAnchor, in: bounds) {
                    mprDragMode = .plane
                } else if renderer.beginMPRPreviewPlaneTiltDrag(at: dragAnchor, in: bounds) {
                    mprDragMode = .planeTilt
                } else if renderer.beginMPRPreviewPlaneDrag(at: dragAnchor, in: bounds) {
                    mprDragMode = .previewPlane
                } else if renderer.displayMode == .mpr, renderer.beginMPRPlaneDrag(at: dragAnchor, in: bounds) {
                    mprDragMode = .plane
                } else if renderer.displayMode == .mpr, renderer.beginMPRPlaneTiltDrag(at: dragAnchor, in: bounds) {
                    mprDragMode = .planeTilt
                } else if renderer.displayMode == .mpr {
                    mprDragMode = .rotate
                } else {
                    mprDragMode = .none
                }
            case .scroll:
                if renderer.displayMode == .mpr3D,
                   renderer.beginMPRPreviewPlaneDrag(at: dragAnchor, in: bounds) {
                    mprDragMode = .previewPlane
                } else {
                    mprScrollAxisOverride = renderer.mprSlicePlaneAxis(at: dragAnchor, in: bounds)
                    mprDragMode = .none
                }
            case .zoom, .measure, .tumourSeed, .roiAnchor, .deleteROIAnchor:
                mprDragMode = .none
            }
        } else {
            mprDragMode = .none
        }
        updateMouseAnnotationState(from: dragAnchor)
    }

    private func dragMouseInteraction(with event: NSEvent, button: MetalViewerMouseButton) {
        if roiWindowOwnsMouseGesture {
            if isSelectingROIWindow, button == .left, !isComputingROIWindow {
                updateROIWindowRectangle(to: convert(event.locationInWindow, from: nil))
            }
            return
        }
        if isPlacingPatientPoint { return }
        guard button == activeMouseButton else {
            return
        }
        interactionEventHandler?()
        let currentPoint = convert(event.locationInWindow, from: nil)
        if dragStudyROIInteraction(to: currentPoint) {
            updateMouseAnnotationState(from: currentPoint)
            return
        }
        let currentMouseTool = mouseTool(for: activeMouseButton, event: event)

        if activeMouseTool != .measure,
           currentMouseTool != activeMouseTool,
           mprDragMode != .plane,
           mprDragMode != .planeTilt,
           mprDragMode != .previewPlane {
            activeMouseTool = currentMouseTool
            dragAnchor = currentPoint
            wlAnchor = renderer.activeWindowLevel
            wwAnchor = renderer.activeWindowWidth
            updatePanAnchor(at: currentPoint)
            sliceDragAccumulator = 0
            mprScrollAxisOverride = nil
            if renderer.displayMode.isMPRLike {
                switch currentMouseTool {
                case .pan:
                    mprDragMode = .pan
                case .windowLevel:
                    mprDragMode = .none
                case .rotate:
                    if renderer.beginMPRPreviewPlaneMoveDrag(at: currentPoint, in: bounds) {
                        mprDragMode = .plane
                    } else if renderer.beginMPRPreviewPlaneTiltDrag(at: currentPoint, in: bounds) {
                        mprDragMode = .planeTilt
                    } else if renderer.beginMPRPreviewPlaneDrag(at: currentPoint, in: bounds) {
                        mprDragMode = .previewPlane
                    } else if renderer.displayMode == .mpr {
                        mprDragMode = .rotate
                    } else {
                        mprDragMode = .none
                    }
                case .scroll:
                    if renderer.displayMode == .mpr3D,
                       renderer.beginMPRPreviewPlaneDrag(at: currentPoint, in: bounds) {
                        mprDragMode = .previewPlane
                    } else {
                        mprScrollAxisOverride = renderer.mprSlicePlaneAxis(at: currentPoint, in: bounds)
                        mprDragMode = .none
                    }
                case .zoom, .measure, .tumourSeed, .roiAnchor, .deleteROIAnchor:
                    mprDragMode = .none
                }
            }
        }
        MetalViewerMouseToolArtwork.cursor(for: activeMouseTool).set()

        let deltaX = Float(currentPoint.x - dragAnchor.x)
        let deltaY = Float(currentPoint.y - dragAnchor.y)
        if hypot(currentPoint.x - dragAnchor.x, currentPoint.y - dragAnchor.y) > 3 {
            didDragMouseInteraction = true
        }

        if renderer.displayMode.isMPRLike {
            dragMPRInteraction(
                tool: activeMouseTool,
                currentPoint: currentPoint,
                deltaX: deltaX,
                deltaY: deltaY,
                event: event
            )
            updateMouseAnnotationState(from: currentPoint)
            return
        }

        dragStackInteraction(
            tool: activeMouseTool,
            currentPoint: currentPoint,
            deltaX: deltaX,
            deltaY: deltaY,
            event: event
        )
        updateMouseAnnotationState(from: currentPoint)
    }

    private func endMouseInteraction(with event: NSEvent, button: MetalViewerMouseButton) {
        if roiWindowOwnsMouseGesture {
            roiWindowOwnsMouseGesture = false
            if isSelectingROIWindow, button == .left { finishROIWindowSelection(at: convert(event.locationInWindow, from: nil)) }
            return
        }
        if isPlacingPatientPoint {
            if button == .left {
                isPlacingPatientPoint = false
                updatePointerCursor(at: convert(event.locationInWindow, from: nil), event: event)
            }
            return
        }
        guard button == activeMouseButton else {
            return
        }
        interactionEventHandler?()
        let studyROIPoint = convert(event.locationInWindow, from: nil)
        if endStudyROIInteraction(at: studyROIPoint) {
            updateMouseAnnotationState(from: studyROIPoint)
            updatePointerCursor(at: studyROIPoint, event: event)
            return
        }
        renderer.endMPRPlaneDrag()
        mprDragMode = .none
        mprScrollAxisOverride = nil
        activeMPRPanAxis = nil
        sliceDragAccumulator = 0
        let currentPoint = convert(event.locationInWindow, from: nil)
        if activeMouseTool == .measure {
            finishMeasurementInteraction(at: currentPoint, event: event)
        }
        if activeMouseTool == .tumourSeed,
           didDragMouseInteraction == false {
            if activeTumourSeedDeletion {
                if let identifier = renderer.tumourSeedIdentifier(at: currentPoint, in: bounds) {
                    tumourSeedDeletionHandler?(identifier)
                }
            } else if let placement = renderer.tumourSeedPlacement(at: currentPoint, in: bounds) {
                tumourSeedPlacementHandler?(placement)
            }
        }
        if didChangeWindowLevelDuringDrag {
            renderer.commitWindowLevel()
        }
        didChangeWindowLevelDuringDrag = false
        didDragMouseInteraction = false
        activeTumourSeedDeletion = false
        updateMouseAnnotationState(from: currentPoint)
        updatePointerCursor(at: currentPoint, event: event)
    }

    private func dragStackInteraction(
        tool: MetalViewerMouseTool,
        currentPoint: CGPoint,
        deltaX: Float,
        deltaY: Float,
        event: NSEvent
    ) {
        switch tool {
        case .windowLevel:
            updateWindowLevelFromDrag(deltaX: deltaX, deltaY: deltaY)
        case .pan:
            renderer.setPanOffset(panAnchor + SIMD2<Float>(deltaX, deltaY))
        case .zoom:
            zoomFromDrag(deltaY: deltaY, currentPoint: currentPoint)
        case .scroll:
            scrollFromDrag(to: currentPoint, event: event)
        case .rotate:
            renderer.rotateStack(from: dragAnchor, to: currentPoint, in: bounds)
            dragAnchor = currentPoint
        case .measure:
            dragMeasurementInteraction(to: currentPoint, event: event)
        case .tumourSeed, .roiAnchor, .deleteROIAnchor:
            break
        }
    }

    private func dragMPRInteraction(
        tool: MetalViewerMouseTool,
        currentPoint: CGPoint,
        deltaX: Float,
        deltaY: Float,
        event: NSEvent
    ) {
        switch tool {
        case .pan:
            renderer.setPanOffset(
                panAnchor + SIMD2<Float>(deltaX, deltaY),
                forMPRPlaneAxis: activeMPRPanAxis
            )
        case .zoom:
            zoomFromDrag(deltaY: deltaY, currentPoint: currentPoint)
        case .scroll:
            if mprDragMode == .previewPlane {
                renderer.dragMPRPreviewPlane(to: currentPoint, in: bounds)
            } else {
                scrollOrScaleMPRFromDrag(to: currentPoint, deltaY: deltaY, event: event)
            }
        case .windowLevel:
            updateWindowLevelFromDrag(deltaX: deltaX, deltaY: deltaY)
        case .rotate:
            switch mprDragMode {
            case .plane:
                renderer.dragMPRPlane(to: currentPoint)
                updateActiveMPRLineCursor()
            case .planeTilt:
                renderer.dragMPRPlaneTilt(to: currentPoint)
                updateActiveMPRLineCursor()
            case .previewPlane:
                renderer.dragMPRPreviewPlane(to: currentPoint, in: bounds)
            case .rotate:
                renderer.rotateMPR(from: dragAnchor, to: currentPoint, in: bounds)
                dragAnchor = currentPoint
            case .pan:
                renderer.setPanOffset(
                    panAnchor + SIMD2<Float>(deltaX, deltaY),
                    forMPRPlaneAxis: activeMPRPanAxis
                )
            case .none:
                break
            }
        case .measure:
            dragMeasurementInteraction(to: currentPoint, event: event)
        case .tumourSeed, .roiAnchor, .deleteROIAnchor:
            break
        }
    }

    private func updateWindowLevelFromDrag(deltaX: Float, deltaY: Float) {
        guard windowLevelInteractionAllowedHandler?() ?? true else { return }
        renderer.updateWindowLevel(
            wl: wlAnchor - deltaY * max(abs(wlAnchor), 128) * 0.003,
            ww: wwAnchor + deltaX * max(abs(wwAnchor), 256) * 0.003
        )
        didChangeWindowLevelDuringDrag = true
        windowLevelInteractionHandler?()
    }

    private func zoomFromDrag(deltaY: Float, currentPoint: CGPoint) {
        let zoomFactor = min(max(Float(exp(Double(deltaY) * 0.01)), 0.05), 20)
        renderer.zoom(by: zoomFactor)
        dragAnchor = currentPoint
        panAnchor = renderer.panOffset(forMPRPlaneAxis: activeMPRPanAxis)
    }

    private func zoomFromScrollWheel(delta: CGFloat) {
        guard delta != 0 else { return }
        let zoomFactor = min(max(Float(exp(Double(delta) * 0.0015)), 0.05), 20)
        renderer.zoom(by: zoomFactor)
    }

    private func scrollFromDrag(to currentPoint: CGPoint, event: NSEvent) {
        sliceDragAccumulator += currentPoint.y - dragAnchor.y
        dragAnchor = currentPoint

        let stepCount = Int(sliceDragAccumulator / 14)
        guard stepCount != 0 else {
            return
        }

        stepThroughCurrentMode(by: stepCount, event: event, at: currentPoint)
        sliceDragAccumulator -= CGFloat(stepCount * 14)
    }

    private func scrollOrScaleMPRFromDrag(to currentPoint: CGPoint, deltaY: Float, event: NSEvent) {
        if mprScrollAxisOverride == nil {
            mprScrollAxisOverride = renderer.mprSlicePlaneAxis(at: currentPoint, in: bounds)
        }

        guard mprScrollAxisOverride != nil else {
            sliceDragAccumulator = 0
            zoomFromDrag(deltaY: deltaY, currentPoint: currentPoint)
            return
        }

        scrollFromDrag(to: currentPoint, event: event)
    }

    private func beginMeasurementInteraction(at point: CGPoint) {
        activeMeasurementIdentifier = nil
        activeMeasurementDragMode = nil

        if let hit = measurementHit(at: point) {
            selectMeasurement(hit.identifier)
            activeMeasurementIdentifier = hit.identifier
            switch hit.component {
            case .startHandle:
                activeMeasurementDragMode = .startHandle
            case .endHandle:
                activeMeasurementDragMode = .endHandle
            case .label:
                let startOffset = measurements.first { $0.identifier == hit.identifier }?.labelOffset ?? .zero
                activeMeasurementDragMode = .label(startPoint: point, startOffset: startOffset)
            case .line:
                activeMeasurementDragMode = .selectOnly
            }
            return
        }

        if selectedMeasurementIdentifier != nil {
            deselectMeasurements()
            return
        }

        beginNewMeasurement(at: point)
    }

    private func beginNewMeasurement(at point: CGPoint) {
        guard let measurementPoint = renderer.measurementPoint(at: point, in: bounds) else {
            activeMeasurementIdentifier = nil
            activeMeasurementDragMode = nil
            return
        }

        let measurement = MetalViewerMeasurement(
            identifier: UUID().uuidString,
            start: measurementPoint,
            end: measurementPoint,
            isActive: true
        )
        measurements.append(measurement)
        activeMeasurementIdentifier = measurement.identifier
        activeMeasurementDragMode = .create
        selectedMeasurementIdentifier = nil
        publishMeasurementOverlays()
    }

    private func dragMeasurementInteraction(to currentPoint: CGPoint, event: NSEvent) {
        guard let mode = activeMeasurementDragMode else {
            return
        }

        switch mode {
        case .create:
            updateCreatedMeasurement(to: currentPoint, event: event)
        case .startHandle:
            updateMeasurementEndpoint(.startHandle, to: currentPoint, event: event)
        case .endHandle:
            updateMeasurementEndpoint(.endHandle, to: currentPoint, event: event)
        case let .label(startPoint, startOffset):
            updateMeasurementLabelOffset(startPoint: startPoint, startOffset: startOffset, currentPoint: currentPoint)
        case .selectOnly:
            break
        }
    }

    private func updateCreatedMeasurement(to currentPoint: CGPoint, event: NSEvent) {
        guard let identifier = activeMeasurementIdentifier,
              let index = measurements.firstIndex(where: { $0.identifier == identifier }) else {
            return
        }

        let measurement = measurements[index]
        let startViewPoint = renderer.screenPoint(for: measurement.start, in: bounds) ?? currentPoint
        let targetPoint = constrainedMeasurementTarget(from: startViewPoint, to: currentPoint, event: event)
        guard let endPoint = renderer.measurementPoint(at: targetPoint, in: bounds),
              measurementPoint(endPoint, isCompatibleWith: measurement.start) else {
            return
        }

        measurements[index].end = endPoint
        publishMeasurementOverlays()
    }

    private func updateMeasurementEndpoint(_ component: MeasurementHitComponent, to currentPoint: CGPoint, event: NSEvent) {
        guard let identifier = activeMeasurementIdentifier,
              let index = measurements.firstIndex(where: { $0.identifier == identifier }) else {
            return
        }

        let measurement = measurements[index]
        let fixedPoint: MetalViewerMeasurementPoint
        switch component {
        case .startHandle:
            fixedPoint = measurement.end
        case .endHandle:
            fixedPoint = measurement.start
        case .label, .line:
            return
        }

        guard let fixedViewPoint = renderer.screenPoint(for: fixedPoint, in: bounds) else {
            return
        }

        let targetPoint = constrainedMeasurementTarget(from: fixedViewPoint, to: currentPoint, event: event)
        guard let draggedPoint = renderer.measurementPoint(at: targetPoint, in: bounds),
              measurementPoint(draggedPoint, isCompatibleWith: fixedPoint) else {
            return
        }

        switch component {
        case .startHandle:
            measurements[index].start = draggedPoint
        case .endHandle:
            measurements[index].end = draggedPoint
        case .label, .line:
            break
        }
        selectMeasurement(identifier, publish: false)
        publishMeasurementOverlays()
    }

    private func updateMeasurementLabelOffset(startPoint: CGPoint, startOffset: CGPoint, currentPoint: CGPoint) {
        guard let identifier = activeMeasurementIdentifier,
              let index = measurements.firstIndex(where: { $0.identifier == identifier }) else {
            return
        }

        measurements[index].labelOffset = CGPoint(
            x: startOffset.x + currentPoint.x - startPoint.x,
            y: startOffset.y + currentPoint.y - startPoint.y
        )
        selectMeasurement(identifier, publish: false)
        publishMeasurementOverlays()
    }

    private func finishMeasurementInteraction(at currentPoint: CGPoint, event: NSEvent) {
        guard let mode = activeMeasurementDragMode else {
            activeMeasurementIdentifier = nil
            return
        }

        switch mode {
        case .create:
            finalizeCreatedMeasurement(at: currentPoint, event: event)
        case .startHandle, .endHandle, .label, .selectOnly:
            activeMeasurementIdentifier = nil
            activeMeasurementDragMode = nil
            publishMeasurementOverlays()
        }
    }

    private func finalizeCreatedMeasurement(at currentPoint: CGPoint, event: NSEvent) {
        updateCreatedMeasurement(to: currentPoint, event: event)

        guard let identifier = activeMeasurementIdentifier,
              let index = measurements.firstIndex(where: { $0.identifier == identifier }) else {
            activeMeasurementIdentifier = nil
            activeMeasurementDragMode = nil
            return
        }

        let measurement = measurements[index]
        let startPoint = renderer.screenPoint(for: measurement.start, in: bounds)
        let endPoint = renderer.screenPoint(for: measurement.end, in: bounds)
        let screenDistance = startPoint.flatMap { start in
            endPoint.map { hypot($0.x - start.x, $0.y - start.y) }
        } ?? 0

        if screenDistance <= 3 || measurement.lengthMM <= 0.0001 {
            measurements.remove(at: index)
        } else {
            measurements[index].isActive = false
        }
        activeMeasurementIdentifier = nil
        activeMeasurementDragMode = nil
        selectedMeasurementIdentifier = nil
        publishMeasurementOverlays()
    }

    private func measurementHit(at point: CGPoint) -> MeasurementHit? {
        for measurement in measurements.reversed() {
            guard let startPoint = renderer.screenPoint(for: measurement.start, in: bounds),
                  let endPoint = renderer.screenPoint(for: measurement.end, in: bounds) else {
                continue
            }

            if hypot(point.x - startPoint.x, point.y - startPoint.y) <= 9 {
                return MeasurementHit(identifier: measurement.identifier, component: .startHandle)
            }
            if hypot(point.x - endPoint.x, point.y - endPoint.y) <= 9 {
                return MeasurementHit(identifier: measurement.identifier, component: .endHandle)
            }
            if measurementLabelRect(for: measurement, startPoint: startPoint, endPoint: endPoint)
                .insetBy(dx: -4, dy: -4)
                .contains(point) {
                return MeasurementHit(identifier: measurement.identifier, component: .label)
            }
            if distance(from: point, toSegmentFrom: startPoint, to: endPoint) <= 5 {
                return MeasurementHit(identifier: measurement.identifier, component: .line)
            }
        }

        return nil
    }

    private func selectMeasurement(_ identifier: String, publish: Bool = true) {
        selectedMeasurementIdentifier = identifier
        for index in measurements.indices {
            measurements[index].isActive = measurements[index].identifier == identifier
        }
        if publish {
            publishMeasurementOverlays()
        }
    }

    private func deselectMeasurements() {
        selectedMeasurementIdentifier = nil
        activeMeasurementIdentifier = nil
        activeMeasurementDragMode = nil
        for index in measurements.indices {
            measurements[index].isActive = false
        }
        publishMeasurementOverlays()
    }

    @discardableResult
    private func deleteSelectedMeasurement() -> Bool {
        guard let identifier = selectedMeasurementIdentifier,
              let index = measurements.firstIndex(where: { $0.identifier == identifier }) else {
            return false
        }

        measurements.remove(at: index)
        selectedMeasurementIdentifier = nil
        activeMeasurementIdentifier = nil
        activeMeasurementDragMode = nil
        publishMeasurementOverlays()
        return true
    }

    private func measurementLabelRect(
        for measurement: MetalViewerMeasurement,
        startPoint: CGPoint,
        endPoint: CGPoint
    ) -> CGRect {
        let paddedSize = measurementLabelPaddedSize(for: measurement.lengthLabel)
        let center = measurementLabelCenter(for: measurement, startPoint: startPoint, endPoint: endPoint)
        return CGRect(
            x: center.x - paddedSize.width * 0.5,
            y: center.y - paddedSize.height * 0.5,
            width: paddedSize.width,
            height: paddedSize.height
        )
    }

    private func measurementLabelCenter(
        for measurement: MetalViewerMeasurement,
        startPoint: CGPoint,
        endPoint: CGPoint
    ) -> CGPoint {
        let paddedSize = measurementLabelPaddedSize(for: measurement.lengthLabel)
        let midpoint = CGPoint(
            x: (startPoint.x + endPoint.x) * 0.5,
            y: (startPoint.y + endPoint.y) * 0.5
        )
        let deltaX = endPoint.x - startPoint.x
        let deltaY = endPoint.y - startPoint.y
        let length = max(hypot(deltaX, deltaY), 0.0001)
        let defaultCenter = clampedMeasurementLabelCenter(
            CGPoint(
                x: midpoint.x - deltaY / length * 12,
                y: midpoint.y + deltaX / length * 12
            ),
            paddedSize: paddedSize
        )
        return clampedMeasurementLabelCenter(
            CGPoint(
                x: defaultCenter.x + measurement.labelOffset.x,
                y: defaultCenter.y + measurement.labelOffset.y
            ),
            paddedSize: paddedSize
        )
    }

    private func measurementLabelPaddedSize(for label: String) -> CGSize {
        let textSize = (label as NSString).size(withAttributes: [
            .font: Self.measurementLabelFont,
        ])
        return CGSize(width: textSize.width + 8, height: textSize.height + 4)
    }

    private func clampedMeasurementLabelCenter(_ center: CGPoint, paddedSize: CGSize) -> CGPoint {
        let halfWidth = paddedSize.width * 0.5
        let halfHeight = paddedSize.height * 0.5
        let minX = bounds.minX + halfWidth + 4
        let maxX = max(minX, bounds.maxX - halfWidth - 4)
        let minY = bounds.minY + halfHeight + 4
        let maxY = max(minY, bounds.maxY - halfHeight - 4)
        return CGPoint(
            x: min(max(center.x, minX), maxX),
            y: min(max(center.y, minY), maxY)
        )
    }

    private func distance(from point: CGPoint, toSegmentFrom startPoint: CGPoint, to endPoint: CGPoint) -> CGFloat {
        let deltaX = endPoint.x - startPoint.x
        let deltaY = endPoint.y - startPoint.y
        let lengthSquared = deltaX * deltaX + deltaY * deltaY
        guard lengthSquared > 0.0001 else {
            return hypot(point.x - startPoint.x, point.y - startPoint.y)
        }

        let rawFraction = ((point.x - startPoint.x) * deltaX + (point.y - startPoint.y) * deltaY) / lengthSquared
        let fraction = min(max(rawFraction, 0), 1)
        let projected = CGPoint(
            x: startPoint.x + deltaX * fraction,
            y: startPoint.y + deltaY * fraction
        )
        return hypot(point.x - projected.x, point.y - projected.y)
    }

    private func constrainedMeasurementTarget(from startPoint: CGPoint, to currentPoint: CGPoint, event: NSEvent) -> CGPoint {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.shift) else {
            return currentPoint
        }

        let deltaX = currentPoint.x - startPoint.x
        let deltaY = currentPoint.y - startPoint.y
        let absX = abs(deltaX)
        let absY = abs(deltaY)
        guard absX > 0.0001 || absY > 0.0001 else {
            return currentPoint
        }

        if absX < 0.0001 || absY / max(absX, 0.0001) > 1.5 {
            return CGPoint(x: startPoint.x, y: currentPoint.y)
        }
        if absY / max(absX, 0.0001) < 0.5 {
            return CGPoint(x: currentPoint.x, y: startPoint.y)
        }

        return CGPoint(
            x: currentPoint.x,
            y: startPoint.y + (deltaY < 0 ? -absX : absX)
        )
    }

    private func measurementPoint(_ point: MetalViewerMeasurementPoint, isCompatibleWith startPoint: MetalViewerMeasurementPoint) -> Bool {
        switch (startPoint.displaySpace, point.displaySpace) {
        case let (.stack2D(startSliceIndex, _), .stack2D(endSliceIndex, _)):
            return startSliceIndex == endSliceIndex
        case let (.mprPreview(startPlaneRawValue, _), .mprPreview(endPlaneRawValue, _)):
            return startPlaneRawValue == endPlaneRawValue
        default:
            return false
        }
    }

    private func publishMeasurementOverlays() {
        let overlays = measurements.compactMap { measurement -> MetalViewerMeasurementOverlay? in
            guard let startPoint = renderer.screenPoint(for: measurement.start, in: bounds),
                  let endPoint = renderer.screenPoint(for: measurement.end, in: bounds) else {
                return nil
            }
            return MetalViewerMeasurementOverlay(
                startPoint: startPoint,
                endPoint: endPoint,
                label: measurement.lengthLabel,
                labelCenter: measurementLabelCenter(for: measurement, startPoint: startPoint, endPoint: endPoint),
                isActive: measurement.isActive
            )
        }
        measurementsDidChange?(overlays)
    }

    func beginMPRPreviewDividerDrag(with event: NSEvent) {
        interactionEventHandler?()
        activateHandler?()
        window?.makeFirstResponder(self)
        isDraggingMPRPreviewDivider = true
        updateMPRPreviewDivider(with: event)
    }

    func dragMPRPreviewDivider(with event: NSEvent) {
        guard isDraggingMPRPreviewDivider else { return }
        interactionEventHandler?()
        updateMPRPreviewDivider(with: event)
    }

    func endMPRPreviewDividerDrag(with event: NSEvent) {
        guard isDraggingMPRPreviewDivider else { return }
        interactionEventHandler?()
        updateMPRPreviewDivider(with: event)
        isDraggingMPRPreviewDivider = false
    }

    override func mouseMoved(with event: NSEvent) {
        interactionEventHandler?()
        let point = convert(event.locationInWindow, from: nil)
        if !isSelectingROIWindow { updateMouseAnnotationState(from: point) }
        updatePointerCursor(at: point, event: event)
    }

    override func mouseEntered(with event: NSEvent) {
        updatePointerCursor(
            at: convert(event.locationInWindow, from: nil),
            event: event
        )
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        updatePointerCursor(at: point, event: event)
    }

    override func mouseExited(with event: NSEvent) {
        if !isSelectingROIWindow { renderer.updateMPRHover(at: nil, in: bounds) }
        resetMPRLineCursor()
        NSCursor.arrow.set()
        if mouseAnnotationState != nil {
            mouseAnnotationState = nil
            annotationStateDidChange?()
        }
        mouseAnnotationPoint = nil
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode != 53 {
            if case .contourStroke = activeStudyROIGesture { return }
            if case .contourDepth = activeStudyROIGesture { return }
            if isCommittingContourROI { return }
        }
        if studyROIEditingMode == .createContour, event.keyCode == 36 || event.keyCode == 76 {
            createContourROI()
            return
        }
        if studyROIEditingMode == .createContour, event.keyCode == 51 || event.keyCode == 117 {
            removeLastContour()
            return
        }
        if isSelectingROIWindow {
            if event.keyCode == 53 { cancelROIWindowSelection() }
            return
        }
        if event.keyCode == 53 {
            switch activeStudyROIGesture {
            case .contourStroke, .contourDepth:
                activeStudyROIGesture = .none
                setStudyROIEditingMode(.inactive)
                refreshStudyROIOverlay()
                return
            case .sphere:
                studyROIStore?.cancelProvisionalSphere()
                activeStudyROIGesture = .none
                setStudyROIEditingMode(.inactive)
                refreshStudyROIOverlay()
                return
            case .movingAnchor:
                studyROIStore?.cancelMovingAnchor()
                activeStudyROIGesture = .none
                refreshStudyROIOverlay()
                return
            case .translating:
                studyROIStore?.cancelTranslatingROI()
                activeStudyROIGesture = .none
                setStudyROIEditingMode(.inactive)
                refreshStudyROIOverlay()
                return
            case .pendingAnchorPlacement, .deletingAnchor:
                activeStudyROIGesture = .none
                refreshStudyROIOverlay()
                return
            case .none:
                if studyROIEditingMode != .inactive {
                    studyROIStore?.cancelProvisionalSphere()
                    setStudyROIEditingMode(.inactive)
                    return
                }
            }
        }
        if (event.keyCode == 51 || event.keyCode == 117), deleteSelectedMeasurement() {
            return
        }

        switch event.keyCode {
        case 123: // left arrow
            renderer.stepSlice(by: 1)
        case 124: // right arrow
            renderer.stepSlice(by: -1)
        case 126: // up arrow
            renderer.zoom(by: 1.1)
        case 125: // down arrow
            renderer.zoom(by: 1.0 / 1.1)
        case 15: // r
            let modifierFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            renderer.rerunRegistration(usingReferenceSampling: modifierFlags.contains(.option))
        default:
            super.keyDown(with: event)
        }
    }

    var currentSliceGeometry: MetalViewerSliceGeometry? {
        renderer.currentSliceGeometry
    }

    var hasLegacyBrushROI: Bool {
        legacyROIsBySlice.values.joined().contains {
            $0.kind == .brush && $0.maskData?.contains(where: { $0 > 0 }) == true
        }
    }

    func legacyBrushSegmentationRequest() -> MetalLegacyBrushSegmentationRequest? {
        let brushes = legacyROIsBySlice.values.joined().filter {
            $0.kind == .brush
                && $0.maskData?.contains(where: { $0 > 0 }) == true
                && $0.maskRect != nil
        }
        guard let selected = brushes.min(by: { left, right in
            let leftDistance = abs(left.sliceIndex - renderer.currentSliceIndex)
            let rightDistance = abs(right.sliceIndex - renderer.currentSliceIndex)
            if leftDistance != rightDistance { return leftDistance < rightDistance }
            return (left.maskData?.lazy.filter { $0 > 0 }.count ?? 0)
                > (right.maskData?.lazy.filter { $0 > 0 }.count ?? 0)
        }) else { return nil }

        func normalizedName(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let selectedNameKey = normalizedName(selected.name)
        let groupedBrushes = brushes.filter { normalizedName($0.name) == selectedNameKey }
        let maskSlices = groupedBrushes.compactMap { roi -> MetalLegacyBrushMaskSlice? in
            guard renderer.pixList.indices.contains(roi.sliceIndex),
                  let geometry = MetalViewerSliceGeometry(pix: renderer.pixList[roi.sliceIndex]),
                  let maskRect = roi.maskRect,
                  let maskData = roi.maskData else { return nil }
            let width = Int(maskRect.width.rounded())
            let height = Int(maskRect.height.rounded())
            guard width > 0, height > 0, maskData.count >= width * height else { return nil }
            return MetalLegacyBrushMaskSlice(
                geometry: geometry,
                maskWidth: width,
                maskHeight: height,
                originX: Double(maskRect.minX),
                originY: Double(maskRect.minY),
                maskData: maskData
            )
        }
        guard maskSlices.isEmpty == false else { return nil }

        let displayName: String
        let trimmedName = selected.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty || trimmedName.caseInsensitiveCompare("Unnamed") == .orderedSame {
            displayName = NSLocalizedString("Legacy ROI", comment: "")
        } else {
            displayName = trimmedName
        }
        let rgb = selected.color.usingColorSpace(.deviceRGB) ?? selected.color
        return MetalLegacyBrushSegmentationRequest(
            name: displayName,
            colorRed: Double(rgb.redComponent),
            colorGreen: Double(rgb.greenComponent),
            colorBlue: Double(rgb.blueComponent),
            slices: maskSlices
        )
    }

    var displayedImageRect: CGRect {
        renderer.imageRect(in: bounds)
    }

    func setDisplayMode(_ mode: MetalViewerDisplayMode) {
        if mode != .mpr3D, studyROIEditingMode == .createContour { setStudyROIEditingMode(.inactive) }
        activeMPRPanAxis = nil
        renderer.setDisplayMode(mode)
        mouseAnnotationState = nil
        annotationStateDidChange?()
        publishMeasurementOverlays()
    }

    var mprSceneRotation: simd_quatf {
        renderer.mprSceneRotation
    }

    func setMPRSceneRotation(_ rotation: simd_quatf) {
        renderer.setMPRSceneRotation(rotation)
    }

    private func beginStudyROIInteraction(
        at point: CGPoint,
        tool: MetalViewerMouseTool,
        adjustContourDepth: Bool,
        permitsSphereCreation: Bool
    ) -> Bool {
        guard renderer.displayMode == .mpr3D,
              studyROIProjectionAvailable,
              let store = studyROIStore else { return false }

        if studyROIEditingMode == .createContour {
            guard permitsSphereCreation else { return false }
            guard !isCommittingContourROI else { return true }
            guard let slice = studyROISliceGeometries().first(where: { $0.imageRect.contains(point) }) else { return true }
            let world = slice.worldPoint(horizontal: Double((point.x - slice.imageRect.minX) / slice.imageRect.width),
                                         vertical: Double((point.y - slice.imageRect.minY) / slice.imageRect.height))
            if adjustContourDepth, let draft = contourDraft, draft.planeCount == 1,
               slice.planeRawValue != draft.reference.plane {
                let limit = contourDepthLimit(at: point, slice: slice) ?? .range
                activeStudyROIGesture = .contourDepth(slice: slice, start: draft.offset(at: world), limit: limit)
                MetalViewerMouseToolArtwork.openCenterCrosshairCursor.set()
                return true
            }
            activeStudyROIGesture = .contourStroke(slice: slice, points: [world])
            contourROIError = nil
            MetalViewerMouseToolArtwork.outlinePenCursor.set()
            refreshStudyROIOverlay()
            return true
        }

        if studyROIEditingMode == .createSphere {
            guard permitsSphereCreation else { return false }
            guard let worldPoint = studyROICanonicalWorldPoint(at: point) else { return true }
            let palette: [NSColor] = [.systemYellow, .systemPink, .systemTeal, .systemOrange, .systemPurple]
            let identifier = store.beginSphere(
                center: worldPoint,
                name: String(
                    format: NSLocalizedString("ROI %d", comment: ""),
                    store.rois.filter { $0.studyInstanceUID == studyROISourceStudyIdentifier }.count + 1
                ),
                studyInstanceUID: studyROISourceStudyIdentifier,
                frameOfReferenceUID: studyROIFrameOfReferenceUID,
                sourceSeriesIdentifier: studyROISourceSeriesIdentifier,
                color: palette[store.rois.count % palette.count]
            )
            activeStudyROIGesture = .sphere(identifier: identifier, center: worldPoint)
            refreshStudyROIOverlay()
            return true
        }

        if studyROIEditingMode == .translate {
            guard let identifier = store.selectedROIIdentifier,
                  let start = studyROICanonicalWorldPoint(at: point),
                  store.beginTranslatingROI(identifier) else {
                NSSound.beep()
                return true
            }
            activeStudyROIGesture = .translating(
                identifier: identifier,
                start: start,
                hasMoved: false
            )
            NSCursor.closedHand.set()
            return true
        }

        switch tool {
        case .roiAnchor:
            guard let identifier = store.selectedROIIdentifier else {
                NSSound.beep()
                return true
            }
            if let hit = studyROIAnchorHit(at: point),
               store.beginMovingAnchor(at: hit.anchorIndex, in: identifier) {
                activeStudyROIGesture = .movingAnchor(
                    identifier: identifier,
                    anchorIndex: hit.anchorIndex,
                    hasMoved: false
                )
                NSCursor.closedHand.set()
            } else if studyROICanonicalWorldPoint(at: point) != nil {
                activeStudyROIGesture = .pendingAnchorPlacement(identifier: identifier)
            }
            return true
        case .deleteROIAnchor:
            guard let identifier = store.selectedROIIdentifier else {
                NSSound.beep()
                return true
            }
            if let hit = studyROIAnchorHit(at: point) {
                activeStudyROIGesture = .deletingAnchor(identifier: identifier, anchorIndex: hit.anchorIndex)
            }
            return true
        default:
            return false
        }
    }

    private func dragStudyROIInteraction(to point: CGPoint) -> Bool {
        if studyROIEditingMode == .createContour, activeMouseButton == .left,
           case .none = activeStudyROIGesture { return true }
        switch activeStudyROIGesture {
        case let .contourStroke(slice, points):
            guard slice.imageRect.contains(point), points.count < 4096 else { return true }
            let world = slice.worldPoint(horizontal: Double((point.x - slice.imageRect.minX) / slice.imageRect.width),
                                         vertical: Double((point.y - slice.imageRect.minY) / slice.imageRect.height))
            if let last = points.last, simd_distance(last, world) < 0.15 { return true }
            activeStudyROIGesture = .contourStroke(slice: slice, points: points + [world])
            refreshStudyROIOverlay()
            return true
        case let .contourDepth(slice, start, limit):
            updateContourDepth(to: point, slice: slice, start: start, limit: limit)
            return true
        case .none:
            return false
        case let .sphere(identifier, center):
            guard let edge = studyROICanonicalWorldPoint(at: point) else { return true }
            studyROIStore?.updateSphere(identifier: identifier, center: center, edge: edge)
            refreshStudyROIOverlay()
            return true
        case let .translating(identifier, start, hasMoved):
            guard hasMoved || hypot(point.x - dragAnchor.x, point.y - dragAnchor.y) > 2 else {
                return true
            }
            guard let current = studyROICanonicalWorldPoint(at: point) else { return true }
            studyROIStore?.translateROI(identifier, by: current - start)
            activeStudyROIGesture = .translating(
                identifier: identifier,
                start: start,
                hasMoved: true
            )
            refreshStudyROIOverlay()
            return true
        case let .movingAnchor(identifier, anchorIndex, hasMoved):
            guard hasMoved || hypot(point.x - dragAnchor.x, point.y - dragAnchor.y) > 2 else { return true }
            guard let anchor = studyROICanonicalWorldPoint(at: point) else { return true }
            studyROIStore?.moveAnchor(at: anchorIndex, to: anchor, in: identifier)
            activeStudyROIGesture = .movingAnchor(
                identifier: identifier,
                anchorIndex: anchorIndex,
                hasMoved: true
            )
            refreshStudyROIOverlay()
            return true
        case .pendingAnchorPlacement, .deletingAnchor:
            return true
        }
    }

    private func endStudyROIInteraction(at point: CGPoint) -> Bool {
        if studyROIEditingMode == .createContour, activeMouseButton == .left,
           case .none = activeStudyROIGesture { return true }
        switch activeStudyROIGesture {
        case let .contourStroke(slice, points):
            activeStudyROIGesture = .none
            do {
                var completed = points
                if slice.imageRect.contains(point) {
                    completed.append(slice.worldPoint(horizontal: Double((point.x - slice.imageRect.minX) / slice.imageRect.width),
                                                       vertical: Double((point.y - slice.imageRect.minY) / slice.imageRect.height)))
                }
                let outline = try MetalStudyROIContourOutline(slice: slice, worldPoints: completed)
                if var draft = contourDraft {
                    try draft.add(outline)
                    contourDraft = draft
                } else {
                    contourDraft = MetalStudyROIContourDraft(outline: outline)
                }
                requestContourROI()
            } catch {
                contourROIError = error.localizedDescription
                studyROIMessageHandler?(error.localizedDescription)
                NSSound.beep()
            }
            refreshStudyROIOverlay()
            return true
        case let .contourDepth(slice, start, limit):
            updateContourDepth(to: point, slice: slice, start: start, limit: limit)
            activeStudyROIGesture = .none
            updateContourControls()
            return true
        case .none:
            return false
        case let .sphere(identifier, center):
            if let edge = studyROICanonicalWorldPoint(at: point) {
                studyROIStore?.updateSphere(identifier: identifier, center: center, edge: edge)
            }
            studyROIStore?.finishSphere(identifier: identifier)
            activeStudyROIGesture = .none
            setStudyROIEditingMode(.inactive)
            refreshStudyROIOverlay()
            return true
        case let .translating(identifier, start, hasMoved):
            if hasMoved, let current = studyROICanonicalWorldPoint(at: point) {
                studyROIStore?.translateROI(identifier, by: current - start)
            }
            studyROIStore?.finishTranslatingROI(identifier)
            activeStudyROIGesture = .none
            refreshStudyROIOverlay()
            return true
        case let .pendingAnchorPlacement(identifier):
            if let anchor = studyROICanonicalWorldPoint(at: point) {
                if studyROIStore?.addAnchor(anchor, to: identifier) == nil {
                    studyROIMessageHandler?(NSLocalizedString("That anchor could not form a stable surface. The ROI has not been changed.", comment: ""))
                    NSSound.beep()
                }
            }
            activeStudyROIGesture = .none
            refreshStudyROIOverlay()
            return true
        case let .movingAnchor(identifier, anchorIndex, hasMoved):
            if hasMoved, let anchor = studyROICanonicalWorldPoint(at: point) {
                studyROIStore?.moveAnchor(at: anchorIndex, to: anchor, in: identifier)
            }
            studyROIStore?.finishMovingAnchor(in: identifier)
            activeStudyROIGesture = .none
            refreshStudyROIOverlay()
            return true
        case let .deletingAnchor(identifier, anchorIndex):
            if studyROIAnchorHit(at: point)?.anchorIndex == anchorIndex {
                studyROIStore?.removeAnchor(at: anchorIndex, from: identifier)
            }
            activeStudyROIGesture = .none
            refreshStudyROIOverlay()
            return true
        }
    }

    private func studyROICanonicalWorldPoint(at point: CGPoint) -> SIMD3<Double>? {
        guard let displayed = renderer.mprROIWorldPoint(at: point, in: bounds) else { return nil }
        let transformed = studyROICurrentToCanonicalTransform * SIMD4<Float>(
            Float(displayed.x), Float(displayed.y), Float(displayed.z), 1
        )
        return SIMD3<Double>(Double(transformed.x), Double(transformed.y), Double(transformed.z))
    }

    private func updateContourControls() {
        let idle: Bool
        if case .none = activeStudyROIGesture { idle = true } else { idle = false }
        contourControls.update(draft: contourDraft, busy: isBuildingContourROI,
                               locked: isCommittingContourROI, canCreate: idle && contourDraft != nil)
    }

    private func removeLastContour() {
        guard var draft = contourDraft, !isCommittingContourROI else { return }
        draft.removeLast()
        if draft.sections.isEmpty {
            contourROICancellation?.cancel()
            contourROIGeneration &+= 1
            contourROICancellation = nil
            contourDraft = nil
            contourPreviewROI = nil
            contourPreviewCache = nil
            contourROIError = nil
            isBuildingContourROI = false
            updateContourControls()
            refreshStudyROIOverlay()
        } else {
            contourDraft = draft
            requestContourROI()
        }
    }

    private func createContourROI() {
        guard studyROIEditingMode == .createContour, contourDraft != nil, !isCommittingContourROI,
              case .none = activeStudyROIGesture else { return }
        requestContourROI(commit: true)
    }

    private func requestContourROI(commit: Bool = false) {
        guard let store = studyROIStore, let draft = contourDraft,
              !draft.sections.isEmpty, !isCommittingContourROI else { return }
        contourROICancellation?.cancel()
        contourROIGeneration &+= 1
        let generation = contourROIGeneration
        let cancellation = MetalStudyROIConstructionCancellation()
        contourROICancellation = cancellation
        isBuildingContourROI = true
        isCommittingContourROI = commit
        contourROIError = nil
        contourPreviewROI = nil
        contourPreviewCache = nil
        updateContourControls()
        refreshStudyROIOverlay()
        let sourceSeries = studyROISourceSeriesIdentifier
        let sourceStudy = studyROISourceStudyIdentifier
        let frameUID = studyROIFrameOfReferenceUID
        Self.contourROIBuildQueue.asyncAfter(deadline: .now() + (commit ? 0 : 0.08)) { [weak self, weak store] in
            guard !cancellation.isCancelled else { return }
            let result = Swift.Result {
                try MetalStudyROIContourSeed.build(draft, preview: !commit, isCancelled: { cancellation.isCancelled })
            }
            DispatchQueue.main.async { [weak self, weak store] in
                guard let self, let store, self.window != nil,
                      self.studyROIEditingMode == .createContour, self.contourROIGeneration == generation,
                      self.studyROIStore === store, self.studyROISourceSeriesIdentifier == sourceSeries else { return }
                self.isBuildingContourROI = false
                self.isCommittingContourROI = false
                self.contourROICancellation = nil
                switch result {
                case let .success(shape):
                    if commit {
                        let palette: [NSColor] = [.systemYellow, .systemPink, .systemTeal, .systemOrange, .systemPurple]
                        store.createContourROI(shape,
                            name: String(format: NSLocalizedString("ROI %d", comment: ""),
                                         store.rois.filter { $0.studyInstanceUID == sourceStudy }.count + 1),
                            studyInstanceUID: sourceStudy, frameOfReferenceUID: frameUID,
                            sourceSeriesIdentifier: sourceSeries, color: palette[store.rois.count % palette.count])
                        self.setStudyROIEditingMode(.inactive)
                    } else {
                        if shape.sectionMismatch > 0.25 {
                            self.contourROIError = MetalStudyROIContourSeed.Failure.conflictingSections.localizedDescription
                        } else if shape.sectionMismatch > 0 {
                            self.contourROIError = NSLocalizedString("Compare the yellow preview with your orange outlines before creating the ROI.", comment: "")
                        }
                        self.contourPreviewROI = MetalStudyROI(contourSeed: shape, name: "",
                            studyInstanceUID: sourceStudy, frameOfReferenceUID: frameUID,
                            sourceSeriesIdentifier: sourceSeries, color: .systemYellow)
                        self.contourPreviewCache = nil
                    }
                case let .failure(error):
                    self.contourROIError = error.localizedDescription
                    if commit { self.studyROIMessageHandler?(error.localizedDescription); NSSound.beep() }
                }
                self.updateContourControls()
                self.refreshStudyROIOverlay()
            }
        }
    }

    private func updateContourDepth(to point: CGPoint, slice: MetalMPRROISliceGeometry,
                                    start: Double, limit: ContourDepthLimit) {
        guard var draft = contourDraft else { return }
        let world = slice.worldPoint(horizontal: Double((point.x - slice.imageRect.minX) / slice.imageRect.width),
                                     vertical: Double((point.y - slice.imageRect.minY) / slice.imageRect.height))
        let z = draft.offset(at: world)
        switch limit {
        case .lower: draft.setRange(lower: min(z, draft.upperDepth - 1), upper: draft.upperDepth)
        case .upper: draft.setRange(lower: draft.lowerDepth, upper: max(z, draft.lowerDepth + 1))
        case .range:
            guard abs(z - start) >= 0.1 else { return }
            draft.setRange(lower: min(start, z), upper: max(start, z))
        }
        guard let previous = contourDraft,
              abs(previous.lowerDepth - draft.lowerDepth) > 0.01 || abs(previous.upperDepth - draft.upperDepth) > 0.01 else { return }
        contourDraft = draft
        requestContourROI()
    }

    private func contourDepthLine(at level: Double, slice: MetalMPRROISliceGeometry) -> (CGPoint, CGPoint)? {
        guard let draft = contourDraft, slice.planeRawValue != draft.reference.plane else { return nil }
        let corners = [slice.topLeftWorld, slice.topRightWorld, slice.bottomRightWorld, slice.bottomLeftWorld]
        let positions = [CGPoint(x: slice.imageRect.minX, y: slice.imageRect.minY),
                         CGPoint(x: slice.imageRect.maxX, y: slice.imageRect.minY),
                         CGPoint(x: slice.imageRect.maxX, y: slice.imageRect.maxY),
                         CGPoint(x: slice.imageRect.minX, y: slice.imageRect.maxY)]
        let depths = corners.map { draft.offset(at: $0) - level }
        guard (depths.max() ?? 0) - (depths.min() ?? 0) > 1e-8 else { return nil }
        var intersections: [CGPoint] = []
        func append(_ p: CGPoint) {
            if intersections.allSatisfy({ hypot($0.x - p.x, $0.y - p.y) > 0.1 }) { intersections.append(p) }
        }
        for edge in 0..<4 {
            let next = (edge + 1) % 4, a = depths[edge], b = depths[next]
            if abs(a) < 1e-8 { append(positions[edge]) }
            if (a < 0) != (b < 0), abs(a - b) > 1e-10 {
                let t = CGFloat(a / (a - b))
                append(CGPoint(x: positions[edge].x + (positions[next].x - positions[edge].x) * t,
                               y: positions[edge].y + (positions[next].y - positions[edge].y) * t))
            }
        }
        guard intersections.count >= 2 else { return nil }
        return (intersections[0], intersections[1])
    }

    private func contourDepthLimit(at point: CGPoint, slice: MetalMPRROISliceGeometry) -> ContourDepthLimit? {
        guard let draft = contourDraft else { return nil }
        func distance(_ line: (CGPoint, CGPoint)) -> CGFloat {
            let a = line.0, b = line.1, dx = b.x - a.x, dy = b.y - a.y
            let t = min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / max(dx * dx + dy * dy, 1e-12), 0), 1)
            return hypot(point.x - a.x - t * dx, point.y - a.y - t * dy)
        }
        let lower = contourDepthLine(at: draft.lowerDepth, slice: slice).map(distance) ?? .infinity
        let upper = contourDepthLine(at: draft.upperDepth, slice: slice).map(distance) ?? .infinity
        guard min(lower, upper) <= 7 else { return nil }
        return lower <= upper ? .lower : .upper
    }

    private func studyROIAnchorHit(at point: CGPoint) -> (anchorIndex: Int, distance: CGFloat)? {
        guard studyROIProjectionAvailable,
              let store = studyROIStore,
              let roi = store.selectedROI else { return nil }

        let slices = studyROISliceGeometries()

        let hitRadius: CGFloat = 8
        var closest: (anchorIndex: Int, distance: CGFloat)?
        for anchorIndex in roi.anchors.indices {
            for slice in slices {
                guard let screenPoint = slice.screenPoint(for: roi.anchors[anchorIndex].vector) else { continue }
                let distance = hypot(point.x - screenPoint.x, point.y - screenPoint.y)
                guard distance <= hitRadius,
                      closest == nil || distance < closest!.distance else { continue }
                closest = (anchorIndex, distance)
            }
        }
        return closest
    }

    private func reloadLegacyROIs(for pixList: [DCMPix]) {
        let dictionaries = MetalLegacyROISRBridge.roiDictionaries(forPixList: pixList)
        legacyROIsBySlice = Dictionary(grouping: dictionaries.compactMap(MetalLegacyROI.init(dictionary:))) {
            $0.sliceIndex
        }
        mprPreviewOverlayView.needsDisplay = true
    }

    fileprivate func drawLegacyROIOverlay() {
        guard renderer.displayMode == .stack2D,
              let rois = legacyROIsBySlice[renderer.currentSliceIndex],
              rois.isEmpty == false,
              let pix = renderer.currentPix else {
            return
        }
        let width = pix.widthWithoutLoading()
        let height = pix.heightWithoutLoading()
        guard width > 0, height > 0 else { return }

        let imageCorners = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: CGFloat(width), y: 0),
            CGPoint(x: CGFloat(width), y: CGFloat(height)),
            CGPoint(x: 0, y: CGFloat(height)),
        ].compactMap {
            legacyROIOverlayPoint(forPixelPoint: $0, sliceIndex: renderer.currentSliceIndex)
        }
        guard imageCorners.count == 4 else { return }

        NSGraphicsContext.saveGraphicsState()
        legacyROIPolylinePath(points: imageCorners, closed: true).addClip()
        for roi in rois {
            drawLegacyROI(roi)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawLegacyROI(_ roi: MetalLegacyROI) {
        let mappedPoints = roi.points.compactMap {
            legacyROIOverlayPoint(forPixelPoint: $0, sliceIndex: roi.sliceIndex)
        }
        let backingScale = max(window?.backingScaleFactor ?? 1, 1)
        let lineWidth = max(roi.thickness, 1 / backingScale)

        switch roi.kind {
        case .rectangle:
            drawLegacyROIPath(
                legacyROIRectanglePoints(roi.rect, sliceIndex: roi.sliceIndex),
                closed: true,
                roi: roi,
                lineWidth: lineWidth
            )
        case .oval:
            drawLegacyROIPath(
                legacyROIOvalPoints(roi.rect, sliceIndex: roi.sliceIndex),
                closed: true,
                roi: roi,
                lineWidth: lineWidth
            )
        case .arrow:
            drawLegacyROIPath(mappedPoints, closed: false, roi: roi, lineWidth: lineWidth)
            if mappedPoints.count >= 2 {
                drawLegacyROIArrowHead(
                    at: mappedPoints[0],
                    from: mappedPoints[1],
                    color: roi.color,
                    lineWidth: lineWidth
                )
            }
        case .point:
            let point = mappedPoints.first
                ?? legacyROIOverlayPoint(forPixelPoint: roi.rect.origin, sliceIndex: roi.sliceIndex)
            if let point {
                drawLegacyROIPoint(at: point, color: roi.color, lineWidth: lineWidth)
            }
        case .brush:
            drawLegacyROIBrush(roi)
        case .layer:
            drawLegacyROILayer(roi, mappedPoints: mappedPoints)
        case .text:
            break
        case .closedPolygon:
            drawLegacyROIPath(mappedPoints, closed: true, roi: roi, lineWidth: lineWidth)
        case .line, .openPolygon, .angle, .polyline:
            drawLegacyROIPath(mappedPoints, closed: false, roi: roi, lineWidth: lineWidth)
        }

        drawLegacyROIText(for: roi, mappedPoints: mappedPoints)
    }

    private func drawLegacyROIPath(
        _ points: [CGPoint],
        closed: Bool,
        roi: MetalLegacyROI,
        lineWidth: CGFloat
    ) {
        guard points.count >= 2 else { return }

        let path = roi.isSpline && points.count >= 3
            ? legacyROISplinePath(points: points, closed: closed)
            : legacyROIPolylinePath(points: points, closed: closed)
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        roi.color.setStroke()
        path.stroke()
    }

    private func legacyROIPolylinePath(points: [CGPoint], closed: Bool) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: points[0])
        for point in points.dropFirst() {
            path.line(to: point)
        }
        if closed {
            path.close()
        }
        return path
    }

    private func legacyROISplinePath(points: [CGPoint], closed: Bool) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: points[0])
        let segmentCount = closed ? points.count : points.count - 1
        for index in 0..<segmentCount {
            let p0 = legacyROISplinePoint(points, index: index - 1, closed: closed)
            let p1 = legacyROISplinePoint(points, index: index, closed: closed)
            let p2 = legacyROISplinePoint(points, index: index + 1, closed: closed)
            let p3 = legacyROISplinePoint(points, index: index + 2, closed: closed)
            let control1 = CGPoint(
                x: p1.x + (p2.x - p0.x) / 6,
                y: p1.y + (p2.y - p0.y) / 6
            )
            let control2 = CGPoint(
                x: p2.x - (p3.x - p1.x) / 6,
                y: p2.y - (p3.y - p1.y) / 6
            )
            path.curve(to: p2, controlPoint1: control1, controlPoint2: control2)
        }
        if closed {
            path.close()
        }
        return path
    }

    private func legacyROISplinePoint(_ points: [CGPoint], index: Int, closed: Bool) -> CGPoint {
        if closed {
            let wrappedIndex = (index % points.count + points.count) % points.count
            return points[wrappedIndex]
        }
        return points[min(max(index, 0), points.count - 1)]
    }

    private func legacyROIRectanglePoints(_ rect: CGRect, sliceIndex: Int) -> [CGPoint] {
        [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
        ].compactMap { legacyROIOverlayPoint(forPixelPoint: $0, sliceIndex: sliceIndex) }
    }

    private func legacyROIOvalPoints(_ rect: CGRect, sliceIndex: Int) -> [CGPoint] {
        guard rect.width > 0, rect.height > 0 else { return [] }
        let segmentCount = 64
        return (0..<segmentCount).compactMap { index in
            let angle = CGFloat(index) / CGFloat(segmentCount) * 2 * .pi
            let pixelPoint = CGPoint(
                x: rect.midX + cos(angle) * rect.width * 0.5,
                y: rect.midY + sin(angle) * rect.height * 0.5
            )
            return legacyROIOverlayPoint(forPixelPoint: pixelPoint, sliceIndex: sliceIndex)
        }
    }

    private func drawLegacyROIPoint(at point: CGPoint, color: NSColor, lineWidth: CGFloat) {
        let radius: CGFloat = 8
        let path = NSBezierPath(ovalIn: CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
        path.lineWidth = lineWidth
        color.setStroke()
        path.stroke()

        let center = NSBezierPath(ovalIn: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4))
        color.setFill()
        center.fill()
    }

    private func drawLegacyROIArrowHead(
        at tip: CGPoint,
        from previous: CGPoint,
        color: NSColor,
        lineWidth: CGFloat
    ) {
        let angle = atan2(tip.y - previous.y, tip.x - previous.x)
        let length = max(9, lineWidth * 4)
        let spread = CGFloat.pi / 7
        let path = NSBezierPath()
        path.move(to: tip)
        path.line(to: CGPoint(
            x: tip.x - cos(angle - spread) * length,
            y: tip.y - sin(angle - spread) * length
        ))
        path.move(to: tip)
        path.line(to: CGPoint(
            x: tip.x - cos(angle + spread) * length,
            y: tip.y - sin(angle + spread) * length
        ))
        path.close()
        color.setFill()
        path.fill()
    }

    private func drawLegacyROIBrush(_ roi: MetalLegacyROI) {
        guard let maskImage = roi.maskImage,
              let maskRect = roi.maskRect,
              let context = NSGraphicsContext.current?.cgContext,
              let transform = legacyROIPixelToOverlayTransform(sliceIndex: roi.sliceIndex) else {
            return
        }

        context.saveGState()
        context.concatenate(transform)
        context.clip(to: maskRect, mask: maskImage)
        context.setFillColor(roi.color.cgColor)
        context.fill(maskRect)
        context.restoreGState()
    }

    private func drawLegacyROILayer(_ roi: MetalLegacyROI, mappedPoints: [CGPoint]) {
        guard let layerImage = roi.layerImage,
              let context = NSGraphicsContext.current?.cgContext else {
            return
        }

        let imageSize = layerImage.size
        let destinationRect: CGRect
        let transform: CGAffineTransform
        if mappedPoints.count >= 4, imageSize.width > 0, imageSize.height > 0 {
            let topLeft = mappedPoints[0]
            let topRight = mappedPoints[1]
            let bottomLeft = mappedPoints[3]
            transform = CGAffineTransform(
                a: (topRight.x - topLeft.x) / imageSize.width,
                b: (topRight.y - topLeft.y) / imageSize.width,
                c: (bottomLeft.x - topLeft.x) / imageSize.height,
                d: (bottomLeft.y - topLeft.y) / imageSize.height,
                tx: topLeft.x,
                ty: topLeft.y
            )
            destinationRect = CGRect(origin: .zero, size: imageSize)
        } else {
            guard roi.rect.width > 0,
                  roi.rect.height > 0,
                  let pixelTransform = legacyROIPixelToOverlayTransform(sliceIndex: roi.sliceIndex) else {
                return
            }
            transform = pixelTransform
            destinationRect = roi.rect
        }

        context.saveGState()
        context.concatenate(transform)
        layerImage.draw(
            in: destinationRect,
            from: .zero,
            operation: .sourceOver,
            fraction: roi.color.alphaComponent,
            respectFlipped: true,
            hints: nil
        )
        context.restoreGState()
    }

    private func drawLegacyROIText(for roi: MetalLegacyROI, mappedPoints: [CGPoint]) {
        guard roi.displaysText else { return }
        var lines = roi.textLines
        if roi.kind == .text && lines.isEmpty {
            lines = [roi.name, roi.comments].filter { $0.isEmpty == false }
        } else if lines.isEmpty,
                  roi.name.isEmpty == false,
                  roi.name.caseInsensitiveCompare("Unnamed") != .orderedSame {
            lines = [roi.name]
        }
        guard lines.isEmpty == false else { return }

        let fallbackPixelAnchor: CGPoint
        switch roi.kind {
        case .point, .text:
            fallbackPixelAnchor = roi.rect.origin
        case .brush:
            fallbackPixelAnchor = CGPoint(x: roi.maskRect?.maxX ?? roi.rect.maxX, y: roi.maskRect?.maxY ?? roi.rect.maxY)
        default:
            fallbackPixelAnchor = CGPoint(x: roi.rect.maxX, y: roi.rect.maxY)
        }
        let anchor = mappedPoints.last
            ?? legacyROIOverlayPoint(forPixelPoint: fallbackPixelAnchor, sliceIndex: roi.sliceIndex)
        guard let anchor else { return }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: roi.color,
            .backgroundColor: NSColor.black.withAlphaComponent(0.68),
            .paragraphStyle: paragraph,
        ]
        NSAttributedString(string: lines.joined(separator: "\n"), attributes: attributes)
            .draw(at: CGPoint(x: anchor.x + 6, y: anchor.y + 4))
    }

    private func legacyROIOverlayPoint(forPixelPoint point: CGPoint, sliceIndex: Int) -> CGPoint? {
        guard let metalViewPoint = renderer.stackScreenPoint(
            for: point,
            sliceIndex: sliceIndex,
            in: bounds
        ) else {
            return nil
        }
        return mprPreviewOverlayView.convert(metalViewPoint, from: self)
    }

    private func legacyROIPixelToOverlayTransform(sliceIndex: Int) -> CGAffineTransform? {
        guard let origin = legacyROIOverlayPoint(forPixelPoint: .zero, sliceIndex: sliceIndex),
              let unitX = legacyROIOverlayPoint(forPixelPoint: CGPoint(x: 1, y: 0), sliceIndex: sliceIndex),
              let unitY = legacyROIOverlayPoint(forPixelPoint: CGPoint(x: 0, y: 1), sliceIndex: sliceIndex) else {
            return nil
        }
        return CGAffineTransform(
            a: unitX.x - origin.x,
            b: unitX.y - origin.y,
            c: unitY.x - origin.x,
            d: unitY.y - origin.y,
            tx: origin.x,
            ty: origin.y
        )
    }

    private func studyROISliceGeometries() -> [MetalMPRROISliceGeometry] {
        renderer.mprROISliceGeometries(in: bounds).map {
            $0.applyingWorldTransform(studyROICurrentToCanonicalTransform)
        }
    }

    fileprivate func drawStudyROIOverlay() {
        if studyROIEditingMode == .createContour {
            drawContourROIOverlay()
            return
        }
        guard renderer.displayMode == .mpr3D,
              studyROIProjectionAvailable,
              let store = studyROIStore,
              let roi = displayedStudyROI else { return }

        // Compare the contour's inputs, not display-only state such as WL/WW.
        let slices = studyROISliceGeometries()
        let cache: StudyROIContourCache
        if let existing = studyROIContourCache,
           existing.storeRevision == store.revision,
           existing.slices == slices,
           existing.roiIdentifier == roi.id {
            cache = existing
        } else {
            let segments = slices.flatMap { MetalStudyROIContourBuilder.segments(for: roi, slice: $0) }
            cache = StudyROIContourCache(
                storeRevision: store.revision,
                roiIdentifier: roi.id,
                slices: slices,
                segments: segments
            )
            studyROIContourCache = cache
        }

        let backingScale = max(window?.backingScaleFactor ?? 1, 1)
        let path = NSBezierPath()
        for segment in cache.segments {
            path.move(to: studyROIOverlayPoint(fromMetalViewPoint: segment.start))
            path.line(to: studyROIOverlayPoint(fromMetalViewPoint: segment.end))
        }
        path.lineWidth = max(2 / backingScale, 1)
        path.lineCapStyle = .round
        roi.color.setStroke()
        path.stroke()

        let manualAnchorColor = NSColor.systemRed
        let automaticAnchorColor = NSColor.systemYellow
        for anchorIndex in roi.anchors.indices {
            let anchor = roi.anchors[anchorIndex]
            let anchorKind = roi.anchorKind(at: anchorIndex)
            for slice in cache.slices {
                guard let metalViewPoint = slice.screenPoint(for: anchor.vector) else { continue }
                let point = studyROIOverlayPoint(fromMetalViewPoint: metalViewPoint)
                switch anchorKind {
                case .manual:
                    let outerMarker = studyROIAnchorDiamond(center: point, radius: 5)
                    NSColor.black.setFill()
                    outerMarker.fill()
                    let innerMarker = studyROIAnchorDiamond(center: point, radius: 3.5)
                    manualAnchorColor.setFill()
                    innerMarker.fill()
                case .automatic:
                    let outerMarker = NSBezierPath(
                        ovalIn: CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7)
                    )
                    NSColor.black.setFill()
                    outerMarker.fill()
                    let innerMarker = NSBezierPath(
                        ovalIn: CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)
                    )
                    automaticAnchorColor.setFill()
                    innerMarker.fill()
                }
            }
        }

        let status = String(
            format: NSLocalizedString("%@  %.3f mL  (%d manual, %d auto)", comment: ""),
            roi.name,
            roi.volumeML,
            roi.manualAnchorCount,
            roi.automaticAnchorCount
        )
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: roi.color,
            .backgroundColor: NSColor.black.withAlphaComponent(0.65),
        ]
        NSAttributedString(string: status, attributes: attributes).draw(at: CGPoint(x: 12, y: 56))
    }

    private func drawContourROIOverlay() {
        let slices = studyROISliceGeometries()
        if let roi = contourPreviewROI {
            let cache: StudyROIContourCache
            if let existing = contourPreviewCache, existing.slices == slices, existing.roiIdentifier == roi.id {
                cache = existing
            } else {
                cache = StudyROIContourCache(storeRevision: contourROIGeneration, roiIdentifier: roi.id,
                    slices: slices, segments: slices.flatMap { MetalStudyROIContourBuilder.segments(for: roi, slice: $0) })
                contourPreviewCache = cache
            }
            let path = NSBezierPath()
            for segment in cache.segments {
                path.move(to: studyROIOverlayPoint(fromMetalViewPoint: segment.start))
                path.line(to: studyROIOverlayPoint(fromMetalViewPoint: segment.end))
            }
            NSColor.systemYellow.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
        for slice in slices {
            if let draft = contourDraft {
                NSColor.systemOrange.setStroke()
                for outline in draft.sections where outline.plane == slice.planeRawValue {
                    drawContourROIStroke(outline.worldPoints, slice: slice, closed: true)
                }
            }
            if case let .contourStroke(activeSlice, points) = activeStudyROIGesture,
               activeSlice.planeRawValue == slice.planeRawValue {
                NSColor.systemYellow.setStroke()
                drawContourROIStroke(points, slice: slice, closed: false)
            }
            if let draft = contourDraft, draft.planeCount == 1 {
                for level in [draft.lowerDepth, draft.upperDepth] {
                    guard let line = contourDepthLine(at: level, slice: slice) else { continue }
                    let a = studyROIOverlayPoint(fromMetalViewPoint: line.0)
                    let b = studyROIOverlayPoint(fromMetalViewPoint: line.1)
                    let path = NSBezierPath()
                    path.move(to: a); path.line(to: b)
                    path.lineWidth = 1
                    path.setLineDash([5, 4], count: 2, phase: 0)
                    NSColor.systemTeal.setStroke()
                    path.stroke()
                    let center = CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
                    NSColor.systemTeal.setFill()
                    NSBezierPath(rect: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)).fill()
                }
            }
        }
        let instruction: String
        switch contourDraft?.planeCount ?? 0 {
        case 0: instruction = NSLocalizedString("Trace an outline in any view.", comment: "")
        case 1: instruction = NSLocalizedString("Trace another view or Option-drag there to set depth.", comment: "")
        case 2: instruction = NSLocalizedString("Trace the third view or create the ROI.", comment: "")
        default: instruction = NSLocalizedString("Redraw any outline or create the ROI.", comment: "")
        }
        let status = contourROIError ?? (isCommittingContourROI
            ? NSLocalizedString("Creating ROI...", comment: "") : instruction)
        NSAttributedString(string: status, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.systemYellow,
            .backgroundColor: NSColor.black.withAlphaComponent(0.65)
        ]).draw(in: CGRect(x: 12, y: 56, width: max(0, bounds.width - 24), height: 52))
    }

    private func drawContourROIStroke(_ points: [SIMD3<Double>], slice: MetalMPRROISliceGeometry, closed: Bool) {
        guard let first = points.first else { return }
        let normal = simd_normalize(simd_cross(slice.topRightWorld - slice.topLeftWorld,
                                              slice.bottomLeftWorld - slice.topLeftWorld))
        guard abs(simd_dot(first - slice.topLeftWorld, normal)) <= 0.35 else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: mprPreviewOverlayView.convert(slice.imageRect, from: self)).addClip()
        let path = NSBezierPath()
        var started = false
        for point in points {
            guard let projected = slice.projectedScreenPoint(for: point) else { continue }
            let screen = studyROIOverlayPoint(fromMetalViewPoint: projected)
            if started { path.line(to: screen) } else { path.move(to: screen); started = true }
        }
        if closed { path.close() }
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }

    private func studyROIAnchorDiamond(center: CGPoint, radius: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: center.x, y: center.y + radius))
        path.line(to: CGPoint(x: center.x + radius, y: center.y))
        path.line(to: CGPoint(x: center.x, y: center.y - radius))
        path.line(to: CGPoint(x: center.x - radius, y: center.y))
        path.close()
        return path
    }

    /// ROI hit-testing and slice projection use the MTKView's unflipped AppKit
    /// coordinates. The annotation overlay is deliberately flipped so its labels
    /// can be laid out from the top edge, so projected ROI points must cross that
    /// coordinate-system boundary before they are drawn.
    private func studyROIOverlayPoint(fromMetalViewPoint point: CGPoint) -> CGPoint {
        mprPreviewOverlayView.convert(point, from: self)
    }

    private func stepThroughCurrentMode(by stepCount: Int, event: NSEvent, at point: CGPoint? = nil) {
        if renderer.displayMode.isMPRLike {
            let axis = mprScrollAxis(for: event, at: point)
            // The sagittal storage axis is opposite to the view-facing
            // push/pull convention used by the scroll mouse tool.
            let viewDirection: Float = axis == 0 ? 1 : -1
            renderer.moveMPRPlane(axis: axis, by: Float(stepCount) * viewDirection)
        } else {
            renderer.stepSlice(by: stepCount)
        }
    }

    private func mprScrollAxis(for event: NSEvent, at point: CGPoint?) -> Int {
        if let mprScrollAxisOverride {
            return mprScrollAxisOverride
        }
        if let point,
           let slicePlaneAxis = renderer.mprSlicePlaneAxis(at: point, in: bounds) {
            return slicePlaneAxis
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.option) {
            return 0
        }
        if flags.contains(.shift) {
            return 1
        }
        return 2
    }

    private func updateMPRPreviewDivider(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        renderer.setMPRPreviewDividerLocation(point.x, in: bounds)
        needsDisplay = true
        mprPreviewOverlayView.needsDisplay = true
        mprPreviewOverlayView.window?.invalidateCursorRects(for: mprPreviewOverlayView)
    }

    private func updatePointerCursor(at point: CGPoint, event: NSEvent) {
        updatePointerCursor(at: point, modifierFlags: event.modifierFlags)
    }

    private func updatePointerCursor(
        at point: CGPoint,
        modifierFlags: NSEvent.ModifierFlags
    ) {
        if isSelectingROIWindow {
            resetMPRLineCursor()
            Self.roiWindowCursor.set()
            return
        }
        if patientPointPlacementHandler != nil {
            resetMPRLineCursor()
            MetalViewerMouseToolArtwork.openCenterCrosshairCursor.set()
            return
        }
        if renderer.displayMode == .mpr3D,
           studyROIProjectionAvailable,
           studyROIEditingMode == .translate,
           renderer.mprROIWorldPoint(at: point, in: bounds) != nil {
            resetMPRLineCursor()
            NSCursor.openHand.set()
            return
        }
        if renderer.displayMode == .mpr3D,
           studyROIProjectionAvailable,
           studyROIEditingMode == .createContour,
           renderer.mprROIWorldPoint(at: point, in: bounds) != nil {
            resetMPRLineCursor()
            if !contourControls.isHidden, contourControls.frame.contains(point) { return }
            if modifierFlags.contains(.option), let draft = contourDraft, draft.planeCount == 1,
               let slice = studyROISliceGeometries().first(where: { $0.imageRect.contains(point) }),
               slice.planeRawValue != draft.reference.plane {
                MetalViewerMouseToolArtwork.openCenterCrosshairCursor.set()
            } else {
                MetalViewerMouseToolArtwork.outlinePenCursor.set()
            }
            return
        }
        if renderer.displayMode == .mpr3D,
           studyROIProjectionAvailable,
           studyROIEditingMode == .createSphere,
           renderer.mprROIWorldPoint(at: point, in: bounds) != nil {
            resetMPRLineCursor()
            MetalViewerMouseToolArtwork.openCenterCrosshairCursor.set()
            return
        }

        let tool = mouseToolAssignments.resolvedTool(
            for: .left,
            modifierFlags: modifierFlags
        )
        guard renderer.displayMode.isMPRLike, tool == .rotate else {
            resetMPRLineCursor()
            MetalViewerMouseToolArtwork.cursor(for: tool).set()
            return
        }

        guard let pointer = renderer.mprPreviewLinePointer(at: point, in: bounds) else {
            resetMPRLineCursor()
            MetalViewerMouseToolArtwork.cursor(for: tool).set()
            return
        }

        mprLineCursor(for: pointer).set()
    }

    private func resetMPRLineCursor() {
        mprLineCursorCache = nil
        mprLineCursorContinuousAngle = nil
    }

    private func updateActiveMPRLineCursor() {
        guard let pointer = renderer.activeMPRPreviewLinePointer() else {
            return
        }
        mprLineCursor(for: pointer).set()
    }

    private func updateMouseAnnotationState(from point: CGPoint, notify: Bool = true) {
        mouseAnnotationPoint = point
        guard renderer.displayMode == .stack2D else {
            renderer.updateMPRHover(at: point, in: bounds)
            if mouseAnnotationState != nil {
                mouseAnnotationState = nil
                if notify { annotationStateDidChange?() }
            }
            return
        }

        guard renderer.currentPix != nil else {
            if mouseAnnotationState != nil {
                mouseAnnotationState = nil
                if notify { annotationStateDidChange?() }
            }
            return
        }

        guard let normalizedImagePoint = renderer.normalizedImagePoint(for: point, in: bounds),
              let nextMouseAnnotationState = mouseAnnotationState(normalizedImagePoint: normalizedImagePoint) else {
            if mouseAnnotationState != nil {
                mouseAnnotationState = nil
                if notify { annotationStateDidChange?() }
            }
            return
        }

        mouseAnnotationState = nextMouseAnnotationState
        if notify { annotationStateDidChange?() }
    }

    private func mouseAnnotationState(normalizedImagePoint: CGPoint) -> MouseAnnotationState? {
        guard let storedPixels = renderer.currentSlicePixels else {
            return nil
        }

        let width = storedPixels.width
        let height = storedPixels.height

        let pixelX = max(0, min(CGFloat(width - 1), normalizedImagePoint.x * CGFloat(width)))
        let pixelY = max(0, min(CGFloat(height - 1), normalizedImagePoint.y * CGFloat(height)))
        let sampleX = min(max(Int(pixelX), 0), width - 1)
        let sampleY = min(max(Int(pixelY), 0), height - 1)
        guard let pixelValue = storedPixels.rescaledValue(x: sampleX, y: sampleY) else {
            return nil
        }

        guard let dicomPoint = renderer.currentSliceGeometry?.dicomPoint(
            pixelX: Double(pixelX),
            pixelY: Double(pixelY)
        ) else {
            return nil
        }

        return MouseAnnotationState(
            pixelPoint: CGPoint(x: pixelX, y: pixelY),
            pixelValue: pixelValue,
            dicomPoint: SIMD3<Float>(Float(dicomPoint.x), Float(dicomPoint.y), Float(dicomPoint.z))
        )
    }
}
