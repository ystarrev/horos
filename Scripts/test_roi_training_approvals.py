"""Read-only source contracts and reference cases for explicit ROI approvals.

Does not compile/run Swift, launch Horos, create patient data, or write files.
Reference cases describe lifecycle/geometry policy, not execution of the Swift
filesystem transaction or UI. Those require separate runtime verification.
"""

from dataclasses import dataclass, replace
from hashlib import sha256
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources/MetalViewer"
APPROVALS = (SOURCES / "MetalSegmentationApprovalStore.swift").read_text()
ROI = (SOURCES / "MetalStudyROI.swift").read_text()
CONTROLLER = (SOURCES / "MetalViewerWindowController.swift").read_text()
TOOLBAR = (SOURCES / "MetalViewerToolbarView.swift").read_text()
READER = (SOURCES / "SwiftDICOMReader.swift").read_text()
MODELS = (SOURCES / "MetalViewerModels.swift").read_text()
PROJECT = (ROOT / "Horos.xcodeproj/project.pbxproj").read_text()


def declaration(marker, source):
    start = source.index(marker)
    opening = source.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


EXPORT = declaration("private static func prepare(", APPROVALS)
APPROVE = declaration("func approve(", APPROVALS)
WITHDRAW = declaration("func withdraw(", APPROVALS)
PERSIST = declaration("func persist(", ROI)
NOTIFY = declaration("private func notifyChanged(", ROI)
UI = declaration("private func approveSelectedROIForTraining()", CONTROLLER)
GEOMETRY = declaration("func frameGeometryAttributes(", READER)


@dataclass(frozen=True)
class ReferenceROI:
    shape: str
    source: str = "source-a"
    volume: float = 1.0
    modified_at: int = 1

    @property
    def content(self):
        return self.shape, self.source


def effective_history(undo_states, current, provisional=False):
    if provisional:
        return []
    result = []
    for state in undo_states + [current]:
        if state is not None and (not result or result[-1].content != state.content):
            result.append(state)
    return result


def latest_status(records, withdrawn, scope, content):
    matching = [record for record in records if record[1] == scope]
    if not matching:
        return "unapproved"
    identifier, _, snapshot = matching[-1]
    if identifier in withdrawn:
        return "withdrawn"
    return "matches" if snapshot == content else "changed"


