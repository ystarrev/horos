"""Read-only source checks and mathematical references. No Swift/Horos build/run."""

import math
from pathlib import Path
import unittest

from test_roi_surface_relaxation import declaration

ROOT = Path(__file__).resolve().parents[1]
DIRECTORY = ROOT / "Horos/Sources/MetalViewer"
SEED = (DIRECTORY / "MetalStudyROIContourSeed.swift").read_text()
VIEW = (DIRECTORY / "MetalImageView.swift").read_text()
CONTROLS = (DIRECTORY / "MetalStudyROIContourControls.swift").read_text()
ROI = (DIRECTORY / "MetalStudyROI.swift").read_text()


def distance(point, polygon):
    inside, squared = False, math.inf
    for a, b in zip(polygon, polygon[1:] + polygon[:1]):
        edge = (b[0] - a[0], b[1] - a[1])
        offset = (point[0] - a[0], point[1] - a[1])
        t = min(max(sum(x * y for x, y in zip(offset, edge)) / max(sum(x * x for x in edge), 1e-12), 0), 1)
        squared = min(squared, sum((offset[i] - edge[i] * t) ** 2 for i in range(2)))
        if (a[1] > point[1]) != (b[1] > point[1]):
            if point[0] < a[0] + (point[1] - a[1]) * edge[0] / edge[1]:
                inside = not inside
    return math.sqrt(squared) * (-1 if inside else 1)


def centroid(polygon):
    area, moment = 0, [0, 0]
    for a, b in zip(polygon, polygon[1:] + polygon[:1]):
        cross = a[0] * b[1] - a[1] * b[0]
        area += cross
        for i in range(2):
            moment[i] += (a[i] + b[i]) * cross
    return tuple(x / (3 * area) for x in moment)


def section_distance(p, z, sections):
    sections = sorted(sections)
    hi = 0
    while hi < len(sections) - 1 and z > sections[hi][0]:
        hi += 1
    lo = max(hi - 1, 0)
    t = 0 if hi == lo else min(max((z - sections[lo][0]) / (sections[hi][0] - sections[lo][0]), 0), 1)
    centers = [centroid(sections[index][1]) for index in (lo, hi)]
    center = tuple(a * (1 - t) + b * t for a, b in zip(*centers))
    shifted = [tuple(p[i] + c[i] - center[i] for i in range(2)) for c in centers]
    return distance(shifted[0], sections[lo][1]) * (1 - t) + distance(shifted[1], sections[hi][1]) * t


def implicit(point, sections, lower, upper, rounded=True):
    depths = sorted(z for z, _ in sections)
    rounding = min(5, (upper - lower) * .25, max(0, min(depths[0] - lower, upper - depths[-1]))) if rounded else 0
    profile = section_distance(point[:2], point[2], sections)
    cap = max(lower - point[2], point[2] - upper)
    blend = max(1 - abs(profile - cap) / rounding, 0) if rounding > 0 else 0
    return max(profile, cap) + rounding * blend * blend * .25


def set_depth(lower, upper, sections, depth):
    minimum, maximum = min(sections) - .5, max(sections) + .5
    half = max(min(max(depth, 1), 500), maximum - minimum) / 2
    center = min(max((lower + upper) / 2, maximum - half), minimum + half)
    return center - half, center + half


def ellipse(a, b, count=96):
    return [(a * math.cos(i * math.tau / count), b * math.sin(i * math.tau / count)) for i in range(count)]


