import Foundation
import simd

final class MetalStudyROIConstructionCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

struct MetalStudyROIContourOutline: Sendable {
    let plane: Int
    let origin: SIMD3<Double>
    let horizontal: SIMD3<Double>
    let vertical: SIMD3<Double>
    let normal: SIMD3<Double>
    let points: [SIMD2<Double>]

    init(slice: MetalMPRROISliceGeometry, worldPoints: [SIMD3<Double>]) throws {
        plane = slice.planeRawValue
        origin = slice.topLeftWorld
        horizontal = simd_normalize(slice.topRightWorld - origin)
        vertical = simd_normalize(slice.bottomLeftWorld - origin)
        normal = simd_normalize(simd_cross(horizontal, vertical))
        guard horizontal.x.isFinite, vertical.x.isFinite, normal.x.isFinite,
              abs(simd_dot(horizontal, vertical)) < 0.001 else { throw MetalStudyROIContourSeed.Failure.invalidOutline }
        var clean: [SIMD2<Double>] = []
        for point in worldPoints {
            let offset = point - origin
            let p = SIMD2<Double>(simd_dot(offset, horizontal), simd_dot(offset, vertical))
            guard p.x.isFinite, p.y.isFinite else { continue }
            if clean.last.map({ simd_distance($0, p) >= 0.1 }) ?? true { clean.append(p) }
        }
        if clean.count > 1, simd_distance(clean[0], clean[clean.count - 1]) < 0.1 { clean.removeLast() }
        guard clean.count >= 3, clean.count <= 4096 else { throw MetalStudyROIContourSeed.Failure.invalidOutline }
        var tolerance = 0.1
        var polygon = Self.simplified(clean, tolerance: tolerance)
        while polygon.count > 512 {
            tolerance *= 1.25
            polygon = Self.simplified(clean, tolerance: tolerance)
        }
        let area = polygon.indices.reduce(0.0) { value, index in
            let a = polygon[index], b = polygon[(index + 1) % polygon.count]
            return value + a.x * b.y - a.y * b.x
        }
        guard polygon.count >= 3, abs(area) >= 0.5 else { throw MetalStudyROIContourSeed.Failure.invalidOutline }
        for first in polygon.indices {
            for second in (first + 1)..<polygon.count {
                if second == first + 1 || (first == 0 && second == polygon.count - 1) { continue }
                if Self.crosses(polygon[first], polygon[(first + 1) % polygon.count],
                                polygon[second], polygon[(second + 1) % polygon.count]) {
                    throw MetalStudyROIContourSeed.Failure.selfIntersection
                }
            }
        }
        points = polygon
    }

    var worldPoints: [SIMD3<Double>] { points.map { origin + horizontal * $0.x + vertical * $0.y } }

    static func centroid(of polygon: [SIMD2<Double>]) -> SIMD2<Double> {
        var area = 0.0, moment = SIMD2<Double>.zero
        for index in polygon.indices {
            let a = polygon[index], b = polygon[(index + 1) % polygon.count]
            let cross = a.x * b.y - a.y * b.x
            area += cross
            moment += (a + b) * cross
        }
        return moment / (3 * area)
    }

