#import "HorosAlertCompatibility.h"
/*=========================================================================
 This file is part of the Horos Project (www.horosproject.org)
 
 Horos is free software: you can redistribute it and/or modify
 it under the terms of the GNU Lesser General Public License as published by
 the Free Software Foundation,  version 3 of the License.
 
 The Horos Project was based originally upon the OsiriX Project which at the time of
 the code fork was licensed as a LGPL project.  However, not all of the the source-code
 was properly documented and file headers were not all updated with the appropriate
 license terms. The Horos Project, originally was licensed under the  GNU GPL license.
 However, contributors to the software since that time have agreed to modify the license
 to the GNU LGPL in order to be conform to the changes previously made to the
 OsiriX Project.
 
 Horos is distributed in the hope that it will be useful, but
 WITHOUT ANY WARRANTY EXPRESS OR IMPLIED, INCLUDING ANY WARRANTY OF
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE OR USE.  See the
 GNU Lesser General Public License for more details.
 
 You should have received a copy of the GNU Lesser General Public License
 along with Horos.  If not, see http://www.gnu.org/licenses/lgpl.html
 
 Prior versions of this file were published by the OsiriX team pursuant to
 the below notice and licensing protocol.
 ============================================================================
 Program:   OsiriX
  Copyright (c) OsiriX Team
  All rights reserved.
  Distributed under GNU - LGPL
  
  See http://www.osirix-viewer.com/copyright.html for details.
     This software is distributed WITHOUT ANY WARRANTY; without even
     the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
     PURPOSE.
 ============================================================================*/

#import "DicomDatabase.h"
#import "HorosActivityScope.h"
#import "NSString+N2.h"
#import "NSString+SymlinksAndAliases.h"
#import "Notifications.h"
#import "DicomAlbum.h"
#import "NSException+N2.h"
#import "N2MutableUInteger.h"
#import "NSFileManager+N2.h"
#import "N2Debug.h"
#import "DicomImage.h"
#import "DicomStudy.h"
#import "DicomSeries.h"
#import "DicomFile.h"
#import "DicomFileDCMTKCategory.h"
#import "HorosSwiftInterop.h"
#import "ThreadsManager.h"
#import "AppController.h"
#import "NSDictionary+N2.h"
#import "BrowserControllerDCMTKCategory.h"
#import "NSThread+N2.h"
#import "NSArray+N2.h"
#import "DicomDatabase+DCMTK.h"
#import "NSError+OsiriX.h"
#import "DCMAbstractSyntaxUID.h"
#import "DCMTKStudyQueryNode.h"
#import "N2Debug.h"
#import "NSUserDefaults+OsiriX.h"
#import "DataNodeIdentifier.h"
#import "NSThread+N2.h"
#import "N2Stuff.h"
#import "ThreadModalForWindowController.h"
#import "NSNotificationCenter+N2.h"
#import "Wait.h"
#import "WaitRendering.h"
#import "SRAnnotation.h"
#import "ROI.h"
#import "DicomDatabase+Clean.h"
#import "DicomDatabase+Routing.h"
#import <QuartzCore/QuartzCore.h>
#include <copyfile.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <unistd.h>

NSString* const CurrentDatabaseVersion = @"2.5";
NSString* const HorosLegacyOsiriXBrushROIPredicateFormat = @"SUBQUERY(series, $series, ($series.name ==[cd] \"OsiriX ROI SR\" OR $series.seriesDescription ==[cd] \"OsiriX ROI SR\") AND SUBQUERY($series.images, $image, $image.rotationAngle == 987654).@count > 0).@count > 0";

// ROI SR images are never displayed; their unused rotation field keeps this database-only classification queryable.
static const double HorosLegacyOsiriXBrushROIMarker = 987654.0;
static const double HorosLegacyOsiriXVectorROIMarker = -987654.0;

static NSUInteger HorosROIMetadataAtPath(NSString *path, BOOL *hasBrushMask, BOOL *readable)
{
    if (hasBrushMask)
        *hasBrushMask = NO;
    if (readable)
        *readable = NO;
    if (path.length == 0)
        return 0;

    @try
    {
        NSData *archive = [SRAnnotation roiFromDICOM:path];
        if (archive == nil)
            return 0;

        NSArray *rois = [SRAnnotation unarchiveROIsFromCompatibilityData:archive];
        if ([rois isKindOfClass:[NSArray class]] == NO)
            return 0;

        if (readable)
            *readable = YES;

        for (id object in rois)
        {
            if ([object isKindOfClass:[ROI class]] == NO)
                continue;

            ROI *roi = object;
            if (roi.type != tPlain || roi.textureBuffer == NULL || roi.textureWidth <= 0 || roi.textureHeight <= 0)
                continue;

            NSUInteger width = (NSUInteger)roi.textureWidth;
            NSUInteger height = (NSUInteger)roi.textureHeight;
            if (width > NSUIntegerMax / height)
                continue;

            const unsigned char *pixels = roi.textureBuffer;
            NSUInteger pixelCount = width * height;
            for (NSUInteger pixelIndex = 0; pixelIndex < pixelCount; pixelIndex++)
            {
                if (pixels[pixelIndex] != 0)
                {
                    if (hasBrushMask)
                        *hasBrushMask = YES;
                    return rois.count;
                }
            }
        }

        return rois.count;
    }
    @catch (NSException *exception)
    {
        NSLog(@"Unable to read ROI archive at %@: %@", path, exception.reason ?: exception.name);
        return 0;
    }
}

static NSUInteger HorosROICountAtPath(NSString *path)
{
    return HorosROIMetadataAtPath(path, NULL, NULL);
}

static NSString *HorosROIReferencedSOPInstanceUID(NSString *reference, NSNumber **frameID)
{
    if (frameID)
        *frameID = nil;
    if (reference.length == 0)
        return nil;

    NSRange dashRange = [reference rangeOfString:@"-" options:NSBackwardsSearch];
    if (dashRange.location == NSNotFound || dashRange.location + 1 >= reference.length)
        return reference;

    NSString *frameSuffix = [reference substringFromIndex:dashRange.location + 1];
    NSScanner *scanner = [NSScanner scannerWithString:frameSuffix];
    NSInteger frameValue = 0;
    if ([scanner scanInteger:&frameValue] == NO || scanner.isAtEnd == NO)
        return reference;

    if (frameID && frameValue > 0)
        *frameID = [NSNumber numberWithInteger:frameValue];
    return [reference substringToIndex:dashRange.location];
}

static BOOL HorosIsDICOMCopyCandidate(NSString *path)
{
    // This is a copy filter, not validation. Indexing still parses the local copy.
    // Part 10 files need only their preamble and magic; raw datasets use DCMTK.
    unsigned char header[132];
    size_t count = 0;
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    if (fd >= 0)
    {
        while (count < sizeof(header))
        {
            ssize_t n = read(fd, header + count, sizeof(header) - count);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) break;
            count += (size_t)n;
        }
        close(fd);
        if (count == sizeof(header) && memcmp(header + 128, "DICM", 4) == 0)
            return YES;
    }
    return [DicomFile isDICOMFile:path];
}

static BOOL HorosCopyFileDataWithLargeBuffer(const char *sourcePath, const char *destinationPath, int *failureErrno)
{
    BOOL success = NO;
    int sourceFD = -1, destinationFD = -1;
    int savedErrno = 0;
    void *buffer = NULL;
    const size_t bufferSize = 1024 * 1024;
    mode_t destinationMode = 0666;

    sourceFD = open(sourcePath, O_RDONLY);
    if (sourceFD < 0)
        goto done;

    destinationFD = open(destinationPath, O_WRONLY | O_CREAT | O_EXCL, destinationMode);
    if (destinationFD < 0)
        goto done;

    buffer = malloc(bufferSize);
    if (buffer == NULL)
    {
        errno = ENOMEM;
        goto done;
    }

    while (YES)
    {
        ssize_t bytesRead = read(sourceFD, buffer, bufferSize);
        if (bytesRead < 0 && errno == EINTR)
            continue;
        if (bytesRead == 0)
            break;
        if (bytesRead < 0)
            goto done;

        char *writeCursor = (char *)buffer;
        ssize_t bytesLeft = bytesRead;
        while (bytesLeft > 0)
        {
            ssize_t bytesWritten = write(destinationFD, writeCursor, bytesLeft);
            if (bytesWritten < 0 && errno == EINTR)
                continue;
            if (bytesWritten <= 0)
            {
                if (bytesWritten == 0)
                    errno = EIO;
                goto done;
            }

            writeCursor += bytesWritten;
            bytesLeft -= bytesWritten;
        }
    }

    if (close(destinationFD) != 0)
    {
        destinationFD = -1;
        goto done;
    }
    destinationFD = -1;
    success = YES;

done:
    if (success == NO)
        savedErrno = errno;
    if (buffer)
        free(buffer);
    if (sourceFD >= 0)
        close(sourceFD);
    if (destinationFD >= 0)
        close(destinationFD);
    if (success == NO)
        unlink(destinationPath);
    if (failureErrno)
        *failureErrno = savedErrno;

    return success;
}


// Temporary import timings complement QRVIEW without logging file or patient identifiers.
static NSString *const HorosIncomingTraceKey = @"HorosIncomingTrace";
static NSString *const HorosIncomingNotificationTimeKey = @"HorosIncomingNotificationTime";
static NSString *const HorosIncomingInteractiveKey = @"HorosIncomingInteractive";

@interface HorosIncomingImportTrace : NSObject
@property(nonatomic, copy) NSString *token;
@property(nonatomic) CFTimeInterval started;
- (void)record:(NSString *)stage since:(CFTimeInterval)started count:(NSUInteger)count;
- (void)record:(NSString *)stage duration:(CFTimeInterval)duration count:(NSUInteger)count;
@end

@implementation HorosIncomingImportTrace
- (instancetype)init {
    if ((self = [super init])) {
        self.token = [[NSUUID UUID].UUIDString substringToIndex:8];
        self.started = CACurrentMediaTime();
    }
    return self;
}
- (void)dealloc {
    [_token release];
    [super dealloc];
}
- (void)record:(NSString *)stage since:(CFTimeInterval)started count:(NSUInteger)count {
    [self record:stage duration:CACurrentMediaTime() - started count:count];
}
- (void)record:(NSString *)stage duration:(CFTimeInterval)duration count:(NSUInteger)count {
    CFTimeInterval now = CACurrentMediaTime();
    NSLog(@"QRIMPORT %@ %@ t=%.3fs work=%.1fms files=%lu clock=%.6f",
          self.token, stage, now - self.started, duration * 1000, (unsigned long)count, now);
}
@end

static HorosIncomingImportTrace *HorosCurrentIncomingTrace(void) {
    return [[NSThread currentThread].threadDictionary objectForKey:HorosIncomingTraceKey];
}

@interface DicomDatabase ()

- (NSArray *)addFilesAtPathsOnContextQueue:(NSArray *)paths postNotifications:(BOOL)postNotifications dicomOnly:(BOOL)dicomOnly rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX importedFiles:(BOOL)importedFiles returnArray:(BOOL)returnArray originalDatesAdded:(NSDictionary *)originalDatesAdded preparedResults:(NSDictionary *)preparedResults;
- (NSArray *)addFilesDescribedInDictionariesOnContextQueue:(NSArray *)dicomFilesArray postNotifications:(BOOL)postNotifications rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX importedFiles:(BOOL)importedFiles returnArray:(BOOL)returnArray originalDatesAdded:(NSDictionary *)originalDatesAdded;
- (NSInteger)importFilesFromIncomingDirOnContextQueue:(NSNumber *)showGUI listenerCompressionSettings:(int)listenerCompressionSettings;
- (void)backfillLegacyROISidecarsThread;
- (BOOL)hasInteractiveIncomingImport;
- (void)runScheduledIncomingImport:(HorosIncomingImportTrace *)trace;
- (void)importFilesFromIncomingDirUsingWorker:(DicomDatabase **)workerDatabase;
- (HorosIncomingImportTrace *)incomingImportTrace;

@property(readwrite,retain) NSString* baseDirPath;
@property(readwrite,retain) NSString* dataBaseDirPath;
@property(readonly,retain) N2MutableUInteger* dataFileIndex;
@property(readonly,retain) NSRecursiveLock* processFilesLock;
@property(readonly,retain) NSRecursiveLock* importFilesFromIncomingDirLock;
@property(readonly) NSMutableArray* compressQueue;
@property(readonly) NSMutableArray* decompressQueue;
@property(assign) NSThread* compressDecompressThread;

+(NSString*)sqlFilePathForBasePath:(NSString*)basePath;
-(void)modifyDefaultAlbums;
+(void)recomputePatientUIDsInContext:(NSManagedObjectContext*)context;

@end

@implementation DicomDatabase

+(void)initializeDicomDatabaseClass {
    [NSUserDefaultsController.sharedUserDefaultsController addObserver:(id)self forValuesKey:OsirixCanActivateDefaultDatabaseOnlyDefaultsKey options:NSKeyValueObservingOptionInitial context:[DicomDatabase class]];
}

+(void)observeValueForKeyPath:(NSString*)keyPath ofObject:(id)object change:(NSDictionary*)change context:(void*)context {
    if (context == [DicomDatabase class]) {
        if ([keyPath isEqualToString:valuesKeyPath(OsirixCanActivateDefaultDatabaseOnlyDefaultsKey)]) {
            if ([NSUserDefaults canActivateOnlyDefaultDatabase])
                [self setActiveLocalDatabase:self.defaultDatabase];
        }
    }
}

static NSString* const SqlFileName = @"Database.sql";
NSString* const OsirixDataDirName = @"Horos Data";
NSString* const O2ScreenCapturesSeriesName = NSLocalizedString(@"OsiriX Screen Captures", nil);;
static NSString* const HorosIncomingImportMinBatchSizeDefaultsKey = @"HorosIncomingImportMinBatchSize";
static NSString* const HorosIncomingImportCoalescingDelayDefaultsKey = @"HorosIncomingImportCoalescingDelay";

static NSUInteger HorosIncomingImportMinBatchSize(void)
{
    NSInteger value = [[NSUserDefaults standardUserDefaults] integerForKey:HorosIncomingImportMinBatchSizeDefaultsKey];
    if (value <= 0)
        value = 200;
    if (value < 1)
        value = 1;
    if (value > 30000)
        value = 30000;
    return (NSUInteger)value;
}

static NSTimeInterval HorosIncomingImportCoalescingDelay(void)
{
    id configuredValue = [[NSUserDefaults standardUserDefaults] objectForKey:HorosIncomingImportCoalescingDelayDefaultsKey];
    if (configuredValue == nil)
        return 2.0;

    NSTimeInterval value = [configuredValue doubleValue];
    if (value < 0)
        value = 0;
    if (value > 30)
        value = 30;
    return value;
}

static NSUInteger HorosIncomingDirectoryPendingFileCount(NSString *incomingDirPath, NSUInteger limit)
{
    if (incomingDirPath.length == 0)
        return 0;

    NSUInteger count = 0;
    N2DirectoryEnumerator *enumer = [NSFileManager.defaultManager enumeratorAtPath:incomingDirPath limitTo:-1];
    NSString *pathname = nil;
    while ((pathname = [enumer nextObject]))
    {
        NSString *lastPathComponent = [pathname lastPathComponent];
        if (lastPathComponent.length == 0 || [lastPathComponent characterAtIndex:0] == '.')
            continue;

        NSDictionary *fattrs = [enumer fileAttributes];
        if ([[fattrs objectForKey:NSFileType] isEqualToString:NSFileTypeDirectory])
            continue;

        if ([[fattrs objectForKey:NSFileSize] longLongValue] <= 0)
            continue;

        count++;
        if (limit && count >= limit)
            break;
    }

    return count;
}

+(NSString*)baseDirPathForPath:(NSString*)path {
    // were we given a path inside a OsirixDataDirName dir?
    NSArray* pathParts = path.pathComponents;
    for (int i = (long)pathParts.count-1; i >= 0; --i)
        if ([[pathParts objectAtIndex:i] isEqualToString:OsirixDataDirName]) {
            path = [NSString pathWithComponents:[pathParts subarrayWithRange:NSMakeRange(0,i+1)]];
            break;
        }
    
    // otherwise, consider the path was incomplete and just append the OsirixDataDirName element to tho path
    if (![[path lastPathComponent] isEqualToString:OsirixDataDirName])
        path = [path stringByAppendingPathComponent:OsirixDataDirName];
    
    return path;
}

+(NSString*)baseDirPathForMode:(int)mode path:(NSString*)path {
    switch (mode) {
        case 0:
            path = [[[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject] path];
#ifdef MACAPPSTORE
            NSString* temp = [self baseDirPathForPath:path];
            BOOL isDir;
            if (![NSFileManager.defaultManager fileExistsAtPath:temp isDirectory:&isDir] || !isDir)
                path = [NSFileManager.defaultManager userApplicationSupportFolderForApp];
#endif
            break;
        case 1:
            break;
        default:
            path = nil;
            break;
    }
    
    path = [self baseDirPathForPath:path];
    if (!path)
        N2LogError(@"nil path");
    else {
        NSArray *pathSeparated = [path componentsSeparatedByString:@"/"];
        
        if( pathSeparated.count >= 3)
        {
            NSString* volPath = [[pathSeparated subarrayWithRange:NSMakeRange(0,3)] componentsJoinedByString:@"/"];
            
            if ([path hasPrefix:@"/Volumes/"] && ![NSFileManager.defaultManager fileExistsAtPath:volPath])
                return nil; // not mounted
        }
        
        [NSFileManager.defaultManager confirmDirectoryAtPath:path];
    }
    
    return path;
}

+(NSString*)defaultBaseDirPath {
    NSString* path = nil;
    @try {
        path = [self baseDirPathForMode:[[NSUserDefaults standardUserDefaults] integerForKey:@"DATABASELOCATION"] path:[[NSUserDefaults standardUserDefaults] stringForKey: @"DATABASELOCATIONURL"]];
        if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {	// STILL NOT AVAILABLE?? Use the default folder.. and reset this strange URL..
            [[NSUserDefaults standardUserDefaults] setInteger: 0 forKey: @"DATABASELOCATION"];
            [[NSUserDefaults standardUserDefaults] setInteger: 0 forKey: @"DEFAULT_DATABASELOCATION"];
            path = [self baseDirPathForMode:[[NSUserDefaults standardUserDefaults] integerForKey:@"DATABASELOCATION"] path:[[NSUserDefaults standardUserDefaults] stringForKey: @"DATABASELOCATIONURL"]];
        }
    } @catch (NSException* e) {
        N2LogExceptionWithStackTrace(e);
    }
    
    return path;
}

#pragma Factory

static DicomDatabase* defaultDatabase = nil;

+(DicomDatabase*)defaultDatabase {
    @synchronized(self) {
        if (!defaultDatabase)
        {
            WaitRendering *w = nil;
            
            if( [[NSUserDefaults standardUserDefaults] boolForKey: @"eraseEntireDBAtStartup"])
            {
                NSString *databaseDir = [[[self defaultBaseDirPath] stringByAppendingPathComponent:@"DATABASE.noindex"] stringByResolvingSymlinksAndAliases];
                
                if( [NSThread isMainThread])
                {
                    w = [[[WaitRendering alloc] init:NSLocalizedString(@"Erase Entire Database...", nil)] autorelease];
                    [w showWindow:self];
                }
                
                [[NSFileManager defaultManager] removeItemAtPath: databaseDir  error: nil];
                [[NSFileManager defaultManager] createDirectoryAtPath: databaseDir withIntermediateDirectories: NO attributes: nil error: nil];
            }
            
            NSString *dbName = nil;
            
            for( NSDictionary *d in [[NSUserDefaults standardUserDefaults] objectForKey:@"localDatabasePaths"])
            {
                if( [[d valueForKey:@"Path"] isEqualToString: [[self defaultBaseDirPath] stringByDeletingLastPathComponent]])
                    dbName = [d valueForKey: @"Description"];
            }
            
            if( dbName == nil)
                dbName = [[[[self defaultBaseDirPath] stringByDeletingLastPathComponent] lastPathComponent] stringByAppendingString: NSLocalizedString( @" DB", @"DB = DataBase")];
            
            defaultDatabase = [[self databaseAtPath:[self defaultBaseDirPath] name: dbName] retain];
            
            if( [[NSUserDefaults standardUserDefaults] boolForKey: @"eraseEntireDBAtStartup"])
            {
                NSArray *studies = [defaultDatabase objectsForEntity: defaultDatabase.studyEntity];
                
                for (DicomStudy *study in studies)
                    [defaultDatabase.managedObjectContext deleteObject:study];
                
                [defaultDatabase save:NULL];
            }
            
            [w close];
        }
    }
    
    return defaultDatabase;
}

static NSMutableDictionary *databasesDictionary = [[NSMutableDictionary alloc] init];
static NSRecursiveLock *databasesDictionaryLock = [[NSRecursiveLock alloc] init];

+(NSArray*)allDatabases
{
    [databasesDictionaryLock lock];
    
    NSMutableArray* mainDatabases = [NSMutableArray array];
    
    for (NSValue *value in [databasesDictionary allValues])
    {
        DicomDatabase* db = (DicomDatabase*) [value pointerValue];
        
        if ([db isMainDatabase])
            [mainDatabases addObject:db];
    }
    
    [databasesDictionaryLock unlock];
    
    return mainDatabases;
}

+(void)knowAbout:(DicomDatabase*)db
{
    if (db && db.baseDirPath)
    {
        [databasesDictionaryLock lock];
        
        if (![[databasesDictionary allValues] containsObject: [NSValue valueWithPointer: db]] && ![databasesDictionary objectForKey:db.baseDirPath])
        {
            [databasesDictionary setObject: [NSValue valueWithPointer: db] forKey:db.baseDirPath];
        }
        else
        {
            NSValue* k = [NSValue valueWithPointer: db];
            
            if (![databasesDictionary objectForKey:k])
                [databasesDictionary setObject: [NSValue valueWithPointer: db] forKey:k];
        }
        
        [databasesDictionaryLock unlock];
    }
}

+(DicomDatabase*)databaseAtPath:(NSString*)path {
    return [[self class] databaseAtPath:path name:nil];
}

+(DicomDatabase*)databaseAtPath:(NSString*)path name:(NSString*)name
{
    path = [self baseDirPathForPath:path];
    
    DicomDatabase* database = nil;
    
    [databasesDictionaryLock lock];
    
    database = (DicomDatabase*) [[databasesDictionary objectForKey:path] pointerValue];
    [[database retain] autorelease]; // It was a weak link in databasesDictionary : add it to the current autorelease pool
    
    [databasesDictionaryLock unlock];
    
    if (database) return database;
    
    database = [[[[self class] alloc] initWithPath:[self sqlFilePathForBasePath:path]] autorelease];
    database.name = name;
    return database;
}

+(DicomDatabase*)existingDatabaseAtPath:(NSString*)path
{
    DicomDatabase *database = nil;
    
    [databasesDictionaryLock lock];
    {
        database = (DicomDatabase*) [[databasesDictionary objectForKey:[self baseDirPathForPath:path]] pointerValue];
        [[database retain] autorelease]; // It was a weak link in databasesDictionary : add it to the current autorelease pool
    }
    [databasesDictionaryLock unlock];
    
    return database;
}

+(DicomDatabase*)databaseForContext:(NSManagedObjectContext*)c
{
    DicomDatabase *db = nil;
    
    if( [c isKindOfClass: [N2ManagedObjectContext class]])
        db = (DicomDatabase*) [(N2ManagedObjectContext*)c database];
    
    if( !db)
        N2LogStackTrace( @"databaseForContext == nil");
    
    return db;
}

static DicomDatabase* activeLocalDatabase = nil;
static NSString* const HorosActiveLocalDatabasePathDefaultsKey = @"HorosActiveLocalDatabasePath";

+(DicomDatabase*)activeLocalDatabase {
    @synchronized(self) {
        if (activeLocalDatabase)
            return activeLocalDatabase;

        if ([NSUserDefaults canActivateAnyLocalDatabase])
        {
            NSString *path = [[NSUserDefaults standardUserDefaults] stringForKey:HorosActiveLocalDatabasePathDefaultsKey];
            if (path.length)
            {
                NSString *baseDirPath = [self baseDirPathForPath:path];
                if (baseDirPath.length && [[NSFileManager defaultManager] fileExistsAtPath:baseDirPath])
                {
                    NSString *name = nil;
                    for (NSDictionary *databaseSource in [[NSUserDefaults standardUserDefaults] objectForKey:@"localDatabasePaths"])
                    {
                        if ([baseDirPath isEqualToString:[self baseDirPathForPath:[databaseSource objectForKey:@"Path"]]])
                        {
                            name = [databaseSource objectForKey:@"Description"];
                            break;
                        }
                    }
                    activeLocalDatabase = [[self databaseAtPath:baseDirPath name:name] retain];
                    return activeLocalDatabase;
                }
            }
        }

        return self.defaultDatabase;
    }
}

+(void)setActiveLocalDatabase:(DicomDatabase*)ldb {
    if (!ldb.isLocal)
        return;

    @synchronized(self) {
        DicomDatabase *currentActiveLocalDatabase = self.activeLocalDatabase;

        if ([NSUserDefaults canActivateAnyLocalDatabase] && ldb.baseDirPath.length && ![ldb.baseDirPath isEqualToString:self.defaultDatabase.baseDirPath])
            [[NSUserDefaults standardUserDefaults] setObject:ldb.baseDirPath forKey:HorosActiveLocalDatabasePathDefaultsKey];
        else
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:HorosActiveLocalDatabasePathDefaultsKey];

        if (ldb != currentActiveLocalDatabase) {
            [activeLocalDatabase release];
            activeLocalDatabase = [ldb retain];
            [NSNotificationCenter.defaultCenter postNotificationName:OsirixActiveLocalDatabaseDidChangeNotification object:nil];
        }
    }
}

#pragma mark Instance

@synthesize baseDirPath = _baseDirPath, dataBaseDirPath = _dataBaseDirPath, dataFileIndex = _dataFileIndex, name = _name, timeOfLastModification = _timeOfLastModification;
@synthesize isReadOnly = _isReadOnly;
@synthesize sourcePath = _sourcePath;
@synthesize processFilesLock = _processFilesLock;
@synthesize importFilesFromIncomingDirLock = _importFilesFromIncomingDirLock;
@synthesize hasPotentiallySlowDataAccess = _hasPotentiallySlowDataAccess;
@synthesize compressQueue = _compressQueue, decompressQueue = _decompressQueue, compressDecompressThread = _compressDecompressThread;


-(DataNodeIdentifier*)dataNodeIdentifier {
    return [LocalDatabaseNodeIdentifier localDatabaseNodeIdentifierWithPath:self.baseDirPath];
}

-(NSString*)description {
    return [NSString stringWithFormat:@"<%@ 0x%08lx> \"%@\"", self.className, (long) self, self.name];
}

+(NSString*)modelName
{
    return @"OsiriXDB_DataModel.momd";
}