class ContourSeedSourceTests(unittest.TestCase):
    def test_menu_replaces_the_unsuccessful_three_way_tool(self):
        toolbar = (DIRECTORY / "MetalViewerToolbarView.swift").read_text()
        window = (DIRECTORY / "MetalViewerWindowController.swift").read_text()
        self.assertIn('"New Three-Plane Contour ROI", comment: ""), command: .newContour', toolbar)
        self.assertIn("case .newSphere, .newContour:", window)
        self.assertIn("setStudyROIEditingMode(.createContour, in: activePaneView)", window)
        self.assertNotIn("ThreeWay", VIEW + ROI + toolbar + window)

    def test_perpendicular_strokes_draw_unless_option_sets_depth(self):
        begin = declaration("private func beginStudyROIInteraction(", VIEW)
        for text in ("if adjustContourDepth", "draft.planeCount == 1", "studyROISliceGeometries()", "slice.worldPoint(horizontal:", "slice.planeRawValue != draft.reference.plane",
                     ".contourDepth(slice: slice", ".contourStroke(slice: slice"):
            self.assertIn(text, begin)
        drag = declaration("private func updateContourDepth(", VIEW)
        self.assertIn("draft.offset(at: world)", drag)
        self.assertIn("case .lower:", drag)
        self.assertIn("case .upper:", drag)
        self.assertIn("case .range:", drag)
        self.assertIn("requestContourROI()", drag)

    def test_drawing_does_not_commit_or_create_permanent_boundary_pins(self):
        end = declaration("private func endStudyROIInteraction(", VIEW)
        stroke = end.split("case let .contourStroke", 1)[1].split("case let .contourDepth", 1)[0]
        self.assertIn("MetalStudyROIContourOutline(slice: slice", stroke)
        self.assertIn("try draft.add(outline)", stroke)
        self.assertIn("requestContourROI()", stroke)
        self.assertNotIn("store.createContourROI", stroke)
        self.assertNotIn("addAnchor", stroke)

    def test_parallel_sections_are_bounded_and_replace_same_slice(self):
        add = declaration("mutating func add(", SEED)
        for text in ("outline.plane == section.plane", "alignment > 0.01", "$0.plane == outline.plane", "<= 0.1", "< 0.2", "sections.count < 16"):
            self.assertIn(text, add)
        self.assertLess(add.index("Failure.nonparallel"), add.index("sections.remove"))
        self.assertIn("sectionDepths.allSatisfy", SEED)

    def test_core_is_direct_extrusion_with_distance_interpolation_and_rounded_edges(self):
        build = declaration("static func build(", SEED)
        profile = declaration("private struct Profile", SEED)
        for text in ("let cap = max(draft.lowerDepth - depth, depth - draft.upperDepth)",
                     "images[lo].value(at: uv + centers[lo] - center) * (1 - t)",
                     "images[hi].value(at: uv + centers[hi] - center) * t",
                     "max(distance, cap) + rounding * blend * blend * 0.25", "if !preview { MetalStudyROI.prepareSurfaceMetric"):
            self.assertIn(text, build + profile)
        for forbidden in ("SparseSolve", "Euclid", "fittedField", "interpolationPin", "residuals"):
            self.assertNotIn(forbidden, SEED)
        self.assertIn("preview ? 200_000 : 1_500_000", build)
        self.assertIn("thickness / spacing >= 2", build)

    def test_multi_plane_seed_uses_all_profiles_and_checks_original_slices(self):
        build = declaration("static func build(", SEED)
        for marker in ("Dictionary(grouping: draft.sections", "for profile in profiles",
                       "profile.distance(at: point)", "log(sum / Double(profiles.count))",
                       "try checkSections(profiles", "try connectRegions(&bytes",
                       "weightedDistance += weight * distance"):
            self.assertIn(marker, build)
        self.assertIn("let manualDepth = draft.planeCount == 1", CONTROLS)

    def test_sphere_and_contour_share_first_pass_transition_only(self):
        sample = declaration("fileprivate func initialSurfaceSampler(", ROI)
        self.assertIn("return implicitValue(at:)", sample)
        self.assertIn("guard isContourSeed else { return nil }", sample)
        self.assertIn("metric.value(at: point)", sample)
        self.assertIn("isContourSeed = false", declaration("mutating func applyImageRefinement(", ROI))
        self.assertIn("forKey: .isContourSeed) ?? false", ROI)
        self.assertIn("$0(point) / transitionWidthMM", declaration("private func initialProbabilities(", ROI))

    def test_an_offset_cross_section_survives_a_narrower_perpendicular_projection(self):
        def sample(distances, separations):
            peak = max(distances)
            envelope = peak + 0.8 * math.log(sum(math.exp((v - peak) / 0.8) for v in distances) / len(distances))
            weights = [(4 / max(d, 0.025)) ** 4 for d in separations]
            return (sum(w * v for w, v in zip(weights, distances)) + envelope) / (1 + sum(weights))

        # An interior point on one drawn section lies outside both projections.
        # The previous smooth intersection deleted this part of the outline.
        self.assertLess(sample([-2, 5, 4], [0, 8, 10]), 0)
        self.assertGreater(sample([2, -5, -4], [0, 8, 10]), 0)
        self.assertAlmostEqual(sample([0, 5, 4], [0, 8, 10]), 0, places=6)
        self.assertGreater(sample([2, 3, 4], [8, 8, 8]), 0)
        self.assertLess(sample([-2, -3, -4], [8, 8, 8]), 0)

    def test_connected_field_is_used_for_sections_anchors_and_volume(self):
        build = declaration("static func build(", SEED)
        for check in ("try checkSections(", "try connectRegions("):
            self.assertLess(build.index(check), build.index("let anchors"))
        sections = declaration("private static func checkSections(", SEED)
        self.assertIn("field.probability(at: point)", sections)
        self.assertIn("inside != (distance < 0)", sections)
        self.assertLess(build.index("insideCount = try connectRegions"), build.index("probabilities: Data(bytes)"))
        connect = declaration("private static func connectRegions(", SEED)
        self.assertIn("bytes[cursor] = 255", connect)
        self.assertIn("return insideCount + added", connect)
        self.assertNotIn("Failure.disconnected", SEED)

    def test_rough_section_disagreement_is_local_and_previewable(self):
        sections = declaration("private static func checkSections(", SEED)
        self.assertIn("Double(mismatchCount) / Double(unionCount)", sections)
        self.assertIn("guard intersectionCount > 0", sections)
        self.assertNotIn("throw Failure.conflictingSections", sections)
        build = declaration("static func build(", SEED)
        self.assertIn("if !preview && sectionMismatch > 0.25", build)
        self.assertIn("if shape.sectionMismatch > 0.25", VIEW)

    def test_final_seed_has_sparse_automatic_handles_and_one_undo(self):
        seed = declaration("init(contourSeed", ROI)
        self.assertIn("anchorKinds = Array(repeating: .automatic", seed)
        self.assertIn("voxelField = result.field", seed)
        self.assertIn("anchorBaselinePoints = anchors", seed)
        self.assertIn("field.uniformlySampledBoundaryPoints(targetCount: 32)", SEED)
        commit = declaration("func createContourROI(", ROI)
        self.assertIn("return addTransferredROI(roi)", commit)
        self.assertNotIn("addAnchor", commit)
        self.assertNotIn("applyImageRefinement", commit)
        self.assertEqual(declaration("func addTransferredROI(", ROI).count("pushUndoState()"), 1)

    def test_main_thread_publication_does_not_rescan_the_volume(self):
        seed = declaration("init(contourSeed", ROI)
        self.assertIn("volumeMM3 = result.volumeMM3", seed)
        self.assertNotIn("field.volumeMM3", seed)
        self.assertIn("if byte >= 128", SEED)
        self.assertIn("insideCount += 1", SEED)
        self.assertIn("if t <= 0", SEED)
        self.assertIn("else if t >= 1", SEED)

    def test_preview_and_commit_are_separate_and_stale_jobs_do_not_publish(self):
        request = declaration("private func requestContourROI(", VIEW)
        for text in ("asyncAfter", "guard !cancellation.isCancelled", "preview: !commit",
                     "self.contourROIGeneration == generation", "self.window != nil",
                     "self.studyROIStore === store", "self.studyROISourceSeriesIdentifier == sourceSeries"):
            self.assertIn(text, request)
        self.assertLess(request.index("if commit {"), request.index("store.createContourROI"))
        preview = request.split("} else {", 1)[1]
        self.assertIn("self.contourPreviewROI = MetalStudyROI", preview)
        self.assertNotIn("store.createContourROI", preview)
        self.assertNotIn("DispatchQueue.main.sync", request)

    def test_cancel_closure_and_transform_changes_invalidate_draft(self):
        mode = declaration("func setStudyROIEditingMode(", VIEW)
        for text in ("contourROICancellation?.cancel()", "contourROIGeneration &+= 1", "contourDraft = nil",
                     "contourPreviewROI = nil", "isCommittingContourROI = false", "updateContourControls()"):
            self.assertIn(text, mode)
        config = declaration("func configureStudyROI(", VIEW)
        self.assertIn("transformChanged", config)
        self.assertIn("setStudyROIEditingMode(.inactive)", config)
        self.assertIn("setStudyROIEditingMode(.inactive)", declaration("override func viewDidMoveToWindow()", VIEW))

    def test_gestures_own_the_mouse_and_do_not_turn_into_paging(self):
        for marker in ("private func dragStudyROIInteraction(", "private func endStudyROIInteraction("):
            action = declaration(marker, VIEW)
            self.assertIn("case .none = activeStudyROIGesture { return true }", action)
            self.assertIn("case let .contourDepth", action)
        for marker in ("override func scrollWheel(", "override func magnify("):
            action = declaration(marker, VIEW)
            self.assertIn("if case .contourStroke = activeStudyROIGesture { return }", action)
            self.assertIn("if case .contourDepth = activeStudyROIGesture { return }", action)
            self.assertNotIn("if isBuildingContourROI { return }", action)

    def test_controls_include_live_depth_rounding_commit_cancel_and_removal(self):
        for text in ("NSSlider", "NumberFormatter", "Round Ends", "Create ROI", "minus.circle", "xmark",
                     "controlTextDidEndEditing", "makeFirstResponder(nil)", "isDisplayedWhenStopped = false"):
            self.assertIn(text, CONTROLS)
        self.assertIn("let compact = bounds.width < 250", CONTROLS)
        self.assertIn("createButton.isEnabled = canCreate && !locked", CONTROLS)
        self.assertIn("private func removeLastContour()", VIEW)

    def test_pending_creation_cannot_undo_an_unrelated_saved_roi(self):
        toolbar = (DIRECTORY / "MetalViewerToolbarView.swift").read_text()
        self.assertIn("store.canUndo && editingMode != .createContour", toolbar)
        self.assertIn("store.canRedo && editingMode != .createContour", toolbar)
        window = (DIRECTORY / "MetalViewerWindowController.swift").read_text()
        command = declaration("private func applyROICommand(", window)
        self.assertLess(command.index("if case .undo = command { return }"), command.index("studyROIStore.undo()"))

    def test_background_distance_preparation_does_not_hold_the_cache_lock(self):
        cache = declaration("private final class MetalStudyROISurfaceMetricCache:", ROI)
        metric = declaration("func metric(for", cache)
        prepare = metric.index("let metric = MetalStudyROISurfaceMetric(field: field)")
        self.assertLess(metric.index("lock.unlock()"), prepare)
        self.assertIn("lock.lock()", metric[prepare:])
        self.assertIn("entries.firstIndex", metric[prepare:])

    def test_preview_contours_and_depth_guides_do_not_mutate_the_store(self):
        overlay = declaration("private func drawContourROIOverlay()", VIEW)
        self.assertIn("MetalStudyROIContourBuilder.segments(for: roi", overlay)
        self.assertIn("[draft.lowerDepth, draft.upperDepth]", overlay)
        self.assertIn("contourDepthLine(at: level", overlay)
        self.assertNotIn("studyROIStore", overlay)
        stroke = declaration("private func drawContourROIStroke(", VIEW)
        self.assertIn(".addClip()", stroke)
        self.assertIn("projectedScreenPoint", stroke)

    def test_project_has_no_old_files_or_new_dependency(self):
        project = (ROOT / "Horos.xcodeproj/project.pbxproj").read_text()
        project = project.replace("/* Horos/Sources/MetalViewer/", "/* ")
        for filename in ("MetalStudyROIContourSeed.swift", "MetalStudyROIContourControls.swift"):
            self.assertEqual(project.count(f"/* {filename} in Sources */"), 2)
            self.assertEqual(project.count(f"/* {filename} */"), 3)
        for old in ("ThreeWay", "Euclid", "ContourReconstruction", "XCRemoteSwiftPackageReference"):
            self.assertNotIn(old, project)
        self.assertFalse((DIRECTORY / "MetalStudyROIThreeWay.swift").exists())
        self.assertFalse((ROOT / "Horos.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved").exists())


