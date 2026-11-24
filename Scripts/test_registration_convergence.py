"""Run actual search/control flow with synthetic objectives; no app or GPU build."""

from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
import unittest

from test_metal4_scout import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources/MetalViewer"
SOURCE = (SOURCES / "MetalViewerRenderer.swift").read_text()
TRACE = (SOURCES / "MetalPerformanceTrace.swift").read_text()
SIMPLEX = declaration("private func optimizeLevelWithNelderMead(", SOURCE)
OUTER = declaration("private func optimizeOverlayTransform(", SOURCE)


def harness():
    code = "import Foundation\nimport QuartzCore\nimport simd\n"
    for marker in ("private enum RegistrationSamplingMode", "private enum RegistrationSearchMode",
                   "private struct RigidTransformState", "private struct ParameterVector",
                   "private enum BlockMatchingMetric", "private struct RegistrationSupportMetricPair",
                   "private struct RegistrationBlockMatchingPair", "private struct RegistrationSupportMetricContext",
                   "private func registrationCanSkipRepeatedPolish("):
        code += declaration(marker, SOURCE) + "\n"
    trace_header = declaration("static func registrationStage(", TRACE).split("{", 1)[0]
    code += """
private enum MetalPerformanceTrace {
    static func begin() -> CFTimeInterval? { nil }
""" + trace_header + "{}\n}\n" + """
private struct VolumeLevel {}
private struct MetalViewerWindowLevel { let level: Float; let width: Float }
private struct DCMPix {}
private final class RegistrationJob {
    var isCancelled = false
    let generation: UInt = 0
}
private final class SearchHarness {
    var baseIsThinSlab = true
    var overlayIsThinSlab = true
    var ct = false
    var pixList: [DCMPix] = []
    var overlayPixList: [DCMPix] = []
    var overlayInformativeCenterWorld = SIMD3<Float>(repeating: 0)
    var samplingStride = SIMD3<Int>(repeating: 1)
    var messages: [String] = []
    var evaluationCount = 0
    var objective: (RigidTransformState, Int) -> Float = { _, _ in -1 }
    func metricValues(for states: [RigidTransformState], level: (VolumeLevel, VolumeLevel),
                      levelIndex: Int, totalLevels: Int, useBoneOnly: Bool,
                      samplingStride: SIMD3<Int>, job: RegistrationJob) -> [Float] {
        evaluationCount += states.count
        return states.map { objective($0, levelIndex) }
    }
    func isCTToCTRegistration() -> Bool { ct }
    func isCTRegistrationVolume(_ pix: [DCMPix]) -> Bool { ct }
    func isCrossPlaneThinSlabRegistration() -> Bool { false }
    func usesContrastInvariantMRSlabMatching() -> Bool { false }
    func dicomInitialGuess() -> RigidTransformState {
        RigidTransformState(translationWorld: .zero, rotationRadians: .zero)
    }
"""
    stubs = {
        "registrationSamplingStride": "return samplingStride",
        "shouldUseBoneOnlyMetric": "return false",
        "registrationSupportMetricContext": "return RegistrationSupportMetricContext(primaryWeight: 1, pairs: [])",
        "registrationSupportBlockMatchingPairs": "return []",
        "registrationSupportMetricValues": "return []",
        "rotationAdjustedState": "return RigidTransformState(translationWorld: state.translationWorld, rotationRadians: state.rotationRadians + deltaRotation)",
        "publishRegistrationUpdate": "if let message { messages.append(message) }",
    }
    for name, body in stubs.items():
        header = declaration(f"private func {name}(", SOURCE).split("{", 1)[0]
        code += header + "{" + body + "}\n"
    for suffix in ("level: (VolumeLevel, VolumeLevel)", "fixedLevel: VolumeLevel"):
        method = declaration("private func blockMatchingInitialGuess(\n"
                             "        startingAt initialState: RigidTransformState,\n        " + suffix, SOURCE)
        code += method.split("{", 1)[0] + "{ nil }\n"
    for name in ("metricValue", "parameters", "state", "coarseSeedSearch", "coarseRotationSeeds",
                 "optimizeLevelWithNelderMead", "smoothDescentRefinement", "batchedDescentRefinement",
                 "optimizeOverlayTransform"):
        code += declaration(f"private func {name}(", SOURCE) + "\n"
    # Evaluate every requested candidate to model the pre-cache search, retaining
    # the actual simplex decisions and stopping rules for an independent comparison.
    uncached = SIMPLEX.replace("func optimizeLevelWithNelderMead(", "func uncachedSimplex(")
    uncached = uncached.replace(
        "let missing = uniqueParameters.indices.filter { metricCache[keys[$0]] == nil }",
        "let missing = Array(uniqueParameters.indices)",
    )
    code += uncached + "\n}\n"
    return code.replace("private ", "fileprivate ")