-(BOOL) deleteSQLFileIfOpeningFailed
{
    return YES;
}

-(NSManagedObjectModel*)managedObjectModel {
    static NSManagedObjectModel* managedObjectModel = NULL;
    if (!managedObjectModel)
        managedObjectModel = [[NSManagedObjectModel alloc] initWithContentsOfURL:[NSURL fileURLWithPath:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent: DicomDatabase.modelName]]];
    return managedObjectModel;
}


-(id)initWithPath:(NSString*)p context:(NSManagedObjectContext*)c mainDatabase:(N2ManagedDatabase*)mainDbReference // reminder: context may be nil (assigned in -[N2ManagedDatabase initWithPath:] after calling this method)
{
    @try {
        p = [DicomDatabase baseDirPathForPath:p];
        p = [p stringByResolvingSymlinksAndAliases];
        
        if (!mainDbReference)
            mainDbReference = [DicomDatabase existingDatabaseAtPath:p];
        
        [NSFileManager.defaultManager confirmDirectoryAtPath:p];
        
        NSString* sqlFilePath = [DicomDatabase sqlFilePathForBasePath:p];
        BOOL isNewFile = ![NSFileManager.defaultManager fileExistsAtPath:sqlFilePath];
        
        // init and register
        
        self.baseDirPath = p;
        _dataBaseDirPath = [NSString stringWithContentsOfFile:[p stringByAppendingPathComponent:@"DBFOLDER_LOCATION"] encoding:NSUTF8StringEncoding error:NULL];
        if (!_dataBaseDirPath) _dataBaseDirPath = p; // TODO: what if this path is not mounted?
        [_dataBaseDirPath retain];
        
        BOOL isNewDb = ![NSFileManager.defaultManager fileExistsAtPath:[self dataDirPath]];
        
        self = [super initWithPath:sqlFilePath context:c mainDatabase:mainDbReference];
        
        [DicomDatabase knowAbout:self]; // retains self
        
        // post-init
        
        if (self.isMainDatabase) // is main (not independent)
        {
            [NSFileManager.defaultManager removeItemAtPath:self.loadingFilePath error:nil];
            
            _dataFileIndex = [[N2MutableUInteger alloc] initWithUInteger:0];
            _processFilesLock = [[NSRecursiveLock alloc] init];
            _importFilesFromIncomingDirLock = [[NSRecursiveLock alloc] init];
            _incomingImportCondition = [[NSCondition alloc] init];
            
            _compressQueue = [[NSMutableArray alloc] init];
            _decompressQueue = [[NSMutableArray alloc] init];
            
            // create dirs if necessary
            [NSFileManager.defaultManager confirmDirectoryAtPath:self.dataDirPath];
            [NSFileManager.defaultManager confirmDirectoryAtPath:self.incomingDirPath];
            [NSFileManager.defaultManager confirmDirectoryAtPath:self.tempDirPath];
            [NSFileManager.defaultManager confirmDirectoryAtPath:self.reportsDirPath];
            [NSFileManager.defaultManager confirmDirectoryAtPath:self.dumpDirPath];
            
            if (self.baseDirPath) strncpy(baseDirPathC, self.baseDirPath.fileSystemRepresentation, sizeof(baseDirPathC)); else baseDirPathC[0] = 0;
            if (self.incomingDirPath) strncpy(incomingDirPathC, self.incomingDirPath.fileSystemRepresentation, sizeof(incomingDirPathC)); else incomingDirPathC[0] = 0;
            if (self.tempDirPath) strncpy(tempDirPathC, self.tempDirPath.fileSystemRepresentation, sizeof(tempDirPathC)); else tempDirPathC[0] = 0;
            
            // if a TOBEINDEXED dir exists, move it into INCOMING so we will import the data
            
            if ([NSFileManager.defaultManager fileExistsAtPath:self.toBeIndexedDirPath])
                [NSFileManager.defaultManager moveItemAtPath:self.toBeIndexedDirPath toPath:[self.incomingDirPath stringByAppendingPathComponent:self.toBeIndexedDirPath.lastPathComponent] error:NULL];
            
            [self checkForHtmlTemplates];
            
            if (isNewFile && [NSThread isMainThread] && ![p hasPrefix:@"/tmp/"] && !isNewDb) {
                [NSThread.currentThread enterOperation];
                NSThread.currentThread.name = NSLocalizedString(@"Rebuilding default OsiriX database...", nil);
                ThreadModalForWindowController* tmfwc = [[ThreadModalForWindowController alloc] initWithThread:[NSThread currentThread] window:nil];
                [self rebuild:YES];
                [tmfwc invalidate];
                [tmfwc release];
                [NSThread.currentThread exitOperation];
            }
            
            if (isNewFile && ![p hasPrefix:@"/tmp/"])
                [self addDefaultAlbums];
            [self modifyDefaultAlbums];
            
            [DicomDatabase syncImportFilesFromIncomingDirTimerWithUserDefaults];
        }
        else // is independentDatabase
        {
            _dataFileIndex = [[self.mainDatabase dataFileIndex] retain];
            _processFilesLock = [[self.mainDatabase processFilesLock] retain];
            _importFilesFromIncomingDirLock = [[self.mainDatabase importFilesFromIncomingDirLock] retain];
            _hasPotentiallySlowDataAccess = [self.mainDatabase hasPotentiallySlowDataAccess];
            
            _compressQueue = [[self.mainDatabase compressQueue] retain];
            _decompressQueue = [[self.mainDatabase decompressQueue] retain];
            
            
            [NSNotificationCenter.defaultCenter addObserver:mainDbReference selector:@selector(observeIndependentDatabaseNotification:) name:_O2AddToDBAnywayNotification object:self];
            [NSNotificationCenter.defaultCenter addObserver:mainDbReference selector:@selector(observeIndependentDatabaseNotification:) name:_O2AddToDBAnywayCompleteNotification object:self];
            // the followindo notifications look like the previous ones but they're not the same. do not remove them! viewercontroller needs them ot it won't update the preview matrix with the added images
            [NSNotificationCenter.defaultCenter addObserver:mainDbReference selector:@selector(observeIndependentDatabaseNotification:) name:OsirixAddToDBNotification object:self];
            [NSNotificationCenter.defaultCenter addObserver:mainDbReference selector:@selector(observeIndependentDatabaseNotification:) name:OsirixAddToDBCompleteNotification object:self];
            [NSNotificationCenter.defaultCenter addObserver:mainDbReference selector:@selector(observeIndependentDatabaseNotification:) name:OsirixAddNewStudiesDBNotification object:self];
            [NSNotificationCenter.defaultCenter addObserver:mainDbReference selector:@selector(observeIndependentDatabaseNotification:) name:O2DatabaseInvalidateAlbumsCacheNotification object:self];
        }
        
        [self initRouting];
        [self initClean];
        
    }
    @catch (NSException *e) {
        N2LogExceptionWithStackTrace( e);
        
        if( [NSThread isMainThread])
            HorosPresentAlert( NSLocalizedString( @"Database", nil), @"%@", NSLocalizedString( @"OK", nil), nil, nil, e.reason);
        
        [self autorelease];
        return nil;
    }
    
    return self;
}

-(oneway void) release
{
    [databasesDictionaryLock lock];
    [super release];
    [databasesDictionaryLock unlock];
}

-(void)dealloc
{
    if( _deallocating)
        return;
    _deallocating = YES;
    
    BOOL found = NO;
    for(id key in [NSDictionary dictionaryWithDictionary: databasesDictionary])
    {
        if( [[databasesDictionary objectForKey: key] pointerValue] == (void*) self)
        {
            [databasesDictionary removeObjectForKey: key];
            found = YES;
        }
    }
    if( found == NO)
        N2LogStackTrace( @"*************** WTF");
    
#ifndef NDEBUG
    if( databasesDictionary.count > 50)
        NSLog( @"******** WARNING databasesDictionary.count is very high = %lu", (unsigned long)databasesDictionary.count);
#endif
    
    [databasesDictionaryLock unlock]; //We are locked from -(oneway void) release
    
    [self deallocClean];
    [self deallocRouting];
    
    if (self.isMainDatabase)
    {
        NSRecursiveLock* temp;
        
        temp = _importFilesFromIncomingDirLock;
        [temp lock]; // if currently importing, wait until finished
        _importFilesFromIncomingDirLock = nil;
        [temp unlock];
        [temp release];

        [_incomingImportCondition release];
        
        temp = _processFilesLock;
        [temp lock]; // if currently importing, wait until finished
        _processFilesLock = nil;
        [temp unlock];
        [temp release];
    } else {
        [_importFilesFromIncomingDirLock release];
        [_processFilesLock release];
        [NSNotificationCenter.defaultCenter removeObserver:self.mainDatabase name:nil object:self];
    }
    
    [_dataFileIndex release];
    self.dataBaseDirPath = nil;
    self.baseDirPath = nil;
    self.sourcePath = nil;
    
    [_decompressQueue release];
    [_compressQueue release];
    
    [super dealloc];
    
    [databasesDictionaryLock lock]; //We will be unlocked from -(oneway void) release
    
    return;
}

-(void)observeIndependentDatabaseNotification:(NSNotification*)notification {
    if (![NSThread isMainThread])
        [self performSelectorOnMainThread:@selector(observeIndependentDatabaseNotification:) withObject:notification waitUntilDone:NO];
    else
    {
        HorosIncomingImportTrace *trace = [notification.userInfo objectForKey:HorosIncomingTraceKey];
        BOOL isEarlyAddNotification = [notification.name isEqualToString:_O2AddToDBAnywayNotification];
        CFTimeInterval resolveStarted = CACurrentMediaTime();
        [trace record:isEarlyAddNotification ? @"main_early_add_queue" : @"main_notification_queue"
                since:[[notification.userInfo objectForKey:HorosIncomingNotificationTimeKey] doubleValue] count:0];
        NSMutableDictionary* userInfo = [NSMutableDictionary dictionary];
        
        @try
        {
            DicomDatabase *idatabase = self.isMainDatabase? self : self.mainDatabase; //We are on the mainthread : we can'safely' use the maindatabase
            
            NSArray* independentObjects = [notification.userInfo objectForKey:OsirixAddToDBNotificationImagesArray];
            if (independentObjects) {
                NSArray* selfObjects = [idatabase objectsWithIDs:independentObjects];
                if (selfObjects.count != independentObjects.count)
                    NSLog(@"Warning: independent database is notifying about %d new images, but the main database can only find %d.", (int)independentObjects.count, (int)selfObjects.count);
                [userInfo setObject:selfObjects forKey:OsirixAddToDBNotificationImagesArray]; // We should NOT send a notification with objects, but objectsID instead...
            }
            
            NSDictionary* independentDictionary = [notification.userInfo objectForKey:OsirixAddToDBNotificationImagesPerAETDictionary];
            if (independentDictionary) {
                NSMutableDictionary* selfDictionary = [NSMutableDictionary dictionary];
                for (NSString* key in independentDictionary)
                    [selfDictionary setObject:[idatabase objectsWithIDs:[independentDictionary objectForKey:key]] forKey:key];
                [userInfo setObject:selfDictionary forKey:OsirixAddToDBNotificationImagesPerAETDictionary];
            }
        }
        @catch (NSException *exception) {
            N2LogException( exception);
        }
        @finally {
        }
        
        [trace record:isEarlyAddNotification ? @"main_early_add_resolution" : @"main_object_resolution"
                since:resolveStarted count:[[userInfo objectForKey:OsirixAddToDBNotificationImagesArray] count]];
        CFTimeInterval observersStarted = CACurrentMediaTime();
        if (trace) [userInfo setObject:trace forKey:HorosIncomingTraceKey];
        [NSNotificationCenter.defaultCenter postNotificationName:notification.name object:self userInfo:userInfo];
        [trace record:isEarlyAddNotification ? @"main_early_add_observers" : @"main_observers"
                since:observersStarted count:0];
    }
}

-(BOOL)isLocal {
    return YES;
}

-(NSString*)name {
    return _name? _name : [NSString stringWithFormat:NSLocalizedString(@"Local Database (%@)", nil), self.baseDirPath];
}

- (NSManagedObjectContext *)contextAtPath:(NSString *)sqlFilePath concurrencyType:(NSManagedObjectContextConcurrencyType)concurrencyType {
    NSManagedObjectContext* context = nil;
    
    BOOL rebuildPatientUIDs = NO;
    BOOL independentContext = YES;

    NSManagedObjectContext *existingContext = self.managedObjectContext;
    __block NSString *existingStorePath = nil;
    N2PerformManagedObjectContextBlockAndWait(existingContext, ^{
        existingStorePath = [existingContext.persistentStoreCoordinator.persistentStores.firstObject.URL.path copy];
    });
    if (!existingContext || ![sqlFilePath isEqualToString:existingStorePath])
        independentContext = NO;
    [existingStorePath release];
    
    // super + spec
    
    context = [super contextAtPath:sqlFilePath concurrencyType:concurrencyType];
    [context setMergePolicy:NSMergeByPropertyStoreTrumpMergePolicy];
    [context setUndoManager: nil];
    
    if( independentContext == NO)
    {
        // Meta Data
        if( context.persistentStoreCoordinator.persistentStores.count == 1)
        {
            NSDictionary *metaData = [context.persistentStoreCoordinator metadataForPersistentStore: [context.persistentStoreCoordinator.persistentStores lastObject]];
            
#define PATIENTUIDVERSION @"2.0"
            
            NSString *PatientUIDVersion = [NSString stringWithFormat: @"%@ - %d - %d - %d", PATIENTUIDVERSION, [[NSUserDefaults standardUserDefaults] boolForKey: @"UsePatientBirthDateForUID"], [[NSUserDefaults standardUserDefaults] boolForKey: @"UsePatientIDForUID"], [[NSUserDefaults standardUserDefaults] boolForKey: @"UsePatientNameForUID"]];
            
            if( [metaData objectForKey: @"patientUIDVersion"] == nil || [[metaData objectForKey: @"patientUIDVersion"] isEqualToString: PatientUIDVersion] == NO)
            {
                rebuildPatientUIDs = YES; //recompute patient UIDs
                NSMutableDictionary *newMetaData = [NSMutableDictionary dictionaryWithDictionary: metaData];
                [newMetaData setObject: PatientUIDVersion forKey: @"patientUIDVersion"];
                [context.persistentStoreCoordinator setMetadata: newMetaData forPersistentStore: [context.persistentStoreCoordinator.persistentStores lastObject]];
            }
        }
        else
            N2LogStackTrace( @"********* persistentStoreCoordinator.persistentStores.count != 1, %d", context.persistentStoreCoordinator.persistentStores.count);
    }
    
    if (rebuildPatientUIDs)
        [DicomDatabase recomputePatientUIDsInContext:context];
    
    return context;
}

-(BOOL)save:(NSError**)err {
    BOOL saved = NO;
    @try {
        NSError *saveError = nil;
        saved = [super save:&saveError];
        saveError = [saveError retain];

        if (saveError)
            NSLog(@"DicomDatabase save error: %@", saveError.localizedDescription);

        if (err)
            *err = [saveError autorelease];
        else
            [saveError release];
    } @catch (NSException* e) {
        N2LogExceptionWithStackTrace(e);
    }
    return saved;
}

NSString* const DicomDatabaseImageEntityName = @"Image";
NSString* const DicomDatabaseSeriesEntityName = @"Series";
NSString* const DicomDatabaseStudyEntityName = @"Study";
NSString* const DicomDatabaseAlbumEntityName = @"Album";
NSString* const DicomDatabaseLogEntryEntityName = @"LogEntry";

-(NSEntityDescription*)imageEntity {
    return [self entityForName: @"Image"];
}

-(NSEntityDescription*)seriesEntity {
    return [self entityForName: @"Series"];
}

-(NSEntityDescription*)studyEntity {
    return [self entityForName: @"Study"];
}

-(NSEntityDescription*)albumEntity {
    return [self entityForName: @"Album"];
}

-(NSEntityDescription*)logEntryEntity {
    return [self entityForName: @"LogEntry"];
}

+(NSString*)sqlFilePathForBasePath:(NSString*)basePath {
    return [basePath stringByAppendingPathComponent:SqlFileName];
}


-(NSString*)dataDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"DATABASE.noindex"] stringByResolvingSymlinksAndAliases];
}

-(NSString*)incomingDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"INCOMING.noindex"] stringByResolvingSymlinksAndAliases];
}

-(NSString*)decompressionDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"DECOMPRESSION.noindex"] stringByResolvingSymlinksAndAliases];
}

-(NSString*)toBeIndexedDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"TOBEINDEXED.noindex"] stringByResolvingSymlinksAndAliases];
}

-(NSString*)tempDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"TEMP.noindex"] stringByResolvingSymlinksAndAliases];
}

-(NSString*)dumpDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"DUMP"] stringByResolvingSymlinksAndAliases];
}

-(NSString*)errorsDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"NOT READABLE"] stringByResolvingSymlinksAndAliases];
}

-(NSString*)reportsDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"REPORTS"] stringByResolvingSymlinksAndAliases];
}

-(NSString*)roisDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"ROIs"] stringByResolvingSymlinksAndAliases];
}

-(void)initiateLegacyROISidecarBackfillIfNeeded
{
    if (self.isMainDatabase == NO || self.isLocal == NO || self.isReadOnly || _deallocating)
        return;

    @synchronized (self)
    {
        if (_legacyROISidecarBackfillStarted)
            return;
        _legacyROISidecarBackfillStarted = YES;
    }

    NSThread *thread = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:self
                                                                            selector:@selector(backfillLegacyROISidecarsThread)
                                                                              object:nil] autorelease];
    thread.name = NSLocalizedString(@"Index Legacy ROIs...", nil);
    thread.status = NSLocalizedString(@"Checking stored ROI records...", nil);
    thread.progress = -1;
    [[ThreadsManager defaultManager] addThreadAndStart:thread];
}

-(void)backfillLegacyROISidecarsThread
{
    @autoreleasepool
    {
        NSThread *thread = [NSThread currentThread];
        NSString *roisDirectory = self.roisDirPath;
        DicomDatabase *workerDatabase = self.independentDatabase;
        NSManagedObjectContext *context = workerDatabase.managedObjectContext;
        if (context == nil || thread.isCancelled || _deallocating)
        {
            thread.progress = 1;
            return;
        }

        NSMutableSet *indexedROIPaths = [NSMutableSet set];
        NSMutableArray *unclassifiedROIImages = [NSMutableArray array];
        N2PerformManagedObjectContextBlockAndWait(context, ^{
            NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Image"];
            request.predicate = [NSPredicate predicateWithFormat:@"series.name ==[cd] %@ OR series.seriesDescription ==[cd] %@", @"OsiriX ROI SR", @"OsiriX ROI SR"];
            request.fetchBatchSize = 256;
            request.includesPendingChanges = NO;

            NSError *fetchError = nil;
            NSArray *images = [context executeFetchRequest:request error:&fetchError];
            if (fetchError)
                NSLog(@"Legacy ROI index fetch failed: %@", fetchError);

            for (DicomImage *image in images)
            {
                NSString *path = image.completePathResolved;
                if (path.length == 0)
                    path = image.completePath;
                if (path.length == 0)
                    continue;

                path = [path stringByStandardizingPath];
                [indexedROIPaths addObject:path];

                double marker = image.rotationAngle.doubleValue;
                if (marker != HorosLegacyOsiriXBrushROIMarker && marker != HorosLegacyOsiriXVectorROIMarker)
                {
                    [unclassifiedROIImages addObject:@{
                        @"objectID": image.objectID,
                        @"path": path
                    }];
                }
            }
        });

        NSMutableDictionary *markersByImageID = [NSMutableDictionary dictionaryWithCapacity:unclassifiedROIImages.count];
        thread.status = NSLocalizedString(@"Classifying legacy ROI records...", nil);
        for (NSUInteger index = 0; index < unclassifiedROIImages.count; index++)
        {
            if (thread.isCancelled || _deallocating)
                break;

            NSDictionary *record = [unclassifiedROIImages objectAtIndex:index];
            BOOL hasBrushMask = NO;
            BOOL readable = NO;
            HorosROIMetadataAtPath([record objectForKey:@"path"], &hasBrushMask, &readable);
            if (readable)
            {
                NSNumber *marker = [NSNumber numberWithDouble:hasBrushMask ? HorosLegacyOsiriXBrushROIMarker : HorosLegacyOsiriXVectorROIMarker];
                [markersByImageID setObject:marker forKey:[record objectForKey:@"objectID"]];
            }

            if (unclassifiedROIImages.count)
                thread.progress = 0.6 * (double)(index + 1) / (double)unclassifiedROIImages.count;
        }

        __block BOOL classificationChanged = NO;
        if (markersByImageID.count && thread.isCancelled == NO && _deallocating == NO)
        {
            N2PerformManagedObjectContextBlockAndWait(context, ^{
                [markersByImageID enumerateKeysAndObjectsUsingBlock:^(NSManagedObjectID *objectID, NSNumber *marker, BOOL *stop) {
                    NSError *lookupError = nil;
                    DicomImage *image = (DicomImage *)[context existingObjectWithID:objectID error:&lookupError];
                    if (image && lookupError == nil && [image.rotationAngle isEqualToNumber:marker] == NO)
                    {
                        image.rotationAngle = marker;
                        classificationChanged = YES;
                    }
                }];

                if (classificationChanged)
                {
                    NSError *saveError = nil;
                    if ([context save:&saveError] == NO)
                        NSLog(@"Legacy ROI classification save failed: %@", saveError);
                }
            });
        }

        NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:roisDirectory error:nil] ?: @[];
        NSMutableArray *roiPaths = [NSMutableArray arrayWithCapacity:names.count];
        for (NSString *name in [names sortedArrayUsingSelector:@selector(localizedStandardCompare:)])
        {
            if ([[name pathExtension] caseInsensitiveCompare:@"dcm"] != NSOrderedSame)
                continue;

            NSString *path = [roisDirectory stringByAppendingPathComponent:name];
            BOOL isDirectory = NO;
            if ([[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory] && isDirectory == NO)
                [roiPaths addObject:[path stringByStandardizingPath]];
        }

        NSMutableArray *pathsToImport = [NSMutableArray array];
        thread.status = NSLocalizedString(@"Reading stored ROI records...", nil);
        for (NSUInteger index = 0; index < roiPaths.count; index++)
        {
            if (thread.isCancelled || _deallocating)
                break;

            NSString *path = [roiPaths objectAtIndex:index];
            if ([indexedROIPaths containsObject:path] == NO && HorosROICountAtPath(path) > 0)
                [pathsToImport addObject:path];
            thread.progress = 0.6 + 0.2 * (double)(index + 1) / (double)roiPaths.count;
        }

        if (thread.isCancelled || _deallocating)
            return;

        if (pathsToImport.count)
        {
            thread.status = [NSString stringWithFormat:NSLocalizedString(@"Indexing %@...", nil),
                             N2LocalizedSingularPluralCount(pathsToImport.count, NSLocalizedString(@"ROI record", nil), NSLocalizedString(@"ROI records", nil))];
            [workerDatabase addFilesAtPaths:pathsToImport
                          postNotifications:YES
                          dicomOnly:YES
                        rereadExistingItems:YES
                         generatedByOsiriX:YES];
            NSLog(@"Legacy ROI index: indexed %lu non-empty sidecars from %@", (unsigned long)pathsToImport.count, roisDirectory);
        }

        if (classificationChanged || pathsToImport.count)
            [NSNotificationCenter.defaultCenter postNotificationOnMainThreadName:O2DatabaseInvalidateAlbumsCacheNotification object:self];

        thread.status = pathsToImport.count
            ? NSLocalizedString(@"Stored ROI records indexed", nil)
            : NSLocalizedString(@"Stored ROI index is current", nil);
        thread.progress = 1;
    }
}

-(NSString*)htmlTemplatesDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"HTML_TEMPLATES"] stringByResolvingSymlinksAndAliases];
}

- (NSString *)statesDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"3DSTATE"] stringByResolvingSymlinksAndAliases];
}

- (NSString *)clutsDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"CLUTs"] stringByResolvingSymlinksAndAliases];
}

- (NSString *)presetsDirPath {
    return [[self.dataBaseDirPath stringByAppendingPathComponent:@"3DPRESETS"] stringByResolvingSymlinksAndAliases];
}

-(NSString*)loadingFilePath {
    return [self.baseDirPath stringByAppendingPathComponent:@"Loading"];
}

-(const char*)baseDirPathC {
    return baseDirPathC;
}

-(const char*)incomingDirPathC {
    return incomingDirPathC;
}

-(const char*)tempDirPathC {
    return tempDirPathC;
}

-(NSUInteger)computeDataFileIndex {
    CFTimeInterval indexStarted = CACurrentMediaTime();
    @synchronized (_dataFileIndex) {
        DLog(@"In -[DicomDatabase computeDataFileIndex] for %@ initially %d", self.sqlFilePath, (int)_dataFileIndex.unsignedIntegerValue);
        @try {
            NSString *path = self.dataDirPath;
            NSArray *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:nil];
            NSArray *descendingEntries = [entries sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
                NSInteger first = a.integerValue, second = b.integerValue;
                if (first > second) return NSOrderedAscending;
                if (first < second) return NSOrderedDescending;
                return [a compare:b];
            }];

            // Buckets increase with file numbers. Only the highest bucket needs a file scan;
            // walking (and cleaning) every old bucket delays the first incoming image.
            for (NSString *entry in descendingEntries) {
                NSInteger bucket = entry.integerValue;
                if (bucket <= 0) break;
                if (![entry isEqualToString:[NSString stringWithFormat:@"%ld", (long)bucket]]) continue;
                NSString *bucketPath = [path stringByAppendingPathComponent:entry];
                BOOL isDirectory = NO;
                if (![NSFileManager.defaultManager fileExistsAtPath:bucketPath isDirectory:&isDirectory] || !isDirectory) continue;

                NSUInteger folderSize = [BrowserController DefaultFolderSizeForDB];
                NSUInteger index = (NSUInteger)bucket > folderSize ? (NSUInteger)bucket - folderSize : 0;
                NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:bucketPath error:nil];
                if (!files) index = (NSUInteger)bucket; // Do not allocate inside an unreadable bucket.
                for (NSString *file in files) {
                    NSInteger fileIndex = file.stringByDeletingPathExtension.integerValue;
                    if (fileIndex > 0) index = MAX(index, (NSUInteger)fileIndex);
                }
                _dataFileIndex.unsignedIntegerValue = MAX(_dataFileIndex.unsignedIntegerValue, index);
                break;
            }
            _dataFileIndex.unsignedIntegerValue = MAX(_dataFileIndex.unsignedIntegerValue, (NSUInteger)1);
            DLog(@"   -[DicomDatabase computeDataFileIndex] for %@ computed %d", self.sqlFilePath, (int)_dataFileIndex.unsignedIntegerValue);
        } @catch (NSException* e) {
            N2LogExceptionWithStackTrace(e);
        }
        [HorosCurrentIncomingTrace() record:@"filename_index" since:indexStarted count:0];
        return _dataFileIndex.unsignedIntegerValue;
    }
}

