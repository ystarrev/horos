"""Disk-space source contracts and path/threshold models; no app or database writes."""

from pathlib import Path
import tempfile
import unittest

from test_metal4_scout import declaration


ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources"
DATABASE = (SOURCES / "DicomDatabase.mm").read_text()
HEADER = (SOURCES / "DicomDatabase.h").read_text()
CLEAN = (SOURCES / "DicomDatabase+Clean.mm").read_text()
MIB = 1024 * 1024


def method(signature, source=CLEAN):
    if source is CLEAN:
        source = source.split("@implementation DicomDatabase (Clean)", 1)[1]
    return declaration(signature, source)


def critical_warning(active, capacity, free):
    if not active or capacity is None or free is None:
        return False
    return free // MIB < min(300, capacity // MIB // 100)


def cleaning_limit_mb(capacity, setting):
    return int(-setting / 100 * (capacity // MIB)) if setting < 0 else int(setting)


class DatabaseStorageSpaceTests(unittest.TestCase):
    def test_one_capacity_query_uses_the_resolved_data_folder(self):
        body = method("-(NSDictionary*)storageFileSystemAttributes", DATABASE)
        self.assertIn("NSString *storagePath = self.dataDirPath", body)
        self.assertIn("attributesOfFileSystemForPath:storagePath error:&error", body)
        self.assertIn("NSFileSystemSize", body)
        self.assertIn("NSFileSystemFreeSize", body)
        self.assertIn("return nil", body)
        self.assertNotRegex(body, r"NSHomeDirectory|defaultDatabase|defaultBaseDirPath|dataBaseDirPath|confirmDirectory")
        self.assertIn("-(NSDictionary*)storageFileSystemAttributes", HEADER)
        path = method("-(NSString*)dataDirPath", DATABASE)
        self.assertIn('@"DATABASE.noindex"', path)
        self.assertIn("stringByResolvingSymlinksAndAliases", path)

    def test_all_disk_checks_share_the_storage_query_not_the_sql_parent(self):
        full = method("-(BOOL)isFileSystemFreeSizeLimitReached", DATABASE)
        self.assertIn("[self storageFileSystemAttributes]", full)
        self.assertNotIn("attributesOfFileSystemForPath:", full + CLEAN)
        self.assertIn("currentTime-_timeOfLastIsFileSystemFreeSizeLimitReachedVerification > 20", full)
        self.assertIn("MIN(300, sizeMegaBytes/100)", full)
        # Capacity errors still suspend importing; a warning must separately
        # verify actual capacity instead of interpreting this as a full disk.
        self.assertIn("else return YES", full)

    def test_independent_workers_are_matched_to_the_active_database_owner(self):
        body = method("-(BOOL)isActiveLocalDatabase", DATABASE)
        self.assertIn("if (!self.isLocal) return NO", body)
        self.assertIn("self.mainDatabase ?: self", body)
        self.assertIn("@synchronized([DicomDatabase class])", body)
        self.assertIn("DicomDatabase.activeLocalDatabase", body)
        self.assertIn("owner == active", body)
        self.assertIn("[owner.baseDirPath isEqualToString:active.baseDirPath]", body)
        self.assertNotIn("managedObjectContext", body)

    def test_only_active_database_can_be_cleaned_for_free_space(self):
        for signature in ("-(void)cleanForFreeSpace {", "-(void)cleanForFreeSpaceMB:"):
            with self.subTest(method=signature):
                body = method(signature)
                self.assertIn("self.isReadOnly || !self.isActiveLocalDatabase", body)
                self.assertLess(body.index("!self.isActiveLocalDatabase"), body.index("[_cleanLock lock]"))
                self.assertIn("[self storageFileSystemAttributes]", body)

    def test_database_switch_stops_further_space_triggered_deletions(self):
        body = method("-(void)cleanForFreeSpaceMB:")
        guard = body.index("if (!self.isActiveLocalDatabase) break")
        self.assertLess(body.index("for (NSArray* sd in studiesDates)"), guard)
        self.assertLess(guard, body.index("unlink(path.fileSystemRepresentation)"))
        self.assertIn("if (!fsattrs) break", body)

    def test_existing_study_protections_and_cleanup_limit_are_unchanged(self):
        body = method("-(void)cleanForFreeSpaceMB:")
        for token in ("study.lockedStudy", "dontDeleteStudiesWithComments", "study.albums.count > 0",
                      "[study.dateAdded timeIntervalSinceNow] > -60*60*2", "MAXSTUDYDELETE"):
            self.assertIn(token, body)
        self.assertIn("#define MAXSTUDYDELETE 50", CLEAN)
        self.assertIn("if ([self isFileSystemFreeSizeLimitReached])", method("-(void)cleanForFreeSpace {"))

    def test_all_dialogs_recheck_active_database_and_capacity_on_presentation(self):
        for signature, presentation in (
            ("-(void)_cleanForFreeSpaceWarning {", "HorosBeginAlertSheet("),
            ("- (void) _cleanForFreeSpaceLimitSoonReachedWarning", "[alert runModal]"),
            ("- (void) _cleanDisplayWarningAboutTryingToDeleteRecentlyAddedStudy", "HorosPresentCriticalAlert("),
        ):
            with self.subTest(method=signature):
                body = method(signature)
                self.assertIn("!self.isActiveLocalDatabase", body)
                self.assertIn("[self storageFileSystemAttributes]", body)
                self.assertIn("if (!attributes)", body)
                self.assertLess(body.index("!self.isActiveLocalDatabase"), body.index(presentation))
                self.assertLess(body.index("if (!attributes)"), body.index(presentation))
                self.assertIn("_storageSpaceWarningDetailsForAttributes:attributes", body)

    def test_critical_warning_requires_fresh_confirmed_low_capacity(self):
        body = method("-(void)_cleanForFreeSpaceWarning {")
        self.assertIn("if (freeMB >= MIN(300ULL, sizeMB/100)) return", body)
        self.assertLess(body.index("if (!attributes)"), body.index("_showingCleanForFreeSpaceWarning = YES"))
        self.assertLess(body.index('@"hideListenerError"'), body.index("_showingCleanForFreeSpaceWarning = YES"))

    def test_near_limit_warning_rechecks_current_settings(self):
        body = method("- (void) _cleanForFreeSpaceLimitSoonReachedWarning")
        self.assertIn('@"AUTOCLEANINGSPACE"', body)
        self.assertIn("[self _cleaningFreeSpaceMBForAttributes:attributes]", body)
        self.assertIn("requestedMB == 0 || freeMB > requestedMB * 1.2", body)
        self.assertIn("_cleanForFreeSpaceLimitSoonReachedDisplayed = NO", body)
        self.assertIn('@"hideCleanForFreeSpaceLimitSoonReachedWarning"', body)

    def test_warning_names_the_database_volume_folder_and_available_capacity(self):
        body = method("-(NSString*)_storageSpaceWarningDetailsForAttributes:")
        self.assertIn("NSURLVolumeNameKey", body)
        self.assertIn("self.dataDirPath", body)
        self.assertIn("NSByteCountFormatter", body)
        self.assertIn("NSFileSystemFreeSize", body)
        for label in ("Database:", "Volume:", "Storage folder:", "Available space:"):
            self.assertIn(label, body)

    def test_incoming_files_are_not_removed_when_capacity_is_unknown(self):
        start = DATABASE.index("BOOL capacityKnown = [self storageFileSystemAttributes] != nil")
        end = DATABASE.index("dispatch_async(dispatch_get_main_queue()", start)
        branch = DATABASE[start:end]
        known, unknown = branch.split("} else {", 1)
        self.assertIn("if (capacityKnown)", known)
        self.assertIn("removeItemAtPath:self.incomingDirPath", known)
        self.assertNotIn("removeItemAtPath", unknown)
        self.assertIn("Incoming files have been kept for retry", unknown)
        self.assertIn("self.dataDirPath", known)
        self.assertIn("self.dataDirPath", unknown)

    def test_symlinked_storage_model_chooses_the_image_target_not_index_volume(self):
        with tempfile.TemporaryDirectory(prefix="horos-storage-paths-") as directory:
            root = Path(directory).resolve()
            internal = root / "internal" / "Horos Data"
            external = root / "T7" / "DATABASE.noindex"
            internal.mkdir(parents=True)
            external.mkdir(parents=True)
            (internal / "DATABASE.noindex").symlink_to(external, target_is_directory=True)
            resolved = (internal / "DATABASE.noindex").resolve(strict=True)
            self.assertEqual(resolved, external)
            self.assertNotEqual(resolved.parent, internal)
            capacities = {internal: 791 * MIB, external: 2300 * 1024 * MIB}
            self.assertEqual(capacities[resolved], 2300 * 1024 * MIB)

    def test_unmounted_storage_model_does_not_fall_back_to_internal_volume(self):
        with tempfile.TemporaryDirectory(prefix="horos-storage-missing-") as directory:
            root = Path(directory).resolve()
            (root / "DATABASE.noindex").symlink_to(root / "unmounted-T7" / "DATABASE.noindex")
            with self.assertRaises(FileNotFoundError):
                (root / "DATABASE.noindex").resolve(strict=True)

    def test_critical_threshold_boundary_and_unknown_capacity_models(self):
        capacity = 4 * 1024 * 1024 * MIB
        self.assertTrue(critical_warning(True, capacity, 299 * MIB))
        self.assertFalse(critical_warning(True, capacity, 300 * MIB))
        self.assertFalse(critical_warning(True, capacity, 2300 * 1024 * MIB))
        self.assertFalse(critical_warning(False, capacity, 0))
        self.assertFalse(critical_warning(True, None, None))
        self.assertFalse(critical_warning(True, capacity, None))
        self.assertTrue(critical_warning(True, 1000 * MIB, 9 * MIB))
        self.assertFalse(critical_warning(True, 1000 * MIB, 10 * MIB))

    def test_absolute_and_percentage_limits_use_the_same_storage_capacity(self):
        external = 4 * 1024 * 1024 * MIB
        internal = 926 * 1024 * MIB
        self.assertEqual(cleaning_limit_mb(external, 1024), 1024)
        self.assertEqual(cleaning_limit_mb(external, -10), 419430)
        self.assertNotEqual(cleaning_limit_mb(external, -10), cleaning_limit_mb(internal, -10))
        body = method("-(unsigned long long)_cleaningFreeSpaceMBForAttributes:")
        self.assertIn("[attributes objectForKey:NSFileSystemSize]", body)
        self.assertNotIn("attributesOfFileSystemForPath", body)


if __name__ == "__main__":
    unittest.main()