    static func signedDistance(_ p: SIMD2<Double>, polygon: [SIMD2<Double>]) -> Double {
        var inside = false, squared = Double.infinity
        for index in polygon.indices {
            let a = polygon[index], b = polygon[(index + 1) % polygon.count], edge = b - a
            let t = min(max(simd_dot(p - a, edge) / max(simd_length_squared(edge), 1e-12), 0), 1)
            squared = min(squared, simd_length_squared(p - a - edge * t))
            if (a.y > p.y) != (b.y > p.y), p.x < a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y) { inside.toggle() }
        }
        return sqrt(squared) * (inside ? -1 : 1)
    }

    private static func simplified(_ points: [SIMD2<Double>], tolerance: Double) -> [SIMD2<Double>] {
        let ring = points + [points[0]]
        let opposite = points.indices.max { simd_length_squared(points[$0] - points[0]) < simd_length_squared(points[$1] - points[0]) } ?? 1
        var retained: Set<Int> = [0, opposite, points.count]
        var pending = [(0, opposite), (opposite, points.count)]
        while let (start, end) = pending.popLast() {
            guard end > start + 1 else { continue }
            let edge = ring[end] - ring[start]
            var furthest = start, maximum = tolerance * tolerance
            for index in (start + 1)..<end {
                let offset = ring[index] - ring[start]
                let t = min(max(simd_dot(offset, edge) / max(simd_length_squared(edge), 1e-12), 0), 1)
                let squared = simd_length_squared(offset - edge * t)
                if squared > maximum { maximum = squared; furthest = index }
            }
            if furthest != start { retained.insert(furthest); pending.append((start, furthest)); pending.append((furthest, end)) }
        }
        return retained.sorted().filter { $0 < points.count }.map { ring[$0] }
    }

    private static func crosses(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>, _ d: SIMD2<Double>) -> Bool {
        func cross(_ u: SIMD2<Double>, _ v: SIMD2<Double>) -> Double { u.x * v.y - u.y * v.x }
        if cross(b - a, c - a) * cross(b - a, d - a) < -1e-10,
           cross(d - c, a - c) * cross(d - c, b - c) < -1e-10 { return true }
        func onSegment(_ p: SIMD2<Double>, _ start: SIMD2<Double>, _ end: SIMD2<Double>) -> Bool {
            abs(cross(end - start, p - start)) < 1e-8
                && p.x >= min(start.x, end.x) - 1e-8 && p.x <= max(start.x, end.x) + 1e-8
                && p.y >= min(start.y, end.y) - 1e-8 && p.y <= max(start.y, end.y) + 1e-8
        }
        return onSegment(a, c, d) || onSegment(b, c, d) || onSegment(c, a, b) || onSegment(d, a, b)
    }
}

struct MetalStudyROIContourDraft: Sendable {
    let reference: MetalStudyROIContourOutline
    private(set) var sections: [MetalStudyROIContourOutline]
    private(set) var lowerDepth: Double = -10
    private(set) var upperDepth: Double = 10
    var roundEnds = true
    var depth: Double { upperDepth - lowerDepth }
    var sectionDepths: [Double] { sections.map { offset(at: $0.origin) } }

    init(outline: MetalStudyROIContourOutline) { reference = outline; sections = [outline] }

    func offset(at point: SIMD3<Double>) -> Double { simd_dot(point - reference.origin, reference.normal) }

    mutating func add(_ outline: MetalStudyROIContourOutline) throws {
        guard outline.plane == reference.plane, abs(simd_dot(outline.normal, reference.normal)) > 0.999,
              outline.worldPoints.allSatisfy({ abs(simd_dot($0 - outline.origin, reference.normal)) <= 0.1 }) else {
            throw MetalStudyROIContourSeed.Failure.nonparallel
        }
        let z = offset(at: outline.origin)
        if let index = sections.firstIndex(where: { abs(offset(at: $0.origin) - z) < 0.2 }) { sections.remove(at: index) }
        guard sections.count < 16 else { throw MetalStudyROIContourSeed.Failure.tooManySections }
        sections.append(outline)
        setRange(lower: lowerDepth, upper: upperDepth)
    }

    mutating func setRange(lower: Double, upper: Double) {
        guard lower.isFinite, upper.isFinite else { return }
        lowerDepth = min(min(lower, upper), (sectionDepths.min() ?? 0) - 0.5)
        upperDepth = max(max(lower, upper), (sectionDepths.max() ?? 0) + 0.5)
    }

    mutating func setDepth(_ depth: Double) {
        guard depth.isFinite else { return }
        let minimum = (sectionDepths.min() ?? 0) - 0.5
        let maximum = (sectionDepths.max() ?? 0) + 0.5
        let half = max(min(max(depth, 1), 500), maximum - minimum) * 0.5
        let center = min(max((lowerDepth + upperDepth) * 0.5, maximum - half), minimum + half)
        lowerDepth = center - half
        upperDepth = center + half
    }

    mutating func removeLast() { if !sections.isEmpty { sections.removeLast() } }
}