-(NSString*)uniquePathForNewDataFileWithExtension:(NSString*)ext {
    NSString* path = nil;
    
    if (ext.length > 4 || ext.length < 3) {
        if (ext.length)
            NSLog(@"Warning: strange extension \"%@\", it will be replaced with \"dcm\"", ext);
        ext = @"dcm";
    }
    
    @try
    {
        @synchronized(_dataFileIndex)
        {
            NSString* dataDirPath = self.dataDirPath;
            [NSFileManager.defaultManager confirmNoIndexDirectoryAtPath:dataDirPath]; // old impl only did this every 3 secs..
            
            NSUInteger index = 0;
            @synchronized(_dataFileIndex) {
                if (!_dataFileIndex.unsignedIntegerValue)
                    [self computeDataFileIndex];
                [_dataFileIndex increment];
                index = _dataFileIndex.unsignedIntegerValue;
            }
            
            unsigned long long defaultFolderSizeForDB = [BrowserController DefaultFolderSizeForDB];
            
            BOOL fileExists = NO, firstExists = YES;
            do {
                unsigned long long subFolderInt = defaultFolderSizeForDB*(index/defaultFolderSizeForDB+1);
                NSString* subFolderPath = [dataDirPath stringByAppendingPathComponent:[NSString stringWithFormat:@"%llu", subFolderInt]];
                [NSFileManager.defaultManager confirmDirectoryAtPath:subFolderPath];
                
                path = [subFolderPath stringByAppendingPathComponent:[NSString stringWithFormat:@"%llu.%@", (unsigned long long)_dataFileIndex.unsignedIntegerValue, ext]];
                fileExists = [NSFileManager.defaultManager fileExistsAtPath:path];
                
                if (fileExists)
                {
                    if (firstExists)
                    {
                        firstExists = NO;
                        @synchronized(_dataFileIndex) {
                            [self computeDataFileIndex];
                            index = _dataFileIndex.unsignedIntegerValue;
                        }
                    }
                    else
                        @synchronized (_dataFileIndex) {
                            [_dataFileIndex increment];
                            index = _dataFileIndex.unsignedIntegerValue;
                        }
                }
            } while (fileExists);
        }
    }
    @catch (NSException *exception) {
        N2LogExceptionWithStackTrace( exception);
    }
    
    return path;
}

-(NSString*)uniquePathForNewDataFileWithExtension:(NSString*)ext confirmedDataDirPath:(NSString*)dataDirPath confirmedSubFolderPaths:(NSMutableSet*)confirmedSubFolderPaths {
    NSString* path = nil;

    if (ext.length > 4 || ext.length < 3) {
        if (ext.length)
            NSLog(@"Warning: strange extension \"%@\", it will be replaced with \"dcm\"", ext);
        ext = @"dcm";
    }

    @try
    {
        @synchronized(_dataFileIndex)
        {
            NSUInteger index = 0;
            @synchronized(_dataFileIndex) {
                if (!_dataFileIndex.unsignedIntegerValue)
                    [self computeDataFileIndex];
                [_dataFileIndex increment];
                index = _dataFileIndex.unsignedIntegerValue;
            }

            unsigned long long defaultFolderSizeForDB = [BrowserController DefaultFolderSizeForDB];

            BOOL fileExists = NO, firstExists = YES;
            do {
                unsigned long long subFolderInt = defaultFolderSizeForDB*(index/defaultFolderSizeForDB+1);
                NSString* subFolderPath = [dataDirPath stringByAppendingPathComponent:[NSString stringWithFormat:@"%llu", subFolderInt]];
                if ([confirmedSubFolderPaths containsObject:subFolderPath] == NO)
                {
                    [NSFileManager.defaultManager confirmDirectoryAtPath:subFolderPath];
                    [confirmedSubFolderPaths addObject:subFolderPath];
                }

                path = [subFolderPath stringByAppendingPathComponent:[NSString stringWithFormat:@"%llu.%@", (unsigned long long)_dataFileIndex.unsignedIntegerValue, ext]];
                fileExists = [NSFileManager.defaultManager fileExistsAtPath:path];

                if (fileExists)
                {
                    if (firstExists)
                    {
                        firstExists = NO;
                        @synchronized(_dataFileIndex) {
                            [self computeDataFileIndex];
                            index = _dataFileIndex.unsignedIntegerValue;
                        }
                    }
                    else
                        @synchronized (_dataFileIndex) {
                            [_dataFileIndex increment];
                            index = _dataFileIndex.unsignedIntegerValue;
                        }
                }
            } while (fileExists);
        }
    }
    @catch (NSException *exception) {
        N2LogExceptionWithStackTrace( exception);
    }

    return path;
}

#pragma mark Albums

- (void) loadAlbumsFromPath:(NSString*) path
{
    NSArray* albums = [NSArray arrayWithContentsOfFile: path];
    if (albums)
    {
        N2PerformManagedObjectContextBlockAndWait(self.managedObjectContext, ^{
            @try
            {
            NSFetchRequest *dbRequest = [[[NSFetchRequest alloc] init] autorelease];
            [dbRequest setEntity: [[self.managedObjectModel entitiesByName] objectForKey:@"Album"]];
            [dbRequest setPredicate: [NSPredicate predicateWithValue:YES]];
            NSError *error = nil;
            NSMutableArray *albumArray = [NSMutableArray arrayWithArray: [self.managedObjectContext executeFetchRequest: dbRequest error: &error]];
            
            for (NSDictionary* dict in albums)
            {
                DicomAlbum* a = nil;
                
                NSInteger index = [[albumArray valueForKey:@"name"] indexOfObject:[dict valueForKey:@"name"]];
                if (index == NSNotFound)
                {
                    a = [self newObjectForEntity:self.albumEntity];
                    
                    a.name = [dict objectForKey: @"name"];
                    
                    if ([[dict objectForKey: @"smartAlbum"] boolValue])
                    {
                        a.smartAlbum = [NSNumber numberWithBool:YES];
                        a.predicateString = [dict valueForKey: @"predicateString"];
                    }
                }
                else {
                    a = [albumArray objectAtIndex:index];
                }

                NSArray *seriesCollectionKeys = [dict objectForKey:@"seriesCollectionKeys"];
                if ([seriesCollectionKeys isKindOfClass:[NSArray class]])
                {
                    if (a.smartAlbum.boolValue || (index != NSNotFound && ![a isSeriesCollection]))
                        continue; // Never turn an existing study or smart album into a collection.
                    a.smartAlbum = [NSNumber numberWithBool:NO];
                    [a setSeriesCollectionKeys:seriesCollectionKeys];
                    NSDictionary *criteria = [dict objectForKey:@"seriesCollectionCriteria"];
                    if ([criteria isKindOfClass:[NSDictionary class]])
                        [a setSeriesCollectionCriteria:criteria];
                    NSArray *excluded = [dict objectForKey:@"seriesCollectionExcludedKeys"];
                    if ([excluded isKindOfClass:[NSArray class]])
                        [a setSeriesCollectionExcludedKeys:excluded];
                    [[a mutableSetValueForKey:@"studies"] removeAllObjects];
                }
                else if ([a isSeriesCollection])
                    continue; // Never import a study album over a collection with the same name.
                
                if (!a.smartAlbum.boolValue) {
                    a.smartAlbum = [NSNumber numberWithBool:NO];
                    for (NSDictionary* entry in [dict objectForKey:@"studies"]) {
                        NSString* studyInstanceUID = [entry objectForKey:@"studyInstanceUID"];
                        NSArray* qr = [self objectsForEntity:self.studyEntity predicate:[NSPredicate predicateWithFormat:@"studyInstanceUID = %@", studyInstanceUID]];
                        if (qr.count)
                        {
                            for (DicomStudy *study in qr)
                            {
                                if (![a isSeriesCollection])
                                    [[a mutableSetValueForKey:@"studies"] addObject:study];
                                else
                                    for (DicomSeries *series in study.series)
                                        if ([a containsSeriesInCollection:series]) {
                                            [[a mutableSetValueForKey:@"studies"] addObject:study];
                                            break;
                                        }
                            }
                        }
                        else if (![a isSeriesCollection])
                        {
                            DicomStudy* s = [self newObjectForEntity:self.studyEntity];
                            s.studyInstanceUID = [entry objectForKey:@"studyInstanceUID"];
                            s.name = [entry objectForKey:@"patientName"];
                            s.patientID = [entry objectForKey:@"patientID"];
                            s.patientUID = [entry objectForKey:@"patientUID"];
                            s.dateOfBirth = [entry objectForKey:@"dateOfBirth"];
                            s.studyName = [entry objectForKey:@"name"];
                            s.date = [entry objectForKey:@"date"];
                            s.modality = [entry objectForKey:@"modality"];
                            s.accessionNumber = [entry objectForKey:@"accessionNumber"];
                            [[a mutableSetValueForKey:@"studies"] addObject:s];
                            DicomSeries* se = [self newObjectForEntity:self.seriesEntity];
                            se.name = @"OsiriX No Autodeletion";
                            se.id = [NSNumber numberWithInt:5005];
                            [[s mutableSetValueForKey:@"series"] addObject:se];
                        }
                    }
                }
            }
            
            [self.managedObjectContext save:NULL];
            }
            @catch (NSException * e)
            {
                N2LogExceptionWithStackTrace(e);
            }
        });
    }
}

- (void) saveAlbumsToPath:(NSString*) path
{
    N2PerformManagedObjectContextBlockAndWait(self.managedObjectContext, ^{
        @try
        {
        [self.managedObjectContext save: nil];
        
        NSMutableArray *albums = [NSMutableArray array];
        NSFetchRequest *dbRequest = [[[NSFetchRequest alloc] init] autorelease];
        [dbRequest setEntity: [[self.managedObjectModel entitiesByName] objectForKey:@"Album"]];
        [dbRequest setPredicate: [NSPredicate predicateWithValue:YES]];
        NSError *error = nil;
        NSArray *albumArray = [self.managedObjectContext executeFetchRequest:dbRequest error:&error];
        
        if( [albumArray count])
        {
            for (DicomAlbum* album in albumArray)
            {
                NSMutableDictionary* entry = [NSMutableDictionary dictionaryWithObject:album.name forKey:@"name"];
                
                if (album.smartAlbum.boolValue)
                {
                    [entry setObject:[NSNumber numberWithBool:YES] forKey:@"smartAlbum"];
                    [entry setObject:album.predicateString forKey:@"predicateString"];
                }
                else
                {
                    NSMutableArray* studies = [NSMutableArray array];
                    if ([album isSeriesCollection])
                    {
                        [entry setObject:[album seriesCollectionKeys] forKey:@"seriesCollectionKeys"];
                        [entry setObject:[album seriesCollectionCriteria] forKey:@"seriesCollectionCriteria"];
                        [entry setObject:[album seriesCollectionExcludedKeys] forKey:@"seriesCollectionExcludedKeys"];
                    }
                    for (DicomStudy* study in album.studies)
                    {
                        NSMutableDictionary* entry = [NSMutableDictionary dictionary];
                        if( study.studyInstanceUID) [entry setObject:study.studyInstanceUID forKey:@"studyInstanceUID"];
                        if( study.name) [entry setObject:study.name forKey:@"patientName"];
                        if( study.patientID) [entry setObject:study.patientID forKey:@"patientID"];
                        if( study.patientUID) [entry setObject:study.patientUID forKey:@"patientUID"];
                        if( study.dateOfBirth) [entry setObject:study.dateOfBirth forKey:@"dateOfBirth"];
                        if( study.studyName) [entry setObject:study.studyName forKey:@"name"];
                        if( study.date) [entry setObject:study.date forKey:@"date"];
                        if( study.modality) [entry setObject:study.modality forKey:@"modality"];
                        if( study.accessionNumber) [entry setObject:study.accessionNumber forKey:@"accessionNumber"];
                        [studies addObject:entry];
                    }
                    
                    [entry setObject:studies forKey:@"studies"];
                }
                
                [albums addObject:entry];
                
                [[NSFileManager defaultManager] removeItemAtPath: path error: nil];
                [albums writeToFile: path atomically: YES];
            }
        }
        else NSLog( @"--- no albums to save");
        }
        @catch (NSException * e)
        {
            N2LogExceptionWithStackTrace(e);
        }
    });
}

-(NSArray*)albums {
    NSArray* albums = [self objectsForEntity:self.albumEntity];
    @try {
        albums = [albums sortedArrayUsingComparator: ^(id a, id b) {
            @try {
                return [[a name] caseInsensitiveCompare:[b name]];
            } @catch (...) {
            }
            return (NSComparisonResult) NSOrderedSame;
        }];
    } @catch (NSException* e) {
        N2LogException(e);
    }
    
    return albums;
}

+(NSPredicate*)predicateForSmartAlbumFilter:(NSString*)string {
    if (!string.length)
        return [NSPredicate predicateWithValue:YES];
    
    NSMutableString* pred = [NSMutableString stringWithString: string];
    
    // DATES
    NSDate *now = [NSDate date];
    NSDate *start = [[NSCalendar currentCalendar] startOfDayForDate:now];
    
    NSDictionary	*sub = [NSDictionary dictionaryWithObjectsAndKeys:	[NSString stringWithFormat:@"%lf", [[now dateByAddingTimeInterval: -60*60*1] timeIntervalSinceReferenceDate]],			@"$LASTHOUR",
                            [NSString stringWithFormat:@"%lf", [[now dateByAddingTimeInterval:-60*60*6] timeIntervalSinceReferenceDate]],			@"$LAST6HOURS",
                            [NSString stringWithFormat:@"%lf", [[now dateByAddingTimeInterval: -60*60*12] timeIntervalSinceReferenceDate]],			@"$LAST12HOURS",
                            [NSString stringWithFormat:@"%lf", [start timeIntervalSinceReferenceDate]],										@"$TODAY",
                            [NSString stringWithFormat:@"%lf", [[start dateByAddingTimeInterval: -60*60*24] timeIntervalSinceReferenceDate]],			@"$YESTERDAY",
                            [NSString stringWithFormat:@"%lf", [[start dateByAddingTimeInterval: -60*60*24*2] timeIntervalSinceReferenceDate]],		@"$2DAYS",
                            [NSString stringWithFormat:@"%lf", [[start dateByAddingTimeInterval: -60*60*24*7] timeIntervalSinceReferenceDate]],		@"$WEEK",
                            [NSString stringWithFormat:@"%lf", [[start dateByAddingTimeInterval: -60*60*24*31] timeIntervalSinceReferenceDate]],		@"$MONTH",
                            [NSString stringWithFormat:@"%lf", [[start dateByAddingTimeInterval: -60*60*24*31*2] timeIntervalSinceReferenceDate]],	@"$2MONTHS",
                            [NSString stringWithFormat:@"%lf", [[start dateByAddingTimeInterval: -60*60*24*31*3] timeIntervalSinceReferenceDate]],	@"$3MONTHS",
                            [NSString stringWithFormat:@"%lf", [[start dateByAddingTimeInterval: -60*60*24*365] timeIntervalSinceReferenceDate]],		@"$YEAR",
                            nil];
    
    NSEnumerator *enumerator = [sub keyEnumerator];
    NSString *key;
    
    while ((key = [enumerator nextObject]))
    {
        [pred replaceOccurrencesOfString:key withString: [sub valueForKey: key]	options: NSCaseInsensitiveSearch range:pred.range];
    }
    
    NSPredicate *predicate = [[NSPredicate predicateWithFormat:pred] predicateWithSubstitutionVariables: [NSDictionary dictionaryWithObjectsAndKeys:
                                                                                                          [now dateByAddingTimeInterval: -60*60*1],			@"NSDATE_LASTHOUR",
                                                                                                          [now dateByAddingTimeInterval: -60*60*6],			@"NSDATE_LAST6HOURS",
                                                                                                          [now dateByAddingTimeInterval: -60*60*12],			@"NSDATE_LAST12HOURS",
                                                                                                          start,                                              @"NSDATE_TODAY",
                                                                                                          [start dateByAddingTimeInterval: -60*60*24],        @"NSDATE_YESTERDAY",
                                                                                                          [start dateByAddingTimeInterval: -60*60*24*2],		@"NSDATE_2DAYS",
                                                                                                          [start dateByAddingTimeInterval: -60*60*24*7],		@"NSDATE_WEEK",
                                                                                                          [start dateByAddingTimeInterval: -60*60*24*31],		@"NSDATE_MONTH",
                                                                                                          [start dateByAddingTimeInterval: -60*60*24*31*2],	@"NSDATE_2MONTHS",
                                                                                                          [start dateByAddingTimeInterval: -60*60*24*31*3],	@"NSDATE_3MONTHS",
                                                                                                          [start dateByAddingTimeInterval: -60*60*24*365],    @"NSDATE_YEAR",
                                                                                                          nil]];
    if( predicate == nil)
        predicate = [NSPredicate predicateWithValue:YES];
    
    return predicate;
}

-(void)addDefaultAlbums {
    NSDictionary* albumDescriptors = [NSDictionary dictionaryWithObjectsAndKeys:
                                      
                                      @"(dateAdded >= $NSDATE_LASTHOUR)", NSLocalizedString( @"Just Added (last hour)", nil),
                                      @"(date >= $NSDATE_LASTHOUR)", NSLocalizedString( @"Just Acquired (last hour)", nil),
                                      @"(dateOpened >= $NSDATE_LAST6HOURS)", NSLocalizedString( @"Just Opened", nil),
                                      
                                      @"(modality CONTAINS[cd] 'MR') AND (date >= $NSDATE_TODAY)", NSLocalizedString( @"Today MR", nil),
                                      @"(modality CONTAINS[cd] 'CT') AND (date >= $NSDATE_TODAY)", NSLocalizedString( @"Today CT", nil),
                                      @"(modality CONTAINS[cd] 'US') AND (date >= $NSDATE_TODAY)", NSLocalizedString( @"Today US", nil),
                                      @"(modality CONTAINS[cd] 'MG') AND (date >= $NSDATE_TODAY)", NSLocalizedString( @"Today MG", nil),
                                      @"(modality CONTAINS[cd] 'CR') AND (date >= $NSDATE_TODAY)", NSLocalizedString( @"Today CR", nil),
                                      @"(modality CONTAINS[cd] 'XA') AND (date >= $NSDATE_TODAY)", NSLocalizedString( @"Today XA", nil),
                                      @"(modality CONTAINS[cd] 'RF') AND (date >= $NSDATE_TODAY)", NSLocalizedString( @"Today RF", nil),
                                      
                                      @"(modality CONTAINS[cd] 'MR') AND (date >= $NSDATE_YESTERDAY AND date <= $NSDATE_TODAY)", NSLocalizedString( @"Yesterday MR", nil),
                                      @"(modality CONTAINS[cd] 'CT') AND (date >= $NSDATE_YESTERDAY AND date <= $NSDATE_TODAY)", NSLocalizedString( @"Yesterday CT", nil),
                                      @"(modality CONTAINS[cd] 'US') AND (date >= $NSDATE_YESTERDAY AND date <= $NSDATE_TODAY)", NSLocalizedString( @"Yesterday US", nil),
                                      @"(modality CONTAINS[cd] 'MG') AND (date >= $NSDATE_YESTERDAY AND date <= $NSDATE_TODAY)", NSLocalizedString( @"Yesterday MG", nil),
                                      @"(modality CONTAINS[cd] 'CR') AND (date >= $NSDATE_YESTERDAY AND date <= $NSDATE_TODAY)", NSLocalizedString( @"Yesterday CR", nil),
                                      @"(modality CONTAINS[cd] 'XA') AND (date >= $NSDATE_YESTERDAY AND date <= $NSDATE_TODAY)", NSLocalizedString( @"Yesterday XA", nil),
                                      @"(modality CONTAINS[cd] 'RF') AND (date >= $NSDATE_YESTERDAY AND date <= $NSDATE_TODAY)", NSLocalizedString( @"Yesterday RF", nil),
                                      
                                      [NSNull null], NSLocalizedString( @"Interesting Cases", nil),
                                      
                                      @"(comment != '' AND comment != NIL)", NSLocalizedString( @"Cases with comments", nil),
                                      
                                      NULL];
    
    NSArray* albums = [self albums];
    
    for (NSString* localizedName in albumDescriptors)
    {
        if ([[albums valueForKey:@"name"] indexOfObject:localizedName] == NSNotFound)
        {
            DicomAlbum* album = [self newObjectForEntity:self.albumEntity];
            album.name = localizedName;
            NSString* predicate = [albumDescriptors objectForKey:localizedName];
            
            if ([predicate isKindOfClass:[NSString class]])
            {
                album.predicateString = predicate;
                album.smartAlbum = [NSNumber numberWithBool:YES];
            }
        }
    }
    
    [self save:nil];
}

-(void)modifyDefaultAlbums {
    @try {
        NSArray *albums = self.albums;
        BOOL changed = NO;
        NSString *legacyAnyROIPredicate = @"SUBQUERY(series, $series, ($series.name ==[cd] \"OsiriX ROI SR\" OR $series.seriesDescription ==[cd] \"OsiriX ROI SR\") AND SUBQUERY($series.images, $image, $image.scale > 0).@count > 0).@count > 0";
        NSString *legacyROIAlbumName = NSLocalizedString(@"Legacy OsiriX ROIs", nil);

        for (DicomAlbum* album in albums)
        {
            if ([album.predicateString isEqualToString:@"(ANY series.comment != '' AND ANY series.comment != NIL) OR (comment != '' AND comment != NIL)"])
            {
                album.predicateString = @"(comment != '' AND comment != NIL)";
                changed = YES;
            }
            
            if( [album valueForKey: @"predicateString"] && [[album valueForKey: @"predicateString"] rangeOfString: @"ANY series.modality"].location != NSNotFound)
            {
                NSString *previousString = [album valueForKey: @"predicateString"];
                [album setValue: [previousString stringByReplacingOccurrencesOfString:@"ANY series.modality" withString:@"modality"] forKey: @"predicateString"];
                changed = YES;
            }

            if (album.smartAlbum.boolValue &&
                [album.name isEqualToString:@"Has ROIs"] &&
                [album.predicateString isEqualToString:legacyAnyROIPredicate] &&
                [[albums valueForKey:@"name"] containsObject:legacyROIAlbumName] == NO)
            {
                album.name = legacyROIAlbumName;
                changed = YES;
            }

            if (album.smartAlbum.boolValue &&
                [album.name isEqualToString:legacyROIAlbumName] &&
                [album.predicateString isEqualToString:legacyAnyROIPredicate])
            {
                album.predicateString = HorosLegacyOsiriXBrushROIPredicateFormat;
                changed = YES;
            }
        }

        if (changed)
            [self save:nil];
    } @catch (NSException* e) {
        N2LogExceptionWithStackTrace(e);
    }
}

-(void)addStudies:(NSArray*)dicomStudies toAlbum:(DicomAlbum*)dicomAlbum {
    for (DicomStudy* study in dicomStudies)
        [dicomAlbum addStudiesObject:study];
}

#pragma mark Lifecycle

-(BOOL)isActiveLocalDatabase {
    if (!self.isLocal) return NO;
    DicomDatabase *owner = self.mainDatabase ?: self;
    @synchronized([DicomDatabase class]) {
        DicomDatabase *active = DicomDatabase.activeLocalDatabase;
        return owner == active || [owner.baseDirPath isEqualToString:active.baseDirPath];
    }
}

-(NSDictionary*)storageFileSystemAttributes {
    // DATABASE.noindex may be an alias/symlink onto a different volume from the SQL index.
    NSString *storagePath = self.dataDirPath;
    NSError *error = nil;
    NSDictionary *attributes = storagePath.length
        ? [NSFileManager.defaultManager attributesOfFileSystemForPath:storagePath error:&error]
        : nil;
    if (![[attributes objectForKey:NSFileSystemSize] unsignedLongLongValue] ||
        ![attributes objectForKey:NSFileSystemFreeSize]) {
        NSLog(@"Cannot determine database storage capacity at %@: %@", storagePath, error);
        return nil;
    }
    return attributes;
}

-(BOOL)isFileSystemFreeSizeLimitReached {
    NSTimeInterval currentTime = NSDate.timeIntervalSinceReferenceDate;
    if (currentTime-_timeOfLastIsFileSystemFreeSizeLimitReachedVerification > 20) {
        // refresh _isFileSystemFreeSizeLimitReached
        NSDictionary* dataBasePathAttrs = [self storageFileSystemAttributes];
        NSNumber* dataBasePathSize = [dataBasePathAttrs objectForKey:NSFileSystemSize];
        NSNumber* dataBasePathFreeSize = [dataBasePathAttrs objectForKey:NSFileSystemFreeSize];
        if (dataBasePathFreeSize && dataBasePathSize) {
            unsigned long long sizeBytes = [dataBasePathSize unsignedLongLongValue], sizeMegaBytes = sizeBytes/1024/1024;
            unsigned long long freeBytes = [dataBasePathFreeSize unsignedLongLongValue], freeMegaBytes = freeBytes/1024/1024;
            
            unsigned long long thresholdMegaBytes = MIN(300, sizeMegaBytes/100); // 300 MB is the lower limit, but if the disk is small, the threshold is put at 1/100 the disk's size
            
            _isFileSystemFreeSizeLimitReached = freeMegaBytes < thresholdMegaBytes;
            _timeOfLastIsFileSystemFreeSizeLimitReachedVerification = currentTime;
            
            if (_isFileSystemFreeSizeLimitReached)
                NSLog(@"Warning: database storage at %@ is below the %llu MB free-space safety limit; incoming transfers will be rejected", self.dataDirPath, thresholdMegaBytes);
        } else return YES;
    }
    
    return _isFileSystemFreeSizeLimitReached;
}




-(BOOL)compressFilesAtPaths:(NSArray*)paths
{
    return [DicomDatabase compressDicomFilesAtPaths:paths];
}

-(BOOL)compressFilesAtPaths:(NSArray*)paths intoDirAtPath:(NSString*)destDir
{
    return [DicomDatabase compressDicomFilesAtPaths:paths intoDirAtPath:destDir];
}

-(BOOL)decompressFilesAtPaths:(NSArray*)paths
{
    return [DicomDatabase decompressDicomFilesAtPaths:paths];
}

-(BOOL)decompressFilesAtPaths:(NSArray*)paths intoDirAtPath:(NSString*)destDir
{
    return [DicomDatabase decompressDicomFilesAtPaths:paths intoDirAtPath:destDir];
}

-(void)_processFilesAtPaths_processChunk:(NSArray*)io {
    NSArray* chunk = [io objectAtIndex:0];
    int mode = [[io objectAtIndex:1] intValue];
    NSString* destDir = nil;
    if( io.count >= 3)
        destDir = [io objectAtIndex:2];
    
    if (mode == Compress)
        [DicomDatabase compressDicomFilesAtPaths:chunk intoDirAtPath:destDir];
    else
        [DicomDatabase decompressDicomFilesAtPaths:chunk intoDirAtPath:destDir];
}

