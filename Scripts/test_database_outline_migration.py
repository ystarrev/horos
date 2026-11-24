"""Source/XML contracts only. Never invokes a compiler, build, app, or database.

Interactive follow-up: comment editing (commit/cancel/Tab), multi-selection status
and locks, read-only and remote databases, report links/dates, surgical history,
disclosure/sorting, column preferences, drag/drop and file promises, and imports
while scrolling or editing. Check small/regular/large fonts and both appearances.
Drag rows across every edge of the list, over Sources/Albums, and back into the
list; compare preview text size and pointer offset. Repeat with multiple rows,
Option-drag, cancellation, a second drag, scrolling, and different display scales.
"""

from pathlib import Path
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]


def method(source, signature):
    return source.split(signature + "\n{", 1)[1].split("\n- (", 1)[0].split("\n-(", 1)[0]


class DatabaseOutlineMigrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = (ROOT / "Horos/Sources/BrowserController.m").read_text()
        cls.view = (ROOT / "Horos/Sources/MyOutlineView.m").read_text()
        cls.cells = cls.view.split("@implementation HorosDatabaseOutlineCellView", 1)[1].split("@end", 1)[0]
        cls.outline = cls.view.split("@implementation MyOutlineView", 1)[1]
        cls.worker = cls.source.split("static NSDictionary *HorosDatabaseOutlineSnapshots", 1)[1].split("@interface BrowserController", 1)[0]
        cls.render = method(cls.source, "- (void)configureDatabaseOutlineCell:(HorosDatabaseOutlineCellView *)cell column:(NSTableColumn *)column item:(id)item")
        cls.nib = ET.parse(ROOT / "Horos/Resources/Base.lproj/MainMenu.xib")

    def test_only_database_outline_changes_rendering_mode_and_keeps_metadata(self):
        table = self.nib.find(".//outlineView[@id='966']")
        self.assertEqual(table.get("viewBased"), "YES")
        self.assertEqual(table.get("outlineTableColumn"), "958")
        self.assertEqual(table.get("customClass"), "MyOutlineView")
        columns = table.findall("./tableColumns/tableColumn")
        self.assertEqual(len(columns), 25)
        for column in columns:
            self.assertIsNotNone(column.find("./*[@key='dataCell']"), column.attrib)
            self.assertIsNotNone(column.find("./tableHeaderCell"), column.attrib)
        for other in self.nib.findall(".//tableView") + self.nib.findall(".//outlineView"):
            if other is not table and other.get("id") not in ("1465", "11693", "14724"):
                self.assertNotEqual(other.get("viewBased"), "YES")

    def test_nib_references_still_resolve(self):
        ids = {e.get("id") for e in self.nib.iter() if e.get("id")}
        for node in self.nib.iter():
            for attribute in ("destination", "reference", "firstItem", "secondItem", "outlineTableColumn"):
                if node.get(attribute):
                    self.assertIn(node.get(attribute), ids, (node.tag, attribute))

    def test_cells_are_reused_and_scoped_to_database_outline(self):
        construction = method(self.source, "- (NSView *)outlineView:(NSOutlineView *)outline viewForTableColumn:(NSTableColumn *)column item:(id)item")
        for required in ("outline != databaseOutline", "makeViewWithIdentifier:identifier owner:self", "if (!cell)", "configureDatabaseOutlineCell:cell"):
            self.assertIn(required, construction)
        self.assertNotIn("willDisplayCell: (id)cell", self.source)
        self.assertNotIn("toolTipForCell:(NSCell*)cell rect:(NSRectPointer)rect tableColumn:(NSTableColumn*)tableColumn item:", self.source)
        self.assertNotIn('[[databaseOutline tableColumnWithIdentifier:@"name"] setDataCell:', self.source)
        self.assertNotIn('[[databaseOutline tableColumnWithIdentifier:@"reportURL"] setDataCell:', self.source)

    def test_derived_relationships_are_read_on_worker_context_only(self):
        self.assertIn("[database independentContext]", self.worker)
        self.assertIn("N2PerformManagedObjectContextBlockAndWait(context", self.worker)
        self.assertIn('SELF IN %@', self.worker)
        self.assertIn("displaySeriesWithSOPClassUID:", self.worker)
        self.assertIn("series.id.intValue != 5003", self.worker)
        self.assertIn("NSOrderedDescending", self.worker)
        self.assertIn("study.albumsNames", self.worker)
        for forbidden in ("databaseOutline", "currentBrowser", "reportImage", "reportSRSeries", "fileExistsAtPath:", "setValue:"):
            self.assertNotIn(forbidden, self.worker)
        for forbidden in ("for (DicomImage", "for (DicomSeries", "executeFetchRequest:", "fileExistsAtPath:"):
            self.assertNotIn(forbidden, self.render)

    def test_cache_is_bounded_serial_and_coalesced(self):
        reset = method(self.source, "- (void)resetDatabaseOutlineDerivedCache")
        self.assertIn("countLimit = 2048", reset)
        self.assertIn("maxConcurrentOperationCount = 1", reset)
        lookup = method(self.source, "- (NSDictionary *)cachedDatabaseOutlineStudyValues:(id)item")
        self.assertIn("_databaseOutlineInFlightIDs containsObject:objectID", lookup)
        self.assertIn("_databaseOutlinePendingIDs containsObject:objectID", lookup)
        self.assertIn("study.objectID.isTemporaryID", lookup)
        load = method(self.source, "- (void)loadPendingDatabaseOutlineValues")
        self.assertIn("studyIDs.count > 32", load)
        self.assertIn("NSMakeRange(0, 32)", load)
        self.assertLess(load.index("addOperationWithBlock:"), load.index("HorosDatabaseOutlineSnapshots(database"))
        self.assertLess(load.index("HorosDatabaseOutlineSnapshots(database"), load.index("dispatch_async(dispatch_get_main_queue()"))

    def test_old_database_results_cannot_be_published(self):
        load = method(self.source, "- (void)loadPendingDatabaseOutlineValues")
        for required in ("generation != _databaseOutlineCacheGeneration", "database != _database",
                         "displayContext != _database.managedObjectContext", "revision == _databaseOutlineCacheRevision ? changed : nil"):
            self.assertIn(required, load)
        self.assertLess(load.index("generation != _databaseOutlineCacheGeneration"), load.index("setObject:snapshot forKey:objectID"))

    def test_invalidation_covers_imports_saves_and_context_replacement(self):
        self.assertIn("[self invalidateDatabaseOutlineDerivedValues]", method(self.source, "-(void)refreshAfterDatabaseImport"))
        self.assertIn("[self resetDatabaseOutlineDerivedCache]", method(self.source, "-(void) willChangeContext"))
        self.assertIn("name:NSManagedObjectContextDidSaveNotification", self.source)
        self.assertIn("_database.timeOfLastModification", method(self.source, "- (NSDictionary *)cachedDatabaseOutlineStudyValues:(id)item"))

    def test_publication_does_not_reload_or_overwrite_field_editor(self):
        update = method(self.source, "- (void)refreshVisibleDatabaseOutlineCellsForStudyIDs:(NSSet *)studyIDs")
        for required in ("rowsInRect:databaseOutline.visibleRect", "makeIfNecessary:NO", "!cell.textField.currentEditor", "studyIDs containsObject:"):
            self.assertIn(required, update)
        for forbidden in ("reloadData", "reloadItem:", "selectRow", "scrollRow"):
            self.assertNotIn(forbidden, update)
        self.assertIn("cell.textField.currentEditor", self.render)

    def test_actions_resolve_live_row_and_use_existing_persistence(self):
        action = method(self.source, "- (void)databaseOutlineControlChanged:(NSControl *)sender")
        for required in ("rowForView:sender", "columnForView:sender", "rowForItem:item", "isRowSelected:row", "setObjectValue:value forTableColumn:column byItem:item"):
            self.assertIn(required, action)
        self.assertNotIn("tag", action)
        save = method(self.source, "- (void) setDatabaseValue:(id) object item:(id) item forKey:(NSString*) key")
        self.assertIn("[self databaseSelection]", save)
        self.assertIn("RemoteDicomDatabase", save)
        self.assertIn("[_database save:NULL]", save)

    def test_permission_and_editing_lifecycle_are_preserved(self):
        guard = method(self.source, "- (BOOL)canEditDatabaseOutlineItem:(id)item column:(NSString *)identifier")
        for required in ("!_database.isReadOnly", "![item isDistant]", "![self isSurgicalProcedureItem:item]",
                         '@"comment4"', '@"lockedStudy"', '@"stateText"'):
            self.assertIn(required, guard)
        start = method(self.source, "- (BOOL)control:(NSControl *)control textShouldBeginEditing:(NSText *)fieldEditor")
        self.assertIn("DatabaseIsEdited = YES", start)
        self.assertIn("_databaseOutlineEditingItem = [item retain]", start)
        finish = method(self.source, "- (void)controlTextDidEndEditing:(NSNotification *)notification")
        for required in ("NSCancelTextMovement", "DatabaseIsEdited = NO", "!cancelled && changed", "rowForItem:item", "canEditDatabaseOutlineItem:item"):
            self.assertIn(required, finish)

    def test_text_and_control_presentation_is_reset_on_reuse(self):
        for required in ("cell.relatedPatient = NO", "cell.normalTextColor = NSColor.controlTextColor", "cell.imageView.image = nil",
                         "cell.textField.editable =", "cell.lockButton.hidden = !study", "cell.statusPopup.hidden = surgery",
                         "[[column dataCell] formatter]", "[[column dataCell] alignment]", "DISTANTSTUDYFONT",
                         "HIDEPATIENTNAME", "NSColor.systemOrangeColor"):
            self.assertIn(required, self.render + method(self.source, "- (id)intOutlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(NSTableColumn *)tableColumn byItem:(id)item"))

    def test_layers_cannot_paint_over_text_or_buttons(self):
        for required in ("self.clipsToBounds = YES", "self.wantsLayer = YES", "self.canDrawSubviewsIntoLayer = NO",
                         "NSViewLayerContentsRedrawOnSetNeedsDisplay", "self.layer.backgroundColor = background.CGColor"):
            self.assertIn(required, self.cells)
        self.assertNotIn("drawRect:", self.cells)
        self.assertNotIn("NSRectFill", self.cells)
        self.assertNotIn("updateTextColor", method(self.cells, "- (void)updateLayer"))

    def test_mouse_keyboard_and_drag_paths_remain_native(self):
        hit = method(self.cells, "- (NSView *)hitTest:(NSPoint)point")
        self.assertIn("hit == _statusPopup", hit)
        self.assertIn("hit == _lockButton", hit)
        self.assertIn("isRowSelected:row", hit)
        self.assertIn("return outline ?: hit", hit)
        for required in ("keyDown:", "menuForEvent:", "pasteboardWriterForItem:", "filePromiseForDatabaseObjects:",
                         "databaseDoublePressed:", "openMetalViewerForSurgicalProcedure:"):
            self.assertIn(required, self.source + self.view)
        self.assertNotIn("scrollWheel:", self.view)

    def test_row_drag_snapshots_are_started_and_cleared_by_native_outline_callbacks(self):
        start = method(self.source, "- (void)outlineView:(NSOutlineView *)outlineView draggingSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)screenPoint forItems:(NSArray *)draggedItems")
        finish = method(self.source, "- (void)outlineView:(NSOutlineView *)outlineView draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation")
        for body in (start, finish):
            self.assertIn("if (outlineView == databaseOutline)", body)
            for forbidden in ("draggingPasteboard", "selectRow", "reloadData", "filePromiseForDatabaseObjects:"):
                self.assertNotIn(forbidden, body)
        self.assertIn("[databaseOutline freezeRowDragPreviewsForSession:session]", start)
        self.assertIn("[databaseOutline clearRowDragPreviewsForSession:session]", finish)

    def test_row_drag_freezes_rendered_components_in_original_screen_point_geometry(self):
        freeze = method(self.outline, "- (void)freezeRowDragPreviewsForSession:(NSDraggingSession *)session")
        for required in ("NSPoint pointer = session.draggingLocation", "forView:nil classes:@[NSPasteboardItem.class]",
                         "NSRect frame = item.draggingFrame", "item.imageComponents", "NSIsEmptyRect(frame)",
                         "[contents copy]", "frozen.frame = component.frame", "org.horosproject.database-row.",
                         "frame.origin.x -= pointer.x", "frame.origin.y -= pointer.y",
                         '@"frame": [NSValue valueWithRect:frame]', '@"components": [NSArray arrayWithArray:frozenComponents]',
                         "_rowDragPreviewSnapshots = [snapshots copy]"):
            self.assertIn(required, freeze)
        for forbidden in ("NSDraggingImageComponentIconKey", "NSDraggingImageComponentLabelKey", "backingScaleFactor",
                          "viewAtColumn:", "sortedImages", "NSFilePromiseReceiver", "frame.size ="):
            self.assertNotIn(forbidden, freeze)

    def test_row_drag_restore_changes_only_position_not_size_or_payload(self):
        restore = method(self.outline, "- (void)restoreRowDragPreviewsForSession:(NSDraggingSession *)session")
        for required in ("_rowDragPreviewSequenceNumber != session.draggingSequenceNumber",
                         "forView:nil classes:@[NSPasteboardItem.class]", '_rowDragPreviewSnapshots[@(index)]',
                         'NSRect frame = [snapshot[@"frame"] rectValue]', "frame.origin.x += pointer.x",
                         "frame.origin.y += pointer.y", "item.draggingFrame = frame",
                         "item.imageComponentsProvider = ^{ return components; }", "NSDraggingFormationNone"):
            self.assertIn(required, restore)
        for forbidden in ("frame.size", "draggingPasteboard", "backingScaleFactor", "viewAtColumn:",
                          "draggingItem.item", "setDraggingFrame:", "NSDraggingItemEnumerationClearNonenumeratedImages"):
            self.assertNotIn(forbidden, restore)
        move = method(self.outline, "- (void)draggingSession:(NSDraggingSession *)session movedToPoint:(NSPoint)screenPoint")
        self.assertIn("[NSOutlineView instancesRespondToSelector:_cmd]", move)
        self.assertLess(move.index("[super draggingSession:session movedToPoint:screenPoint]"),
                        move.index("[self restoreRowDragPreviewsForSession:session]"))

    def test_row_drag_snapshots_are_released_on_replacement_completion_and_deallocation(self):
        freeze = method(self.outline, "- (void)freezeRowDragPreviewsForSession:(NSDraggingSession *)session")
        self.assertLess(freeze.index("[_rowDragPreviewSnapshots release]"), freeze.index("_rowDragPreviewSnapshots = [snapshots copy]"))
        clear = method(self.outline, "- (void)clearRowDragPreviewsForSession:(NSDraggingSession *)session")
        for required in ("_rowDragPreviewSequenceNumber != session.draggingSequenceNumber",
                         "[_rowDragPreviewSnapshots release]", "_rowDragPreviewSnapshots = nil"):
            self.assertIn(required, clear)
        self.assertIn("[_rowDragPreviewSnapshots release]", method(self.outline, "- (void)dealloc"))

    def test_drag_source_fix_does_not_replace_native_completion_or_sidebar_handling(self):
        self.assertNotIn("endedAtPoint:(NSPoint)", self.outline)
        self.assertIn("context == NSDraggingContextOutsideApplication) return NSDragOperationCopy", self.outline)
        sidebar = (ROOT / "Horos/Sources/PrettyCell.mm").read_text().split("@implementation HorosBrowserSidebarTableView", 1)[1].split("@end", 1)[0]
        for forbidden in ("draggingEntered:", "draggingUpdated:", "updateDraggingItemsForDrag:"):
            self.assertNotIn(forbidden, sidebar)

    def test_structural_import_refresh_is_deferred_until_comment_editing_finishes(self):
        imports = method(self.source, "-(void)refreshAfterDatabaseImport")
        self.assertLess(imports.index("if (_databaseOutlineEditingItem)"), imports.index("[_pendingImportedStudyIDs removeAllObjects]"))
        self.assertIn("_databaseOutlineRefreshDeferred = YES", imports)
        refresh = method(self.source, "- (NSString*) outlineViewRefresh\t\t// This function creates the 'root' array for the outlineView")
        self.assertIn("if (_databaseOutlineEditingItem)", refresh)
        finish = method(self.source, "- (void)controlTextDidEndEditing:(NSNotification *)notification")
        self.assertIn("if (_databaseOutlineRefreshDeferred)", finish)
        self.assertIn("@selector(refreshAfterDatabaseImport)", finish)
        self.assertIn("if (cancelled) field.stringValue = _databaseOutlineEditingValue", finish)

    def test_tab_navigation_stays_within_visible_writable_comment_cells(self):
        navigation = method(self.source, "- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector")
        for required in ("@selector(insertTab:)", "@selector(insertBacktab:)", "!next.hidden",
                         'next.identifier hasPrefix:@"comment"', "canEditDatabaseOutlineItem:nextItem",
                         "editColumn:column row:row", "selectNextKeyView:", "selectPreviousKeyView:"):
            self.assertIn(required, navigation)

    def test_foreign_text_fields_are_not_prevented_from_editing(self):
        start = method(self.source, "- (BOOL)control:(NSControl *)control textShouldBeginEditing:(NSText *)fieldEditor")
        self.assertIn("if (row < 0) return YES", start)
        finish = method(self.source, "- (void)controlTextDidEndEditing:(NSNotification *)notification")
        self.assertIn("field != _databaseOutlineEditingField", finish)

    def test_transient_snapshot_failures_retry_with_capped_backoff(self):
        lookup = method(self.source, "- (NSDictionary *)cachedDatabaseOutlineStudyValues:(id)item")
        self.assertIn('snapshot[@"retryAfter"]', lookup)
        self.assertIn("|| retryDue", lookup)
        load = method(self.source, "- (void)loadPendingDatabaseOutlineValues")
        for required in ("if (!snapshots)", "MIN(30.0, pow(2.0,", '@"retryCount"', '@"retryAfter"', "afterDelay:retryDelay"):
            self.assertIn(required, load)
        retry = method(self.source, "- (void)retryDatabaseOutlineValues")
        self.assertIn("refreshVisibleDatabaseOutlineCellsForStudyIDs:nil", retry)
        reset = method(self.source, "- (void)resetDatabaseOutlineDerivedCache")
        self.assertIn("cancelPreviousPerformRequestsWithTarget:self selector:@selector(retryDatabaseOutlineValues)", reset)

    def test_computed_album_names_getter_is_declared(self):
        header = (ROOT / "Horos/Sources/DicomStudy.h").read_text()
        self.assertIn("@property(nonatomic, readonly) NSString* albumsNames;", header)
        implementation = (ROOT / "Horos/Sources/DicomStudy.m").read_text()
        self.assertIn("- (NSString*) albumsNames", implementation)

    def test_publication_uses_typed_study_object_ids(self):
        refresh = method(self.source, "- (void)refreshVisibleDatabaseOutlineCellsForStudyIDs:(NSSet *)studyIDs")
        self.assertIn("DicomStudy *study =", refresh)
        self.assertIn("[studyIDs containsObject:study.objectID]", refresh)
        self.assertNotIn("[study objectID]", refresh)

    def test_internal_selection_refresh_explicitly_accepts_missing_notification(self):
        signature = "- (void)outlineViewSelectionDidChange:(NSNotification * _Nullable)aNotification"
        self.assertIn(signature + ";", self.source)
        self.assertIn(signature + "\n{", self.source)


if __name__ == "__main__":
    unittest.main()
