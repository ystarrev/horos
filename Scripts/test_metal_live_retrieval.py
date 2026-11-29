"""Live query viewing and diagnostic source contracts; no app build or PACS access."""

from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
import unittest

from test_metal4_scout import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources/MetalViewer"


class MetalLiveRetrievalTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.launcher = (SOURCES / "MetalViewerLauncher.swift").read_text()
        cls.renderer = (SOURCES / "MetalViewerRenderer.swift").read_text()
        cls.pane = (SOURCES / "MetalViewerPaneView.swift").read_text()
        cls.window = (SOURCES / "MetalViewerWindowController.swift").read_text()
        cls.query = (ROOT / "Horos/Sources/QueryController.mm").read_text()
        cls.browser = (ROOT / "Horos/Sources/BrowserController.m").read_text()
        cls.benchmark = cls.launcher.split("enum MetalViewerScreenPlacement", 1)[0]

    def test_refresh_is_batched_but_cannot_wait_until_transfer_stops(self):
        schedule = self.launcher.split("private class func scheduleDatabaseRefresh", 1)[1].split("private class func clampedRefreshInterval", 1)[0]
        self.assertIn("pendingRefreshStartedAt", schedule)
        self.assertIn("maxDeferral - elapsed", schedule)
        self.assertIn("return 0.5", schedule)
        self.assertIn("return max(1, delay * 2)", schedule)
        self.assertNotIn("incomingImportCoalescingDelay", schedule)

    def test_refresh_ignores_importer_notifications_before_reading_their_objects(self):
        schedule = declaration("private class func scheduleDatabaseRefresh(for notification:", self.launcher)
        for required in ("precondition(Thread.isMainThread)", "retainedControllers.isEmpty == false",
                         "let database = notification.object as? DicomDatabase", "database.mainDatabase == nil"):
            self.assertIn(required, schedule)
            self.assertLess(schedule.index(required), schedule.index("refreshIdentifiers(from: notification)"))
        database = (ROOT / "Horos/Sources/DicomDatabase.mm").read_text()
        repost = database.split("-(void)observeIndependentDatabaseNotification:", 1)[1].split("-(BOOL)isLocal", 1)[0]
        self.assertIn("[idatabase objectsWithIDs:independentObjects]", repost)
        self.assertIn("postNotificationName:notification.name object:self userInfo:userInfo", repost)

    def test_refresh_identifier_reads_require_live_main_context_objects(self):
        identifiers = declaration("private class func refreshIdentifiers(from imageObjects:", self.launcher)
        for required in ("precondition(Thread.isMainThread)", "let context = imageObject.managedObjectContext",
                         "context.concurrencyType == .mainQueueConcurrencyType", "imageObject.isDeleted == false"):
            self.assertIn(required, identifiers)
            self.assertLess(identifiers.index(required), identifiers.index('imageObject.value(forKey: "series")'))
        for kind, key in (("series", "seriesDICOMUID"), ("study", "studyInstanceUID")):
            self.assertLess(identifiers.index(f"{kind}.managedObjectContext === context"),
                            identifiers.index(f'{kind}.value(forKey: "{key}")'))
            self.assertLess(identifiers.index(f"{kind}.isDeleted == false"),
                            identifiers.index(f'{kind}.value(forKey: "{key}")'))

    def test_refresh_identifiers_keep_all_matching_keys_without_repeated_relationship_walks(self):
        identifiers = declaration("private class func refreshIdentifiers(from imageObjects:", self.launcher)
        for key in ("objectURIs.insert", "seriesUIDs.insert", "studyUIDs.insert", "patientUIDs.insert",
                    '"seriesDICOMUID"', '"seriesInstanceUID"'):
            self.assertIn(key, identifiers)
        self.assertNotIn("value(forKeyPath:", identifiers)
        self.assertEqual(identifiers.count('imageObject.value(forKey: "series")'), 1)
        self.assertEqual(identifiers.count('series.value(forKey: "study")'), 1)

    def test_refresh_only_updates_matching_open_patient_contexts(self):
        refresh = self.launcher.split("private class func refreshOpenViewersFromDatabase", 1)[1].split("private class func refreshIdentifiers", 1)[0]
        self.assertIn("context.identifiers.intersects(importedIdentifiers) == false", refresh)
        self.assertIn("contextMatchesImportedStudies(context, identifiers: importedIdentifiers) == false", refresh)
        self.assertIn("controller.updatePatientStudy(updatedStudy)", refresh)
        self.assertIn("markScoutStudiesOpened: false", refresh)
        self.assertNotIn("makeKeyAndOrderFront", refresh)

    def test_import_invalidates_patient_groups_before_the_delayed_browser_redraw(self):
        observe = self.browser.split("-(void)_observeDatabaseAddNotification:(NSNotification*)notification", 1)[1].split("-(void)refreshAfterDatabaseImport", 1)[0]
        invalidation = "[self invalidateSamePatientStudyGroupCache]"
        self.assertIn(invalidation, observe)
        self.assertLess(observe.index("notification.object != self.database"), observe.index(invalidation))
        self.assertLess(observe.index("if (![NSThread isMainThread])"), observe.index(invalidation))
        self.assertLess(observe.index(invalidation), observe.index("performSelector:@selector(refreshAfterDatabaseImport)"))
        self.assertNotIn("[self outlineViewRefresh]", observe)
        self.assertNotIn("[self refreshAlbums]", observe)

    def test_refresh_fallback_uses_the_existing_patient_group_not_new_demographic_rules(self):
        matching = declaration("private class func contextMatchesImportedStudies(", self.launcher)
        self.assertIn("databaseRelatedStudies(for: currentStudy, browser: BrowserController.currentBrowser())", matching)
        self.assertIn("identifiers.studyUIDs.contains(studyUID)", matching)
        self.assertIn("study.managedObjectContext != nil", matching)
        self.assertNotIn("patientID", matching)
        self.assertNotIn("patientName", matching)

    @unittest.skipUnless(platform.system() == "Darwin" and shutil.which("xcrun"), "Needs the macOS Swift interpreter")
    def test_actual_refresh_routing_with_in_memory_patient_studies(self):
        methods = "\n".join(declaration(marker, self.launcher) for marker in (
            "private struct ViewerRefreshContext",
            "private struct RefreshIdentifiers",
            "private class func refreshOpenViewersFromDatabase(",
            "private class func contextMatchesImportedStudies(",
        ))
        harness = r'''
import Foundation
import CoreData
import QuartzCore

@objc(ScoutRefreshTestStudy)
final class DicomStudy: NSManagedObject {
    @NSManaged var studyInstanceUID: String?
}
final class DCMPix: NSObject {
    @objc let imageObj: NSManagedObject
    init(_ image: NSManagedObject) { imageObj = image }
}
struct TestSeries { let imageCount: Int }
struct MetalViewerStudy { let series: [TestSeries] }
final class MetalViewerWindowController {
    var refreshCount = 0
    func updatePatientStudy(_ study: MetalViewerStudy) { refreshCount += 1 }
}
final class BrowserController {
    static var groups: [NSManagedObjectID: [DicomStudy]] = [:]
    static var queriedStudies: [NSManagedObjectID] = []
    static func currentBrowser() -> BrowserController? { nil }
}
enum MetalViewerRetrievalBenchmark {
    static func recordRefresh(frames: [DCMPix], imageCount: Int,
                              buildDuration: Double, applyDuration: Double) {}
}
final class RefreshHarness {
    static var retainedControllers: [MetalViewerWindowController] = []
    static var refreshContexts: [ObjectIdentifier: [ViewerRefreshContext]] = [:]
    static func databaseRelatedStudies(for study: DicomStudy, browser: BrowserController?) -> [DicomStudy] {
        BrowserController.queriedStudies.append(study.objectID)
        return BrowserController.groups[study.objectID] ?? [study]
    }
    static func buildStudy(from frames: [DCMPix], fallbackTitle: String,
                           forceDynamicInterpretation: Bool, markScoutStudiesOpened: Bool) -> MetalViewerStudy {
        precondition(!markScoutStudiesOpened)
        return MetalViewerStudy(series: [TestSeries(imageCount: frames.count)])
    }
''' + methods.replace("private ", "") + r'''
}

let studyEntity = NSEntityDescription()
studyEntity.name = "Study"
studyEntity.managedObjectClassName = NSStringFromClass(DicomStudy.self)
let uid = NSAttributeDescription()
uid.name = "studyInstanceUID"
uid.attributeType = .stringAttributeType
studyEntity.properties = [uid]
let seriesEntity = NSEntityDescription()
seriesEntity.name = "Series"
seriesEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
let imageEntity = NSEntityDescription()
imageEntity.name = "Image"
imageEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
func relationship(_ name: String, to destination: NSEntityDescription) -> NSRelationshipDescription {
    let value = NSRelationshipDescription()
    value.name = name
    value.destinationEntity = destination
    value.minCount = 0
    value.maxCount = 1
    value.isOptional = true
    return value
}
seriesEntity.properties = [relationship("study", to: studyEntity)]
imageEntity.properties = [relationship("series", to: seriesEntity)]
let model = NSManagedObjectModel()
model.entities = [studyEntity, seriesEntity, imageEntity]
let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
context.persistentStoreCoordinator = coordinator
func frame(_ uid: String) -> (DicomStudy, DCMPix) {
    let study = DicomStudy(entity: studyEntity, insertInto: context)
    study.studyInstanceUID = uid
    let series = NSManagedObject(entity: seriesEntity, insertInto: context)
    series.setValue(study, forKey: "study")
    let image = NSManagedObject(entity: imageEntity, insertInto: context)
    image.setValue(series, forKey: "series")
    return (study, DCMPix(image))
}
let (original, originalFrame) = frame("old-study")
let (retrieved, _) = frame("new-study")
let (unrelated, unrelatedFrame) = frame("other-patient-study")
try context.save()
BrowserController.groups = [original.objectID: [original, retrieved], unrelated.objectID: [unrelated]]
typealias IDs = RefreshHarness.RefreshIdentifiers
func ids(_ study: String, _ patient: String) -> IDs {
    var value = IDs()
    value.studyUIDs = [study]
    value.patientUIDs = [patient]
    return value
}
let originalIDs = ids("old-study", "old-name-derived-patient")
let unrelatedIDs = ids("other-patient-study", "other-patient")
let originalContext = RefreshHarness.ViewerRefreshContext(frames: [originalFrame], fallbackTitle: "A",
    identifiers: originalIDs, forceDynamicInterpretation: false)
let otherContext = RefreshHarness.ViewerRefreshContext(frames: [unrelatedFrame], fallbackTitle: "B",
    identifiers: unrelatedIDs, forceDynamicInterpretation: false)
let first = MetalViewerWindowController()
let second = MetalViewerWindowController()
RefreshHarness.retainedControllers = [first, second]
RefreshHarness.refreshContexts = [ObjectIdentifier(first): [originalContext], ObjectIdentifier(second): [otherContext]]

// Different DICOM patient UID, but the database groups both studies together.
let newIDs = ids("new-study", "new-name-derived-patient")
precondition(!originalIDs.intersects(newIDs))
RefreshHarness.refreshOpenViewersFromDatabase(matching: newIDs)
precondition(first.refreshCount == 1 && second.refreshCount == 0)

// Exact matches keep the fast path; unrelated imports leave both viewers alone.
BrowserController.queriedStudies = []
RefreshHarness.refreshOpenViewersFromDatabase(matching: originalIDs)
precondition(first.refreshCount == 2 && second.refreshCount == 0)
precondition(!BrowserController.queriedStudies.contains(original.objectID))
RefreshHarness.refreshOpenViewersFromDatabase(matching: ids("unknown-study", "unknown-patient"))
precondition(first.refreshCount == 2 && second.refreshCount == 0)

// Unscoped notifications still refresh all open viewers.
RefreshHarness.refreshOpenViewersFromDatabase(matching: nil)
precondition(first.refreshCount == 3 && second.refreshCount == 1)

// Each patient lane is matched independently in a two-patient viewer.
RefreshHarness.retainedControllers = [first]
RefreshHarness.refreshContexts[ObjectIdentifier(first)] = [originalContext, otherContext]
RefreshHarness.refreshOpenViewersFromDatabase(matching: unrelatedIDs)
precondition(first.refreshCount == 4)

// Empty identifiers, missing anchors, and deleted studies cannot fuzzy-match.
precondition(!RefreshHarness.contextMatchesImportedStudies(originalContext, identifiers: IDs()))
let missing = RefreshHarness.ViewerRefreshContext(frames: [], fallbackTitle: "Missing",
    identifiers: originalIDs, forceDynamicInterpretation: false)
precondition(!RefreshHarness.contextMatchesImportedStudies(missing, identifiers: newIDs))
context.delete(retrieved)
precondition(!RefreshHarness.contextMatchesImportedStudies(originalContext, identifiers: newIDs))
context.delete(original)
precondition(!RefreshHarness.contextMatchesImportedStudies(originalContext, identifiers: newIDs))
print("Planar scout refresh routing checks passed")
'''
        swift = subprocess.check_output(["xcrun", "--find", "swift-frontend"], text=True).strip()
        sdk = subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip()
        with tempfile.TemporaryDirectory(prefix="horos-scout-refresh-") as folder:
            source = Path(folder) / "ScoutRefresh.swift"
            source.write_text(harness)
            subprocess.run([swift, "-interpret", "-swift-version", "5", "-sdk", sdk,
                            "-module-cache-path", "/tmp/horos-frame-module-cache", str(source)],
                           check=True, timeout=60)

    def test_2d_update_keeps_existing_view_and_interactions(self):
        refresh = self.pane.split("func refreshAfterDatabaseUpdate", 1)[1].split("override func mouseDown", 1)[0]
        inplace = refresh.split("if displayMode == .stack2D", 1)[1].split("let preservedDisplayMode", 1)[0]
        self.assertIn("dynamicSequence == nil", inplace)
        self.assertIn("overlaySeries == nil, overlayForRefresh == nil", inplace)
        self.assertIn("metalView.display(pixList: updatedSeries.loadedPixList(), preservingDisplayedImage: true)", inplace)
        self.assertNotIn("display(series:", inplace)
        binding = refresh.split("guard primaryImageCountChanged", 1)[0]
        self.assertIn("windowLevelStateDidChange = { [weak updatedSeries]", binding)
        self.assertIn("transferFunctionStateDidChange = { [weak updatedSeries]", binding)
        self.assertIn("overlayWindowLevelStateDidChange = { [weak overlayForRefresh]", binding)

    def test_slice_identity_survives_insertion_before_current_slice(self):
        update = self.renderer.split("func setPixList(", 1)[1].split("func setDisplayMode", 1)[0]
        self.assertIn("preservingDisplayedImage: Bool = false", update)
        self.assertIn("$0.srcFile == previousPix?.srcFile && $0.frameNo == previousPix?.frameNo", update)
        self.assertIn("currentSliceIndex = matchingSliceIndex ??", update)
        self.assertLess(update.index("currentSliceIndex ="), update.index("loadSlice(at:"))
        for reset in ("zoomScale =", "panOffset =", "stackRotationRadians ="):
            self.assertNotIn(reset, update)

    def test_incoming_images_do_not_reset_window_level(self):
        update = self.window.split("private func updateStudy(", 1)[1].split("context.study = study", 1)[0]
        self.assertIn("series.windowLevelState = previousSeries.windowLevelState", update)
        self.assertNotIn("MetalViewerWindowLevelState()", update)

    def test_initial_frame_cache_is_not_reused_for_growing_series(self):
        self.assertIn("filteredFramesForSeries.count == sortedImages.count ? filteredFramesForSeries : []", self.launcher)

    def test_query_benchmark_starts_before_retrieve_and_records_availability(self):
        action = self.query.split("- (void)retrieveAndViewItem:(id)item\n{", 1)[1].split("- (void)queryOutlineView:", 1)[0]
        self.assertLess(action.index("beginWithStudyUID:"), action.index("[self retrieve:"))
        self.assertIn("localImagesAvailableWithStudyUID:", self.query)
        self.assertIn("lookupDuration: CFAbsoluteTimeGetCurrent() - lookupStarted", self.query)
        self.assertIn("transferFinishedWithStudyUID:", self.query)

    def test_benchmark_has_bounded_non_identifying_console_output(self):
        self.assertIn("UUID().uuidString.prefix(8)", self.benchmark)
        self.assertIn("sessions.count >= 32", self.benchmark)
        self.assertIn("CACurrentMediaTime() - 900", self.benchmark)
        self.assertIn("session.refreshCount < 120", self.benchmark)
        self.assertIn('object(forKey: "HorosQueryViewerBenchmark")', self.benchmark)
        for call in self.benchmark.split("NSLog(")[1:]:
            arguments = call.split(")", 1)[0]
            for identifier in ("studyUID", "seriesUID", "patient", "srcFile"):
                self.assertNotIn(identifier, arguments)

    def test_benchmark_measures_presentation_not_command_submission(self):
        track = self.renderer.split("private func trackRetrievalPresentation", 1)[1].split("func draw(in", 1)[0]
        self.assertIn("drawable.addPresentedHandler", track)
        self.assertIn("presented.presentedTime", track)
        self.assertIn("DispatchQueue.main.async", track)
        self.assertIn("if timestamp > 0 { report(timestamp) }", track)
        self.assertEqual(self.renderer.count("trackRetrievalPresentation(of: drawable, options: options)"), 1)
        for operation in ("draw.planar", "draw.mpr", "draw.mpr3D"):
            self.assertIn(f'submitDisplayFrame(frame, drawable: drawable, view: view, operation: "{operation}"', self.renderer)
        self.assertIn('session.recordedStages.insert(stage).inserted', self.benchmark)

    def test_benchmark_separates_draw_scheduling_from_gpu_completion_and_presentation(self):
        for stage in ("first_draw_attempt", "draw_waiting_for_texture", "draw_waiting_for_drawable",
                      "first_drawable_ready", "first_submitted", "first_command_completed",
                      "first_command_failed", "first_unpresented_drawable"):
            self.assertIn(f'"{stage}"', self.renderer)
        track = self.renderer.split("private func trackRetrievalPresentation", 1)[1].split("func draw(in", 1)[0]
        self.assertIn("options.addFeedbackHandler", track)
        self.assertIn("feedback.error == nil", track)
        self.assertNotIn("waitUntilCompleted", track)
        self.assertIn('timestampHandler("first_presented", frames: frames)', self.benchmark)

    def test_benchmark_separates_initial_work_and_live_refresh_work(self):
        for stage in ("launcher_enter", "window_created", "window_shown", "initial_scout_build", "initial_scout_apply"):
            self.assertIn(f'mark("{stage}"', self.launcher)
        self.assertIn('mark("first_slice_ready"', self.renderer)
        self.assertIn('mark("volume_ready"', self.renderer)
        self.assertIn("buildDuration: applyStarted - buildStarted", self.launcher)
        self.assertIn("applyDuration: CACurrentMediaTime() - applyStarted", self.launcher)

    def test_blend_glass_width_is_determined_by_its_contents(self):
        self.assertNotIn("overlayBlendGlassView.widthAnchor.constraint(equalToConstant:", self.pane)
        self.assertIn("overlayBlendSlider.widthAnchor.constraint(equalToConstant: 180)", self.pane)
        self.assertIn("copyAnimatedGIFButton.widthAnchor.constraint(equalToConstant: 30)", self.pane)


if __name__ == "__main__":
    unittest.main()