-(void)processFilesAtPaths:(NSArray*)paths intoDirAtPath:(NSString*)destDir mode:(int)mode
{
    NSThread* thread = [NSThread currentThread];
    
    if (mode == Compress)
        thread.name = [NSString stringWithFormat: NSLocalizedString( @"Compressing %@", nil), N2LocalizedSingularPluralCount( paths.count, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil))];
    else
        thread.name = [NSString stringWithFormat: NSLocalizedString( @"Decompressing %@", nil), N2LocalizedSingularPluralCount( paths.count, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil))];
    
    thread.status = NSLocalizedString(@"Waiting for similar threads to complete...", nil);
    thread.progress = -1;
    
    if (![thread isMainThread])
        [[ThreadsManager defaultManager] addThreadAndStart:thread]; // this thread will be added more than one time, manager supports this.
    
    [_processFilesLock lock];
    @try
    {
        thread.status = NSLocalizedString(@"Processing...", nil);
        
        size_t nTasks = 10;
        size_t chunkSize = paths.count/nTasks;
        if (chunkSize < 100) chunkSize = 100;
        
        NSArray* chunks = [paths splitArrayIntoArraysOfMinSize:chunkSize maxArrays:nTasks];
        
        NSOperationQueue* queue = [NSOperationQueue new];
        NSUInteger nProcs = [[NSProcessInfo processInfo] processorCount];
        queue.maxConcurrentOperationCount = MAX(nProcs-1, 1);
        for (NSArray* chunk in chunks)
            [queue addOperation:[[[NSInvocationOperation alloc] initWithTarget:self selector:@selector(_processFilesAtPaths_processChunk:) object:[NSArray arrayWithObjects: chunk, [NSNumber numberWithInt:mode], destDir, nil]] autorelease]]; // Warning! DestDir can be nil : at the end !
        
        NSUInteger initialOpCount = queue.operationCount;
        while (queue.operationCount) {
            if (queue.operationCount != initialOpCount)
                thread.progress = CGFloat(initialOpCount-queue.operationCount)/initialOpCount;
            [NSThread sleepForTimeInterval:0.01];
        }
        
        [queue waitUntilAllOperationsAreFinished];
        [queue release];
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
        [_processFilesLock unlock];
    }
}

-(void)threadBridgeForProcessFilesAtPaths:(NSDictionary*)params
{
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    
    NSThread* thread = [NSThread currentThread];
    thread.name = NSLocalizedString(@"Waiting for processing files...", nil);
    
    [ThreadsManager.defaultManager addThreadAndStart: thread];
    
    static NSString *singleThread = @"threadBridgeForProcessFilesAtPaths";
    static int numberOfWaitingThreads = 0;
    
    @try
    {
        if( numberOfWaitingThreads < 50)
        {
            numberOfWaitingThreads++;

            @try
            {
                @synchronized( singleThread)
                {
                    if( self.isMainDatabase)
                        [self.independentDatabase processFilesAtPaths:[params objectForKey:@":"] intoDirAtPath:[params objectForKey:@"intoDirAtPath:"] mode:[[params objectForKey:@"mode:"] intValue]];
                    else
                        [self processFilesAtPaths:[params objectForKey:@":"] intoDirAtPath:[params objectForKey:@"intoDirAtPath:"] mode:[[params objectForKey:@"mode:"] intValue]];
                }
            }
            @catch (NSException* e)
            {
                N2LogExceptionWithStackTrace(e);
            }
            @finally
            {
                numberOfWaitingThreads--;
            }
        }
    }
    @finally
    {
        [ThreadsManager.defaultManager removeThread:thread];
        [pool release];
    }
}

-(void)initiateProcessFilesAtPaths:(NSArray*)paths intoDirAtPath:(NSString*)destDir mode:(int)mode
{
    [self performSelectorInBackground:@selector(threadBridgeForProcessFilesAtPaths:) withObject:[NSDictionary dictionaryWithObjectsAndKeys: paths, @":", [NSNumber numberWithInt:mode], @"mode:", destDir, @"intoDirAtPath:", /*destDir can be nil*/nil]];
}

-(void)initiateCompressFilesAtPaths:(NSArray*)paths
{
    [self initiateProcessFilesAtPaths:paths intoDirAtPath:nil mode:Compress];
}

-(void)initiateCompressFilesAtPaths:(NSArray*)paths intoDirAtPath:(NSString*)destDir
{
    [self initiateProcessFilesAtPaths:paths intoDirAtPath:destDir mode:Compress];
}

-(void)initiateDecompressFilesAtPaths:(NSArray*)paths
{
    [self initiateProcessFilesAtPaths:paths intoDirAtPath:nil mode:Decompress];
}

-(void)initiateDecompressFilesAtPaths:(NSArray*)paths intoDirAtPath:(NSString*)destDir
{
    [self initiateProcessFilesAtPaths:paths intoDirAtPath:destDir mode:Decompress];
}

-(NSArray*)addFilesAtPaths:(NSArray*)paths
{
    return [self addFilesAtPaths:paths postNotifications:YES];
}

-(NSArray*)addFilesAtPaths:(NSArray*)paths postNotifications:(BOOL)postNotifications
{
    return [self addFilesAtPaths:paths postNotifications:postNotifications dicomOnly:[[NSUserDefaults standardUserDefaults] boolForKey: @"onlyDICOM"] rereadExistingItems:NO];
}

-(NSArray*)addFilesAtPaths:(NSArray*)paths postNotifications:(BOOL)postNotifications dicomOnly:(BOOL)dicomOnly rereadExistingItems:(BOOL)rereadExistingItems
{
    return [self addFilesAtPaths:paths postNotifications:postNotifications dicomOnly:dicomOnly rereadExistingItems:rereadExistingItems generatedByOsiriX:NO];
}

-(NSArray*)addFilesAtPaths:(NSArray*)paths postNotifications:(BOOL)postNotifications dicomOnly:(BOOL)dicomOnly rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX
{
    return [self addFilesAtPaths: paths postNotifications:postNotifications dicomOnly:dicomOnly rereadExistingItems:rereadExistingItems generatedByOsiriX:generatedByOsiriX returnArray: YES];
}

-(NSArray*)addFilesAtPaths:(NSArray*)paths postNotifications:(BOOL)postNotifications dicomOnly:(BOOL)dicomOnly rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX returnArray: (BOOL) returnArray
{
    return [self addFilesAtPaths: paths postNotifications: postNotifications dicomOnly: dicomOnly rereadExistingItems: rereadExistingItems generatedByOsiriX: generatedByOsiriX importedFiles: NO returnArray: returnArray];
}

-(NSArray*)addFilesAtPaths:(NSArray*)paths postNotifications:(BOOL)postNotifications dicomOnly:(BOOL)dicomOnly rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX importedFiles: (BOOL) importedFiles returnArray: (BOOL) returnArray
{
    HorosActivityScope activity;
    __block NSArray *result = nil;
    N2PerformManagedObjectContextBlockAndWait(self.managedObjectContext, ^{
        result = [[self addFilesAtPathsOnContextQueue:paths
                                    postNotifications:postNotifications
                                            dicomOnly:dicomOnly
                                  rereadExistingItems:rereadExistingItems
                                   generatedByOsiriX:generatedByOsiriX
                                        importedFiles:importedFiles
                                          returnArray:returnArray
                                   originalDatesAdded:nil
                                      preparedResults:nil] retain];
    });
    return [result autorelease];
}

-(NSArray*)rereadFilesAtPaths:(NSArray*)paths originalDatesAdded:(NSDictionary*)originalDatesAdded
{
    __block NSArray *result = nil;
    N2PerformManagedObjectContextBlockAndWait(self.managedObjectContext, ^{
        result = [[self addFilesAtPathsOnContextQueue:paths
                                  postNotifications:YES
                                          dicomOnly:YES
                                rereadExistingItems:YES
                                 generatedByOsiriX:NO
                                      importedFiles:NO
                                        returnArray:YES
                                 originalDatesAdded:originalDatesAdded ?: @{}
                                    preparedResults:nil] retain];
    });
    return [result autorelease];
}

-(NSArray*)addFilesAtPathsOnContextQueue:(NSArray*)paths postNotifications:(BOOL)postNotifications dicomOnly:(BOOL)dicomOnly rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX importedFiles:(BOOL)importedFiles returnArray:(BOOL)returnArray originalDatesAdded:(NSDictionary*)originalDatesAdded preparedResults:(NSDictionary*)preparedResults
{
    HorosActivityScope activity;
    NSThread* thread = [NSThread currentThread];
    
#ifdef RANDOMFILES
    NSMutableArray* randomArray = [NSMutableArray array];
    for( int i = 0; i < 50000; i++)
        [randomArray addObject:@"yahoo/google/osirix/microsoft"];
    paths = randomArray;
#endif
    
    NSMutableArray* retArray = nil; // This array can be HUGE when rebuild a DB with millions of images
    
    if( returnArray)
        retArray = [NSMutableArray array];
    
    NSString* errorsDirPath = self.errorsDirPath;
    NSString* dataDirPath = self.dataDirPath;
    NSString* reportsDirPath = self.reportsDirPath;
    
    [thread enterOperation];
    thread.status = [NSString stringWithFormat:NSLocalizedString(@"Scanning %@", nil), N2LocalizedSingularPluralCount(paths.count, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil))];
    
    NSArray* chunkRanges = [paths splitArrayIntoChunksOfMinSize:20000 maxChunks:0];
    for (NSUInteger chunkIndex = 0; chunkIndex < chunkRanges.count; ++chunkIndex)
    {
        NSAutoreleasePool* pool2 = [[NSAutoreleasePool alloc] init];
        
        NSRange chunkRange = [[chunkRanges objectAtIndex:chunkIndex] rangeValue];
        
        BOOL DELETEFILELISTENER = [[NSUserDefaults standardUserDefaults] boolForKey: @"DELETEFILELISTENER"], addFailed = NO;
        NSMutableArray *dicomFilesArray = [NSMutableArray arrayWithCapacity:chunkRange.length];
        
        if ([[NSFileManager defaultManager] fileExistsAtPath: dataDirPath] == NO)
            [[NSFileManager defaultManager] createDirectoryAtPath: dataDirPath withIntermediateDirectories:YES attributes:nil error:NULL];
        
        if ([[NSFileManager defaultManager] fileExistsAtPath: reportsDirPath] == NO)
            [[NSFileManager defaultManager] createDirectoryAtPath: reportsDirPath withIntermediateDirectories:YES attributes:nil error:NULL];
        
        if (chunkRange.length == 0)
            break;
        
        NSTimeInterval parseStart = [NSDate timeIntervalSinceReferenceDate];
        NSArray *chunkPaths = [paths subarrayWithRange:chunkRange];
        NSArray *callingQueueOperations = [[[NSOperationQueue currentQueue] operations] copy];
        BOOL (^isImportCancelled)(void) = [[^BOOL {
            if (thread.isCancelled)
                return YES;

            for (NSOperation *operation in callingQueueOperations)
                if (operation.isCancelled)
                    return YES;

            return NO;
        } copy] autorelease];

        __block NSTimeInterval lastProgressUpdate = parseStart;
        NSArray<HorosDICOMImportMetadataResult *> *parseResults =
            [HorosDICOMImportMetadataParser parsePaths:chunkPaths
                                             dicomOnly:dicomOnly
                                      preparedResults:preparedResults ?: @{}
                                           isCancelled:isImportCancelled
                                                progress:^(NSInteger completedCount) {
                NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
                if (now - lastProgressUpdate > 0.5 || completedCount == (NSInteger)chunkRange.length)
                {
                    thread.progress = (double)(chunkRange.location + completedCount) / (double)paths.count;
                    lastProgressUpdate = now;
                }
            }];

        BOOL parseWasCancelled = isImportCancelled();
        [callingQueueOperations release];

        if (parseWasCancelled)
        {
            [pool2 release];
            break;
        }

        for (HorosDICOMImportMetadataResult *result in parseResults)
        {
            NSString *newFile = result.path;
            NSMutableDictionary *curDict = result.metadata;

            if (curDict)
            {
                if ([[curDict objectForKey:@"seriesDescription"] hasPrefix:@"OsiriX ROI SR"])
                {
                    BOOL hasBrushMask = NO;
                    NSUInteger roiCount = HorosROIMetadataAtPath(newFile, &hasBrushMask, NULL);
                    [curDict setObject:[NSNumber numberWithUnsignedInteger:roiCount] forKey:@"numberOfROIs"];
                    [curDict setObject:[NSNumber numberWithDouble:hasBrushMask ? HorosLegacyOsiriXBrushROIMarker : HorosLegacyOsiriXVectorROIMarker]
                               forKey:@"legacyROIBrushMaskMarker"];
                }
                [dicomFilesArray addObject:curDict];
            }
            else if (dataDirPath && [newFile hasPrefix:dataDirPath])
            {
                // A copied database file that cannot be parsed must not be
                // left in the live data directory without an index entry.
                NSLog(@"**** Unreadable file: %@", newFile);

                if (DELETEFILELISTENER)
                {
                    [[NSFileManager defaultManager] removeItemAtPath:newFile error:NULL];
                }
                else
                {
                    NSLog(@"**** This file in the DATABASE folder: move it to the unreadable folder");

                    if ([[NSFileManager defaultManager] moveItemAtPath:newFile
                                                               toPath:[errorsDirPath stringByAppendingPathComponent:[newFile lastPathComponent]]
                                                                error:NULL] == NO)
                        [[NSFileManager defaultManager] removeItemAtPath:newFile error:NULL];
                }
            }
        }

        NSLog(@"DICOM import: parsed %lu/%lu paths into dictionaries in %.3f s",
              (unsigned long)dicomFilesArray.count,
              (unsigned long)chunkRange.length,
              [NSDate timeIntervalSinceReferenceDate] - parseStart);
        
        [thread enterOperationIgnoringLowerLevels];
        thread.status = [NSString stringWithFormat:NSLocalizedString(@"Adding %@", nil), N2LocalizedSingularPluralCount(dicomFilesArray.count, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil))];
        
        NSArray* objectIDs = [self addFilesDescribedInDictionariesOnContextQueue:dicomFilesArray
                                                 postNotifications:postNotifications
                                               rereadExistingItems:rereadExistingItems
                                                 generatedByOsiriX:generatedByOsiriX
                                                     importedFiles: importedFiles
                                                       returnArray: returnArray
                                                originalDatesAdded:originalDatesAdded];
        
        [thread exitOperation];
        
        // Other threads may still be using the temporary DICOM SR directory.
        
        if (addFailed)
        {
            NSLog(@"adding failed....");
            
            return nil;
        }
        
        if( returnArray)
            [retArray addObjectsFromArray: objectIDs];
        else
        {
            [self.managedObjectContext save: nil];
            [self.managedObjectContext reset];
            
            NSLog( @"%d / %d", (int) chunkIndex, (int) chunkRanges.count);
        }
        
        [pool2 release];
    }
    
    [thread exitOperation];
    
    return retArray;
}

/*
 Keys in (MUTABLE) dictionaries:
 
 filePath
 SOPClassUID
 seriesDescription
 seriesID (?)
 fileType
 studyID
 patientUID
 modality
 
 accessionNumber
 patientBirthDate
 patientSex
 patientName
 patientID
 studyNumber
 studyDescription
 referringPhysiciansName
 performingPhysiciansName
 institutionName
 
 hasDICOM
 studyDate
 date
 seriesDICOMUID
 SOPClassUID
 seriesID
 seriesDescription
 seriesNumber
 studyDate
 protocolName
 
 numberOfFrames
 SOPUID* ()
 imageID* ()
 
 sliceLocation
 fileType
 height
 width
 numberOfSeries
 numberOfROIs
 referencedSOPInstanceUID
 commentsAutoFill
 seriesComments
 studyComments
 stateText
 keyFrames
 
 album
 
 
 addFilesDescribedInDictionaries:postNotifications:rereadExistingItems:generatedByOsiriX:
 
 */
-(NSArray*)addFilesDescribedInDictionaries:(NSArray*)dicomFilesArray postNotifications:(BOOL)postNotifications rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX
{
    return [self addFilesDescribedInDictionaries: dicomFilesArray postNotifications: postNotifications rereadExistingItems: rereadExistingItems generatedByOsiriX: generatedByOsiriX returnArray: YES];
}

static BOOL protectionAgainstReentry = NO;

static NSString *HorosDICOMImportImageLookupKey(NSString *sopUID, int frameID)
{
    return [NSString stringWithFormat:@"%@\n%d", sopUID, frameID];
}

static void HorosAddROIReferenceImageToMap(NSMutableDictionary *imagesByReference, DicomImage *image, NSSet *referencedSOPInstanceUIDs)
{
    NSString *sopInstanceUID = image.sopInstanceUID;
    if (sopInstanceUID.length == 0 || [referencedSOPInstanceUIDs containsObject:sopInstanceUID] == NO)
        return;

    [imagesByReference setObject:image forKey:sopInstanceUID];
    [imagesByReference setObject:image forKey:HorosDICOMImportImageLookupKey(sopInstanceUID, image.frameID.intValue)];
}

-(NSArray*)addFilesDescribedInDictionaries:(NSArray*)dicomFilesArray postNotifications:(BOOL)postNotifications rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX returnArray: (BOOL) returnArray
{
    return [self addFilesDescribedInDictionaries: dicomFilesArray postNotifications: postNotifications rereadExistingItems: rereadExistingItems generatedByOsiriX: generatedByOsiriX importedFiles: NO returnArray: returnArray];
}

-(NSArray*)addFilesDescribedInDictionaries:(NSArray*)dicomFilesArray postNotifications:(BOOL)postNotifications rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX importedFiles: (BOOL) importedFiles returnArray: (BOOL) returnArray
{
    __block NSArray *result = nil;
    N2PerformManagedObjectContextBlockAndWait(self.managedObjectContext, ^{
        result = [[self addFilesDescribedInDictionariesOnContextQueue:dicomFilesArray
                                                    postNotifications:postNotifications
                                                  rereadExistingItems:rereadExistingItems
                                                   generatedByOsiriX:generatedByOsiriX
                                                        importedFiles:importedFiles
                                                          returnArray:returnArray
                                                   originalDatesAdded:nil] retain];
    });
    return [result autorelease];
}

