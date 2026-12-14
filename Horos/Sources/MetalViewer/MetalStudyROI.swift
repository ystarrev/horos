import AppKit
import CryptoKit
import Foundation
import Metal
import simd

struct MetalStudyROIPoint: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var z: Double

    init(_ value: SIMD3<Double>) {
        x = value.x
        y = value.y
        z = value.z
    }

    var vector: SIMD3<Double> {
        SIMD3<Double>(x, y, z)
    }
}

struct MetalStudyROIGridDimensions: Codable, Equatable, Sendable {
    let x: Int
    let y: Int
    let z: Int

    var voxelCount: Int {
        guard x > 0, y > 0, z > 0 else { return 0 }
        return x * y * z
    }
}

/// A tightly cropped, canonical-world probability field produced by image
/// refinement. Probabilities are quantized to one byte so the complete editable
/// result can live in the private authoring payload alongside the DICOM SEG.
struct MetalStudyROIVoxelField: Codable, Equatable, Sendable {
    let dimensions: MetalStudyROIGridDimensions
    let origin: MetalStudyROIPoint
    let spacingMM: Double
    let probabilities: Data

    var isValid: Bool {
        dimensions.voxelCount > 0
            && probabilities.count == dimensions.voxelCount
            && spacingMM.isFinite
            && spacingMM > 0
    }

    var volumeMM3: Double {
        guard isValid else { return 0 }
        let insideCount = probabilities.reduce(into: 0) { count, value in
            if value >= 128 { count += 1 }
        }
        return Double(insideCount) * spacingMM * spacingMM * spacingMM
    }

    func translated(by offset: SIMD3<Double>) -> MetalStudyROIVoxelField {
        MetalStudyROIVoxelField(
            dimensions: dimensions,
            origin: MetalStudyROIPoint(origin.vector + offset),
            spacingMM: spacingMM,
            probabilities: probabilities
        )
    }

    func transformed(by matrix: simd_float4x4) -> MetalStudyROIVoxelField? {
        guard isValid else { return nil }
        let sourceMaximum = origin.vector + SIMD3<Double>(
            Double(dimensions.x - 1),
            Double(dimensions.y - 1),
            Double(dimensions.z - 1)
        ) * spacingMM
        func apply(_ point: SIMD3<Double>, matrix: simd_float4x4) -> SIMD3<Double> {
            let value = matrix * SIMD4<Float>(
                Float(point.x),
                Float(point.y),
                Float(point.z),
                1
            )
            let divisor = abs(value.w) > 0.000_001 ? value.w : 1
            return SIMD3<Double>(
                Double(value.x / divisor),
                Double(value.y / divisor),
                Double(value.z / divisor)
            )
        }

        let corners = [origin.x, sourceMaximum.x].flatMap { x in
            [origin.y, sourceMaximum.y].flatMap { y in
                [origin.z, sourceMaximum.z].map { z in
                    apply(SIMD3<Double>(x, y, z), matrix: matrix)
                }
            }
        }
        guard var minimum = corners.first else { return nil }
        var maximum = minimum
        for point in corners.dropFirst() {
            minimum = simd_min(minimum, point)
            maximum = simd_max(maximum, point)
        }
        minimum -= SIMD3<Double>(repeating: spacingMM)
        maximum += SIMD3<Double>(repeating: spacingMM)
        let rawDimensions = (maximum - minimum) / spacingMM
        let transformedDimensions = MetalStudyROIGridDimensions(
            x: max(Int(ceil(rawDimensions.x)) + 1, 2),
            y: max(Int(ceil(rawDimensions.y)) + 1, 2),
            z: max(Int(ceil(rawDimensions.z)) + 1, 2)
        )
        guard transformedDimensions.voxelCount > 0,
              transformedDimensions.voxelCount <= 1_000_000 else { return nil }

        let inverse = simd_inverse(matrix)
        var transformedProbabilities = Data(
            repeating: 0,
            count: transformedDimensions.voxelCount
        )
        for z in 0..<transformedDimensions.z {
            for y in 0..<transformedDimensions.y {
                for x in 0..<transformedDimensions.x {
                    let targetPoint = minimum + SIMD3<Double>(
                        Double(x),
                        Double(y),
                        Double(z)
                    ) * spacingMM
                    let sourcePoint = apply(targetPoint, matrix: inverse)
                    guard let probability = probability(at: sourcePoint) else { continue }
                    let index = (z * transformedDimensions.y + y) * transformedDimensions.x + x
                    transformedProbabilities[index] = UInt8(
                        min(max((probability * 255).rounded(), 0), 255)
                    )
                }
            }
        }
        let transformed = MetalStudyROIVoxelField(
            dimensions: transformedDimensions,
            origin: MetalStudyROIPoint(minimum),
            spacingMM: spacingMM,
            probabilities: transformedProbabilities
        )
        return transformed.volumeMM3 > 0 ? transformed : nil
    }

    func extentMaximumDistance(from point: SIMD3<Double>) -> Double {
        guard isValid else { return 0 }
        let maximum = origin.vector + SIMD3<Double>(
            Double(dimensions.x - 1) * spacingMM,
            Double(dimensions.y - 1) * spacingMM,
            Double(dimensions.z - 1) * spacingMM
        )
        var result = 0.0
        for z in [origin.z, maximum.z] {
            for y in [origin.y, maximum.y] {
                for x in [origin.x, maximum.x] {
                    result = max(result, simd_distance(point, SIMD3<Double>(x, y, z)))
                }
            }
        }
        return result
    }

    func occupiedMaximumDistance(from point: SIMD3<Double>) -> Double {
        guard isValid else { return 0 }
        var result = 0.0
        for index in 0..<dimensions.voxelCount where probabilities[index] >= 128 {
            let plane = dimensions.x * dimensions.y
            let z = index / plane
            let remainder = index - z * plane
            let y = remainder / dimensions.x
            let x = remainder - y * dimensions.x
            let world = origin.vector + SIMD3<Double>(Double(x), Double(y), Double(z)) * spacingMM
            result = max(result, simd_distance(point, world) + spacingMM)
        }
        return result
    }

    func probability(at point: SIMD3<Double>) -> Double? {
        guard isValid else { return nil }
        let coordinate = (point - origin.vector) / spacingMM
        guard coordinate.x >= 0, coordinate.y >= 0, coordinate.z >= 0,
              coordinate.x <= Double(dimensions.x - 1),
              coordinate.y <= Double(dimensions.y - 1),
              coordinate.z <= Double(dimensions.z - 1) else { return nil }

        let x0 = Int(floor(coordinate.x))
        let y0 = Int(floor(coordinate.y))
        let z0 = Int(floor(coordinate.z))
        let x1 = min(x0 + 1, dimensions.x - 1)
        let y1 = min(y0 + 1, dimensions.y - 1)
        let z1 = min(z0 + 1, dimensions.z - 1)
        let fx = coordinate.x - Double(x0)
        let fy = coordinate.y - Double(y0)
        let fz = coordinate.z - Double(z0)

        func value(_ x: Int, _ y: Int, _ z: Int) -> Double {
            let index = (z * dimensions.y + y) * dimensions.x + x
            return Double(probabilities[index]) / 255
        }
        let c00 = value(x0, y0, z0) * (1 - fx) + value(x1, y0, z0) * fx
        let c10 = value(x0, y1, z0) * (1 - fx) + value(x1, y1, z0) * fx
        let c01 = value(x0, y0, z1) * (1 - fx) + value(x1, y0, z1) * fx
        let c11 = value(x0, y1, z1) * (1 - fx) + value(x1, y1, z1) * fx
        let c0 = c00 * (1 - fy) + c10 * fy
        let c1 = c01 * (1 - fy) + c11 * fy
        return c0 * (1 - fz) + c1 * fz
    }

    func surfaceRadius(
        from center: SIMD3<Double>,
        along proposedDirection: SIMD3<Double>
    ) -> Double? {
        let directionLength = simd_length(proposedDirection)
        guard isValid, directionLength > 0.000_001 else { return nil }
        let direction = proposedDirection / directionLength
        let maximumRadius = extentMaximumDistance(from: center) + spacingMM
        let step = max(spacingMM * 0.5, 0.1)
        var previousRadius = 0.0
        var previousProbability = probability(at: center) ?? 0
        guard previousProbability >= 0.5 else { return nil }

        var radius = step
        while radius <= maximumRadius {
            let currentProbability = probability(at: center + direction * radius) ?? 0
            if previousProbability >= 0.5, currentProbability < 0.5 {
                var lower = previousRadius
                var upper = radius
                for _ in 0..<8 {
                    let middle = (lower + upper) * 0.5
                    if (probability(at: center + direction * middle) ?? 0) >= 0.5 {
                        lower = middle
                    } else {
                        upper = middle
                    }
                }
                return (lower + upper) * 0.5
            }
            previousRadius = radius
            previousProbability = currentProbability
            radius += step
        }
        return nil
    }

    /// Returns sub-voxel points where the 0.5 isosurface crosses grid edges.
    /// Unlike rays from a single centre, this covers concave, tubular, and
    /// branching structures in their entirety.
    func boundaryPoints() -> [SIMD3<Double>] {
        guard isValid else { return [] }
        var result: [SIMD3<Double>] = []
        result.reserveCapacity(min(dimensions.voxelCount / 4, 100_000))
        probabilities.withUnsafeBytes { (values: UnsafeRawBufferPointer) in
            visitBoundaryPoints(values, xRange: 0..<dimensions.x, yRange: 0..<dimensions.y,
                                zRange: 0..<dimensions.z) { result.append($0) }
        }
        return result
    }

    private func visitBoundaryPoints(
        _ values: UnsafeRawBufferPointer,
        xRange: Range<Int>, yRange: Range<Int>, zRange: Range<Int>,
        visit: (SIMD3<Double>) -> Void
    ) {
        let width = dimensions.x
        let height = dimensions.y
        let depth = dimensions.z
        let plane = width * height

        func appendCrossing(
            from index: Int,
            to neighborIndex: Int,
            coordinate: SIMD3<Double>,
            axis: SIMD3<Double>
        ) {
            let first = Double(values[index]) / 255
            let second = Double(values[neighborIndex]) / 255
            guard (first >= 0.5) != (second >= 0.5) else { return }
            let denominator = second - first
            let fraction = abs(denominator) > 0.000_001
                ? min(max((0.5 - first) / denominator, 0), 1)
                : 0.5
            visit(
                origin.vector + (coordinate + axis * fraction) * spacingMM
            )
        }

        for z in zRange {
            for y in yRange {
                for x in xRange {
                    let index = z * plane + y * width + x
                    let coordinate = SIMD3<Double>(Double(x), Double(y), Double(z))
                    if x + 1 < width {
                        appendCrossing(
                            from: index,
                            to: index + 1,
                            coordinate: coordinate,
                            axis: SIMD3<Double>(1, 0, 0)
                        )
                    }
                    if y + 1 < height {
                        appendCrossing(
                            from: index,
                            to: index + width,
                            coordinate: coordinate,
                            axis: SIMD3<Double>(0, 1, 0)
                        )
                    }
                    if z + 1 < depth {
                        appendCrossing(
                            from: index,
                            to: index + plane,
                            coordinate: coordinate,
                            axis: SIMD3<Double>(0, 0, 1)
                        )
                    }
                }
            }
        }
    }

    func uniformlySampledBoundaryPoints(targetCount: Int) -> [SIMD3<Double>] {
        let candidates = boundaryPoints()
        guard targetCount > 0 else { return [] }
        guard candidates.count > targetCount else { return candidates }

        let centroid = candidates.reduce(SIMD3<Double>.zero, +) / Double(candidates.count)
        var selectedIndex = candidates.indices.max {
            simd_length_squared(candidates[$0] - centroid)
                < simd_length_squared(candidates[$1] - centroid)
        } ?? 0
        var minimumDistances = Array(
            repeating: Double.greatestFiniteMagnitude,
            count: candidates.count
        )
        var result: [SIMD3<Double>] = []
        result.reserveCapacity(targetCount)

        for _ in 0..<targetCount {
            let selected = candidates[selectedIndex]
            result.append(selected)
            var farthestIndex = selectedIndex
            var farthestDistance = -Double.greatestFiniteMagnitude
            for index in candidates.indices {
                minimumDistances[index] = min(
                    minimumDistances[index],
                    simd_length_squared(candidates[index] - selected)
                )
                if minimumDistances[index] > farthestDistance {
                    farthestDistance = minimumDistances[index]
                    farthestIndex = index
                }
            }
            guard farthestDistance > spacingMM * spacingMM * 0.25 else { break }
            selectedIndex = farthestIndex
        }
        return result
    }

    func nearestBoundaryPoint(to point: SIMD3<Double>) -> SIMD3<Double>? {
        guard isValid else { return nil }
        let coordinate = (point - origin.vector) / spacingMM
        guard coordinate.x.isFinite, coordinate.y.isFinite, coordinate.z.isFinite else { return nil }
        let last = SIMD3<Double>(Double(dimensions.x - 1), Double(dimensions.y - 1), Double(dimensions.z - 1))
        let clipped = simd_min(simd_max(coordinate, .zero), last)
        return probabilities.withUnsafeBytes { (values: UnsafeRawBufferPointer) -> SIMD3<Double>? in
            var radius = 4.0
            while true {
                // Include the low-side edge start even when its crossing lies
                // just inside the search box. Keep the full scan's tie order.
                func range(_ center: Double, _ count: Int) -> Range<Int> {
                    let low = max(0, Int(floor(center - radius)) - 1)
                    let high = min(count, Int(floor(center + radius)) + 1)
                    return low..<high
                }
                let xs = range(clipped.x, dimensions.x)
                let ys = range(clipped.y, dimensions.y)
                let zs = range(clipped.z, dimensions.z)
                var nearest: SIMD3<Double>?
                var bestSquared = Double.infinity
                visitBoundaryPoints(values, xRange: xs, yRange: ys, zRange: zs) { candidate in
                    let squared = simd_length_squared(candidate - point)
                    if squared < bestSquared {
                        bestSquared = squared
                        nearest = candidate
                    }
                }
                if xs.count == dimensions.x && ys.count == dimensions.y && zs.count == dimensions.z {
                    return nearest
                }
                // Projection onto the field box can only reduce distance.
                // Every unvisited crossing is at least radius voxels from
                // the clipped point, hence also from the original query.
                let limit = radius * spacingMM
                if bestSquared < limit * limit { return nearest }
                radius *= 2
            }
        }
    }

    func outwardNormal(at point: SIMD3<Double>) -> SIMD3<Double>? {
        guard isValid else { return nil }
        let step = max(spacingMM, 0.1)
        func sampled(_ offset: SIMD3<Double>) -> Double {
            probability(at: point + offset) ?? 0
        }
        let gradient = SIMD3<Double>(
            sampled(SIMD3<Double>(step, 0, 0)) - sampled(SIMD3<Double>(-step, 0, 0)),
            sampled(SIMD3<Double>(0, step, 0)) - sampled(SIMD3<Double>(0, -step, 0)),
            sampled(SIMD3<Double>(0, 0, step)) - sampled(SIMD3<Double>(0, 0, -step))
        )
        guard simd_length_squared(gradient) > 0.000_001 else { return nil }
        // Probability decreases from foreground to background.
        return -simd_normalize(gradient)
    }
}

struct MetalLegacyBrushMaskSlice: Sendable {
    let geometry: MetalViewerSliceGeometry
    let maskWidth: Int
    let maskHeight: Int
    let originX: Double
    let originY: Double
    let maskData: Data

    var effectiveThicknessMM: Double {
        let betweenSlices = abs(geometry.spacingBetweenSlices)
        if betweenSlices > 0.01 { return betweenSlices }
        let sliceThickness = abs(geometry.sliceThickness)
        if sliceThickness > 0.01 { return sliceThickness }
        return max(geometry.spacingX, geometry.spacingY)
    }

    func occupiedPixelBounds() -> (minimumX: Int, minimumY: Int, maximumX: Int, maximumY: Int)? {
        guard maskWidth > 0,
              maskHeight > 0,
              maskData.count >= maskWidth * maskHeight else { return nil }
        var minimumX = maskWidth
        var minimumY = maskHeight
        var maximumX = -1
        var maximumY = -1
        for storedRow in 0..<maskHeight {
            let pixelY = maskHeight - storedRow - 1
            let rowOffset = storedRow * maskWidth
            for pixelX in 0..<maskWidth where maskData[rowOffset + pixelX] > 0 {
                minimumX = min(minimumX, pixelX)
                minimumY = min(minimumY, pixelY)
                maximumX = max(maximumX, pixelX)
                maximumY = max(maximumY, pixelY)
            }
        }
        guard maximumX >= minimumX, maximumY >= minimumY else { return nil }
        return (minimumX, minimumY, maximumX, maximumY)
    }

    func contains(worldPoint: SIMD3<Double>, gridSpacing: Double) -> Bool {
        let distanceFromPlane = abs(simd_dot(worldPoint - geometry.origin, geometry.normal))
        let halfThickness = max(effectiveThicknessMM * 0.5, gridSpacing * 0.55)
        guard distanceFromPlane <= halfThickness else { return false }

        let pixelPoint = geometry.slicePoint(from: worldPoint)
        let localX = Int(floor(Double(pixelPoint.x) - originX))
        let localY = Int(floor(Double(pixelPoint.y) - originY))
        guard localX >= 0, localX < maskWidth,
              localY >= 0, localY < maskHeight else { return false }

        // The bridge reverses rows for Core Graphics display. Convert back to
        // the source DICOM pixel-row convention when sampling the mask.
        let storedRow = maskHeight - localY - 1
        return maskData[storedRow * maskWidth + localX] > 0
    }
}

struct MetalLegacyBrushSegmentationRequest: Sendable {
    let name: String
    let colorRed: Double
    let colorGreen: Double
    let colorBlue: Double
    let slices: [MetalLegacyBrushMaskSlice]

    func run() -> MetalLegacyBrushSegmentationResult? {
        let populatedSlices = slices.compactMap { slice -> (MetalLegacyBrushMaskSlice, (Int, Int, Int, Int))? in
            guard let bounds = slice.occupiedPixelBounds() else { return nil }
            return (slice, (bounds.minimumX, bounds.minimumY, bounds.maximumX, bounds.maximumY))
        }
        guard populatedSlices.isEmpty == false else { return nil }

        var minimum = SIMD3<Double>(repeating: Double.greatestFiniteMagnitude)
        var maximum = SIMD3<Double>(repeating: -Double.greatestFiniteMagnitude)
        var minimumSourceSpacing = Double.greatestFiniteMagnitude
        for (slice, bounds) in populatedSlices {
            minimumSourceSpacing = min(
                minimumSourceSpacing,
                max(min(slice.geometry.spacingX, slice.geometry.spacingY), 0.01)
            )
            let halfThickness = slice.effectiveThicknessMM * 0.5
            for pixelY in [Double(bounds.1) + slice.originY, Double(bounds.3 + 1) + slice.originY] {
                for pixelX in [Double(bounds.0) + slice.originX, Double(bounds.2 + 1) + slice.originX] {
                    let planePoint = slice.geometry.dicomPoint(pixelX: pixelX, pixelY: pixelY)
                    for direction in [-1.0, 1.0] {
                        let point = planePoint + slice.geometry.normal * (halfThickness * direction)
                        minimum = SIMD3<Double>(
                            min(minimum.x, point.x),
                            min(minimum.y, point.y),
                            min(minimum.z, point.z)
                        )
                        maximum = SIMD3<Double>(
                            max(maximum.x, point.x),
                            max(maximum.y, point.y),
                            max(maximum.z, point.z)
                        )
                    }
                }
            }
        }
        guard minimumSourceSpacing.isFinite,
              minimum.x.isFinite, minimum.y.isFinite, minimum.z.isFinite,
              maximum.x.isFinite, maximum.y.isFinite, maximum.z.isFinite else { return nil }

        var spacing = min(max(minimumSourceSpacing, 0.45), 1.0)
        let padding = SIMD3<Double>(repeating: spacing * 1.5)
        minimum -= padding
        maximum += padding

        func dimensions(for candidateSpacing: Double) -> MetalStudyROIGridDimensions? {
            let extent = maximum - minimum
            let rawValues = [extent.x, extent.y, extent.z].map {
                ceil(max($0, 0) / candidateSpacing) + 1
            }
            guard rawValues.allSatisfy({ $0.isFinite && $0 >= 2 && $0 <= 4_096 }) else { return nil }
            let values = rawValues.map { Int($0) }
            return MetalStudyROIGridDimensions(x: values[0], y: values[1], z: values[2])
        }

        let maximumVoxelCount = 420_000
        var gridDimensions: MetalStudyROIGridDimensions?
        for _ in 0..<8 {
            guard let candidate = dimensions(for: spacing) else { return nil }
            gridDimensions = candidate
            if candidate.voxelCount <= maximumVoxelCount { break }
            spacing *= pow(Double(candidate.voxelCount) / Double(maximumVoxelCount), 1.0 / 3.0) * 1.01
        }
        guard let gridDimensions,
              gridDimensions.voxelCount > 0,
              gridDimensions.voxelCount <= maximumVoxelCount else { return nil }

        var probabilities = Array(repeating: UInt8(0), count: gridDimensions.voxelCount)
        var insideCount = 0
        var coordinateSum = SIMD3<Double>(repeating: 0)
        for z in 0..<gridDimensions.z {
            for y in 0..<gridDimensions.y {
                for x in 0..<gridDimensions.x {
                    let point = minimum + SIMD3<Double>(Double(x), Double(y), Double(z)) * spacing
                    guard populatedSlices.contains(where: {
                        $0.0.contains(worldPoint: point, gridSpacing: spacing)
                    }) else { continue }
                    let index = (z * gridDimensions.y + y) * gridDimensions.x + x
                    probabilities[index] = 255
                    insideCount += 1
                    coordinateSum += SIMD3<Double>(Double(x), Double(y), Double(z))
                }
            }
        }
        guard insideCount > 0 else { return nil }

        let meanCoordinate = coordinateSum / Double(insideCount)
        var centerCoordinate = SIMD3<Int>(repeating: 0)
        var nearestDistanceSquared = Double.greatestFiniteMagnitude
        for index in probabilities.indices where probabilities[index] >= 128 {
            let plane = gridDimensions.x * gridDimensions.y
            let z = index / plane
            let remainder = index - z * plane
            let y = remainder / gridDimensions.x
            let x = remainder - y * gridDimensions.x
            let coordinate = SIMD3<Double>(Double(x), Double(y), Double(z))
            let distanceSquared = simd_length_squared(coordinate - meanCoordinate)
            if distanceSquared < nearestDistanceSquared {
                nearestDistanceSquared = distanceSquared
                centerCoordinate = SIMD3<Int>(x, y, z)
            }
        }

        let field = MetalStudyROIVoxelField(
            dimensions: gridDimensions,
            origin: MetalStudyROIPoint(minimum),
            spacingMM: spacing,
            probabilities: Data(probabilities)
        )
        let center = minimum + SIMD3<Double>(
            Double(centerCoordinate.x),
            Double(centerCoordinate.y),
            Double(centerCoordinate.z)
        ) * spacing
        let equivalentRadius = max(
            pow(3 * field.volumeMM3 / (4 * Double.pi), 1.0 / 3.0),
            spacing
        )
        return MetalLegacyBrushSegmentationResult(
            name: name,
            colorRed: colorRed,
            colorGreen: colorGreen,
            colorBlue: colorBlue,
            center: center,
            radiusMM: equivalentRadius,
            voxelField: field
        )
    }
}

