"""Read-only surface-fairing contracts and small numerical reference problems.

Never builds, compiles, executes Swift/Metal, writes files, or reads patient data.
The reference energy checks validate the intended discrete equations, not the
compiled GPU implementation or clinical segmentation accuracy.
"""

from itertools import product
from math import ceil, isfinite
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources/MetalViewer"
SOURCE = (SOURCES / "MetalStudyROI.swift").read_text()
SHADERS = (SOURCES / "MetalShaders.metal").read_text()
CONTROLLER = (SOURCES / "MetalViewerWindowController.swift").read_text()


def declaration(marker, source=SOURCE):
    start = source.index(marker)
    opening = source.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


SOLVER = declaration("private final class MetalStudyROIGPUSolver:")
FAIR = declaration("func relaxSurface(", SOLVER)
PROJECT = declaration("func projectBoundaryPins(", SOLVER)
FIELD = declaration("private func randomWalkerField(")
LAPLACIAN = declaration("kernel void metalStudyROIFairingLaplacian(", SHADERS)
STEP = declaration("kernel void metalStudyROIFairingStep(", SHADERS)


def density_weight(separation, distance, spacing):
    scale = max(4.0, 4 * spacing)
    if not isfinite(separation) or separation >= scale:
        return 1.0
    near = min(max((separation / scale) ** 2, 0.03), 1)
    radius = max(2 * spacing, min(6, 3 * separation))
    t = min(max(distance / radius, 0), 1)
    blend = t * t * (3 - 2 * t)
    return near + (1 - near) * blend


def trilinear_pin(coordinate, dimensions):
    lower = [int(value) for value in coordinate]
    fraction = [value - low for value, low in zip(coordinate, lower)]
    entries = []
    for z, y, x in product(range(2), repeat=3):
        weight = ((fraction[0] if x else 1 - fraction[0])
                  * (fraction[1] if y else 1 - fraction[1])
                  * (fraction[2] if z else 1 - fraction[2]))
        if weight <= 1e-7:
            continue
        px, py, pz = [min(low + offset, size - 1)
                      for low, offset, size in zip(lower, (x, y, z), dimensions)]
        entries.append(((pz * dimensions[1] + py) * dimensions[0] + px, weight))
    total = sum(weight for _, weight in entries)
    return [(index, weight / total) for index, weight in entries]


def project(values, pins):
    for _ in range(128):
        for pin in pins:
            residual = 0.5 - sum(values[index] * weight for index, weight in pin)
            if abs(residual) <= 1e-4:
                continue
            movable = [(index, weight) for index, weight in pin
                       if (values[index] < 1 if residual > 0 else values[index] > 0)]
            denominator = sum(weight * weight for _, weight in movable)
            if denominator <= 0:
                return False
            for index, weight in movable:
                values[index] = min(max(values[index] + residual * weight / denominator, 0), 1)
        error = max((abs(sum(values[i] * w for i, w in pin) - 0.5) for pin in pins), default=0)
        if error <= 0.0005:
            return True
    return error <= 0.001


def laplacian(values):
    return [values[(i - 1) % len(values)] + values[(i + 1) % len(values)] - 2 * value
            for i, value in enumerate(values)]


def energy(values, reference, q, image_edges, desired):
    count = len(values)
    lap = laplacian(values)
    membrane = sum((2 * q[i] * q[(i + 1) % count] / (q[i] + q[(i + 1) % count]))
                   * (0.25 + 0.75 * image_edges[i])
                   * (values[(i + 1) % count] - values[i]) ** 2
                   for i in range(count))
    bending = sum(weight * value * value for weight, value in zip(q, lap))
    data = sum((1 + 8 * (1 - weight)) * (value - original) ** 2
               for value, original, weight in zip(values, reference, q))
    return (0.12 * membrane + 0.02 * bending + 0.25 * data
            + 0.08 / count * (sum(values) - desired) ** 2) / 2