-(NSArray*)addFilesDescribedInDictionariesOnContextQueue:(NSArray*)dicomFilesArray postNotifications:(BOOL)postNotifications rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX importedFiles:(BOOL)importedFiles returnArray:(BOOL)returnArray originalDatesAdded:(NSDictionary*)originalDatesAdded
{
    
    NSThread* thread = [NSThread currentThread];
    thread.status = [NSString stringWithFormat:NSLocalizedString(@"Adding %@", nil), N2LocalizedSingularPluralCount(dicomFilesArray.count, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil))];
    
    NSMutableArray* newStudies = [NSMutableArray array];
    
    NSMutableArray* addedImageObjects = nil;
    NSMutableArray* completeAddedImageObjects = nil;
    NSMutableDictionary* addedImagesPerCreatorUID = nil;
    NSMutableDictionary* completeAddedImagesPerCreatorUID = nil;
    
    if( returnArray)
    {
        addedImageObjects = [NSMutableArray arrayWithCapacity:[dicomFilesArray count]];
        completeAddedImageObjects = [NSMutableArray arrayWithCapacity:[dicomFilesArray count]];
        addedImagesPerCreatorUID = [NSMutableDictionary dictionary];
        completeAddedImagesPerCreatorUID = [NSMutableDictionary dictionary];
    }
    
    BOOL newStudy = NO;
    
    
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init]; // It has to be done after the NSMutableArray autorelease: we will return it.
    
    [self cleanForFreeSpace];

    NSMutableDictionary *roiSRReferenceImagesByReference = [[NSMutableDictionary alloc] init];
    
    @try
    {
        NSTimeInterval addFilesStartTime = [NSDate timeIntervalSinceReferenceDate];
        NSMutableSet *studyInstanceUIDsToFetch = [NSMutableSet set];
        NSMutableSet *roiReferencedSOPInstanceUIDs = [NSMutableSet set];
        for (NSDictionary *dicomFileDictionary in dicomFilesArray)
        {
            NSString *studyInstanceUID = [dicomFileDictionary objectForKey:@"studyID"];
            if (studyInstanceUID.length)
                [studyInstanceUIDsToFetch addObject:studyInstanceUID];

            if ([[dicomFileDictionary objectForKey:@"seriesDescription"] isEqualToString:@"OsiriX ROI SR"])
            {
                NSString *referencedSOPInstanceUID = HorosROIReferencedSOPInstanceUID([dicomFileDictionary objectForKey:@"referencedSOPInstanceUID"], NULL);
                if (referencedSOPInstanceUID.length)
                    [roiReferencedSOPInstanceUIDs addObject:referencedSOPInstanceUID];
            }
        }

        NSArray *existingStudies = nil;
        if (studyInstanceUIDsToFetch.count)
            existingStudies = [self objectsForEntity:self.studyEntity predicate:[NSPredicate predicateWithFormat:@"studyInstanceUID IN %@", [studyInstanceUIDsToFetch allObjects]]];
        else
            existingStudies = [NSArray array];

        if (roiReferencedSOPInstanceUIDs.count)
        {
            for (DicomStudy *existingStudy in existingStudies)
            {
                for (DicomSeries *existingSeries in existingStudy.series)
                {
                    for (DicomImage *existingImage in existingSeries.images)
                        HorosAddROIReferenceImageToMap(roiSRReferenceImagesByReference, existingImage, roiReferencedSOPInstanceUIDs);
                }
            }

            NSMutableArray *unresolvedEncodedSOPInstanceUIDs = [NSMutableArray array];
            for (NSString *referencedSOPInstanceUID in roiReferencedSOPInstanceUIDs)
            {
                if ([roiSRReferenceImagesByReference objectForKey:referencedSOPInstanceUID] == nil)
                    [unresolvedEncodedSOPInstanceUIDs addObject:[DicomImage sopInstanceUIDEncodeString:referencedSOPInstanceUID]];
            }

            const NSUInteger fetchChunkSize = 400;
            for (NSUInteger location = 0; location < unresolvedEncodedSOPInstanceUIDs.count; location += fetchChunkSize)
            {
                NSRange range = NSMakeRange(location, MIN(fetchChunkSize, unresolvedEncodedSOPInstanceUIDs.count - location));
                NSArray *encodedSOPInstanceUIDs = [unresolvedEncodedSOPInstanceUIDs subarrayWithRange:range];
                NSFetchRequest *referenceRequest = [NSFetchRequest fetchRequestWithEntityName:@"Image"];
                referenceRequest.predicate = [NSPredicate predicateWithFormat:@"compressedSopInstanceUID IN %@", encodedSOPInstanceUIDs];
                NSArray *referenceImages = [self.managedObjectContext executeFetchRequest:referenceRequest error:nil];
                for (DicomImage *referenceImage in referenceImages)
                    HorosAddROIReferenceImageToMap(roiSRReferenceImagesByReference, referenceImage, roiReferencedSOPInstanceUIDs);
            }
        }

        NSMutableArray* studiesArray = [existingStudies mutableCopy];
        NSMutableArray* modifiedStudiesArray = [NSMutableArray array];
        NSMutableSet* modifiedStudyObjectIDs = [NSMutableSet set];
        
        NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        calendar.timeZone = [NSTimeZone localTimeZone];
        NSDateComponents *defaultDateComponents = [[[NSDateComponents alloc] init] autorelease];
        defaultDateComponents.year = 1901;
        defaultDateComponents.month = 1;
        defaultDateComponents.day = 1;
        NSDate *defaultDate = [calendar dateFromComponents:defaultDateComponents];
        
        DicomStudy *study = nil;
        DicomSeries *seriesTable = nil;
        DicomImage *image = nil;
        NSMutableArray *studiesArrayStudyInstanceUID = [[studiesArray valueForKey:@"studyInstanceUID"] mutableCopy];
        NSLog(@"DICOM import: fetched %lu existing studies for %lu incoming study UIDs in %.3f s",
              (unsigned long)studiesArray.count,
              (unsigned long)studyInstanceUIDsToFetch.count,
              [NSDate timeIntervalSinceReferenceDate] - addFilesStartTime);

        NSTimeInterval existingImageFetchStartTime = [NSDate timeIntervalSinceReferenceDate];
        NSMutableSet *incomingSOPUIDs = [NSMutableSet set];
        for (NSDictionary *dicomFileDictionary in dicomFilesArray)
        {
            int NoOfSeries = [[dicomFileDictionary objectForKey:@"numberOfSeries"] intValue];
            for (int i = 0; i < NoOfSeries; i++)
            {
                NSString *SeriesNum = i ? [NSString stringWithFormat:@"%d", i] : @"";
                NSString *SOPUID = [dicomFileDictionary objectForKey:[@"SOPUID" stringByAppendingString:SeriesNum]];
                if (SOPUID.length)
                    [incomingSOPUIDs addObject:SOPUID];
            }
        }

        NSMutableDictionary *existingImagesBySOPFrame = [NSMutableDictionary dictionary];
        if (incomingSOPUIDs.count && existingStudies.count)
        {
            for (DicomStudy *existingStudy in existingStudies)
            {
                for (DicomSeries *existingSeries in [[existingStudy valueForKey:@"series"] allObjects])
                {
                    for (DicomImage *existingImage in [[existingSeries valueForKey:@"images"] allObjects])
                    {
                        NSString *existingSOPUID = existingImage.sopInstanceUID;
                        if (existingSOPUID.length && [incomingSOPUIDs containsObject:existingSOPUID])
                            [existingImagesBySOPFrame setObject:existingImage forKey:HorosDICOMImportImageLookupKey(existingSOPUID, [existingImage.frameID intValue])];
                    }
                }
            }
        }

        NSLog(@"DICOM import: prefetched %lu existing images from %lu matching studies for %lu incoming SOP UIDs in %.3f s",
              (unsigned long)existingImagesBySOPFrame.count,
              (unsigned long)existingStudies.count,
              (unsigned long)incomingSOPUIDs.count,
              [NSDate timeIntervalSinceReferenceDate] - existingImageFetchStartTime);

        NSMutableDictionary *seriesImagesBySOPFrame = [NSMutableDictionary dictionary];
        NSString *curPatientUID = nil, *curStudyID = nil, *curSerieID = nil;
        BOOL newObject = NO;
        
        NSDate* today = [NSDate date];
        NSString* dataDirPath = self.dataDirPath;
        NSString* reportsDirPath = self.reportsDirPath;
        NSString* errorsDirPath = self.errorsDirPath;
        int combineProjectionSeries = [[NSUserDefaults standardUserDefaults] boolForKey:@"combineProjectionSeries"], combineProjectionSeriesMode = [[NSUserDefaults standardUserDefaults] boolForKey: @"combineProjectionSeriesMode"];
        BOOL COMMENTSAUTOFILL = [[NSUserDefaults standardUserDefaults] boolForKey: @"COMMENTSAUTOFILL"];
        BOOL DELETEFILELISTENER = [[NSUserDefaults standardUserDefaults] boolForKey: @"DELETEFILELISTENER"];
        NSString *commentField = [[NSUserDefaults standardUserDefaults] stringForKey: @"commentFieldForAutoFill"];
        BOOL COMMENTSAUTOFILLSeriesLevel = [[NSUserDefaults standardUserDefaults] boolForKey: @"COMMENTSAUTOFILLSeriesLevel"];
        BOOL COMMENTSAUTOFILLStudyLevel = [[NSUserDefaults standardUserDefaults] boolForKey: @"COMMENTSAUTOFILLStudyLevel"];
        
        NSString* newFile = nil;
        NSTimeInterval start = [NSDate timeIntervalSinceReferenceDate];
        // Add the new files
        for (NSInteger i = 0; i < dicomFilesArray.count; ++i)
        {
            if( [NSDate timeIntervalSinceReferenceDate] - start > 0.5 || i == dicomFilesArray.count-1) {
                thread.progress = 1.0*i/dicomFilesArray.count;
                start = [NSDate timeIntervalSinceReferenceDate];
            }
            
            @autoreleasepool
            {
                @try
                {
                    NSMutableDictionary *curDict = [dicomFilesArray objectAtIndex:i];
                    
                    newFile = [curDict objectForKey:@"filePath"];
                    NSDictionary *sourceDates = originalDatesAdded && newFile ? [originalDatesAdded objectForKey:newFile.stringByStandardizingPath] : nil;
                    
                    BOOL DICOMSR = NO;
                    BOOL inParseExistingObject = rereadExistingItems;
                    
                    NSString *SOPClassUID = [curDict objectForKey:@"SOPClassUID"];
                    
                    if( importedFiles &&
                       [[curDict objectForKey: @"seriesDICOMUID"] length] &&
                       ([[curDict objectForKey: @"modality"] isEqualToString:@"MG"] ||
                        [[curDict objectForKey: @"modality"] isEqualToString:@"CR"] ||
                        [[curDict objectForKey: @"modality"] isEqualToString:@"DR"] ||
                        [[curDict objectForKey: @"modality"] isEqualToString:@"DX"] ||
                        [[curDict objectForKey: @"modality"] isEqualToString:@"RF"]))
                    {
                        [curDict setObject: [curDict objectForKey: @"seriesDICOMUID"] forKey: @"seriesID"];
                    }

                    if ([DCMAbstractSyntaxUID isStructuredReport: SOPClassUID])
                    {
                        // Frame plans are local annotations, not newly acquired images.
                        // Retain their own series UID so separate planning series stay separate.
                        if ([[curDict valueForKey:@"seriesDescription"] isEqualToString:@"Horos Frame Plan SR"])
                        {
                            inParseExistingObject = YES;
                            DICOMSR = YES;
                        }

                        // Check if it is an OsiriX Annotations SR
                        if ([[curDict valueForKey:@"seriesDescription"] isEqualToString: @"OsiriX Annotations SR"])
                        {
                            [curDict setValue: @"OsiriX Annotations SR" forKey: @"seriesID"];
                            inParseExistingObject = YES;
                            DICOMSR = YES;
                        }
                        
                        // Check if it is an OsiriX ROI SR
                        if ([[curDict valueForKey:@"seriesDescription"] isEqualToString: @"OsiriX ROI SR"])
                        {
                            [curDict setValue: @"OsiriX ROI SR" forKey: @"seriesID"];
                            
                            inParseExistingObject = YES;
                            DICOMSR = YES;
                        }
                        
                        // Check if it is an OsiriX Report SR
                        if ([[curDict valueForKey:@"seriesDescription"] isEqualToString: @"OsiriX Report SR"])
                        {
                            [curDict setValue: @"OsiriX Report SR" forKey: @"seriesID"];
                            
                            inParseExistingObject = YES;
                            DICOMSR = YES;
                        }
                        
                        // Check if it is an OsiriX WindowsState SR
                        if ([[curDict valueForKey:@"seriesDescription"] isEqualToString: @"OsiriX WindowsState SR"])
                        {
                            [curDict setValue: @"OsiriX WindowsState SR" forKey: @"seriesID"];
                            
                            inParseExistingObject = YES;
                            DICOMSR = YES;
                        }
                    }

                    if (DICOMSR && [[curDict objectForKey:@"seriesDescription"] isEqualToString:@"OsiriX ROI SR"])
                    {
                        NSString *referencedUID = [curDict objectForKey:@"referencedSOPInstanceUID"];
                        if (referencedUID.length)
                        {
                            NSNumber *referencedFrameID = nil;
                            NSString *referencedSOPInstanceUID = HorosROIReferencedSOPInstanceUID(referencedUID, &referencedFrameID);
                            NSString *referenceKey = referencedFrameID
                                ? HorosDICOMImportImageLookupKey(referencedSOPInstanceUID, referencedFrameID.intValue)
                                : referencedSOPInstanceUID;
                            DicomImage *referencedImage = [roiSRReferenceImagesByReference objectForKey:referenceKey];
                            if (referencedImage == nil)
                                referencedImage = [roiSRReferenceImagesByReference objectForKey:referencedSOPInstanceUID];
                            DicomStudy *referencedStudy = [referencedImage valueForKeyPath:@"series.study"];

                            if (referencedStudy)
                            {
                                if (referencedStudy.studyInstanceUID.length)
                                    [curDict setObject:referencedStudy.studyInstanceUID forKey:@"studyID"];
                                if (referencedStudy.patientUID.length)
                                    [curDict setObject:referencedStudy.patientUID forKey:@"patientUID"];
                                if (referencedStudy.patientID.length)
                                    [curDict setObject:referencedStudy.patientID forKey:@"patientID"];
                                if (referencedStudy.name.length)
                                    [curDict setObject:referencedStudy.name forKey:@"patientName"];
                                if (referencedStudy.dateOfBirth)
                                    [curDict setObject:referencedStudy.dateOfBirth forKey:@"patientBirthDate"];
                                if (referencedStudy.patientSex.length)
                                    [curDict setObject:referencedStudy.patientSex forKey:@"patientSex"];
                                if (referencedStudy.accessionNumber.length)
                                    [curDict setObject:referencedStudy.accessionNumber forKey:@"accessionNumber"];
                                if (referencedStudy.studyName.length)
                                    [curDict setObject:referencedStudy.studyName forKey:@"studyDescription"];
                            }
                        }
                    }
                    
                    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"acceptUnsupportedSOPClassUID"] == NO)
                    {
                        if( SOPClassUID != nil)
                        {
                            BOOL supportedSOPClass = NO;
                            for( NSString *s in [DCMAbstractSyntaxUID allSupportedSyntaxes])
                            {
                                if( [SOPClassUID hasPrefix: s])
                                {
                                    supportedSOPClass = YES;
                                    break;
                                }
                            }
                            
                            if( supportedSOPClass == NO)
                            {
                                NSLog( @"unsupported DICOM SOP CLASS (%@)-> for the file : %@", SOPClassUID, newFile);
                            }
                        }
                    }
                    
                    if ([curDict objectForKey:@"SOPClassUID"] == nil && [[curDict objectForKey: @"fileType"] hasPrefix:@"DICOM"] == YES)
                    {
                        NSLog(@"no DICOM SOP CLASS -> for the file: %@", newFile);
                    }
                    
                    if (curDict != nil)
                    {
                        if ([[curDict objectForKey: @"studyID"] isEqualToString: curStudyID] &&
                            [[curDict objectForKey: @"patientUID"] compare: curPatientUID options: NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] == NSOrderedSame)
                        {
                            if ([[study valueForKey: @"modality"] isEqualToString: @"SR"] || [[study valueForKey: @"modality"] isEqualToString: @"OT"])
                                [study setValue: [curDict objectForKey: @"modality"] forKey:@"modality"];
                        }
                        else
                        {
                            /*******************************************/
                            /*********** Find study object *************/
                            // match: StudyInstanceUID and patientUID (see patientUID function in dicomFile.m, based on patientName, patientID and patientBirthDate)
                            study = nil;
                            curSerieID = nil;
                            
                            NSInteger index = [studiesArrayStudyInstanceUID indexOfObject:[curDict objectForKey: @"studyID"]];
                            
                            newObject = NO;
                            
                            if (index != NSNotFound)
                            {
                                if ([[curDict objectForKey: @"fileType"] hasPrefix:@"DICOM"] == NO) // We do this double check only for DICOM files.
                                {
                                    study = [studiesArray objectAtIndex: index];
                                }
                                else
                                {
                                    DicomStudy* tstudy = [studiesArray objectAtIndex:index];
                                    
                                    // is this actually an empty study? if so, treat it as a newObject
                                    NSSet* series = [tstudy series];
                                    if (series.count == 1 && [[series.anyObject id] intValue] == 5005 && [[series.anyObject name] isEqualToString:@"OsiriX No Autodeletion"]) {
                                        newObject = YES;
                                        if (originalDatesAdded == nil)
                                            tstudy.dateAdded = today;
                                        tstudy.patientUID = [curDict objectForKey: @"patientUID"];
                                    }
                                    
                                    if (!tstudy.patientUID)
                                        tstudy.patientUID = [curDict objectForKey: @"patientUID"];
                                    
                                    if ([[curDict objectForKey: @"patientUID"] compare:tstudy.patientUID options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch|NSWidthInsensitiveSearch] == NSOrderedSame)
                                        study = tstudy;
                                    else
                                    {
                                        // Are there multiple studies with same studyInstanceUID ???
                                        NSString *curUID = [curDict objectForKey: @"studyID"];
                                        for( int i = 0 ; i < [studiesArrayStudyInstanceUID count]; i++)
                                        {
                                            NSString *uid = [studiesArrayStudyInstanceUID objectAtIndex: i];
                                            
                                            if ([uid isEqualToString: curUID])
                                            {
                                                if ([[curDict objectForKey: @"patientUID"] compare:[[studiesArray objectAtIndex: i] patientUID] options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch|NSWidthInsensitiveSearch] == NSOrderedSame)
                                                    study = [studiesArray objectAtIndex:i];
                                            }
                                        }
                                        
                                        if( study == nil)
                                        {
                                            NSLog( @"-*-*-*-*-* same studyUID (%@), but not same patientUID (%@ versus %@)", [curDict objectForKey: @"studyID"], [curDict objectForKey: @"patientUID"], [[studiesArray objectAtIndex: index] valueForKey: @"patientUID"]);
                                            
                                            if( importedFiles)
                                            {
                                                study = tstudy;
                                                
                                                if( tstudy.patientUID.length)
                                                    [curDict setObject: tstudy.patientUID forKey: @"patientUID"];
                                                if( tstudy.patientID.length)
                                                    [curDict setObject: tstudy.patientID forKey: @"patientID"];
                                                if( tstudy.name.length)
                                                    [curDict setObject: tstudy.name forKey: @"patientName"];
                                                if( tstudy.dateOfBirth)
                                                    [curDict setObject: tstudy.dateOfBirth forKey: @"patientBirthDate"];
                                                if( tstudy.patientSex.length)
                                                    [curDict setObject: tstudy.patientSex forKey: @"patientSex"];
                                            }
                                            else if( self.hasPotentiallySlowDataAccess) //It's a CD... be less restrictive !
                                                study = tstudy;
                                        }
                                    }
                                }
                            }
                            
                            if (study == nil)
                            {
                                // Fields
                                study = [NSEntityDescription insertNewObjectForEntityForName:@"Study" inManagedObjectContext:self.managedObjectContext];
                                
                                newObject = YES;
                                newStudy = YES;
                                
                                study.dateAdded = sourceDates ? [sourceDates objectForKey:@"study"] : today;
                                
                                [newStudies addObject: study];
                                [studiesArray addObject: study];
                                if( [curDict objectForKey: @"studyID"])
                                    [studiesArrayStudyInstanceUID addObject: [curDict objectForKey: @"studyID"]];
                                else
                                {
                                    N2LogStackTrace( @"no studyID !");
                                    [studiesArrayStudyInstanceUID addObject: @"noStudyID"];
                                }
                                
                                curSerieID = nil;
                            }
                            
                            if (newObject || inParseExistingObject)
                            {
                                study.studyInstanceUID = [curDict objectForKey: @"studyID"];
                                study.accessionNumber = [curDict objectForKey: @"accessionNumber"];
                                study.modality = study.modalities;
                                study.dateOfBirth = [curDict objectForKey: @"patientBirthDate"];
                                study.patientSex = [curDict objectForKey: @"patientSex"];
                                study.patientID = [curDict objectForKey: @"patientID"];
                                study.name = [curDict objectForKey: @"patientName"];
                                study.patientUID = [curDict objectForKey: @"patientUID"];
                                study.id = [curDict objectForKey: @"studyNumber"];
                                
                                if (([DCMAbstractSyntaxUID isStructuredReport: SOPClassUID] || [DCMAbstractSyntaxUID isPDF: SOPClassUID]) && inParseExistingObject)
                                {
                                    if( [[curDict objectForKey: @"studyDescription"] length] && [[curDict objectForKey: @"studyDescription"] isEqualToString: @"unnamed"] == NO)
                                        study.studyName = [curDict objectForKey: @"studyDescription"];
                                    if ([[curDict objectForKey: @"referringPhysiciansName"] length])
                                        study.referringPhysician = [curDict objectForKey: @"referringPhysiciansName"];
                                    if ([[curDict objectForKey: @"performingPhysiciansName"] length])
                                        study.performingPhysician = [curDict objectForKey: @"performingPhysiciansName"];
                                    if ([[curDict objectForKey: @"institutionName"] length])
                                        study.institutionName = [curDict objectForKey: @"institutionName"];
                                }
                                else
                                {
                                    study.studyName = [curDict objectForKey: @"studyDescription"];
                                    study.referringPhysician = [curDict objectForKey: @"referringPhysiciansName"];
                                    study.performingPhysician = [curDict objectForKey: @"performingPhysiciansName"];
                                    study.institutionName = [curDict objectForKey: @"institutionName"];
                                }
                                
                                if( study.studyName.length == 0 || [study.studyName isEqualToString: @"unnamed"])
                                    study.studyName = [curDict objectForKey: @"seriesDescription"];
                                
                                //need to know if is DICOM so only DICOM is queried for Q/R
                                if ([curDict objectForKey: @"hasDICOM"])
                                    study.hasDICOM = [curDict objectForKey: @"hasDICOM"];
                                
                            }
                            else
                            {
                                if ([[study valueForKey: @"modality"] isEqualToString: @"SR"] || [[study valueForKey: @"modality"] isEqualToString: @"OT"])
                                    study.modality = [curDict objectForKey: @"modality"];
                                
                                if (study.dateOfBirth == nil && [curDict objectForKey: @"patientBirthDate"])
                                    study.dateOfBirth = [curDict objectForKey: @"patientBirthDate"];
                                if (study.patientSex.length == 0 && [[curDict objectForKey: @"patientSex"] length])
                                    study.patientSex = [curDict objectForKey: @"patientSex"];
                                if (study.patientID.length == 0 && [[curDict objectForKey: @"patientID"] length])
                                    study.patientID = [curDict objectForKey: @"patientID"];
                                if (study.name.length == 0 && [[curDict objectForKey: @"patientName"] length])
                                    study.name = [curDict objectForKey: @"patientName"];
                                if (study.patientUID.length == 0 && [[curDict objectForKey: @"patientUID"] length])
                                    study.patientUID = [curDict objectForKey: @"patientUID"];
                                if (study.referringPhysician.length == 0 && [[curDict objectForKey: @"referringPhysiciansName"] length])
                                    study.referringPhysician = [curDict objectForKey: @"referringPhysiciansName"];
                                if (study.performingPhysician.length == 0 && [[curDict objectForKey: @"performingPhysiciansName"] length])
                                    study.performingPhysician = [curDict objectForKey: @"performingPhysiciansName"];
                                if (study.institutionName.length == 0 && [[curDict objectForKey: @"institutionName"] length])
                                    study.institutionName = [curDict objectForKey: @"institutionName"];
                                
                                if ([study valueForKey: @"studyName"] == nil || [[study valueForKey: @"studyName"] isEqualToString: @"unnamed"] || [[study valueForKey: @"studyName"] isEqualToString: @""])
                                    
                                    study.studyName = [curDict objectForKey: @"studyDescription"];
                                if( study.studyName.length == 0 || [study.studyName isEqualToString: @"unnamed"])
                                    study.studyName = [curDict objectForKey: @"seriesDescription"];
                            }
                            
                            if ([curDict objectForKey: @"studyDate"] && [[curDict objectForKey: @"studyDate"] isEqualToDate: defaultDate] == NO)
                            {
                                if ([study valueForKey: @"date"] == 0L || [[study valueForKey: @"date"] isEqualToDate: defaultDate] || [[study valueForKey: @"date"] timeIntervalSinceDate: [curDict objectForKey: @"studyDate"]] >= 0)
                                    [study setValue:[curDict objectForKey: @"studyDate"] forKey:@"date"];
                            }
                            
                            curStudyID = [curDict objectForKey: @"studyID"];
                            curPatientUID = [curDict objectForKey: @"patientUID"];
                            
                            if( study.objectID && [modifiedStudyObjectIDs containsObject: study.objectID] == NO)
                            {
                                [modifiedStudyObjectIDs addObject: study.objectID];
                                [modifiedStudiesArray addObject: study];
                            }
                        }
                        
                        int NoOfSeries = [[curDict objectForKey: @"numberOfSeries"] intValue];
                        for( int i = 0; i < NoOfSeries; i++)
                        {
                            NSString* SeriesNum = i ? [NSString stringWithFormat:@"%d",i] : @"";
                            NSString* curDictSeriesID = [curDict objectForKey:[@"seriesID" stringByAppendingString:SeriesNum]];
                            
                            if ([curDictSeriesID isEqualToString: curSerieID])
                            {
                            }
                            else
                            {
                                /********************************************/
                                /*********** Find series object *************/
                                
                                NSArray *seriesArray = [[study valueForKey:@"series"] allObjects];
                                
                                NSInteger index = [[seriesArray valueForKey:@"seriesInstanceUID"] indexOfObject:[curDict objectForKey: [@"seriesID" stringByAppendingString:SeriesNum]]];
                                if (index == NSNotFound)
                                {
                                    // Fields
                                    seriesTable = [NSEntityDescription insertNewObjectForEntityForName:@"Series" inManagedObjectContext:self.managedObjectContext];
                                    [seriesTable setValue:sourceDates ? [sourceDates objectForKey:@"series"] : today forKey:@"dateAdded"];
                                    
                                    newObject = YES;
                                }
                                else
                                {
                                    seriesTable = [seriesArray objectAtIndex: index];
                                    newObject = NO;
                                }
                                
                                if (newObject || inParseExistingObject)
                                {
                                    if ([curDict objectForKey: @"seriesDICOMUID"]) [seriesTable setValue:[curDict objectForKey: @"seriesDICOMUID"] forKey:@"seriesDICOMUID"];
                                    if ([curDict objectForKey: @"SOPClassUID"]) [seriesTable setValue:[curDict objectForKey: @"SOPClassUID"] forKey:@"seriesSOPClassUID"];
                                    [seriesTable setValue:[curDict objectForKey: [@"seriesID" stringByAppendingString:SeriesNum]] forKey:@"seriesInstanceUID"];
                                    NSString *seriesName = [curDict objectForKey: [@"seriesDescription" stringByAppendingString:SeriesNum]];
                                    NSString *protocolName = [curDict objectForKey: @"protocolName"];
                                    [seriesTable setValue:seriesName forKey:@"name"];
                                    [seriesTable setValue:[curDict objectForKey: @"modality"] forKey:@"modality"];
                                    [seriesTable setValue:[curDict objectForKey: [@"seriesNumber" stringByAppendingString:SeriesNum]] forKey:@"id"];
                                    [seriesTable setValue:[curDict objectForKey: @"studyDate"] forKey:@"date"];
                                    [seriesTable setValue:protocolName.length ? protocolName : seriesName forKey:@"seriesDescription"];
                                    
                                    // Relations
                                    [seriesTable setValue:study forKey:@"study"];
                                    // If a study has an SC or other non primary image  series. May need to change modality to true modality
                                    if (([[study valueForKey:@"modality"] isEqualToString:@"OT"]  || [[study valueForKey:@"modality"] isEqualToString:@"SC"])
                                        && !([[curDict objectForKey: @"modality"] isEqualToString:@"OT"] || [[curDict objectForKey: @"modality"] isEqualToString:@"SC"]))
                                        [study setValue:[curDict objectForKey: @"modality"] forKey:@"modality"];
                                }
                                else
                                {
                                    NSString *seriesName = [curDict objectForKey: [@"seriesDescription" stringByAppendingString:SeriesNum]];
                                    NSString *existingSeriesName = [seriesTable valueForKey:@"name"];
                                    if( seriesName.length && (existingSeriesName.length == 0 || [existingSeriesName isEqualToString: @"unnamed"]))
                                        [seriesTable setValue: seriesName forKey:@"name"];

                                    NSString *existingSeriesDescription = [seriesTable valueForKey:@"seriesDescription"];
                                    if( seriesName.length && existingSeriesDescription.length == 0)
                                        [seriesTable setValue: seriesName forKey:@"seriesDescription"];
                                }
                                
                                curSerieID = curDictSeriesID;
                            }
                            
                            /*******************************************/
                            /*********** Find image object *************/
                            
                            BOOL local = NO;
                            if (dataDirPath && [newFile hasPrefix:dataDirPath])
                                local = YES;
                            
                            NSValue *seriesCacheKey = [NSValue valueWithNonretainedObject:seriesTable];
                            NSMutableDictionary *imagesBySOPFrame = [seriesImagesBySOPFrame objectForKey:seriesCacheKey];
                            if (imagesBySOPFrame == nil)
                            {
                                imagesBySOPFrame = [NSMutableDictionary dictionary];
                                for (DicomImage *seriesImage in [[seriesTable valueForKey:@"images"] allObjects])
                                {
                                    NSString *seriesImageSOPUID = seriesImage.sopInstanceUID;
                                    if (seriesImageSOPUID.length)
                                        [imagesBySOPFrame setObject:seriesImage forKey:HorosDICOMImportImageLookupKey(seriesImageSOPUID, [seriesImage.frameID intValue])];
                                }
                                [seriesImagesBySOPFrame setObject:imagesBySOPFrame forKey:seriesCacheKey];
                            }

                            int numberOfFrames = [[curDict objectForKey: @"numberOfFrames"] intValue];
                            if (numberOfFrames == 0)
                                numberOfFrames = 1;
                            
                            for( int f = 0 ; f < numberOfFrames; f++)
                            {
                                image = nil;
                                BOOL foundImageInDifferentSeries = NO;
                                
                                NSString *SOPUID = [curDict objectForKey: [@"SOPUID" stringByAppendingString: SeriesNum]];

                                NSString *imageLookupKey = SOPUID.length ? HorosDICOMImportImageLookupKey(SOPUID, f) : nil;
                                if (imageLookupKey)
                                    image = [imagesBySOPFrame objectForKey:imageLookupKey];

                                if( image == nil && imageLookupKey)
                                {
                                    image = [existingImagesBySOPFrame objectForKey:imageLookupKey];
                                    if( image)
                                        foundImageInDifferentSeries = YES;
                                }
                                
                                if( image)
                                {
                                    // Does this image contain a valid image path? If not replace it, with the new one
                                    if (foundImageInDifferentSeries == NO &&
                                        [[NSFileManager defaultManager] fileExistsAtPath:[DicomImage completePathForLocalPath: [image valueForKey:@"path"] directory:self.dataBaseDirPath]] == YES &&
                                        inParseExistingObject == NO &&
                                        ![NSUserDefaults.standardUserDefaults boolForKey:@"REPLACE_WITH_NEW_INCOMING_FILE"])
                                    {
                                        if (local)	// Delete this file, it's already in the DB folder
                                        {
                                            if ([[image valueForKey:@"path"] isEqualToString: [newFile lastPathComponent]] == NO)
                                                [[NSFileManager defaultManager] removeItemAtPath: newFile error:NULL];
                                        }
                                        
                                        newObject = NO;
                                    }
                                    else
                                    {
                                        newObject = YES;
                                        
                                        NSString *imPath = [DicomImage completePathForLocalPath: [image valueForKey:@"path"] directory:self.dataBaseDirPath];
                                        
                                        if ([[image valueForKey:@"inDatabaseFolder"] boolValue] && [imPath isEqualToString: newFile] == NO)
                                        {
                                            if ([[NSFileManager defaultManager] fileExistsAtPath: imPath])
                                                [[NSFileManager defaultManager] removeItemAtPath: imPath error:NULL];
                                        }
                                    }
                                }
                                else
                                {
                                    image = [self newObjectForEntity:self.imageEntity];
                                    newObject = YES;
                                }
                                
                                [completeAddedImageObjects addObject:image];
                                
                                NSString* imagePrivateInformationCreatorUID = [curDict objectForKey:@"PrivateInformationCreatorUID"];
                                if (!imagePrivateInformationCreatorUID.length)
                                    imagePrivateInformationCreatorUID = [NSUserDefaults.standardUserDefaults stringForKey:@"AETITLE"];
                                
                                NSMutableArray* completeAddedImagesForImageCreator = [completeAddedImagesPerCreatorUID objectForKey:imagePrivateInformationCreatorUID];
                                if (!completeAddedImagesForImageCreator)
                                    [completeAddedImagesPerCreatorUID setObject:(completeAddedImagesForImageCreator = [NSMutableArray array]) forKey:imagePrivateInformationCreatorUID];
                                
                                [completeAddedImagesForImageCreator addObject:image];
                                
                                if (newObject || inParseExistingObject)
                                {
                                    if (DICOMSR == NO && originalDatesAdded == nil)
                                    {
                                        [seriesTable setValue:today forKey:@"dateAdded"];
                                        study.dateAdded = today;
                                    }
                                    
                                    if (numberOfFrames > 1)
                                    {
                                        [image setValue: [NSNumber numberWithInt: f] forKey:@"frameID"];
                                        
                                        NSString *Modality = [study valueForKey: @"modality"];
                                        if (combineProjectionSeries && combineProjectionSeriesMode == 0 && ([Modality isEqualToString:@"MG"] || [Modality isEqualToString:@"CR"] || [Modality isEqualToString:@"DR"] || [Modality isEqualToString:@"DX"] || [Modality  isEqualToString:@"RF"]))
                                        {
                                            // *******Combine all CR and DR Modality series in a study into one series
                                            long imageInstance = [[curDict objectForKey: [ @"imageID" stringByAppendingString: SeriesNum]] intValue];
                                            imageInstance *= 10000;
                                            imageInstance += f;
                                            [image setValue: [NSNumber numberWithLong: imageInstance] forKey:@"instanceNumber"];
                                        }
                                        else
                                        {
                                            int instanceNumber = [[curDict objectForKey: [@"imageID" stringByAppendingString: SeriesNum]] intValue];
                                            [image setValue: [NSNumber numberWithInt: instanceNumber + f] forKey:@"instanceNumber"];
                                        }
                                    }
                                    else
                                        [image setValue: [curDict objectForKey: [@"imageID" stringByAppendingString: SeriesNum]] forKey:@"instanceNumber"];
                                    
                                    if (local) [image setValue: [newFile lastPathComponent] forKey:@"path"];
                                    else [image setValue:newFile forKey:@"path"];
                                    
                                    [image setValue:[NSNumber numberWithBool: local] forKey:@"inDatabaseFolder"];
                                    
                                    [image setValue:[curDict objectForKey: @"studyDate"]  forKey:@"date"];
                                    
                                    [image setValue:SOPUID forKey:@"sopInstanceUID"];
                                    
                                    if( [[curDict objectForKey: @"sliceLocationArray"] count] > f)
                                        [image setValue: [[curDict objectForKey: @"sliceLocationArray"] objectAtIndex: f] forKey:@"sliceLocation"];
                                    else
                                        [image setValue:[curDict objectForKey: @"sliceLocation"] forKey:@"sliceLocation"];
                                    
                                    if( [[curDict objectForKey: @"imageCommentPerFrame"] count] > f)
                                        [image setValue: [[curDict objectForKey: @"imageCommentPerFrame"] objectAtIndex: f] forKey:@"comment"];
                                    
                                    [image setValue:[[newFile pathExtension] lowercaseString] forKey:@"extension"];
                                    [image setValue:[curDict objectForKey: @"fileType"] forKey:@"fileType"];
                                    
                                    [image setValue:[curDict objectForKey: @"height"] forKey:@"height"];
                                    [image setValue:[curDict objectForKey: @"width"] forKey:@"width"];
                                    [image setValue:[curDict objectForKey: @"numberOfFrames"] forKey:@"numberOfFrames"];
                                    [image setValue:[curDict objectForKey: @"numberOfSeries"] forKey:@"numberOfSeries"];
                                    
                                    [image setThumbnail:[curDict objectForKey:@"NSImageThumbnail"]];
                                    
                                    if (importedFiles)
                                        image.importedFile = @YES;
                                    else
                                        image.importedFile = nil;
                                    
                                    if (generatedByOsiriX)
                                        [image setValue: [NSNumber numberWithBool: generatedByOsiriX] forKey: @"generatedByOsiriX"];
                                    else
                                        [image setValue: 0L forKey: @"generatedByOsiriX"];
                                    
                                    if (newObject) {
                                        [seriesTable setValue: nil forKey: @"windowWidth"];
                                        [seriesTable setValue: nil forKey: @"windowLevel"];
                                    }
                                    
                                    [image setValue: [curDict objectForKey: @"modality"]  forKey:@"modality"];
                                    [study setValue:[study valueForKey:@"modalities"] forKey:@"modality"];
                                    [seriesTable setValue: nil forKey:@"thumbnail"];
                                    
                                    if (DICOMSR && [curDict objectForKey: @"referencedSOPInstanceUID"]) // OsiriX ROI SR
                                    {
                                        NSString *s = [curDict objectForKey: @"referencedSOPInstanceUID"];
                                        [image setValue: s forKey:@"comment"];

                                        id numberOfROIs = [curDict objectForKey: @"numberOfROIs"];
                                        if (numberOfROIs)
                                            [image setValue: numberOfROIs forKey:@"scale"];

                                        id brushMaskMarker = [curDict objectForKey:@"legacyROIBrushMaskMarker"];
                                        if (brushMaskMarker)
                                            [image setValue:brushMaskMarker forKey:@"rotationAngle"];
                                    }
                                    
                                    // Relations
                                    [image setValue:seriesTable forKey:@"series"];
                                    if (imageLookupKey)
                                    {
                                        [imagesBySOPFrame setObject:image forKey:imageLookupKey];
                                        [existingImagesBySOPFrame setObject:image forKey:imageLookupKey];
                                    }
                                    
                                    if (DICOMSR == NO)
                                    {
                                        if (COMMENTSAUTOFILL)
                                        {
                                            if([curDict objectForKey: @"commentsAutoFill"])
                                            {
                                                [seriesTable willChangeValueForKey: commentField];
                                                [study willChangeValueForKey: commentField];
                                                
                                                if( COMMENTSAUTOFILLSeriesLevel)
                                                    [seriesTable setPrimitiveValue: [curDict objectForKey: @"commentsAutoFill"] forKey: commentField];
                                                
                                                if( COMMENTSAUTOFILLStudyLevel)
                                                {
                                                    if( [[curDict objectForKey: @"commentsAutoFill"] length] > [[study valueForKey: commentField] length])
                                                        [study setPrimitiveValue:[curDict objectForKey: @"commentsAutoFill"] forKey: commentField];
                                                }
                                                
                                                [seriesTable didChangeValueForKey: commentField];
                                                [study didChangeValueForKey: commentField];
                                            }
                                        }
                                        
                                        if (generatedByOsiriX == NO && [(NSString*)[curDict objectForKey: @"seriesComments"] length] > 0)
                                        {
                                            [seriesTable willChangeValueForKey: @"comment"];
                                            [seriesTable setPrimitiveValue: [curDict objectForKey: @"seriesComments"] forKey: @"comment"];
                                            [seriesTable didChangeValueForKey: @"comment"];
                                        }
                                        
                                        if (generatedByOsiriX == NO && [(NSString*)[curDict objectForKey: @"studyComments"] length] > 0)
                                        {
                                            [study willChangeValueForKey: @"comment"];
                                            [study setPrimitiveValue: [curDict objectForKey: @"studyComments"] forKey: @"comment"];
                                            [study didChangeValueForKey: @"comment"];
                                        }
                                        
                                        if (generatedByOsiriX == NO && [[study valueForKey:@"stateText"] intValue] == 0 && [[curDict objectForKey: @"stateText"] intValue] != 0)
                                        {
                                            [study willChangeValueForKey: @"stateText"];
                                            [study setPrimitiveValue: [curDict objectForKey: @"stateText"] forKey: @"stateText"];
                                            [study didChangeValueForKey: @"stateText"];
                                        }
                                        
                                        if (generatedByOsiriX == NO && [curDict objectForKey: @"keyFrames"])
                                        {
                                            @try
                                            {
                                                for( NSString *k in [curDict objectForKey: @"keyFrames"])
                                                {
                                                    if ([k intValue] == f) // corresponding frame
                                                    {
                                                        [image willChangeValueForKey: @"storedIsKeyImage"];
                                                        [image setPrimitiveValue: [NSNumber numberWithBool: YES] forKey: @"storedIsKeyImage"];
                                                        [image didChangeValueForKey: @"storedIsKeyImage"];
                                                        break;
                                                    }
                                                }
                                            }
                                            @catch (NSException * e) {
                                                N2LogExceptionWithStackTrace(e);
                                            }
                                        }
                                    }
                                    
                                    if (DICOMSR && [[curDict valueForKey:@"seriesDescription"] isEqualToString: @"OsiriX WindowsState SR"])
                                    {
                                        DicomImage *reportSR = [study windowsStateImage]; // return the most recent sr
                                        
                                        if (reportSR == image) // Because we can have multiple sr -> only the most recent one is valid
                                        {
                                            @try {
                                                SRAnnotation *r = [[[SRAnnotation alloc] initWithContentsOfFile: newFile] autorelease];
                                                
                                                NSArray *viewers = [NSPropertyListSerialization propertyListWithData:r.dataEncapsulated options:NSPropertyListImmutable format:nil error:nil];
                                                
                                                if( viewers.count > 0)
                                                {
                                                    [study willChangeValueForKey: @"windowsState"];
                                                    [study setPrimitiveValue: r.dataEncapsulated forKey: @"windowsState"];
                                                    [study didChangeValueForKey: @"windowsState"];
                                                }
                                            }
                                            @catch (NSException *exception) {
                                                N2LogException( exception);
                                            }
                                        }
                                    }
                                    
                                    if (DICOMSR && [[curDict valueForKey:@"seriesDescription"] isEqualToString: @"OsiriX Report SR"])
                                    {
                                        BOOL reportUpToDate = NO;
                                        NSString *p = [study reportURL];
                                        
                                        if (p && [[NSFileManager defaultManager] fileExistsAtPath: p])
                                        {
                                            NSDictionary *fattrs = [[NSFileManager defaultManager] attributesOfItemAtPath: p error: nil];
                                            if ([[curDict objectForKey: @"studyDate"] isEqualToDate: [fattrs objectForKey: NSFileModificationDate]])
                                                reportUpToDate = YES;
                                        }
                                        
                                        if (reportUpToDate == NO)
                                        {
                                            
                                            DicomImage *reportSR = [study reportImage];
                                            
                                            if (reportSR == image) // Because we can have multiple reports -> only the most recent one is valid
                                            {
                                                NSString *reportURL = nil, *reportPath = [DicomDatabase extractReportSR: newFile contentDate: [curDict objectForKey: @"studyDate"]];
                                                
                                                if (reportPath)
                                                {
                                                    if ([reportPath length] > 8 && ([reportPath hasPrefix: @"http://"] || [reportPath hasPrefix: @"https://"]))
                                                    {
                                                        reportURL = reportPath;
                                                    }
                                                    else // It's a file!
                                                    {
                                                        NSString *reportFilePath = nil;
                                                        
                                                        reportFilePath = [reportsDirPath stringByAppendingPathComponent: [reportPath lastPathComponent]];
                                                        
                                                        [[NSFileManager defaultManager] removeItemAtPath: reportFilePath error: nil];
                                                        [[NSFileManager defaultManager] moveItemAtPath: reportPath toPath: reportFilePath error: nil];
                                                        
                                                        reportURL = [@"REPORTS/" stringByAppendingPathComponent: [reportPath lastPathComponent]];
                                                    }
                                                    
                                                    NSLog( @"--- DICOM SR -> Report : %@", [curDict valueForKey: @"patientName"]);
                                                }
                                                
                                                [study willChangeValueForKey: @"reportURL"];
                                                if ([reportURL length] > 0)
                                                    [study setPrimitiveValue: reportURL forKey: @"reportURL"];
                                                else
                                                    [study setPrimitiveValue: 0L forKey: @"reportURL"];
                                                [study didChangeValueForKey: @"reportURL"];
                                            }
                                        }
                                    }
                                    
                                    [addedImageObjects addObject:image];
                                    
                                    NSMutableArray* addedImagesForImageCreator = [addedImagesPerCreatorUID objectForKey:imagePrivateInformationCreatorUID];
                                    if (!addedImagesForImageCreator)
                                        [addedImagesPerCreatorUID setObject:(addedImagesForImageCreator = [NSMutableArray array]) forKey:imagePrivateInformationCreatorUID];
                                    
                                    [addedImagesForImageCreator addObject:image];
                                    
                                    
                                    if (DICOMSR == NO && [curDict valueForKey:@"album"] !=nil)
                                    {
                                        NSArray* albumArray = self.albums;
                                        
                                        DicomAlbum* album = NULL;
                                        for (album in albumArray)
                                        {
                                            if ([album.name isEqualToString:[curDict valueForKey:@"album"]])
                                                break;
                                        }
                                        
                                        if (album == nil)
                                        {
                                            
                                            for (album in albumArray)
                                            {
                                                if ([album.name isEqualToString:@"other"])
                                                    break;
                                            }
                                            
                                            if (album == nil)
                                            {
                                                album = [NSEntityDescription insertNewObjectForEntityForName:@"Album" inManagedObjectContext: self.managedObjectContext];
                                                [album setValue:@"other" forKey:@"name"];
                                                
                                                [NSNotificationCenter.defaultCenter postNotificationName:O2DatabaseInvalidateAlbumsCacheNotification object:self userInfo:nil];
                                            }
                                        }
                                        
                                        // add the file to the album
                                        if ( [[album valueForKey:@"smartAlbum"] boolValue] == NO)
                                        {
                                            NSMutableSet *studies = [album mutableSetValueForKey: @"studies"];
                                            [studies addObject: [image valueForKeyPath:@"series.study"]];
                                            [[image valueForKeyPath:@"series.study"] archiveAnnotationsAsDICOMSR];
                                        }
                                    }
                                }
                                else
                                {
                                    if (DICOMSR == NO && originalDatesAdded == nil)
                                    {
                                        [seriesTable setValue:today forKey:@"dateAdded"];
                                        study.dateAdded = today;
                                    }
                                }
                            }
                        }
                    }
                    else
                    {
                        // This file was not readable -> If it is located in the DATABASE folder, we have to delete it or to move it to the 'NOT READABLE' folder
                        if (dataDirPath && [newFile hasPrefix: dataDirPath])
                        {
                            NSLog(@"**** Unreadable file: %@", newFile);
                            
                            if ( DELETEFILELISTENER)
                            {
                                [[NSFileManager defaultManager] removeItemAtPath: newFile error:NULL];
                            }
                            else
                            {
                                if ([[NSFileManager defaultManager] moveItemAtPath: newFile toPath:[errorsDirPath stringByAppendingPathComponent: [newFile lastPathComponent]]  error:NULL] == NO)
                                    [[NSFileManager defaultManager] removeItemAtPath: newFile error:NULL];
                            }
                        }
                    }
                }
                @catch (NSException* e)
                {
                    N2LogExceptionWithStackTrace(e);
                }
            }
        }
        
        [studiesArrayStudyInstanceUID release];
        [studiesArray release];
        
        NSTimeInterval importObjectsEndTime = [NSDate timeIntervalSinceReferenceDate];

        for (DicomStudy* study in modifiedStudiesArray)
        {
            // Compute no of images in studies/series
            [study noFiles];
            // Reapply annotations from DICOMSR file
            [study reapplyAnnotationsFromDICOMSR];
        }

        NSTimeInterval studyRefreshEndTime = [NSDate timeIntervalSinceReferenceDate];
        
        thread.status = NSLocalizedString(@"Synchronizing database...", nil);
        thread.progress = -1;
        
        if( protectionAgainstReentry == NO)
        {
            protectionAgainstReentry = YES;
            [self.managedObjectContext save:NULL];
            protectionAgainstReentry = NO;
        }

        NSLog(@"DICOM import: added %lu dictionaries in %.3f s, refreshed %lu studies in %.3f s, saved in %.3f s, total %.3f s",
              (unsigned long)dicomFilesArray.count,
              importObjectsEndTime - addFilesStartTime,
              (unsigned long)modifiedStudiesArray.count,
              studyRefreshEndTime - importObjectsEndTime,
              [NSDate timeIntervalSinceReferenceDate] - studyRefreshEndTime,
              [NSDate timeIntervalSinceReferenceDate] - addFilesStartTime);
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }

    [roiSRReferenceImagesByReference release];
    
    @try
    {
        thread.progress = -1;
        
        NSString* notificationString = nil;
        NSString* notificationStringNewStudy = nil;
        
        @try
        {
            NSAutoreleasePool* pool = [NSAutoreleasePool new];
            @try {
                if( returnArray)
                {
                    NSMutableDictionary *earlyImportInfo = [NSMutableDictionary dictionaryWithObjectsAndKeys: addedImageObjects, OsirixAddToDBNotificationImagesArray, addedImagesPerCreatorUID, OsirixAddToDBNotificationImagesPerAETDictionary, nil];
                    HorosIncomingImportTrace *trace = HorosCurrentIncomingTrace();
                    if (trace) {
                        [earlyImportInfo setObject:trace forKey:HorosIncomingTraceKey];
                        [earlyImportInfo setObject:@(CACurrentMediaTime()) forKey:HorosIncomingNotificationTimeKey];
                    }
                    [NSNotificationCenter.defaultCenter postNotificationName:_O2AddToDBAnywayNotification object:self userInfo:earlyImportInfo];
                    
                    [NSNotificationCenter.defaultCenter postNotificationName:_O2AddToDBAnywayCompleteNotification object:self userInfo:[NSDictionary dictionaryWithObjectsAndKeys:completeAddedImageObjects, OsirixAddToDBNotificationImagesArray, completeAddedImagesPerCreatorUID, OsirixAddToDBNotificationImagesPerAETDictionary, nil]];
                }
                
                if (postNotifications)
                {
                    if( newStudy)
                    {
                        [NSNotificationCenter.defaultCenter postNotificationOnMainThreadName:OsirixAddNewStudiesDBNotification object:self userInfo: [NSDictionary dictionaryWithObject:newStudies forKey: OsirixAddToDBNotificationImagesArray]];
                    }
                    
                    NSMutableDictionary *importInfo = [NSMutableDictionary dictionaryWithObjectsAndKeys: addedImageObjects, OsirixAddToDBNotificationImagesArray, addedImagesPerCreatorUID, OsirixAddToDBNotificationImagesPerAETDictionary, nil];
                    HorosIncomingImportTrace *trace = HorosCurrentIncomingTrace();
                    if (trace) {
                        [importInfo setObject:trace forKey:HorosIncomingTraceKey];
                        [importInfo setObject:@(CACurrentMediaTime()) forKey:HorosIncomingNotificationTimeKey];
                        [trace record:@"notification_enqueued" since:trace.started count:addedImageObjects.count];
                    }
                    [NSNotificationCenter.defaultCenter postNotificationOnMainThreadName:OsirixAddToDBNotification object:self userInfo:importInfo];
                    
                    [NSNotificationCenter.defaultCenter postNotificationOnMainThreadName:OsirixAddToDBCompleteNotification object:self userInfo:[NSDictionary dictionaryWithObjectsAndKeys: completeAddedImageObjects, OsirixAddToDBNotificationImagesArray, completeAddedImagesPerCreatorUID, OsirixAddToDBNotificationImagesPerAETDictionary, nil]];
                }
            } @catch (NSException* e) {
                N2LogExceptionWithStackTrace(e);
            } @finally {
                [pool release];
            }
            
            if (postNotifications)
            {
                if ([addedImageObjects count] > 0 && generatedByOsiriX == NO)
                {
                    notificationString = [NSString stringWithFormat:NSLocalizedString(@"Patient: %@\r%@ to the database", nil), [[addedImageObjects objectAtIndex:0] valueForKeyPath:@"series.study.name"], N2LocalizedSingularPluralCount(addedImageObjects.count, NSLocalizedString(@"image added", nil), NSLocalizedString(@"images added", nil))];
                    notificationStringNewStudy = [NSString stringWithFormat:NSLocalizedString(@"%@\r%@", nil), [[addedImageObjects objectAtIndex:0] valueForKeyPath:@"series.study.name"], [[addedImageObjects objectAtIndex:0] valueForKeyPath:@"series.study.studyName"]];
                }
            }
            if (self.isLocal && returnArray && [[NSUserDefaults standardUserDefaults] boolForKey: @"AUTOROUTINGACTIVATED"] && [self allowAutoroutingWithPostNotifications:postNotifications rereadExistingItems:rereadExistingItems])
                [self alertToApplyRoutingRules:nil toImages:addedImageObjects];
        }
        @catch( NSException *ne)
        {
            N2LogExceptionWithStackTrace(ne);
        }
        
        self.timeOfLastModification = [NSDate timeIntervalSinceReferenceDate];
        if (postNotifications)
        {
            if (notificationString)
                [self performSelectorOnMainThread:@selector(_notificationImagesAdded:) withObject:notificationString waitUntilDone:NO];
            
            if (newStudy && notificationStringNewStudy)
                [self performSelectorOnMainThread:@selector(_notificationNewStudy:) withObject:notificationStringNewStudy waitUntilDone:NO];
        }
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    [pool release];
    
    return [addedImageObjects valueForKey:@"objectID"];
}

