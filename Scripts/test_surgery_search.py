"""Non-build regression checks for the surgery search integration."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
BROWSER = (ROOT / "Horos/Sources/BrowserController.m").read_text()
TIMELINE = (ROOT / "Horos/Sources/SurgicalProcedureTimeline.swift").read_text()


class SurgerySearchTests(unittest.TestCase):
    def test_words_match_across_both_fields(self):
        matcher = TIMELINE.split("class func events(_ events:", 1)[1].split(
            "@objc(eventsForSurgicalProcedureStudies:)", 1)[0]
        self.assertIn("$0.isWhitespace", matcher)
        self.assertIn("words.allSatisfy", matcher)
        self.assertIn("event.operation.range", matcher)
        self.assertIn("event.diagnosis.range", matcher)
        self.assertIn(".diacriticInsensitive", matcher)
        self.assertNotIn("event.name", matcher)

    def test_menu_and_local_only_search(self):
        self.assertIn('initWithTitle:NSLocalizedString(@"Surgeries"', BROWSER)
        self.assertIn("curSearchType == HorosSurgerySearchType", BROWSER)
        self.assertIn("useDistantArray && searchType != HorosSurgerySearchType", BROWSER)
        self.assertIn("searchType != HorosSurgerySearchType && filtered == YES", BROWSER)

    def test_cache_and_unlimited_results(self):
        method = BROWSER.split("- (NSArray *)arrayByPresentingSurgicalProcedureStudies:", 1)[1]
        search = method.split("if( items.count == 0)", 1)[0]
        self.assertIn("[_surgeryIndex eventsForStudyIDs:", search)
        self.assertIn("_refreshAfterSurgeryIndex = YES", search)
        self.assertIn("matchingWords:_searchString", search)
        self.assertNotIn("500", search)

    def test_patient_name_coalesces_once_including_the_first_character(self):
        self.assertIn("searchField.sendsSearchStringImmediately = searchType == 0;", BROWSER)
        setter = BROWSER.split("- (void)setSearchString:", 1)[1].split(
            "- (void)applyPendingSearchString:", 1)[0]
        self.assertIn("searchString.length > (searchType == 0 ? 0 : 1)", setter)
        self.assertIn("cancelPreviousPerformRequestsWithTarget:self", setter)
        self.assertEqual(setter.count("afterDelay:0.15"), 1)

    def test_outline_collects_groups_before_fetching_procedure_rows(self):
        outline = BROWSER.split("- (NSArray *)arrayByPresentingSurgicalProcedureStudies:", 1)[1].split(
            "- (NSPredicate *)nonSurgicalProcedureStudiesPredicate", 1)[0]
        self.assertIn("items.count > 500", outline)
        self.assertIn("study.isDistant", outline)
        self.assertIn("_samePatientStudyGroupDatabaseModification == _database.timeOfLastModification", outline)
        self.assertIn("study.managedObjectContext == _database.managedObjectContext", outline)
        self.assertIn("studiesRelatedToAnyOf:unresolved database:_database", outline)
        self.assertNotIn("surgicalProcedureEventsForStudy:", outline)
        self.assertEqual(outline.count("surgicalProcedureEventsForPatientStudies:"), 1)
        self.assertIn("[procedureEventIDs containsObject:event.identifier]", outline)
        self.assertNotIn("setObject:patientStudies", outline)

    def test_index_is_database_scoped_and_published_on_main(self):
        lookup = BROWSER.split("- (void)prepareSurgeryIndex", 1)[1].split(
            "- (NSArray *)indexedSurgeryEventsForStudies:", 1)[0]
        self.assertIn("NSPrivateQueueConcurrencyType", lookup)
        self.assertIn("database.isReadOnly ? nil : database.baseDirPath", lookup)
        self.assertIn("dispatch_async(dispatch_get_main_queue()", lookup)
        self.assertIn("self->_surgeryIndexRequest != request || database != self->_database", lookup)
        self.assertIn("modification != database.timeOfLastModification", lookup)
        self.assertIn("!self->_nameSearchPending", lookup)
        self.assertIn("[_surgeryIndexRequest cancel]", BROWSER)
        self.assertIn("directSamePatientStudiesPredicateForStudy:identity", BROWSER)

    def test_index_fixtures(self):
        index = (ROOT / "Horos/Sources/SurgicalProcedureIndex.swift").read_text()
        fixtures = (ROOT / "Scripts/tests/SurgeryIndexTests.swift").read_text()
        with tempfile.TemporaryDirectory() as cache:
            result = subprocess.run(
                ["xcrun", "swift", "-module-cache-path", cache, "-swift-version", "5", "-"],
                input="\n".join((TIMELINE, index, fixtures)), text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Surgery index fixtures passed", result.stdout)

    def test_only_imaging_matches_expand_identity_and_queries_are_bounded(self):
        batch = BROWSER.split("- (NSArray *)studiesMatchingPatientPredicates:", 1)[1].split(
            "- (NSArray *)studiesRelatedToAnyOf:", 1)[0]
        self.assertIn("MIN(HorosPatientPredicateBatchSize, predicates.count - index)", batch)
        self.assertIn("orPredicateWithSubpredicates:batch", batch)
        self.assertIn("andPredicateWithSubpredicates:@[patients, restriction]", batch)
        self.assertIn("NSMutableOrderedSet *matches", batch)
        expand = BROWSER.split("- (NSArray *)studiesRelatedToAnyOf:", 1)[1].split(
            "- (NSPredicate *)samePatientStudiesPredicateForStudy:", 1)[0]
        self.assertIn("nonSurgicalProcedureStudiesPredicate", expand)
        self.assertIn("excludingFormats:processed", expand)
        self.assertIn("restrictedTo:imaging", expand)
        self.assertIn("pending = next", expand)
        self.assertNotIn("_samePatientStudyGroupCache", expand)
        events = BROWSER.split("- (NSArray *)surgicalProcedureEventsForPatientStudies:", 1)[1].split(
            "- (BOOL)searchIncludesSeriesDescriptions", 1)[0]
        self.assertIn("ANY series.name ==[cd] %@ OR ANY series.seriesDescription ==[cd] %@", events)
        self.assertIn("restrictedTo:surgery", events)
        self.assertNotIn("studiesRelatedToAnyOf:", events)


if __name__ == "__main__":
    unittest.main()