class ROITrainingApprovalTests(unittest.TestCase):
    def assert_order(self, source, *steps):
        positions = [source.index(step) for step in steps]
        self.assertEqual(positions, sorted(positions))

    def test_collection_is_explicit_and_has_backend_attestation_guards(self):
        for confirmation in ("permissionConfirmed", "complete3DReviewConfirmed", "sourceSeriesCompleteConfirmed"):
            self.assertIn(f"request.{confirmation}", APPROVE)
            self.assertLess(APPROVE.index(f"request.{confirmation}"), APPROVE.index("queue.async"))
        for field in ("reviewerID", "cohort", "labelDefinition"):
            self.assertIn(f"!request.{field}.isEmpty", APPROVE)
        for confirmation in ("permission.state == .on", "reviewed.state == .on", "complete.state == .on"):
            self.assertIn(confirmation, UI)
        self.assertIn("alert.runModal() == .alertFirstButtonReturn", UI)

    def test_autosave_remains_independent_and_unchanged(self):
        for source in (PERSIST, NOTIFY):
            self.assertNotIn("approvalStore", source)
            self.assertNotIn("trainingApprovalStore", source)
            self.assertNotIn("approve(", source)
        for expression in ("guard schedulePersistence else", "saveWorkItem?.cancel()",
                           "self.persistenceHandler?(self.persistenceSnapshot)", ".now() + 0.35"):
            self.assertIn(expression, NOTIFY)
        self.assertIn("MetalStudyROISegBridge.writeSegmentation(", PERSIST)
        self.assertNotIn("MetalStudyROISegBridge.writeSegmentation(", APPROVALS)

    def test_approval_ui_uses_exact_source_not_registration_or_frame_of_reference_fallback(self):
        self.assertIn("$0.identifier == roi.sourceSeriesIdentifier", UI)
        self.assertIn("source.expectedSourceFrameCount", UI)
        self.assertNotIn("?? context.study.series", UI)
        self.assertIn("!store.hasProvisionalEdits", UI)
        self.assertIn("store.trainingCorrectionSnapshots(for: roi.id)", UI)

    def test_multiframe_expected_count_is_not_file_count(self):
        expected = declaration("var expectedSourceFrameCount:", MODELS)
        self.assertIn('value(forKey: "numberOfFrames")', expected)
        self.assertIn("return frames.intValue", expected)
        self.assertIn("return imageObjects.count", expected)

    def test_source_and_roi_changes_are_rechecked_before_atomic_publication(self):
        self.assert_order(APPROVE, "Self.prepare(", "DispatchQueue.main.async",
                          "guard isStillCurrent(), request.sources.allSatisfy",
                          "Self.write(try Self.encoder().encode(receipt)",
                          "Self.atomicPublish(export.directory", "receipts.append(receipt)",
                          "completion(.success(destination))")
        for guard in ("context.roiStore.trainingRevision(for: roi.id) == revision",
                      "self.window?.isVisible == true", "refreshedSources == sources",
                      "current.hasSameTrainingContent(as: roi)"):
            self.assertIn(guard, UI)
        self.assertIn('root.appendingPathComponent(".pending")', EXPORT)
        self.assertIn("if !finished { try? fm.removeItem", EXPORT)

    def test_no_live_managed_objects_or_pixel_objects_cross_the_export_boundary(self):
        request = declaration("struct Request:", APPROVALS)
        self.assertIn("let roi: MetalStudyROI", request)
        self.assertIn("let sources: [SourceReference]", request)
        for forbidden in ("[DCMPix]", "NSManagedObject", ".fImage", ".checkLoad()"):
            self.assertNotIn(forbidden, APPROVALS)
        self.assertIn("metadataForExternalDecoder: true", EXPORT)
        self.assertIn("cached.sourcePath == copiedPath", EXPORT)

    def test_copies_originals_and_checks_revisions_and_hashes(self):
        self.assert_order(EXPORT, "guard source.isCurrent", "try fm.copyItem(", "checksum = try fileDigest(url)",
                          'throw Failure(message: "A source image changed during copying.")',
                          "copied[source.path] =", "let copiedPath")
        self.assertIn("request.sources.allSatisfy", EXPORT)
        self.assertIn("SHA256()", APPROVALS)
        self.assertIn("read(upToCount: 1_048_576)", APPROVALS)
        self.assertNotIn("source.path", declaration("private struct Frame:", APPROVALS))
        for artifact in ("roi.json", "correction-history.json", "labels.uint8.raw",
                         "reviewed.uint8.raw", "geometry.json"):
            self.assertIn(artifact, EXPORT)

    def test_files_are_private_and_repositories_have_exclusive_process_ownership(self):
        for expression in ("0o700", "0o600", "O_NOFOLLOW", "LOCK_EX | LOCK_NB",
                           "repositoryLock = lock", "try handle.synchronize()"):
            self.assertIn(expression, APPROVALS)
        self.assertIn("== .typeRegular", EXPORT)
        self.assertIn("== .typeDirectory", APPROVALS)
        self.assertNotIn("NSLog", APPROVALS)
        self.assertIn("O_CLOEXEC", APPROVALS)
        self.assertIn('ancestor.appendingPathComponent(".git")', APPROVALS)

    def test_flock_calls_resolve_to_the_c_function_not_the_darwin_struct(self):
        self.assertNotIn("Darwin.flock(", APPROVALS)
        for descriptor in ("initializationLock", "lock"):
            self.assertIn(f"flock({descriptor}, LOCK_EX | LOCK_NB) == 0", APPROVALS)

    def test_strict_geometry_is_opt_in_and_never_invents_training_coordinates(self):
        self.assertIn("requiringExplicitGeometry: Bool = false", GEOMETRY)
        strict = declaration("if requiringExplicitGeometry", GEOMETRY)
        for expression in ("orientationValues.count == 6", "positionValues.count == 3",
                           "patientSpacing?.count == 2", r"orientationValues.allSatisfy(\.isFinite)",
                           "simd_length(row)", "simd_length(column)", "simd_dot(row, column)"):
            self.assertIn(expression, strict)
        self.assertIn("requiringExplicitGeometry: true", EXPORT)
        for fallback in ("imageOrientationVolume", "imagePositionVolume", "imagerPixelSpacing"):
            self.assertRegex(GEOMETRY, rf"requiringExplicitGeometry \? nil : Self.numbers\([^\n]*\.{fallback}\)")

    def test_source_stack_is_identified_and_duplicate_planes_fail(self):
        for tag in ("0008,0018", "0020,000D", "0020,000E", "0020,0052", "0010,0020"):
            self.assertIn(tag, EXPORT)
        self.assertIn("study == request.roi.studyInstanceUID", EXPORT)
        self.assertIn("frameOfReference == request.roi.frameOfReferenceUID", EXPORT)
        self.assertIn("usedFrames.insert", EXPORT)
        self.assertIn("frames.sort", EXPORT)
        self.assertIn("> 0.0001", EXPORT)
        self.assertIn("sourceModality == modality", EXPORT)

    def test_labels_are_source_grid_authoring_shape_not_unedited_voxel_probabilities(self):
        self.assertIn("request.roi.implicitValue(at: world) <= 0", EXPORT)
        self.assertIn("geometry.column * (Double(y) * geometry.spacingY)", EXPORT)
        self.assertIn("geometry.row * (Double(x) * geometry.spacingX)", EXPORT)
        self.assertIn("y * frame.columns + x", EXPORT)
        self.assertNotIn("request.roi.voxelField?.probabilities", EXPORT)
        self.assertIn("known[offset] = 1", EXPORT)
        self.assertIn("mask[offset] = 1", EXPORT)
        self.assertIn("foregroundCount > 0", EXPORT)
        self.assertIn("reviewedCount > foregroundCount", EXPORT)
        self.assertIn("index > 0, index < frames.count - 1", EXPORT)

    def test_derived_volume_does_not_invalidate_an_in_flight_approval(self):
        content = declaration("private var trainingContent:", APPROVALS)
        self.assertIn("snapshot.volumeMM3 = 0", content)
        self.assertIn("snapshot.modifiedAt = Date(timeIntervalSince1970: 0)", content)
        self.assertIn("trainingRevisionByIdentifier[roi.id, default: 0] &+= 1", NOTIFY)
        self.assertIn("roi.hasSameTrainingContent(as: previous)", NOTIFY)
        self.assertNotIn("context.roiStore.revision == revision", UI)
        initial = ReferenceROI("mask")
        estimate = replace(initial, volume=3, modified_at=2)
        self.assertEqual(initial.content, estimate.content)
        self.assertNotEqual(initial.content, replace(initial, shape="edited").content)

    def test_only_effective_committed_history_is_exported(self):
        history = declaration("func trainingCorrectionSnapshots(", ROI)
        self.assertIn("hasProvisionalEdits == false", history)
        self.assertIn("undoStack.compactMap", history)
        self.assertIn("+ [current]", history)
        self.assertNotIn("redoStack", history)
        self.assertNotIn("provisionalAnchorSnapshot", history)
        a, b, c = ReferenceROI("a"), ReferenceROI("b"), ReferenceROI("c")
        self.assertEqual([x.shape for x in effective_history([a, a, b], c)], ["a", "b", "c"])
        self.assertEqual(effective_history([a, b], c, provisional=True), [])
        # After undo, the redo state c is not part of the effective history.
        self.assertEqual([x.shape for x in effective_history([a], b)], ["a", "b"])

    def test_withdrawal_is_append_only_and_never_deletes_clinical_or_training_payloads(self):
        self.assertIn('schema: "horos.seedseg.withdrawal.v1"', WITHDRAW)
        self.assertIn("withdrawn.insert(record.identifier)", WITHDRAW)
        self.assertIn("let pending = directory.appendingPathComponent", WITHDRAW)
        self.assertIn("try Self.atomicPublish(pending", WITHDRAW)
        self.assertNotIn('appendingPathComponent("approvals")', WITHDRAW)
        self.assertNotIn("roiStore.", WITHDRAW)
        self.assertIn('supersedes: latest(for: request.roi)?.identifier', APPROVE)
        self.assertEqual(APPROVALS.count("options: [.skipsHiddenFiles]"), 2)
        publish = declaration("private static func atomicPublish(", APPROVALS)
        self.assertIn("Darwin.rename(pending.path, destination.path) == 0", publish)
        self.assertNotIn("copyItem", publish)

    def test_latest_withdrawn_approval_does_not_resurrect_an_older_version(self):
        records = [("a1", "lesion", "shape1"), ("a2", "lesion", "shape2")]
        self.assertEqual(latest_status(records, set(), "lesion", "shape1"), "changed")
        self.assertEqual(latest_status(records, {"a2"}, "lesion", "shape1"), "withdrawn")
        records.append(("a3", "lesion", "shape3"))
        self.assertEqual(latest_status(records, {"a2"}, "lesion", "shape3"), "matches")
        self.assertEqual(latest_status(records, set(), "another-lesion", "shape3"), "unapproved")

    def test_patient_grouping_is_salted_and_does_not_claim_deidentification(self):
        self.assertIn('reader.firstStringValue(forTag: "0010,0021")', EXPORT)
        self.assertIn(r'"\(repository.patientSalt)|\(patientIdentity)"', EXPORT)
        self.assertIn("Original DICOM copies retain patient identifiers", UI)
        a = sha256(b"salt-a|issuer|patient").hexdigest()
        self.assertEqual(a, sha256(b"salt-a|issuer|patient").hexdigest())
        self.assertNotEqual(a, sha256(b"salt-b|issuer|patient").hexdigest())

    def test_voxel_coordinate_and_unknown_region_reference(self):
        origin, row, column, spacing = (10, 20, 30), (0, 1, 0), (0, 0, -1), (2, 3)
        x, y = 4, 5
        point = tuple(origin[i] + row[i] * x * spacing[0] + column[i] * y * spacing[1]
                      for i in range(3))
        self.assertEqual(point, (10, 28, 15))
        lower, upper = (0, 0, 0), (20, 20, 20)
        self.assertFalse(all(lo <= value <= hi for value, lo, hi in zip(point, lower, upper)))
        # Unknown is conveyed separately, not used as background in future loss.
        self.assertIn("outside reviewed.uint8.raw is unknown", APPROVALS)

    def test_review_bounds_include_manual_deformation_and_foreground_cannot_be_clipped(self):
        bounds = declaration("var trainingReviewHalfExtentMM:", APPROVALS)
        self.assertIn("zip(anchors, anchorBaselinePoints)", bounds)
        self.assertIn("fieldBound + displacement", bounds)
        self.assertIn("sqrt(3)", bounds)
        self.assertIn("request.roi.trainingReviewHalfExtentMM", EXPORT)
        self.assertIn("let toReviewEdge = simd_min", EXPORT)
        self.assertIn("roi.trainingReviewHalfExtentMM", UI)

    def test_withdrawal_targets_explicit_receipt_and_survives_clinical_roi_deletion(self):
        choices = declaration("func withdrawalChoices(", APPROVALS)
        self.assertIn("receipts.reversed().filter", choices)
        self.assertNotIn("roiStore", choices)
        self.assertIn("$0.identifier == approvalID", WITHDRAW)
        self.assertNotIn("latest(for:", WITHDRAW)
        ui = declaration("private func withdrawSelectedTrainingApproval()", CONTROLLER)
        self.assertIn("approval.selectedItem?.representedObject as? UUID", ui)
        self.assertIn("approvalID: approvalID", ui)
        self.assertNotIn("guard let roi = studyROIStore.selectedROI", ui)

    def test_project_membership_has_unique_object_ids(self):
        declarations = re.findall(r"^\s*([A-F0-9]{24}) /\*.*?\*/ = \{", PROJECT, flags=re.M)
        self.assertEqual(len(declarations), len(set(declarations)))
        for identifier in ("F4B200000001000000000010", "F4B200000002000000000010"):
            self.assertIn(identifier, declarations)
        self.assertIn("path = Horos/Sources/MetalViewer/MetalSegmentationApprovalStore.swift;", PROJECT)
        for command in ("approveForTraining", "withdrawTrainingApproval", "chooseTrainingFolder", "revealTrainingFolder"):
            self.assertIn(f"case {command}", TOOLBAR)
            self.assertIn(f"case .{command}:", CONTROLLER)


if __name__ == "__main__":
    unittest.main()