-(void)_notify:(NSArray*)args
{
    [NSNotificationCenter.defaultCenter postNotificationName:[args objectAtIndex:0] object:[args objectAtIndex:1] userInfo:[args objectAtIndex:2]];
}

-(void)copyFilesThread:(NSDictionary*)dict
{
    HorosActivityScope activity;
    @autoreleasepool
    {
        NSOperationQueue* queue = [[[NSOperationQueue alloc] init] autorelease];
        [queue setMaxConcurrentOperationCount:1];
        
        BOOL onlyDICOM = [[dict objectForKey: @"onlyDICOM"] boolValue], copyFiles = [[dict objectForKey: @"copyFiles"] boolValue];
        BOOL mountedVolume = [[dict objectForKey: @"mountedVolume"] boolValue];
        BOOL preserveFileInputOrder = [[dict objectForKey: @"preserveFileInputOrder"] boolValue];
        NSDictionary *dicomDictionariesByPath = [dict objectForKey: @"dicomDictionariesByPath"];
        NSSet *dicomdirReferencedPaths = [dict objectForKey:@"dicomdirReferencedPaths"];
        __block BOOL studySelected = NO;
        NSArray *filesInput = [dict objectForKey: @"filesInput"];
        // Folder imports may not supply mountedVolume. Detect optical filesystems once
        // per volume, without scanning the disc again or querying AppKit from this worker.
        NSMutableSet *opticalVolumes = [NSMutableSet set];
        NSMutableSet *checkedVolumes = [NSMutableSet set];
        for (NSString *path in filesInput)
        {
            NSArray *components = path.pathComponents;
            if (components.count < 3 || ![components[1] isEqualToString:@"Volumes"])
                continue;
            NSString *volume = [NSString pathWithComponents:[components subarrayWithRange:NSMakeRange(0, 3)]];
            if ([checkedVolumes containsObject:volume]) continue;
            [checkedVolumes addObject:volume];
            struct statfs info;
            if (statfs(volume.fileSystemRepresentation, &info) == 0 &&
                (strcmp(info.f_fstypename, "cd9660") == 0 || strcmp(info.f_fstypename, "udf") == 0))
                [opticalVolumes addObject:volume];
        }
        mountedVolume |= opticalVolumes.count > 0;
        BOOL preferLargerIndexingBatches = copyFiles && mountedVolume;
        // DICOMDIR references and recursive enumeration can include the same path.
        filesInput = [[NSOrderedSet orderedSetWithArray:filesInput] array];
        if( preserveFileInputOrder == NO)
            filesInput = [filesInput sortedArrayUsingSelector:@selector(compare:)]; // sorting the array should make the data access faster on optical media
        if( mountedVolume && preserveFileInputOrder == NO)
            filesInput = [filesInput sortedArrayUsingSelector:@selector(localizedStandardCompare:)];

        NSString *confirmedDataDirPath = nil;
        NSMutableSet *confirmedSubFolderPaths = nil;
        if( preferLargerIndexingBatches)
        {
            confirmedDataDirPath = [NSFileManager.defaultManager confirmNoIndexDirectoryAtPath:self.dataDirPath];
            confirmedSubFolderPaths = [NSMutableSet set];
        }
        
        for( int i = 0; i < [filesInput count];)
        {
            if ([[NSThread currentThread] isCancelled]) break;
            
            @autoreleasepool
            {
                @try
                {
                    NSMutableArray *copiedFiles = [NSMutableArray array];
                    NSMutableArray *copiedDicomDictionaries = [NSMutableArray array];
                    NSTimeInterval lastGUIUpdate = 0;
                    NSTimeInterval batchStart = [NSDate timeIntervalSinceReferenceDate];
                    NSTimeInterval batchMaxSeconds = preferLargerIndexingBatches ? 60.0 : 5.0;
                    NSUInteger batchFileLimit = preferLargerIndexingBatches ? 200 : NSUIntegerMax;
                    
                    for( ; i < [filesInput count]; i++)
                    {
                        if ([[NSThread currentThread] isCancelled]) break;
                        
                        if( [NSDate timeIntervalSinceReferenceDate] - lastGUIUpdate > 1)
                        {
                            lastGUIUpdate = [NSDate timeIntervalSinceReferenceDate];
                            
                            [NSThread currentThread].status = N2LocalizedSingularPluralCount((long)filesInput.count-i, NSLocalizedString(@"file left", nil), NSLocalizedString(@"files left", nil));
                            [NSThread currentThread].progress = float(i)/filesInput.count;
                        }
                        
                        NSString *srcPath = [filesInput objectAtIndex: i], *dstPath = nil;
                        BOOL opticalSource = NO;
                        for (NSString *volume in opticalVolumes)
                            if ([srcPath hasPrefix:[volume stringByAppendingString:@"/"]])
                            {
                                opticalSource = YES;
                                break;
                            }
                        // Test before copying, not after: bundled viewers can dwarf the images.
                        // Use DICOM content, not extensions, so SR/PDF and extensionless files survive.
                        if (copyFiles && opticalSource &&
                            ([srcPath.lastPathComponent.uppercaseString isEqualToString:@"DICOMDIR"] ||
                             [srcPath.lastPathComponent.uppercaseString isEqualToString:@"DICOMDIR."] ||
                             (![dicomDictionariesByPath objectForKey:srcPath.stringByStandardizingPath] &&
                              ![dicomdirReferencedPaths containsObject:srcPath] &&
                              !HorosIsDICOMCopyCandidate(srcPath))))
                            continue;
                        
                        if( copyFiles)
                        {
                            NSString *extension = [srcPath pathExtension];
                            
                            if( [extension isEqualToString:@""])
                                extension = @"dcm";
                            
                            if( [extension length] > 4 || [extension length] < 3)
                                extension = @"dcm";
                            
                            if( confirmedDataDirPath)
                                dstPath = [self uniquePathForNewDataFileWithExtension:extension confirmedDataDirPath:confirmedDataDirPath confirmedSubFolderPaths:confirmedSubFolderPaths];
                            else
                                dstPath = [self uniquePathForNewDataFileWithExtension:extension];
                            
                            try
                            {
                                @try
                                {
                                    static NSString *oneCopyAtATime = @"oneCopyAtATime";
                                    @synchronized( oneCopyAtATime)
                                    {
                                        NSError *copyError = nil;
                                        BOOL copied = NO;
                                        if( mountedVolume)
                                        {
                                            int fastCopyErrno = 0;
                                            copied = HorosCopyFileDataWithLargeBuffer([srcPath fileSystemRepresentation], [dstPath fileSystemRepresentation], &fastCopyErrno);
                                            if( copied == NO)
                                            {
                                                [[NSFileManager defaultManager] removeItemAtPath: dstPath error: nil];
                                                copied = (copyfile([srcPath fileSystemRepresentation], [dstPath fileSystemRepresentation], NULL, COPYFILE_DATA) == 0);
                                            }
                                            if( copied == NO && fastCopyErrno)
                                                copyError = [NSError errorWithDomain:NSPOSIXErrorDomain code:fastCopyErrno userInfo:nil];
                                        }

                                        if( copied == NO)
                                        {
                                            copied = [[NSFileManager defaultManager] copyItemAtPath: srcPath toPath: dstPath error: &copyError];
                                        }

                                        if( copied == NO && mountedVolume)
                                        {
                                            NSTask *t = HorosLaunchTaskAtPath(@"/bin/cp", @[srcPath, dstPath]);
                                            [t waitUntilExit];
                                            copied = ([t terminationStatus] == 0);
                                        }

                                        if( copied == NO)
                                            NSLog( @"***** copyItemAtPath %@ failed: %@", srcPath, copyError);

                                        if( copied || [[NSFileManager defaultManager] fileExistsAtPath: dstPath])
                                        {
                                            if( [extension isEqualToString: @"dcm"] == NO)
                                            {
                                                if([DicomFile isDICOMFile:dstPath])
                                                {
                                                    NSString *newPathExtension = [[dstPath stringByDeletingPathExtension] stringByAppendingPathExtension: @"dcm"];
                                                    [[NSFileManager defaultManager] moveItemAtPath: dstPath toPath: newPathExtension error: nil];
                                                    dstPath = newPathExtension;
                                                }
                                            }
                                            
                                            [copiedFiles addObject: dstPath];

                                            NSDictionary *dicomDictionary = [dicomDictionariesByPath objectForKey:[srcPath stringByStandardizingPath]];
                                            if( dicomDictionary)
                                            {
                                                NSMutableDictionary *copiedDicomDictionary = [[dicomDictionary mutableCopy] autorelease];
                                                [copiedDicomDictionary setObject:dstPath forKey:@"filePath"];
                                                [copiedDicomDictionaries addObject:copiedDicomDictionary];
                                            }
                                        }
                                    }
                                }
                                @catch (NSException *exception)
                                {
                                    N2LogException( exception);
                                }
                            }
                            catch (...)
                            {
                                N2LogStackTrace( @"C++ exception");
                            }
                        }
                        else
                        {
                            if( [[NSFileManager defaultManager] fileExistsAtPath: srcPath])
                            {
                                if( mountedVolume == NO)
                                {
                                    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"validateFilesBeforeImporting"]) // mountedVolume : it's too slow to test the files now from a CD
                                    {
                                        // Pre-load for faster validating
                                        /*NSData *d =*/ [NSData dataWithContentsOfFile: srcPath];
                                    }
                                }
                                [copiedFiles addObject: srcPath];
                            }
                        }
                        
                        if ([NSThread currentThread].isCancelled)
                            break;

                        if( copiedFiles.count >= batchFileLimit || [NSDate timeIntervalSinceReferenceDate] - batchStart >= batchMaxSeconds)
                        {
                            i++;
                            break;
                        }
                    }

                    if( copiedFiles.count == 0)
                        continue;
                    
                    [queue addOperationWithBlock:^{
                        NSThread* thread = [NSThread currentThread];
                        thread.name = NSLocalizedString(@"Adding files...", nil);
                        [[ThreadsManager defaultManager] addThreadAndStart:thread];
                        @try
                        {
                        BOOL succeed = YES;
                        
                        thread.status = NSLocalizedString(@"Validating the files...", nil);
                        if( [[NSUserDefaults standardUserDefaults] boolForKey: @"validateFilesBeforeImporting"] && mountedVolume == NO) // mountedVolume : it's too slow to test the files now from a CD
                            succeed = [DicomDatabase testFiles: copiedFiles];
                        
                        NSArray *objects = nil;
                        
                        if( succeed)
                        {
                            thread.status = NSLocalizedString(@"Indexing the files...", nil);
                            
                            DicomDatabase *idatabase = self.isMainDatabase? self.independentDatabase : [self.mainDatabase independentDatabase];

                            if( copiedDicomDictionaries.count == copiedFiles.count && copiedDicomDictionaries.count > 0)
                                objects = [idatabase addFilesDescribedInDictionaries:copiedDicomDictionaries postNotifications:YES rereadExistingItems:YES generatedByOsiriX:NO importedFiles:YES returnArray:YES];
                            else
                                objects = [idatabase addFilesAtPaths:copiedFiles postNotifications:YES dicomOnly:onlyDICOM rereadExistingItems:YES generatedByOsiriX:NO importedFiles:YES returnArray:YES];
                            
                            DicomDatabase* mdatabase = self.isMainDatabase? self : self.mainDatabase;
                            if( [[BrowserController currentBrowser] database] == mdatabase && [[dict objectForKey:@"addToAlbum"] boolValue])
                            {
                                N2PerformManagedObjectContextBlockAndWait(idatabase.managedObjectContext, ^{
                                    NSManagedObjectID *iAlbum = [[BrowserController currentBrowser] currentAlbumID:idatabase];
                                    if( iAlbum)
                                    {
                                        DicomAlbum *album = [idatabase objectWithID:iAlbum];
                                        NSMutableSet *studies = [album mutableSetValueForKey:@"studies"];

                                        BOOL change = NO;
                                        for( DicomImage* mobject in [idatabase objectsWithIDs:objects])
                                        {
                                            DicomStudy* study = [mobject valueForKeyPath:@"series.study"];
                                            if( study && [studies containsObject:study] == NO)
                                            {
                                                change = YES;
                                                [studies addObject:study];
                                            }
                                        }

                                        if( change)
                                            [idatabase save];
                                    }
                                });
                            }
                            
                        }
                        else if( copyFiles)
                        {
                            for( NSString * f in copiedFiles)
                                [[NSFileManager defaultManager]removeItemAtPath: f error: nil];
                        }
                        
                        if ([objects count])
                        {
                            @try
                            {
                                BrowserController* bc = [BrowserController currentBrowser];
                                
                                @try
                                {
                                    if( studySelected == NO)
                                    {
                                        studySelected = YES;
                                        if ([[dict objectForKey:@"selectStudy"] boolValue])
                                            [bc performSelectorOnMainThread:@selector(selectStudyWithObjectID:) withObject: [objects objectAtIndex:0] waitUntilDone:NO];
                                    }
                                }
                                @catch (NSException *e) {
                                    N2LogExceptionWithStackTrace(e);
                                }
                                
                            } @catch (NSException* e) {
                                N2LogExceptionWithStackTrace(e);
                            }
                        }
                        }
                        @finally
                        {
                            [[ThreadsManager defaultManager] removeThread:thread]; // NSOperationQueue threads are recycled after block execution.
                        }
                    }];
                    
                    if( [NSThread currentThread].isCancelled)
                        break;
                }
                @catch (NSException * e)
                {
                    N2LogExceptionWithStackTrace(e);
                }
            }
        }
        
        if (queue.operationCount) {
            [NSThread currentThread].status = NSLocalizedString(@"Waiting for subtasks to complete...", nil);
            while (queue.operationCount)
            {
                [NSThread sleepForTimeInterval:0.05];
                
                
                if( [[NSThread currentThread] isCancelled])
                    [queue cancelAllOperations];
            }
        }
        
        if( [[dict objectForKey: @"ejectCDDVD"] boolValue] == YES && copyFiles == YES)
        {
            if( [[NSUserDefaults standardUserDefaults] boolForKey: @"EJECTCDDVD"])
                [[NSWorkspace sharedWorkspace] unmountAndEjectDeviceAtPath: [filesInput objectAtIndex:0]];
        }
    }
}


