"""CPU numerical checks and GPU reduction/dispatch models; no app or shader build."""

from collections import Counter
from pathlib import Path
import platform
import random
import shutil
import subprocess
import tempfile
import unittest

from test_metal4_scout import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources/MetalViewer"
RENDERER = (SOURCES / "MetalViewerRenderer.swift").read_text()
SHADERS = (SOURCES / "MetalShaders.metal").read_text()
SCORER = declaration("private final class RegistrationHistogramScorer", RENDERER)


class RegistrationScoringTests(unittest.TestCase):
    @unittest.skipUnless(platform.system() == "Darwin" and shutil.which("xcrun"), "Requires Swift interpreter")
    def test_real_swift_scorer_matches_original_double_precision_formula(self):
        fixture = (ROOT / "Scripts/tests/RegistrationScoringTests.swift").read_text()
        with tempfile.TemporaryDirectory(prefix="horos-registration-scores-") as directory:
            path = Path(directory) / "Check.swift"
            path.write_text("import Foundation\nimport Dispatch\n" + SCORER + "\n" + fixture)
            result = subprocess.run([
                "xcrun", "swift", "-swift-version", "5", "-warnings-as-errors",
                "-module-cache-path", "/tmp/horos-swift-check-cache", str(path),
            ], capture_output=True, text=True, timeout=120)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("bit-identical histogram scores", result.stdout)

    def test_scratch_and_outputs_have_disjoint_worker_ownership(self):
        self.assertIn("DispatchQueue.concurrentPerform(iterations: workerCount)", SCORER)
        self.assertIn("let workspace = workspaces[workerIndex]", SCORER)
        self.assertIn("stride(from: workerIndex, to: count, by: workerCount)", SCORER)
        self.assertIn("UnsafeMutablePointer<Score>.allocate(capacity: count)", SCORER)
        self.assertIn("storage.deinitialize(count: count)", SCORER)
        self.assertIn("storage.deallocate()", SCORER)
        self.assertIn("count >= 4 ? min(count, maximumWorkerCount) : 1", SCORER)
        self.assertIn("min(ProcessInfo.processInfo.activeProcessorCount, 8)", SCORER)
        self.assertIn("private var workspaces: [Workspace] = []", SCORER)
        self.assertNotRegex(SCORER, r"\b(?:DCMPix|NSManagedObject|MTLBuffer)\b|\.async\b")

    def test_all_readback_paths_score_only_after_gpu_completion(self):
        for name in ("directionalMetricValue", "primaryMetricValues"):
            body = declaration(f"private func {name}(", RENDERER)
            self.assertLess(body.index("guard completed, job.isCancelled == false"),
                            body.index("job.histogramScorer.scores("))
            self.assertIn("mindMetricComponents(", body)
        read = declaration("private func readRegistrationSupportBatch(", RENDERER)
        self.assertLess(read.index("guard batch.completed, job.isCancelled == false"),
                        read.index("job.histogramScorer.scores("))
        self.assertIn("mindMetricComponents(", read)
        job = declaration("private final class RegistrationJob", RENDERER)
        self.assertIn("let histogramScorer = RegistrationHistogramScorer(bins: registrationHistogramBins)", job)

    def test_mind_reduces_rounded_integers_with_global_carry_preserved(self):
        body = declaration("static inline void metalViewerAccumulateMIND(", SHADERS)
        self.assertIn("uint(round(agreement.x * kRegistrationMINDAgreementScale))", body)
        self.assertIn("simd_sum(contribution)", body)
        self.assertIn("simd_sum(agreement.y > 0.0 ? 1u : 0u)", body)
        self.assertIn("simd_sum(overlapCount)", body)
        self.assertIn("if (simd_is_first())", body)
        self.assertIn("metalViewerAtomicAddUInt64(", body)
        self.assertLess(body.index("uint(round("), body.index("simd_sum(contribution)"))
        self.assertNotIn("simd_sum(agreement.x)", body)
        self.assertLess(1024 * 65535, 2**32)

    def test_mind_padded_and_rejected_lanes_reach_collective(self):
        for name in ("metalViewerRegistrationJointHistogram", "metalViewerRegistrationJointHistogramsBatch"):
            kernel = declaration(f"kernel void {name}(", SHADERS)
            branch = declaration("if (usesMIND)", kernel)
            self.assertIn("metalViewerAccumulateMIND(", branch)
            self.assertIn("uint overlapCount = 0u", branch)
            self.assertEqual(branch.count("return;"), 1)
            self.assertLess(branch.index("metalViewerAccumulateMIND("), branch.index("return;"))
            self.assertNotIn("continue;", branch)
        batch = declaration("kernel void metalViewerRegistrationJointHistogramsBatch(", SHADERS)
        self.assertIn("candidateTileIndex = groupPosition.z / max(sampleGroupDepth, 1u)", batch)
        self.assertIn("gid.z - candidateTileIndex * sampleGroupDepth * groupSize.z", batch)

    def test_padded_dispatch_covers_every_sample_once_for_each_candidate(self):
        for dimensions in ((1, 1, 1), (9, 11, 3), (7, 5, 5), (3, 2, 9), (8, 8, 12)):
            nx, ny, nz = dimensions
            for candidate_count in (1, 2, 4, 5, 9, 17):
                depth_groups = (nz + 3) // 4
                tiles = (candidate_count + 3) // 4
                visits = Counter()
                for group_z in range(depth_groups * tiles):
                    tile = group_z // depth_groups
                    candidates = range(tile * 4, min(tile * 4 + 4, candidate_count))
                    for local_z in range(4):
                        z = group_z * 4 + local_z - tile * depth_groups * 4
                        if z >= nz:
                            continue
                        for y in range(ny):
                            for x in range(nx):
                                for candidate in candidates:
                                    visits[candidate, x, y, z] += 1
                self.assertEqual(len(visits), candidate_count * nx * ny * nz)
                self.assertEqual(set(visits.values()), {1})
        for name in ("primaryMetricValues", "encodeRegistrationSupportBatch"):
            body = declaration(f"private func {name}(", RENDERER)
            self.assertNotIn(".z * candidateTileCount +", body)
            self.assertIn("* candidateTileCount", body)

    def test_integer_reduction_matches_per_voxel_updates_through_carries(self):
        rng = random.Random(1967)
        contributions = [65535] * 100000 + [rng.randrange(65536) for _ in range(3457)]
        valid = [i % 7 != 0 for i in range(len(contributions))]
        overlap = [i % 11 != 0 for i in range(len(contributions))]
        expected_sum = sum(v for i, v in enumerate(contributions) if valid[i] and overlap[i])
        self.assertGreater(expected_sum, 2**32)
        for width in (1, 16, 32, 64, 128):
            partials = []
            for start in range(0, len(contributions), width):
                lanes = range(start, min(start + width, len(contributions)))
                partials.append((sum(contributions[i] for i in lanes if valid[i] and overlap[i]),
                                 sum(valid[i] and overlap[i] for i in lanes),
                                 sum(overlap[i] for i in lanes)))
            rng.shuffle(partials)
            low, high, count, overlapping = 0, 0, 0, 0
            for value, descriptors, samples in partials:
                previous_low = low
                low = (low + value) & 0xffffffff
                high += int(previous_low > 0xffffffff - value)
                count += descriptors
                overlapping += samples
            self.assertEqual((high << 32) | low, expected_sum)
            self.assertEqual(count, sum(v and o for v, o in zip(valid, overlap)))
            self.assertEqual(overlapping, sum(overlap))

    def test_cpu_scoring_and_total_timings_include_previously_unmeasured_work(self):
        for name, label in (("directionalMetricValue", "directional"),
                            ("primaryMetricValues", "batch")):
            body = declaration(f"private func {name}(", RENDERER)
            self.assertLess(body.index("guard completed, job.isCancelled == false"), body.index("let scoringStartedAt"))
            self.assertLess(body.index("let scoringStartedAt"), body.index("job.histogramScorer.scores("))
            self.assertIn(f'MetalPerformanceTrace.end("registration.{label}.cpu_score"', body)
        read = declaration("private func readRegistrationSupportBatch(", RENDERER)
        self.assertLess(read.index("guard batch.completed, job.isCancelled == false"),
                        read.index("let scoringStartedAt"))
        self.assertLess(read.index("let scoringStartedAt"), read.index("job.histogramScorer.scores("))
        self.assertIn('MetalPerformanceTrace.end("registration.support.cpu_score"', read)
        run = declaration("private func runRegistration(", RENDERER)
        self.assertIn('"registration.optimize.total"', run)
        self.assertIn('"registration.cancelled.total"', run)
        self.assertLess(run.index("let optimizationStartedAt"), run.index("self.optimizeOverlayTransform("))


if __name__ == "__main__":
    unittest.main()