enum MetalStudyROIContourSeed {
    enum Failure: LocalizedError {
        case invalidOutline, selfIntersection, nonparallel, tooManySections, invalidDepth, tooLarge, underresolved, cancelled
        var errorDescription: String? {
            switch self {
            case .invalidOutline: return "The contour is too small or incomplete."
            case .selfIntersection: return "The contour crosses itself."
            case .nonparallel: return "Additional contours must be drawn on parallel slices of the same view."
            case .tooManySections: return "This ROI already has 16 contour sections."
            case .invalidDepth: return "Set a depth of at least 1 mm that includes the contour slices."
            case .tooLarge: return "The selected ROI extent is too large."
            case .underresolved: return "The selected region is too thin for its reconstruction grid. Increase its depth or reduce its extent."
            case .cancelled: return "ROI construction was cancelled."
            }
        }
    }

    struct Result: Sendable {
        let center: SIMD3<Double>
        let radiusMM: Double
        let field: MetalStudyROIVoxelField
        let anchors: [SIMD3<Double>]
        let volumeMM3: Double
    }

    private struct DistanceImage {
        let origin: SIMD2<Double>
        let width: Int, height: Int
        let spacing: Double
        let values: [Float]

        init(polygon: [SIMD2<Double>], minimum: SIMD2<Double>, maximum: SIMD2<Double>, spacing: Double,
             isCancelled: @Sendable () -> Bool) throws {
            origin = minimum
            self.spacing = spacing
            width = Int(ceil((maximum.x - minimum.x) / spacing)) + 1
            height = Int(ceil((maximum.y - minimum.y) / spacing)) + 1
            var result = Array(repeating: Float(0), count: width * height)
            for y in 0..<height {
                if isCancelled() { throw Failure.cancelled }
                for x in 0..<width {
                    result[y * width + x] = Float(MetalStudyROIContourOutline.signedDistance(
                        minimum + SIMD2<Double>(Double(x), Double(y)) * spacing, polygon: polygon))
                }
            }
            values = result
        }

        func value(at point: SIMD2<Double>) -> Double {
            let c = (point - origin) / spacing
            let clipped = simd_min(simd_max(c, .zero), SIMD2<Double>(Double(width - 1), Double(height - 1)))
            let x0 = Int(floor(clipped.x)), y0 = Int(floor(clipped.y))
            let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
            let fx = clipped.x - Double(x0), fy = clipped.y - Double(y0)
            let value = (Double(values[y0 * width + x0]) * (1 - fx) + Double(values[y0 * width + x1]) * fx) * (1 - fy)
                + (Double(values[y1 * width + x0]) * (1 - fx) + Double(values[y1 * width + x1]) * fx) * fy
            return value + simd_distance(c, clipped) * spacing
        }
    }