-(void)_notificationImagesAdded:(NSString*)message {
    [AppController.sharedAppController notificationTitle:NSLocalizedString(@"Incoming Files", nil) description:message name:@"newfiles"];
}

-(void)_notificationNewStudy:(NSString*)message {
    [AppController.sharedAppController notificationTitle:NSLocalizedString(@"New Study", nil) description:message name:@"newstudy"];
}

-(BOOL) hasFilesToImport
{
    NSDirectoryEnumerator *enumer = [NSFileManager.defaultManager enumeratorAtPath:self.incomingDirPath limitTo:-1];
    
    if( [enumer nextObject])
        return YES;
    
    return NO;
}

-(NSInteger)importFilesFromIncomingDir
{
    return [self importFilesFromIncomingDir: @NO];
}

-(NSInteger)importFilesFromIncomingDir: (NSNumber*) showGUI
{
    return [self importFilesFromIncomingDir: showGUI
                listenerCompressionSettings: [[NSUserDefaults standardUserDefaults] integerForKey: @"ListenerCompressionSettings"]];
}

-(NSInteger)importFilesFromIncomingDir: (NSNumber*) showGUI
           listenerCompressionSettings: (int) listenerCompressionSettings
{
    __block NSInteger result = 0;
    HorosIncomingImportTrace *trace = HorosCurrentIncomingTrace();
    NSNumber *interactive = [[NSThread currentThread].threadDictionary objectForKey:HorosIncomingInteractiveKey];
    CFTimeInterval contextQueued = CACurrentMediaTime();
    N2PerformManagedObjectContextBlockAndWait(self.managedObjectContext, ^{
        NSMutableDictionary *threadInfo = [NSThread currentThread].threadDictionary;
        id previousTrace = [[threadInfo objectForKey:HorosIncomingTraceKey] retain];
        id previousInteractive = [[threadInfo objectForKey:HorosIncomingInteractiveKey] retain];
        if (trace) [threadInfo setObject:trace forKey:HorosIncomingTraceKey];
        if (interactive) [threadInfo setObject:interactive forKey:HorosIncomingInteractiveKey];
        [trace record:@"context_queue" since:contextQueued count:0];
        @try {
            result = [self importFilesFromIncomingDirOnContextQueue:showGUI listenerCompressionSettings:listenerCompressionSettings];
        } @finally {
            [threadInfo removeObjectForKey:HorosIncomingTraceKey];
            [threadInfo removeObjectForKey:HorosIncomingInteractiveKey];
            if (previousTrace) [threadInfo setObject:previousTrace forKey:HorosIncomingTraceKey];
            if (previousInteractive) [threadInfo setObject:previousInteractive forKey:HorosIncomingInteractiveKey];
            [previousTrace release];
            [previousInteractive release];
        }
    });
    return result;
}

-(NSInteger)importFilesFromIncomingDirOnContextQueue:(NSNumber*)showGUI listenerCompressionSettings:(int)listenerCompressionSettings
{
    NSMutableArray* compressedPathArray = [NSMutableArray array];
    NSThread* thread = [NSThread currentThread];
    NSUInteger addedFilesCount = 0;
    BOOL activityFeedbackShown = NO;
    HorosIncomingImportTrace *trace = HorosCurrentIncomingTrace();
    BOOL interactive = [[[NSThread currentThread].threadDictionary objectForKey:HorosIncomingInteractiveKey] boolValue] || [self hasInteractiveIncomingImport];
    CFTimeInterval stageStarted = CACurrentMediaTime();
    
    [NSFileManager.defaultManager confirmNoIndexDirectoryAtPath:self.decompressionDirPath];
    
    [_importFilesFromIncomingDirLock lock];
    [trace record:@"import_lock" since:stageStarted count:0];
    stageStarted = CACurrentMediaTime();
    N2DirectoryEnumerator *enumer = nil;
    @try {
        if ([self isFileSystemFreeSizeLimitReached]) {
            [self cleanForFreeSpace];
            if ([self isFileSystemFreeSizeLimitReached]) {
                NSLog(@"Database storage is full or unavailable at %@; importing is paused", self.dataDirPath);
                return 0;
            }
        }
        
        NSMutableArray *filesArray = [NSMutableArray array];
        NSMutableDictionary *preparedResults = [NSMutableDictionary dictionary];
        HorosDICOMImportMetadataParser *metadataParser = [[[HorosDICOMImportMetadataParser alloc] init] autorelease];
        
        [[NSFileManager defaultManager] confirmNoIndexDirectoryAtPath:self.dataDirPath];
        [trace record:@"disk_preflight" since:stageStarted count:0];
        
        int maxNumberOfFiles = [[NSUserDefaults standardUserDefaults] integerForKey:@"maxNumberOfFilesForCheckIncoming"];
        if (maxNumberOfFiles < 100) maxNumberOfFiles = 100;
        if (maxNumberOfFiles > 30000) maxNumberOfFiles = 30000;

        NSUInteger minBatchSize = MIN(HorosIncomingImportMinBatchSize(), (NSUInteger)maxNumberOfFiles);
        NSTimeInterval coalescingDelay = HorosIncomingImportCoalescingDelay();
        stageStarted = CACurrentMediaTime();
        if (showGUI.boolValue && !interactive && coalescingDelay > 0 && minBatchSize > 1)
        {
            NSTimeInterval coalescingStart = [NSDate timeIntervalSinceReferenceDate];
            NSTimeInterval lastGrowthTime = coalescingStart;
            NSUInteger lastPendingCount = 0;

            while (thread.isCancelled == NO)
            {
                // A view request can arrive while an ordinary import is already coalescing.
                if ([self hasInteractiveIncomingImport]) {
                    interactive = YES;
                    break;
                }
                NSUInteger pendingCount = HorosIncomingDirectoryPendingFileCount(self.incomingDirPath, minBatchSize);
                NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];

                if (pendingCount >= minBatchSize)
                    break;

                if (pendingCount != lastPendingCount)
                {
                    lastPendingCount = pendingCount;
                    lastGrowthTime = now;
                }

                if (pendingCount > 0 && now - lastGrowthTime >= coalescingDelay)
                    break;

                if (pendingCount == 0 && now - coalescingStart >= 0.5)
                    break;

                if (now - coalescingStart >= coalescingDelay * 4)
                    break;

                [NSThread sleepForTimeInterval:0.1];
            }
        }
        [trace record:@"coalescing" since:stageStarted count:0];

        // Publish a useful first batch promptly, then drain the rest without a quiet-period wait.
        if (interactive) maxNumberOfFiles = MIN(maxNumberOfFiles, 64);
        NSTimeInterval batchTimeLimit = interactive ? 0.05 : MAX(0.1, [[NSUserDefaults standardUserDefaults] integerForKey:@"LISTENERCHECKINTERVAL"] * 3);
        stageStarted = CACurrentMediaTime();

        enumer = [NSFileManager.defaultManager enumeratorAtPath:self.incomingDirPath limitTo:-1];
        
        NSString *pathname;
        
        NSTimeInterval startTime = [NSDate timeIntervalSinceReferenceDate];
        NSTimeInterval start = startTime;
        CFTimeInterval classificationTime = 0, pathAllocationTime = 0, relocationTime = 0, metadataPreparationTime = 0;
        
        while([filesArray count] < maxNumberOfFiles &&
              (filesArray.count == 0 || [NSDate timeIntervalSinceReferenceDate]-startTime < batchTimeLimit)
              && (pathname = [enumer nextObject]))
        {
            if (thread.isCancelled)
                return 0;
            
            NSString *srcPath = [self.incomingDirPath stringByAppendingPathComponent:pathname];
            NSString *originalPath = srcPath;
            NSString *lastPathComponent = [srcPath lastPathComponent];
            
            if ([[lastPathComponent uppercaseString] isEqualToString:@".DS_STORE"])
            {
                [[NSFileManager defaultManager] removeItemAtPath: srcPath error: nil];
                continue;
            }
            
            if ([[lastPathComponent uppercaseString] isEqualToString:@"__MACOSX"])
            {
                [[NSFileManager defaultManager] removeItemAtPath: srcPath error: nil];
                continue;
            }
            
            
            if ([lastPathComponent length] > 0 && [lastPathComponent characterAtIndex: 0] == '.')
            {
                // delete old files starting with '.'
                struct stat st;
                if ([enumer stat:&st] == 0)
                {
                    NSDate* date = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
                    if( date && [date timeIntervalSinceNow] < -60*60*24)
                    {
                        NSLog(@"deleting old incoming file %@ (date modified: %@)", srcPath, date);
                        if (srcPath)
                            [[NSFileManager defaultManager] removeItemAtPath: srcPath error: nil];
                    }
                }
                
                continue; // don't handle this file, it's probably a busy file
            }
            
            NSString * originalSrcPath = srcPath;
            srcPath = [srcPath stringByResolvingSymlinksAndAliases];
            BOOL isAlias = ![srcPath isEqualToString:originalSrcPath];
            
            if( filesArray.count && !activityFeedbackShown && showGUI.boolValue) {
                [ThreadsManager.defaultManager addThreadAndStart:thread];
                activityFeedbackShown = YES;
            }
            
            // Imported files may be read-only (for example, on a CD); do not require writability.
            {
                NSDictionary *fattrs = [enumer fileAttributes];	//[[NSFileManager defaultManager] fileAttributesAtPath:srcPath traverseLink: YES];
                
                if ([[fattrs objectForKey:NSFileBusy] boolValue])
                    continue;
                
                if ([[fattrs objectForKey:NSFileType] isEqualToString: NSFileTypeDirectory])
                {
                    // if alias assume nested folders should stay
                    if (!isAlias) { // Is this directory empty?? If yes, delete it!
                        BOOL dirContainsStuff = ([[[NSFileManager defaultManager] enumeratorAtPath:srcPath filesOnly:NO] nextObject] != nil);
                        
                        if (!dirContainsStuff)
                            [[NSFileManager defaultManager] removeItemAtPath:srcPath error:NULL];
                    }
                }
                else if ([[fattrs objectForKey:NSFileSize] longLongValue] > 0)
                {
                    //=======================
                    // Multipart DICOM response import
                    //=======================
                    
                    //if file not available for reading, do nothing
                    NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:srcPath];
                    if (file)
                    {
#define MULTIPART_DICOM_HEADER_SIZE 0x500
                        BOOL dicomFileCreated=NO;
                        NSMutableData *data = [NSMutableData data];
                        [data appendData:[file readDataOfLength:MULTIPART_DICOM_HEADER_SIZE]];
                        
                        if( data.length >= MULTIPART_DICOM_HEADER_SIZE)
                        {
                            NSData *applicationDicom = [@"application/dicom;" dataUsingEncoding:NSASCIIStringEncoding];
                            NSRange applicationDicomRange  = [data rangeOfData:applicationDicom options:0 range:NSMakeRange(0, MULTIPART_DICOM_HEADER_SIZE)];
                            if (applicationDicomRange.location != NSNotFound)
                            {
                                //read the rest of file
                                [data appendData:[file readDataToEndOfFile]];
                                NSUInteger dataLength = [data length];
                                
                                /*
                                 find the mime multipart boundary.
                                 ================================
                                 
                                 [preamble CRLF]
                                 
                                 --boundary transport-padding CRLF
                                 
                                 CRLF --boundary transport-padding CRLF
                                 1. body-part
                                 
                                 CRLF --boundary transport-padding CRLF
                                 2. body-part
                                 
                                 CRLF --boundary transport-padding CRLF
                                 3. body-part
                                 
                                 CRLF --boundary-- transport-padding
                                 [CRLF epilogue]
                                 
                                 ---
                                 
                                 We assume that neither the eventual preamble nor the boundary contain "--"
                                 */
                                
                                unsigned short dash = 0x2D2D;
                                NSData *dashData =[NSData dataWithBytes:&dash length:2];
                                NSRange boundaryRange = [data rangeOfData:dashData options:0 range:NSMakeRange(0, dataLength)];
                                NSUInteger lastBoundaryLocation = boundaryRange.location;
                                if ((lastBoundaryLocation != NSNotFound) && (lastBoundaryLocation < dataLength - 75))
                                {
                                    unsigned short CRLF = 0x0A0D;
                                    NSData *CRLFData =[NSData dataWithBytes:&CRLF length:2];
                                    NSRange firstBoundaryCRLFRange = [data rangeOfData:CRLFData options:0 range:NSMakeRange(boundaryRange.location, 75)];
                                    if (firstBoundaryCRLFRange.location != NSNotFound)
                                    {
                                        NSData *boundaryData = [data subdataWithRange:NSMakeRange(lastBoundaryLocation, firstBoundaryCRLFRange.location - lastBoundaryLocation)];
                                        NSUInteger boundaryLength=[boundaryData length];
                                        NSData *DICMData = [@"DICM" dataUsingEncoding:NSASCIIStringEncoding];
                                        NSRange DICMRange;
                                        NSRange dataRange;
                                        NSUInteger datasetOffset;
                                        while (lastBoundaryLocation < dataLength)
                                        {
                                            dataRange.location = lastBoundaryLocation;
                                            dataRange.length   = dataLength-lastBoundaryLocation;
                                            applicationDicomRange = [data rangeOfData:applicationDicom options:0 range:dataRange];
                                            if (applicationDicomRange.location==NSNotFound) lastBoundaryLocation = dataLength;
                                            else
                                            {
                                                DICMRange = [data rangeOfData:DICMData options:0 range:dataRange];
                                                if (DICMRange.location==NSNotFound) lastBoundaryLocation = dataLength;
                                                else
                                                {
                                                    
                                                    boundaryRange = [data rangeOfData:boundaryData options:0 range:NSMakeRange(lastBoundaryLocation+boundaryLength, dataLength - lastBoundaryLocation - boundaryLength)];
                                                    if (boundaryRange.location != NSNotFound) lastBoundaryLocation = dataLength;
                                                    if ((DICMRange.location > applicationDicomRange.location) && (boundaryRange.location > DICMRange.location))
                                                    {
                                                        //write dicom file
                                                        datasetOffset=DICMRange.location - 128;
                                                        dicomFileCreated=[[data subdataWithRange:NSMakeRange(datasetOffset,boundaryRange.location - 2 - datasetOffset)]writeToFile:[self.incomingDirPath stringByAppendingPathComponent:[[NSUUID UUID]UUIDString]] atomically:NO];
                                                    }
                                                    lastBoundaryLocation=boundaryRange.location;
                                                }
                                            }
                                        }
                                    }
                                }
                                
                            }
                        }
                        [file closeFile];
                        if (dicomFileCreated)[[NSFileManager defaultManager] removeItemAtPath:srcPath error:NULL];
                        
                    }
                    //===========================
                    // End multipart DICOM response import
                    //===========================
                    
                    
                    
                    if ([[srcPath pathExtension] isEqualToString: @"zip"] ||
                        [[srcPath pathExtension] isEqualToString: @"osirixzip"])
                    {
                        NSString *compressedPath = [self.decompressionDirPath stringByAppendingPathComponent: lastPathComponent];
                        [[NSFileManager defaultManager] moveItemAtPath:srcPath toPath:compressedPath error:NULL];
                        [compressedPathArray addObject: compressedPath];
                    }
                    else
                    {
                        BOOL isDicomFile, isJPEGCompressed, isImage;
                        NSString *dstPath = [self.dataDirPath stringByAppendingPathComponent: lastPathComponent];
                        
                        CFTimeInterval fileStageStarted = CACurrentMediaTime();
                        HorosDICOMImportInspection *inspection = [metadataParser inspectFileAtPath:srcPath];
                        @try {
                        if (inspection)
                        {
                            if (!inspection.sourceIsCurrent) continue;
                            isDicomFile = YES;
                            [DicomFile classifySOPClassUID:inspection.sopClassUID
                                        transferSyntaxUID:inspection.transferSyntaxUID
                                               compressed:&isJPEGCompressed image:&isImage];
                        }
                        else
                            isDicomFile = [DicomFile isDICOMFile:srcPath compressed:&isJPEGCompressed image:&isImage];
                        classificationTime += CACurrentMediaTime() - fileStageStarted;
                        
                        if (isDicomFile == YES)
                        {
                            fileStageStarted = CACurrentMediaTime();
                            if (isDicomFile && isImage)
                            {
                                if ((isJPEGCompressed == YES && listenerCompressionSettings == 1) ||    // Decompress
                                    (isJPEGCompressed == NO  && listenerCompressionSettings == 2        // Compress
                     && (inspection ? [DicomDatabase shouldCompressSOPClassUID:inspection.sopClassUID
                                                                   modality:inspection.modality rows:inspection.rows columns:inspection.columns
                                                             isEncapsulated:inspection.isEncapsulated]
                                    : [DicomDatabase fileNeedsDecompression:srcPath])
                                                                                                      ))
                                {
                                    NSString *compressedPath = [self.decompressionDirPath stringByAppendingPathComponent: lastPathComponent];
                                    [[NSFileManager defaultManager] moveItemAtPath:srcPath toPath:compressedPath error:NULL];
                                    [compressedPathArray addObject: compressedPath];
                                    continue;
                                }
                                
                                dstPath = [self uniquePathForNewDataFileWithExtension:@"dcm"];
                            }
                            else
                            {
                                dstPath = [self uniquePathForNewDataFileWithExtension:[[srcPath pathExtension] lowercaseString]];
                            }
                            
                            pathAllocationTime += CACurrentMediaTime() - fileStageStarted;
                            if (inspection && !inspection.sourceIsCurrent) continue;
                            fileStageStarted = CACurrentMediaTime();
                            BOOL result;
                            
                            if (isAlias)
                            {
                                result = [[NSFileManager defaultManager] copyItemAtPath:srcPath toPath: dstPath error:NULL];
                                [[NSFileManager defaultManager] removeItemAtPath:originalPath error:NULL];
                            }
                            else
                            {
                                result = [[NSFileManager defaultManager] moveItemAtPath:srcPath
                                                                                 toPath:dstPath
                                                                                  error:NULL];
                            }
                            
                            relocationTime += CACurrentMediaTime() - fileStageStarted;
                            if (result == YES)
                            {
                                [filesArray addObject:dstPath];
                                if (inspection)
                                {
                                    fileStageStarted = CACurrentMediaTime();
                                    [preparedResults setObject:[inspection metadataResultForFileAtPath:dstPath] forKey:dstPath];
                                    metadataPreparationTime += CACurrentMediaTime() - fileStageStarted;
                                }
                            }
                        }
                        else // DELETE or MOVE THIS UNKNOWN FILE ?
                        {
                            if ([[NSUserDefaults standardUserDefaults] boolForKey:@"DELETEFILELISTENER"])
                                [[NSFileManager defaultManager] removeItemAtPath:srcPath error:NULL];
                            else {
                                if (![NSFileManager.defaultManager moveItemAtPath:srcPath toPath:[self.errorsDirPath stringByAppendingPathComponent:lastPathComponent] error:NULL])
                                    [NSFileManager.defaultManager removeItemAtPath:srcPath error:NULL];
                            }
                        }
                        } @finally {
                            [inspection discard];
                        }
                    }
                }
            }
            
            if( [NSDate timeIntervalSinceReferenceDate] - start > 0.5)
            {
                thread.status =  N2LocalizedSingularPluralCount( filesArray.count, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil));
                start = [NSDate timeIntervalSinceReferenceDate];
            }
        }
        
        [trace record:@"scan_and_stage" since:stageStarted count:filesArray.count];
        [trace record:@"file_classification" duration:classificationTime count:filesArray.count];
        [trace record:@"path_allocation" duration:pathAllocationTime count:filesArray.count];
        [trace record:@"file_relocation" duration:relocationTime count:filesArray.count];
        [trace record:@"file_metadata_preparation" duration:metadataPreparationTime count:preparedResults.count];
        stageStarted = CACurrentMediaTime();
        if( filesArray.count)
            thread.status = N2LocalizedSingularPluralCount( filesArray.count, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil));
        
        if ([filesArray count] > 0)
        {
            
            thread.status = [NSString stringWithFormat:NSLocalizedString(@"Processing %@...", nil), N2LocalizedSingularPluralCount(filesArray.count, NSLocalizedString(@"file", nil),NSLocalizedString(@"files", nil))];
            
            NSArray* addedFiles = nil;
            if( thread.isCancelled == NO)
                addedFiles = [self addFilesAtPathsOnContextQueue:filesArray
                                 postNotifications: YES
                                          dicomOnly: [[NSUserDefaults standardUserDefaults] boolForKey: @"onlyDICOM"]
                                rereadExistingItems: NO
                                  generatedByOsiriX: NO
                                      importedFiles: YES
                                        returnArray:YES
                                 originalDatesAdded:nil
                                    preparedResults:preparedResults]; // these are IDs!
            
            addedFilesCount = addedFiles.count;
            [trace record:@"parse_add_save_notify" since:stageStarted count:addedFilesCount];
            
            if (!addedFiles) // Add failed.... Keep these files: move them back to the INCOMING folder and try again later....
            {
                NSString *dstPath;
                int x = 0;
                
                NSLog( @"------------ Move the files back to the incoming folder...");
                
                for( NSString *file in filesArray)
                {
                    do
                    {
                        dstPath = [self.incomingDirPath stringByAppendingPathComponent:[NSString stringWithFormat:@"%d", x]];
                        x++;
                    }
                    while( [[NSFileManager defaultManager] fileExistsAtPath:dstPath] == YES);
                    
                    [[NSFileManager defaultManager] moveItemAtPath: file toPath: dstPath error: NULL];
                }
            }
            
        }
        
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
        [_importFilesFromIncomingDirLock unlock];
        if (activityFeedbackShown)
        {
            [ThreadsManager.defaultManager removeThread:thread];
        }
    }
    
    if (enumer.nextObject) // there is more data
        [self initiateImportFilesFromIncomingDirUnlessAlreadyImporting];
    
    if ([compressedPathArray count] > 0) // there are files to compress/decompress in the decompression dir
    {
        if (listenerCompressionSettings == 1 || listenerCompressionSettings == 0) // decompress, listenerCompressionSettings == 0 for zip support!
        {
            
            @synchronized (_decompressQueue) {
                [_decompressQueue addObjectsFromArray:compressedPathArray];
            }
            
            [self kickstartCompressDecompress];
            
        }
        else if (listenerCompressionSettings == 2) // compress
        {
            
            @synchronized (_decompressQueue) {
                [_compressQueue addObjectsFromArray:compressedPathArray];
            }
            
            [self kickstartCompressDecompress];
            
        }
    }
    
    return addedFilesCount;
}