struct MetalLegacyBrushSegmentationResult: Sendable {
    let name: String
    let colorRed: Double
    let colorGreen: Double
    let colorBlue: Double
    let center: SIMD3<Double>
    let radiusMM: Double
    let voxelField: MetalStudyROIVoxelField
}

enum MetalStudyROIAnchorKind: String, Codable, Equatable, Sendable {
    case manual
    case automatic
}

/// A positive distance scale for the probability field. Multiplication preserves
/// its exact zero set, unlike replacing it with an interpolated distance mask.
private struct MetalStudyROISurfaceMetric: Equatable, Sendable {
    let field: MetalStudyROIVoxelField
    let scales: [Float]

    init(field: MetalStudyROIVoxelField) {
        self.field = field
        let size = field.dimensions
        let plane = size.x * size.y
        let spacing = Float(field.spacingMM)
        let limit = Float(field.extentMaximumDistance(from: field.origin.vector) + field.spacingMM)
        let bytes = [UInt8](field.probabilities)
        var distances = Array(repeating: limit, count: bytes.count)
        for z in 0..<size.z {
            for y in 0..<size.y {
                for x in 0..<size.x {
                    let index = (z * size.y + y) * size.x + x
                    if bytes[index] >= 128,
                       x == 0 || y == 0 || z == 0 || x == size.x - 1 || y == size.y - 1 || z == size.z - 1 {
                        distances[index] = min(distances[index], spacing * 0.5)
                    }
                    var neighbors: [Int] = []
                    if x + 1 < size.x { neighbors.append(index + 1) }
                    if y + 1 < size.y { neighbors.append(index + size.x) }
                    if z + 1 < size.z { neighbors.append(index + plane) }
                    for neighbor in neighbors where (bytes[index] >= 128) != (bytes[neighbor] >= 128) {
                        let fraction = abs((127.5 - Float(bytes[index])) / (Float(bytes[neighbor]) - Float(bytes[index])))
                        distances[index] = min(distances[index], fraction * spacing)
                        distances[neighbor] = min(distances[neighbor], (1 - fraction) * spacing)
                    }
                }
            }
        }
        // Two 26-neighbour chamfer sweeps approximate distance magnitude only.
        // The original trilinear probability, not this approximation, supplies
        // the sign and the unedited surface position.
        var offsets: [(Int, Int, Int, Float)] = []
        for dz in -1...0 {
            for dy in -1...1 {
                for dx in -1...1 where dz < 0 || (dz == 0 && (dy < 0 || (dy == 0 && dx < 0))) {
                    offsets.append((dx, dy, dz, spacing * Float(sqrt(Double(dx * dx + dy * dy + dz * dz)))))
                }
            }
        }
        for direction in [1, -1] {
            for z in stride(from: direction == 1 ? 0 : size.z - 1,
                            through: direction == 1 ? size.z - 1 : 0, by: direction) {
                for y in stride(from: direction == 1 ? 0 : size.y - 1,
                                through: direction == 1 ? size.y - 1 : 0, by: direction) {
                    for x in stride(from: direction == 1 ? 0 : size.x - 1,
                                    through: direction == 1 ? size.x - 1 : 0, by: direction) {
                        let index = (z * size.y + y) * size.x + x
                        for (dx, dy, dz, cost) in offsets {
                            let nx = x + dx * direction
                            let ny = y + dy * direction
                            let nz = z + dz * direction
                            guard nx >= 0, nx < size.x, ny >= 0, ny < size.y, nz >= 0, nz < size.z else { continue }
                            let neighbor = (nz * size.y + ny) * size.x + nx
                            distances[index] = min(distances[index], distances[neighbor] + cost)
                        }
                    }
                }
            }
        }
        scales = bytes.indices.map { index in
            max(distances[index] / max(abs(0.5 - Float(bytes[index]) / 255), 1e-6), spacing * 0.01)
        }
    }

    func scale(at point: SIMD3<Double>) -> Double {
        guard point.x.isFinite, point.y.isFinite, point.z.isFinite else { return field.spacingMM }
        let c = (point - field.origin.vector) / field.spacingMM
        let size = field.dimensions
        let upper = SIMD3<Double>(Double(size.x - 1), Double(size.y - 1), Double(size.z - 1))
        let clipped = simd_min(simd_max(c, .zero), upper)
        let x0 = Int(floor(clipped.x)), y0 = Int(floor(clipped.y)), z0 = Int(floor(clipped.z))
        let fraction = clipped - SIMD3<Double>(Double(x0), Double(y0), Double(z0))
        var value = 0.0
        for z in 0...1 {
            for y in 0...1 {
                for x in 0...1 {
                    let weight = (x == 0 ? 1 - fraction.x : fraction.x)
                        * (y == 0 ? 1 - fraction.y : fraction.y)
                        * (z == 0 ? 1 - fraction.z : fraction.z)
                    let index = (min(z0 + z, size.z - 1) * size.y + min(y0 + y, size.y - 1))
                        * size.x + min(x0 + x, size.x - 1)
                    value += Double(scales[index]) * weight
                }
            }
        }
        // Continue the boundary distance outside the crop instead of resetting
        // it to one voxel. A reset makes a local edit grow a box at the crop.
        return max(value, field.spacingMM * 0.01) + 2 * simd_distance(c, clipped) * field.spacingMM
    }

    func value(at point: SIMD3<Double>) -> Double {
        (0.5 - (field.probability(at: point) ?? 0)) * scale(at: point)
    }
}

private final class MetalStudyROISurfaceMetricCache: @unchecked Sendable {
    static let shared = MetalStudyROISurfaceMetricCache()
    private let lock = NSLock()
    private var entries: [MetalStudyROISurfaceMetric] = []

    func metric(for field: MetalStudyROIVoxelField) -> MetalStudyROISurfaceMetric {
        lock.lock()
        if let index = entries.firstIndex(where: { $0.field == field }) {
            let metric = entries.remove(at: index)
            entries.append(metric)
            lock.unlock()
            return metric
        }
        lock.unlock()
        // Distance preparation can be large. Do not hold the shared cache lock
        // while a background seed/refinement is preparing its immutable metric.
        let metric = MetalStudyROISurfaceMetric(field: field)
        lock.lock()
        defer { lock.unlock() }
        if let index = entries.firstIndex(where: { $0.field == field }) {
            let existing = entries.remove(at: index)
            entries.append(existing)
            return existing
        }
        entries.append(metric)
        if entries.count > 3 { entries.removeFirst() }
        return metric
    }
}

/// Minimum-native-norm compact RBF fit of scalar boundary/normal equations.
/// This changes an implicit function, never a patient-space coordinate mapping.
private struct MetalStudyROISurfaceFit: Equatable, Sendable {
    let points: [SIMD3<Double>]
    let coefficients: [Double]
    let supportMM: Double
    let influenceCenters: [SIMD3<Double>]
    let influenceRadiusMM: Double
    let maximumCorrectionMM: Double
    let minimum: SIMD3<Double>
    let maximum: SIMD3<Double>

    static func kernel(_ distance: Double, support: Double) -> Double {
        let q = distance / support
        guard q < 1 else { return 0 }
        let remainder = 1 - max(q, 0)
        let squared = remainder * remainder
        return squared * squared * (4 * q + 1)
    }

    static func influence(at point: SIMD3<Double>, centers: [SIMD3<Double>], radiusMM: Double) -> Double {
        guard !centers.isEmpty else { return 1 }
        var uncovered = 1.0
        for center in centers {
            let squared = simd_length_squared(point - center)
            if squared < radiusMM * radiusMM {
                uncovered *= 1 - kernel(sqrt(squared), support: radiusMM)
            }
        }
        return 1 - uncovered
    }

    init?(points: [SIMD3<Double>], residuals: [Double], supportMM: Double,
          influenceCenters: [SIMD3<Double>] = [], influenceRadiusMM: Double = .infinity) {
        let count = points.count
        guard count > 0, count <= 384, count == residuals.count, supportMM.isFinite, supportMM > 0,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }),
              residuals.allSatisfy(\.isFinite) else { return nil }
        let weights = points.map { Self.influence(at: $0, centers: influenceCenters, radiusMM: influenceRadiusMM) }
        guard weights.allSatisfy({ $0 > 0 }) else { return nil }
        let targets = zip(residuals, weights).map { residual, weight in residual / weight }
        var lower = Array(repeating: 0.0, count: count * count)
        for row in 0..<count {
            for column in 0...row {
                var value = Self.kernel(simd_distance(points[row], points[column]), support: supportMM)
                for k in 0..<column { value -= lower[row * count + k] * lower[column * count + k] }
                if row == column {
                    guard value.isFinite, value > 1e-12 else { return nil }
                    lower[row * count + column] = sqrt(value)
                } else {
                    lower[row * count + column] = value / lower[column * count + column]
                }
            }
        }
        var forward = Array(repeating: 0.0, count: count)
        for row in 0..<count {
            var value = targets[row]
            for k in 0..<row { value -= lower[row * count + k] * forward[k] }
            forward[row] = value / lower[row * count + row]
        }
        var coefficients = Array(repeating: 0.0, count: count)
        for row in stride(from: count - 1, through: 0, by: -1) {
            var value = forward[row]
            for k in (row + 1)..<count { value -= lower[k * count + row] * coefficients[k] }
            coefficients[row] = value / lower[row * count + row]
        }
        guard coefficients.allSatisfy(\.isFinite) else { return nil }
        self.points = points
        self.coefficients = coefficients
        self.supportMM = supportMM
        self.influenceCenters = influenceCenters
        self.influenceRadiusMM = influenceRadiusMM
        maximumCorrectionMM = influenceCenters.isEmpty ? .infinity : (residuals.map(abs).max() ?? 0) * 1.25
        let boundsPoints = influenceCenters.isEmpty ? points : influenceCenters
        let padding = SIMD3<Double>(repeating: influenceCenters.isEmpty ? supportMM : influenceRadiusMM)
        minimum = boundsPoints.reduce(boundsPoints[0]) { simd_min($0, $1) } - padding
        maximum = boundsPoints.reduce(boundsPoints[0]) { simd_max($0, $1) } + padding
        for row in 0..<count {
            guard abs(value(at: points[row]) - residuals[row]) <= 1e-5 else { return nil }
        }
    }

    func value(at point: SIMD3<Double>) -> Double {
        guard point.x >= minimum.x, point.x <= maximum.x,
              point.y >= minimum.y, point.y <= maximum.y,
              point.z >= minimum.z, point.z <= maximum.z else { return 0 }
        let weight = Self.influence(at: point, centers: influenceCenters, radiusMM: influenceRadiusMM)
        guard weight > 0 else { return 0 }
        var value = 0.0
        for index in points.indices {
            let squared = simd_length_squared(point - points[index])
            if squared < supportMM * supportMM {
                value += coefficients[index] * Self.kernel(sqrt(squared), support: supportMM)
            }
        }
        return min(max(value * weight, -maximumCorrectionMM), maximumCorrectionMM)
    }
}

