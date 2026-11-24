// Reference formula predating parallel scoring. Keep its operation order independent
// of the production implementation so changes in ranking cannot pass unnoticed.
func referenceNMI(_ histogram: [UInt32], bins: Int) -> Double? {
    var smoothed = [Double](repeating: 0, count: bins * bins)
    let kernel = [1.0, 2.0, 1.0, 2.0, 4.0, 2.0, 1.0, 2.0, 1.0]
    for y in 0..<bins {
        for x in 0..<bins {
            var sum: Double = 0
            var weights: Double = 0
            var k = 0
            for dy in -1...1 {
                for dx in -1...1 {
                    let ny = y + dy
                    let nx = x + dx
                    let weight = kernel[k]
                    k += 1
                    if ny < 0 || ny >= bins || nx < 0 || nx >= bins { continue }
                    sum += Double(histogram[ny * bins + nx]) * weight
                    weights += weight
                }
            }
            smoothed[y * bins + x] = sum / max(weights, 1)
        }
    }
    let total = smoothed.reduce(0, +)
    guard total > 0 else { return nil }
    var xMarginal = [Double](repeating: 0, count: bins)
    var yMarginal = [Double](repeating: 0, count: bins)
    var joint: Double = 0
    for y in 0..<bins {
        for x in 0..<bins {
            let count = smoothed[y * bins + x]
            if count <= 0 { continue }
            let p = count / total
            xMarginal[x] += p
            yMarginal[y] += p
            joint -= p * log(p)
        }
    }
    guard joint > 0 else { return nil }
    var hx: Double = 0
    var hy: Double = 0
    for p in xMarginal where p > 0 { hx -= p * log(p) }
    for p in yMarginal where p > 0 { hy -= p * log(p) }
    return (hx + hy) / joint
}

var randomState: UInt64 = 1
func randomCount() -> UInt32 {
    randomState = randomState &* 6364136223846793005 &+ 1442695040888963407
    return UInt32(truncatingIfNeeded: randomState >> 32)
}

var checked = 0
for bins in [1, 2, 7, 64] {
    let scorers = [1, 2, 8].map { RegistrationHistogramScorer(bins: bins, maximumWorkerCount: $0) }
    for round in 0..<3 {
        for count in [0, 1, 2, 3, 4, 5, 9, 27] {
            var histograms = [[UInt32]]()
            for index in 0..<count {
                var histogram = [UInt32](repeating: 0, count: bins * bins)
                switch (index + round) % 6 {
                case 0: break
                case 1: histogram[0] = UInt32.max
                case 2: histogram[histogram.count - 1] = 31
                case 3:
                    for x in 0..<bins { histogram[x * bins + x] = UInt32(x + 1) }
                case 4:
                    for i in histogram.indices { histogram[i] = randomCount() % 1000 }
                default:
                    for i in histogram.indices { histogram[i] = randomCount() }
                }
                histograms.append(histogram)
            }
            let expected = histograms.map { referenceNMI($0, bins: bins)?.bitPattern }
            let flat = histograms.flatMap { $0 }
            for scorer in scorers {
                // The zero-count case never dereferences this placeholder.
                let input = flat.isEmpty ? [UInt32(0)] : flat
                input.withUnsafeBufferPointer { buffer in
                    let scores = scorer.scores(histogram: buffer.baseAddress!, count: count)
                    precondition(scores.count == count)
                    for index in 0..<count {
                        precondition(scores[index].similarity?.bitPattern == expected[index],
                                     "NMI changed: bins=\(bins) candidate=\(index) round=\(round)")
                        precondition(scores[index].overlapCount == histograms[index].reduce(0) { $0 + Int($1) })
                        checked += 1
                    }
                }
            }
        }
    }
}
print("Verified \(checked) bit-identical histogram scores, including scratch reuse and parallel ordering")
