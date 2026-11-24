"""Read-only source/XIB contracts. Never builds, compiles, or starts the app.

Interactive follow-up: horizontal/two-line history, small/regular/large fonts,
sidebar resizing, light/dark appearances, active/inactive selections, empty study
names, long descriptions/counts, local open, remote retrieve, keyboard selection,
incoming-image counts, local/remote replacement, patient/database switches, and
date-format changes. Verify the table header and visibility preferences too.
"""

from pathlib import Path
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]


def method(source, signature):
    return source.split(signature + "\n{", 1)[1].split("\n- (", 1)[0].split("\n-(", 1)[0]


class ComparativeHistoryMigrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.browser = (ROOT / "Horos/Sources/BrowserController.m").read_text()
        cls.header = (ROOT / "Horos/Sources/ComparativeCell.h").read_text()
        cls.views = (ROOT / "Horos/Sources/ComparativeCell.mm").read_text()
        cls.cell = cls.views.split("@implementation HorosComparativeHistoryCellView", 1)[1].split("@end", 1)[0]
        cls.configure = cls.cell.split("- (void)configureWithStudyName:", 1)[1].split("\n- (", 1)[0]
        cls.proxy = cls.browser.split("@implementation HorosComparativeHistoryDelegate", 1)[1].split("@end", 1)[0]
        cls.sidebar = (ROOT / "Horos/Sources/PrettyCell.mm").read_text()
        cls.nib = ET.parse(ROOT / "Horos/Resources/Base.lproj/MainMenu.xib")
        cls.render = method(cls.browser, "- (void)configureComparativeHistoryCell:(HorosComparativeHistoryCellView *)cell row:(NSInteger)row")

    def test_nib_preserves_metadata_connections_and_native_selection(self):
        table = self.nib.find(".//tableView[@id='14724']")
        for key, value in (("viewBased", "YES"), ("customClass", "HorosBrowserSidebarTableView"),
                           ("selectionHighlightStyle", "sourceList"), ("multipleSelection", "NO"),
                           ("emptySelection", "NO"), ("columnReordering", "NO"), ("headerView", "14721")):
            self.assertEqual(table.get(key), value)
        column = table.find("./tableColumns/tableColumn[@id='14725']")
        self.assertEqual(column.get("identifier"), "Cell")
        self.assertEqual(column.get("editable"), "NO")
        self.assertIsNotNone(column.find("./*[@key='dataCell'][@id='14726']"))
        self.assertEqual(column.find("./tableHeaderCell").get("title"), "History")
        for role in ("dataSource", "delegate"):
            self.assertEqual(table.find(f"./connections/outlet[@property='{role}']").get("destination"), "898")
        ids = {node.get("id") for node in self.nib.iter() if node.get("id")}
        for node in self.nib.iter():
            for attribute in ("destination", "reference", "firstItem", "secondItem", "previousBinding"):
                if node.get(attribute): self.assertIn(node.get(attribute), ids)

    def test_delegate_is_scoped_and_forwards_existing_selection(self):
        self.assertIn("comparativeHistoryViewForTable:table column:column row:row", self.proxy)
        self.assertIn("[_browser tableViewSelectionDidChange:notification]", self.proxy)
        self.assertIn("[_browser refreshComparativeHistoryViews]", self.proxy)
        self.assertNotIn("albumSidebarViewForTable:", self.proxy)
        implementation = self.browser.split("@implementation BrowserController\n", 1)[1]
        self.assertNotIn("tableView:(NSTableView *)table viewForTableColumn:", implementation)

    def test_history_reuses_views_without_replacing_other_table_renderers(self):
        creation = method(self.browser, "- (NSView *)comparativeHistoryViewForTable:(NSTableView *)table column:(NSTableColumn *)column row:(NSInteger)row")
        for required in ("table != comparativeTable", "!_database", "row < 0", "row >= (NSInteger)comparativeStudies.count",
                         'makeViewWithIdentifier:@"BrowserComparativeHistory"', "if (!cell)",
                         "HorosComparativeHistoryCellView alloc", "configureComparativeHistoryCell:cell row:row"):
            self.assertIn(required, creation)
        self.assertNotIn("ComparativeCell alloc", self.browser)
        self.assertNotIn("willDisplayCell:(NSButtonCell*)", self.browser)

    def test_startup_and_teardown_preserve_native_controls(self):
        for required in ("_comparativeHistoryDelegate = [[HorosComparativeHistoryDelegate alloc] initWithBrowser:self]",
                         "[comparativeTable setDelegate:_comparativeHistoryDelegate]", "[comparativeTable setTarget:self]",
                         "[comparativeTable setDoubleAction: @selector(doubleClickComparativeStudy:)]",
                         "comparativeTable.gridStyleMask = NSTableViewSolidHorizontalGridLineMask",
                         "comparativeTable.gridColor = NSColor.separatorColor"):
            self.assertIn(required, self.browser)
        setup = self.browser.split("_comparativeHistoryDelegate = [[HorosComparativeHistoryDelegate alloc]", 1)[1].split("[self initContextualMenus]", 1)[0]
        self.assertIn("[comparativeTable reloadData]", setup)
        dealloc = method(self.browser, "-(void)dealloc")
        self.assertIn("if (comparativeTable.delegate == _comparativeHistoryDelegate) comparativeTable.delegate = nil", dealloc)
        self.assertIn("[_comparativeHistoryDelegate release]", dealloc)

    def test_all_metadata_and_local_remote_font_semantics_remain(self):
        for required in ("id study = comparativeStudies[row]", "[study studyName]", "[study modality]", "[study date]",
                         "[NSUserDefaults dateFormatter]", "abs([[study numberOfImages] intValue])",
                         "N2LocalizedSingularPluralCount", 'NSLocalizedString(@"image", nil)', 'NSLocalizedString(@"images", nil)',
                         "[study isKindOfClass:DicomStudy.class]", "[NSFont boldSystemFontOfSize:size]",
                         "[NSFont fontWithName:DISTANTSTUDYFONT size:size]", "[NSFont systemFontOfSize:size]",
                         '@"dbComparativeFont"', '@"comparativeLineSpace"', "horizontalHistory:gHorizontalHistory"):
            self.assertIn(required, self.render)
        for forbidden in ("executeFetchRequest:", "childrenArray:", "imageSeries", "series.images", "checkLoad", "retrieveComparativeStudy:"):
            self.assertNotIn(forbidden, self.render)

    def test_reuse_resets_fields_tooltips_and_unnamed_state(self):
        for required in ("_unnamed = name.length == 0", 'NSLocalizedString(@"Unnamed", nil)',
                         'dateText ?: @""', 'modality ?: @""', 'imageCountText ?: @""', "field.font = font",
                         "_horizontalHistory = horizontalHistory", "_lineSpacing = lineSpacing"):
            self.assertIn(required, self.configure)
        self.assertIn('name = modality = dateText = imageCountText = @""', self.render)
        self.assertIn('cell.toolTip = distant ? NSLocalizedString(@"Double-Click to retrieve", nil) : nil', self.render)
        self.assertIn("field.toolTip = cell.toolTip", self.render)
        self.assertNotIn("toolTipForCell:", self.browser)

    def test_presentation_refresh_updates_only_existing_visible_rows(self):
        refresh = method(self.browser, "- (void)refreshComparativeHistoryViews")
        for required in ("rowsInRect:comparativeTable.visibleRect", "NSNotFound", "comparativeStudies.count",
                         "makeIfNecessary:NO", "configureComparativeHistoryCell:cell row:row"):
            self.assertIn(required, refresh)
        for forbidden in ("reloadData", "selectRow", "scrollRow", "setDatabase", "setComparativeStudies", "executeFetchRequest:"):
            self.assertNotIn(forbidden, refresh)
        self.assertIn("[self refreshComparativeHistoryViews]", method(self.browser, "- (void) setDBDate"))
        self.assertIn("@selector(updateSidebarPresentation)", self.sidebar)
        self.assertIn("- (void)setRowHeight:(CGFloat)height { [super setRowHeight:height]; [self schedulePresentationUpdate]; }", self.sidebar)
        self.assertIn("- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self schedulePresentationUpdate]; }", self.sidebar)

    def test_native_fields_and_system_colors_prevent_selection_overpainting(self):
        for required in ("field.editable = NO", "field.selectable = NO", "field.bordered = NO", "field.drawsBackground = NO",
                         "field.usesSingleLineMode = YES", "self.clipsToBounds = YES", "self.canDrawSubviewsIntoLayer = NO",
                         "NSColor.labelColor", "NSColor.secondaryLabelColor", "NSColor.alternateSelectedControlTextColor",
                         "NSColor.unemphasizedSelectedTextColor", "_unnamed && !selected"):
            self.assertIn(required, self.cell)
        for forbidden in ("drawRect:", "drawWithFrame:", "drawTitle:", "NSRectFill", "NSBezierPath", "layoutSubtreeIfNeeded"):
            self.assertNotIn(forbidden, self.cell)
        self.assertIn("[self updateSelectionColors]", method(self.cell, "- (void)setBackgroundStyle:(NSBackgroundStyle)style"))
        self.assertIn("[self updateSelectionColors]", method(self.cell, "- (void)viewDidChangeEffectiveAppearance"))

    def test_passive_hit_testing_leaves_click_double_click_and_keyboard_to_table(self):
        hit = method(self.cell, "- (NSView *)hitTest:(NSPoint)point")
        self.assertIn("[super hitTest:point]", hit)
        self.assertIn("NSTableView.class", hit)
        self.assertIn("return table ?: hit", hit)
        for forbidden in ("mouseDown:", "trackMouse:", "keyDown:", "scrollWheel:"):
            self.assertNotIn(forbidden, self.cell)

    def test_both_layouts_keep_fields_bounded_and_use_cached_measurements(self):
        layout = method(self.cell, "- (void)layout")
        for required in ("[super layout]", "if (_horizontalHistory)",
                         "@[_dateField, self.textField, _imageCountField, _modalityField]", "330", "MAX(80, _dateWidth + 2)",
                         "MAX(110, _imageCountWidth + 2)", "MIN(widths[index], remaining)",
                         "NSHeight(bounds) - _lineSpacing", "firstY + _lineSpacing",
                         "HorosHistoryLayoutPair(self.textField, _modalityField", "HorosHistoryLayoutPair(_dateField, _imageCountField"):
            self.assertIn(required, layout)
        self.assertIn("return YES", method(self.cell, "- (BOOL)isFlipped"))
        pair = self.views.split("static void HorosHistoryLayoutPair", 1)[1].split("@implementation", 1)[0]
        self.assertIn("rightWidth = MIN(rightWidth, width)", pair)
        self.assertIn("MAX(0, width - rightWidth", pair)
        self.assertIn("sizeWithAttributes:", self.configure)
        for forbidden in ("sizeWithAttributes:", "BrowserController", "NSUserDefaults", "layoutSubtreeIfNeeded"):
            self.assertNotIn(forbidden, layout)

    def test_existing_local_open_remote_retrieve_and_selection_actions_remain(self):
        double = method(self.browser, "- (void) doubleClickComparativeStudy: (id) sender")
        for required in ("checkIfLocalStudyHasMoreOrSameNumberOfImagesOfADistantStudy: nil",
                         "row < 0 || row >= (NSInteger)comparativeStudies.count", "if( [study isDistant])",
                         "retrieveComparativeStudy: study select: YES open: NO", "selectThisStudy: study",
                         "makeFirstResponder: databaseOutline", "databaseOpenStudy: study"):
            self.assertIn(required, double)
        selection = method(self.browser, "- (void)tableViewSelectionDidChange:(NSNotification*)aNotification")
        for required in ("aNotification.object == comparativeTable", "dontSelectStudyFromComparativeStudies == NO",
                         "[self selectThisStudy: study]", "searchField.currentEditor"):
            self.assertIn(required, selection)

    def test_patient_history_search_retrieve_and_live_import_paths_remain(self):
        refresh = method(self.browser, "- (void) refreshComparativeStudies: (NSArray*) newStudies")
        for required in ("dontSelectStudyFromComparativeStudies = YES", "self.comparativeStudies = mainContextStudies",
                         "[comparativeTable reloadData]", "setStringValue: studySelected.name",
                         "indexOfObject: [studySelected valueForKey:", "scrollRowToVisible:"):
            self.assertIn(required, refresh)
        incoming = method(self.browser, "- (void)_newStudiesRefreshComparativeStudies: (NSNotification *)aNotification")
        for required in ("OsirixAddToDBNotificationImagesArray", "self.comparativePatientUID", "replaceObjectAtIndex: index withObject: newStudy",
                         'sortDescriptorWithKey:@"date" ascending: NO', "self.comparativeStudies = copy", "selectRowIndexes:"):
            self.assertIn(required, incoming)
        self.assertIn("self.comparativeStudies = nil", method(self.browser, "-(void) willChangeContext"))
        for required in ("searchForComparativeStudiesOnDICOMNodes", "preferStudyWithMoreImages", "automaticallyRetrievePartialStudies",
                         "comparativeStudyWaitedToSelect", "comparativeStudyWaitedToOpen", "SplitComparativeHidden"):
            self.assertIn(required, self.browser)

    def test_existing_project_membership_and_legacy_caller_compatibility_remain(self):
        project = (ROOT / "Horos.xcodeproj/project.pbxproj").read_text()
        self.assertEqual(project.count("/* ComparativeCell.mm in Sources */"), 2)
        self.assertIn("@interface HorosComparativeHistoryCellView : NSTableCellView", self.header)
        self.assertIn("@interface ComparativeCell : NSButtonCell", self.header)
        self.assertIn("@implementation ComparativeCell", self.views)


if __name__ == "__main__":
    unittest.main()