struct MetalStudyROI: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var trackingUID: String
    var name: String
    var studyInstanceUID: String
    var frameOfReferenceUID: String
    var sourceSeriesIdentifier: String
    var colorRed: Double
    var colorGreen: Double
    var colorBlue: Double
    var center: MetalStudyROIPoint
    var radiusMM: Double
    var anchors: [MetalStudyROIPoint]
    var anchorKinds: [MetalStudyROIAnchorKind]
    var anchorBaselinePoints: [MetalStudyROIPoint]
    var supportRadiusMM: Double
    var volumeMM3: Double
    var modifiedAt: Date
    var voxelField: MetalStudyROIVoxelField?
    private var isContourSeed = false

    private var kernelAnchorRadii: [Double] = []
    private var kernelSpatialSupportMM = 4.0
    private var hasAnchorDeformation = false
    private var kernelSurfaceMetric: MetalStudyROISurfaceMetric? = nil
    private var kernelSurfaceFit: MetalStudyROISurfaceFit? = nil

    init(
        id: UUID = UUID(),
        trackingUID: String = MetalStudyROI.makeTrackingUID(),
        name: String,
        studyInstanceUID: String,
        frameOfReferenceUID: String,
        sourceSeriesIdentifier: String,
        color: NSColor,
        center: SIMD3<Double>,
        radiusMM: Double
    ) {
        self.id = id
        self.trackingUID = trackingUID
        self.name = name
        self.studyInstanceUID = studyInstanceUID
        self.frameOfReferenceUID = frameOfReferenceUID
        self.sourceSeriesIdentifier = sourceSeriesIdentifier
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        colorRed = Double(rgb.redComponent)
        colorGreen = Double(rgb.greenComponent)
        colorBlue = Double(rgb.blueComponent)
        self.center = MetalStudyROIPoint(center)
        self.radiusMM = max(radiusMM, 0.5)
        anchors = []
        anchorKinds = []
        anchorBaselinePoints = []
        supportRadiusMM = max(radiusMM * 0.8, 4)
        volumeMM3 = 4.0 / 3.0 * Double.pi * pow(max(radiusMM, 0.5), 3)
        modifiedAt = Date()
        voxelField = nil
    }

    init(contourSeed result: MetalStudyROIContourSeed.Result, name: String,
         studyInstanceUID: String, frameOfReferenceUID: String, sourceSeriesIdentifier: String, color: NSColor) {
        self.init(name: name, studyInstanceUID: studyInstanceUID, frameOfReferenceUID: frameOfReferenceUID,
                  sourceSeriesIdentifier: sourceSeriesIdentifier, color: color, center: result.center, radiusMM: result.radiusMM)
        voxelField = result.field
        isContourSeed = true
        anchors = result.anchors.map(MetalStudyROIPoint.init)
        anchorKinds = Array(repeating: .automatic, count: anchors.count)
        anchorBaselinePoints = anchors
        volumeMM3 = result.volumeMM3
        rebuildDerivedState()
    }

    var color: NSColor {
        NSColor(
            deviceRed: CGFloat(colorRed),
            green: CGFloat(colorGreen),
            blue: CGFloat(colorBlue),
            alpha: 1
        )
    }

    mutating func setColor(_ color: NSColor) {
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        colorRed = Double(rgb.redComponent)
        colorGreen = Double(rgb.greenComponent)
        colorBlue = Double(rgb.blueComponent)
        modifiedAt = Date()
    }

    mutating func translate(by offset: SIMD3<Double>) {
        guard offset.x.isFinite, offset.y.isFinite, offset.z.isFinite else { return }
        center = MetalStudyROIPoint(center.vector + offset)
        anchors = anchors.map { MetalStudyROIPoint($0.vector + offset) }
        anchorBaselinePoints = anchorBaselinePoints.map {
            MetalStudyROIPoint($0.vector + offset)
        }
        voxelField = voxelField?.translated(by: offset)
        modifiedAt = Date()
        rebuildDerivedState()
    }

    var volumeML: Double {
        volumeMM3 / 1_000
    }

    var conservativeBoundingRadiusMM: Double {
        let baseline = max(
            max(radiusMM, kernelAnchorRadii.max() ?? radiusMM),
            voxelField?.occupiedMaximumDistance(from: center.vector) ?? 0
        )
        // Outside every compact support the original field is unchanged.
        guard let fit = kernelSurfaceFit else { return baseline }
        return max(baseline, (fit.points.map { simd_distance(center.vector, $0) }.max() ?? 0) + fit.supportMM)
    }

    var manualAnchorCount: Int {
        anchorKinds.filter { $0 == .manual }.count
    }

    var automaticAnchorCount: Int {
        max(anchors.count - manualAnchorCount, 0)
    }

    var anchorSurfaceFitIsValid: Bool {
        !hasAnchorDeformation || kernelSurfaceFit != nil
    }

    static func prepareSurfaceMetric(for field: MetalStudyROIVoxelField) {
        _ = MetalStudyROISurfaceMetricCache.shared.metric(for: field)
    }

    func anchorKind(at index: Int) -> MetalStudyROIAnchorKind {
        anchorKinds.indices.contains(index) ? anchorKinds[index] : .manual
    }

    func surfaceRadius(along proposedDirection: SIMD3<Double>) -> Double {
        let directionLength = simd_length(proposedDirection)
        guard directionLength > 0.000_001 else { return radiusMM }
        let direction = proposedDirection / directionLength
        if !hasAnchorDeformation {
            return voxelField?.surfaceRadius(from: center.vector, along: direction) ?? radiusMM
        }
        guard implicitValue(at: center.vector) <= 0 else { return radiusMM }
        let maximum = max(radiusMM, kernelAnchorRadii.max() ?? radiusMM)
            + kernelSpatialSupportMM + (voxelField?.extentMaximumDistance(from: center.vector) ?? 0)
        let step = max(min(voxelField?.spacingMM ?? 0.5, 1) * 0.5, 0.1)
        var lower = 0.0
        var upper = step
        while upper <= maximum {
            if implicitValue(at: center.vector + direction * upper) > 0 {
                for _ in 0..<16 {
                    let middle = (lower + upper) * 0.5
                    if implicitValue(at: center.vector + direction * middle) <= 0 { lower = middle }
                    else { upper = middle }
                }
                return (lower + upper) * 0.5
            }
            lower = upper
            upper += step
        }
        return radiusMM
    }

    mutating func setSphere(center: SIMD3<Double>, radiusMM: Double) {
        self.center = MetalStudyROIPoint(center)
        self.radiusMM = max(radiusMM, 0.5)
        supportRadiusMM = max(self.radiusMM * 0.8, 4)
        anchors.removeAll()
        anchorKinds.removeAll()
        anchorBaselinePoints.removeAll()
        voxelField = nil
        isContourSeed = false
        kernelAnchorRadii.removeAll()
        kernelSurfaceMetric = nil
        kernelSurfaceFit = nil
        hasAnchorDeformation = false
        volumeMM3 = 4.0 / 3.0 * Double.pi * pow(self.radiusMM, 3)
        modifiedAt = Date()
    }

    @discardableResult
    mutating func addAnchor(_ point: SIMD3<Double>) -> Int {
        seedAutomaticBoundaryScaffoldIfNeeded()
        normalizeAnchorKinds()
        normalizeAnchorBaselines()
        let minimumSeparation = max(voxelField?.spacingMM ?? radiusMM * 0.015, 0.25)
        if let index = anchors.firstIndex(where: {
            simd_distance($0.vector, point) < minimumSeparation
        }) {
            anchors[index] = MetalStudyROIPoint(point)
            anchorKinds[index] = .manual
            rebuildAnchorSurface()
            return index
        } else {
            // This is a normal reference, not a material point to be copied
            // into the edited boundary by an inverse coordinate warp.
            let baselinePoint = voxelField?.nearestBoundaryPoint(to: point) ?? point
            let promotionDistance = max((voxelField?.spacingMM ?? 0.5) * 4, 2.5)
            if let automaticIndex = anchors.indices
                .filter({ anchorKinds[$0] == .automatic })
                .min(by: {
                    simd_length_squared(anchorBaselinePoints[$0].vector - baselinePoint)
                        < simd_length_squared(anchorBaselinePoints[$1].vector - baselinePoint)
                }),
               simd_distance(
                   anchorBaselinePoints[automaticIndex].vector,
                   baselinePoint
               ) <= promotionDistance {
                // Reuse a nearby visual handle. Automatic handles do not pin
                // the scalar surface fit or resist a manual edit.
                anchors[automaticIndex] = MetalStudyROIPoint(point)
                anchorKinds[automaticIndex] = .manual
                anchorBaselinePoints[automaticIndex] = MetalStudyROIPoint(baselinePoint)
                rebuildAnchorSurface()
                return automaticIndex
            }
            anchors.append(MetalStudyROIPoint(point))
            anchorKinds.append(.manual)
            anchorBaselinePoints.append(MetalStudyROIPoint(baselinePoint))
        }
        rebuildAnchorSurface()
        return anchors.count - 1
    }

    mutating func moveAnchor(at index: Int, to point: SIMD3<Double>) {
        normalizeAnchorKinds()
        normalizeAnchorBaselines()
        guard anchors.indices.contains(index) else { return }
        anchors[index] = MetalStudyROIPoint(point)
        anchorKinds[index] = .manual
        rebuildAnchorSurface()
    }

    mutating func removeAnchor(at index: Int) {
        normalizeAnchorKinds()
        normalizeAnchorBaselines()
        guard anchors.indices.contains(index) else { return }
        anchors.remove(at: index)
        anchorKinds.remove(at: index)
        anchorBaselinePoints.remove(at: index)
        rebuildAnchorSurface()
    }

    mutating func replaceAutomaticAnchors(with points: [SIMD3<Double>]) {
        normalizeAnchorKinds()
        normalizeAnchorBaselines()
        let manualIndices = anchors.indices.filter { anchorKinds[$0] == .manual }
        let manualAnchors = manualIndices.map { anchors[$0] }
        let boundaryPoints = voxelField?.boundaryPoints() ?? []
        let manualBaselines = manualAnchors.map { anchor in
            if let probability = voxelField?.probability(at: anchor.vector),
               abs(probability - 0.5) <= 2.0 / 255.0 {
                // The solver already enforced this landmark. Do not deform
                // that result again to chase byte-quantization error.
                return anchor
            }
            return MetalStudyROIPoint(
                boundaryPoints.min {
                    simd_length_squared($0 - anchor.vector)
                        < simd_length_squared($1 - anchor.vector)
                } ?? anchor.vector
            )
        }
        let minimumManualDistance = max(voxelField?.spacingMM ?? 0.5, 0.5)
        let automaticPoints = points.filter { point in
            manualAnchors.allSatisfy {
                simd_distance($0.vector, point) >= minimumManualDistance
            }
        }
        anchors = manualAnchors + automaticPoints.map(MetalStudyROIPoint.init)
        anchorKinds = Array(repeating: .manual, count: manualAnchors.count)
            + Array(repeating: .automatic, count: automaticPoints.count)
        anchorBaselinePoints = manualBaselines + automaticPoints.map(MetalStudyROIPoint.init)
        rebuildAnchorSurface()
    }

    mutating func applyImageRefinement(
        automaticPoints: [SIMD3<Double>],
        voxelField: MetalStudyROIVoxelField,
        measuredVolumeMM3: Double? = nil,
        updateVolume: Bool = true
    ) {
        isContourSeed = false
        self.voxelField = voxelField.isValid ? voxelField : nil
        replaceAutomaticAnchors(with: automaticPoints)
        if updateVolume, let field = self.voxelField {
            volumeMM3 = measuredVolumeMM3 ?? field.volumeMM3
        }
        modifiedAt = Date()
    }

    mutating func applyPreviewField(_ field: MetalStudyROIVoxelField) {
        guard field.isValid else { return }
        isContourSeed = false
        voxelField = field
        // A preview is already deformed. Preserve handle order and avoid
        // applying the authoring fit to its field a second time.
        anchorBaselinePoints = anchors
        rebuildKernelState()
    }

    func implicitValue(at point: SIMD3<Double>) -> Double {
        if let voxelField {
            let base = 0.5 - (voxelField.probability(at: point) ?? 0)
            guard let fit = kernelSurfaceFit, let metric = kernelSurfaceMetric else { return base }
            let correction = fit.value(at: point)
            guard correction != 0 else { return base }
            // Retain probability units for image-guided refinement. Only the
            // scalar value changes; the sample coordinate is never displaced.
            return min(max(base + correction / metric.scale(at: point), -0.5), 0.5)
        }
        return simd_distance(point, center.vector) - radiusMM + (kernelSurfaceFit?.value(at: point) ?? 0)
    }

    // Only authored primitives need a millimetre-scale transition. Imported
    // masks and subsequent passes retain their existing image probabilities.
    fileprivate func initialSurfaceSampler() -> ((SIMD3<Double>) -> Double)? {
        guard let voxelField else { return implicitValue(at:) }
        guard isContourSeed else { return nil }
        let metric = kernelSurfaceMetric ?? MetalStudyROISurfaceMetricCache.shared.metric(for: voxelField)
        return { point in metric.value(at: point) + (self.kernelSurfaceFit?.value(at: point) ?? 0) }
    }

    private func metricSurfaceValue(at point: SIMD3<Double>) -> Double {
        let base = kernelSurfaceMetric?.value(at: point)
            ?? (simd_distance(point, center.vector) - radiusMM)
        return base + (kernelSurfaceFit?.value(at: point) ?? 0)
    }

    mutating func rebuildDerivedState() {
        radiusMM = max(radiusMM, 0.5)
        if voxelField?.isValid == false { voxelField = nil }
        normalizeAnchorKinds()
        normalizeAnchorBaselines()
        rebuildKernelState()
    }

    /// Adds a sparse, deterministic set of movable boundary landmarks to an
    /// imported voxel mask. The voxel field remains the exact baseline; these
    /// automatic landmarks provide visual coverage, not hard shape constraints.
    /// The imported field remains the shape prior for subsequent refinement.
    @discardableResult
    mutating func seedAutomaticBoundaryScaffoldIfNeeded(targetCount: Int = 96) -> Bool {
        normalizeAnchorKinds()
        normalizeAnchorBaselines()
        guard anchors.isEmpty,
              let voxelField,
              voxelField.isValid,
              targetCount >= 24 else { return false }
        let minimumManualDistance = max(voxelField.spacingMM, 0.5)
        let points = voxelField.uniformlySampledBoundaryPoints(targetCount: targetCount)
            .filter { point in
                anchors.indices.allSatisfy { index in
                    anchorKinds[index] != .manual
                        || simd_distance(anchors[index].vector, point) >= minimumManualDistance
                }
            }
        guard points.count >= min(targetCount / 2, 32) else { return false }

        let encodedPoints = points.map(MetalStudyROIPoint.init)
        anchors.append(contentsOf: encodedPoints)
        anchorKinds.append(contentsOf: repeatElement(.automatic, count: encodedPoints.count))
        anchorBaselinePoints.append(contentsOf: encodedPoints)
        rebuildAnchorSurface()
        return true
    }

    func duplicated(name: String) -> MetalStudyROI {
        var duplicate = MetalStudyROI(
            id: UUID(),
            trackingUID: Self.makeTrackingUID(),
            name: name,
            studyInstanceUID: studyInstanceUID,
            frameOfReferenceUID: frameOfReferenceUID,
            sourceSeriesIdentifier: sourceSeriesIdentifier,
            color: color,
            center: center.vector,
            radiusMM: radiusMM
        )
        duplicate.anchors = anchors
        duplicate.anchorKinds = anchorKinds
        duplicate.anchorBaselinePoints = anchorBaselinePoints
        duplicate.supportRadiusMM = supportRadiusMM
        duplicate.volumeMM3 = volumeMM3
        duplicate.isContourSeed = isContourSeed
        duplicate.voxelField = voxelField
        duplicate.modifiedAt = Date()
        duplicate.rebuildDerivedState()
        return duplicate
    }

    func transferred(
        movingToFixedWorld matrix: simd_float4x4,
        studyInstanceUID: String,
        frameOfReferenceUID: String,
        sourceSeriesIdentifier: String
    ) -> MetalStudyROI? {
        func transformedPoint(_ point: MetalStudyROIPoint) -> MetalStudyROIPoint {
            let value = matrix * SIMD4<Float>(
                Float(point.x),
                Float(point.y),
                Float(point.z),
                1
            )
            let divisor = abs(value.w) > 0.000_001 ? value.w : 1
            return MetalStudyROIPoint(
                SIMD3<Double>(
                    Double(value.x / divisor),
                    Double(value.y / divisor),
                    Double(value.z / divisor)
                )
            )
        }

        var transferred = MetalStudyROI(
            name: name,
            studyInstanceUID: studyInstanceUID,
            frameOfReferenceUID: frameOfReferenceUID,
            sourceSeriesIdentifier: sourceSeriesIdentifier,
            color: color,
            center: transformedPoint(center).vector,
            radiusMM: radiusMM
        )
        transferred.anchors = anchors.map(transformedPoint)
        transferred.anchorKinds = anchorKinds
        transferred.anchorBaselinePoints = anchorBaselinePoints.map(transformedPoint)
        transferred.supportRadiusMM = supportRadiusMM
        transferred.isContourSeed = isContourSeed
        transferred.voxelField = voxelField?.transformed(by: matrix)
        transferred.volumeMM3 = transferred.voxelField?.volumeMM3 ?? volumeMM3
        transferred.modifiedAt = Date()
        transferred.rebuildDerivedState()
        guard transferred.voxelField != nil || transferred.radiusMM > 0 else { return nil }
        return transferred
    }

    func anchorSurfaceNormal(at index: Int) -> SIMD3<Double>? {
        guard anchorBaselinePoints.indices.contains(index) else { return nil }
        return voxelField?.outwardNormal(at: anchorBaselinePoints[index].vector)
    }

    func deformedSurfacePoint(fromBaseline point: SIMD3<Double>) -> SIMD3<Double> {
        guard kernelSurfaceFit != nil else { return point }
        var result = point
        let step = max((voxelField?.spacingMM ?? 0.5) * 0.25, 0.05)
        for _ in 0..<16 {
            let value = metricSurfaceValue(at: result)
            if abs(value) < 1e-6 { break }
            let dx = SIMD3<Double>(step, 0, 0), dy = SIMD3<Double>(0, step, 0), dz = SIMD3<Double>(0, 0, step)
            let gradient = SIMD3<Double>(metricSurfaceValue(at: result + dx) - metricSurfaceValue(at: result - dx),
                                        metricSurfaceValue(at: result + dy) - metricSurfaceValue(at: result - dy),
                                        metricSurfaceValue(at: result + dz) - metricSurfaceValue(at: result - dz)) / (2 * step)
            let squared = simd_length_squared(gradient)
            guard squared > 1e-12 else { break }
            var correction = gradient * (value / squared)
            let length = simd_length(correction)
            if length > 2 { correction *= 2 / length }
            result -= correction
        }
        return result
    }

    mutating func updateEstimatedVolume() {
        if let voxelField, voxelField.isValid, hasAnchorDeformation == false {
            volumeMM3 = voxelField.volumeMM3
            return
        }
        if anchors.isEmpty {
            volumeMM3 = 4.0 / 3.0 * Double.pi * pow(radiusMM, 3)
            return
        }

        let boundingRadius = conservativeBoundingRadiusMM
        let minimum = center.vector - SIMD3<Double>(repeating: boundingRadius)
        let maximum = center.vector + SIMD3<Double>(repeating: boundingRadius)
        var spacing = max(min(radiusMM / 30, 1.0), 0.25)
        let extent = simd_max(maximum - minimum, SIMD3<Double>(repeating: spacing))
        let initialSampleCount = (extent.x / spacing) * (extent.y / spacing) * (extent.z / spacing)
        let maximumSampleCount = 4_000_000.0
        if initialSampleCount > maximumSampleCount {
            spacing *= pow(initialSampleCount / maximumSampleCount, 1.0 / 3.0)
        }
        let dimensions = SIMD3<Int>(
            max(Int(ceil((maximum.x - minimum.x) / spacing)), 1),
            max(Int(ceil((maximum.y - minimum.y) / spacing)), 1),
            max(Int(ceil((maximum.z - minimum.z) / spacing)), 1)
        )
        var insideCount = 0
        for z in 0..<dimensions.z {
            let worldZ = minimum.z + (Double(z) + 0.5) * spacing
            for y in 0..<dimensions.y {
                let worldY = minimum.y + (Double(y) + 0.5) * spacing
                for x in 0..<dimensions.x {
                    let point = SIMD3<Double>(
                        minimum.x + (Double(x) + 0.5) * spacing,
                        worldY,
                        worldZ
                    )
                    if implicitValue(at: point) <= 0 {
                        insideCount += 1
                    }
                }
            }
        }
        volumeMM3 = Double(insideCount) * spacing * spacing * spacing
    }

    private mutating func rebuildKernelState() {
        kernelAnchorRadii = anchors.map {
            max(simd_distance(center.vector, $0.vector), 0.5)
        }
        kernelSurfaceFit = nil
        kernelSurfaceMetric = nil
        let manualIndices = anchors.indices.filter { anchorKind(at: $0) == .manual }
        let maximumDisplacement = manualIndices.map { index in
            anchorBaselinePoints.indices.contains(index)
                ? simd_distance(anchors[index].vector, anchorBaselinePoints[index].vector) : 0
        }.max() ?? 0
        hasAnchorDeformation = !manualIndices.isEmpty && (voxelField == nil || maximumDisplacement > 1e-6)
        guard hasAnchorDeformation else { return }
        if let voxelField, voxelField.isValid {
            kernelSurfaceMetric = MetalStudyROISurfaceMetricCache.shared.metric(for: voxelField)
        }
        let spacing = voxelField?.spacingMM ?? 0.5
        let separations = manualIndices.map { index in
            manualIndices.filter { $0 != index }.map {
                simd_distance(anchors[index].vector, anchors[$0].vector)
            }.min() ?? max(radiusMM * 0.25, 4)
        }
        let sortedSeparations = separations.sorted()
        let influenceCenters = voxelField == nil ? [] : manualIndices.compactMap { index -> SIMD3<Double>? in
            simd_distance(anchors[index].vector, anchorBaselinePoints[index].vector) > 1e-6
                ? anchors[index].vector : nil
        }
        let localSupport = max(8, spacing * 8, maximumDisplacement * 3 + spacing * 4)
        kernelSpatialSupportMM = voxelField == nil
            ? max(radiusMM * 1.5, sortedSeparations[sortedSeparations.count / 2] * 3,
                  maximumDisplacement * 3 + spacing * 4, 4)
            : localSupport
        supportRadiusMM = kernelSpatialSupportMM
        var points: [SIMD3<Double>] = []
        var residuals: [Double] = []
        for (position, index) in manualIndices.enumerated() {
            let anchor = anchors[index].vector
            let displaced = simd_distance(anchor, anchorBaselinePoints[index].vector) > 1e-6
            let normal = anchorSurfaceNormal(at: index)
                ?? Self.radialDirection(from: center.vector, to: anchor)
            // Boundary value alone permits a tangential zero/pocket. Fit the
            // inside/outside orientation too, with a shorter stencil when
            // neighbouring manual points describe a genuinely sharp feature.
            let offset = max(min(spacing * 0.75, separations[position] * 0.2), 0.02)
            for sign in [0.0, -1.0, 1.0] {
                let point = anchor + normal * (sign * offset)
                if MetalStudyROISurfaceFit.influence(at: point, centers: influenceCenters, radiusMM: localSupport) == 0 {
                    continue
                }
                let base = kernelSurfaceMetric?.value(at: point)
                    ?? (simd_distance(point, center.vector) - radiusMM)
                points.append(point)
                if voxelField != nil, !displaced {
                    // An untouched outline point protects the existing field,
                    // including its slope. Do not refit all its normal stencils
                    // to unit distance when the first new handle is added.
                    residuals.append(0)
                } else {
                    residuals.append(sign * offset - base)
                }
            }
        }
        kernelSurfaceFit = MetalStudyROISurfaceFit(points: points, residuals: residuals,
                                                  supportMM: kernelSpatialSupportMM,
                                                  influenceCenters: influenceCenters, influenceRadiusMM: localSupport)
        guard kernelSurfaceFit != nil else { return }
        for index in anchors.indices where anchorKind(at: index) == .automatic {
            anchors[index] = MetalStudyROIPoint(deformedSurfacePoint(fromBaseline: anchorBaselinePoints[index].vector))
        }
    }

    private mutating func normalizeAnchorKinds() {
        if anchorKinds.count > anchors.count {
            anchorKinds.removeLast(anchorKinds.count - anchors.count)
        } else if anchorKinds.count < anchors.count {
            // Points saved before provenance was introduced may include hand work;
            // preserve them rather than allowing a future refinement to move them.
            anchorKinds.append(contentsOf: repeatElement(
                .manual,
                count: anchors.count - anchorKinds.count
            ))
        }
    }

    private mutating func normalizeAnchorBaselines() {
        guard anchorBaselinePoints.count != anchors.count else { return }
        guard let voxelField, voxelField.isValid else {
            anchorBaselinePoints = anchors
            return
        }

        // Authoring payloads created before surface correspondences were stored
        // used centre-radial automatic points. Preserve manual work, derive its
        // nearest baseline correspondence, and replace the obsolete automatic
        // scaffold with complete topology-independent boundary coverage.
        let manualAnchors = anchors.indices.compactMap { index in
            anchorKinds[index] == .manual ? anchors[index] : nil
        }
        let boundaryPoints = voxelField.boundaryPoints()
        anchors = manualAnchors
        anchorKinds = Array(repeating: .manual, count: manualAnchors.count)
        anchorBaselinePoints = manualAnchors.map { anchor in
            MetalStudyROIPoint(
                boundaryPoints.min {
                    simd_length_squared($0 - anchor.vector)
                        < simd_length_squared($1 - anchor.vector)
                } ?? anchor.vector
            )
        }
        let minimumManualDistance = max(voxelField.spacingMM, 0.5)
        let automaticPoints = voxelField.uniformlySampledBoundaryPoints(targetCount: 96)
            .filter { point in
                manualAnchors.allSatisfy {
                    simd_distance($0.vector, point) >= minimumManualDistance
                }
            }
            .map(MetalStudyROIPoint.init)
        anchors.append(contentsOf: automaticPoints)
        anchorKinds.append(contentsOf: repeatElement(.automatic, count: automaticPoints.count))
        anchorBaselinePoints.append(contentsOf: automaticPoints)
    }

    private mutating func rebuildAnchorSurface() {
        rebuildKernelState()
        modifiedAt = Date()
    }

    private static func radialDirection(
        from center: SIMD3<Double>,
        to point: SIMD3<Double>
    ) -> SIMD3<Double> {
        let offset = point - center
        let length = simd_length(offset)
        guard length > 0.000_001 else { return SIMD3<Double>(0, 0, 1) }
        return offset / length
    }

    static func makeTrackingUID() -> String {
        var uuid = UUID().uuid
        let bytes = withUnsafeBytes(of: &uuid) { Array($0) }
        var decimal = ""
        var value = bytes.map(Int.init)
        while value.contains(where: { $0 != 0 }) {
            var quotient: [Int] = []
            var remainder = 0
            for byte in value {
                let accumulator = remainder * 256 + byte
                if quotient.isEmpty == false || accumulator / 10 != 0 {
                    quotient.append(accumulator / 10)
                }
                remainder = accumulator % 10
            }
            decimal.append(String(remainder))
            value = quotient
        }
        return "2.25." + String(decimal.reversed())
    }

    private enum CodingKeys: String, CodingKey {
        case id, trackingUID, name, studyInstanceUID, frameOfReferenceUID
        case sourceSeriesIdentifier, colorRed, colorGreen, colorBlue
        case center, radiusMM, anchors, anchorKinds, anchorBaselinePoints
        case supportRadiusMM, volumeMM3, modifiedAt
        case voxelField, isContourSeed
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        trackingUID = try container.decode(String.self, forKey: .trackingUID)
        name = try container.decode(String.self, forKey: .name)
        studyInstanceUID = try container.decode(String.self, forKey: .studyInstanceUID)
        frameOfReferenceUID = try container.decode(String.self, forKey: .frameOfReferenceUID)
        sourceSeriesIdentifier = try container.decode(String.self, forKey: .sourceSeriesIdentifier)
        colorRed = try container.decode(Double.self, forKey: .colorRed)
        colorGreen = try container.decode(Double.self, forKey: .colorGreen)
        colorBlue = try container.decode(Double.self, forKey: .colorBlue)
        center = try container.decode(MetalStudyROIPoint.self, forKey: .center)
        radiusMM = try container.decode(Double.self, forKey: .radiusMM)
        anchors = try container.decode([MetalStudyROIPoint].self, forKey: .anchors)
        anchorKinds = try container.decodeIfPresent(
            [MetalStudyROIAnchorKind].self,
            forKey: .anchorKinds
        ) ?? Self.legacyAnchorKinds(for: anchors)
        anchorBaselinePoints = try container.decodeIfPresent(
            [MetalStudyROIPoint].self,
            forKey: .anchorBaselinePoints
        ) ?? []
        supportRadiusMM = try container.decode(Double.self, forKey: .supportRadiusMM)
        volumeMM3 = try container.decode(Double.self, forKey: .volumeMM3)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
        isContourSeed = try container.decodeIfPresent(Bool.self, forKey: .isContourSeed) ?? false
        voxelField = try container.decodeIfPresent(MetalStudyROIVoxelField.self, forKey: .voxelField)
        normalizeAnchorKinds()
        normalizeAnchorBaselines()
        rebuildKernelState()
    }

    private static func legacyAnchorKinds(
        for anchors: [MetalStudyROIPoint]
    ) -> [MetalStudyROIAnchorKind] {
        // Older authoring payloads did not record provenance. A dense point cloud
        // was produced by image refinement, while a small set was hand-authored.
        // This lets an existing refined ROI be simplified on its next refinement
        // without sacrificing the usual small set of manually placed points.
        let kind: MetalStudyROIAnchorKind = anchors.count >= 24 ? .automatic : .manual
        return Array(repeating: kind, count: anchors.count)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(trackingUID, forKey: .trackingUID)
        try container.encode(name, forKey: .name)
        try container.encode(studyInstanceUID, forKey: .studyInstanceUID)
        try container.encode(frameOfReferenceUID, forKey: .frameOfReferenceUID)
        try container.encode(sourceSeriesIdentifier, forKey: .sourceSeriesIdentifier)
        try container.encode(colorRed, forKey: .colorRed)
        try container.encode(colorGreen, forKey: .colorGreen)
        try container.encode(colorBlue, forKey: .colorBlue)
        try container.encode(center, forKey: .center)
        try container.encode(radiusMM, forKey: .radiusMM)
        try container.encode(anchors, forKey: .anchors)
        try container.encode(anchorKinds, forKey: .anchorKinds)
        try container.encode(anchorBaselinePoints, forKey: .anchorBaselinePoints)
        try container.encode(supportRadiusMM, forKey: .supportRadiusMM)
        try container.encode(volumeMM3, forKey: .volumeMM3)
        try container.encode(modifiedAt, forKey: .modifiedAt)
        if isContourSeed { try container.encode(true, forKey: .isContourSeed) }
        try container.encodeIfPresent(voxelField, forKey: .voxelField)
    }
}

