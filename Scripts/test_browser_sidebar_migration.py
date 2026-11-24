"""Read-only source/XIB checks. Never builds, compiles, or starts the application.

Interactive follow-up: select local/remote sources, Bonjour arrivals/removals,
mounted disks, iPhone certification and uncertification, Horos Direct transfers,
album selection/edit/delete, smart albums/series collections, count updates,
database switches during counting, drag/drop permissions, themes and font sizes.
"""

from pathlib import Path
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]


def method(source, signature):
    return source.split(signature + "\n{", 1)[1].split("\n- (", 1)[0].split("\n-(", 1)[0]


class BrowserSidebarMigrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.browser = (ROOT / "Horos/Sources/BrowserController.m").read_text()
        cls.sources = (ROOT / "Horos/Sources/BrowserController+Sources.m").read_text()
        cls.nodes = (ROOT / "Horos/Sources/DataNodeIdentifier.m").read_text()
        cls.views = (ROOT / "Horos/Sources/PrettyCell.mm").read_text()
        cls.cell = cls.views.split("@implementation HorosSidebarCellView", 1)[1].split("@end", 1)[0]
        cls.proxy = cls.browser.split("@implementation HorosAlbumSidebarDelegate", 1)[1].split("@end", 1)[0]
        cls.nib = ET.parse(ROOT / "Horos/Resources/Base.lproj/MainMenu.xib")

    def test_sidebars_keep_columns_cell_metadata_and_native_source_list_selection(self):
        for table_id, column_id in (("1465", "1463"), ("11693", "11694")):
            table = self.nib.find(f".//tableView[@id='{table_id}']")
            self.assertEqual(table.get("viewBased"), "YES")
            self.assertEqual(table.get("customClass"), "HorosBrowserSidebarTableView")
            self.assertEqual(table.get("selectionHighlightStyle"), "sourceList")
            column = table.find(f"./tableColumns/tableColumn[@id='{column_id}']")
            self.assertEqual(column.get("identifier"), "Source")
            self.assertIsNotNone(column.find("./*[@key='dataCell']"))
            self.assertEqual(table.get("multipleSelection"), "NO")

    def test_sources_keep_content_and_selection_bindings_but_not_cell_value_binding(self):
        table = self.nib.find(".//tableView[@id='11693']")
        self.assertIsNotNone(table.find("./connections/binding[@name='content'][@keyPath='arrangedObjects']"))
        self.assertIsNotNone(table.find("./connections/binding[@name='selectionIndexes']"))
        self.assertIsNone(table.find(".//tableColumn/connections/binding[@name='value']"))
        ids = {n.get("id") for n in self.nib.iter() if n.get("id")}
        for node in self.nib.iter():
            for attr in ("destination", "reference", "firstItem", "secondItem", "previousBinding"):
                if node.get(attr): self.assertIn(node.get(attr), ids)

    def test_album_delegate_stays_separate_from_comparative_history(self):
        self.assertIn("albumSidebarViewForTable:table column:column row:row", self.proxy)
        self.assertIn("[_browser tableViewSelectionDidChange:notification]", self.proxy)
        self.assertIn("[albumTable setDelegate:_albumSidebarDelegate]", self.browser)
        implementation = self.browser.split("@implementation BrowserController\n", 1)[1]
        self.assertNotIn("tableView:(NSTableView *)table viewForTableColumn:", implementation)
        history_proxy = self.browser.split("@implementation HorosComparativeHistoryDelegate", 1)[1].split("@end", 1)[0]
        self.assertIn("comparativeHistoryViewForTable:table column:column row:row", history_proxy)
        self.assertNotIn("comparativeHistoryViewForTable:", self.proxy)
        self.assertNotIn("albumSidebarViewForTable:", history_proxy)
        self.assertIn("[comparativeTable setDelegate:_comparativeHistoryDelegate]", implementation)

    def test_both_tables_reuse_views(self):
        for source, signature, identifier in (
            (self.sources, "-(NSView*)tableView:(NSTableView*)table viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row", "BrowserSource"),
            (self.browser, "- (NSView *)albumSidebarViewForTable:(NSTableView *)table column:(NSTableColumn *)column row:(NSInteger)row", "BrowserAlbum"),
        ):
            body = method(source, signature)
            self.assertIn(f'makeViewWithIdentifier:@"{identifier}"', body)
            self.assertIn("if (!cell)", body)
            self.assertIn("HorosSidebarCellView alloc", body)
        self.assertNotIn("willDisplayCell:", self.sources)
        self.assertNotIn("setDataCell:", self.sources)
        self.assertNotIn('[[albumTable tableColumnWithIdentifier:@"Source"] setDataCell:', self.browser)

    def test_passive_content_leaves_click_keyboard_and_drop_handling_to_table(self):
        self.assertIn("label.editable = NO", self.cell)
        self.assertIn("label.selectable = NO", self.cell)
        self.assertIn("return table ?: hit", method(self.cell, "- (NSView *)hitTest:(NSPoint)point"))
        for forbidden in ("mouseDown:", "keyDown:", "scrollWheel:", "NSRectFill", "drawRect:"):
            self.assertNotIn(forbidden, self.cell)
        for required in ("self.clipsToBounds = YES", "self.canDrawSubviewsIntoLayer = NO",
                         "NSColor.alternateSelectedControlTextColor", "NSColor.unemphasizedSelectedTextColor",
                         "NSColor.labelColor", "NSColor.secondaryLabelColor"):
            self.assertIn(required, self.cell)

    def test_layout_bounds_counts_and_preserves_shared_image_sizes(self):
        layout = method(self.cell, "- (void)layout")
        for required in ("[super layout]", "MIN(_maximumImageSize", "countWidth = MIN", "MAX(0, width - left"):
            self.assertIn(required, layout)
        self.assertNotIn("image.size =", self.cell)
        self.assertNotIn("sizeLastColumnToFit", self.cell)

    def test_source_snapshots_are_identity_keyed_and_invalidated_by_model_changes(self):
        self.assertIn("NSPointerFunctionsObjectPointerPersonality", self.sources)
        config = method(self.sources, "-(void)configureSidebarCell:(HorosSidebarCellView*)cell source:(DataNodeIdentifier*)source")
        self.assertLess(config.index("if (!presentation)"), config.index("[source sidebarImage]"))
        self.assertIn("source.toolTip", config)
        self.assertIn("cell.countField.stringValue = @\"\"", config)
        observer = method(self.sources, "-(void)synchronizeSidebarObservers")
        for key in ('@"description"', '@"dictionary"', '@"location"', '@"port"', '@"aetitle"', '@"detected"'):
            self.assertIn(key, observer)
        self.assertIn("indexOfObjectIdenticalTo:", observer)
        self.assertIn('forKeyPath:@"arrangedObjects"', self.sources)

    def test_source_refresh_does_not_change_selection_or_reconnect_to_database(self):
        refresh = method(self.sources, "-(void)refreshSidebarViews")
        for required in ("synchronizeSidebarObservers", "rowsInRect:", "makeIfNecessary:NO", "configureSidebarCell:"):
            self.assertIn(required, refresh)
        for forbidden in ("reloadData", "selectRow", "setDatabase", "echoServer", "hasStoredPairing"):
            self.assertNotIn(forbidden, refresh)
        redraw = method(self.sources, "-(void)redrawSources")
        self.assertIn("invalidateSidebarPresentations", redraw)

    def test_node_icons_and_pairing_menu_keep_their_existing_meaning(self):
        for icon in ('@"away.tif"', '@"FileIcon.tif"', '@"Network.tif"', '@"DICOMDestination.tif"'):
            self.assertIn(icon, self.nodes)
        self.assertIn("-(NSImage*)sidebarImage", self.nodes)
        self.assertIn("if (![self hasStoredPairing])", self.nodes)
        self.assertIn("return badgedImage", self.nodes)
        self.assertIn("-(BOOL)usesBoldSidebarFont { return YES; }", self.sources)
        self.assertIn("removeStoredPairing:&error", self.sources)
        self.assertIn("[_browser redrawSources]", method(self.sources, "-(void)uncertifyPhone:(NSMenuItem*)sender"))

    def test_source_observers_and_pending_updates_are_removed_on_invalidation(self):
        invalidate = method(self.sources, "-(void)invalidate")
        for required in ("@selector(refreshSidebarViews)", 'forKeyPath:@"arrangedObjects" context:SidebarPresentationContext',
                         "forKeyPath:key context:SidebarPresentationContext", "_observedSidebarSources = nil", "removeAllObjects"):
            self.assertIn(required, invalidate)
        self.assertIn("NSWorkspaceDidMountNotification", self.sources)
        self.assertIn("NSWorkspaceDidUnmountNotification", self.sources)

    def test_album_labels_and_icons_are_preserved(self):
        config = method(self.browser, "- (void)configureAlbumSidebarCell:(HorosSidebarCellView *)cell row:(NSInteger)row")
        for required in ("small_smartAlbum.tif", "small_album.tif", "small_sharedSmartAlbum.tif", "small_sharedAlbum.tif",
                         " (Series Collection)", "dbAlbumFont", "row == 0", 'count ?: @"#"'):
            self.assertIn(required, config)
        self.assertNotIn("countObjectsForEntity:", config)
        self.assertNotIn("[self refreshAlbums]", config)

    def test_album_counts_are_published_by_identity_after_database_and_context_validation(self):
        apply = method(self.browser, "- (void)applyAlbumSidebarCountUpdate:(NSDictionary *)update")
        for required in ('update[@"database"] != _database', 'update[@"context"] != _database.managedObjectContext',
                         "[(DicomAlbum *)album objectID]", "isEqual:rowKey", "makeIfNecessary:NO"):
            self.assertIn(required, apply)
        self.assertNotIn("reloadData", apply)
        self.assertNotIn("selectRow", apply)
        self.assertNotIn("_albumNoOfStudiesCache", apply)

    def test_existing_background_album_counting_and_progress_are_retained(self):
        worker = method(self.browser, "- (void)_computeNumberOfStudiesForAlbumsThread")
        for required in ("[currentDatabase independentDatabase]", "N2PerformManagedObjectContextBlockAndWait",
                         "nonSurgicalProcedureStudiesPredicate", "smartAlbumPredicate:", "seriesCollectionKeys",
                         "activityThread.isCancelled", "activityThread.progress", 'publishAlbumSidebarCount:@"..."',
                         "publishAlbumSidebarCount:formattedCount", "publishAlbumSidebarCount:NoOfStudies[0]"):
            self.assertIn(required, worker)
        self.assertNotIn("@selector(reloadData)", worker)

    def test_drop_selection_and_album_editor_actions_remain(self):
        for required in ("validateDrop:", "acceptDrop:", "setDatabaseFromSourceIdentifier:bs", "initiateCopyImages:dicomImages toSource:destination"):
            self.assertIn(required, self.sources)
        for required in ("HorosSmartAlbumEditor presentForParentWindow:", "albumTableDoublePressed:", "removeAlbumObject:",
                         "isSeriesCollection", "clearSearchAndTimeIntervalWhenSelectingAlbum", "saveLoadAlbumsSortDescriptors"):
            self.assertIn(required, self.browser)


if __name__ == "__main__":
    unittest.main()