def force(values, reference, q, image_edges, desired):
    count = len(values)
    weighted_lap = [weight * value for weight, value in zip(q, laplacian(values))]
    bending = laplacian(weighted_lap)
    bias = 0.08 * (sum(values) - desired) / count
    result = []
    for i, value in enumerate(values):
        membrane = 0.0
        for neighbor, edge in (((i - 1) % count, image_edges[(i - 1) % count]),
                               ((i + 1) % count, image_edges[i])):
            symmetric_q = 2 * q[i] * q[neighbor] / (q[i] + q[neighbor])
            membrane += symmetric_q * (0.25 + 0.75 * edge) * (values[neighbor] - value)
        fidelity = 0.25 * (1 + 8 * (1 - q[i]))
        result.append(0.12 * membrane - 0.02 * bending[i] - fidelity * (value - reference[i]) - bias)
    return result


class ROISurfaceRelaxationTests(unittest.TestCase):
    def assert_order(self, source, *steps):
        positions = [source.index(step) for step in steps]
        self.assertEqual(positions, sorted(positions))

    def test_drag_restarts_from_the_immutable_gesture_baseline(self):
        begin = declaration("func beginMovingAnchor(")
        move = declaration("func moveAnchor(at anchorIndex:")
        self.assertIn("provisionalAnchorIndex = anchorIndex", begin)
        self.assertIn("provisionalAnchorEditedROI = rois[roiIndex]", begin)
        self.assertIn("provisionalAnchorIndex == anchorIndex", move)
        self.assert_order(move, "let baseline = provisionalAnchorSnapshot", "var edited = baseline",
                          "edited.moveAnchor(", "provisionalAnchorEditedROI = edited", "rois[roiIndex] = edited")
        self.assertNotIn("rois[roiIndex].moveAnchor", move)

    def test_preview_cannot_reorder_handles_or_accumulate_deformation(self):
        preview = declaration("private nonisolated static func deliverROIRefinementPreview(", CONTROLLER)
        apply = declaration("mutating func applyPreviewField(")
        self.assertIn("var preview = sourceROI", preview)
        self.assertIn("preview.applyPreviewField(progress.voxelField)", preview)
        self.assertNotIn("studyROIStore.applyImageRefinement(", preview)
        self.assertNotIn("replaceAutomaticAnchors", apply)
        self.assertIn("anchorBaselinePoints = anchors", apply)
        finish = declaration("func finishMovingAnchor(")
        self.assert_order(finish, "rois[index] = edited", "provisionalAnchorSnapshot = nil", "appendUndoState(snapshot)")
        for method in ("func finishMovingAnchor(", "func cancelMovingAnchor("):
            cleanup = declaration(method)
            self.assertIn("provisionalAnchorIndex = nil", cleanup)
            self.assertIn("provisionalAnchorEditedROI = nil", cleanup)

    def test_reference_old_preview_reordering_does_not_retarget_the_gesture(self):
        original = ["auto0", "auto1", "manual2", "auto3"]
        old_preview_order = ["manual2", "auto1", "auto0", "auto3"]
        captured_index = 2
        self.assertNotEqual(old_preview_order[captured_index], original[captured_index])
        for _ in range(3):
            edited = list(original)
            edited[captured_index] = "manual2-moved"
            preview = list(edited)
            self.assertEqual(preview[captured_index], "manual2-moved")
            self.assertEqual([name for name in edited if name.endswith("-moved")], ["manual2-moved"])

    def test_delayed_autosave_exports_authoring_not_transient_preview(self):
        snapshot = declaration("private var persistenceSnapshot:")
        self.assertIn("provisionalAnchorSnapshot ?? provisionalSphereSnapshot", snapshot)
        self.assertIn("provisionalTranslationSnapshot ?? rois", snapshot)
        notify = declaration("private func notifyChanged(")
        self.assertIn("self.persistenceHandler?(self.persistenceSnapshot)", notify)
        self.assertIn("persistenceHandler?(persistenceSnapshot)", declaration("func flushPendingPersistence()"))

    def test_constrained_final_field_is_not_deformed_again_for_quantization_error(self):
        replacement = declaration("mutating func replaceAutomaticAnchors(")
        self.assert_order(replacement, "abs(probability - 0.5) <= 2.0 / 255.0",
                          "return anchor", "boundaryPoints.min")
        self.assertNotIn("localBoundaryPoint", SOURCE)

    def test_automatic_scaffold_is_not_a_hard_surface_constraint(self):
        pins = declaration("private func boundaryPins(")
        self.assertIn("roi.anchorKind(at: index) == .manual", pins)
        self.assertIn("priorWeight: 2.0", FIELD)
        self.assertIn("fixedValues[index] = baselineValues[index]", FIELD)
        self.assertNotIn("applyAnchorRandomWalkerConstraints", SOURCE)
        self.assertNotIn("applyManualBoundaryPatch", SOURCE)
        self.assertNotIn("edgeLockedBoundaryPoint", SOURCE)

    def test_manual_pins_are_trilinear_and_override_coarse_lattice_seeds(self):
        pins = declaration("private func boundaryPins(")
        for expression in ("roi.anchorKind(at: index) == .manual", "Int(floor(c.x))",
                           "for z in 0...1", "for y in 0...1", "for x in 0...1",
                           "weights.map { $0 / total }", "guard grid.valid[sample]"):
            self.assertIn(expression, pins)
        self.assert_order(FIELD, "let pins = boundaryPins", "solver.projectBoundaryPins(pins",
                          "fixedValues[index] = baselineValues[index]", "guard solveRandomWalker(",
                          "solver.relaxSurface(", "Self.dampedBoundaryUpdate(",
                          "retainReferenceConnectedForeground", "manualLandmarksPreserved(in: field(bytes)")
        run = declaration("func run(\n        onAcceptedPass:")
        validation = declaration("private func manualLandmarksPreserved(")
        self.assertIn("abs($0 - 0.5) <= 2.0 / 255.0", validation)
        self.assertIn("manualLandmarksPreserved(in: field)", run)
        self.assertNotIn("requiresCrossing", validation)
        self.assertNotIn("(0.1...0.9)", run)

    def test_nearby_subvoxel_pins_are_not_merged_and_remain_pinned_after_quantization(self):
        pins = [trilinear_pin(c, (4, 4, 4)) for c in ((1.02, 1.1, 1.2), (1.3, 1.15, 1.1),
                                                    (1.7, 1.3, 1.4), (1.1, 1.8, 1.4))]
        self.assertEqual(len(pins), 4)
        values = [((i * 17 + 3) % 101) / 100 for i in range(64)]
        self.assertTrue(project(values, pins))
        quantized = [round(value * 255) / 255 for value in values]
        for pin in pins:
            self.assertLessEqual(abs(sum(quantized[i] * weight for i, weight in pin) - 0.5), 2 / 255)
        self.assertIn("for _ in 0..<128", PROJECT)
        self.assertIn("residual * weight / denominator", PROJECT)
        self.assertNotIn("remove", PROJECT)

    def test_a_half_probability_plateau_is_not_accepted_as_a_real_boundary(self):
        run = declaration("func run(\n        onAcceptedPass:")
        validation = declaration("private func manualLandmarksPreserved(")
        self.assertIn("field.outwardNormal(at: point)", validation)
        self.assertIn("field.spacingMM * 0.25", validation)
        self.assertIn("inside > 0.5 && outside < 0.5", validation)
        self.assert_order(run, "guard manualLandmarksPreserved", "return MetalStudyROIRefinementResult(")
        plateau = 128 / 255
        self.assertFalse(plateau > 0.5 and plateau < 0.5)
        self.assertTrue(0.53 > 0.5 and 0.47 < 0.5)

    def test_dense_manual_anchors_reduce_bending_without_a_global_convexity_rule(self):
        near = density_weight(0.5, 0, 1)
        sparse = density_weight(5, 0, 1)
        self.assertLess(near, 0.1)
        self.assertEqual(sparse, 1)
        self.assertEqual(density_weight(float("inf"), 0, 1), 1)
        self.assertEqual(density_weight(0.5, 100, 1), 1)
        self.assertEqual(density_weight(2, 0, 0.55), density_weight(2, 0, 1))
        for d in (0, 0.2, 0.7, 1.5, 3):
            self.assertTrue(0.03 <= density_weight(0.5, d, 1) <= 1)
        policy = declaration("static func surfaceRelaxationWeight(")
        self.assertIn("max(4.0, 4 * gridSpacingMM)", policy)
        self.assertIn("anchorSeparationMM / featureScale", policy)
        self.assertIn("t * t * (3 - 2 * t)", policy)
        self.assertIn("1.0f + 8.0f * (1.0f - q)", STEP)

    def test_gpu_bending_uses_symmetric_two_pass_ping_pong_not_red_black_updates(self):
        self.assertIn("laplacian[index] = clamp(adaptivity[index]", LAPLACIAN)
        self.assertIn("bending += laplacian[neighbor] - laplacian[index]", STEP)
        self.assertIn("uniforms.membraneWeight * membrane - uniforms.bendingWeight * bending", STEP)
        self.assertIn("sweep.isMultiple(of: 2) ? workspace.probability : workspace.fairingNext", FAIR)
        self.assertIn("sweep.isMultiple(of: 2) ? workspace.fairingNext : workspace.probability", FAIR)
        self.assert_order(FAIR, "encoder.setComputePipelineState(fairingLaplacianPipeline)",
                          "encoder.dispatchThreads(", "encoder.barrier(",
                          "encoder.setComputePipelineState(fairingStepPipeline)")
        self.assertEqual(FAIR.count("encoder.barrier("), 2)
        self.assertIn("visibilityOptions: .device", FAIR)
        self.assertNotIn("uniforms.phase", FAIR)

    def test_fairing_resources_are_reused_and_completion_precedes_return(self):
        workspace = declaration("final class Workspace:", SOLVER)
        for resource in ("fairingLaplacian", "fairingNext", "fairingAdaptivity"):
            self.assertEqual(workspace.count(f"let {resource} = device.makeBuffer"), 1)
        self.assertNotIn("makeBuffer(", FAIR)
        self.assertIn("workspace.residency.addAllocation(buffer)", FAIR)
        self.assertIn("withExtendedLifetime((self, workspace, edgeBuffers))", FAIR)
        self.assert_order(FAIR, "options.addFeedbackHandler", "commandQueue.commit(",
                          "workspace.completion.wait()", "feedback.error == nil",
                          'MetalPerformanceTrace.completed(feedback, operation: "roi.surface-fairing"',
                          "return true")
        self.assertNotIn("projectBoundaryPins(", FAIR)

    def test_swift_metal_uniform_and_buffer_layouts_match(self):
        swift = declaration("private struct FairingUniforms", SOLVER)
        metal = declaration("struct MetalStudyROIFairingUniforms", SHADERS)
        fields = ("dimensions", "voxelCount", "membraneWeight", "bendingWeight",
                  "fidelityWeight", "timeStep", "volumeBias", "padding")
        self.assert_order(swift, *(f"var {field}:" for field in fields))
        self.assert_order(metal, *(f" {field};" for field in fields))
        self.assertIn("SIMD2<UInt32>", swift)
        self.assertIn("uint2 padding", metal)
        for slot in range(10):
            self.assertIn(f"[[buffer({slot})]]", STEP)
        self.assertIn("MemoryLayout<FairingUniforms>.stride <= 256", FAIR)

    def test_physical_spacing_controls_operator_scaling_and_stable_even_batches(self):
        for spacing in (0.55, 0.7, 1, 1.4, 3):
            membrane, bending, fidelity = 0.12 / spacing**2, 0.02 / spacing**4, 0.25
            bound = 12 * membrane + 144 * bending + 9 * fidelity + 0.08
            step = min(0.04, 0.9 / bound)
            sweeps = 2
            self.assertLessEqual(step * bound, 0.9000001)
            self.assertEqual(sweeps % 2, 0)
            self.assertLessEqual(sweeps * step, 0.08)
        self.assertIn("uniforms.bendingWeight /= spacingSquared * spacingSquared", FAIR)
        self.assertIn("let batchSteps = 2", FAIR)

    def test_reference_gradient_matches_the_stated_global_energy(self):
        values = [0.2, 0.3, 0.8, 0.6, 0.4, 0.2]
        reference = [0.25] * 6
        q = [1, 0.03, 0.2, 0.8, 1, 1]
        edges = [1, 0.01, 0.5, 0.1, 0.9, 1]
        desired = 2.2
        analytic = force(values, reference, q, edges, desired)
        for i in range(len(values)):
            plus, minus = list(values), list(values)
            plus[i] += 1e-6
            minus[i] -= 1e-6
            derivative = (energy(plus, reference, q, edges, desired)
                          - energy(minus, reference, q, edges, desired)) / 2e-6
            self.assertAlmostEqual(analytic[i], -derivative, places=7)

    def test_reference_relaxation_reduces_an_unsupported_spike_and_energy(self):
        values = [0.2] * 16
        values[8] = 0.95
        reference = list(values)
        desired = sum(values)
        q, edges = [1] * 16, [1] * 16
        initial_energy = energy(values, reference, q, edges, desired)
        for _ in range(2):
            update = force(values, reference, q, edges, desired)
            values = [min(max(value + 0.04 * delta, 0), 1) for value, delta in zip(values, update)]
        self.assertLess(values[8], 0.95)
        self.assertGreater(values[8], 0.9)
        self.assertLess(energy(values, reference, q, edges, desired), initial_energy)
        self.assertAlmostEqual(sum(values), desired, places=6)

    def test_image_edges_still_guide_relaxation_and_do_not_override_manual_pins(self):
        self.assertIn("const float imageWeight = 0.25f + 0.75f * clamp(neighbors.edges[n]", STEP)
        self.assertIn("const float symmetricQ = 2.0f * q * otherQ / (q + otherQ)", STEP)
        values = [0.2, 0.2, 0.8, 0.8]
        reference = list(values)
        normal = force(values, reference, [1] * 4, [1] * 4, sum(values))
        edge_locked = force(values, reference, [1] * 4, [1, 0, 1, 0], sum(values))
        self.assertLess(abs(edge_locked[1]), abs(normal[1]))
        self.assertIn("solver.projectBoundaryPins(pins", FIELD)

    def test_publication_uses_content_revision_and_skips_superseded_jobs(self):
        enqueue = declaration("private func enqueueROIRefinement(", CONTROLLER)
        self.assert_order(enqueue, "let roiRevision = studyROIStore.trainingRevision", "studyROIRefinementQueue.async",
                          "let shouldRun = DispatchQueue.main.sync", "let result = shouldRun ? request.run",
                          "DispatchQueue.main.async", "guard generation == self.studyROIRefinementGeneration",
                          "currentROI.hasSameTrainingContent(as: storedROI)")
        self.assertIn("trainingRevision(for: storedROI.id) == roiRevision", enqueue)
        self.assertIn("studyROIFinalRefinementsInFlight += 1", enqueue)
        self.assertIn("self.studyROIFinalRefinementsInFlight -= 1", enqueue)
        approve = declaration("private func approveSelectedROIForTraining()", CONTROLLER)
        self.assertIn("studyROIFinalRefinementsInFlight == 0", approve)
        self.assert_order(FIELD[FIELD.index("let shouldContinue = onAcceptedPass"):],
                          "state.lock.lock()", "state.solutionGeneration == solutionGeneration",
                          "solver.restoreProbabilities(Data(acceptedBytes)")


if __name__ == "__main__":
    unittest.main()