-(BOOL)waitForCompressThread
{
    DicomDatabase* mdb = self.isMainDatabase? self : self.mainDatabase;
    
    if( [mdb.compressDecompressThread isFinished] || [mdb.compressDecompressThread isCancelled])
        return NO;
    
    if( [mdb.compressDecompressThread isExecuting])
    {
        while( [mdb.compressDecompressThread isExecuting])
            [NSThread sleepForTimeInterval:0.1];
        
        return YES;
    }
    
    return NO;
}

- (void)kickstartCompressDecompress
{
    @synchronized (_compressQueue) {
        @synchronized (_decompressQueue) {
            DicomDatabase* mdb = self.isMainDatabase? self : self.mainDatabase;
            if (!mdb.compressDecompressThread) {
                mdb.compressDecompressThread = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(_threadCompressDecompress) object:nil] autorelease];
                [mdb.compressDecompressThread start];
            } else {
                mdb.compressDecompressThread.status = [NSString stringWithFormat:NSLocalizedString(@"%lu additional files queued", nil), (unsigned long)(_compressQueue.count+_decompressQueue.count)];
            }
        }
    }
}

- (void)_threadCompressDecompress
{
    while (true) {
        for (int i = 0; i < 2; ++i) // i 0 -> compression; i 1 -> decompression
            @autoreleasepool {
                NSArray* todo = nil;
                
                if (i == 0) // compression
                {
                    @synchronized (_compressQueue) {
                        todo = [[_compressQueue copy] autorelease];
                        [_compressQueue removeAllObjects];
                    }
                    if (todo.count)
                    {
                        if (self.isMainDatabase)
                            [self.independentDatabase processFilesAtPaths:todo intoDirAtPath:self.incomingDirPath mode:Compress];
                        else [self processFilesAtPaths:todo intoDirAtPath:self.incomingDirPath mode:Compress];
                    }
                }
                else // decompression
                {
                    @synchronized (_decompressQueue) {
                        todo = [[_decompressQueue copy] autorelease];
                        [_decompressQueue removeAllObjects];
                    }
                    if (todo.count)
                    {
                        if (self.isMainDatabase)
                            [self.independentDatabase processFilesAtPaths:todo intoDirAtPath:self.incomingDirPath mode:Decompress];
                        else [self processFilesAtPaths:todo intoDirAtPath:self.incomingDirPath mode:Decompress];
                    }
                }
            }
        
        @synchronized (_compressQueue) {
            @synchronized (_decompressQueue) {
                if (!_compressQueue.count && !_decompressQueue.count) {
                    DicomDatabase* mdb = self.isMainDatabase? self : self.mainDatabase;
                    mdb.compressDecompressThread = nil;
                    break;
                }
            }
        }
    }
}


-(void)importFilesFromIncomingDirThread
{
    DicomDatabase *workerDatabase = nil;
    @try {
        [self importFilesFromIncomingDirUsingWorker:&workerDatabase];
    } @finally {
        [workerDatabase release];
    }
}

-(void)importFilesFromIncomingDirUsingWorker:(DicomDatabase **)workerDatabase
{
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    @try
    {
        HorosIncomingImportTrace *trace = HorosCurrentIncomingTrace();
        CFTimeInterval stageStarted = CACurrentMediaTime();
        NSInteger importCount = 0;
        BOOL hasFiles = [self hasFilesToImport];
        [trace record:@"incoming_scan" since:stageStarted count:0];
        if( hasFiles)
        {
            HorosActivityScope activity;
            NSThread* thread = [NSThread currentThread];
            thread.name = NSLocalizedString(@"Adding incoming files...", nil);
            [thread enterOperation];
            @try {
                stageStarted = CACurrentMediaTime();
                if (!*workerDatabase) {
                    DicomDatabase *database = self.isMainDatabase ? self : self.mainDatabase;
                    *workerDatabase = [database.independentDatabase retain];
                    [trace record:@"worker_database" since:stageStarted count:0];
                } else {
                    NSManagedObjectContext *context = (*workerDatabase).managedObjectContext;
                    N2PerformManagedObjectContextBlockAndWait(context, ^{
                        // Refault saved objects so edits/deletions elsewhere are seen by the next batch.
                        // Unlike reset, this keeps objects in queued import notifications usable.
                        if (!context.hasChanges) [context refreshAllObjects];
                    });
                    [trace record:@"worker_reuse" since:stageStarted count:0];
                }
                importCount = [*workerDatabase importFilesFromIncomingDir: @YES];
            } @finally {
                [thread exitOperation];
            }
            thread.status = NSLocalizedString(@"Finishing...", nil);
            thread.progress = -1;
        }
        DicomDatabase* theDatabase = self.isMainDatabase? self : self.mainDatabase;
        if (theDatabase == DicomDatabase.activeLocalDatabase)
        {
            NSString *newBadge = (importCount? [[NSNumber numberWithInteger:importCount] stringValue] : nil);
            
            dispatch_async(dispatch_get_main_queue(), ^(void)
            {
                if( [newBadge isEqualToString: [[NSApp dockTile] badgeLabel]] == NO)
                    [AppController.sharedAppController setBadgeLabel:newBadge];
                   
            });
        }
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
        [pool release];
    }
}

-(BOOL)hasInteractiveIncomingImport {
    DicomDatabase *database = self.isMainDatabase ? self : self.mainDatabase;
    [database->_incomingImportCondition lock];
    BOOL interactive = database->_interactiveIncomingImportCount > 0 || database->_interactiveIncomingImportDrain;
    [database->_incomingImportCondition unlock];
    return interactive;
}

-(void)beginInteractiveIncomingImport {
    DicomDatabase *database = self.isMainDatabase ? self : self.mainDatabase;
    [database->_incomingImportCondition lock];
    database->_interactiveIncomingImportCount++;
    [database->_incomingImportCondition unlock];
    [database initiateImportFilesFromIncomingDirUnlessAlreadyImporting];
}

-(void)endInteractiveIncomingImport {
    DicomDatabase *database = self.isMainDatabase ? self : self.mainDatabase;
    [database->_incomingImportCondition lock];
    if (database->_interactiveIncomingImportCount > 0) database->_interactiveIncomingImportCount--;
    database->_interactiveIncomingImportDrain = YES;
    [database->_incomingImportCondition unlock];
    // Keep the final import immediate even after the network request has finished.
    [database initiateImportFilesFromIncomingDirUnlessAlreadyImporting];
}

-(void)incomingFileDidBecomeAvailable {
    if ([self hasInteractiveIncomingImport])
        [self initiateImportFilesFromIncomingDirUnlessAlreadyImporting];
}

-(void)runScheduledIncomingImport:(HorosIncomingImportTrace *)trace {
    DicomDatabase *workerDatabase = nil;
    BOOL firstPass = YES, again = YES;
    @try {
        do {
            @autoreleasepool {
                HorosIncomingImportTrace *passTrace = firstPass ? trace : [self incomingImportTrace];
                NSMutableDictionary *threadInfo = [NSThread currentThread].threadDictionary;
                if (passTrace) [threadInfo setObject:passTrace forKey:HorosIncomingTraceKey];
                [_incomingImportCondition lock];
                @try {
                    [threadInfo setObject:@(_interactiveIncomingImportCount > 0 || _interactiveIncomingImportDrain)
                                  forKey:HorosIncomingInteractiveKey];
                } @finally {
                    [_incomingImportCondition unlock];
                }
                [passTrace record:@"worker_queue" since:passTrace.started count:0];
                @try {
                    CFTimeInterval preflightStarted = CACurrentMediaTime();
                    [_importFilesFromIncomingDirLock lock];
                    @try {
                        if ([self isFileSystemFreeSizeLimitReached]) {
                            BOOL capacityKnown = [self storageFileSystemAttributes] != nil;
                            NSString *message;
                            if (capacityKnown) {
                                [NSFileManager.defaultManager removeItemAtPath:self.incomingDirPath error:nil];
                                message = [NSString stringWithFormat:NSLocalizedString(@"The database storage at %@ is full. Incoming files are ignored.", nil), self.dataDirPath];
                            } else {
                                message = [NSString stringWithFormat:NSLocalizedString(@"Database storage is unavailable at %@. Incoming files have been kept for retry.", nil), self.dataDirPath];
                            }
                            dispatch_async(dispatch_get_main_queue(), ^{
                                [[AppController sharedAppController] notificationTitle:NSLocalizedString(@"Warning", nil) description:message name:@"newfiles"];
                            });
                        }
                    } @finally {
                        [_importFilesFromIncomingDirLock unlock];
                    }
                    [passTrace record:@"scheduler_preflight" since:preflightStarted count:0];
                    // Keep one private worker while draining, without holding the import lock across dispatch.
                    [self importFilesFromIncomingDirUsingWorker:&workerDatabase];
                } @catch (NSException *e) {
                    N2LogExceptionWithStackTrace(e);
                } @finally {
                    [passTrace record:@"worker_finished" since:passTrace.started count:0];
                    [threadInfo removeObjectForKey:HorosIncomingTraceKey];
                    [threadInfo removeObjectForKey:HorosIncomingInteractiveKey];
                    [_incomingImportCondition lock];
                    @try {
                        // Stay alive between packets for the whole interactive retrieve. Arrivals and
                        // completion signal immediately; the timeout only checks thread cancellation.
                        while (!_incomingImportRequested && _interactiveIncomingImportCount > 0 &&
                               ![NSThread currentThread].isCancelled) {
                            [_incomingImportCondition waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
                        }
                        again = _incomingImportRequested && ![NSThread currentThread].isCancelled;
                        _incomingImportRequested = NO;
                        if (!again) {
                            _incomingImportScheduled = NO;
                            _interactiveIncomingImportDrain = NO;
                        }
                    } @finally {
                        [_incomingImportCondition unlock];
                    }
                }
                firstPass = NO;
            }
        } while (again);
    } @finally {
        @autoreleasepool {
            [workerDatabase release];
        }
    }
}

-(HorosIncomingImportTrace *)incomingImportTrace {
    if ([self hasInteractiveIncomingImport] &&
        ![[[NSUserDefaults standardUserDefaults] objectForKey:@"HorosQueryViewerBenchmark"] isEqual:@NO]) {
        static NSUInteger traceCount = 0;
        @synchronized ([HorosIncomingImportTrace class]) {
            if (traceCount++ < 256) return [[[HorosIncomingImportTrace alloc] init] autorelease];
        }
    }
    return nil;
}

-(void)initiateImportFilesFromIncomingDirUnlessAlreadyImporting {
    if (!self.isMainDatabase) {
        [self.mainDatabase initiateImportFilesFromIncomingDirUnlessAlreadyImporting];
        return;
    }

    // Coalesce wakeups, not completed files. Remember arrivals while a worker is busy.
    [_incomingImportCondition lock];
    @try {
        if (_incomingImportScheduled) {
            _incomingImportRequested = YES;
            [_incomingImportCondition signal];
            return;
        }
        _incomingImportScheduled = YES;
        _incomingImportRequested = NO;
    } @finally {
        [_incomingImportCondition unlock];
    }
    HorosIncomingImportTrace *trace = [self incomingImportTrace];
    @try {
        [self performSelectorInBackground:@selector(runScheduledIncomingImport:) withObject:trace];
    } @catch (NSException *e) {
        [_incomingImportCondition lock];
        _incomingImportScheduled = NO;
        [_incomingImportCondition unlock];
        N2LogExceptionWithStackTrace(e);
    }
}

+(void)importFilesFromIncomingDirTimerCallback:(NSTimer*)timer {
    for (DicomDatabase* dbi in [self allDatabases])
        if (dbi.isLocal)
            [dbi initiateImportFilesFromIncomingDirUnlessAlreadyImporting];
}

+(void)syncImportFilesFromIncomingDirTimerWithUserDefaults {
    static NSTimer* importFilesFromIncomingDirTimer = nil;
    
    NSInteger newInterval = [[NSUserDefaults standardUserDefaults] integerForKey:@"LISTENERCHECKINTERVAL"];
    if (importFilesFromIncomingDirTimer.timeInterval == newInterval)
        return;
    
    [importFilesFromIncomingDirTimer invalidate];
    [importFilesFromIncomingDirTimer release];
    importFilesFromIncomingDirTimer = nil;
    if (newInterval) {
        importFilesFromIncomingDirTimer = [[NSTimer timerWithTimeInterval:newInterval target:self selector:@selector(importFilesFromIncomingDirTimerCallback:) userInfo:nil repeats:YES] retain];
        [[NSRunLoop mainRunLoop] addTimer:importFilesFromIncomingDirTimer forMode:NSModalPanelRunLoopMode];
        [[NSRunLoop mainRunLoop] addTimer:importFilesFromIncomingDirTimer forMode:NSDefaultRunLoopMode];
    }
}

#pragma mark Other

-(BOOL)rebuildAllowed
{
    return YES;
}

+(void)recomputePatientUIDsInContext:(NSManagedObjectContext*)context {
    N2PerformManagedObjectContextBlockAndWait(context, ^{
        @try {
        // Find all studies
        NSFetchRequest* dbRequest = [[[NSFetchRequest alloc] init] autorelease];
        [dbRequest setEntity:[NSEntityDescription entityForName:@"Study" inManagedObjectContext:context]];
        [dbRequest setPredicate:[NSPredicate predicateWithValue:YES]];

        NSArray* studiesArray = [context executeFetchRequest:dbRequest error:nil];
        
        if( studiesArray.count)
        {
            NSLog( @"-------------- Recompute Patient UIDs -- START");
            
            Wait *wait = nil;
            if( [NSThread isMainThread] && studiesArray.count > 200)
                wait = [[[Wait alloc] initWithString: NSLocalizedString( @"Recomputing Patient UIDs...", nil)] autorelease];
            
            [wait showWindow:self];
            
            [[wait progress] setMaxValue: studiesArray.count];
            
            int i = 0;
            
            for (DicomStudy* study in studiesArray)
            {
                NSAutoreleasePool *pool = [NSAutoreleasePool new];
                
                [wait incrementBy:1];
                
                @try {
                    
                    NSString *uid = [DicomFile patientUID: [NSDictionary dictionaryWithObjectsAndKeys: study.name, @"patientName", study.patientID, @"patientID", study.dateOfBirth, @"patientBirthDate", nil]];
                    
                    if( uid)
                        study.patientUID = uid;
                    
                    
                } @catch (NSException* e) {
                    N2LogExceptionWithStackTrace(e);
                }
                
                [pool release];
                
                i++;
                
                if( i % 1000 == 0)
                    [context save: nil];
            }
            
            [context save: nil];
            
            [wait close];
            
            NSLog( @"-------------- Recompute Patient UIDs -- END");
        }
        } @catch (NSException* e) {
            N2LogExceptionWithStackTrace(e);
        }
    });
}

-(void)rebuild {
    [self rebuild:NO];
}

-(void)rebuild:(BOOL)complete
{
    NSThread* thread = [NSThread currentThread];
    
    [NSNotificationCenter.defaultCenter postNotificationName:OsirixDatabaseObjectsMayBecomeUnavailableNotification object:self userInfo:nil];
    
    [_importFilesFromIncomingDirLock lock];
    
#define SAVEDALBUMS @"/tmp/rebuildDB_savedAlbums"
    
    if (complete) {	// Delete the database file
        
        //First back-up albums
        [self saveAlbumsToPath: SAVEDALBUMS];
        
        thread.status = NSLocalizedString(@"Locking database...", nil);
        NSManagedObjectContext* oldContext = [self.managedObjectContext retain];
        [oldContext performBlockAndWait:^{
            [oldContext reset];
        }];
        self.managedObjectContext = nil;
        [oldContext release];
        
        if ([NSFileManager.defaultManager fileExistsAtPath:self.sqlFilePath]) {
            [NSFileManager.defaultManager removeItemAtPath:[self.sqlFilePath stringByAppendingString:@" - old"] error:NULL];
            [NSFileManager.defaultManager moveItemAtPath:self.sqlFilePath toPath:[self.sqlFilePath stringByAppendingString:@" - old"] error:NULL];
        }
        
        self.managedObjectContext = [self contextAtPath:self.sqlFilePath];
    } else [self save:NULL];
    
    N2PerformManagedObjectContextBlockAndWait(self.managedObjectContext, ^{
        @try {
        thread.status = NSLocalizedString(@"Scanning database directory...", nil);
        
        NSMutableArray *filesArray = [[NSMutableArray alloc] initWithCapacity: 10000];
        
        // SCAN THE DATABASE FOLDER, TO BE SURE WE HAVE EVERYTHING!
        
        NSString	*aPath = [self dataDirPath];
        NSString	*incomingPath = [self incomingDirPath];
        long		totalFiles = 0;
        
        NSLog( @"Scan the Database folder");
        
        // In the DATABASE FOLDER, we have only folders! Move all files that are wrongly there to the INCOMING folder.... and then scan these folders containing the DICOM files
        
        NSArray	*dirContent = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:aPath error:NULL];
        @autoreleasepool
        {
            for( NSString *dir in dirContent)
            {
                NSString * itemPath = [aPath stringByAppendingPathComponent: dir];
                id fileType = [[[NSFileManager defaultManager] attributesOfItemAtPath:itemPath error:NULL] objectForKey:NSFileType];
                if ([fileType isEqual:NSFileTypeRegular])
                {
                    [[NSFileManager defaultManager] moveItemAtPath:itemPath toPath:[incomingPath stringByAppendingPathComponent: [itemPath lastPathComponent]] error:NULL];
                }
                else totalFiles += [[[[NSFileManager defaultManager] attributesOfItemAtPath:itemPath error:NULL] objectForKey: NSFileReferenceCount] intValue];
            }
        }
        
        dirContent = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:aPath error:NULL];
        
        NSLog( @"Start Rebuild");
        
        for( NSString *name in dirContent)
        {
            @autoreleasepool
            {
                NSString *curDir = [aPath stringByAppendingPathComponent: name];
                NSArray *subDir = [[NSFileManager defaultManager] contentsOfDirectoryAtPath: [aPath stringByAppendingPathComponent: name] error:NULL];
                
                for( NSString *subName in subDir)
                {
                    if ([subName characterAtIndex: 0] != '.')
                        [filesArray addObject: [curDir stringByAppendingPathComponent: subName]];
                }
            }
        }
        
        // ** DICOM ROI SR FOLDER
        @autoreleasepool
        {
            dirContent = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.roisDirPath error:NULL];
            for (NSString *name in dirContent)
                if ([name characterAtIndex:0] != '.')
                    [filesArray addObject: [self.roisDirPath stringByAppendingPathComponent: name]];
        }
        
        // ** Finish the rebuild
        
        thread.status = [NSString stringWithFormat:NSLocalizedString(@"Adding %@...", @"rebuild database thread status: Adding %@ (%@ = '120 files')"), N2LocalizedSingularPluralCount(filesArray.count, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil))];
        
        @autoreleasepool
        {
            [self addFilesAtPaths: filesArray postNotifications: NO dicomOnly: [[NSUserDefaults standardUserDefaults] boolForKey: @"onlyDICOM"] rereadExistingItems: NO generatedByOsiriX: NO returnArray: NO];
        }
        
        NSLog(@"End Rebuild");
        
        [filesArray release];
        
        if (!complete) {
            thread.status = NSLocalizedString(@"Checking for missing files...", nil);
            
            // remove non-available images
            for (DicomImage* aFile in [self objectsForEntity:self.imageEntity]) {
                FILE* fp = fopen(aFile.completePath.UTF8String, "r");
                if (fp)
                    fclose( fp);
                else [self.managedObjectContext deleteObject:aFile];
            }
            
            // remove empty studies
            thread.status = NSLocalizedString(@"Checking for empty studies...", nil);
            for (DicomStudy* study in [self objectsForEntity:self.studyEntity]) {
                if (study.series.count == 0 || study.noFiles.intValue == 0)
                    [self.managedObjectContext deleteObject: study];
            }
        }
        else
        {
            //Restore albums
            if( [[NSFileManager defaultManager] fileExistsAtPath: SAVEDALBUMS])
            {
                [self loadAlbumsFromPath: SAVEDALBUMS];
                [[NSFileManager defaultManager] removeItemAtPath: SAVEDALBUMS error: nil];
            }
        }
        
        [self save:NULL];
        
        } @catch (NSException* e) {
            N2LogExceptionWithStackTrace(e);
        } @finally {
            [_importFilesFromIncomingDirLock unlock];
        }
    });
}

-(BOOL)allowAutoroutingWithPostNotifications:(BOOL)postNotifications rereadExistingItems:(BOOL)rereadExistingItems
{
    return YES;
}

-(void)alertToApplyRoutingRules:(NSArray*)routingRules toImages:(NSArray*)images
{
    [self applyRoutingRules:nil toImages:images];
}

-(void)dumpSqlFile {
    
    @try {
        NSString* repairedDBFile = [self.sqlFilePath stringByAppendingPathExtension:@"dump"];
        
        [NSFileManager.defaultManager removeItemAtPath:repairedDBFile error:nil];
        [NSFileManager.defaultManager createFileAtPath:repairedDBFile contents:[NSData data] attributes:nil];
        
        NSTask* theTask = [[NSTask alloc] init];
        [theTask setExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/sqlite3"]];
        [theTask setStandardOutput:[NSFileHandle fileHandleForWritingAtPath:repairedDBFile]];
        [theTask setArguments:[NSArray arrayWithObjects: self.sqlFilePath, @".dump", nil]];
        
        HorosLaunchTaskOrRaise(theTask);
        
        while( [theTask isRunning])
            [NSThread sleepForTimeInterval: 0.1];
        
        // Avoid waitUntilExit here: it allows the main run loop to continue.
        
        int dumpStatus = [theTask terminationStatus];
        [theTask release];
        
        if (dumpStatus == 0) {
            NSString* repairedDBFinalFile = [repairedDBFile stringByAppendingPathExtension: @"sql"];
            [NSFileManager.defaultManager removeItemAtPath:repairedDBFinalFile error:nil];
            
            theTask = [[NSTask alloc] init];
            [theTask setExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/sqlite3"]];
            [theTask setStandardInput:[NSFileHandle fileHandleForReadingAtPath:repairedDBFile]];
            [theTask setArguments:[NSArray arrayWithObjects: repairedDBFinalFile, nil]];		
            
            HorosLaunchTaskOrRaise(theTask);
            while( [theTask isRunning])
                [NSThread sleepForTimeInterval: 0.1];
            
            // Avoid waitUntilExit here: it allows the main run loop to continue.
            
            if ([theTask terminationStatus] == 0) {
                [[NSFileManager defaultManager] trashItemAtURL:[NSURL fileURLWithPath:self.sqlFilePath] resultingItemURL:NULL error:NULL];
                [NSFileManager.defaultManager moveItemAtPath:repairedDBFinalFile toPath:self.sqlFilePath error:nil];
            }
            
            [theTask release];
        }
        
        [[NSFileManager defaultManager] removeItemAtPath: repairedDBFile error: nil];
    } @catch (NSException* e) {
        N2LogExceptionWithStackTrace(e);
    }
    
}

-(void)rebuildSqlFile {
    [_importFilesFromIncomingDirLock lock];
    
    [self save:NULL];
    self.managedObjectContext = nil;
    
    [self dumpSqlFile];
    
    self.managedObjectContext = [self contextAtPath:self.sqlFilePath];
    
    
    [_importFilesFromIncomingDirLock unlock];
}

-(void)checkForHtmlTemplates {
    // directory
    NSString* htmlTemplatesDirectory = [self htmlTemplatesDirPath];
    if ([[NSFileManager defaultManager] fileExistsAtPath:htmlTemplatesDirectory] == NO)
        [[NSFileManager defaultManager] createDirectoryAtPath:htmlTemplatesDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
    
    // HTML templates
    NSString *templateFile;
    
    templateFile = [htmlTemplatesDirectory stringByAppendingPathComponent:@"QTExportPatientsTemplate.html"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:templateFile] == NO)
        [[NSFileManager defaultManager] copyItemAtPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"QTExportPatientsTemplate.html"] toPath:templateFile error:NULL];
    
    templateFile = [htmlTemplatesDirectory stringByAppendingPathComponent:@"QTExportStudiesTemplate.html"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:templateFile] == NO)
        [[NSFileManager defaultManager] copyItemAtPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"QTExportStudiesTemplate.html"] toPath:templateFile error:NULL];
    
    templateFile = [htmlTemplatesDirectory stringByAppendingPathComponent:@"QTExportSeriesTemplate.html"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:templateFile] == NO)
        [[NSFileManager defaultManager] copyItemAtPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"QTExportSeriesTemplate.html"] toPath:templateFile error:NULL];
    
    // HTML-extra directory
    NSString *htmlExtraDirectory = [htmlTemplatesDirectory stringByAppendingPathComponent:@"html-extra/"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:htmlExtraDirectory] == NO)
        [[NSFileManager defaultManager] createDirectoryAtPath:htmlExtraDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
    
    // CSS file
    NSString *cssFile = [htmlExtraDirectory stringByAppendingPathComponent:@"style.css"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:cssFile] == NO)
        [[NSFileManager defaultManager] copyItemAtPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"QTExportStyle.css"] toPath:cssFile error:NULL];
    
}

@end
