"""Read-only source and nib contracts. Does not build, compile, or access a database.

Interactive follow-up: scroll/sort/expand results during retrieval, switch databases,
check local comments and availability tooltips, close/reopen the window, and exercise
single-click highlights, double-click retrieve/view, disclosure, and retrieve buttons.
"""

from pathlib import Path
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]


def method(source, signature):
    return source.split(signature + "\n{", 1)[1].split("\n- (", 1)[0]


class QueryOutlineMigrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = (ROOT / "Horos/Sources/QueryController.mm").read_text()
        cls.view = (ROOT / "Horos/Sources/QueryOutlineView.m").read_text()
        cls.cells = cls.view.split("@implementation HorosQueryOutlineCellView", 1)[1].split("@end", 1)[0]
        cls.outline = cls.view.split("@implementation QueryOutlineView", 1)[1]
        cls.nib = ET.parse(ROOT / "Horos/Resources/Base.lproj/Query.xib")
        cls.worker = cls.source.split("static NSDictionary *HorosQueryAvailabilitySnapshots(", 1)[1].split("@interface QueryController", 1)[0]

    def test_only_results_outline_is_migrated_and_columns_are_preserved(self):
        results = self.nib.find(".//tableView[@id='319']")
        self.assertEqual(results.get("viewBased"), "YES")
        self.assertEqual(results.get("customClass"), "QueryOutlineView")
        self.assertEqual([c.get("identifier") for c in results.findall("./tableColumns/tableColumn")], [
            "name", "Button", "patientID", "birthdate", "theDescription", "modality",
            "numberImages", "date", "time", "calledAET", "accessionNumber", "comment",
            "serverComment", "institutionName", "performingPhysician", "referringPhysician",
        ])
        self.assertEqual(results.find("./connections/outlet[@property='dataSource']").get("destination"), "-2")
        self.assertEqual(results.find("./connections/outlet[@property='delegate']").get("destination"), "-2")
        self.assertTrue(self.nib.findall(".//tableView[@id='696']//textFieldCell") or
                        any(t.findall(".//*[@key='dataCell']") for t in self.nib.findall(".//tableView") if t is not results))

    def test_view_based_columns_keep_interface_builder_serialization_metadata(self):
        results = self.nib.find(".//tableView[@id='319']")
        columns = results.findall("./tableColumns/tableColumn")
        for column in columns:
            with self.subTest(column=column.get("identifier")):
                self.assertIsNotNone(column.find("./tableHeaderCell[@key='headerCell']"))
                self.assertIsNotNone(column.find("./textFieldCell[@key='dataCell']"))
        self.assertEqual(len(results.findall(".//*[@key='dataCell']")), len(columns))

    def test_views_are_reused_without_legacy_display_callbacks(self):
        creation = method(self.source, "- (NSView *)outlineView:(NSOutlineView *)sender viewForTableColumn:(NSTableColumn *)column item:(id)item")
        self.assertIn("makeViewWithIdentifier:identifier owner:self", creation)
        self.assertIn("if (!cell)", creation)
        self.assertIn("configureQueryCell:cell column:column item:item", creation)
        for legacy in ("willDisplayCell:", "toolTipForCell:", "objectValueForTableColumn:", "setDataCell:", '"ImageAndTextCell.h"'):
            self.assertNotIn(legacy, self.source)

    def test_rendering_reads_snapshots_and_never_queries_core_data(self):
        render = method(self.source, "- (void)configureQueryCell:(HorosQueryOutlineCellView *)cell column:(NSTableColumn *)column item:(id)item")
        lookup = method(self.source, "- (NSDictionary *)cachedQueryAvailabilityForItem:(id)item")
        for body in (render, lookup):
            for forbidden in ("executeFetchRequest:", "localStudy:", "localSeries:", "refreshObject:", "localFileCountForQueryObject:", "independentContext"):
                self.assertNotIn(forbidden, body)
        self.assertIn('value = snapshot[@"comment"]', render)
        self.assertIn("availabilityPercentageForQueryObject:item", render)

    def test_background_fetch_batches_uids_in_an_independent_context(self):
        for required in ("[database independentContext]", "N2PerformManagedObjectContextBlockAndWait(context",
                         'studyInstanceUID IN %@', 'fetch.relationshipKeyPathsForPrefetching = @[@"series"]',
                         '@"rawNoFiles"', '@"noFiles"', '@"comment"', '[[snapshots copy] autorelease]'):
            self.assertIn(required, self.worker)
        for forbidden in ("outlineView", "currentBrowser", "DCMTKQueryNode", "refreshObject:", "self"):
            self.assertNotIn(forbidden, self.worker)
        self.assertIn("queryAvailabilityQueue.maxConcurrentOperationCount = 1", self.source)
        load = method(self.source, "- (void)loadPendingQueryAvailability")
        self.assertIn("if (keys.count > 64)", load)
        self.assertIn("NSMakeRange(0, 64)", load)
        self.assertLess(load.index("addOperationWithBlock:"), load.index("HorosQueryAvailabilitySnapshots(database"))
        self.assertLess(load.index("HorosQueryAvailabilitySnapshots(database"), load.index("dispatch_async(dispatch_get_main_queue()"))

    def test_requests_are_coalesced_and_completed_snapshots_are_generation_checked(self):
        lookup = method(self.source, "- (NSDictionary *)cachedQueryAvailabilityForItem:(id)item")
        for required in ("inFlightAvailabilityKeys containsObject:key", "!pendingAvailabilityRequests[key]",
                         'snapshot[@"revision"]', "afterDelay:0"):
            self.assertIn(required, lookup)
        load = method(self.source, "- (void)loadPendingQueryAvailability")
        self.assertIn("generation != queryAvailabilityGeneration || queryAvailabilityClosed", load)
        self.assertIn("database != [BrowserController currentBrowser].database", load)
        self.assertLess(load.index("generation != queryAvailabilityGeneration"), load.index("queryAvailabilityCache[key] = snapshot"))
        self.assertIn("revision == queryAvailabilityRevision ? changed : nil", load)
        self.assertIn("[[queryAvailabilityCache[key] retain] autorelease]", load)

    def test_invalidations_cover_replacement_database_retrieval_and_close(self):
        reset = method(self.source, "- (void)resetQueryAvailabilityCache")
        for required in ("queryAvailabilityGeneration++", "cancelAllOperations", "removeAllObjects"):
            self.assertIn(required, reset)
        replacement = method(self.source, "- (void) refreshList: (NSArray*) l autoExpandSmallResults:(BOOL)autoExpandSmallResults")
        self.assertIn("[self resetQueryAvailabilityCache]", replacement)
        self.assertIn("name:OsirixActiveLocalDatabaseDidChangeNotification", self.source)
        close = method(self.source, "- (void)windowWillClose:(NSNotification *)notification")
        self.assertIn("queryAvailabilityClosed = YES", close)
        self.assertIn("[self resetQueryAvailabilityCache]", close)
        reopen = method(self.source, "- (void) windowDidBecomeKey:(NSNotification *)notification")
        self.assertIn("queryAvailabilityClosed = NO", reopen)
        retrieve = method(self.source, "- (void) performRetrieve:(NSArray*) array")
        self.assertGreaterEqual(retrieve.count("[self refreshQueryAvailability]"), 3)
        self.assertNotIn("reloadItem:", retrieve)

    def test_publication_updates_only_existing_visible_cells(self):
        update = method(self.source, "- (void)refreshVisibleQueryCellsForKeys:(NSSet *)keys")
        for required in ("rowsInRect:outlineView.visibleRect", "[keys containsObject:key]", "makeIfNecessary:NO"):
            self.assertIn(required, update)
        for forbidden in ("reloadData", "reloadItem:", "expandItem:", "selectRow", "scrollRow"):
            self.assertNotIn(forbidden, update)
        refresh = method(self.source, "- (void) executeRefresh: (id) sender")
        self.assertNotIn("reloadData", refresh)
        self.assertIn("queryRefreshScheduled = NO", refresh)

    def test_status_images_are_bounded_cached_and_not_rounded_up(self):
        images = method(self.source, "- (NSImage *)queryAvailabilityImageForPercentage:(float)percentage")
        self.assertIn("dispatch_once", images)
        self.assertIn("MIN(100, (NSInteger)(percentage * 100))", images)
        self.assertIn("if (!image)", images)
        self.assertIn("images[key] = image", images)

    def test_input_and_presentation_are_preserved_across_reuse(self):
        hit = method(self.view, "- (NSView *)hitTest:(NSPoint)point")
        self.assertIn("hit == _retrieveButton", hit)
        self.assertIn("return outline ?: hit", hit)
        action = method(self.source, "- (void) retrieveClick:(id)sender")
        self.assertIn("rowForView:sender", action)
        self.assertNotIn("tag", action)
        for required in ("label.editable = NO", "label.selectable = NO", "NSImageOnly", "setAccessibilityLabel:",
                         "[super layout]", "queryOutlineViewNeedsPresentationUpdate:"):
            self.assertIn(required, self.view)
        render = method(self.source, "- (void)configureQueryCell:(HorosQueryOutlineCellView *)cell column:(NSTableColumn *)column item:(id)item")
        for required in ("cell.queryBackgroundColor = nil", "cell.imageView.image = nil", "cell.textField.toolTip = nil",
                         "queryNumberFormatter stringFromNumber:", "queryTimeFormatter : queryDateFormatter",
                         "NSLineBreakByTruncatingMiddle", "displaySamePatientWithColorBackground", "seriesHighlightMatchesItem:item"):
            self.assertIn(required, render)

    def test_button_title_uses_cache_but_actual_retrieval_rechecks_database(self):
        title = method(self.source, "- (void)updateRetrieveSelectedSeriesButtonTitle")
        self.assertIn("cachedQueryAvailabilityForItem:item", title)
        self.assertNotIn("seriesSelectedForRetrieve", title)
        action = method(self.source, "- (NSArray *)seriesSelectedForRetrieve")
        self.assertIn("queryItemNeedsRetrieve: item", action)
        fresh = method(self.source, "- (NSArray*) localStudy:(id) item context: (NSManagedObjectContext*) context")
        self.assertIn('studyInstanceUID == %@', fresh)
        self.assertIn("request.fetchLimit = 1", fresh)
        for obsolete in ("studyArrayInstanceUID", "studyArrayID", "computeStudyArrayInstanceUID", "afterDelayRefresh"):
            self.assertNotIn(obsolete, self.source)

    def test_highlights_use_matched_system_colors_instead_of_fixed_yellow_and_black(self):
        render = method(self.source, "- (void)configureQueryCell:(HorosQueryOutlineCellView *)cell column:(NSTableColumn *)column item:(id)item")
        for required in ("NSColor.selectedContentBackgroundColor", "NSColor.alternateSelectedControlTextColor",
                         "NSColor.unemphasizedSelectedContentBackgroundColor", "NSColor.unemphasizedSelectedTextColor",
                         "self.window.isKeyWindow && self.window.firstResponder == outlineView"):
            self.assertIn(required, render)
        for fixed in ("colorWithCalibratedRed:", "NSColor.lightGrayColor", "NSColor.blackColor"):
            self.assertNotIn(fixed, render)
            self.assertNotIn(fixed, self.view)

    def test_native_selection_keeps_its_own_background_and_matching_text(self):
        color = method(self.view, "- (void)updateQueryTextColor")
        self.assertIn("!nativeSelection && _queryBackgroundColor && _queryTextColor", color)
        self.assertIn("NSColor.alternateSelectedControlTextColor", color)
        self.assertIn("NSColor.unemphasizedSelectedTextColor", color)
        drawing = method(self.cells, "- (void)updateLayer")
        self.assertIn("[self hasNativeRowSelection] ? nil : _queryBackgroundColor", drawing)
        self.assertIn("background ?: NSColor.clearColor", drawing)
        style = method(self.view, "- (void)setBackgroundStyle:(NSBackgroundStyle)style")
        self.assertIn("[self updateQueryTextColor]", style)
        self.assertIn("self.needsDisplay = YES", style)

    def test_highlights_refresh_with_focus_system_colors_and_appearance(self):
        for callback in ("- (BOOL)becomeFirstResponder", "- (BOOL)resignFirstResponder",
                         "- (void)querySystemColorsDidChange:(NSNotification *)notification",
                         "- (void)viewDidChangeEffectiveAppearance"):
            self.assertIn("[self schedulePresentationUpdate]", method(self.outline, callback))
        self.assertIn("name:NSSystemColorsDidChangeNotification", self.view)
        self.assertIn("[self refreshVisibleQueryCellsForKeys:nil]",
                      method(self.source, "- (void)windowDidResignKey:(NSNotification *)notification"))

    def test_cell_reuse_resets_both_highlight_colors(self):
        render = method(self.source, "- (void)configureQueryCell:(HorosQueryOutlineCellView *)cell column:(NSTableColumn *)column item:(id)item")
        self.assertIn("cell.queryBackgroundColor = nil", render)
        self.assertIn("cell.queryTextColor = nil", render)
        setter = method(self.view, "- (void)setQueryTextColor:(NSColor *)color")
        self.assertIn("[_queryTextColor release]", setter)
        self.assertIn("_queryTextColor = [color retain]", setter)

    def test_highlight_background_is_a_bounded_layer_not_a_repaint_rectangle(self):
        initialization = method(self.cells, "- (instancetype)initWithFrame:(NSRect)frame retrieveButton:(BOOL)hasButton")
        for required in ("self.clipsToBounds = YES", "self.wantsLayer = YES",
                         "self.canDrawSubviewsIntoLayer = NO",
                         "NSViewLayerContentsRedrawOnSetNeedsDisplay"):
            self.assertIn(required, initialization)
        self.assertIn("return YES", method(self.cells, "- (BOOL)wantsUpdateLayer"))
        drawing = method(self.cells, "- (void)updateLayer")
        self.assertIn("self.layer.backgroundColor =", drawing)
        self.assertNotIn("drawRect:", self.cells)
        self.assertNotIn("NSRectFill", self.cells)

    def test_layer_updates_do_not_mutate_text_or_layout_during_rendering(self):
        drawing = method(self.cells, "- (void)updateLayer")
        for forbidden in ("updateQueryTextColor", "textColor =", "stringValue =", "frame =", "needsLayout ="):
            self.assertNotIn(forbidden, drawing)

    def test_reused_cells_refresh_colors_after_attachment_and_appearance_changes(self):
        for callback in ("- (void)viewDidMoveToSuperview", "- (void)viewDidChangeEffectiveAppearance"):
            body = method(self.cells, callback)
            self.assertIn("[self updateQueryTextColor]", body)
            self.assertIn("self.needsDisplay = YES", body)

    def test_localizer_matching_is_retained(self):
        for required in ('@"LOCALIZER"', '@"seriesDICOMUID"', '@"localizer"', '@"localiser"', '@"seriesDescription"'):
            self.assertIn(required, self.worker)


if __name__ == "__main__":
    unittest.main()