struct MetalStudyROISurfaceProjection {
    let roi: MetalStudyROI
    let currentToCanonicalTransform: simd_float4x4
}

enum MetalStudyROIEditingMode: Equatable, Sendable {
    case inactive
    case createSphere
    case createContour
    case translate
}

final class MetalStudyROIStore: @unchecked Sendable {
    static let didChangeNotification = Notification.Name("HorosMetalStudyROIDidChange")

    let studyInstanceUID: String
    private(set) var rois: [MetalStudyROI] = []
    private(set) var selectedROIIdentifier: UUID?
    private(set) var revision = 0
    var didChange: (() -> Void)?
    var persistenceHandler: (([MetalStudyROI]) -> Void)?

    private var undoStack: [[MetalStudyROI]] = []
    private var redoStack: [[MetalStudyROI]] = []
    private var provisionalSphereSnapshot: [MetalStudyROI]?
    private var provisionalSphereSelection: UUID?
    private var provisionalAnchorSnapshot: [MetalStudyROI]?
    private var provisionalAnchorIdentifier: UUID?
    private var provisionalAnchorIndex: Int?
    private var provisionalAnchorEditedROI: MetalStudyROI?
    private var provisionalAnchorDidMove = false
    private var provisionalTranslationSnapshot: [MetalStudyROI]?
    private var provisionalTranslationIdentifier: UUID?
    private let volumeQueue = DispatchQueue(label: "org.horosproject.horos.metal-roi-volume", qos: .userInitiated)
    private var volumeGenerationByIdentifier: [UUID: Int] = [:]
    private var saveWorkItem: DispatchWorkItem?
    private var trainingContentByIdentifier: [UUID: MetalStudyROI] = [:]
    private var trainingRevisionByIdentifier: [UUID: UInt64] = [:]

    init(studyInstanceUID: String, restoredROIs: [MetalStudyROI] = []) {
        self.studyInstanceUID = studyInstanceUID
        rois = restoredROIs.map { roi in
            var restored = roi
            restored.rebuildDerivedState()
            return restored
        }
        selectedROIIdentifier = rois.first?.id
        trainingContentByIdentifier = Dictionary(rois.map { ($0.id, $0) }, uniquingKeysWith: { _, current in current })
        for roi in rois where roi.anchors.isEmpty == false {
            scheduleVolumeEstimate(for: roi.id)
        }
    }

    var selectedROI: MetalStudyROI? {
        guard let selectedROIIdentifier else { return nil }
        return rois.first(where: { $0.id == selectedROIIdentifier })
    }

    var canUndo: Bool { undoStack.isEmpty == false }
    var canRedo: Bool { redoStack.isEmpty == false }

    var hasProvisionalEdits: Bool {
        provisionalSphereSnapshot != nil || provisionalAnchorSnapshot != nil
            || provisionalTranslationSnapshot != nil
    }

    func trainingRevision(for identifier: UUID) -> UInt64 {
        trainingRevisionByIdentifier[identifier, default: 0]
    }

    /// Only the effective undo branch, not canceled drags or the redo branch.
    /// This is bounded session history, not a complete interaction event log.
    func trainingCorrectionSnapshots(for identifier: UUID) -> [MetalStudyROI] {
        guard hasProvisionalEdits == false,
              let current = rois.first(where: { $0.id == identifier }) else { return [] }
        let candidates = undoStack.compactMap { state in state.first { $0.id == identifier } } + [current]
        var snapshots: [MetalStudyROI] = []
        for candidate in candidates {
            if let previous = snapshots.last, candidate.hasSameTrainingContent(as: previous) { continue }
            snapshots.append(candidate)
        }
        return snapshots
    }

    func select(_ identifier: UUID?) {
        selectedROIIdentifier = identifier
        notifyChanged(schedulePersistence: false)
    }

    func mergeRestoredROIs(_ restoredROIs: [MetalStudyROI]) {
        guard restoredROIs.isEmpty == false else { return }
        var changedIdentifiers: [UUID] = []
        for restoredROI in restoredROIs {
            var restored = restoredROI
            restored.rebuildDerivedState()
            if let index = rois.firstIndex(where: { $0.id == restored.id }) {
                guard restored.modifiedAt > rois[index].modifiedAt else { continue }
                rois[index] = restored
            } else {
                rois.append(restored)
            }
            changedIdentifiers.append(restored.id)
        }
        guard changedIdentifiers.isEmpty == false else { return }
        if selectedROIIdentifier == nil {
            selectedROIIdentifier = changedIdentifiers.first
        }
        changedIdentifiers.forEach { scheduleVolumeEstimate(for: $0) }
        notifyChanged(schedulePersistence: false)
    }

    @discardableResult
    func addTransferredROI(_ roi: MetalStudyROI) -> UUID {
        pushUndoState()
        rois.append(roi)
        selectedROIIdentifier = roi.id
        scheduleVolumeEstimate(for: roi.id)
        notifyChanged(schedulePersistence: true)
        return roi.id
    }

    func beginSphere(
        center: SIMD3<Double>,
        name: String,
        studyInstanceUID: String,
        frameOfReferenceUID: String,
        sourceSeriesIdentifier: String,
        color: NSColor
    ) -> UUID {
        provisionalSphereSnapshot = rois
        provisionalSphereSelection = selectedROIIdentifier
        let roi = MetalStudyROI(
            name: name,
            studyInstanceUID: studyInstanceUID,
            frameOfReferenceUID: frameOfReferenceUID,
            sourceSeriesIdentifier: sourceSeriesIdentifier,
            color: color,
            center: center,
            radiusMM: 1
        )
        rois.append(roi)
        selectedROIIdentifier = roi.id
        notifyChanged(schedulePersistence: false)
        return roi.id
    }

    @discardableResult
    func createImageSeededROI(
        name: String,
        studyInstanceUID: String,
        frameOfReferenceUID: String,
        sourceSeriesIdentifier: String,
        color: NSColor,
        center: SIMD3<Double>,
        radiusMM: Double,
        voxelField: MetalStudyROIVoxelField
    ) -> UUID? {
        guard voxelField.isValid else { return nil }
        pushUndoState()
        var roi = MetalStudyROI(
            name: name,
            studyInstanceUID: studyInstanceUID,
            frameOfReferenceUID: frameOfReferenceUID,
            sourceSeriesIdentifier: sourceSeriesIdentifier,
            color: color,
            center: center,
            radiusMM: radiusMM
        )
        roi.applyImageRefinement(
            automaticPoints: [],
            voxelField: voxelField,
            measuredVolumeMM3: voxelField.volumeMM3
        )
        rois.append(roi)
        selectedROIIdentifier = roi.id
        notifyChanged(schedulePersistence: true)
        return roi.id
    }

    func updateSphere(identifier: UUID, center: SIMD3<Double>, edge: SIMD3<Double>) {
        guard let index = rois.firstIndex(where: { $0.id == identifier }) else { return }
        rois[index].setSphere(center: center, radiusMM: max(simd_distance(center, edge), 0.5))
        notifyChanged(schedulePersistence: false)
    }

    @discardableResult
    func createContourROI(
        _ result: MetalStudyROIContourSeed.Result,
        name: String,
        studyInstanceUID: String,
        frameOfReferenceUID: String,
        sourceSeriesIdentifier: String,
        color: NSColor
    ) -> UUID {
        let roi = MetalStudyROI(contourSeed: result, name: name, studyInstanceUID: studyInstanceUID,
                               frameOfReferenceUID: frameOfReferenceUID,
                               sourceSeriesIdentifier: sourceSeriesIdentifier, color: color)
        return addTransferredROI(roi)
    }

    func finishSphere(identifier: UUID) {
        if let provisionalSphereSnapshot {
            undoStack.append(provisionalSphereSnapshot)
            if undoStack.count > 50 { undoStack.removeFirst(undoStack.count - 50) }
            redoStack.removeAll()
        }
        provisionalSphereSnapshot = nil
        provisionalSphereSelection = nil
        scheduleVolumeEstimate(for: identifier)
        notifyChanged(schedulePersistence: true)
    }

    func beginTranslatingROI(_ identifier: UUID) -> Bool {
        guard provisionalTranslationSnapshot == nil,
              rois.contains(where: { $0.id == identifier }) else { return false }
        provisionalTranslationSnapshot = rois
        provisionalTranslationIdentifier = identifier
        return true
    }

    func translateROI(_ identifier: UUID, by offset: SIMD3<Double>) {
        guard provisionalTranslationIdentifier == identifier,
              let snapshot = provisionalTranslationSnapshot,
              let source = snapshot.first(where: { $0.id == identifier }),
              let index = rois.firstIndex(where: { $0.id == identifier }) else { return }
        if simd_length_squared(offset) < 0.000_001 {
            rois[index] = source
        } else {
            var translated = source
            translated.translate(by: offset)
            rois[index] = translated
        }
        notifyChanged(schedulePersistence: false)
    }

    func finishTranslatingROI(_ identifier: UUID) {
        guard provisionalTranslationIdentifier == identifier,
              let snapshot = provisionalTranslationSnapshot else { return }
        provisionalTranslationSnapshot = nil
        provisionalTranslationIdentifier = nil
        guard snapshot != rois else { return }
        appendUndoState(snapshot)
        notifyChanged(schedulePersistence: true)
    }

    func cancelTranslatingROI() {
        guard let snapshot = provisionalTranslationSnapshot else { return }
        rois = snapshot
        provisionalTranslationSnapshot = nil
        provisionalTranslationIdentifier = nil
        notifyChanged(schedulePersistence: false)
    }

    func cancelProvisionalSphere() {
        guard let provisionalSphereSnapshot else { return }
        rois = provisionalSphereSnapshot
        self.provisionalSphereSnapshot = nil
        selectedROIIdentifier = provisionalSphereSelection
        provisionalSphereSelection = nil
        notifyChanged(schedulePersistence: false)
    }

    @discardableResult
    func addAnchor(_ point: SIMD3<Double>, to identifier: UUID) -> Int? {
        guard let index = rois.firstIndex(where: { $0.id == identifier }) else { return nil }
        var edited = rois[index]
        let anchorIndex = edited.addAnchor(point)
        guard edited.anchorSurfaceFitIsValid else { return nil }
        pushUndoState()
        rois[index] = edited
        scheduleVolumeEstimate(for: identifier)
        notifyChanged(schedulePersistence: true)
        return anchorIndex
    }

    func beginMovingAnchor(at anchorIndex: Int, in identifier: UUID) -> Bool {
        guard provisionalAnchorSnapshot == nil,
              let roiIndex = rois.firstIndex(where: { $0.id == identifier }),
              rois[roiIndex].anchors.indices.contains(anchorIndex) else { return false }
        provisionalAnchorSnapshot = rois
        provisionalAnchorIdentifier = identifier
        provisionalAnchorIndex = anchorIndex
        provisionalAnchorEditedROI = rois[roiIndex]
        provisionalAnchorDidMove = false
        return true
    }

    func moveAnchor(at anchorIndex: Int, to point: SIMD3<Double>, in identifier: UUID) {
        guard provisionalAnchorIdentifier == identifier,
              provisionalAnchorIndex == anchorIndex,
              let baseline = provisionalAnchorSnapshot?.first(where: { $0.id == identifier }),
              let roiIndex = rois.firstIndex(where: { $0.id == identifier }) else { return }
        if provisionalAnchorDidMove == false {
            volumeGenerationByIdentifier[identifier, default: 0] += 1
            provisionalAnchorDidMove = true
        }
        var edited = baseline
        edited.moveAnchor(at: anchorIndex, to: point)
        guard edited.anchorSurfaceFitIsValid else { return }
        provisionalAnchorEditedROI = edited
        rois[roiIndex] = edited
        notifyChanged(schedulePersistence: false)
    }

    func finishMovingAnchor(in identifier: UUID) {
        guard provisionalAnchorIdentifier == identifier,
              let snapshot = provisionalAnchorSnapshot else { return }
        if let edited = provisionalAnchorEditedROI,
           let index = rois.firstIndex(where: { $0.id == identifier }) {
            rois[index] = edited
        }
        provisionalAnchorSnapshot = nil
        provisionalAnchorIdentifier = nil
        provisionalAnchorIndex = nil
        provisionalAnchorEditedROI = nil
        provisionalAnchorDidMove = false
        if snapshot != rois {
            appendUndoState(snapshot)
            scheduleVolumeEstimate(for: identifier)
            notifyChanged(schedulePersistence: true)
        }
    }

    func cancelMovingAnchor() {
        guard let snapshot = provisionalAnchorSnapshot else { return }
        let identifier = provisionalAnchorIdentifier
        let needsVolumeEstimate = provisionalAnchorDidMove
        rois = snapshot
        provisionalAnchorSnapshot = nil
        provisionalAnchorIdentifier = nil
        provisionalAnchorIndex = nil
        provisionalAnchorEditedROI = nil
        provisionalAnchorDidMove = false
        if needsVolumeEstimate, let identifier {
            scheduleVolumeEstimate(for: identifier)
        }
        notifyChanged(schedulePersistence: needsVolumeEstimate)
    }

    func removeAnchor(at anchorIndex: Int, from identifier: UUID) {
        guard let roiIndex = rois.firstIndex(where: { $0.id == identifier }),
              rois[roiIndex].anchors.indices.contains(anchorIndex) else { return }
        var edited = rois[roiIndex]
        edited.removeAnchor(at: anchorIndex)
        guard edited.anchorSurfaceFitIsValid else { return }
        pushUndoState()
        rois[roiIndex] = edited
        scheduleVolumeEstimate(for: identifier)
        notifyChanged(schedulePersistence: true)
    }

    func applyImageRefinement(
        _ points: [SIMD3<Double>],
        voxelField: MetalStudyROIVoxelField,
        measuredVolumeMM3: Double,
        to identifier: UUID
    ) {
        guard let roiIndex = rois.firstIndex(where: { $0.id == identifier }) else { return }
        pushUndoState()
        rois[roiIndex].applyImageRefinement(
            automaticPoints: points,
            voxelField: voxelField,
            measuredVolumeMM3: measuredVolumeMM3
        )
        notifyChanged(schedulePersistence: true)
    }

    func renameSelectedROI(to name: String) {
        guard let selectedROIIdentifier,
              let index = rois.firstIndex(where: { $0.id == selectedROIIdentifier }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false, trimmed != rois[index].name else { return }
        pushUndoState()
        rois[index].name = trimmed
        rois[index].modifiedAt = Date()
        notifyChanged(schedulePersistence: true)
    }

    func setColor(_ color: NSColor, for identifier: UUID) {
        guard let index = rois.firstIndex(where: { $0.id == identifier }) else { return }
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        let components = SIMD3<Double>(
            Double(rgb.redComponent),
            Double(rgb.greenComponent),
            Double(rgb.blueComponent)
        )
        let current = SIMD3<Double>(
            rois[index].colorRed,
            rois[index].colorGreen,
            rois[index].colorBlue
        )
        guard simd_distance_squared(components, current) > 0.000_001 else { return }
        pushUndoState()
        rois[index].setColor(rgb)
        notifyChanged(schedulePersistence: true)
    }

    @discardableResult
    func duplicateSelectedROI() -> UUID? {
        guard let selectedROIIdentifier,
              let source = rois.first(where: { $0.id == selectedROIIdentifier }) else { return nil }
        pushUndoState()

        let baseName = source.name + " " + NSLocalizedString("Copy", comment: "")
        let existingNames = Set(rois.map { $0.name.lowercased() })
        var name = baseName
        var suffix = 2
        while existingNames.contains(name.lowercased()) {
            name = "\(baseName) \(suffix)"
            suffix += 1
        }

        var duplicate = source.duplicated(name: name)
        duplicate.seedAutomaticBoundaryScaffoldIfNeeded()
        rois.append(duplicate)
        self.selectedROIIdentifier = duplicate.id
        notifyChanged(schedulePersistence: true)
        return duplicate.id
    }

    func deleteSelectedROI() {
        guard let selectedROIIdentifier,
              let index = rois.firstIndex(where: { $0.id == selectedROIIdentifier }) else { return }
        pushUndoState()
        rois.remove(at: index)
        volumeGenerationByIdentifier[selectedROIIdentifier, default: 0] += 1
        self.selectedROIIdentifier = rois.indices.contains(index) ? rois[index].id : rois.last?.id
        notifyChanged(schedulePersistence: true)
    }

    func undo() {
        guard let state = undoStack.popLast() else { return }
        invalidateVolumeEstimates()
        redoStack.append(rois)
        rois = state
        rois.indices.forEach { rois[$0].rebuildDerivedState() }
        if let selectedROIIdentifier, rois.contains(where: { $0.id == selectedROIIdentifier }) == false {
            self.selectedROIIdentifier = rois.last?.id
        }
        notifyChanged(schedulePersistence: true)
    }

    func redo() {
        guard let state = redoStack.popLast() else { return }
        invalidateVolumeEstimates()
        undoStack.append(rois)
        rois = state
        rois.indices.forEach { rois[$0].rebuildDerivedState() }
        if let selectedROIIdentifier, rois.contains(where: { $0.id == selectedROIIdentifier }) == false {
            self.selectedROIIdentifier = rois.last?.id
        }
        notifyChanged(schedulePersistence: true)
    }

    private func pushUndoState() {
        appendUndoState(rois)
    }

    private func appendUndoState(_ state: [MetalStudyROI]) {
        undoStack.append(state)
        if undoStack.count > 50 { undoStack.removeFirst(undoStack.count - 50) }
        redoStack.removeAll()
    }

    private func invalidateVolumeEstimates() {
        for identifier in Array(volumeGenerationByIdentifier.keys) {
            volumeGenerationByIdentifier[identifier, default: 0] += 1
        }
    }

    private func scheduleVolumeEstimate(for identifier: UUID) {
        guard let roi = rois.first(where: { $0.id == identifier }) else { return }
        let generation = (volumeGenerationByIdentifier[identifier] ?? 0) + 1
        volumeGenerationByIdentifier[identifier] = generation
        volumeQueue.async { [weak self] in
            var measured = roi
            measured.updateEstimatedVolume()
            DispatchQueue.main.async {
                guard let self,
                      generation == self.volumeGenerationByIdentifier[identifier],
                      let index = self.rois.firstIndex(where: { $0.id == identifier }) else { return }
                self.rois[index].volumeMM3 = measured.volumeMM3
                self.notifyChanged(schedulePersistence: true)
            }
        }
    }

    private func notifyChanged(schedulePersistence: Bool) {
        let liveIdentifiers = Set(rois.map(\.id))
        for identifier in Array(trainingContentByIdentifier.keys) where !liveIdentifiers.contains(identifier) {
            trainingContentByIdentifier.removeValue(forKey: identifier)
            trainingRevisionByIdentifier[identifier, default: 0] &+= 1
        }
        for roi in rois {
            if let previous = trainingContentByIdentifier[roi.id], roi.hasSameTrainingContent(as: previous) { continue }
            trainingRevisionByIdentifier[roi.id, default: 0] &+= 1
            trainingContentByIdentifier[roi.id] = roi
        }
        revision &+= 1
        didChange?()
        NotificationCenter.default.post(
            name: Self.didChangeNotification,
            object: self,
            userInfo: ["studyInstanceUID": studyInstanceUID]
        )
        guard schedulePersistence else { return }
        saveWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.saveWorkItem = nil
            self.persistenceHandler?(self.persistenceSnapshot)
        }
        saveWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
    }

    func flushPendingPersistence() {
        guard saveWorkItem != nil else { return }
        saveWorkItem?.cancel()
        saveWorkItem = nil
        persistenceHandler?(persistenceSnapshot)
    }

    private var persistenceSnapshot: [MetalStudyROI] {
        provisionalAnchorSnapshot ?? provisionalSphereSnapshot
            ?? provisionalTranslationSnapshot ?? rois
    }
}

struct MetalStudyROIRefinementResult: Sendable {
    let roiIdentifier: UUID
    let automaticAnchors: [SIMD3<Double>]
    let voxelField: MetalStudyROIVoxelField
    let volumeMM3: Double
    let meanDisplacementMM: Double
    let maximumDisplacementMM: Double
}

