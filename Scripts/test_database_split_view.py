"""Source/XIB checks for database sidebar resizing; no build or app access."""

from pathlib import Path
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]


def method(source, signature):
    return source.split(signature + "\n{", 1)[1].split("\n- (", 1)[0].split("\n-(", 1)[0]


class DatabaseSplitViewTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = (ROOT / "Horos/Sources/BrowserController.m").read_text()
        cls.nib = ET.parse(ROOT / "Horos/Resources/Base.lproj/MainMenu.xib")

    def test_sidebar_split_and_sections_keep_their_existing_wiring(self):
        drawer = self.nib.find(".//splitView[@id='14244']")
        self.assertEqual(drawer.get("vertical"), "YES")
        self.assertEqual(drawer.find("./connections/outlet[@property='delegate']").get("destination"), "898")
        sections = drawer.find("./subviews/splitView[@id='14158']")
        self.assertEqual([box.get("title") for box in sections.findall("./subviews/box")],
                         ["Albums", "Sources", "Threads"])
        for box in sections.findall("./subviews/box"):
            self.assertIsNotNone(box.find("./view/subviews/scrollView"))

    def test_sidebar_width_reserves_space_for_the_patient_database(self):
        self.assertIn("HorosDatabaseSidebarMinimumWidth = 192;", self.source)
        self.assertIn("HorosDatabaseContentMinimumWidth = 400;", self.source)
        maximum = self.source.split("static CGFloat HorosDatabaseSidebarMaximumWidth", 1)[1].split("@interface", 1)[0]
        self.assertIn("MAX(0, NSWidth(split.bounds) - split.dividerThickness - HorosDatabaseContentMinimumWidth)", maximum)

    def test_divider_is_not_locked_to_one_coordinate(self):
        minimum = method(self.source, "- (CGFloat)splitView:(NSSplitView *)sender constrainMinCoordinate: (CGFloat)proposedMin ofSubviewAt: (NSInteger)offset")
        maximum = method(self.source, "- (CGFloat)splitView:(NSSplitView *)sender constrainMaxCoordinate: (CGFloat)proposedMax ofSubviewAt: (NSInteger)offset")
        self.assertIn("if (sender == splitDrawer)\n        return MIN(HorosDatabaseSidebarMinimumWidth, HorosDatabaseSidebarMaximumWidth(sender));", minimum)
        self.assertIn("if (sender == splitDrawer)\n        return MIN(proposedMax, HorosDatabaseSidebarMaximumWidth(sender));", maximum)

    def test_window_resize_clamps_sidebar_before_laying_out_the_main_pane(self):
        resize = method(self.source, "-(void)splitView:(NSSplitView*)sender resizeSubviewsWithOldSize:(NSSize)oldSize")
        drawer = resize.split("if (sender == splitDrawer)", 1)[1].split("if (sender == splitComparative)", 1)[0]
        self.assertIn("if (![left isHidden] && ![sender isSubviewCollapsed:left])", drawer)
        self.assertLess(drawer.index("HorosDatabaseSidebarMaximumWidth(sender)"), drawer.index("[left setFrame:leftFrame]"))
        self.assertIn("rightFrame.size.width = availableWidth - leftFrame.size.width", drawer)

    def test_expanding_a_collapsed_sidebar_restores_a_usable_width(self):
        toggle = method(self.source, "- (IBAction)drawerToggle: (id)sender")
        self.assertIn("shouldExpand && NSWidth(left.frame) < HorosDatabaseSidebarMinimumWidth", toggle)
        self.assertLess(toggle.index("frame.size.width = HorosDatabaseSidebarMinimumWidth"), toggle.index("[left setHidden:!shouldExpand]"))
        self.assertIn("[splitDrawer resizeSubviewsWithOldSize:splitDrawer.bounds.size]", toggle)

    def test_all_sidebar_scroll_areas_resize_from_the_restored_geometry(self):
        setup = self.source.split("// The nib starts with a collapsed sidebar;", 1)[1].split("if( gHorizontalHistory)", 1)[0]
        for required in ("for (NSBox *section in splitAlbums.subviews)", "section.contentView.subviews",
                         "isKindOfClass:NSScrollView.class", "NSWidth(section.contentView.bounds) + 2",
                         "view.frame = frame", "view.autoresizingMask |= NSViewWidthSizable"):
            self.assertIn(required, setup)
        self.assertLess(self.source.index('[splitDrawer restoreDefault: @"SplitDrawer"]'),
                        self.source.index("// The nib starts with a collapsed sidebar;"))

    def test_width_and_visibility_preferences_are_preserved(self):
        for required in ('[splitDrawer saveDefault:@"SplitDrawer"]',
                         'setBool: hidden forKey: @"SplitDrawerHidden"'):
            self.assertIn(required, self.source)


if __name__ == "__main__":
    unittest.main()