FIXTURE = r"""
let origin = RigidTransformState(translationWorld: .zero, rotationRadians: .zero)
let job = RegistrationJob()
let level = (VolumeLevel(), VolumeLevel())
func same(_ a: RigidTransformState, _ b: RigidTransformState) -> Bool {
    a.translationWorld == b.translationWorld && a.rotationRadians == b.rotationRadians
}
let objectives: [(RigidTransformState, Int) -> Float] = [
    { _, _ in -1 },
    { s, _ in simd_length_squared(s.translationWorld - SIMD3<Float>(3, -2, 0.5))
        + 50 * simd_length_squared(s.rotationRadians - SIMD3<Float>(0.01, -0.02, 0.03)) },
    { s, i in simd_length_squared(s.translationWorld - SIMD3<Float>(repeating: Float(i + 1))) },
    { s, _ in s.translationWorld.x > 1 ? Float.greatestFiniteMagnitude : abs(s.translationWorld.x - 0.75) }
]
var comparisons = 0
var savedEvaluations = 0
for objective in objectives {
    for rotations in [false, true] {
        for speculative in [false, true] {
            for iterations in [0, 1, 30] {
                let cached = SearchHarness()
                let reference = SearchHarness()
                cached.objective = objective
                reference.objective = objective
                let a = cached.optimizeLevelWithNelderMead(
                    startingAt: origin, level: level, levelIndex: 2, totalLevels: 4, useBoneOnly: false,
                    translationMM: 1, rotationRadians: 0.1, allowsRotation: rotations, maxIterations: iterations,
                    job: job, stepIndex: 0, totalSteps: 1, samplingStride: SIMD3<Int>(repeating: 1),
                    speculativelyBatchCandidates: speculative)
                let b = reference.uncachedSimplex(
                    startingAt: origin, level: level, levelIndex: 2, totalLevels: 4, useBoneOnly: false,
                    translationMM: 1, rotationRadians: 0.1, allowsRotation: rotations, maxIterations: iterations,
                    job: job, stepIndex: 0, totalSteps: 1, samplingStride: SIMD3<Int>(repeating: 1),
                    speculativelyBatchCandidates: speculative)
                precondition(same(a.state, b.state) && a.metric.bitPattern == b.metric.bitPattern)
                precondition(a.converged == b.converged)
                precondition(cached.evaluationCount <= reference.evaluationCount)
                savedEvaluations += reference.evaluationCount - cached.evaluationCount
                if iterations == 0 { precondition(!a.converged) }
                comparisons += 1
            }
        }
    }
}
precondition(savedEvaluations > 0)
// Dense verification must still follow every coarse level. Sparse convergence
// cannot suppress dense continuation, even when every score happens to be equal.
for sparse in [false, true] {
    let search = SearchHarness()
    search.samplingStride = SIMD3<Int>(repeating: sparse ? 2 : 1)
    let result = search.optimizeOverlayTransform(startingAt: [origin], supplementalInitialGuesses: [],
        job: job, levelPairs: Array(repeating: level, count: 4),
        samplingMode: sparse ? .fast : .reference, searchMode: .full)
    precondition(same(result.state, origin) && result.metric == -1)
    for i in 1...4 { precondition(search.messages.contains { $0.contains("L\(i)/4") }) }
    precondition(search.messages.contains("Registering 3D final polish") == sparse)
}
let descended = (state: origin, metric: Float(-1), converged: true)
precondition(registrationCanSkipRepeatedPolish(simplexConverged: true, descent: descended,
    startingAt: origin, startingMetric: -1, samplingStride: SIMD3<Int>(repeating: 1)))
for simplexConverged in [false, true] {
    for descentConverged in [false, true] {
        for stride in [1, 2] {
            let allowed = registrationCanSkipRepeatedPolish(simplexConverged: simplexConverged,
                descent: (origin, -1, descentConverged), startingAt: origin, startingMetric: -1,
                samplingStride: SIMD3<Int>(repeating: stride))
            precondition(allowed == (simplexConverged && descentConverged && stride == 1))
        }
    }
}
var moved = origin
moved.translationWorld.x = 0.00001
precondition(!registrationCanSkipRepeatedPolish(simplexConverged: true,
    descent: (moved, -1, true), startingAt: origin, startingMetric: -1,
    samplingStride: SIMD3<Int>(repeating: 1)))
precondition(!registrationCanSkipRepeatedPolish(simplexConverged: true,
    descent: (origin, -1.00001, true), startingAt: origin, startingMetric: -1,
    samplingStride: SIMD3<Int>(repeating: 1)))
for invalid in [Float.nan, Float.infinity, Float.greatestFiniteMagnitude] {
    precondition(!registrationCanSkipRepeatedPolish(simplexConverged: true,
        descent: (origin, invalid, true), startingAt: origin, startingMetric: invalid,
        samplingStride: SIMD3<Int>(repeating: 1)))
}
job.isCancelled = true
let cancelled = SearchHarness().optimizeLevelWithNelderMead(
    startingAt: origin, level: level, levelIndex: 0, totalLevels: 4, useBoneOnly: false,
    translationMM: 1, rotationRadians: 0.1, allowsRotation: true, maxIterations: 30,
    job: job, stepIndex: 0, totalSteps: 1, samplingStride: SIMD3<Int>(repeating: 1),
    speculativelyBatchCandidates: true)
precondition(!cancelled.converged)
print("Verified \(comparisons) cached/reference searches and dense continuation safeguards")
"""