class ContourSeedGeometryTests(unittest.TestCase):
    def setUp(self):
        self.notch = [(-6, -5), (6, -5), (6, -1), (1, -1), (1, 2), (6, 2), (6, 5), (-6, 5)]

    def test_single_contour_keeps_its_concavity_through_depth(self):
        sections = [(0, self.notch)]
        for z in (-3, 0, 4):
            self.assertGreater(implicit((4, 0, z), sections, -5, 7), 0)
            self.assertLess(implicit((-3, 0, z), sections, -5, 7), 0)
        self.assertGreater(implicit((-3, 0, 8), sections, -5, 7), 0)

    def test_rounding_changes_only_cap_edges_not_the_drawn_section(self):
        sections = [(0, self.notch)]
        for a, b in zip(self.notch, self.notch[1:] + self.notch[:1]):
            for t in (0, .25, .5, .75, 1):
                p = (a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1]), 0)
                self.assertAlmostEqual(implicit(p, sections, -5, 5), 0)
        self.assertGreater(implicit((6, -3, 5), sections, -5, 5), 0)
        self.assertAlmostEqual(implicit((6, -3, 5), sections, -5, 5, rounded=False), 0)
        self.assertLess(implicit((-3, 0, 4), sections, -5, 5), 0)

    def test_parallel_sections_interpolate_and_match_each_drawn_plane(self):
        small, large = ellipse(3, 4), ellipse(7, 8)
        sections = [(-4, small), (4, large)]
        for z, polygon in sections:
            for p in polygon[::8]:
                self.assertAlmostEqual(section_distance(p, z, sections), 0, places=6)
        self.assertAlmostEqual(section_distance((5, 0), 0, sections), 0, delta=.01)
        self.assertLess(section_distance((4, 0), 0, sections), 0)
        self.assertGreater(section_distance((6, 0), 0, sections), 0)
        for p in ((0, 0), (8, 0), (0, 8)):
            self.assertAlmostEqual(section_distance(p, -10, sections), distance(p, small))
            self.assertAlmostEqual(section_distance(p, 10, sections), distance(p, large))

    def test_winding_does_not_change_the_initial_solid(self):
        for p in ((-3, 0, 0), (4, 0, 0), (0, 4, 5), (0, 0, -6)):
            self.assertAlmostEqual(implicit(p, [(0, self.notch)], -5, 5),
                                   implicit(p, [(0, list(reversed(self.notch)))], -5, 5))

    def test_numeric_depth_repositions_center_when_needed_to_include_sections(self):
        self.assertEqual(set_depth(-.5, 70, [0], 2), (-.5, 1.5))
        lower, upper = set_depth(-10, 10, [-6, 8], 1)
        self.assertEqual((lower, upper), (-6.5, 8.5))
        self.assertEqual(upper - lower, 15)
        self.assertEqual(set_depth(-4, 6, [0], 20), (-9, 11))

    def test_oblique_patient_coordinates_preserve_the_profile_and_depth(self):
        angle, tilt = .7, .4
        u = (math.cos(angle), math.sin(angle), 0)
        v = (-math.sin(angle) * math.cos(tilt), math.cos(angle) * math.cos(tilt), math.sin(tilt))
        n = (math.sin(angle) * math.sin(tilt), -math.cos(angle) * math.sin(tilt), math.cos(tilt))
        origin = (123, -64, 20)
        for p in ((-3, 0, 2), (4, 0, 0), (0, 4, -4), (1, 2, 8)):
            world = [origin[i] + u[i] * p[0] + v[i] * p[1] + n[i] * p[2] for i in range(3)]
            recovered = tuple(sum((world[i] - origin[i]) * axis[i] for i in range(3)) for axis in (u, v, n))
            self.assertAlmostEqual(implicit(recovered, [(0, self.notch)], -5, 7), implicit(p, [(0, self.notch)], -5, 7))

    def test_quantized_thin_solid_is_nonempty_with_background_on_every_outer_face(self):
        polygon = [(-8, -.5), (8, -.5), (8, .5), (-8, .5)]
        origin, size, spacing = (-10, -2.5, -3), (81, 21, 25), .25
        foreground = []
        for z in range(size[2]):
            for y in range(size[1]):
                for x in range(size[0]):
                    p = (origin[0] + x * spacing, origin[1] + y * spacing, origin[2] + z * spacing)
                    value = implicit(p, [(0, polygon)], -1.5, 1.5)
                    byte = math.floor(min(max(.5 - value / (spacing * 2), 0), 1) * 255 + .5)
                    if byte >= 128:
                        foreground.append((x, y, z))
        self.assertTrue(foreground)
        self.assertTrue(all(0 < p[i] < size[i] - 1 for p in foreground for i in range(3)))
        self.assertLess(implicit((0, 0, 0), [(0, polygon)], -1.5, 1.5), 0)
        self.assertGreater(implicit((0, 1, 0), [(0, polygon)], -1.5, 1.5), 0)

    def test_different_contours_interpolate_without_overshooting_aligned_signed_values(self):
        sections = [(-3, self.notch), (2, ellipse(5, 4)), (8, ellipse(2, 2))]
        for p in ((0, 0), (4, 0), (-4, 3), (8, 0)):
            for z in (-2.5, 0, 1.9, 3, 6):
                left, right = (sections[0], sections[1]) if z < 2 else (sections[1], sections[2])
                t = (z - left[0]) / (right[0] - left[0])
                a, b = centroid(left[1]), centroid(right[1])
                center = tuple(x * (1 - t) + y * t for x, y in zip(a, b))
                values = tuple(distance(tuple(p[i] + c[i] - center[i] for i in range(2)), polygon)
                               for c, polygon in ((a, left[1]), (b, right[1])))
                self.assertGreaterEqual(section_distance(p, z, sections), min(values) - 1e-10)
                self.assertLessEqual(section_distance(p, z, sections), max(values) + 1e-10)

    def test_translated_parallel_contours_follow_the_object_without_a_gap(self):
        shifted = [(x + 16, y + 4) for x, y in self.notch]
        sections = [(-4, self.notch), (4, shifted)]
        for z in (-4, -2, 0, 2, 4):
            t = (z + 4) / 8
            for point in ((-3, 0), (4, 0), (0, 3)):
                p = (point[0] + 16 * t, point[1] + 4 * t)
                self.assertAlmostEqual(section_distance(p, z, sections), distance(point, self.notch), places=6)


if __name__ == "__main__":
    unittest.main()