struct MetalStudyROIRefinementProgress: Sendable {
    let roiIdentifier: UUID
    let acceptedPass: Int
    let maximumPasses: Int
    let voxelField: MetalStudyROIVoxelField
    let volumeMM3: Double
}

private final class MetalStudyROIGPUSolver: @unchecked Sendable {
    struct BoundaryPin {
        let indices: [Int]
        let weights: [Float]
    }

    final class EdgeBuffers: @unchecked Sendable {
        let count: Int
        fileprivate let x: MTLBuffer
        fileprivate let y: MTLBuffer
        fileprivate let z: MTLBuffer

        fileprivate init(count: Int, x: MTLBuffer, y: MTLBuffer, z: MTLBuffer) {
            self.count = count
            self.x = x
            self.y = y
            self.z = z
        }
    }

    final class Workspace: @unchecked Sendable {
        let count: Int
        fileprivate let probability: MTLBuffer
        fileprivate let fixed: MTLBuffer
        fileprivate let initial: MTLBuffer
        fileprivate let phaseUniforms: MTLBuffer
        fileprivate let fairingLaplacian: MTLBuffer
        fileprivate let fairingNext: MTLBuffer
        fileprivate let fairingAdaptivity: MTLBuffer
        fileprivate let commandBuffer: MTL4CommandBuffer
        fileprivate let allocator: MTL4CommandAllocator
        fileprivate let arguments: MTL4ArgumentTable
        fileprivate let residency: MTLResidencySet
        fileprivate let completion = DispatchSemaphore(value: 0)
        fileprivate var feedback: MTL4CommitFeedback?

        // ROIState.lock covers uploads, submission, completion and CPU readback.
        // Different ROIs never share this mutable encoding state.
        fileprivate init?(count: Int, device: MTLDevice) {
            let byteCount = count * MemoryLayout<Float>.stride
            let descriptor = MTL4ArgumentTableDescriptor()
            descriptor.maxBufferBindCount = 10
            descriptor.initializeBindings = true
            guard let probability = device.makeBuffer(length: byteCount, options: .storageModeShared),
                  let fixed = device.makeBuffer(length: byteCount, options: .storageModeShared),
                  let initial = device.makeBuffer(length: byteCount, options: .storageModeShared),
                  let phaseUniforms = device.makeBuffer(length: 512, options: .storageModeShared),
                  let fairingLaplacian = device.makeBuffer(length: byteCount, options: .storageModeShared),
                  let fairingNext = device.makeBuffer(length: byteCount, options: .storageModeShared),
                  let fairingAdaptivity = device.makeBuffer(length: byteCount, options: .storageModeShared),
                  let commandBuffer = device.makeCommandBuffer(),
                  let allocator = device.makeCommandAllocator(),
                  let arguments = try? device.makeArgumentTable(descriptor: descriptor),
                  let residency = try? device.makeResidencySet(descriptor: MTLResidencySetDescriptor()) else {
                return nil
            }
            self.count = count
            self.probability = probability
            self.fixed = fixed
            self.initial = initial
            self.phaseUniforms = phaseUniforms
            self.fairingLaplacian = fairingLaplacian
            self.fairingNext = fairingNext
            self.fairingAdaptivity = fairingAdaptivity
            self.commandBuffer = commandBuffer
            self.allocator = allocator
            self.arguments = arguments
            self.residency = residency
        }
    }

    private struct Uniforms {
        var dimensions: SIMD3<UInt32>
        var voxelCount: UInt32
        var priorWeight: Float
        var relaxation: Float
        var phase: UInt32
        var padding: UInt32 = 0
    }

    private struct FairingUniforms {
        var dimensions: SIMD3<UInt32>
        var voxelCount: UInt32
        var membraneWeight: Float = 0.12
        var bendingWeight: Float = 0.02
        var fidelityWeight: Float = 0.25
        var timeStep: Float = 0.04
        var volumeBias: Float = 0
        var padding: SIMD2<UInt32> = .zero
    }

    static let shared: MetalStudyROIGPUSolver? = MetalStudyROIGPUSolver()

    private let device: MTLDevice
    private let commandQueue: MTL4CommandQueue
    private let pipeline: MTLComputePipelineState
    private let fairingLaplacianPipeline: MTLComputePipelineState
    private let fairingStepPipeline: MTLComputePipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeMTL4CommandQueue(),
              let pipelines = try? MetalPipelineCache.shared(for: device),
              let pipeline = try? pipelines.computePipeline(function: "metalStudyROIRedBlackRelaxation"),
              let fairingLaplacianPipeline = try? pipelines.computePipeline(function: "metalStudyROIFairingLaplacian"),
              let fairingStepPipeline = try? pipelines.computePipeline(function: "metalStudyROIFairingStep") else {
            return nil
        }
        self.device = device
        self.commandQueue = commandQueue
        self.pipeline = pipeline
        self.fairingLaplacianPipeline = fairingLaplacianPipeline
        self.fairingStepPipeline = fairingStepPipeline
    }

    func makeEdgeBuffers(
        xEdges: [Float],
        yEdges: [Float],
        zEdges: [Float]
    ) -> EdgeBuffers? {
        guard xEdges.isEmpty == false,
              xEdges.count == yEdges.count,
              xEdges.count == zEdges.count else { return nil }
        let byteCount = xEdges.count * MemoryLayout<Float>.stride
        guard let x = device.makeBuffer(
            bytes: xEdges,
            length: byteCount,
            options: .storageModeShared
        ),
              let y = device.makeBuffer(
                bytes: yEdges,
                length: byteCount,
                options: .storageModeShared
              ),
              let z = device.makeBuffer(
                bytes: zEdges,
                length: byteCount,
                options: .storageModeShared
              ) else { return nil }
        return EdgeBuffers(count: xEdges.count, x: x, y: y, z: z)
    }

    func makeWorkspace(count: Int) -> Workspace? {
        guard count > 0 else { return nil }
        return Workspace(count: count, device: device)
    }

    private func copy(_ values: [Float], to buffer: MTLBuffer) {
        values.withUnsafeBytes { bytes in
            guard let source = bytes.baseAddress else { return }
            buffer.contents().copyMemory(from: source, byteCount: bytes.count)
        }
    }

    private func copy(_ source: MTLBuffer, to destination: MTLBuffer, byteCount: Int) {
        destination.contents().copyMemory(
            from: UnsafeRawPointer(source.contents()),
            byteCount: byteCount
        )
    }

    func solve(
        dimensions: MetalStudyROIGridDimensions,
        fixedValues: [Float],
        initialValues: [Float],
        priorWeight: Float,
        edgeBuffers: EdgeBuffers,
        workspace: Workspace,
        sweepCount: Int
    ) -> Bool {
        precondition(!Thread.isMainThread)
        let startedAt = MetalPerformanceTrace.begin()
        let count = dimensions.voxelCount
        guard count > 0,
              fixedValues.count == count,
              initialValues.count == count,
              edgeBuffers.count == count,
              workspace.count == count else { return false }
        let commandBuffer = workspace.commandBuffer
        let arguments = workspace.arguments
        workspace.allocator.reset()
        workspace.feedback = nil
        defer {
            workspace.residency.removeAllAllocations()
            workspace.residency.commit()
            workspace.feedback = nil
            withExtendedLifetime((self, workspace, edgeBuffers)) {}
        }

        // Reuse the prepared image/ROI workspace, but initialize each pass from
        // the caller's last accepted probabilities, never leftover scratch data.
        copy(fixedValues, to: workspace.fixed)
        copy(initialValues, to: workspace.probability)
        copy(initialValues, to: workspace.initial)

        let threadWidth = max(
            min(pipeline.threadExecutionWidth, pipeline.maxTotalThreadsPerThreadgroup),
            1
        )
        let threadsPerThreadgroup = MTLSize(width: threadWidth, height: 1, depth: 1)
        let threads = MTLSize(width: count, height: 1, depth: 1)
        var uniforms = Uniforms(
            dimensions: SIMD3<UInt32>(
                UInt32(dimensions.x),
                UInt32(dimensions.y),
                UInt32(dimensions.z)
            ),
            voxelCount: UInt32(count),
            priorWeight: max(priorWeight, 0),
            relaxation: 0.5,
            phase: 0
        )

        // Both phases execute after encoding finishes. Give each immutable,
        // aligned storage so updating the binding cannot overwrite phase zero.
        precondition(MemoryLayout<Uniforms>.stride <= 256)
        for phase in UInt32(0)...UInt32(1) {
            uniforms.phase = phase
            workspace.phaseUniforms.contents().advanced(by: Int(phase) * 256)
                .storeBytes(of: uniforms, as: Uniforms.self)
        }
        let buffers = [workspace.probability, workspace.fixed, workspace.initial,
                       edgeBuffers.x, edgeBuffers.y, edgeBuffers.z, workspace.phaseUniforms]
        for (index, buffer) in buffers.enumerated() {
            workspace.residency.addAllocation(buffer)
            arguments.setAddress(buffer.gpuAddress, index: index)
        }
        commandBuffer.beginCommandBuffer(allocator: workspace.allocator)
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
            commandBuffer.endCommandBuffer()
            return false
        }
        encoder.label = "roi.refinement"
        encoder.setComputePipelineState(pipeline)
        encoder.setArgumentTable(arguments)

        let sweepCount = max(sweepCount, 1)
        for sweep in 0..<sweepCount {
            for phase in UInt32(0)...UInt32(1) {
                arguments.setAddress(workspace.phaseUniforms.gpuAddress + UInt64(phase) * 256, index: 6)
                encoder.dispatchThreads(threadsPerGrid: threads, threadsPerThreadgroup: threadsPerThreadgroup)
                if sweep + 1 < sweepCount || phase == 0 {
                    encoder.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch,
                                    visibilityOptions: .device)
                }
            }
        }
        encoder.endEncoding()
        workspace.residency.commit()
        commandBuffer.useResidencySet(workspace.residency)
        commandBuffer.endCommandBuffer()
        // Feedback handlers are consumed at commit, so options must be fresh
        // even though the command buffer, allocator and semaphore are reused.
        let options = MTL4CommitOptions()
        options.addFeedbackHandler { [workspace] feedback in
            workspace.feedback = feedback
            workspace.completion.signal()
        }
        let submittedAt = MetalPerformanceTrace.begin()
        commandQueue.commit([commandBuffer], options: options)
        let waitStartedAt = MetalPerformanceTrace.begin()
        workspace.completion.wait()
        guard let feedback = workspace.feedback else { return false }
        MetalPerformanceTrace.completed(feedback, operation: "roi.refinement", since: startedAt,
                                        submittedAt: submittedAt, waitStartedAt: waitStartedAt)
        if let error = feedback.error {
            NSLog("Metal 4 ROI refinement failed: %@", error.localizedDescription)
            return false
        }
        return true
    }

    func quantizedProbabilities(in workspace: Workspace) -> ([UInt8], Int) {
        let count = workspace.count
        let pointer = workspace.probability.contents().bindMemory(to: Float.self, capacity: count)
        var bytes = Array(repeating: UInt8(0), count: count)
        var insideCount = 0
        for index in 0..<count {
            let rawProbability = pointer[index]
            let probability = rawProbability.isFinite
                ? min(max(rawProbability, 0), 1)
                : 0
            let byte = UInt8((probability * 255).rounded())
            bytes[index] = byte
            if byte >= 128 { insideCount += 1 }
        }
        return (bytes, insideCount)
    }

    /// Project the actual trilinear boundary equations, not rounded voxel pins.
    /// All rows have target 0.5, so closely spaced anchors are not merged or moved.
    func projectBoundaryPins(_ pins: [BoundaryPin], in workspace: Workspace) -> Bool {
        precondition(!Thread.isMainThread)
        let values = workspace.probability.contents().bindMemory(to: Float.self, capacity: workspace.count)
        guard pins.allSatisfy({ pin in
            !pin.indices.isEmpty && pin.indices.count == pin.weights.count
                && pin.indices.allSatisfy { $0 >= 0 && $0 < workspace.count }
                && pin.weights.allSatisfy { $0.isFinite && $0 > 0 }
        }) else { return false }
        for _ in 0..<128 {
            for pin in pins {
                let value = zip(pin.indices, pin.weights).reduce(Float(0)) { $0 + values[$1.0] * $1.1 }
                let residual: Float = 0.5 - value
                guard residual.isFinite else { return false }
                if abs(residual) <= 0.000_1 { continue }
                let denominator = zip(pin.indices, pin.weights).reduce(Float(0)) { sum, entry in
                    let movable = residual > 0 ? values[entry.0] < 1 : values[entry.0] > 0
                    return sum + (movable ? entry.1 * entry.1 : 0)
                }
                guard denominator > 0 else { return false }
                for (index, weight) in zip(pin.indices, pin.weights) {
                    let movable = residual > 0 ? values[index] < 1 : values[index] > 0
                    if movable {
                        values[index] = min(max(values[index] + residual * weight / denominator, 0), 1)
                    }
                }
            }
            let maximumError = pins.reduce(Float(0)) { error, pin in
                let value = zip(pin.indices, pin.weights).reduce(Float(0)) { $0 + values[$1.0] * $1.1 }
                return max(error, abs(value - 0.5))
            }
            if maximumError <= 0.000_5 { return true }
        }
        return pins.allSatisfy { pin in
            let value = zip(pin.indices, pin.weights).reduce(Float(0)) { $0 + values[$1.0] * $1.1 }
            return value.isFinite && abs(value - 0.5) <= 0.001
        }
    }

    /// Membrane/thin-plate energy minimization in the free surface band.
    /// The caller supplies fixed samples, including all manual pin supports.
    func relaxSurface(
        dimensions: MetalStudyROIGridDimensions,
        spacingMM: Double,
        fixedValues: [Float],
        adaptivity: [Float],
        desiredVolume: Float,
        edgeBuffers: EdgeBuffers,
        workspace: Workspace
    ) -> Bool {
        precondition(!Thread.isMainThread)
        let count = dimensions.voxelCount
        guard count == workspace.count, fixedValues.count == count,
              adaptivity.count == count, edgeBuffers.count == count,
              desiredVolume.isFinite, spacingMM.isFinite, spacingMM >= 0.5 else { return false }
        copy(fixedValues, to: workspace.fixed)
        copy(adaptivity, to: workspace.fairingAdaptivity)
        let byteCount = count * MemoryLayout<Float>.stride
        copy(workspace.probability, to: workspace.initial, byteCount: byteCount)
        let buffers = [workspace.probability, workspace.fixed, workspace.initial,
                       edgeBuffers.x, edgeBuffers.y, edgeBuffers.z, workspace.phaseUniforms,
                       workspace.fairingLaplacian, workspace.fairingNext, workspace.fairingAdaptivity]
        for (index, buffer) in buffers.enumerated() {
            workspace.residency.addAllocation(buffer)
            workspace.arguments.setAddress(buffer.gpuAddress, index: index)
        }
        defer {
            workspace.residency.removeAllAllocations()
            workspace.residency.commit()
            workspace.feedback = nil
            withExtendedLifetime((self, workspace, edgeBuffers)) {}
        }
        let freeCount = max(fixedValues.filter { !$0.isFinite }.count, 1)
        let values = workspace.probability.contents().bindMemory(to: Float.self, capacity: count)
        let fixed = workspace.fixed.contents().bindMemory(to: Float.self, capacity: count)
        let threadWidth = max(min(fairingStepPipeline.threadExecutionWidth,
                                  min(fairingStepPipeline.maxTotalThreadsPerThreadgroup,
                                      fairingLaplacianPipeline.maxTotalThreadsPerThreadgroup)), 1)
        let threads = MTLSize(width: count, height: 1, depth: 1)
        let group = MTLSize(width: threadWidth, height: 1, depth: 1)
        // One short fairing batch per outer boundary-adjustment iteration.
        let batchCount = 1
        for _ in 0..<batchCount {
            let batchStartedAt = MetalPerformanceTrace.begin()
            var volume: Float = 0
            for index in 0..<count {
                if fixed[index].isFinite { values[index] = fixed[index] }
                guard values[index].isFinite else { return false }
                volume += values[index]
            }
            var uniforms = FairingUniforms(
                dimensions: SIMD3<UInt32>(UInt32(dimensions.x), UInt32(dimensions.y), UInt32(dimensions.z)),
                voxelCount: UInt32(count)
            )
            let spacingSquared = Float(spacingMM * spacingMM)
            uniforms.membraneWeight /= spacingSquared
            uniforms.bendingWeight /= spacingSquared * spacingSquared
            // Scale the physical operators, then bound the graph Hessian
            // (||L|| <= 12) so these two short steps remain stable on fine grids.
            let bound = 12 * uniforms.membraneWeight + 144 * uniforms.bendingWeight
                + 9 * uniforms.fidelityWeight + 0.08
            uniforms.timeStep = min(uniforms.timeStep, 0.9 / bound)
            let batchSteps = 2
            // Huber-limited volume penalty; it must not overpower user landmarks.
            uniforms.volumeBias = min(max(0.08 * (volume - desiredVolume) / Float(freeCount), -0.08), 0.08)
            precondition(MemoryLayout<FairingUniforms>.stride <= 256)
            workspace.phaseUniforms.contents().storeBytes(of: uniforms, as: FairingUniforms.self)
            workspace.allocator.reset()
            workspace.feedback = nil
            workspace.commandBuffer.beginCommandBuffer(allocator: workspace.allocator)
            guard let encoder = workspace.commandBuffer.makeComputeCommandEncoder() else {
                workspace.commandBuffer.endCommandBuffer()
                return false
            }
            encoder.label = "roi.surface-fairing"
            encoder.setArgumentTable(workspace.arguments)
            // Jacobi ping-pong is essential: bending couples same-parity voxels.
            for sweep in 0..<batchSteps {
                let current = sweep.isMultiple(of: 2) ? workspace.probability : workspace.fairingNext
                let next = sweep.isMultiple(of: 2) ? workspace.fairingNext : workspace.probability
                workspace.arguments.setAddress(current.gpuAddress, index: 0)
                workspace.arguments.setAddress(next.gpuAddress, index: 8)
                encoder.setComputePipelineState(fairingLaplacianPipeline)
                encoder.dispatchThreads(threadsPerGrid: threads, threadsPerThreadgroup: group)
                encoder.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch,
                                visibilityOptions: .device)
                encoder.setComputePipelineState(fairingStepPipeline)
                encoder.dispatchThreads(threadsPerGrid: threads, threadsPerThreadgroup: group)
                encoder.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch,
                                visibilityOptions: .device)
            }
            encoder.endEncoding()
            workspace.residency.commit()
            workspace.commandBuffer.useResidencySet(workspace.residency)
            workspace.commandBuffer.endCommandBuffer()
            let options = MTL4CommitOptions()
            options.addFeedbackHandler { [workspace] feedback in
                workspace.feedback = feedback
                workspace.completion.signal()
            }
            let submittedAt = MetalPerformanceTrace.begin()
            commandQueue.commit([workspace.commandBuffer], options: options)
            let waitStartedAt = MetalPerformanceTrace.begin()
            workspace.completion.wait()
            guard let feedback = workspace.feedback, feedback.error == nil else { return false }
            MetalPerformanceTrace.completed(feedback, operation: "roi.surface-fairing", since: batchStartedAt,
                                            submittedAt: submittedAt, waitStartedAt: waitStartedAt)
        }
        return true
    }

    func initializeProbabilities(_ values: [Float], in workspace: Workspace) -> Bool {
        precondition(!Thread.isMainThread)
        guard values.count == workspace.count,
              values.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { return false }
        copy(values, to: workspace.probability)
        return true
    }

    func probabilities(in workspace: Workspace) -> [Float] {
        precondition(!Thread.isMainThread)
        let values = workspace.probability.contents().bindMemory(to: Float.self, capacity: workspace.count)
        return Array(UnsafeBufferPointer(start: values, count: workspace.count))
    }

    func boundaryEnergy(
        _ probabilities: [UInt8],
        reference: [UInt8],
        dimensions: MetalStudyROIGridDimensions,
        edgeBuffers: EdgeBuffers
    ) -> Double? {
        precondition(!Thread.isMainThread)
        let count = dimensions.voxelCount
        guard probabilities.count == count, reference.count == count, edgeBuffers.count == count else { return nil }
        let xEdges = edgeBuffers.x.contents().bindMemory(to: Float.self, capacity: count)
        let yEdges = edgeBuffers.y.contents().bindMemory(to: Float.self, capacity: count)
        let zEdges = edgeBuffers.z.contents().bindMemory(to: Float.self, capacity: count)
        let width = dimensions.x, height = dimensions.y, plane = width * height
        var energy = 0.0
        for z in 0..<dimensions.z {
            for y in 0..<height {
                for x in 0..<width {
                    let index = (z * height + y) * width + x
                    let value = Double(probabilities[index]) / 255
                    let priorDifference = value - Double(reference[index]) / 255
                    // Same prior weight (2.0) as the conservative walker.
                    energy += priorDifference * priorDifference
                    if x + 1 < width {
                        let difference = value - Double(probabilities[index + 1]) / 255
                        energy += 0.5 * Double(xEdges[index]) * difference * difference
                    }
                    if y + 1 < height {
                        let difference = value - Double(probabilities[index + width]) / 255
                        energy += 0.5 * Double(yEdges[index]) * difference * difference
                    }
                    if z + 1 < dimensions.z {
                        let difference = value - Double(probabilities[index + plane]) / 255
                        energy += 0.5 * Double(zEdges[index]) * difference * difference
                    }
                }
            }
        }
        return energy.isFinite ? energy : nil
    }

    func restoreProbabilities(_ probabilities: Data, in workspace: Workspace) -> Bool {
        precondition(!Thread.isMainThread)
        guard probabilities.count == workspace.count else { return false }
        let destination = workspace.probability.contents().bindMemory(to: Float.self, capacity: workspace.count)
        probabilities.withUnsafeBytes { bytes in
            let source = bytes.bindMemory(to: UInt8.self)
            for index in 0..<workspace.count {
                destination[index] = Float(source[index]) / 255
            }
        }
        return true
    }
}

