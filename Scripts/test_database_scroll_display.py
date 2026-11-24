"""Non-build checks for the database outline's scrolling hot path."""
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "Horos/Sources/BrowserController.m").read_text()


def method(signature):
    start = SOURCE.index(signature, SOURCE.index("@implementation BrowserController\n"))
    end = SOURCE.index("\n}", start) + 2
    return SOURCE[start:end]


VALUES = method("- (id)intOutlineView:")
CELLS = method("- (void)configureDatabaseOutlineCell:")
SNAPSHOTS = SOURCE.split("static NSDictionary *HorosDatabaseOutlineSnapshots", 1)[1].split("@interface BrowserController", 1)[0]


class DatabaseScrollDisplayTests(unittest.TestCase):
    def test_drawing_does_not_probe_or_mutate_reports(self):
        self.assertNotIn("fileExistsAtPath:", CELLS)
        self.assertNotIn("setValue:", CELLS)
        self.assertNotIn("[study reportImage]", VALUES)
        self.assertNotIn("[study reportSRSeries]", VALUES)
        self.assertIn("NSOrderedDescending", SNAPSHOTS)
        self.assertIn("series.id.intValue != 5003", SNAPSHOTS)
        self.assertIn('isStructuredReport:series.seriesSOPClassUID', SNAPSHOTS)
        self.assertNotIn("for (DicomImage", VALUES)

    def test_membership_set_tracks_each_result_refresh(self):
        self.assertIn("_originalOutlineStudies = originalOutlineViewArray ?", SOURCE)
        self.assertIn("[[NSSet alloc] initWithArray:originalOutlineViewArray]", SOURCE)
        self.assertNotIn("[originalOutlineViewArray containsObject:", CELLS)
        self.assertIn("[_originalOutlineStudies containsObject:item]", CELLS)

    def test_series_count_does_not_sort_relationships(self):
        count = VALUES[VALUES.index('isEqualToString:@"noSeries"]') :]
        self.assertIn("displaySeriesWithSOPClassUID:", SNAPSHOTS)
        self.assertIn("cachedDatabaseOutlineStudyValues:item", count)
        self.assertNotIn("sortedArray", count)
        self.assertEqual(count.count('valueForKey:@"imageSeries"'), 1)

    def test_age_cache_is_bounded_and_input_keyed(self):
        self.assertIn("countLimit = 2048", VALUES)
        for dependency in ('@"dateOfBirth"', '@"date"', '(long)mode',
                           'startOfDayForDate:', 'calendar.timeZone.name',
                           'localeIdentifier'):
            self.assertIn(dependency, VALUES)
        self.assertIn("[_databaseAgeDisplayCache release]", SOURCE)

    def test_age_cache_uses_content_hashed_keys(self):
        self.assertIn('NSString *cacheKey = [NSString stringWithFormat:', VALUES)
        self.assertNotIn('NSArray *cacheKey', VALUES)
        self.assertIn('birthDate.timeIntervalSinceReferenceDate', VALUES)
        self.assertIn('studyDate.timeIntervalSinceReferenceDate', VALUES)

    def test_outline_uses_composited_scrolling_without_custom_scroll_events(self):
        outline = (ROOT / "Horos/Sources/MyOutlineView.m").read_text()
        self.assertIn("self.enclosingScrollView.wantsLayer = YES", outline)
        self.assertIn("self.wantsLayer = YES", outline)
        self.assertNotIn("scrollWheel:", outline)

    def test_display_values_use_cached_relationship_derivatives(self):
        self.assertIn('cachedDatabaseOutlineStudyValues:study][@"reportURL"]', VALUES)
        self.assertIn('cachedDatabaseOutlineStudyValues:item][@"noSeries"]', VALUES)
        self.assertIn('cachedDatabaseOutlineStudyValues:item][@"albumsNames"]', VALUES)
        self.assertNotIn("executeFetchRequest:", VALUES)


if __name__ == "__main__":
    unittest.main()
