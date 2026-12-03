"""Source ownership checks and dispatch models; no app build or GPU execution."""

from collections import Counter
from pathlib import Path
import random
import struct
import unittest

from test_metal4_scout import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources/MetalViewer"
RENDERER = (SOURCES / "MetalViewerRenderer.swift").read_text()
PANE = (SOURCES / "MetalViewerPaneView.swift").read_text()
METRICS = declaration("private func metricValues(", RENDERER)
PRIMARY = declaration("private func primaryMetricValues(", RENDERER)
DIRECTIONAL = declaration("private func directionalMetricValue(", RENDERER)
PREPARE = declaration("private func prepareRegistrationSupportBatch(", RENDERER)
ENCODE = declaration("private func encodeRegistrationSupportBatch(", RENDERER)
READ = declaration("private func readRegistrationSupportBatch(", RENDERER)
STANDALONE = declaration("private func registrationSupportMetricValues(", RENDERER)


class CombinedRegistrationTests(unittest.TestCase):
    def test_primary_and_support_share_one_submission_not_two_cpu_waits(self):
        self.assertLess(METRICS.index("prepareRegistrationSupportBatch("),
                        METRICS.index("let primaryMetrics = primaryMetricValues("))
        self.assertLess(METRICS.index("let primaryMetrics = primaryMetricValues("),
                        METRICS.index("readRegistrationSupportBatch("))
        self.assertIn("supportBatch: supportBatch", METRICS)
        self.assertNotIn("registrationSupportMetricValues(", METRICS)
        self.assertNotRegex(PREPARE + ENCODE + READ, r"performCompute\(|\.wait\(|\.commit\(")
        for body in (PRIMARY, DIRECTIONAL):
            self.assertEqual(body.count("job.performCompute("), 1)
            self.assertLess(body.index("encoder.dispatchThreadgroups("),
                            body.index("encodeRegistrationSupportBatch("))
            self.assertLess(body.index("encodeRegistrationSupportBatch("),
                            body.index("guard completed, job.isCancelled == false"))

    def test_uniform_slots_and_histogram_allocations_cannot_alias(self):
        self.assertIn("job.uniformBuffer(uniforms, slot: 0)", PRIMARY)
        self.assertIn("job.uniformBuffer(reverseUniforms, slot: 1)", PRIMARY)
        self.assertIn("job.uniformBuffer(uniforms, slot: pairIndex + 2)", PREPARE)
        self.assertIn("for: .supportHistogram", PREPARE)
        for body in (PRIMARY, DIRECTIONAL):
            self.assertIn("for: .histogram", body)
        for count in (1, 2, 7, 32):
            support_slots = [i + 2 for i in range(count)]
            self.assertEqual(len(set(support_slots)), count)
            self.assertTrue(set(support_slots).isdisjoint({0, 1}))

    def test_single_candidate_keeps_its_original_directional_shader(self):
        branch = declaration("guard states.count > 1 || usesBidirectionalMetric else", PRIMARY)
        self.assertIn("directionalMetricValue(", branch)
        self.assertIn("supportBatch: supportBatch", branch)
        self.assertIn("pipeline: registrationPipelineState", DIRECTIONAL)
        self.assertIn("pipeline: registrationBatchPipelineState", PRIMARY)
        self.assertLess(ENCODE.index("encoder.setComputePipelineState(registrationBatchPipelineState)"),
                        ENCODE.index("encoder.dispatchThreadgroups("))

    def test_completion_and_cancellation_guard_both_readbacks(self):
        batch = declaration("private final class PreparedRegistrationSupportBatch", RENDERER)
        self.assertIn("var completed = false", batch)
        for body in (PRIMARY, DIRECTIONAL):
            self.assertLess(body.index("guard completed, job.isCancelled == false"),
                            body.index("supportBatch?.completed = true"))
            self.assertLess(body.index("supportBatch?.completed = true"), body.index("let histogram ="))
        self.assertLess(READ.index("guard batch.completed, job.isCancelled == false"),
                        READ.index("let histogram ="))
        self.assertLess(STANDALONE.index("guard completed, job.isCancelled == false"),
                        STANDALONE.index("batch.completed = true"))
        self.assertLess(STANDALONE.index("batch.completed = true"),
                        STANDALONE.index("return readRegistrationSupportBatch("))

    def test_preparation_failure_retains_missing_support_votes_and_weighting(self):
        self.assertIn("Array<Float?>(repeating: nil, count: states.count)", METRICS)
        self.assertIn("var weightedMetric = supportContext.primaryWeight * primaryMetric", METRICS)
        self.assertIn("var totalWeight = supportContext.primaryWeight", METRICS)
        self.assertIn("} ?? 0", METRICS)
        self.assertIn("weightedMetric += pair.weight * contribution", METRICS)
        self.assertIn("totalWeight += pair.weight", METRICS)
        self.assertIn("return weightedMetric / max(totalWeight, 0.0001)", METRICS)
        self.assertIn("guard overlapFraction >= 0.35", READ)
        self.assertIn("return Float(-similarity)", READ)

    def test_uniform_values_and_metric_options_are_not_replaced_with_approximations(self):
        for value in ("pair.fixedWindow.level", "max(pair.fixedWindow.width, 1)",
                      "pair.movingWindow.level", "max(pair.movingWindow.width, 1)",
                      "metricOptions: options", "pair.usesReverseTransform",
                      "samplingOptions: samplingOptions"):
            self.assertIn(value, PREPARE)
        self.assertIn("job.histogramScorer.scores(", READ)
        self.assertIn("mindMetricComponents(", READ)
        self.assertNotRegex(ENCODE, r"simd_|resampl|downsampl|samplingStride")

    def test_separate_and_combined_dispatches_preserve_integer_histograms_and_ranking(self):
        rng = random.Random(20261203)
        for candidates in (1, 4, 7, 17):
            for supports in (0, 1, 3):
                # Each entry models integer updates already determined by a shader.
                # Exercise arbitrary interleavings of independent output ranges.
                commands = []
                for channel in range(supports + 1):
                    updates = [(channel, rng.randrange(candidates), rng.randrange(64))
                               for _ in range(300)]
                    commands.append(updates)
                separate = Counter(item for command in commands for item in command)
                interleaved = [item for command in commands for item in command]
                rng.shuffle(interleaved)
                combined = Counter(interleaved)
                self.assertEqual(separate, combined)
                def ordered_scores(histograms):
                    return [sum(histograms[channel, candidate, bin_index] * (bin_index + 1)
                                for channel in range(supports + 1) for bin_index in range(64))
                            for candidate in range(candidates)]
                before, after = ordered_scores(separate), ordered_scores(combined)
                self.assertEqual([struct.pack("d", x) for x in before],
                                 [struct.pack("d", x) for x in after])
                self.assertEqual(sorted(range(candidates), key=before.__getitem__),
                                 sorted(range(candidates), key=after.__getitem__))

    def test_progress_only_updates_do_not_invalidate_the_image(self):
        publish = declaration("private func publishRegistrationUpdate(", RENDERER)
        self.assertIn("self.overlayTranslationWorld != state.translationWorld", publish)
        self.assertIn("self.overlayRotationRadians != state.rotationRadians", publish)
        self.assertIn("self.registrationInProgress != inProgress", publish)
        self.assertIn("|| inProgress == false", publish)
        self.assertLess(publish.index("let needsImageUpdate"),
                        publish.index("self.overlayTranslationWorld = state.translationWorld"))
        branch = declaration("if needsImageUpdate", publish)
        self.assertIn("self.stateDidChange?(self.stateDescription)", branch)
        self.assertIn("self.registrationProgressStateDidChange?(self.stateDescription)", publish)
        self.assertIn("self.registrationDidChange?(inProgress, displayMessage, self.registrationProgress)", publish)
        progress = declaration("metalView.renderer.registrationProgressStateDidChange =", PANE)
        self.assertIn("updateCurrentStateDescription(rendererState: state)", progress)
        self.assertNotRegex(progress, r"needsDisplay|draw\(|updateAnnotation|updateReference")
        self.assertIn("generation == self.registrationGeneration", publish)
        self.assertIn("self.registrationTransformDidComplete?(", publish)


if __name__ == "__main__":
    unittest.main()