final class MetalStudyROIRefinementRequest: @unchecked Sendable {
    private(set) var failureDetail: String?
    private(set) var acceptedIterationCount = 0

    private func fail<T>(_ detail: String) -> T? {
        failureDetail = detail
        return nil
    }

    private struct Slice {
        let pixels: MetalStoredInt16PixelData
        let geometry: MetalViewerSliceGeometry
        let position: Double
    }

    private struct IntensityVolume {
        let slices: [Slice]
        let referenceNormal: SIMD3<Double>
        let sliceSpacing: Double
        let minimumVoxelSpacing: Double

        init?(pixList: [DCMPix]) {
            guard let firstGeometry = pixList.lazy.compactMap({ MetalViewerSliceGeometry(pix: $0) }).first else {
                return nil
            }
            let normalLength = simd_length(firstGeometry.normal)
            guard normalLength > 0.000_001 else { return nil }
            let referenceNormal = firstGeometry.normal / normalLength

            var decoded: [Slice] = []
            decoded.reserveCapacity(pixList.count)
            for pix in pixList {
                guard let geometry = MetalViewerSliceGeometry(pix: pix),
                      abs(simd_dot(geometry.normal, referenceNormal)) >= 0.95,
                      let pixels = MetalStoredInt16PixelData(pix: pix) else { continue }
                decoded.append(
                    Slice(
                        pixels: pixels,
                        geometry: geometry,
                        position: simd_dot(geometry.origin, referenceNormal)
                    )
                )
            }
            guard decoded.isEmpty == false else { return nil }
            decoded.sort { $0.position < $1.position }

            var separations: [Double] = []
            if decoded.count > 1 {
                separations.reserveCapacity(decoded.count - 1)
                for index in 1..<decoded.count {
                    let separation = abs(decoded[index].position - decoded[index - 1].position)
                    if separation > 0.000_1 { separations.append(separation) }
                }
            }
            separations.sort()
            let measuredSliceSpacing = separations.isEmpty
                ? max(firstGeometry.spacingBetweenSlices, firstGeometry.sliceThickness, 1)
                : separations[separations.count / 2]

            self.slices = decoded
            self.referenceNormal = referenceNormal
            sliceSpacing = max(measuredSliceSpacing, 0.1)
            minimumVoxelSpacing = max(
                min(firstGeometry.spacingX, firstGeometry.spacingY, measuredSliceSpacing),
                0.1
            )
        }

        func value(at point: SIMD3<Double>) -> Double? {
            let position = simd_dot(point, referenceNormal)
            guard let first = slices.first, let last = slices.last else { return nil }
            let edgeTolerance = max(sliceSpacing * 0.65, 0.75)
            guard position >= first.position - edgeTolerance,
                  position <= last.position + edgeTolerance else { return nil }

            let bracket = bracketingSliceIndices(for: position)
            let lowerSlice = slices[bracket.lower]
            let upperSlice = slices[bracket.upper]
            let lowerValue = value(in: lowerSlice, at: point)
            guard bracket.lower != bracket.upper else { return lowerValue }
            let upperValue = value(in: upperSlice, at: point)
            switch (lowerValue, upperValue) {
            case let (lower?, upper?):
                let denominator = upperSlice.position - lowerSlice.position
                guard abs(denominator) > 0.000_001 else { return lower }
                let fraction = min(max((position - lowerSlice.position) / denominator, 0), 1)
                return lower + (upper - lower) * fraction
            case let (lower?, nil):
                return lower
            case let (nil, upper?):
                return upper
            case (nil, nil):
                return nil
            }
        }

        private func value(in slice: Slice, at point: SIMD3<Double>) -> Double? {
            let slicePoint = slice.geometry.slicePoint(from: point)
            let x = Double(slicePoint.x) - 0.5
            let y = Double(slicePoint.y) - 0.5
            guard x >= 0, y >= 0,
                  x <= Double(slice.pixels.width - 1),
                  y <= Double(slice.pixels.height - 1) else { return nil }

            let x0 = Int(floor(x))
            let y0 = Int(floor(y))
            let x1 = min(x0 + 1, slice.pixels.width - 1)
            let y1 = min(y0 + 1, slice.pixels.height - 1)
            guard let value00 = slice.pixels.rescaledValue(x: x0, y: y0),
                  let value10 = slice.pixels.rescaledValue(x: x1, y: y0),
                  let value01 = slice.pixels.rescaledValue(x: x0, y: y1),
                  let value11 = slice.pixels.rescaledValue(x: x1, y: y1) else { return nil }
            let horizontal = Float(x - Double(x0))
            let vertical = Float(y - Double(y0))
            let top = value00 + (value10 - value00) * horizontal
            let bottom = value01 + (value11 - value01) * horizontal
            return Double(top + (bottom - top) * vertical)
        }

        private func bracketingSliceIndices(for position: Double) -> (lower: Int, upper: Int) {
            guard slices.count > 1 else { return (0, 0) }
            if position <= slices[0].position { return (0, 0) }
            if position >= slices[slices.count - 1].position {
                let lastIndex = slices.count - 1
                return (lastIndex, lastIndex)
            }

            var lower = 0
            var upper = slices.count - 1
            while upper - lower > 1 {
                let middle = (lower + upper) / 2
                if slices[middle].position < position {
                    lower = middle
                } else {
                    upper = middle
                }
            }
            return (lower, upper)
        }
    }

    private let roi: MetalStudyROI
    private let pixList: [DCMPix]
    private let canonicalToSeriesWorld: simd_float4x4

    init(
        roi: MetalStudyROI,
        pixList: [DCMPix],
        canonicalToSeriesWorld: simd_float4x4
    ) {
        self.roi = roi
        self.pixList = pixList
        self.canonicalToSeriesWorld = canonicalToSeriesWorld
    }

    private struct RandomWalkerGrid {
        let dimensions: MetalStudyROIGridDimensions
        let origin: SIMD3<Double>
        let spacing: Double
        let intensities: [Float]
        let valid: [Bool]

        func forEachNeighbor(of index: Int, _ body: (Int) -> Void) {
            let c = coordinate(for: index)
            if c.x > 0 { body(index - 1) }
            if c.x + 1 < dimensions.x { body(index + 1) }
            if c.y > 0 { body(index - dimensions.x) }
            if c.y + 1 < dimensions.y { body(index + dimensions.x) }
            let plane = dimensions.x * dimensions.y
            if c.z > 0 { body(index - plane) }
            if c.z + 1 < dimensions.z { body(index + plane) }
        }

        var voxelCount: Int { dimensions.voxelCount }

        func index(x: Int, y: Int, z: Int) -> Int {
            (z * dimensions.y + y) * dimensions.x + x
        }

        func coordinate(for index: Int) -> SIMD3<Int> {
            let plane = dimensions.x * dimensions.y
            let z = index / plane
            let remainder = index - z * plane
            let y = remainder / dimensions.x
            return SIMD3<Int>(remainder - y * dimensions.x, y, z)
        }

        func point(x: Int, y: Int, z: Int) -> SIMD3<Double> {
            origin + SIMD3<Double>(Double(x), Double(y), Double(z)) * spacing
        }

    }

    private struct RandomWalkerEdges {
        let x: [Float]
        let y: [Float]
        let z: [Float]
    }

    private struct RandomWalkerFieldResult {
        let field: MetalStudyROIVoxelField
        let insideVoxelCount: Int
        let referenceInsideVoxelCount: Int

        var volumeMM3: Double {
            Double(insideVoxelCount)
                * field.spacingMM
                * field.spacingMM
                * field.spacingMM
        }
    }

    private final class PreparedRandomWalkerData: @unchecked Sendable {
        final class ROIState: @unchecked Sendable {
            let lock = NSLock()
            let workspace: MetalStudyROIGPUSolver.Workspace
            var solutionGeneration: UInt64 = 0

            init(workspace: MetalStudyROIGPUSolver.Workspace) {
                self.workspace = workspace
            }
        }

        let grid: RandomWalkerGrid
        let gpuEdgeBuffers: MetalStudyROIGPUSolver.EdgeBuffers
        let validVoxelCount: Int
        private let stateLock = NSLock()
        private var roiStates: [UUID: ROIState] = [:]

        init(
            grid: RandomWalkerGrid,
            gpuEdgeBuffers: MetalStudyROIGPUSolver.EdgeBuffers
        ) {
            self.grid = grid
            self.gpuEdgeBuffers = gpuEdgeBuffers
            validVoxelCount = grid.valid.lazy.filter { $0 }.count
        }

        func state(
            for identifier: UUID,
            solver: MetalStudyROIGPUSolver
        ) -> ROIState? {
            stateLock.lock()
            defer { stateLock.unlock() }
            if let state = roiStates[identifier] { return state }
            guard let workspace = solver.makeWorkspace(count: grid.voxelCount) else {
                return nil
            }
            let state = ROIState(workspace: workspace)
            roiStates[identifier] = state
            return state
        }
    }

    private struct SourceFrameIdentity: Hashable {
        let fileRevisionKey: String
        let frameNumber: Int
    }

    private struct PreparationCacheKey: Hashable {
        let frames: [SourceFrameIdentity]
        let centerX: Double
        let centerY: Double
        let centerZ: Double
        let halfExtent: Double
        let transform: [Float]
    }

    private static let preparationCacheLock = NSLock()
    private static var preparationCache: [PreparationCacheKey: PreparedRandomWalkerData] = [:]
    private static var preparationCacheOrder: [PreparationCacheKey] = []

    private func preparedRandomWalkerData() -> PreparedRandomWalkerData? {
        let requestedHalfExtent = max(roi.conservativeBoundingRadiusMM + 10, 12)
        // Five-millimetre buckets keep a drag inside the same prepared volume.
        // A new volume is prepared only if the edited ROI approaches its edge.
        let halfExtent = ceil(requestedHalfExtent / 5) * 5
        guard let key = preparationCacheKey(halfExtent: halfExtent) else {
            return fail("One or more source image files are unavailable for refinement.")
        }
        Self.preparationCacheLock.lock()
        if let cached = Self.preparationCache[key] {
            Self.preparationCacheLock.unlock()
            return cached
        }
        Self.preparationCacheLock.unlock()

        guard let volume = IntensityVolume(pixList: pixList) else {
            return fail("No spatially consistent image slices could be decoded for refinement.")
        }
        guard let grid = makeRandomWalkerGrid(volume: volume, halfExtent: halfExtent) else {
            return fail("The cropped refinement region did not contain enough usable image samples.")
        }
        let edges = randomWalkerEdges(grid: grid)
        guard let gpuEdgeBuffers = MetalStudyROIGPUSolver.shared?.makeEdgeBuffers(
            xEdges: edges.x,
            yEdges: edges.y,
            zEdges: edges.z
        ) else {
            return fail("The Metal refinement buffers could not be prepared.")
        }
        let prepared = PreparedRandomWalkerData(
            grid: grid,
            gpuEdgeBuffers: gpuEdgeBuffers
        )
        guard preparationCacheKey(halfExtent: halfExtent) == key else {
            return fail("The source images changed during refinement preparation. Please try again.")
        }
        Self.preparationCacheLock.lock()
        Self.preparationCache[key] = prepared
        Self.preparationCacheOrder.removeAll { $0 == key }
        Self.preparationCacheOrder.append(key)
        while Self.preparationCacheOrder.count > 4 {
            let discardedKey = Self.preparationCacheOrder.removeFirst()
            Self.preparationCache.removeValue(forKey: discardedKey)
        }
        Self.preparationCacheLock.unlock()
        return prepared
    }

    private func preparationCacheKey(halfExtent: Double) -> PreparationCacheKey? {
        guard pixList.isEmpty == false else { return nil }
        var frames: [SourceFrameIdentity] = []
        frames.reserveCapacity(pixList.count)
        var revisions: [String: SwiftDICOMFileRevision] = [:]
        for pix in pixList {
            guard let path = pix.srcFile?.trimmingCharacters(in: .whitespacesAndNewlines),
                  path.isEmpty == false,
                  let revision = revisions[path] ?? SwiftDICOMFileRevision(contentsOfFile: path) else {
                return nil
            }
            revisions[path] = revision
            frames.append(SourceFrameIdentity(
                fileRevisionKey: revision.cacheKey,
                frameNumber: max(Int(pix.frameNo), 0)
            ))
        }
        let columns = canonicalToSeriesWorld.columns
        let matrixValues: [Float] = [
            columns.0.x, columns.0.y, columns.0.z, columns.0.w,
            columns.1.x, columns.1.y, columns.1.z, columns.1.w,
            columns.2.x, columns.2.y, columns.2.z, columns.2.w,
            columns.3.x, columns.3.y, columns.3.z, columns.3.w,
        ]
        return PreparationCacheKey(
            frames: frames,
            centerX: roi.center.x,
            centerY: roi.center.y,
            centerZ: roi.center.z,
            halfExtent: halfExtent,
            transform: matrixValues
        )
    }

    private func randomWalkerField(
        prepared: PreparedRandomWalkerData,
        sweepCount: Int,
        onAcceptedPass: (@Sendable (MetalStudyROIRefinementProgress) -> Bool)?
    ) -> RandomWalkerFieldResult? {
        let grid = prepared.grid
        guard let solver = MetalStudyROIGPUSolver.shared,
              let state = prepared.state(for: roi.id, solver: solver) else {
            return fail("The Metal refinement workspace could not be prepared.")
        }
        state.lock.lock()
        defer { state.lock.unlock() }

        // Re-sample the actual authored surface, including edits on top of a
        // voxel field. Matching old field bytes alone is not a valid warm start.
        state.solutionGeneration &+= 1
        let solutionGeneration = state.solutionGeneration
        guard let pins = boundaryPins(grid: grid) else {
            return fail("A manual landmark is outside the usable image volume.")
        }
        let source = initialProbabilities(grid: grid)
        guard solver.initializeProbabilities(source, in: state.workspace),
              solver.projectBoundaryPins(pins, in: state.workspace) else {
            return fail("The current surface could not be sampled while preserving its manual landmarks.")
        }
        func field(_ bytes: [UInt8]) -> MetalStudyROIVoxelField {
            MetalStudyROIVoxelField(dimensions: grid.dimensions, origin: MetalStudyROIPoint(grid.origin),
                                   spacingMM: grid.spacing, probabilities: Data(bytes))
        }
        let (reference, referenceCount) = solver.quantizedProbabilities(in: state.workspace)
        guard referenceCount >= 8, referenceCount < max(Int(Double(prepared.validVoxelCount) * 0.9), 9),
              manualLandmarksPreserved(in: field(reference)) else {
            return fail("The current surface cannot be represented on the refinement grid without changing a manual landmark. No adjustment was applied.")
        }
        let baselineValues = reference.map { Float($0) / 255 }
        let fairing = surfaceFairingData(reference: reference, grid: grid,
                                        bandWidthMM: max(1.0, grid.spacing))
        var fixedValues = fairing.fixed
        // Freeze the entire trilinear support, not just the point equation.
        // Neither diffusion, fairing, damping nor cleanup may move these bytes.
        for pin in pins {
            for index in pin.indices { fixedValues[index] = baselineValues[index] }
        }
        var acceptedBytes = reference
        var acceptedValues = baselineValues
        var insideCount = referenceCount
        guard var acceptedEnergy = solver.boundaryEnergy(reference, reference: reference,
                                                         dimensions: grid.dimensions, edgeBuffers: prepared.gpuEdgeBuffers) else {
            return fail("The boundary energy could not be evaluated.")
        }
        let maximumPasses = 6
        for _ in 0..<maximumPasses {
            guard solveRandomWalker(
                grid: grid, edgeBuffers: prepared.gpuEdgeBuffers, workspace: state.workspace,
                fixedValues: &fixedValues, initial: acceptedValues,
                priorWeight: 2.0, sweepCount: sweepCount
            ) else { return fail("The Metal probability solver did not complete successfully.") }
            guard solver.relaxSurface(
                dimensions: grid.dimensions, spacingMM: grid.spacing, fixedValues: fixedValues,
                adaptivity: fairing.adaptivity, desiredVolume: baselineValues.reduce(Float(0), +),
                edgeBuffers: prepared.gpuEdgeBuffers, workspace: state.workspace
            ) else { return fail("The conservative boundary smoothing step did not complete successfully.") }
            let proposal = solver.probabilities(in: state.workspace)
            var acceptedStep = false
            for backtrack in 0..<4 {
                let damping = Float(pow(0.5, Double(backtrack)))
                guard var bytes = Self.dampedBoundaryUpdate(
                    reference: baselineValues, current: acceptedValues, proposal: proposal,
                    fixedValues: fixedValues, damping: damping
                ), retainReferenceConnectedForeground(in: &bytes, reference: reference,
                                                      fallback: acceptedBytes, grid: grid) else { continue }
                let count = bytes.lazy.filter { $0 >= 128 }.count
                guard count >= 8,
                      count < max(Int(Double(prepared.validVoxelCount) * 0.9), 9),
                      (0.98...1.02).contains(Double(count) / Double(insideCount)),
                      (0.95...1.05).contains(Double(count) / Double(referenceCount)),
                      manualLandmarksPreserved(in: field(bytes)),
                      let energy = solver.boundaryEnergy(bytes, reference: reference,
                                                         dimensions: grid.dimensions, edgeBuffers: prepared.gpuEdgeBuffers),
                      energy < acceptedEnergy - max(1e-9, abs(acceptedEnergy) * 1e-8) else { continue }
                acceptedBytes = bytes
                acceptedValues = bytes.map { Float($0) / 255 }
                insideCount = count
                acceptedEnergy = energy
                acceptedIterationCount += 1
                acceptedStep = true
                break
            }
            if !acceptedStep { break }
            if let onAcceptedPass {
                let progress = MetalStudyROIRefinementProgress(
                    roiIdentifier: roi.id, acceptedPass: acceptedIterationCount,
                    maximumPasses: maximumPasses, voxelField: field(acceptedBytes),
                    volumeMM3: Double(insideCount) * grid.spacing * grid.spacing * grid.spacing
                )
                // UI delivery must not wait while holding the shared GPU
                // workspace lock. Another request can use it during this yield;
                // in that case this request must stop rather than restore over it.
                state.lock.unlock()
                let shouldContinue = onAcceptedPass(progress)
                state.lock.lock()
                guard shouldContinue, state.solutionGeneration == solutionGeneration else {
                    return fail("The refinement was cancelled because its ROI or viewer changed.")
                }
            }
        }
        guard solver.restoreProbabilities(Data(acceptedBytes), in: state.workspace) else {
            return fail("The accepted boundary could not be restored.")
        }
        return RandomWalkerFieldResult(
            field: field(acceptedBytes), insideVoxelCount: insideCount, referenceInsideVoxelCount: referenceCount
        )
    }

    /// Existing components, including manually reviewed satellite regions,
    /// are not discarded merely because they do not contain the ROI centre.
    private func retainReferenceConnectedForeground(
        in probabilities: inout [UInt8],
        reference: [UInt8],
        fallback: [UInt8],
        grid: RandomWalkerGrid
    ) -> Bool {
        guard probabilities.count == grid.voxelCount, reference.count == probabilities.count,
              fallback.count == probabilities.count else { return false }
        var connected = Array(repeating: false, count: probabilities.count)
        var queue: [Int] = []
        for index in probabilities.indices where reference[index] >= 128 && probabilities[index] >= 128 {
            queue.append(index)
            connected[index] = true
        }
        var cursor = 0
        while cursor < queue.count {
            let index = queue[cursor]
            cursor += 1
            let coordinate = grid.coordinate(for: index)
            for deltaZ in -1...1 {
                let z = coordinate.z + deltaZ
                guard z >= 0, z < grid.dimensions.z else { continue }
                for deltaY in -1...1 {
                    let y = coordinate.y + deltaY
                    guard y >= 0, y < grid.dimensions.y else { continue }
                    for deltaX in -1...1 {
                        guard deltaX != 0 || deltaY != 0 || deltaZ != 0 else { continue }
                        let x = coordinate.x + deltaX
                        guard x >= 0, x < grid.dimensions.x else { continue }
                        let neighbor = grid.index(x: x, y: y, z: z)
                        guard connected[neighbor] == false,
                              probabilities[neighbor] >= 128 else { continue }
                        connected[neighbor] = true
                        queue.append(neighbor)
                    }
                }
            }
        }
        for index in probabilities.indices where probabilities[index] >= 128 && connected[index] == false {
            // Do not turn a near-boundary background probability into hard zero.
            // Losing a previously accepted connection rejects this step instead.
            guard fallback[index] < 128 else { return false }
            probabilities[index] = fallback[index]
        }
        return true
    }