    static func build(_ draft: MetalStudyROIContourDraft, preview: Bool = false,
                      isCancelled: @escaping @Sendable () -> Bool) throws -> Result {
        precondition(!Thread.isMainThread)
        guard !draft.sections.isEmpty, draft.depth.isFinite, (1...500).contains(draft.depth),
              draft.sectionDepths.allSatisfy({ $0 > draft.lowerDepth && $0 < draft.upperDepth }) else { throw Failure.invalidDepth }
        let frame = draft.reference
        let sections = draft.sections.sorted { draft.offset(at: $0.origin) < draft.offset(at: $1.origin) }
        let polygons = sections.map { outline in
            outline.worldPoints.map { point in
                let offset = point - frame.origin
                return SIMD2<Double>(simd_dot(offset, frame.horizontal), simd_dot(offset, frame.vertical))
            }
        }
        let centers = polygons.map { MetalStudyROIContourOutline.centroid(of: $0) }
        let vertices = polygons.flatMap { $0 }
        let lower = vertices.reduce(vertices[0]) { simd_min($0, $1) }
        let upper = vertices.reduce(vertices[0]) { simd_max($0, $1) }
        let corners = [lower.x, upper.x].flatMap { x in
            [lower.y, upper.y].flatMap { y in
                [draft.lowerDepth, draft.upperDepth].map { frame.origin + frame.horizontal * x + frame.vertical * y + frame.normal * $0 }
            }
        }
        let worldMinimum = corners.reduce(corners[0]) { simd_min($0, $1) }
        let worldMaximum = corners.reduce(corners[0]) { simd_max($0, $1) }
        let extent = worldMaximum - worldMinimum
        guard extent.x.isFinite, extent.y.isFinite, extent.z.isFinite, simd_reduce_max(extent) <= 600 else { throw Failure.tooLarge }
        var spacing = min(preview ? 1.0 : 0.5, draft.depth * 0.25)
        let budget = preview ? 200_000 : 1_500_000
        func size() -> MetalStudyROIGridDimensions {
            let padded = extent + SIMD3<Double>(repeating: max(2, spacing * 3) * 2)
            return .init(x: Int(ceil(padded.x / spacing)) + 1, y: Int(ceil(padded.y / spacing)) + 1,
                         z: Int(ceil(padded.z / spacing)) + 1)
        }
        while size().voxelCount > budget { spacing *= 1.1 }
        guard draft.depth / spacing >= 2 else { throw Failure.underresolved }
        let dimensions = size(), padding = max(2, spacing * 3)
        let origin = worldMinimum - SIMD3<Double>(repeating: padding)
        let images = try polygons.map { polygon in
            try DistanceImage(polygon: polygon, minimum: lower - SIMD2<Double>(repeating: padding),
                              maximum: upper + SIMD2<Double>(repeating: padding), spacing: spacing, isCancelled: isCancelled)
        }
        let depths = sections.map { draft.offset(at: $0.origin) }
        let rounding = draft.roundEnds
            ? min(5, draft.depth * 0.25, max(0, min(depths[0] - draft.lowerDepth, draft.upperDepth - depths[depths.count - 1]))) : 0
        var bytes = Array(repeating: UInt8(0), count: dimensions.voxelCount)
        var insideCount = 0
        for z in 1..<(dimensions.z - 1) {
            if isCancelled() { throw Failure.cancelled }
            for y in 1..<(dimensions.y - 1) {
                for x in 1..<(dimensions.x - 1) {
                    let p = origin + SIMD3<Double>(Double(x), Double(y), Double(z)) * spacing - frame.origin
                    let depth = simd_dot(p, frame.normal)
                    let cap = max(draft.lowerDepth - depth, depth - draft.upperDepth)
                    if cap > spacing * 2 { continue }
                    let uv = SIMD2<Double>(simd_dot(p, frame.horizontal), simd_dot(p, frame.vertical))
                    var hi = 0
                    while hi < depths.count - 1, depth > depths[hi] { hi += 1 }
                    let lo = max(hi - 1, 0)
                    let t = hi == lo ? 0 : min(max((depth - depths[lo]) / (depths[hi] - depths[lo]), 0), 1)
                    // Follow profile translation before interpolating distances;
                    // otherwise disjoint, offset sections can vanish in between.
                    let distance: Double
                    if t <= 0 {
                        distance = images[lo].value(at: uv)
                    } else if t >= 1 {
                        distance = images[hi].value(at: uv)
                    } else {
                        let center = centers[lo] * (1 - t) + centers[hi] * t
                        distance = images[lo].value(at: uv + centers[lo] - center) * (1 - t)
                            + images[hi].value(at: uv + centers[hi] - center) * t
                    }
                    let blend = rounding > 0 ? max(1 - abs(distance - cap) / rounding, 0) : 0
                    let value = max(distance, cap) + rounding * blend * blend * 0.25
                    let probability = min(max(0.5 - value / (spacing * 2), 0), 1)
                    let byte = UInt8((probability * 255).rounded())
                    bytes[(z * dimensions.y + y) * dimensions.x + x] = byte
                    if byte >= 128 { insideCount += 1 }
                }
            }
        }
        guard insideCount > 0 else { throw Failure.underresolved }
        let field = MetalStudyROIVoxelField(dimensions: dimensions, origin: MetalStudyROIPoint(origin), spacingMM: spacing, probabilities: Data(bytes))
        if isCancelled() { throw Failure.cancelled }
        let anchors = preview ? [] : field.uniformlySampledBoundaryPoints(targetCount: 32)
        if isCancelled() { throw Failure.cancelled }
        if !preview { MetalStudyROI.prepareSurfaceMetric(for: field) }
        if isCancelled() { throw Failure.cancelled }
        let center = (worldMinimum + worldMaximum) * 0.5
        return .init(center: center, radiusMM: corners.map { simd_distance($0, center) }.max() ?? 1,
                     field: field, anchors: anchors, volumeMM3: Double(insideCount) * spacing * spacing * spacing)
    }
}