class RegistrationConvergenceTests(unittest.TestCase):
    @unittest.skipUnless(platform.system() == "Darwin" and shutil.which("xcrun"), "Requires Swift interpreter")
    def test_actual_searches_and_full_resolution_control_flow(self):
        with tempfile.TemporaryDirectory(prefix="horos-registration-convergence-") as directory:
            path = Path(directory) / "Check.swift"
            path.write_text(harness() + "\nprivate func runTests() {\n" + FIXTURE + "\n}\nrunTests()\n")
            result = subprocess.run([
                "xcrun", "swift", "-swift-version", "5", "-warnings-as-errors",
                "-module-cache-path", "/tmp/horos-swift-check-cache", str(path),
            ], capture_output=True, text=True, timeout=90)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Verified 48 cached/reference searches", result.stdout)

    def test_cache_is_scoped_to_one_search_stage_and_exact_parameters(self):
        self.assertIn("var metricCache: [[UInt32]: Float] = [:]", SIMPLEX)
        self.assertIn(r"uniqueParameters.map { $0.values.map(\.bitPattern) }", SIMPLEX)
        self.assertIn("return metrics(for: [parameters])[0]", SIMPLEX)
        self.assertNotIn("metricCache", declaration("private final class RegistrationJob", SOURCE))
        self.assertIn("parameterSpan < Swift.max(translationMM * 0.25, rotationRadians * 0.25) && metricSpan < 0.0001", SIMPLEX)

    def test_all_levels_and_original_iteration_budgets_are_retained(self):
        self.assertIn("levelIndices = Array(levelPairs.indices)", OUTER)
        self.assertIn("let maximumContinuationPasses = 2", OUTER)
        self.assertIn("finalPolishConverged == false", OUTER)
        self.assertIn("samplingStride: searchSamplingStride", OUTER)
        self.assertIn("samplingStride: exactSamplingStride", OUTER)
        self.assertIn("if locallyConverged || meaningfulMetricImprovement == false", OUTER)

    def test_stage_trace_is_opt_in_and_covers_gain_movement_and_stop_reason(self):
        method = declaration("static func registrationStage(", TRACE)
        self.assertLess(method.index("guard let startedAt"), method.index("NSLog("))
        for field in ("initialMetric - finalMetric", "translationMM", "rotationDegrees",
                      "iterations", "evaluations", '"cancelled"', '"converged"', '"budget"'):
            self.assertIn(field, method)
        for name in ("optimizeLevelWithNelderMead", "smoothDescentRefinement", "batchedDescentRefinement"):
            body = declaration(f"private func {name}(", SOURCE)
            self.assertIn("MetalPerformanceTrace.registrationStage(", body)
            self.assertIn("defer {", body)
        self.assertNotRegex(method, r"DCMPix|NSManagedObject|patient|\.wait\(|\.commit\(")


if __name__ == "__main__":
    unittest.main()