    /// Quantized trust-region update. Fixed samples include every manual pin's
    /// trilinear support; limits apply to free samples only.
    static func dampedBoundaryUpdate(
        reference: [Float],
        current: [Float],
        proposal: [Float],
        fixedValues: [Float],
        damping: Float
    ) -> [UInt8]? {
        let count = reference.count
        guard count > 0, current.count == count, proposal.count == count, fixedValues.count == count,
              damping.isFinite, damping > 0, damping <= 1 else { return nil }
        var bytes = Array(repeating: UInt8(0), count: count)
        for index in 0..<count {
            guard reference[index].isFinite, current[index].isFinite, proposal[index].isFinite else { return nil }
            let value: Float
            if fixedValues[index].isFinite {
                value = fixedValues[index]
            } else {
                let change = min(max(proposal[index] - current[index], -0.03), 0.03) * damping
                let lower = max(reference[index] - 0.12, 0)
                let upper = min(reference[index] + 0.12, 1)
                value = min(max(current[index] + change, lower), upper)
            }
            bytes[index] = UInt8(min(max((value * 255).rounded(), 0), 255))
        }
        return bytes
    }

    private func manualLandmarksPreserved(
        in field: MetalStudyROIVoxelField
    ) -> Bool {
        let manualBoundaryProbabilities = roi.anchors.indices.compactMap { index -> Double? in
            guard roi.anchorKind(at: index) == .manual else { return nil }
            return field.probability(at: roi.anchors[index].vector)
        }
        guard manualBoundaryProbabilities.count == roi.manualAnchorCount,
              manualBoundaryProbabilities.allSatisfy({ abs($0 - 0.5) <= 2.0 / 255.0 }) else { return false }
        return roi.anchors.indices.allSatisfy { index in
            guard roi.anchorKind(at: index) == .manual else { return true }
            let point = roi.anchors[index].vector
            guard let normal = field.outwardNormal(at: point),
                  let inside = field.probability(at: point - normal * (field.spacingMM * 0.25)),
                  let outside = field.probability(at: point + normal * (field.spacingMM * 0.25)) else { return false }
            return inside > 0.5 && outside < 0.5
        }
    }

    private func makeRandomWalkerGrid(
        volume: IntensityVolume,
        halfExtent: Double
    ) -> RandomWalkerGrid? {
        var spacing = min(max(volume.minimumVoxelSpacing, 0.55), 1.0)

        func gridDimension(for candidateSpacing: Double) -> Int {
            let halfVoxelCount = Int(ceil(halfExtent / candidateSpacing))
            return max(halfVoxelCount * 2 + 1, 5)
        }

        var dimension = gridDimension(for: spacing)
        let maximumVoxelCount = 420_000.0
        let initialVoxelCount = pow(Double(dimension), 3)
        if initialVoxelCount > maximumVoxelCount {
            spacing *= pow(initialVoxelCount / maximumVoxelCount, 1.0 / 3.0)
            dimension = gridDimension(for: spacing)
        }
        let dimensions = MetalStudyROIGridDimensions(
            x: dimension,
            y: dimension,
            z: dimension
        )
        let origin = roi.center.vector - SIMD3<Double>(repeating: Double(dimension - 1) * spacing * 0.5)
        var rawIntensities = Array(repeating: Float(0), count: dimensions.voxelCount)
        var valid = Array(repeating: false, count: dimensions.voxelCount)
        var validValues: [Float] = []
        validValues.reserveCapacity(dimensions.voxelCount)

        for z in 0..<dimension {
            for y in 0..<dimension {
                for x in 0..<dimension {
                    let index = (z * dimension + y) * dimension + x
                    let point = origin + SIMD3<Double>(Double(x), Double(y), Double(z)) * spacing
                    guard let value = sample(canonicalPoint: point, volume: volume),
                          value.isFinite else { continue }
                    let floatValue = Float(value)
                    rawIntensities[index] = floatValue
                    valid[index] = true
                    validValues.append(floatValue)
                }
            }
        }
        // Thin acquired slabs legitimately occupy much less than ten percent of
        // a cubic canonical crop. Absolute usable data and seed validation below
        // are the meaningful requirements; crop occupancy is not.
        guard validValues.count >= 64 else { return nil }
        validValues.sort()
        let lower = validValues[Int(Double(validValues.count - 1) * 0.02)]
        let upper = validValues[Int(Double(validValues.count - 1) * 0.98)]
        let range = max(upper - lower, 0.000_001)
        for index in rawIntensities.indices where valid[index] {
            rawIntensities[index] = min(max((rawIntensities[index] - lower) / range, 0), 1)
        }
        return RandomWalkerGrid(
            dimensions: dimensions,
            origin: origin,
            spacing: spacing,
            intensities: rawIntensities,
            valid: valid
        )
    }

    private func initialProbabilities(grid: RandomWalkerGrid) -> [Float] {
        var result = Array(repeating: Float(0), count: grid.voxelCount)
        let sampleSurface = roi.initialSurfaceSampler()
        let transitionWidthMM = max(grid.spacing * 4, 1.0)
        for index in result.indices where grid.valid[index] {
            let coordinate = grid.coordinate(for: index)
            let point = grid.point(x: coordinate.x, y: coordinate.y, z: coordinate.z)
            let signedValue = sampleSurface.map { $0(point) / transitionWidthMM } ?? roi.implicitValue(at: point)
            result[index] = Float(min(max(0.5 - signedValue, 0), 1))
        }
        return result
    }

    private func manualNeighborSpacing(at index: Int) -> Double {
        roi.anchors.indices.filter { $0 != index && roi.anchorKind(at: $0) == .manual }.map {
            simd_distance(roi.anchors[$0].vector, roi.anchors[index].vector)
        }.min() ?? .infinity
    }

    static func surfaceRelaxationWeight(
        anchorSeparationMM: Double, distanceMM: Double, gridSpacingMM: Double
    ) -> Float {
        let featureScale = max(4.0, 4 * gridSpacingMM)
        guard anchorSeparationMM.isFinite, anchorSeparationMM < featureScale else { return 1 }
        let nearWeight = min(max(pow(anchorSeparationMM / featureScale, 2), 0.03), 1)
        let radius = max(2 * gridSpacingMM, min(6, 3 * anchorSeparationMM))
        let t = min(max(distanceMM / radius, 0), 1)
        let blend = t * t * (3 - 2 * t)
        return Float(nearWeight + (1 - nearWeight) * blend)
    }

    private func boundaryPins(grid: RandomWalkerGrid) -> [MetalStudyROIGPUSolver.BoundaryPin]? {
        var pins: [MetalStudyROIGPUSolver.BoundaryPin] = []
        for index in roi.anchors.indices where roi.anchorKind(at: index) == .manual {
            let c = (roi.anchors[index].vector - grid.origin) / grid.spacing
            guard c.x.isFinite, c.y.isFinite, c.z.isFinite,
                  c.x >= 0, c.y >= 0, c.z >= 0,
                  c.x <= Double(grid.dimensions.x - 1),
                  c.y <= Double(grid.dimensions.y - 1),
                  c.z <= Double(grid.dimensions.z - 1) else { return nil }
            let lower = SIMD3<Int>(Int(floor(c.x)), Int(floor(c.y)), Int(floor(c.z)))
            let fraction = c - SIMD3<Double>(Double(lower.x), Double(lower.y), Double(lower.z))
            var indices: [Int] = []
            var weights: [Float] = []
            for z in 0...1 {
                for y in 0...1 {
                    for x in 0...1 {
                        let weight = (x == 0 ? 1 - fraction.x : fraction.x)
                            * (y == 0 ? 1 - fraction.y : fraction.y)
                            * (z == 0 ? 1 - fraction.z : fraction.z)
                        if weight <= 0.000_000_1 { continue }
                        let sample = grid.index(
                            x: min(lower.x + x, grid.dimensions.x - 1),
                            y: min(lower.y + y, grid.dimensions.y - 1),
                            z: min(lower.z + z, grid.dimensions.z - 1)
                        )
                        guard grid.valid[sample] else { return nil }
                        indices.append(sample)
                        weights.append(Float(weight))
                    }
                }
            }
            let total = weights.reduce(Float(0), +)
            guard total > 0 else { return nil }
            pins.append(.init(indices: indices, weights: weights.map { $0 / total }))
        }
        return pins
    }

    private func surfaceFairingData(
        reference: [UInt8],
        grid: RandomWalkerGrid,
        bandWidthMM: Double
    ) -> (fixed: [Float], adaptivity: [Float]) {
        var distance = Array(repeating: Int.max, count: grid.voxelCount)
        var queue: [Int] = []
        for index in reference.indices where grid.valid[index] {
            var boundary = false
            grid.forEachNeighbor(of: index) { neighbor in
                if (grid.valid[neighbor] && (reference[neighbor] >= 128) != (reference[index] >= 128))
                    || (!grid.valid[neighbor] && reference[index] >= 128) {
                    boundary = true
                }
            }
            if boundary { distance[index] = 0; queue.append(index) }
        }
        var cursor = 0
        let bandSteps = max(Int(ceil(bandWidthMM / grid.spacing)), 1)
        while cursor < queue.count {
            let index = queue[cursor]
            cursor += 1
            if distance[index] >= bandSteps { continue }
            grid.forEachNeighbor(of: index) { neighbor in
                if grid.valid[neighbor], (reference[neighbor] >= 128) == (reference[index] >= 128),
                   distance[neighbor] > distance[index] + 1 {
                    distance[neighbor] = distance[index] + 1
                    queue.append(neighbor)
                }
            }
        }
        let denseManualPoints = roi.anchors.indices.compactMap { index -> (SIMD3<Double>, Double)? in
            guard roi.anchorKind(at: index) == .manual else { return nil }
            let separation = manualNeighborSpacing(at: index)
            return separation < max(4.0, 4 * grid.spacing) ? (roi.anchors[index].vector, separation) : nil
        }
        var fixed = Array(repeating: Float.nan, count: grid.voxelCount)
        var adaptivity = Array(repeating: Float(1), count: grid.voxelCount)
        for index in reference.indices {
            guard grid.valid[index] else { fixed[index] = 0; continue }
            let c = grid.coordinate(for: index)
            if c.x == 0 || c.y == 0 || c.z == 0
                || c.x == grid.dimensions.x - 1 || c.y == grid.dimensions.y - 1
                || c.z == grid.dimensions.z - 1 {
                fixed[index] = 0
            } else if distance[index] >= bandSteps {
                fixed[index] = Float(reference[index]) / 255
            } else if !denseManualPoints.isEmpty {
                let point = grid.point(x: c.x, y: c.y, z: c.z)
                for (anchor, separation) in denseManualPoints {
                    adaptivity[index] = min(adaptivity[index], Self.surfaceRelaxationWeight(
                        anchorSeparationMM: separation, distanceMM: simd_distance(point, anchor),
                        gridSpacingMM: grid.spacing
                    ))
                }
            }
        }
        return (fixed, adaptivity)
    }

    private func randomWalkerEdges(grid: RandomWalkerGrid) -> RandomWalkerEdges {
        var differences: [Float] = []
        differences.reserveCapacity(min(grid.voxelCount * 3, 100_000))
        let sampleStride = max(grid.voxelCount / 30_000, 1)
        for index in stride(from: 0, to: grid.voxelCount, by: sampleStride) where grid.valid[index] {
            let coordinate = grid.coordinate(for: index)
            if coordinate.x + 1 < grid.dimensions.x {
                let neighbor = index + 1
                if grid.valid[neighbor] { differences.append(abs(grid.intensities[index] - grid.intensities[neighbor])) }
            }
            if coordinate.y + 1 < grid.dimensions.y {
                let neighbor = index + grid.dimensions.x
                if grid.valid[neighbor] { differences.append(abs(grid.intensities[index] - grid.intensities[neighbor])) }
            }
            if coordinate.z + 1 < grid.dimensions.z {
                let neighbor = index + grid.dimensions.x * grid.dimensions.y
                if grid.valid[neighbor] { differences.append(abs(grid.intensities[index] - grid.intensities[neighbor])) }
            }
        }
        differences.sort()
        let localContrast = differences.isEmpty
            ? Float(0.05)
            : differences[Int(Double(differences.count - 1) * 0.75)]
        let sigma = max(localContrast * 1.5, 0.025)
        let beta = 1 / (2 * sigma * sigma)

        func edgeWeight(_ first: Int, _ second: Int) -> Float {
            guard grid.valid[first], grid.valid[second] else { return 0 }
            let difference = grid.intensities[first] - grid.intensities[second]
            return 0.000_5 + exp(-beta * difference * difference)
        }

        var xEdges = Array(repeating: Float(0), count: grid.voxelCount)
        var yEdges = Array(repeating: Float(0), count: grid.voxelCount)
        var zEdges = Array(repeating: Float(0), count: grid.voxelCount)
        for z in 0..<grid.dimensions.z {
            for y in 0..<grid.dimensions.y {
                for x in 0..<grid.dimensions.x {
                    let index = grid.index(x: x, y: y, z: z)
                    if x + 1 < grid.dimensions.x { xEdges[index] = edgeWeight(index, index + 1) }
                    if y + 1 < grid.dimensions.y { yEdges[index] = edgeWeight(index, index + grid.dimensions.x) }
                    if z + 1 < grid.dimensions.z { zEdges[index] = edgeWeight(index, index + grid.dimensions.x * grid.dimensions.y) }
                }
            }
        }
        return RandomWalkerEdges(x: xEdges, y: yEdges, z: zEdges)
    }

    private func solveRandomWalker(
        grid: RandomWalkerGrid,
        edgeBuffers: MetalStudyROIGPUSolver.EdgeBuffers,
        workspace: MetalStudyROIGPUSolver.Workspace,
        fixedValues: inout [Float],
        initial: [Float],
        priorWeight: Float,
        sweepCount: Int
    ) -> Bool {
        MetalStudyROIGPUSolver.shared?.solve(
            dimensions: grid.dimensions,
            fixedValues: fixedValues,
            initialValues: initial,
            priorWeight: priorWeight,
            edgeBuffers: edgeBuffers,
            workspace: workspace,
            sweepCount: sweepCount
        ) ?? false
    }

    private func sample(
        canonicalPoint: SIMD3<Double>,
        volume: IntensityVolume
    ) -> Double? {
        let transformed = canonicalToSeriesWorld * SIMD4<Float>(
            Float(canonicalPoint.x),
            Float(canonicalPoint.y),
            Float(canonicalPoint.z),
            1
        )
        guard abs(transformed.w) > 0.000_001 else { return nil }
        return volume.value(
            at: SIMD3<Double>(
                Double(transformed.x / transformed.w),
                Double(transformed.y / transformed.w),
                Double(transformed.z / transformed.w)
            )
        )
    }

    func run(
        onAcceptedPass: (@Sendable (MetalStudyROIRefinementProgress) -> Bool)? = nil
    ) -> MetalStudyROIRefinementResult? {
        failureDetail = nil
        acceptedIterationCount = 0
        guard roi.anchorSurfaceFitIsValid else {
            return fail("The manual boundary/normal constraints could not be fitted reliably. The refinement was not applied.")
        }
        guard let prepared = preparedRandomWalkerData(),
              let fieldResult = randomWalkerField(
                prepared: prepared,
                sweepCount: 4,
                onAcceptedPass: onAcceptedPass
              ) else {
            if failureDetail == nil {
                failureDetail = "The refinement preparation or probability solve could not be completed."
            }
            return nil
        }
        let field = fieldResult.field
        let volumeRatio = Double(fieldResult.insideVoxelCount) / Double(fieldResult.referenceInsideVoxelCount)
        guard (0.95...1.05).contains(volumeRatio) else {
            return fail(String(
                format: "The result was rejected because its volume was %.0f%% of the starting ROI.",
                volumeRatio * 100
            ))
        }
        guard manualLandmarksPreserved(in: field) else {
            return fail("The result was rejected because it did not preserve every manual boundary landmark.")
        }
        if acceptedIterationCount == 0 {
            // The UI does not publish a no-change result. Keep current visual
            // handles and avoid creating an undo/autosave entry for a no-op.
            let currentAutomaticAnchors = roi.anchors.indices.compactMap { index -> SIMD3<Double>? in
                roi.anchorKind(at: index) == .automatic
                    ? roi.anchors[index].vector
                    : nil
            }
            return MetalStudyROIRefinementResult(
                roiIdentifier: roi.id,
                automaticAnchors: currentAutomaticAnchors,
                voxelField: field,
                volumeMM3: roi.volumeMM3,
                meanDisplacementMM: 0,
                maximumDisplacementMM: 0
            )
        }
        // Sample the complete solved isosurface. This remains stable for curved
        // vessels and concave structures that cannot be observed from one centre.
        let anchors = stableAutomaticBoundaryAnchors(for: field, targetCount: 96)
        guard anchors.count >= 24 else {
            return fail("The solved ROI did not provide a usable closed boundary.")
        }
        // Prepare the next edit's distance scale on this background queue, not
        // during its first mouse-drag update on the main thread.
        _ = MetalStudyROISurfaceMetricCache.shared.metric(for: field)
        return MetalStudyROIRefinementResult(
            roiIdentifier: roi.id,
            automaticAnchors: anchors,
            voxelField: field,
            volumeMM3: fieldResult.volumeMM3,
            meanDisplacementMM: 0,
            maximumDisplacementMM: 0
        )
    }

    private func stableAutomaticBoundaryAnchors(
        for field: MetalStudyROIVoxelField,
        targetCount: Int
    ) -> [SIMD3<Double>] {
        guard targetCount > 0 else { return [] }
        let preserved = roi.anchors.indices.compactMap { index -> SIMD3<Double>? in
            guard roi.anchorKind(at: index) == .automatic else { return nil }
            let point = roi.anchors[index].vector
            guard let probability = field.probability(at: point),
                  (0.47...0.53).contains(probability) else { return nil }
            return point
        }
        var result = Array(preserved.prefix(targetCount))
        let minimumSeparation = max(field.spacingMM * 0.75, 0.3)
        if result.count < targetCount {
            let candidates = field.uniformlySampledBoundaryPoints(targetCount: targetCount * 2)
            for point in candidates where result.count < targetCount {
                guard result.allSatisfy({ simd_distance($0, point) >= minimumSeparation }) else {
                    continue
                }
                result.append(point)
            }
        }
        return result
    }

}

struct MetalStudyROIContourSegment {
    let start: CGPoint
    let end: CGPoint
}

enum MetalStudyROIContourBuilder {
    static func segments(
        for roi: MetalStudyROI,
        slice: MetalMPRROISliceGeometry,
        maximumGridDimension: Int = 192
    ) -> [MetalStudyROIContourSegment] {
        guard slice.imageRect.width > 1, slice.imageRect.height > 1 else { return [] }
        let aspect = slice.imageRect.width / max(slice.imageRect.height, 1)
        let columns = max(24, aspect >= 1 ? maximumGridDimension : Int(CGFloat(maximumGridDimension) * aspect))
        let rows = max(24, aspect >= 1 ? Int(CGFloat(maximumGridDimension) / aspect) : maximumGridDimension)
        let manualPoints = roi.anchors.indices.compactMap { index -> CGPoint? in
            guard roi.anchorKind(at: index) == .manual else { return nil }
            return slice.screenPoint(for: roi.anchors[index].vector)
        }
        let horizontalCoordinates = samplingCoordinates(
            count: columns,
            anchors: manualPoints.map { Double(($0.x - slice.imageRect.minX) / slice.imageRect.width) },
            extentMM: simd_distance(slice.topLeftWorld, slice.topRightWorld),
            screenExtent: Double(slice.imageRect.width),
            fieldSpacingMM: roi.voxelField?.spacingMM
        )
        let verticalCoordinates = samplingCoordinates(
            count: rows,
            anchors: manualPoints.map { Double(($0.y - slice.imageRect.minY) / slice.imageRect.height) },
            extentMM: simd_distance(slice.topLeftWorld, slice.bottomLeftWorld),
            screenExtent: Double(slice.imageRect.height),
            fieldSpacingMM: roi.voxelField?.spacingMM
        )
        let columnCount = horizontalCoordinates.count
        var values = Array(repeating: 0.0, count: columnCount * verticalCoordinates.count)
        for (row, vertical) in verticalCoordinates.enumerated() {
            for (column, horizontal) in horizontalCoordinates.enumerated() {
                values[row * columnCount + column] = roi.implicitValue(
                    at: slice.worldPoint(horizontal: horizontal, vertical: vertical)
                )
            }
        }

        func screenPoint(horizontal: Double, vertical: Double) -> CGPoint {
            CGPoint(
                x: slice.imageRect.minX + CGFloat(horizontal) * slice.imageRect.width,
                y: slice.imageRect.minY + CGFloat(vertical) * slice.imageRect.height
            )
        }

        func interpolatedPoint(_ first: (Double, Double, Double), _ second: (Double, Double, Double)) -> CGPoint {
            var lower = first
            var upper = second
            // The displaced/trilinear field is not linear along a sampling
            // edge. Bracket its actual zero rather than interpolating a chord
            // across a narrow landmark correction.
            for _ in 0..<12 {
                if abs(lower.2) < 1e-7 { return screenPoint(horizontal: lower.0, vertical: lower.1) }
                if abs(upper.2) < 1e-7 { return screenPoint(horizontal: upper.0, vertical: upper.1) }
                let span = hypot((upper.0 - lower.0) * Double(slice.imageRect.width),
                                 (upper.1 - lower.1) * Double(slice.imageRect.height))
                if span <= 0.2 { break }
                let horizontal = (lower.0 + upper.0) * 0.5
                let vertical = (lower.1 + upper.1) * 0.5
                let value = roi.implicitValue(at: slice.worldPoint(horizontal: horizontal, vertical: vertical))
                if (value <= 0) == (lower.2 <= 0) {
                    lower = (horizontal, vertical, value)
                } else {
                    upper = (horizontal, vertical, value)
                }
            }
            let denominator = lower.2 - upper.2
            let fraction = abs(denominator) > 1e-12 ? lower.2 / denominator : 0.5
            return screenPoint(
                horizontal: lower.0 + (upper.0 - lower.0) * fraction,
                vertical: lower.1 + (upper.1 - lower.1) * fraction
            )
        }

        var result: [MetalStudyROIContourSegment] = []
        for row in 0..<(verticalCoordinates.count - 1) {
            for column in 0..<(horizontalCoordinates.count - 1) {
                let left = horizontalCoordinates[column]
                let right = horizontalCoordinates[column + 1]
                let top = verticalCoordinates[row]
                let bottom = verticalCoordinates[row + 1]
                let topLeft = (left, top, values[row * columnCount + column])
                let topRight = (right, top, values[row * columnCount + column + 1])
                let bottomRight = (right, bottom, values[(row + 1) * columnCount + column + 1])
                let bottomLeft = (left, bottom, values[(row + 1) * columnCount + column])
                var crossings: [CGPoint] = []
                if (topLeft.2 <= 0) != (topRight.2 <= 0) { crossings.append(interpolatedPoint(topLeft, topRight)) }
                if (topRight.2 <= 0) != (bottomRight.2 <= 0) { crossings.append(interpolatedPoint(topRight, bottomRight)) }
                if (bottomRight.2 <= 0) != (bottomLeft.2 <= 0) { crossings.append(interpolatedPoint(bottomRight, bottomLeft)) }
                if (bottomLeft.2 <= 0) != (topLeft.2 <= 0) { crossings.append(interpolatedPoint(bottomLeft, topLeft)) }
                if crossings.count == 2 {
                    result.append(MetalStudyROIContourSegment(start: crossings[0], end: crossings[1]))
                } else if crossings.count == 4 {
                    let centerValue = roi.implicitValue(at: slice.worldPoint(
                        horizontal: (left + right) * 0.5, vertical: (top + bottom) * 0.5
                    ))
                    let pairs = (centerValue <= 0) == (topLeft.2 <= 0)
                        ? [(0, 1), (2, 3)] : [(0, 3), (1, 2)]
                    for pair in pairs {
                        result.append(MetalStudyROIContourSegment(start: crossings[pair.0], end: crossings[pair.1]))
                    }
                }
            }
        }
        return result
    }

    private static func samplingCoordinates(
        count: Int,
        anchors: [Double],
        extentMM: Double,
        screenExtent: Double,
        fieldSpacingMM: Double?
    ) -> [Double] {
        var coordinates = (0...count).map { Double($0) / Double(count) }
        // A conforming, nonuniform grid includes the landmarks themselves and
        // subvoxel samples on both sides. Do not force any field value to zero:
        // nearby off-plane handles must not alter the actual slice contour.
        let step = min(1 / Double(count), 0.5 / max(screenExtent, 1),
                       (fieldSpacingMM ?? 0.5) * 0.25 / max(extentMM, 0.001))
        for anchor in anchors where anchor.isFinite && (0...1).contains(anchor) {
            for offset in -2...2 {
                coordinates.append(min(max(anchor + Double(offset) * step, 0), 1))
            }
        }
        coordinates.sort()
        var unique: [Double] = []
        for coordinate in coordinates {
            if let last = unique.last, coordinate - last <= 1e-12 { continue }
            unique.append(coordinate)
        }
        return unique
    }
}

private struct MetalStudyROIAuthoringEnvelope: Codable {
    static let schema = "org.horosproject.metal-study-roi.v1"

    let schema: String
    let roi: MetalStudyROI

    init(roi: MetalStudyROI) {
        schema = Self.schema
        self.roi = roi
    }
}

final class MetalStudyROIPersistence: @unchecked Sendable {
    private struct RestoredState {
        let rois: [MetalStudyROI]
        let paths: [UUID: String]
        let payloads: [UUID: String]
    }

    private struct PersistJob: @unchecked Sendable {
        let roi: MetalStudyROI
        let pixList: [DCMPix]
        let sourcePaths: [String]
        let sourceFrameNumbers: [Int]
        let existingPath: String?
        let authoringJSON: String
    }

    private(set) var restoredROIs: [MetalStudyROI]
    var errorHandler: ((String) -> Void)?
    private var study: MetalViewerStudy
    private let queue = DispatchQueue(label: "org.horosproject.horos.metal-roi-dicom-seg", qos: .utility)
    private var pathsByROIIdentifier: [UUID: String]
    private var persistedAuthoringJSONByROIIdentifier: [UUID: String]
    private var generation = 0
    private let generationLock = NSLock()

    private final class MaskAccumulator: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [Data]

        init(count: Int) {
            storage = Array(repeating: Data(), count: count)
        }

        func set(_ data: Data, at index: Int) {
            lock.lock()
            storage[index] = data
            lock.unlock()
        }

        func values() -> [Data] {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }

    init(study: MetalViewerStudy) {
        self.study = study
        let restoredState = Self.restoredState(from: study)
        restoredROIs = restoredState.rois
        pathsByROIIdentifier = restoredState.paths
        persistedAuthoringJSONByROIIdentifier = restoredState.payloads
    }

    func updateStudy(_ study: MetalViewerStudy) -> [MetalStudyROI] {
        self.study = study
        let restoredState = Self.restoredState(from: study)
        restoredROIs = restoredState.rois
        pathsByROIIdentifier.merge(restoredState.paths) { _, refreshed in refreshed }
        persistedAuthoringJSONByROIIdentifier.merge(restoredState.payloads) { _, refreshed in refreshed }
        return restoredROIs
    }

    private static func restoredState(from study: MetalViewerStudy) -> RestoredState {
        var restored: [MetalStudyROI] = []
        var paths: [UUID: String] = [:]
        var payloads: [UUID: String] = [:]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for series in study.series {
            guard let path = series.firstSourcePath(),
                  let reader = try? SwiftDICOMReader.cached(contentsOfFile: path) else { continue }
            let isSegmentation = series.modality.caseInsensitiveCompare("SEG") == .orderedSame
                || reader.stringValue(forTag: "0008,0016") == "1.2.840.10008.5.1.4.1.1.66.4"
            guard isSegmentation else { continue }

            if let json = reader.stringValue(forTag: "7777,1001"),
               let data = Data(base64Encoded: json),
               let envelope = try? decoder.decode(MetalStudyROIAuthoringEnvelope.self, from: data),
               envelope.schema == MetalStudyROIAuthoringEnvelope.schema {
                restored.removeAll { $0.id == envelope.roi.id }
                restored.append(envelope.roi)
                paths[envelope.roi.id] = path
                payloads[envelope.roi.id] = json
                continue
            }

            // A standard SEG is useful even without Horos' optional private
            // authoring state. Reconstruct its masks into the same canonical
            // voxel field used by the manual Metal ROI tools.
            guard let segmentation = try? reader.segmentation() else { continue }
            let decodedROIs = externalROIs(
                from: segmentation,
                sourcePath: path,
                study: study
            )
            for roi in decodedROIs {
                restored.removeAll { $0.id == roi.id }
                restored.append(roi)
                paths[roi.id] = path
                if let json = encodedAuthoringJSON(for: roi) {
                    // Treat the imported state as already persisted. It is only
                    // rewritten if the user actually edits it.
                    payloads[roi.id] = json
                }
            }
        }
        return RestoredState(
            rois: restored.sorted { $0.modifiedAt > $1.modifiedAt },
            paths: paths,
            payloads: payloads
        )
    }

    private static func externalROIs(
        from segmentation: SwiftDICOMSegmentation,
        sourcePath: String,
        study: MetalViewerStudy
    ) -> [MetalStudyROI] {
        let sourceSeries = bestSourceSeries(for: segmentation, in: study)
        let sourceSeriesIdentifier = sourceSeries?.identifier
            ?? study.series.first(where: { $0.isDICOMSegmentation == false })?.identifier
            ?? study.initialSeriesIdentifier
        let studyInstanceUID = sourceSeries?.studyIdentifier
            ?? study.series.first?.studyIdentifier
            ?? ""
        let frameOfReferenceUID = segmentation.frameOfReferenceUID.isEmpty
            ? sourceSeries?.frameOfReferenceUID ?? ""
            : segmentation.frameOfReferenceUID
        let fileAttributes = try? FileManager.default.attributesOfItem(atPath: sourcePath)
        let modificationDate = fileAttributes?[.modificationDate] as? Date ?? .distantPast

        return segmentation.segments.compactMap { definition -> MetalStudyROI? in
            let segmentFrames = segmentation.frames.filter {
                $0.segmentNumber == definition.number && $0.maskData.contains(where: { $0 != 0 })
            }
            guard segmentFrames.isEmpty == false else { return nil }
            let slices = segmentFrames.compactMap { frame -> MetalLegacyBrushMaskSlice? in
                guard let geometry = MetalViewerSliceGeometry(
                    attributes: frame.geometry,
                    width: segmentation.columns,
                    height: segmentation.rows
                ) else { return nil }
                return MetalLegacyBrushMaskSlice(
                    geometry: geometry,
                    maskWidth: segmentation.columns,
                    maskHeight: segmentation.rows,
                    originX: 0,
                    originY: 0,
                    maskData: verticallyReversedMask(
                        frame.maskData,
                        rows: segmentation.rows,
                        columns: segmentation.columns
                    )
                )
            }
            let color = displayColor(
                dicomCIELab: definition.recommendedDisplayCIELab,
                segmentNumber: definition.number
            )
            guard let reconstructed = MetalLegacyBrushSegmentationRequest(
                name: definition.label,
                colorRed: Double(color.redComponent),
                colorGreen: Double(color.greenComponent),
                colorBlue: Double(color.blueComponent),
                slices: slices
            ).run() else { return nil }

            let trackingUID = definition.trackingUID
                ?? deterministicDICOMUID(seed: "\(segmentation.sopInstanceUID)|\(definition.number)")
            var roi = MetalStudyROI(
                id: deterministicUUID(seed: "\(segmentation.sopInstanceUID)|\(definition.number)"),
                trackingUID: trackingUID,
                name: definition.label,
                studyInstanceUID: studyInstanceUID,
                frameOfReferenceUID: frameOfReferenceUID,
                sourceSeriesIdentifier: sourceSeriesIdentifier,
                color: color,
                center: reconstructed.center,
                radiusMM: reconstructed.radiusMM
            )
            roi.applyImageRefinement(
                automaticPoints: [],
                voxelField: reconstructed.voxelField,
                measuredVolumeMM3: reconstructed.voxelField.volumeMM3
            )
            roi.modifiedAt = modificationDate
            return roi
        }
    }

    private static func bestSourceSeries(
        for segmentation: SwiftDICOMSegmentation,
        in study: MetalViewerStudy
    ) -> MetalViewerSeries? {
        let referencedSOPInstanceUIDs = Set(segmentation.frames.compactMap(\.referencedSOPInstanceUID))
        let candidates = study.series.filter { $0.isDICOMSegmentation == false }
        if referencedSOPInstanceUIDs.isEmpty == false {
            let scored = candidates.map { series -> (MetalViewerSeries, Int) in
                let seriesSOPInstanceUIDs = Set(series.loadedPixList().compactMap { pix -> String? in
                    guard let path = pix.srcFile,
                          let reader = try? SwiftDICOMReader.cached(contentsOfFile: path) else { return nil }
                    return reader.stringValue(forTag: "0008,0018")
                })
                return (series, referencedSOPInstanceUIDs.intersection(seriesSOPInstanceUIDs).count)
            }
            if let match = scored.max(by: { $0.1 < $1.1 }), match.1 > 0 {
                return match.0
            }
        }
        if segmentation.frameOfReferenceUID.isEmpty == false,
           let match = candidates.first(where: {
               $0.frameOfReferenceUID == segmentation.frameOfReferenceUID
           }) {
            return match
        }
        return candidates.first
    }

    private static func verticallyReversedMask(_ mask: Data, rows: Int, columns: Int) -> Data {
        guard rows > 0, columns > 0, mask.count >= rows * columns else { return mask }
        let source = [UInt8](mask)
        var result = [UInt8](repeating: 0, count: rows * columns)
        for sourceRow in 0..<rows {
            let destinationRow = rows - sourceRow - 1
            result.replaceSubrange(
                destinationRow * columns..<(destinationRow + 1) * columns,
                with: source[sourceRow * columns..<(sourceRow + 1) * columns]
            )
        }
        return Data(result)
    }

    private static func encodedAuthoringJSON(for roi: MetalStudyROI) -> String? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(MetalStudyROIAuthoringEnvelope(roi: roi)))?.base64EncodedString()
    }

    private static func deterministicUUID(seed: String) -> UUID {
        let hexadecimal = SHA256.hash(data: Data(seed.utf8)).prefix(16)
            .map { String(format: "%02x", $0) }
            .joined()
        let uuidString = "\(hexadecimal.prefix(8))-\(hexadecimal.dropFirst(8).prefix(4))-\(hexadecimal.dropFirst(12).prefix(4))-\(hexadecimal.dropFirst(16).prefix(4))-\(hexadecimal.dropFirst(20).prefix(12))"
        return UUID(uuidString: uuidString) ?? UUID()
    }

    private static func deterministicDICOMUID(seed: String) -> String {
        var decimalDigits = [0]
        for byte in SHA256.hash(data: Data(seed.utf8)).prefix(16) {
            var carry = Int(byte)
            for index in decimalDigits.indices {
                let value = decimalDigits[index] * 256 + carry
                decimalDigits[index] = value % 10
                carry = value / 10
            }
            while carry > 0 {
                decimalDigits.append(carry % 10)
                carry /= 10
            }
        }
        return "2.25." + decimalDigits.reversed().map(String.init).joined()
    }

    private static func displayColor(dicomCIELab values: [Double], segmentNumber: Int) -> NSColor {
        guard values.count >= 3 else {
            let defaults: [NSColor] = [.systemYellow, .systemGreen, .systemCyan, .systemOrange, .systemPink]
            return defaults[(max(segmentNumber, 1) - 1) % defaults.count].usingColorSpace(.deviceRGB)
                ?? .systemYellow
        }

        let lightness = values[0] * 100 / 65_535
        let a = values[1] * 255 / 65_535 - 128
        let b = values[2] * 255 / 65_535 - 128
        let fy = (lightness + 16) / 116
        let fx = fy + a / 500
        let fz = fy - b / 200
        let epsilon = 216.0 / 24_389.0
        let kappa = 24_389.0 / 27.0
        func inverseLab(_ value: Double) -> Double {
            let cube = value * value * value
            return cube > epsilon ? cube : (116 * value - 16) / kappa
        }
        let x = 0.95047 * inverseLab(fx)
        let y = inverseLab(fy)
        let z = 1.08883 * inverseLab(fz)
        func gamma(_ value: Double) -> Double {
            let linear = max(value, 0)
            return linear <= 0.003_130_8
                ? 12.92 * linear
                : 1.055 * pow(linear, 1 / 2.4) - 0.055
        }
        let red = min(max(gamma(3.240_454_2 * x - 1.537_138_5 * y - 0.498_531_4 * z), 0), 1)
        let green = min(max(gamma(-0.969_266 * x + 1.876_010_8 * y + 0.041_556 * z), 0), 1)
        let blue = min(max(gamma(0.055_643_4 * x - 0.204_025_9 * y + 1.057_225_2 * z), 0), 1)
        return NSColor(deviceRed: red, green: green, blue: blue, alpha: 1)
    }

    func persist(_ rois: [MetalStudyROI]) {
        generationLock.lock()
        generation &+= 1
        let requestedGeneration = generation
        generationLock.unlock()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        let liveIdentifiers = Set(rois.map(\.id))
        let staleIdentifiers = pathsByROIIdentifier.keys.filter { liveIdentifiers.contains($0) == false }
        if staleIdentifiers.isEmpty == false,
           let sourcePixList = study.series.first(where: { $0.isDICOMSegmentation == false })?.loadedPixList() {
            for identifier in staleIdentifiers {
                guard let path = pathsByROIIdentifier[identifier] else { continue }
                if let error = MetalStudyROISegBridge.deleteSegmentation(atPath: path, pixList: sourcePixList) {
                    NSLog("MetalStudyROIPersistence could not delete DICOM SEG: %@", error)
                    errorHandler?(error)
                } else {
                    pathsByROIIdentifier.removeValue(forKey: identifier)
                    persistedAuthoringJSONByROIIdentifier.removeValue(forKey: identifier)
                }
            }
        }

        let jobs: [PersistJob] = rois.compactMap { roi in
            guard let sourceSeries = study.series.first(where: {
                $0.isDICOMSegmentation == false
                    && $0.identifier == roi.sourceSeriesIdentifier
            })
                    ?? study.series.first(where: {
                        $0.isDICOMSegmentation == false
                            && $0.frameOfReferenceUID == roi.frameOfReferenceUID
                    }),
                  sourceSeries.modality.caseInsensitiveCompare("SEG") != .orderedSame else { return nil }
            let pixList = sourceSeries.loadedPixList()
            let sourcePaths = pixList.compactMap(\.srcFile)
            let sourceFrameNumbers = pixList.map { max(Int($0.frameNo), 0) }
            guard pixList.isEmpty == false,
                  sourcePaths.count == pixList.count,
                  let data = try? encoder.encode(MetalStudyROIAuthoringEnvelope(roi: roi)) else { return nil }
            let json = data.base64EncodedString()
            let existingPath = pathsByROIIdentifier[roi.id]
            if existingPath != nil,
               persistedAuthoringJSONByROIIdentifier[roi.id] == json {
                return nil
            }
            return PersistJob(
                roi: roi,
                pixList: pixList,
                sourcePaths: sourcePaths,
                sourceFrameNumbers: sourceFrameNumbers,
                existingPath: existingPath,
                authoringJSON: json
            )
        }

        queue.async { [self] in
            for job in jobs {
                guard self.isCurrentGeneration(requestedGeneration),
                      let encoded = self.makeMasks(for: job, generation: requestedGeneration) else { return }
                DispatchQueue.main.sync {
                    guard self.isCurrentGeneration(requestedGeneration) else { return }
                    let result = MetalStudyROISegBridge.writeSegmentation(
                        label: job.roi.name,
                        trackingUID: job.roi.trackingUID,
                        authoringJSON: job.authoringJSON,
                        colorRed: job.roi.colorRed,
                        colorGreen: job.roi.colorGreen,
                        colorBlue: job.roi.colorBlue,
                        sourceImagePaths: job.sourcePaths,
                        frameMasks: encoded.masks,
                        rows: UInt(encoded.rows),
                        columns: UInt(encoded.columns),
                        pixList: job.pixList,
                        existingPath: job.existingPath
                    )
                    if let path = result["path"], result["error"] == nil {
                        SwiftDICOMReader.invalidateCache(forPath: path)
                        self.pathsByROIIdentifier[job.roi.id] = path
                        self.persistedAuthoringJSONByROIIdentifier[job.roi.id] = job.authoringJSON
                    } else if let error = result["error"] {
                        NSLog("MetalStudyROIPersistence could not autosave DICOM SEG: %@", error)
                        self.errorHandler?(error)
                    }
                }
            }
        }
    }

    private func isCurrentGeneration(_ candidate: Int) -> Bool {
        generationLock.lock()
        defer { generationLock.unlock() }
        return generation == candidate
    }

    private func makeMasks(
        for job: PersistJob,
        generation requestedGeneration: Int
    ) -> (masks: [Data], rows: Int, columns: Int)? {
        guard let firstPath = job.sourcePaths.first,
              let firstReader = try? SwiftDICOMReader.cached(contentsOfFile: firstPath),
              let rows = firstReader.integerValue(forTag: "0028,0010"),
              let columns = firstReader.integerValue(forTag: "0028,0011"),
              rows > 0, columns > 0 else { return nil }

        let boundingRadius = job.roi.conservativeBoundingRadiusMM
        let boundingRadiusSquared = boundingRadius * boundingRadius
        let maskAccumulator = MaskAccumulator(count: job.sourcePaths.count)
        DispatchQueue.concurrentPerform(iterations: job.sourcePaths.count) { frameIndex in
            guard self.isCurrentGeneration(requestedGeneration),
                  let reader = try? SwiftDICOMReader.cached(contentsOfFile: job.sourcePaths[frameIndex]),
                  reader.integerValue(forTag: "0028,0010") == rows,
                  reader.integerValue(forTag: "0028,0011") == columns,
                  let geometry = reader.frameGeometryAttributes(at: job.sourceFrameNumbers[frameIndex]) else {
                return
            }
            var bytes = Array(repeating: UInt8(0), count: rows * columns)
            for rowIndex in 0..<rows {
                if rowIndex.isMultiple(of: 32), self.isCurrentGeneration(requestedGeneration) == false {
                    return
                }
                let rowOrigin = geometry.origin + geometry.column * (Double(rowIndex) * geometry.spacingY)
                for columnIndex in 0..<columns {
                    let world = rowOrigin + geometry.row * (Double(columnIndex) * geometry.spacingX)
                    let delta = world - job.roi.center.vector
                    guard simd_length_squared(delta) <= boundingRadiusSquared else { continue }
                    if job.roi.implicitValue(at: world) <= 0 {
                        bytes[rowIndex * columns + columnIndex] = 1
                    }
                }
            }
            let data = Data(bytes)
            maskAccumulator.set(data, at: frameIndex)
        }
        let masks = maskAccumulator.values()
        guard masks.allSatisfy({ $0.count == rows * columns }) else { return nil }
        return (masks, rows, columns)
    }
}
