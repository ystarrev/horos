#import "HorosSheetPresenter.h"
#import "NSDate+N2.h"
#import "HorosVolumeUtilities.h"
#import "HorosFilePanelContentTypes.h"
#import "HorosAlertCompatibility.h"
#import "HorosKeyedArchive.h"
#import "HorosAVAssetLoading.h"
/*=========================================================================
 This file is part of the Horos Project (www.horosproject.org)
 
 Horos is free software: you can redistribute it and/or modify
 it under the terms of the GNU Lesser General Public License as published by
 the Free Software Foundation, Êversion 3 of the License.
 
 The Horos Project was based originally upon the OsiriX Project which at the time of
 the code fork was licensed as a LGPL project.  However, not all of the the source-code
 was properly documented and file headers were not all updated with the appropriate
 license terms. The Horos Project, originally was licensed under the  GNU GPL license.
 However, contributors to the software since that time have agreed to modify the license
 to the GNU LGPL in order to be conform to the changes previously made to the
 OsiriX Project.
 
 Horos is distributed in the hope that it will be useful, but
 WITHOUT ANY WARRANTY EXPRESS OR IMPLIED, INCLUDING ANY WARRANTY OF
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE OR USE. ÊSee the
 GNU Lesser General Public License for more details.
 
 You should have received a copy of the GNU Lesser General Public License
 along with Horos. ÊIf not, see http://www.gnu.org/licenses/lgpl.html
 
 Prior versions of this file were published by the OsiriX team pursuant to
 the below notice and licensing protocol.
 ============================================================================
 Program: Ê OsiriX
 ÊCopyright (c) OsiriX Team
 ÊAll rights reserved.
 ÊDistributed under GNU - LGPL
 Ê
 ÊSee http://www.osirix-viewer.com/copyright.html for details.
 Ê Ê This software is distributed WITHOUT ANY WARRANTY; without even
 Ê Ê the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
 Ê Ê PURPOSE.
 ============================================================================*/

#include <objc/runtime.h>
#include <math.h>
#include <float.h>

#import "DicomDatabase.h"
#import "DicomDatabase+Routing.h"
#import "DicomDatabase+Clean.h"
#import "DicomDatabase+DCMTK.h"
#import "DCMTKStudyQueryNode.h"
#import "DCMTKSeriesQueryNode.h"
#import "DicomDatabase+Scan.h"
#import "RemoteDicomDatabase.h"
#import "SRAnnotation.h"
#import <DiscRecording/DRDevice.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Quartz/Quartz.h>
#import <QuartzCore/QuartzCore.h>
#import "MyOutlineView.h"
#import "PreviewView.h"
#import "StructuredReportSupport.h"
#import "QueryController.h"
#import "DicomSeries.h"
#import "DicomImage.h"
#import "NSWindow+N2.h"
#import "DicomStudy.h"
#import "DCMPix.h"
#import "SRAnnotation.h"
#import "AppController.h"
#import "DicomData.h"
#import "BrowserController.h"
#import "DicomFile.h"
#import "DicomFileDCMTKCategory.h"
#import "HorosDICOMMetadata.h"
#import "NSSplitViewSave.h"
#import "DicomDirParser.h"
#import "MutableArrayCategory.h"
#import "HorosSwiftInterop.h"
#import "QueryFilter.h"
#import "ImageAndTextCell.h"
#import "Wait.h"
#import "WaitRendering.h"
#import "BurnerWindowController.h"
#import "DCMTransferSyntax.h"
#import "DCMAttributeTag.h"
#import "DCMCalendarDate.h"
#import "DCMAbstractSyntaxUID.h"
#import "DCMNetServiceDelegate.h"
#import "LogWindowController.h"
#import "stringAdditions.h"
#import "SendController.h"
#import "LogManager.h"
#import "DCMTKStoreSCU.h"
#import "BonjourPublisher.h"
#import "BonjourBrowser.h"
#import "QTExportHTMLSummary.h"
#import "BrowserControllerDCMTKCategory.h"
#import "BrowserMatrix.h"
#import "DicomAlbum.h"
#import "XMLController.h"
#import "Notifications.h"
#import "NSImage+OsiriX.h"
#import "NSString+N2.h"
#import "NSString+SymlinksAndAliases.h"
#import "NSView+N2.h"
#import "NSUserDefaultsController+OsiriX.h"
#import "NSUserDefaultsController+N2.h"
#import "ThreadsManager.h"
#import "NSThread+N2.h"
#import "BrowserController+Activity.h"
#import "BrowserController+Sources.h"
#import "NSError+OsiriX.h"
#import "NSImage+N2.h"
#import "NSFileManager+N2.h"
#import "N2Debug.h"
#import "NSThread+N2.h"
#import "ThreadModalForWindowController.h"
#import "NSUserDefaults+OsiriX.h"
#import "NSManagedObject+N2.h"
#import "DICOMExport.h"
#import "PrettyCell.h"
#import "ComparativeCell.h"
#import "N2Stuff.h"
#import "NSNotificationCenter+N2.h"
#import "CustomIntervalPanel.h"
#import "QuicktimeExport.h"
#import "DICOMToNSString.h"
#import "XMLControllerDCMTKCategory.h"
#import "DicomDir.h"
#import "ICloudDriveDetector.h"
#import "NSException+N2.h"

#import "url.h"

#import "Anonymization.h"
#import "AnonymizationSavePanelController.h"
#import "AnonymizationViewController.h"
#import "NSFileManager+N2.h"


#define DISTANTSTUDYFONT @"Helvetica-BoldOblique"

static NSString * const HorosSuppressDeleteImagesConfirmationKey = @"HorosSuppressDeleteImagesConfirmation";
enum { HorosSeriesDescriptionSearchType = 11, HorosSurgerySearchType = 12 };

static BOOL HorosStringContainsStandaloneSearchTerm(NSString *value, NSString *searchTerm)
{
    if( value.length == 0 || searchTerm.length == 0)
        return NO;

    NSString *term = [searchTerm stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if( term.length == 0)
        return NO;

    NSCharacterSet *alphanumericCharacters = [NSCharacterSet alphanumericCharacterSet];
    NSRange remainingRange = NSMakeRange(0, value.length);

    while( remainingRange.length > 0)
    {
        NSRange match = [value rangeOfString:term
                                     options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch
                                       range:remainingRange];
        if( match.location == NSNotFound)
            return NO;

        BOOL startsAtBoundary = match.location == 0 ||
            ![alphanumericCharacters characterIsMember:[value characterAtIndex:match.location - 1]];
        NSUInteger matchEnd = NSMaxRange(match);
        BOOL endsAtBoundary = matchEnd == value.length ||
            ![alphanumericCharacters characterIsMember:[value characterAtIndex:matchEnd]];

        if( startsAtBoundary && endsAtBoundary)
            return YES;

        NSUInteger nextLocation = match.location + MAX((NSUInteger) 1, match.length);
        remainingRange = NSMakeRange(nextLocation, value.length - nextLocation);
    }

    return NO;
}

static NSInteger HorosRunDeleteImagesConfirmationAlert(NSString *level)
{
    if( [[NSUserDefaults standardUserDefaults] boolForKey: HorosSuppressDeleteImagesConfirmationKey])
        return HorosAlertResponseFirstButton;

    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    [alert setAlertStyle: NSAlertStyleWarning];
    [alert setMessageText: NSLocalizedString(@"Delete images", nil)];
    [alert setInformativeText: [NSString stringWithFormat: NSLocalizedString(@"Are you sure you want to delete the selected images? (%@)", nil), level]];
    [alert addButtonWithTitle: NSLocalizedString(@"OK", nil)];
    [alert addButtonWithTitle: NSLocalizedString(@"Cancel", nil)];

    NSButton *suppressCheckbox = [[[NSButton alloc] initWithFrame: NSMakeRect(0, 0, 240, 24)] autorelease];
    [suppressCheckbox setButtonType: NSButtonTypeSwitch];
    [suppressCheckbox setTitle: NSLocalizedString(@"Don't show this again", nil)];
    [suppressCheckbox setState: NSControlStateValueOff];
    [alert setAccessoryView: suppressCheckbox];

    NSInteger result = [alert runModal];
    if( result == NSAlertFirstButtonReturn && [suppressCheckbox state] == NSControlStateValueOn)
        [[NSUserDefaults standardUserDefaults] setBool: YES forKey: HorosSuppressDeleteImagesConfirmationKey];

    if( result == NSAlertFirstButtonReturn)
        return HorosAlertResponseFirstButton;
    return HorosAlertResponseSecondButton;
}

#include <CoreFoundation/CoreFoundation.h>
#include <CoreServices/CoreServices.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/IOMedia.h>
#include <IOKit/storage/IOCDMedia.h>
#include <IOKit/storage/IODVDMedia.h>

static BrowserController *browserWindow = nil;
NSString * const O2PasteboardTypeDatabaseObjectXIDs = @"com.opensource.osirix.database.xids";
static BOOL loadingIsOver = NO;//, isAutoCleanDatabaseRunning = NO;
static NSMenu *contextual = nil;
static NSMenu *contextualRT = nil;  // Alternate menus for RT objects (which often don't have images)
static int DicomDirScanDepth = 0;
static int DefaultFolderSizeForDB = 0;
static NSString *smartAlbumDistantArraySync = @"smartAlbumDistantArraySync";

// A row remains a database-object drag inside Horos and a file promise outside it.
@interface BrowserFilePromise : NSFilePromiseProvider <NSFilePromiseProviderDelegate>
@property(copy) NSString *exportName;
@property(copy) NSData *objectXIDs;
@property(copy) void (^writer)(NSURL *, void (^)(NSError *));
@end

@implementation BrowserFilePromise
- (instancetype)init
{
    self = [super init];
    if (self) {
        self.fileType = UTTypeFolder.identifier;
        self.delegate = self;
    }
    return self;
}

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard
{
    NSArray *types = [super writableTypesForPasteboard:pasteboard];
    return self.objectXIDs ? [types arrayByAddingObjectsFromArray:BrowserController.DatabaseObjectXIDsPasteboardTypes] : types;
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type
{
    if ([BrowserController.DatabaseObjectXIDsPasteboardTypes containsObject:type])
        return self.objectXIDs;
    return [super pasteboardPropertyListForType:type];
}

- (NSString *)filePromiseProvider:(NSFilePromiseProvider *)provider fileNameForType:(NSString *)type
{
    return self.exportName;
}

- (void)filePromiseProvider:(NSFilePromiseProvider *)provider writePromiseToURL:(NSURL *)url completionHandler:(void (^)(NSError *))completionHandler
{
    self.writer(url, completionHandler);
}

- (void)dealloc
{
    self.delegate = nil;
    [_exportName release];
    [_objectXIDs release];
    [_writer release];
    [super dealloc];
}
@end

extern BOOL NEEDTOREBUILD;//, COMPLETEREBUILD;

#pragma deprecated(asciiString)
NSString* asciiString(NSString* str)
{
    return [str ASCIIString];
}

@implementation NSString (BrowserController)

-(NSMutableString*)filenameString
{
    NSMutableString* str = [NSMutableString stringWithString:[self ASCIIString]];
    
    NSMutableString* outString = [BrowserController replaceNotAdmitted:str];
    
    if( [outString length] == 0)
        outString = [NSMutableString stringWithString: @"AAA"];
    
    return outString;
}

@end

static NSDictionary *HorosDatabaseOutlineSnapshots(DicomDatabase *database, NSArray *studyIDs, NSUInteger revision)
{
    NSManagedObjectContext *context = [database independentContext];
    if (!context) return nil;
    NSMutableDictionary *snapshots = [NSMutableDictionary dictionary];
    __block BOOL succeeded = NO;
    N2PerformManagedObjectContextBlockAndWait(context, ^{
        @try
        {
            NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Study"];
            request.predicate = [NSPredicate predicateWithFormat:@"SELF IN %@", studyIDs];
            request.relationshipKeyPathsForPrefetching = @[@"series", @"albums"];
            NSError *error = nil;
            NSArray *studies = [context executeFetchRequest:request error:&error];
            if (!studies)
            {
                NSLog(@"Database outline snapshot failed: %@", error);
                return;
            }
            for (DicomStudy *study in studies)
            {
                NSUInteger count = 0;
                NSDate *latestDate = nil;
                for (DicomSeries *series in study.series)
                {
                    if ([DicomStudy displaySeriesWithSOPClassUID:series.seriesSOPClassUID andSeriesDescription:series.name]) count++;
                    if (series.id.intValue != 5003 || ![series.name isEqualToString:@"OsiriX Report SR"] ||
                        ![DCMAbstractSyntaxUID isStructuredReport:series.seriesSOPClassUID]) continue;
                    for (DicomImage *image in series.images)
                        if (image.date && (!latestDate || [image.date compare:latestDate] == NSOrderedDescending)) latestDate = image.date;
                }
                snapshots[study.objectID] = @{@"reportURL": latestDate ?: NSNull.null,
                    @"noSeries": [NSString stringWithFormat:@"%lu", (unsigned long)count],
                    @"albumsNames": study.albumsNames ?: @"", @"revision": @(revision)};
            }
            succeeded = YES;
        }
        @catch (NSException *exception) { N2LogExceptionWithStackTrace(exception); }
    });
    return succeeded ? [[snapshots copy] autorelease] : nil;
}

@interface BrowserController () <NSTextFieldDelegate, NSOutlineViewDelegate, NSOutlineViewDataSource>

- (void)resetDatabaseOutlineDerivedCache;
- (void)invalidateDatabaseOutlineDerivedValues;
- (void)databaseOutlineContextDidSave:(NSNotification *)notification;
- (NSDictionary *)cachedDatabaseOutlineStudyValues:(id)item;
- (void)loadPendingDatabaseOutlineValues;
- (void)retryDatabaseOutlineValues;
- (void)refreshVisibleDatabaseOutlineCellsForStudyIDs:(NSSet *)studyIDs;
- (void)databaseOutlineNeedsPresentationUpdate:(NSOutlineView *)outline;
- (void)configureDatabaseOutlineCell:(HorosDatabaseOutlineCellView *)cell column:(NSTableColumn *)column item:(id)item;
- (BOOL)canEditDatabaseOutlineItem:(id)item column:(NSString *)identifier;
- (void)databaseOutlineControlChanged:(NSControl *)sender;
- (NSView *)albumSidebarViewForTable:(NSTableView *)table column:(NSTableColumn *)column row:(NSInteger)row;
- (void)configureAlbumSidebarCell:(HorosSidebarCellView *)cell row:(NSInteger)row;
- (void)refreshAlbumSidebarViews;
- (NSView *)comparativeHistoryViewForTable:(NSTableView *)table column:(NSTableColumn *)column row:(NSInteger)row;
- (void)configureComparativeHistoryCell:(HorosComparativeHistoryCellView *)cell row:(NSInteger)row;
- (void)refreshComparativeHistoryViews;
- (void)ensureAlbumSidebarCountCache;
- (void)scheduleAlbumSidebarCountRefresh;
- (void)refreshAlbumSidebarCountsIfNeeded;
- (void)publishAlbumSidebarCount:(NSString *)count albumID:(NSManagedObjectID * _Nullable)albumID database:(DicomDatabase *)database context:(NSManagedObjectContext *)context;
- (void)applyAlbumSidebarCountUpdate:(NSDictionary *)update;
- (void)tableViewSelectionDidChange:(NSNotification *)notification;
- (void)outlineViewSelectionDidChange:(NSNotification * _Nullable)aNotification;

- (int)findObjectOnContextQueue:(NSString *)request table:(NSString *)table execute:(NSString *)execute elements:(NSString **)elements;
- (NSArray *)subSearchForComparativeStudiesOnContextQueue:(id)studySelectedID database:(DicomDatabase *)database;
- (NSArray *)exportDICOMFileIntOnContextQueue:(NSMutableDictionary *)parameters database:(DicomDatabase *)database;
- (void)writeDatabaseFilePromise:(NSMutableDictionary *)parameters;
- (NSError *)writeJPEGImages:(NSArray *)images paths:(NSArray *)paths wholeSeriesIDs:(NSSet *)wholeSeriesIDs directory:(NSURL *)directory reportExports:(NSMutableArray *)reportExports activityThread:(NSThread *)activityThread;
- (NSError *)writeReportFileExports:(NSArray *)reports activityThread:(NSThread *)activityThread;
- (NSArray *)relatedStudiesForStudyOnContextQueue:(id)study;

-(void)setDBWindowTitle;
-(void)previewMatrixScrollViewFrameDidChange:(NSNotification*)note;
-(void)splitView:(NSSplitView*)sender resizeSubviewsWithOldSize:(NSSize)oldSize;
-(void)splitViewDidResizeSubviews:(NSNotification*)notification;
-(NSArray*)albumsInDatabase;
-(void)initContextualMenus;
-(void)observeScrollerStyleDidChangeNotification:(NSNotification*)n;
-(void)removeAlbumObject:(DicomAlbum*)album;
-(DicomAlbum*)selectedSeriesCollection;
-(NSArray*)seriesCollectionSeriesForStudy:(DicomStudy*)study onlyImages:(BOOL)onlyImages;
-(void)createAlbumAsSeriesCollection:(BOOL)isSeriesCollection;
-(NSDictionary*)promptForSeriesCollectionCriteria:(DicomAlbum*)album name:(NSString**)name;
-(NSInteger)addMatchingSeriesToCollection:(DicomAlbum*)album criteria:(NSDictionary*)criteria;
-(void)openMetalViewerForDatabaseObject:(NSManagedObject*)item;
-(void)openMetalViewerForSurgicalProcedure:(SurgicalProcedureEvent*)event;
-(void)openVolumeImages:(NSArray*)loadList launcherName:(NSString*)launcherName;
-(IBAction)openFrameViewer:(id)sender;
-(void)addDatabaseObjectToCurrentMetalViewer:(id)sender;
-(void)addMetalViewerPatientForDatabaseObject:(NSManagedObject*)item;
-(void)addMetalViewerPatientForImages:(NSArray*)loadList;
-(void)presentMetalViewerForImages:(NSArray*)loadList forceDynamicInterpretation:(BOOL)forceDynamicInterpretation addToCurrentViewer:(BOOL)addToCurrentViewer;
-(void)saveSmartAlbumWithName:(NSString*)name predicateFormat:(NSString*)predicateFormat album:(DicomAlbum*)album;
-(NSArray*)cachedStudiesForSmartAlbum:(NSManagedObject*)album loading:(BOOL*)loading;
-(void)invalidateSmartAlbumFetch;
-(void)monitorSmartAlbumFetchActivity:(NSDictionary*)info;
-(BOOL)isDICOMSegmentationSeries:(id)series;
-(NSManagedObject*)localStudyContainingNonPixelViewerItem:(id)item;

-(NSPredicate*)createFilterPredicateIncludingSeriesDescriptions:(BOOL)includeSeriesDescriptions;
-(BOOL)searchIncludesSeriesDescriptions;
-(void)applyPendingSearchString:(id)sender;
-(void)refreshAfterDatabaseImport;
-(void)cancelPendingDatabaseImportRefresh;
-(BOOL)seriesDescriptionSearchIsActive;
-(BOOL)series:(id)series matchesSeriesDescriptionSearch:(NSString*)searchString;
-(NSArray*)outlineChildrenArray:(id)item;
-(NSArray*)studiesMatchingSeriesDescriptionSearchInStudies:(NSArray*)studies;
-(NSString*)samePatientMatchingStringValueForKey:(NSString*)key item:(id)item;
-(NSPredicate*)directSamePatientStudiesPredicateForStudy:(id)study;
-(NSArray*)samePatientStudyGroupForStudy:(id)study database:(DicomDatabase*)database;
-(NSArray*)resolvedSamePatientStudyGroupForStudy:(id)study;
-(NSPredicate*)resolvedSamePatientStudiesPredicateForStudy:(id)study;
-(void)invalidateSamePatientStudyGroupCache;
-(void)primeSamePatientStudyGroupCacheForStudies:(NSArray*)studies;
-(BOOL)isSurgicalProcedureItem:(id)item;
-(BOOL)isSurgicalProcedureStudy:(id)item;
-(NSArray*)arrayByRemovingSurgicalProcedureStudies:(NSArray*)items;
-(NSArray*)arrayByPresentingSurgicalProcedureStudies:(NSArray*)items sortDescriptors:(NSArray*)sortDescriptors presentEvents:(BOOL)presentEvents;
-(NSPredicate*)nonSurgicalProcedureStudiesPredicate;
-(NSString*)databaseBuildTimestamp;
-(void)configureDatabaseDescriptionFooter;

-(void)saveLoadAlbumsSortDescriptors;
-(void)saveDatabaseOutlineViewState;
-(void)databaseOutlineColumnLayoutDidChange:(NSNotification*)notification;
-(void)saveDatabaseWindowFramePreference;

@end

@interface HorosComparativeHistoryDelegate : NSObject <NSTableViewDelegate>
{
    BrowserController *_browser;
}
- (instancetype)initWithBrowser:(BrowserController *)browser;
@end

@implementation HorosComparativeHistoryDelegate
- (instancetype)initWithBrowser:(BrowserController *)browser
{
    if ((self = [super init])) _browser = browser;
    return self;
}
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    return [_browser comparativeHistoryViewForTable:table column:column row:row];
}
- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    [_browser tableViewSelectionDidChange:notification];
}
- (void)sidebarTableViewNeedsPresentationUpdate:(NSTableView *)table
{
    [_browser refreshComparativeHistoryViews];
}
@end

@interface HorosAlbumSidebarDelegate : NSObject <NSTableViewDelegate>
{
    BrowserController *_browser;
}
- (instancetype)initWithBrowser:(BrowserController *)browser;
@end

@implementation HorosAlbumSidebarDelegate
- (instancetype)initWithBrowser:(BrowserController *)browser
{
    if ((self = [super init])) _browser = browser;
    return self;
}
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    return [_browser albumSidebarViewForTable:table column:column row:row];
}
- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    [_browser tableViewSelectionDidChange:notification];
}
- (void)sidebarTableViewNeedsPresentationUpdate:(NSTableView *)table
{
    [_browser refreshAlbumSidebarViews];
}
@end

@interface BrowserControllerClassHelper : NSObject
@end

@implementation BrowserControllerClassHelper

static NSString* BrowserControllerClassHelperContext = @"BrowserControllerClassHelperContext";

- (id)init {
    if ((self = [super init])) {
        [[NSUserDefaultsController sharedUserDefaultsController] addObserver:self forValuesKey:OsirixCanActivateDefaultDatabaseOnlyDefaultsKey options:NSKeyValueObservingOptionInitial context:BrowserControllerClassHelperContext];
    }
    
    return self;
}

-(void)observeValueForKeyPath:(NSString*)keyPath ofObject:(id)object change:(NSDictionary*)change context:(void*)context
{
    if (context == BrowserControllerClassHelperContext)
    {
        if ([keyPath isEqualToString:valuesKeyPath(OsirixCanActivateDefaultDatabaseOnlyDefaultsKey)])
        {
            if ([NSUserDefaults canActivateAnyLocalDatabase])
                [DicomDatabase setActiveLocalDatabase:[[BrowserController currentBrowser] database]];
        }
    }
}

- (void) dealloc
{
    [[NSUserDefaults standardUserDefaults] removeObserver: self forValuesKey: OsirixCanActivateDefaultDatabaseOnlyDefaultsKey];
    
    [super dealloc];
}

@end

@interface HorosBrowserToolbarFixedWidthView : NSView
{
    NSSize _toolbarSize;
    NSView *_wrappedView;
}

- (id)initWithWrappedView:(NSView *)view size:(NSSize)size;

@end

@implementation HorosBrowserToolbarFixedWidthView

- (id)initWithWrappedView:(NSView *)view size:(NSSize)size
{
    static const CGFloat kHorizontalPadding = 12.0;
    static const CGFloat kVerticalPadding = 8.0;
    static const CGFloat kWidthBoost = 8.0;
    static const CGFloat kHeightBoost = 4.0;
    static const CGFloat kVerticalOffset = -2.0;

    _toolbarSize = NSMakeSize(ceil(size.width + kHorizontalPadding), ceil(size.height + kVerticalPadding));
    self = [super initWithFrame:NSMakeRect(0, 0, _toolbarSize.width, _toolbarSize.height)];
    if (self)
    {
        _wrappedView = [view retain];
        [self setAutoresizingMask:0];
        [self setTranslatesAutoresizingMaskIntoConstraints:NO];
        [self setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
        [self setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];

        [_wrappedView removeFromSuperviewWithoutNeedingDisplay];
        [_wrappedView setAutoresizingMask:NSViewNotSizable];
        [self addSubview:_wrappedView];

        NSRect wrappedFrame = NSMakeRect(floor((_toolbarSize.width - size.width - kWidthBoost) / 2.0),
                                         floor((_toolbarSize.height - size.height - kHeightBoost) / 2.0) + kVerticalOffset,
                                         ceil(size.width + kWidthBoost),
                                         ceil(size.height + kHeightBoost));
        [_wrappedView setFrame: wrappedFrame];
    }
    return self;
}

- (NSSize)intrinsicContentSize
{
    return _toolbarSize;
}

- (void)dealloc
{
    [_wrappedView release];
    [super dealloc];
}

@end

static NSView *HorosBrowserToolbarSizedView(NSView *view)
{
    if (!view)
        return nil;

    if ([[view superview] isKindOfClass:[HorosBrowserToolbarFixedWidthView class]])
        return [view superview];

    NSSize size = [view frame].size;
    if (size.width < 1 || size.height < 1)
        size = [view fittingSize];
    if (size.width < 1)
        size.width = 32;
    if (size.height < 1)
        size.height = 32;

    return [[[HorosBrowserToolbarFixedWidthView alloc] initWithWrappedView:view size:size] autorelease];
}

static void HorosBrowserSetToolbarItemSizedView(NSToolbarItem *toolbarItem, NSView *view)
{
    [toolbarItem setView:HorosBrowserToolbarSizedView(view)];
}

static void HorosBrowserFitSidebarTable(NSTableView *tableView)
{
    NSScrollView *scrollView = tableView.enclosingScrollView;
    NSView *container = scrollView.superview;
    if (scrollView == nil || container == nil)
        return;

    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.frame = container.bounds;
    tableView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    tableView.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;

    NSTableColumn *column = tableView.tableColumns.firstObject;
    column.resizingMask = NSTableColumnAutoresizingMask;
    [scrollView layoutSubtreeIfNeeded];

    NSRect tableFrame = tableView.frame;
    tableFrame.size.width = NSWidth(scrollView.contentView.bounds);
    tableView.frame = tableFrame;
    [tableView sizeLastColumnToFit];
}

static NSTextField *HorosSeriesCollectionLabel(NSString *title, NSRect frame)
{
    NSTextField *label = [[[NSTextField alloc] initWithFrame:frame] autorelease];
    label.stringValue = title;
    label.editable = NO;
    label.selectable = NO;
    label.bordered = NO;
    label.drawsBackground = NO;
    return label;
}

static BOOL HorosSeriesCollectionMatchesWeighting(DicomSeries *series, NSString *weighting)
{
    if ([weighting isEqualToString:@"Any"]) return YES;
    NSString *description = [NSString stringWithFormat:@"%@ %@", series.seriesDescription ?: @"", series.name ?: @""];
    if (![description length]) return NO;
    NSString *pattern = nil;
    if ([weighting isEqualToString:@"T1"])
        pattern = @"(^|[^A-Z0-9])T1(W|WEIGHTED)?([^A-Z0-9]|$)|MPRAGE|MP.RAGE|BRAVO|SPGR|VIBE|THRIVE|TFE";
    else if ([weighting isEqualToString:@"T2"])
        pattern = @"(^|[^A-Z0-9])T2(W|WEIGHTED)?([^A-Z0-9]|$)";
    else if ([weighting isEqualToString:@"FLAIR"])
        pattern = @"FLAIR";
    return pattern && [description rangeOfString:pattern options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound;
}

static NSUInteger HorosSeriesCollectionSliceCount(DicomSeries *series)
{
    NSUInteger images = series.images.count;
    if (images != 1) return images;
    DicomImage *image = [series.images anyObject];
    return MAX(images, (NSUInteger)MAX(0, image.numberOfFrames.integerValue));
}

@implementation BrowserController

+(void)initializeBrowserControllerClass
{
    static BrowserControllerClassHelper* helper = nil;
    if (!helper) helper = [[BrowserControllerClassHelper alloc] init];
}

static NSString* 	DatabaseToolbarIdentifier			= @"DicomDatabase Toolbar Identifier";
static NSString*	ImportToolbarItemIdentifier			= @"Import.pdf";
static NSString*	QTSaveToolbarItemIdentifier			= @"QTExport.pdf";
static NSString*	ExportToolbarItemIdentifier			= @"Export.pdf";
static NSString*	ExportROIAndKeyImagesToolbarItemIdentifier	= @"ExportROIAndKeyImages.tif";
static NSString*	AnonymizerToolbarItemIdentifier		= @"Anonymizer.pdf";
static NSString*	QueryToolbarItemIdentifier			= @"QueryRetrieve.pdf";
static NSString*	SendToolbarItemIdentifier			= @"Send.pdf";
static NSString*	TrashToolbarItemIdentifier			= @"trash.icns";
static NSString*	BurnerToolbarItemIdentifier			= @"Burner.icns";
static NSString*	ToggleDrawerToolbarItemIdentifier   = @"StartupDisk.tif";
static NSString*	SearchToolbarItemIdentifier			= @"Search";
static NSString*	TimeIntervalToolbarItemIdentifier	= @"TimeInterval";
static NSString*    ModalityFilterToolbarItemIdentifier = @"ModalityFilter";
static NSString*	XMLToolbarItemIdentifier			= @"XML.icns";
static NSString*	MetalToolbarItemIdentifier			= @"MetalToolbar.png";
static NSString*	Metal3DToolbarItemIdentifier			= @"Metal3DToolbarItem";
static NSString* FaceOffToolbarItemIdentifier = @"FaceOffToolbarItem";
static NSString* FrameToolbarItemIdentifier = @"FrameToolbarItem";
static NSString*	OpenKeyImagesAndROIsToolbarItemIdentifier	= @"ROIsAndKeys.tif";
static NSString*	OpenKeyImagesToolbarItemIdentifier	= @"Keys.tif";
static NSString*	OpenROIsToolbarItemIdentifier	= @"ROIs.tif";
static NSString*    ResetSplitViewsItemIdentifier = @"Reset.pdf";
static NSTimeInterval gLastActivity = 0;
static BOOL gHorizontalHistory = NO;

static NSArray*	statesArray = nil;

static NSNumberFormatter* decimalNumberFormatter = NULL;
static volatile BOOL waitForRunningProcess = NO;

+(void)initialize
{
    decimalNumberFormatter = [[NSNumberFormatter alloc] init];
    [decimalNumberFormatter setNumberStyle:NSNumberFormatterDecimalStyle];
}

- (void) setTableViewRowHeight
{
    int mode = [[NSUserDefaults standardUserDefaults] integerForKey: @"dbFontSize"];
    
    if( mode == -1) //Small
    {
        [albumTable setRowHeight: 13];
        [_sourcesTableView setRowHeight: 34];
        [databaseOutline setRowHeight: 13];
        if( gHorizontalHistory)
            [comparativeTable setRowHeight: 13];
        else
            [comparativeTable setRowHeight: 24];
        [_activityTableView setRowHeight: 34];
        [oMatrix setCellSize: NSMakeSize( 105 * 0.8, 113 * 0.8)];
    }
    
    if( mode == 0) // Regular
    {
        [albumTable setRowHeight: 17];
        [_sourcesTableView setRowHeight: 34];
        [databaseOutline setRowHeight: 17];
        if( gHorizontalHistory)
            [comparativeTable setRowHeight: 16];
        else
            [comparativeTable setRowHeight: 29];
        [_activityTableView setRowHeight: 38];
        [oMatrix setCellSize: NSMakeSize( 105, 113)];
    }
    
    if( mode == 1) // Large
    {
        [albumTable setRowHeight: 25];
        [_sourcesTableView setRowHeight: 50];
        [databaseOutline setRowHeight: 22];
        if( gHorizontalHistory)
            [comparativeTable setRowHeight: 21];
        else
            [comparativeTable setRowHeight: 43];
        [_activityTableView setRowHeight: 48];
        [oMatrix setCellSize: NSMakeSize( 105 * 1.3, 113 * 1.3)];
    }
}

- (float) fontSize: (NSString*) type
{
    int mode = [[NSUserDefaults standardUserDefaults] integerForKey: @"dbFontSize"];
    
    if( mode == -1) //Small
    {
        if( [type isEqualToString: @"threadNameSize"])
            return 9;
        
        if( [type isEqualToString: @"threadNameStatus"])
            return 8;
        
        if( [type isEqualToString: @"comparativeLineSpace"])
            return 12;
        
        if( [type isEqualToString: @"threadCellLineSpace"])
            return 10;
        
        if( [type isEqualToString: @"dbFont"])
            return 10;
        
        if( [type isEqualToString: @"dbComparativeFont"])
            return 9;
        
        if( [type isEqualToString: @"dbAlbumFont"])
            return 9;
        
        if( [type isEqualToString: @"dbSourceFont"])
            return 9;
        
        if( [type isEqualToString: @"dbSeriesFont"])
            return 8;
        
        if( [type isEqualToString: @"dbMatrixFont"])
            return 8;
        
        if( [type isEqualToString: @"dbSmallMatrixFont"])
            return 7.5;
        
        if( [type isEqualToString: @"viewerSmallCellFont"])
            return 7;
        
        if( [type isEqualToString: @"viewerNumberFont"])
            return 11;
    }
    
    if( mode == 0) // Regular
    {
        if( [type isEqualToString: @"threadNameSize"])
            return [NSFont systemFontSizeForControlSize:NSControlSizeSmall];
        
        if( [type isEqualToString: @"threadNameStatus"])
            return [NSFont systemFontSizeForControlSize:NSControlSizeMini];
        
        if( [type isEqualToString: @"comparativeLineSpace"])
            return 14;
        
        if( [type isEqualToString: @"threadCellLineSpace"])
            return 13;
        
        if( [type isEqualToString: @"dbFont"])
            return 12;
        
        if( [type isEqualToString: @"dbComparativeFont"])
            return 11;
        
        if( [type isEqualToString: @"dbAlbumFont"])
            return 11;
        
        if( [type isEqualToString: @"dbSourceFont"])
            return 11;
        
        if( [type isEqualToString: @"dbSeriesFont"])
            return 10;
        
        if( [type isEqualToString: @"dbMatrixFont"])
            return 9;
        
        if( [type isEqualToString: @"dbSmallMatrixFont"])
            return 8.5;
        
        if( [type isEqualToString: @"viewerSmallCellFont"])
            return 7.8;
        
        if( [type isEqualToString: @"viewerNumberFont"])
            return 15;
    }
    
    if( mode == 1) // Large
    {
        if( [type isEqualToString: @"threadNameSize"])
            return 13;
        
        if( [type isEqualToString: @"threadNameStatus"])
            return 11;
        
        if( [type isEqualToString: @"comparativeLineSpace"])
            return 20;
        
        if( [type isEqualToString: @"threadCellLineSpace"])
            return 19;
        
        if( [type isEqualToString: @"dbFont"])
            return 15;
        
        if( [type isEqualToString: @"dbComparativeFont"])
            return 13.5;
        
        if( [type isEqualToString: @"dbAlbumFont"])
            return 14;
        
        if( [type isEqualToString: @"dbSourceFont"])
            return 14;
        
        if( [type isEqualToString: @"dbSeriesFont"])
            return 13;
        
        if( [type isEqualToString: @"dbMatrixFont"])
            return 13;
        
        if( [type isEqualToString: @"dbSmallMatrixFont"])
            return 12;
        
        if( [type isEqualToString: @"viewerSmallCellFont"])
            return 11;
        
        if( [type isEqualToString: @"viewerNumberFont"])
            return 20;
    }
    
    N2LogStackTrace( @"********* fontSize not found for type: %@", type);
    
    return 12;
}

@synthesize database = _database;
@synthesize sources = _sourcesArrayController;

@synthesize CDpassword, passwordForExportEncryption, databaseIndexDictionary;
@synthesize TimeFormat, TimeWithSecondsFormat;
@synthesize DateTimeWithSecondsFormat, matrixViewArray, oMatrix, testPredicate;
@synthesize databaseOutline, albumTable, comparativePatientUID, distantStudyMessage;
@synthesize bonjourSourcesBox, timeIntervalType, smartAlbumDistantName, selectedAlbumName;
@synthesize bonjourBrowser, pathToEncryptedFile, comparativeStudies, distantTimeIntervalStart, distantTimeIntervalEnd;
@synthesize searchString = _searchString, fetchPredicate = _fetchPredicate, distantSearchType, distantSearchString;
@synthesize filterPredicate = _filterPredicate, filterPredicateDescription = _filterPredicateDescription;
@synthesize modalityFilter;

+ (BOOL) tryLock:(id) c during:(NSTimeInterval) sec
{
    if( c == nil)
        return YES;
    
    if( [c lockBeforeDate: [NSDate dateWithTimeIntervalSinceNow: sec]])
    {
        [c unlock];
        return YES;
    }
    
    NSLog( @"******* tryLockDuring failed for this lock: %@ (%f sec)", c, sec);
    
    return NO;
}

+ (BOOL) horizontalHistory { return gHorizontalHistory;}
+ (BrowserController*) currentBrowser { return browserWindow; }
+ (NSArray*) statesArray { return statesArray; }
+ (void) updateActivity
{
    gLastActivity = [NSDate timeIntervalSinceReferenceDate];
}

+ (int) DefaultFolderSizeForDB
{
    if( DefaultFolderSizeForDB == 0)
    {
        DefaultFolderSizeForDB = [[NSUserDefaults standardUserDefaults] integerForKey: @"DefaultFolderSizeForDB"];
        if( DefaultFolderSizeForDB == 0)
        {
            DefaultFolderSizeForDB = 10000;
            [[NSUserDefaults standardUserDefaults] setInteger: DefaultFolderSizeForDB forKey: @"DefaultFolderSizeForDB"];
        }
    }
    
    return DefaultFolderSizeForDB;
}

-(NSArray*)albumsInDatabase
{
    NSArray* r = [NSArray array];
    
    if( _database.managedObjectContext == nil)
        return r;
    
    @try
    {
        @synchronized (self)
        {
            if (_cachedAlbums && _cachedAlbumsContext && _cachedAlbumsContext == _database.managedObjectContext)
                return [[_cachedAlbums copy] autorelease];
        }
        
        r = [_database albums];
        
        @synchronized (self) {
            [_cachedAlbums release];
            _cachedAlbums = [r retain];
            [_cachedAlbumsIDs release];
            _cachedAlbumsIDs = [[_cachedAlbums valueForKey: @"objectID"] retain];
            _cachedAlbumsContext = _database.managedObjectContext;
        }
    }
    @catch (NSException *e) {
        N2LogException(e);
    }
    
    return [[r copy] autorelease];
}

-(NSArray*)albums
{
    return [self albumsInDatabase];
}

static NSConditionLock *threadLock = nil;

- (void) vImageThread: (NSDictionary*) d
{
    NSAutoreleasePool *p = [[NSAutoreleasePool alloc] init];
    
    if( [[d objectForKey: @"what"] isEqualToString: @"FTo16U"])
    {
        vImage_Buffer src = *(vImage_Buffer*) [[d objectForKey: @"src"] pointerValue];
        vImage_Buffer dst = *(vImage_Buffer*) [[d objectForKey: @"dst"] pointerValue];
        
        src.height = dst.height = [[d objectForKey: @"to"] intValue] - [[d objectForKey: @"from"] intValue];
        src.data = (char*) src.data + [[d objectForKey: @"from"] intValue] * src.rowBytes;
        dst.data = (char*) dst.data + [[d objectForKey: @"from"] intValue] * dst.rowBytes;
        
        vImageConvert_FTo16U(	&src,
                             &dst,
                             [[d objectForKey: @"offset"] floatValue],
                             [[d objectForKey: @"scale"] floatValue],
                             kvImageDoNotTile);
    }
    else if( [[d objectForKey: @"what"] isEqualToString: @"16UToF"])
    {
        vImage_Buffer src = *(vImage_Buffer*) [[d objectForKey: @"src"] pointerValue];
        vImage_Buffer dst = *(vImage_Buffer*) [[d objectForKey: @"dst"] pointerValue];
        
        src.height = dst.height = [[d objectForKey: @"to"] intValue] - [[d objectForKey: @"from"] intValue];
        src.data = (char*) src.data + [[d objectForKey: @"from"] intValue] * src.rowBytes;
        dst.data = (char*) dst.data + [[d objectForKey: @"from"] intValue] * dst.rowBytes;
        
        vImageConvert_16UToF(&src,
                             &dst,
                             [[d objectForKey: @"offset"] floatValue],
                             [[d objectForKey: @"scale"] floatValue],
                             kvImageDoNotTile);
    }
    else NSLog( @"****** unknown vImageThread what: %@", [d objectForKey: @"what"]);
    
    [threadLock lock];
    [threadLock unlockWithCondition: [threadLock condition]-1];
    
    [p release];
}


+ (void) multiThreadedImageConvert: (NSString*) what :(vImage_Buffer*) src :(vImage_Buffer *) dst :(float) offset :(float) scale
{
    int mpprocessors = [[NSProcessInfo processInfo] processorCount];
    
    if( threadLock == nil)
        threadLock = [[NSConditionLock alloc] initWithCondition: 0];
    
    [threadLock lockWhenCondition: 0];
    [threadLock unlockWithCondition: mpprocessors];
    
    NSMutableDictionary *baseDict = [NSMutableDictionary dictionary];
    
    [baseDict setObject: [NSValue valueWithPointer: src] forKey: @"src"];
    [baseDict setObject: [NSValue valueWithPointer: dst] forKey: @"dst"];
    
    [baseDict setObject: [NSNumber numberWithFloat: scale] forKey: @"scale"];
    [baseDict setObject: [NSNumber numberWithFloat: offset] forKey: @"offset"];
    
    [baseDict setObject: what forKey: @"what"];
    
    int no2 = src->height;
    
    for( int i = 0; i < mpprocessors; i++)
    {
        NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary: baseDict];
        
        int from = (i * no2) / mpprocessors;
        int to = ((i+1) * no2) / mpprocessors;
        
        [d setObject: [NSNumber numberWithInt: from] forKey: @"from"];
        [d setObject: [NSNumber numberWithInt: to] forKey: @"to"];
        
        [NSThread detachNewThreadSelector: @selector(vImageThread:) toTarget: browserWindow withObject: d];
    }
    
    [threadLock lockWhenCondition: 0];
    [threadLock unlock];
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

#pragma mark-
#pragma mark Add DICOM Database functions

#pragma deprecated (addFilesToDatabase:)
-(NSArray*)addFilesToDatabase:(NSArray*)newFilesArray // __deprecated
{
    N2LogStackTrace( @"****** deprecated function");
    if( [NSThread isMainThread] == NO) N2LogStackTrace( @"********* We should be on MAIN thread for accessing objects from _database object");
    return [_database objectsWithIDs:[_database addFilesAtPaths:newFilesArray]];
}

#pragma deprecated (addFilesToDatabase::)
-(NSArray*)addFilesToDatabase:(NSArray*)newFilesArray :(BOOL)onlyDICOM // __deprecated
{
    N2LogStackTrace( @"****** deprecated function");
    if( [NSThread isMainThread] == NO) N2LogStackTrace( @"********* We should be on MAIN thread for accessing objects from _database object");
    return [_database objectsWithIDs:[_database addFilesAtPaths:newFilesArray postNotifications:YES dicomOnly:onlyDICOM rereadExistingItems:NO]];
}

#pragma deprecated (addFilesToDatabase:onlyDICOM:produceAddedFiles:)
-(NSArray*) addFilesToDatabase:(NSArray*) newFilesArray onlyDICOM:(BOOL) onlyDICOM  produceAddedFiles:(BOOL) produceAddedFiles // __deprecated
{
    N2LogStackTrace( @"****** deprecated function");
    if( [NSThread isMainThread] == NO) N2LogStackTrace( @"********* We should be on MAIN thread for accessing objects from _database object");
    return [_database objectsWithIDs:[_database addFilesAtPaths:newFilesArray postNotifications:produceAddedFiles dicomOnly:onlyDICOM rereadExistingItems:NO]];
}

#pragma deprecated (addFilesToDatabase:onlyDICOM:produceAddedFiles:parseExistingObject:)
-(NSArray*) addFilesToDatabase:(NSArray*) newFilesArray onlyDICOM:(BOOL) onlyDICOM  produceAddedFiles:(BOOL) produceAddedFiles parseExistingObject:(BOOL) parseExistingObject // __deprecated
{
    N2LogStackTrace( @"****** deprecated function");
    if( [NSThread isMainThread] == NO) N2LogStackTrace( @"********* We should be on MAIN thread for accessing objects from _database object");
    return [_database objectsWithIDs:[_database addFilesAtPaths:newFilesArray postNotifications:produceAddedFiles dicomOnly:onlyDICOM rereadExistingItems:parseExistingObject]];
}

#pragma mark-

#pragma deprecated
+(NSArray*)addFiles:(NSArray*)newFilesArray toContext:(NSManagedObjectContext*)context toDatabase:(BrowserController*)browserController onlyDICOM:(BOOL)onlyDICOM notifyAddedFiles:(BOOL)notifyAddedFiles parseExistingObject:(BOOL)parseExistingObject dbFolder:(NSString*)dbFolder // __deprecated
{
    N2LogStackTrace( @"****** deprecated function");
    DicomDatabase* db = [DicomDatabase databaseForContext:context];
    if (!db && browserController) db = [browserController database];
    if (!db && dbFolder) db = [DicomDatabase databaseAtPath:dbFolder];
    if (!db && (context || dbFolder)) db = [[[DicomDatabase alloc] initWithPath:dbFolder context:context] autorelease];
    if (!db) N2LogError(@"couldn't identify database");
    return [db objectsWithIDs:[db addFilesAtPaths:newFilesArray postNotifications:notifyAddedFiles dicomOnly:onlyDICOM rereadExistingItems:parseExistingObject]];
}

#pragma deprecated
+(NSArray*)addFiles:(NSArray*)newFilesArray toContext:(NSManagedObjectContext*)context toDatabase:(BrowserController*)browserController onlyDICOM:(BOOL)onlyDICOM notifyAddedFiles:(BOOL)notifyAddedFiles parseExistingObject:(BOOL)parseExistingObject dbFolder:(NSString*)dbFolder generatedByOsiriX:(BOOL)generatedByOsiriX // __deprecated
{
    N2LogStackTrace( @"****** deprecated function");
    DicomDatabase* db = [DicomDatabase databaseForContext:context];
    if (!db && browserController) db = [browserController database];
    if (!db && dbFolder) db = [DicomDatabase databaseAtPath:dbFolder];
    if (!db && (context || dbFolder)) db = [[[DicomDatabase alloc] initWithPath:dbFolder context:context] autorelease];
    if (!db) N2LogError(@"couldn't identify database");
    return [db objectsWithIDs:[db addFilesAtPaths:newFilesArray postNotifications:notifyAddedFiles dicomOnly:onlyDICOM rereadExistingItems:parseExistingObject generatedByOsiriX:generatedByOsiriX]];
}

#pragma deprecated
+(NSArray*) addFiles:(NSArray*) newFilesArray toContext: (NSManagedObjectContext*) context toDatabase: (BrowserController*) browserController onlyDICOM: (BOOL) onlyDICOM  notifyAddedFiles: (BOOL) notifyAddedFiles parseExistingObject: (BOOL) parseExistingObject dbFolder: (NSString*) dbFolder generatedByOsiriX: (BOOL) generatedByOsiriX mountedVolume: (BOOL) mountedVolume // __deprecated
{
    N2LogStackTrace( @"****** deprecated function");
    DicomDatabase* db = [DicomDatabase databaseForContext:context];
    if (!db && browserController) db = [browserController database];
    if (!db && dbFolder) db = [DicomDatabase databaseAtPath:dbFolder];
    if (!db && (context || dbFolder)) db = [[[DicomDatabase alloc] initWithPath:dbFolder context:context] autorelease];
    if (!db) N2LogError(@"couldn't identify database");
    return [db objectsWithIDs:[db addFilesAtPaths:newFilesArray postNotifications:notifyAddedFiles dicomOnly:onlyDICOM rereadExistingItems:parseExistingObject generatedByOsiriX:generatedByOsiriX]];
}

#pragma deprecated
+(NSArray*)addFiles:(NSArray*)newFilesArray toContext:(NSManagedObjectContext*)context onlyDICOM:(BOOL)onlyDICOM  notifyAddedFiles:(BOOL)notifyAddedFiles parseExistingObject:(BOOL)parseExistingObject dbFolder:(NSString*)dbFolder // __deprecated
{
    N2LogStackTrace( @"****** deprecated function");
    DicomDatabase* db = [DicomDatabase databaseForContext:context];
    if (!db && dbFolder) db = [DicomDatabase databaseAtPath:dbFolder];
    if (!db && (context || dbFolder)) db = [[[DicomDatabase alloc] initWithPath:dbFolder context:context] autorelease];
    if (!db) N2LogError(@"couldn't identify database");
    return [db objectsWithIDs:[db addFilesAtPaths:newFilesArray postNotifications:notifyAddedFiles dicomOnly:onlyDICOM rereadExistingItems:parseExistingObject]];
}

#pragma deprecated
-(NSArray*)subAddFilesToDatabase:(NSArray*)newFilesArray onlyDICOM:(BOOL)onlyDICOM produceAddedFiles:(BOOL)produceAddedFiles parseExistingObject:(BOOL)parseExistingObject context:(NSManagedObjectContext*)context dbFolder:(NSString*)dbFolder // __deprecated
{
    N2LogStackTrace( @"****** deprecated function");
    DicomDatabase* db = [DicomDatabase databaseForContext:context];
    if (!db && dbFolder) db = [DicomDatabase databaseAtPath:dbFolder];
    if (!db) db = _database;
    return [db objectsWithIDs:[db addFilesAtPaths:newFilesArray postNotifications:produceAddedFiles dicomOnly:onlyDICOM rereadExistingItems:parseExistingObject]];
}

#pragma deprecated
-(NSArray*)addFilesToDatabase:(NSArray*)newFilesArray onlyDICOM:(BOOL)onlyDICOM safeRebuild:(BOOL)safeRebuild produceAddedFiles:(BOOL)produceAddedFiles { // __deprecated // notice: the "safeRebuild" seemed to be already ignored before the DicomDatabase transition
    
    N2LogStackTrace( @"****** deprecated function");
    if( [NSThread isMainThread] == NO) N2LogStackTrace( @"********* We should be on MAIN thread for accessing objects from _database object");
    return [_database objectsWithIDs:[_database addFilesAtPaths:newFilesArray postNotifications:produceAddedFiles dicomOnly:onlyDICOM rereadExistingItems:NO]];
}

#pragma deprecated
-(NSArray*)addFilesToDatabase:(NSArray*)newFilesArray onlyDICOM:(BOOL)onlyDICOM produceAddedFiles:(BOOL)produceAddedFiles parseExistingObject:(BOOL)parseExistingObject context:(NSManagedObjectContext*)context dbFolder:(NSString*)dbFolder // __deprecated
{
    N2LogStackTrace( @"****** deprecated function");
    DicomDatabase* db = [DicomDatabase databaseForContext:context];
    if (!db && dbFolder) db = [DicomDatabase databaseAtPath:dbFolder];
    if (!db) db = _database;
    return [db objectsWithIDs:[db addFilesAtPaths:newFilesArray postNotifications:produceAddedFiles dicomOnly:onlyDICOM rereadExistingItems:parseExistingObject]];
}

#pragma mark-


- (void) addFilesAndFolderToDatabase:(NSArray*) filenames
{
    [self addFilesAndFolderToDatabase: filenames options: nil];
}

- (void) addFilesAndFolderToDatabase:(NSArray*) filenames options:(NSDictionary*) options
{
    NSFileManager       *defaultManager = [NSFileManager defaultManager];
    NSMutableArray		*filesArray;
    BOOL				isDirectory = NO;
    
    filesArray = [[[NSMutableArray alloc] initWithCapacity:0] autorelease];
    NSMutableSet *dicomdirReferencedPaths = [NSMutableSet set];
    
    for( NSString *filename in filenames)
    {
        NSAutoreleasePool *pool = [NSAutoreleasePool new];
        
        @try
        {
            if( [[filename lastPathComponent] characterAtIndex: 0] != '.')
            {
                if([defaultManager fileExistsAtPath: filename isDirectory:&isDirectory])     // A directory
                {
                    if( isDirectory && [[filename pathExtension] isEqualToString: @"pages"] == NO && [[filename pathExtension] isEqualToString: @"app"] == NO)
                    {
                        // A root index is authoritative for this selected folder. Do not
                        // append the bundled viewer and then inspect every file again.
                        NSArray *children = [defaultManager contentsOfDirectoryAtPath:filename error:nil];
                        NSString *index = [DicomDatabase _findDicomdirIn:[filename stringsByAppendingPaths:children]];
                        NSArray *references = index ? [DicomDatabase referencedFilesInDICOMDIR:index] : nil;
                        if (references.count)
                        {
                            [filesArray addObjectsFromArray:references];
                            [dicomdirReferencedPaths addObjectsFromArray:references];
                            [pool release];
                            continue;
                        }
                        NSString    *pathname;
                        NSString	*folderSkip = nil;
                        NSDirectoryEnumerator *enumer = [[NSFileManager defaultManager] enumeratorAtPath: filename];
                        
                        while (pathname = [enumer nextObject])
                        {
                            NSAutoreleasePool *p = [NSAutoreleasePool new];
                            
                            @try
                            {
                                NSString * itemPath = [filename stringByAppendingPathComponent: pathname];
                                id fileType = [[enumer fileAttributes] objectForKey:NSFileType];
                                
                                if ([fileType isEqual:NSFileTypeRegular])
                                {
                                    BOOL skip = NO;
                                    
                                    if( folderSkip && [pathname length] >= [folderSkip length])
                                        if( [[pathname substringToIndex: [folderSkip length]] isEqualToString: folderSkip])
                                            skip = YES;
                                    
                                    if( skip == NO)
                                    {
                                        folderSkip = nil;
                                        
                                        if( [[itemPath lastPathComponent] characterAtIndex: 0] != '.')
                                        {
                                            if( [[itemPath pathExtension] isEqualToString: @"zip"] || [[itemPath pathExtension] isEqualToString: @"osirixzip"])
                                            {
                                                NSString *unzipPath = [@"/tmp" stringByAppendingPathComponent: @"unzip_folder"];
                                                
                                                [[NSFileManager defaultManager] removeItemAtPath: unzipPath error: nil];
                                                [[NSFileManager defaultManager] createDirectoryAtPath: unzipPath withIntermediateDirectories:YES attributes:nil error:NULL];
                                                
                                                [self askForZIPPassword: itemPath destination: unzipPath];
                                                
                                                static int uniqueZipFolder = 1;
                                                NSString *uniqueFolder = [NSString stringWithFormat: @"unzip_folder_A%d", uniqueZipFolder++];
                                                [[NSFileManager defaultManager] moveItemAtPath: unzipPath toPath: [self.database.incomingDirPath stringByAppendingPathComponent: uniqueFolder] error: nil];
                                            }
                                            else if( [[[itemPath lastPathComponent] uppercaseString] isEqualToString:@"DICOMDIR"] || [[[itemPath lastPathComponent] uppercaseString] isEqualToString:@"DICOMDIR."])
                                                [self addDICOMDIR: itemPath : filesArray];
                                            
                                            else [filesArray addObject:itemPath];
                                        }
                                    }
                                }
                                else if( [[pathname pathExtension] isEqualToString:@"app"])
                                {
                                    folderSkip = pathname;
                                }
                            }
                            @catch( NSException *e)
                            {
                                N2LogExceptionWithStackTrace(e/*, @"addFilesAndFolderToDatabase 2"*/);
                            }
                            
                            [p release];
                        }
                    }
                    else    // A file
                    {
                        if( [[filename pathExtension] isEqualToString: @"zip"] || [[filename pathExtension] isEqualToString: @"osirixzip"])
                        {
                            NSString *unzipPath = [@"/tmp" stringByAppendingPathComponent: @"unzip_folder"];
                            
                            [[NSFileManager defaultManager] removeItemAtPath: unzipPath error: nil];
                            [[NSFileManager defaultManager] createDirectoryAtPath: unzipPath withIntermediateDirectories:YES attributes:nil error:NULL];
                            
                            [self askForZIPPassword: filename destination: unzipPath];
                            
                            static int uniqueZipFolder = 1;
                            NSString *uniqueFolder = [NSString stringWithFormat: @"unzip_folder_B%d", uniqueZipFolder++];
                            [[NSFileManager defaultManager] moveItemAtPath: unzipPath toPath: [self.database.incomingDirPath stringByAppendingPathComponent: uniqueFolder] error: nil];
                        }
                        else if( [[[filename lastPathComponent] uppercaseString] isEqualToString:@"DICOMDIR"] || [[[filename lastPathComponent] uppercaseString] isEqualToString:@"DICOMDIR."])
                        {
                            NSArray *references = [DicomDatabase referencedFilesInDICOMDIR:filename];
                            if (references.count)
                            {
                                [filesArray addObjectsFromArray:references];
                                [dicomdirReferencedPaths addObjectsFromArray:references];
                            }
                            else
                                [self addDICOMDIR: filename :filesArray];
                        }
                        else if( [[filename pathExtension] isEqualToString: @"app"])
                        {
                        }
                        else [filesArray addObject: filename];
                    }
                }
            }
        }
        @catch (NSException* e)
        {
            N2LogExceptionWithStackTrace(e);
        }
        
        [pool release];
    }
    
    NSMutableDictionary *copyOptions = [NSMutableDictionary dictionaryWithObjectsAndKeys: [[NSUserDefaults standardUserDefaults] objectForKey: @"onlyDICOM"], @"onlyDICOM", [NSNumber numberWithBool: YES], @"async", [NSNumber numberWithBool: YES], @"addToAlbum",  [NSNumber numberWithBool: YES], @"selectStudy", nil];
    if( options)
        [copyOptions addEntriesFromDictionary: options];
    [copyOptions setObject:dicomdirReferencedPaths forKey:@"dicomdirReferencedPaths"];

    [self copyFilesIntoDatabaseIfNeeded: filesArray options: copyOptions];
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

#pragma mark-
#pragma mark Autorouting functions

- (void) testAutorouting
{
    // Test the routing filters
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"AUTOROUTINGACTIVATED"])
    {
        NSArray	*autoroutingRules = [[NSUserDefaults standardUserDefaults] arrayForKey: @"AUTOROUTINGDICTIONARY"];
        
        NSManagedObjectContext *context = self.database.managedObjectContext;
        
        // Take a study for the test
        NSFetchRequest	*dbRequest = [[[NSFetchRequest alloc] init] autorelease];
        [dbRequest setEntity: [[self.database.managedObjectModel entitiesByName] objectForKey:@"Study"]];
        [dbRequest setPredicate: [NSPredicate predicateWithValue:YES]];
        [dbRequest setFetchLimit: 1];
        
        NSError *error = nil;
        NSArray *studiesArray = [context executeFetchRequest:dbRequest error:&error];
        
        if( studiesArray.count > 0)
        {
            NSArray *images = [[[studiesArray objectAtIndex: 0] images] allObjects];
            
            for( NSDictionary *routingRule in autoroutingRules)
            {
                @try
                {
                    if( [[routingRule objectForKey:@"filterType"] intValue] == 0)
                    {
                        NSPredicate *predicate = [self smartAlbumPredicateString: [routingRule objectForKey: @"filter"]];
                        
                        // Test it on the first study...
                        [images filteredArrayUsingPredicate: predicate];
                    }
                }
                
                @catch( NSException *ne)
                {
                    HorosPresentAlert( NSLocalizedString(@"Routing Filter Error", nil), NSLocalizedString(@"Syntax error in this routing filter: %@\r\r%@\r\r%@", nil), nil, nil, nil, [routingRule objectForKey:@"name"], [routingRule objectForKey:@"filter"], [ne description]);
                    
                    [ne printStackTrace];
                }
            }
        }
        
    }
}

- (DicomStudy*) selectedStudy
{
    NSMutableArray *objects = [NSMutableArray array];
    
    [self filesForDatabaseMatrixSelection: objects onlyImages: NO];
    
    DicomImage *im = objects.lastObject;
    
    if( im == nil)
    {
        [self filesForDatabaseOutlineSelection: objects onlyImages: NO];
        im = objects.lastObject;
    }
    return im.series.study;
}

- (void) applyRoutingRule: (id) sender // For manually applying a routing rule, from the DB contextual menu
{
    BOOL matrixThumbnails = NO;
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
    {
        matrixThumbnails = YES;
        NSLog( @"applyRoutingRule from matrix");
    }
    
    NSMutableArray *objects = [NSMutableArray array];
    
    if( matrixThumbnails)
        [self filesForDatabaseMatrixSelection: objects onlyImages: NO];
    else
        [self filesForDatabaseOutlineSelection: objects onlyImages: NO];
    
    if( [sender representedObject]) // Only selected rule
    {
        [_database applyRoutingRules: [NSArray arrayWithObject: [sender representedObject]] toImages: objects];
    }
    else // All rules
    {
        [_database applyRoutingRules: nil toImages: objects];
    }
}

- (void)addFiles:(NSArray*)images withRule:(NSDictionary*)routingRule // __deprecated
{
    [_database addImages:images toSendQueueForRoutingRule:routingRule];
}

#pragma mark-
#pragma mark Database functions

- (void) regenerateAutoCommentsThread: (NSDictionary*) arrays
{
    @autoreleasepool
    {
        NSManagedObjectContext *context = self.database.independentContext;
        
        NSArray *studiesArray = [arrays objectForKey: @"studyArrayIDs"];
        
        NSString *commentField = [[NSUserDefaults standardUserDefaults] stringForKey: @"commentFieldForAutoFill"];
        
        BOOL studyLevel = [[NSUserDefaults standardUserDefaults] boolForKey: @"COMMENTSAUTOFILLStudyLevel"];
        BOOL seriesLevel = [[NSUserDefaults standardUserDefaults] boolForKey: @"COMMENTSAUTOFILLSeriesLevel"];
        BOOL commentsAutoFill = [[NSUserDefaults standardUserDefaults] boolForKey: @"COMMENTSAUTOFILL"];

        N2PerformManagedObjectContextBlockAndWait(context, ^{
        int x = 0;
        for( NSManagedObjectID *studyID in studiesArray)
        {
            DicomStudy *s = (DicomStudy*) [context objectWithID: studyID];
            
            [s willChangeValueForKey: commentField];
            [s setPrimitiveValue: 0L forKey: commentField];
            [s didChangeValueForKey: commentField];
        }
        
        for( NSManagedObjectID *studyID in studiesArray)
        {
            DicomStudy *s = (DicomStudy*) [context objectWithID: studyID];
            @try
            {
                [s willChangeValueForKey: commentField];
                
                if( studyLevel == YES && seriesLevel == NO && commentsAutoFill == YES)
                {
                    for( DicomSeries *series in s.imageSeries)
                    {
                        if( [DCMAbstractSyntaxUID isImageStorage: series.seriesSOPClassUID] && [DCMAbstractSyntaxUID isPDF: series.seriesSOPClassUID] == NO)
                        {
                            NSManagedObject *o = [[series valueForKey:@"images"] anyObject];
                            
                            @autoreleasepool
                            {
                                DicomFile *dcm = [[DicomFile alloc] init: [o valueForKey:@"completePath"]];
                                
                                if( dcm)
                                {
                                    if( [[dcm elementForKey:@"commentsAutoFill"] length] > [[s valueForKey: commentField] length])
                                        [s setPrimitiveValue: [dcm elementForKey: @"commentsAutoFill"] forKey: commentField];
                                    else
                                        [s setPrimitiveValue: nil forKey: commentField];
                                    
                                    [dcm release];
                                }
                                
                                float p = (float) (x++) / (float) studiesArray.count;
                                [[NSThread currentThread] setProgress: p];
                                
                                if( x % 100 == 0)
                                    [context save: nil];
                            }
                            
                            break;
                        }
                    }
                }
                else
                    [s setPrimitiveValue: 0L forKey: commentField];
            }
            @catch (NSException *exception) {
                N2LogException( exception);
            }
            @finally {
                [s didChangeValueForKey: commentField];
            }
            
            if( [[NSThread currentThread] isCancelled])
                break;
        }
        
        NSArray *seriesArray = [arrays objectForKey: @"seriesArrayIDs"];
        
        int i = 0;
        for( NSManagedObjectID *seriesID in seriesArray)
        {
            @autoreleasepool
            {
                @try
                {
                    DicomSeries *series = (DicomSeries*) [context objectWithID: seriesID];
                    
                    if( [DCMAbstractSyntaxUID isImageStorage: series.seriesSOPClassUID] && [DCMAbstractSyntaxUID isPDF: series.seriesSOPClassUID] == NO)
                    {
                        NSManagedObject *o = [[series valueForKey:@"images"] anyObject];
                        
                        if( commentsAutoFill && seriesLevel)
                        {
                            DicomFile *dcm = [[DicomFile alloc] init: [o valueForKey:@"completePath"]];
                            
                            if( dcm)
                            {
                                if( [dcm elementForKey:@"commentsAutoFill"])
                                {
                                    [series willChangeValueForKey: commentField];
                                    [series setPrimitiveValue: [dcm elementForKey: @"commentsAutoFill"] forKey: commentField];
                                    [series didChangeValueForKey: commentField];
                                    
                                    if( studyLevel)
                                    {
                                        NSManagedObject *study = [series valueForKey: @"study"];
                                        
                                        if( [study valueForKey: commentField] == nil || [[study valueForKey: commentField] isEqualToString:@""])
                                        {
                                            [study willChangeValueForKey: commentField];
                                            [study setPrimitiveValue: [dcm elementForKey: @"commentsAutoFill"] forKey: commentField];
                                            [study didChangeValueForKey: commentField];
                                        }
                                    }
                                }
                                else
                                {
                                    [series willChangeValueForKey: commentField];
                                    [series setPrimitiveValue: 0L forKey: commentField];
                                    [series didChangeValueForKey: commentField];
                                }
                                [dcm release];
                            }
                        }
                        else
                        {
                            [series willChangeValueForKey: commentField];
                            [series setPrimitiveValue: 0L forKey: commentField];
                            [series didChangeValueForKey: commentField];
                        }
                    }
                }
                @catch ( NSException *e)
                {
                    N2LogExceptionWithStackTrace(e);
                }
            }
            
            float p = (float) (i++) / (float) seriesArray.count;
            [[NSThread currentThread] setProgress: p];
            
            if( i % 100 == 0)
                [context save: nil];
            
            if( [[NSThread currentThread] isCancelled])
                break;
        }
        
        [context save: nil];
        });
        
        [self performSelectorOnMainThread: @selector( outlineViewRefresh)  withObject: nil waitUntilDone: NO];
    }
}

- (IBAction) regenerateAutoComments:(id) sender;
{
    if( HorosPresentInformationalAlert(	NSLocalizedString(@"Regenerate Auto Comments", nil),
                                     NSLocalizedString(@"Are you sure you want to regenerate the comments field? It will delete the existing comments of studies and series.", nil),
                                     NSLocalizedString(@"OK",nil),
                                     NSLocalizedString(@"Cancel",nil),
                                     nil) == HorosAlertResponseFirstButton)
    {
        NSArray *studiesArray = nil;
        
        if( sender == nil) // Apply to all studies
        {
            // Find all studies
            NSFetchRequest	*dbRequest = [[[NSFetchRequest alloc] init] autorelease];
            [dbRequest setResultType: NSManagedObjectIDResultType];
            [dbRequest setEntity: [[self.database.managedObjectModel entitiesByName] objectForKey:@"Study"]];
            [dbRequest setPredicate: [NSPredicate predicateWithValue:YES]];
            
            NSError *error = nil;
            
            studiesArray = [self.database.managedObjectContext executeFetchRequest:dbRequest error:&error];
        }
        else
        {
            NSMutableArray *selectedStudies = [NSMutableArray array];
            
            NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
            if( [databaseOutline selectedRow] >= 0)
            {
                for( int x = 0; x < [selectedRows count] ; x++)
                {
                    NSUInteger row = 0;
                    if( x == 0) row = [selectedRows firstIndex];
                    else row = [selectedRows indexGreaterThanIndex: row];
                    
                    id object = [databaseOutline itemAtRow: row];
                    
                    if( [object isKindOfClass:[DicomStudy class]])
                        [selectedStudies addObject: object];
                    
                    if( [object isKindOfClass:[DicomSeries class]])
                        [selectedStudies addObject: [object valueForKey: @"study"]];
                }
            }
            
            studiesArray = [selectedStudies valueForKey: @"objectID"];
        }
        
        NSArray *seriesArray = nil;
        
        if( sender == nil) // Apply to all studies
        {
            // Find all series
            NSFetchRequest *dbRequest = [[[NSFetchRequest alloc] init] autorelease];
            [dbRequest setResultType: NSManagedObjectIDResultType];
            [dbRequest setEntity: [[self.database.managedObjectModel entitiesByName] objectForKey:@"Series"]];
            [dbRequest setPredicate: [NSPredicate predicateWithValue:YES]];
            
            NSError *error = nil;
            
            seriesArray = [self.database.managedObjectContext executeFetchRequest:dbRequest error:&error];
        }
        else
        {
            NSMutableArray *selectedSeries = [NSMutableArray array];
            
            NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
            if( [databaseOutline selectedRow] >= 0)
            {
                for( int x = 0; x < [selectedRows count] ; x++)
                {
                    NSUInteger row = 0;
                    if( x == 0) row = [selectedRows firstIndex];
                    else row = [selectedRows indexGreaterThanIndex: row];
                    
                    NSManagedObject	*object = [databaseOutline itemAtRow: row];
                    
                    if( [object isKindOfClass: [DicomStudy class]])
                        [selectedSeries addObjectsFromArray: [[object valueForKey: @"series"] allObjects]];
                    
                    if( [object isKindOfClass: [DicomSeries class]])
                        [selectedSeries addObject: object];
                }
            }
            
            seriesArray = [selectedSeries valueForKey: @"objectID"];
        }
        
        NSThread *t = nil;
        t = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(regenerateAutoCommentsThread:) object:[NSDictionary dictionaryWithObjectsAndKeys: studiesArray, @"studyArrayIDs", seriesArray, @"seriesArrayIDs", nil]] autorelease];
        
        t.name = NSLocalizedString( @"Regenerate Auto Comments...", nil);
        t.status = N2LocalizedSingularPluralCount( [studiesArray count], NSLocalizedString(@"study", nil), NSLocalizedString(@"studies", nil));
        t.supportsCancel = YES;
        [[ThreadsManager defaultManager] addThreadAndStart: t];
    }
}

- (void)defaultAlbums:(id)sender
{
    [self.database addDefaultAlbums];
    
    @synchronized (self)
    {
        _cachedAlbumsContext = nil;
    }
    
    [self albumsInDatabase];
    
    [self refreshAlbums];
}

// ------------------

- (void) addDICOMDIR:(NSString*) dicomdir :(NSMutableArray*) files
{
    DicomDirParser *parsed = [[DicomDirParser alloc] init: dicomdir];
    
    [parsed parseArray: files];
    
    [parsed release];
}

-(NSArray*) addURLToDatabaseFiles:(NSArray*) URLs
{
    NSMutableArray	*localFiles = [NSMutableArray array];
    
    // FIRST DOWNLOAD FILES TO LOCAL DATABASE
    
    for( NSURL *url in URLs)
    {
        HorosActivityToken *activity = url.isFileURL ? nil : [HorosActivityToken beginActivity];
        NSData *data = nil;
        @try {
            data = [NSData dataWithContentsOfURL: url];
        } @finally {
            [activity stop];
        }
        
        if( data)
        {
            NSString *dstPath = [self.database uniquePathForNewDataFileWithExtension:@"dcm"];
            [data writeToFile:dstPath  atomically:YES];
            [localFiles addObject:dstPath];
        }
    }
    
    // THEN, LOAD THEM
    [self.database addFilesAtPaths:localFiles];
    
    return localFiles;
}

- (void)addURLToDatabaseEnd: (id)sender
{
    if( [sender tag] == 1)
    {
        [[NSUserDefaults standardUserDefaults] setObject: [urlString stringValue] forKey: @"LASTURL"];
        NSArray *result = [self addURLToDatabaseFiles: [NSArray arrayWithObject: [NSURL URLWithString: [urlString stringValue]]]];
        
        if( [result count] == 0)
        {
            HorosPresentCriticalAlert(NSLocalizedString(@"URL Error",nil), NSLocalizedString(@"I'm not able to download this file.",nil),NSLocalizedString( @"OK",nil), nil, nil);
        }
        else
        {
            [urlWindow orderOut:sender];
            HorosEndSheetWithReturnCode(urlWindow, [sender tag]);
        }
    }
    else
    {
        [urlWindow orderOut:sender];
        HorosEndSheetWithReturnCode(urlWindow, [sender tag]);
    }
}

- (void)addURLToDatabase: (id)sender
{
    [urlString setStringValue: [[NSUserDefaults standardUserDefaults] stringForKey: @"LASTURL"]];
    HorosBeginSheet(urlWindow, self.window, self, nil, nil);
}

- (void) subSelectFilesAndFoldersToAdd: (NSArray*) filenames
{
    [self subSelectFilesAndFoldersToAdd: filenames options: nil];
}

- (void) subSelectFilesAndFoldersToAdd: (NSArray*) filenames options: (NSDictionary*) options
{
    if( [filenames count] == 1 && [[[filenames objectAtIndex: 0] pathExtension] isEqualToString: @"sql"])  // It's a database file!
    {
        [self setDatabase:[DicomDatabase databaseAtPath:filenames.firstObject]];
    }
    else
        [self addFilesAndFolderToDatabase: filenames options: options];
}

- (IBAction)selectFilesAndFoldersToAdd: (id)sender
{
    NSOpenPanel         *oPanel = [NSOpenPanel openPanel];
    
    [self.window makeKeyAndOrderFront:sender];
    
    [oPanel setAllowsMultipleSelection:YES];
    [oPanel setCanChooseDirectories:YES];
    
    [oPanel beginWithCompletionHandler:^(NSInteger result) {
        if (result != NSModalResponseOK)
            return;
        
        [self subSelectFilesAndFoldersToAdd:[oPanel.URLs valueForKeyPath:@"path"]];
    }];
}

- (void) checkIfLocalStudyHasMoreOrSameNumberOfImagesOfADistantStudy: (NSArray*) studiesToCheck
{
    if( studiesToCheck == nil) // Take current selected study
    {
        NSManagedObject *item = [databaseOutline itemAtRow: [[databaseOutline selectedRowIndexes] firstIndex]];
        DicomStudy *studySelected = [[item valueForKey: @"type"] isEqualToString: @"Study"] ? item : [item valueForKey: @"study"];
        
        if( studySelected)
            studiesToCheck = [NSArray arrayWithObject: studySelected];
    }
    
    //If PACS On-Demand is activated, check if a local study has more or same number of images of a distant study
    NSMutableArray *patientStudies = [NSMutableArray array];
    
    for( DicomStudy *study in studiesToCheck)
    {
        if( study != (DicomStudy*) [NSNull null] && [patientStudies containsObject: study] == NO && self.comparativePatientUID && [self.comparativePatientUID compare: study.patientUID options: NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] == NSOrderedSame)
            [patientStudies addObject: study];
    }
    
    if( patientStudies.count && self.comparativeStudies.count)
    {
        NSMutableArray *copyComparativeStudies = [NSMutableArray arrayWithArray: self.comparativeStudies];
        BOOL modifications = NO;
        
        for( id distantStudy in [NSArray arrayWithArray: copyComparativeStudies])
        {
            if( [distantStudy isKindOfClass: [DCMTKStudyQueryNode class]])
            {
                DicomStudy *localStudy = nil;
                
                for( DicomStudy *localAddedStudy in patientStudies)
                {
                    if( [localAddedStudy.studyInstanceUID isEqualToString: [distantStudy valueForKey: @"studyInstanceUID"]])
                        localStudy = localAddedStudy;
                }
                
                if( localStudy && [[localStudy rawNoFiles] intValue] >= [[distantStudy noFiles] intValue])
                {
                    modifications = YES;
                    [copyComparativeStudies replaceObjectAtIndex: [copyComparativeStudies indexOfObject: distantStudy] withObject: localStudy];
                }
            }
        }
        
        if( modifications)
            [self refreshComparativeStudies: copyComparativeStudies];
    }
}

-(void)_observeDatabaseAddNotification:(NSNotification*)notification
{
    if( self.database == nil || notification.object != self.database)
        return;
    
    if (![NSThread isMainThread])
        [self performSelectorOnMainThread:@selector(_observeDatabaseAddNotification:) withObject:notification waitUntilDone:NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
    else
    {
        [ROIsAndKeyImagesCache release]; ROIsAndKeyImagesCache = nil;
        [ROIsImagesCache release]; ROIsImagesCache = nil;
        [KeyImagesCache release]; KeyImagesCache = nil;
        
        [lastROIsAndKeyImagesSelectedFiles release]; lastROIsAndKeyImagesSelectedFiles = nil;
        [lastROIsImagesSelectedFiles release]; lastROIsImagesSelectedFiles = nil;
        [lastKeyImagesSelectedFiles release]; lastKeyImagesSelectedFiles = nil;

        // Independent imports do not advance this database's cache timestamp.
        [self invalidateSamePatientStudyGroupCache];
        [self invalidateSmartAlbumFetch];
        if (!_pendingImportedStudyIDs) _pendingImportedStudyIDs = [[NSMutableSet alloc] init];
        for (DicomImage *image in [notification.userInfo objectForKey:OsirixAddToDBNotificationImagesArray]) {
            if (image.isDeleted || image.managedObjectContext != _database.managedObjectContext) continue;
            DicomStudy *study = image.series.study;
            if (study && !study.isDeleted) [_pendingImportedStudyIDs addObject:study.objectID];
        }
        _benchmarkDatabaseImportRefresh |= [notification.userInfo objectForKey:@"HorosIncomingTrace"] != nil;

        // Bound list redraws, not imports. Do not restart this deadline as more files arrive.
        if (!_databaseImportRefreshScheduled) {
            _databaseImportRefreshScheduled = YES;
            [self performSelector:@selector(refreshAfterDatabaseImport) withObject:nil afterDelay:MAX(0.5, _databaseImportRefreshDelay)
                          inModes:@[NSRunLoopCommonModes]];
        }
    }
}

-(void)refreshAfterDatabaseImport
{
    if (_databaseOutlineEditingItem)
    {
        _databaseImportRefreshScheduled = NO;
        _databaseOutlineRefreshDeferred = YES;
        return;
    }
    _databaseImportRefreshScheduled = NO;
    BOOL benchmark = _benchmarkDatabaseImportRefresh;
    _benchmarkDatabaseImportRefresh = NO;
    NSArray *studyIDs = [_pendingImportedStudyIDs allObjects];
    [_pendingImportedStudyIDs removeAllObjects];
    if (!_database) return;

    [self invalidateDatabaseOutlineDerivedValues];
    CFTimeInterval started = CACurrentMediaTime();
    [self invalidateSmartAlbumFetch];
    [self outlineViewRefresh];
    [self refreshAlbums];
    [self checkIfLocalStudyHasMoreOrSameNumberOfImagesOfADistantStudy:[_database objectsWithIDs:studyIDs]];
    // Leave breathing room on large databases while retaining a bounded final refresh.
    _databaseImportRefreshDelay = MIN(5.0, MAX(0.5, 2.0 * (CACurrentMediaTime() - started)));
    if (benchmark) {
        static NSUInteger benchmarkCount = 0;
        if (benchmarkCount++ < 256) {
            CFTimeInterval now = CACurrentMediaTime();
            NSLog(@"QRBROWSER import_refresh work=%.1fms studies=%lu clock=%.6f",
                  (now - started) * 1000, (unsigned long)studyIDs.count, now);
        }
    }
}

-(void)cancelPendingDatabaseImportRefresh
{
    _databaseImportRefreshDelay = 0;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshAfterDatabaseImport) object:nil];
    _databaseImportRefreshScheduled = NO;
    _benchmarkDatabaseImportRefresh = NO;
    _databaseOutlineRefreshDeferred = NO;
    [_pendingImportedStudyIDs release];
    _pendingImportedStudyIDs = nil;
}

-(void)_refreshDatabaseDisplay
{
    [self invalidateSmartAlbumFetch];
    [self outlineViewRefresh];
    [self refreshAlbums];
}

-(void)_observeDatabaseDidChangeContextNotification:(NSNotification*)notification
{
    if (![NSThread isMainThread])
        [self performSelectorOnMainThread:@selector(_observeDatabaseDidChangeContextNotification:) withObject:notification waitUntilDone:NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
    else
    {
        [self resetDatabaseOutlineDerivedCache];
        [self invalidateSmartAlbumFetch];
        [self outlineViewRefresh];
        [self refreshAlbums];
    }
}

-(void)_observeDatabaseInvalidateAlbumsCacheNotification:(NSNotification*)notification
{
    if( [NSThread isMainThread] == NO)
    {
        [self performSelectorOnMainThread:@selector(_observeDatabaseInvalidateAlbumsCacheNotification:) withObject:notification waitUntilDone:NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
        return;
    }

    [self invalidateSmartAlbumFetch];
    @synchronized (self)
    {
        _cachedAlbumsContext = nil;
    }
}

-(void)resetToLocalDatabase
{
    [self setDatabase:[DicomDatabase activeLocalDatabase]];
}

+(BOOL)automaticallyNotifiesObserversForKey:(NSString*)key
{
    if ([key isEqualToString:@"database"])
        return NO;
    return [super automaticallyNotifiesObserversForKey:key];
}

-(void) willChangeContext
{
    [self resetDatabaseOutlineDerivedCache];
    [self cancelPendingDatabaseImportRefresh];
    [self waitForRunningProcesses];
    
    @synchronized( previewPixThumbnails)
    {
        [matrixLoadIconsThread cancel];
        [matrixLoadIconsThread release];
        matrixLoadIconsThread = nil;
    }
    
    self.comparativePatientUID = nil;
    self.comparativeStudies = nil;
    
    @synchronized( smartAlbumDistantArraySync)
    {
        [smartAlbumDistantArray release];
        smartAlbumDistantArray = nil;
    }
    
    [outlineViewArray release];
    outlineViewArray = nil;
    
    [cachedFilesForDatabaseOutlineSelectionSelectedFiles release]; cachedFilesForDatabaseOutlineSelectionSelectedFiles = nil;
    [cachedFilesForDatabaseOutlineSelectionCorrespondingObjects release]; cachedFilesForDatabaseOutlineSelectionCorrespondingObjects = nil;
    [cachedFilesForDatabaseOutlineSelectionTreeObjects release]; cachedFilesForDatabaseOutlineSelectionTreeObjects = nil;
    [cachedFilesForDatabaseOutlineSelectionIndex release]; cachedFilesForDatabaseOutlineSelectionIndex = nil;
    
    [ROIsAndKeyImagesCache release]; ROIsAndKeyImagesCache = nil;
    [ROIsImagesCache release]; ROIsImagesCache = nil;
    [KeyImagesCache release]; KeyImagesCache = nil;
    
    [lastROIsAndKeyImagesSelectedFiles release]; lastROIsAndKeyImagesSelectedFiles = nil;
    [lastROIsImagesSelectedFiles release]; lastROIsImagesSelectedFiles = nil;
    [lastKeyImagesSelectedFiles release]; lastKeyImagesSelectedFiles = nil;
    
    @synchronized (self)
    {
        _cachedAlbumsContext = nil;
    }
    
    [databaseOutline reloadData];
    [albumTable reloadData];
    [comparativeTable reloadData];
}

-(void)setDatabase:(DicomDatabase*)db
{
    [[db retain] autorelease]; // avoid multithreaded release
    
    if( [NSThread isMainThread] == NO)
        N2LogStackTrace( @"setDatabase MUST be performed on MAIN thread");
    
    if (_database != db)
    {
        if (_databaseOutlineEditingItem && ![self.window makeFirstResponder:databaseOutline]) return;
        [self cancelPendingDatabaseImportRefresh];
        @try
        {
            [self invalidateSmartAlbumFetch];
            [[LogManager currentLogManager] resetLogs];
            
            [self willChangeValueForKey:@"database"];
            
            [self saveLoadAlbumsSortDescriptors];
            
            [self waitForRunningProcesses];
            
            [_database save:nil];
            [_database autorelease]; _database = nil;
            
            [self willChangeContext];
            
            
            if (_database)
                [[NSNotificationCenter defaultCenter] removeObserver:self name:nil object:_database];
            
            [self.window display];
            
            [self resetLogWindowController];
            
            [[AppController sharedAppController] closeAllViewers: self];
            
            @try
            {
                if( [[NSUserDefaults standardUserDefaults] boolForKey: @"clearSearchAndTimeIntervalWhenSelectingAlbum"])
                    [self showEntireDatabase];
            }
            @catch (...) {
            }
            
            _database = [db retain];
            [_database renewManagedObjectContext]; // We want to be sure to use our 'clean' managedobjectcontext (not used in any other threads)
            
            if ([NSUserDefaults canActivateAnyLocalDatabase] && [db isLocal] && ![db isReadOnly])
                [DicomDatabase setActiveLocalDatabase:db];
            if (db)
                [self selectCurrentDatabaseSource];
            
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_observeDatabaseAddNotification:) name:_O2AddToDBAnywayNotification object:_database];
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_observeDatabaseDidChangeContextNotification:) name:OsirixDicomDatabaseDidChangeContextNotification object:_database];
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_observeDatabaseInvalidateAlbumsCacheNotification:) name:O2DatabaseInvalidateAlbumsCacheNotification object:_database];

            [_database initiateLegacyROISidecarBackfillIfNeeded];
            
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_newStudiesRefreshComparativeStudies:) name:OsirixAddNewStudiesDBNotification object:_database];
            
            [albumTable selectRowIndexes: [NSIndexSet indexSetWithIndex: 0] byExtendingSelection:NO];
            [self saveLoadAlbumsSortDescriptors];
            
            @synchronized(_albumNoOfStudiesCache)
            {
                [_albumNoOfStudiesCache removeAllObjects];
                [_distantAlbumNoOfStudiesCache removeAllObjects];
            }
            
            @try
            {
                [databaseOutline reloadData];
                [albumTable reloadData];
                [comparativeTable reloadData];
                
                [self.window display];
                [self setDBWindowTitle];
                [self refreshPACSOnDemandResults: self];
                
                [self setNetworkLogs];
                [self outlineViewRefresh];
                [self refreshMatrix: self];
                [self refreshAlbums];
                
                if( [QueryController currentQueryController])
                    [[QueryController currentQueryController] refresh: self];
                else if( [QueryController currentAutoQueryController])
                    [[QueryController currentAutoQueryController] refresh: self];
            }
            @catch (NSException* e)
            {
                N2LogExceptionWithStackTrace(e);
            }
            @finally {}
            
            [[LogManager currentLogManager] resetLogs];
        }
        @catch (...)
        {
            @throw;
        }
        @finally
        {
            [self didChangeValueForKey:@"database"];
        }
    }
}

-(void)openDatabaseIn:(NSString*)a Bonjour:(BOOL)isBonjour // __deprecated
{
    [self openDatabaseIn:a Bonjour:isBonjour refresh:NO];
}

-(void)openDatabaseIn:(NSString*)a Bonjour:(BOOL)isBonjour refresh:(BOOL)refresh // __deprecated
{
    if (isBonjour) [NSException raise:NSGenericException format:@"TODO do something smart :P"]; // TODO: hmmm
    DicomDatabase* db = isBonjour? nil : [DicomDatabase databaseAtPath:a];
    [self setDatabase:db];
}


- (void)openDatabaseInBonjour:(NSString*)path __deprecated {
    [self openDatabaseIn:path Bonjour:YES refresh:YES];
}

-(IBAction)openDatabase:(id)sender
{
    NSOpenPanel* oPanel	= [NSOpenPanel openPanel];
    oPanel.allowedContentTypes = HorosContentTypesForFilenameExtensions(@[@"sql"]);
    oPanel.directoryURL = [NSURL fileURLWithPath:_database.sqlFilePath];
    
    [oPanel beginWithCompletionHandler:^(NSInteger result) {
        if (result != NSModalResponseOK)
            return;
        
        if (oPanel.URL && ![_database.sqlFilePath isEqualToString:oPanel.URL.path])
        {
            self.database = [DicomDatabase databaseAtPath:oPanel.URL.path];
        }
    }];
}

-(IBAction) createDatabaseFolder:(id) sender
{
    NSOpenPanel		*oPanel		= [NSOpenPanel openPanel];
    
    [oPanel setCanChooseDirectories: YES];
    [oPanel setCanChooseFiles: NO];
    
    if( [sender tag] == 1)
    {
        [oPanel setPrompt: NSLocalizedString(@"Create", nil)];
        [oPanel setTitle: NSLocalizedString(@"Create a Database Folder", nil)];
    }
    else
    {
        [oPanel setPrompt: NSLocalizedString(@"Open", nil)];
        [oPanel setTitle: NSLocalizedString(@"Open a Database Folder", nil)];
    }
    
    oPanel.directoryURL = [NSURL fileURLWithPath:[self.database.baseDirPath stringByDeletingLastPathComponent]];
    
    
    [oPanel beginWithCompletionHandler:^(NSInteger result) {
        if (result != NSModalResponseOK)
            return;
        
        NSString *location = oPanel.URL.path;
        
        if( [[location lastPathComponent] isEqualToString:@"Horos Data"])
            location = [location stringByDeletingLastPathComponent];
        
        if( [[location lastPathComponent] isEqualToString:@"DATABASE.noindex"] && [[[location stringByDeletingLastPathComponent] lastPathComponent] isEqualToString:@"Horos Data"])
            location = [[location stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
        
        [self openDatabasePath: location];
    }];
}

- (void)showEntireDatabase
{
    self.timeIntervalType = 0;
    self.modalityFilter = nil;
    
    [albumTable selectRowIndexes: [NSIndexSet indexSetWithIndex: 0] byExtendingSelection:NO];
    self.searchString = @"";
}

- (void)setDBWindowTitle
{
    [self.window setTitle: _database? [_database name] : @""];
    
    if( [_database.baseDirPath hasPrefix: @"/tmp/"] || _database.isLocal == NO)
    {
        if( _database.sourcePath.length)
            [self.window setRepresentedFilename: _database.sourcePath];
        else
            [self.window setRepresentedFilename: @""];
    }else
        [self.window setRepresentedFilename: _database? _database.baseDirPath : @""];
}

- (NSString*)getDatabaseFolderFor: (NSString*)path // __deprecated
{
    BOOL isDirectory;
    
    if( [[NSFileManager defaultManager] fileExistsAtPath: path isDirectory: &isDirectory])
    {
        if( isDirectory == NO)
        {
            // It is a SQL file
            
            if( [[path pathExtension] isEqualToString:@"sql"] == NO) NSLog( @"**** No SQL extension ???");
            
            NSString *db = [NSString stringWithContentsOfFile:[[path stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"DBFOLDER_LOCATION"]
                                                     encoding:NSUTF8StringEncoding
                                                        error:NULL];
            
            if( db == nil)
            {
                NSString	*p = [[path stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"DATABASE.noindex"];
                
                if( [[NSFileManager defaultManager] fileExistsAtPath: p])
                {
                    db = [[path stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
                }
                else
                {
                    db = [_database.baseDirPath stringByDeletingLastPathComponent];
                }
            }
            
            return db;
        }
        else
        {
            return path;
        }
    }
    
    return nil;
}

- (NSString*)getDatabaseIndexFileFor: (NSString*)path {  // __deprecated
    BOOL isDirectory;
    
    if( [[NSFileManager defaultManager] fileExistsAtPath: path isDirectory: &isDirectory])
    {
        if( isDirectory)
        {
            // Default SQL file
            NSString	*index = [[path stringByAppendingPathComponent:@"Horos Data"] stringByAppendingPathComponent:@"Database.sql"];
            
            if( [[NSFileManager defaultManager] fileExistsAtPath: index])
            {
                return index;
            }
            
            return nil;
        }
        else
        {
            return path;
        }
    }
    
    return nil;
}

-(BOOL)isBonjour:(NSManagedObjectContext*)c // __deprecated
{
    DicomDatabase* db = [DicomDatabase databaseForContext:c];
    return ![db isLocal];
}

-(void)loadDatabase:(NSString*)path // __deprecated
{
    [self setDatabase:[DicomDatabase databaseAtPath:path]];
}

-(long)saveDatabase:(NSString*)path context:(NSManagedObjectContext*)context // __deprecated
{
    NSError* err = nil;
    DicomDatabase* database = [DicomDatabase databaseForContext:context];
    [database save:&err];
    return [err code];
}

// TODO: #pragma we know saveDatabase:context: is deprecated
-(long)saveDatabase // __deprecated
{
    return [self saveDatabase:nil context:self.database.managedObjectContext];
}

// TODO: #pragma we know saveDatabase:context: is deprecated
-(long)saveDatabase:(NSString*)path // __deprecated
{
    return [self saveDatabase:path context:self.database.managedObjectContext];
}

-(void)selectStudyWithObjectID:(NSManagedObjectID*)oid
{
    NSManagedObject* s = [self.database objectWithID:oid];
    DicomStudy *study = nil;
    
    if( [s isKindOfClass: [DicomStudy class]])
        study = (DicomStudy*) s;
    
    if( [s isKindOfClass: [DicomSeries class]])
        study = [s valueForKey: @"study"];
    
    if( [s isKindOfClass: [DicomImage class]])
        study = [s valueForKeyPath: @"series.study"];
    
    if( study)
        [self selectThisStudy: study];
}

- (BOOL) selectThisStudy: (NSManagedObject*)study
{
    if( self.database == nil)
        return NO;
    
    if( study == nil)
        return NO;
    
    @try {
        NSManagedObject *item = [databaseOutline itemAtRow: [[databaseOutline selectedRowIndexes] firstIndex]];
        DicomStudy *studySelected = [[item valueForKey: @"type"] isEqualToString: @"Study"] ? item : [item valueForKey: @"study"];
        
        if( [[study valueForKey: @"studyInstanceUID"] isEqualToString: [studySelected valueForKey: @"studyInstanceUID"]])
            return YES;
        
        if( [study isKindOfClass: [DicomStudy class]])
        {
            NSPersistentStoreCoordinator *sps = study.managedObjectContext.persistentStoreCoordinator;
            NSPersistentStoreCoordinator *dps = self.database.managedObjectContext.persistentStoreCoordinator;
            
            if( sps != nil)
            {
                if( sps != dps) // another database is selected, select the destination DB
                {
                    DicomDatabase *db = [DicomDatabase databaseForContext: [study managedObjectContext]];
                    
                    if( db)
                        [self setDatabase: db];
                    else
                        return NO;
                }
            }
            else return NO;
        }
        
        [self outlineViewRefresh];
        
        NSUInteger studyIndex = [[outlineViewArray valueForKey: @"studyInstanceUID"] indexOfObject: [study valueForKey: @"studyInstanceUID"]]; // We can have DicomStudy OR DCMTKQueryStudyNode... : search with studyInstanceUID
        NSInteger rowIndex = -1;
        
        if( studyIndex != NSNotFound)
            rowIndex = [databaseOutline rowForItem: [outlineViewArray objectAtIndex: studyIndex]];
        
        if( studyIndex == NSNotFound && (albumTable.selectedRow > 0 || self.searchString.length > 0 || self.timeIntervalType != 0))
        {
            if( [study isKindOfClass: [DicomStudy class]]) // It's a local study: we HAVE to find it ! Select the entire DB
            {
                [self showEntireDatabase];
                [self outlineViewRefresh];
                
                NSUInteger studyIndex = [[outlineViewArray valueForKey: @"studyInstanceUID"] indexOfObject: [study valueForKey: @"studyInstanceUID"]]; // We can have DicomStudy OR DCMTKQueryStudyNode... : search with studyInstanceUID
                if( studyIndex != NSNotFound)
                    rowIndex = [databaseOutline rowForItem: [outlineViewArray objectAtIndex: studyIndex]];
            }
        }
        
        if (rowIndex != -1)
        {
            [databaseOutline selectRowIndexes: [NSIndexSet indexSetWithIndex: rowIndex] byExtendingSelection: NO];
            [databaseOutline scrollRowToVisible: [databaseOutline selectedRow]];
            
            return YES;
        }
    }
    @catch ( NSException *e) {
        N2LogException( e);
    }
    
    return NO;
}

- (void) copyFilesThread: (NSDictionary*) dict
{
    [self.database performSelector:@selector(copyFilesThread:) withObject:dict];
}

- (IBAction) copyToDBFolder: (id) sender
{
    BOOL matrixThumbnails = NO;
    
    if (![_database isLocal]) return;
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
    {
        matrixThumbnails = YES;
        NSLog( @"copyToDBFolder from matrix");
    }
    
    NSMutableArray *objects = [NSMutableArray array];
    NSMutableArray *files;
    
    if( matrixThumbnails)
        files = [self filesForDatabaseMatrixSelection: objects onlyImages: NO];
    else
        files = [self filesForDatabaseOutlineSelection: objects onlyImages: NO];
    
    Wait *splash = [[Wait alloc] initWithString: NSLocalizedString(@"Copying linked files into Database...", nil) :YES];
    
    [splash showWindow:self];
    [[splash progress] setMaxValue:[objects count]];
    [splash setCancel: YES];
    
    
    [files removeDuplicatedStringsInSyncWithThisArray: objects];
    
    @try
    {
        for( NSManagedObject *im in objects)
        {
            if( [[im valueForKey: @"inDatabaseFolder"] boolValue] == NO)
            {
                NSString *srcPath = [im valueForKey:@"completePath"];
                NSString *extension = [srcPath pathExtension];
                
                if( [[im valueForKey: @"fileType"] hasPrefix: @"DICOM"])
                    extension = @"dcm";
                
                if( [extension isEqualToString:@""])
                    extension = @"dcm";
                
                NSString *dstPath = [self.database uniquePathForNewDataFileWithExtension:extension];
                
                if( [[NSFileManager defaultManager] copyItemAtPath:srcPath toPath:dstPath error:NULL])
                {
                    [[im valueForKey:@"series"] setValue: [NSNumber numberWithBool: NO] forKey:@"mountedVolume"];
                    
                    for( NSManagedObject *c in [[im valueForKeyPath: @"series.images"] allObjects]) // For multi frame files
                    {
                        if( [[c valueForKey:@"completePath"] isEqualToString: srcPath])
                        {
                            [c setValue: [NSNumber numberWithBool: YES] forKey:@"inDatabaseFolder"];
                            [c setValue: [dstPath lastPathComponent] forKey:@"path"];
                            [c setValue: [NSNumber numberWithBool: NO] forKey:@"mountedVolume"];
                        }
                    }
                }
            }
            
            [splash incrementBy:1];
            
            if( [splash aborted])
                break;
        }
    }
    @catch ( NSException *e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
    }
    [splash close];
    [splash autorelease];
}

- (void) copyFilesIntoDatabaseIfNeeded: (NSMutableArray*) filesInput options: (NSDictionary*) options
{
    if (![_database isLocal]) return;
    if( [filesInput count] == 0) return;
    
    BOOL COPYDATABASE = [[NSUserDefaults standardUserDefaults] boolForKey: @"COPYDATABASE"];
    int COPYDATABASEMODE = [[NSUserDefaults standardUserDefaults] integerForKey: @"COPYDATABASEMODE"];
    
    if( [options objectForKey: @"COPYDATABASE"])
        COPYDATABASE = [[options objectForKey: @"COPYDATABASE"] boolValue];
    
    if( [options objectForKey: @"COPYDATABASEMODE"])
        COPYDATABASEMODE = [[options objectForKey: @"COPYDATABASEMODE"] integerValue];
    
    
    NSMutableArray *newFilesToCopyList = [NSMutableArray arrayWithCapacity: [filesInput count]];
    NSString *INpath = [_database dataDirPath];
    
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    for( NSString *file in filesInput)
    {
        if( [[file commonPrefixWithString: INpath options: NSLiteralSearch] isEqualToString:INpath] == NO)
            [newFilesToCopyList addObject: file];
    }
    [pool release];
    
    BOOL copyFiles = NO;
    
    if( COPYDATABASE && [newFilesToCopyList count])
    {
        copyFiles = YES;
        
        switch (COPYDATABASEMODE)
        {
            case always:
                break;
                
            case notMainDrive:
            {
                NSArray *pathFilesComponent = [[filesInput objectAtIndex:0] pathComponents];
                
                if( [[[pathFilesComponent objectAtIndex: 1] uppercaseString] isEqualToString:@"VOLUMES"])
                    NSLog(@"not the main drive!");
                else
                    copyFiles = NO;
            }
                break;
                
            case cdOnly:
            {
                NSLog( @"%@", [filesInput objectAtIndex:0]);
                
                if( [BrowserController isItCD: [filesInput objectAtIndex:0]] == NO)
                    copyFiles = NO;
            }
                break;
                
            case ask:
                break;
        }
    }
    
    NSMutableArray *filesOutput = [NSMutableArray array];
    
    if( copyFiles)
    {
        NSString *OUTpath = [_database dataDirPath];
        
        [[NSFileManager defaultManager] confirmNoIndexDirectoryAtPath:OUTpath];
        
        if( [[options objectForKey: @"async"] boolValue])
        {
            NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithObjectsAndKeys: filesInput, @"filesInput", [NSNumber numberWithBool: YES], @"copyFiles", [NSNumber numberWithBool: [[options objectForKey: @"mountedVolume"] boolValue]], @"mountedVolume", nil];
            [dict addEntriesFromDictionary: options];
            
            NSThread *t = nil;
            if( [NSThread isMainThread] == NO)
                t = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:_database.independentDatabase selector:@selector(copyFilesThread:) object:dict] autorelease];
            else
                t = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:_database selector:@selector(copyFilesThread:) object:dict] autorelease];
            
            if( [[options objectForKey: @"mountedVolume"] boolValue]) t.name = NSLocalizedString( @"Copying and indexing files from CD/DVD...", nil);
            else t.name = NSLocalizedString( @"Copying and indexing files...", nil);
            t.status = N2LocalizedSingularPluralCount( [filesInput count], NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil));
            t.supportsCancel = YES;
            [[ThreadsManager defaultManager] addThreadAndStart: t];
        }
        else
        {
            Wait *splash = [[Wait alloc] initWithString: NSLocalizedString(@"Copying into Database...", nil)];
            
            [splash showWindow:self];
            [[splash progress] setMaxValue:[filesInput count]];
            [splash setCancel: YES];
            
            for( NSString *srcPath in filesInput)
            {
                NSAutoreleasePool   *pool = [[NSAutoreleasePool alloc] init];
                
                NSString *extension = [srcPath pathExtension];
                
                @try
                {
                    if( [[[srcPath stringByDeletingLastPathComponent] stringByDeletingLastPathComponent] isEqualToString:INpath] == NO)
                    {
                        DicomFile *curFile = [[DicomFile alloc] init: srcPath];
                        
                        if( curFile)
                        {
                            if( [[[curFile dicomElements] objectForKey: @"fileType"] hasPrefix: @"DICOM"])
                                extension = @"dcm";
                            
                            if( [extension isEqualToString:@""])
                                extension = @"dcm";
                            
                            if( [extension length] > 4 || [extension length] < 3)
                                extension = @"dcm";
                            
                            NSString *dstPath = [self.database uniquePathForNewDataFileWithExtension:extension];
                            
                            if( [[NSFileManager defaultManager] copyItemAtPath:srcPath toPath:dstPath error:NULL] == YES)
                            {
                                [filesOutput addObject:dstPath];
                            }
                            
                            if( [extension isEqualToString:@"hdr"])		// ANALYZE -> COPY IMG
                            {
                                [[NSFileManager defaultManager] copyItemAtPath:[[srcPath stringByDeletingPathExtension] stringByAppendingPathExtension:@"img"] toPath:[[dstPath stringByDeletingPathExtension] stringByAppendingPathExtension:@"img"] error:NULL];
                            }
                            
                            [curFile release];
                            curFile = nil;
                        }
                        else NSLog( @"**** DicomFile *curFile = nil");
                    }
                }
                @catch (NSException * e)
                {
                    N2LogExceptionWithStackTrace(e);
                }
                @finally {
                    [pool release];
                }
                [splash incrementBy:1];
                
                if( [splash aborted])
                    break;
            }
            
            [splash close];
            [splash autorelease];
        }
    }
    else
    {
        NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithObjectsAndKeys: filesInput, @"filesInput", [NSNumber numberWithBool: NO], @"copyFiles", [NSNumber numberWithBool: [[options objectForKey: @"mountedVolume"] boolValue]], @"mountedVolume", nil];
        
        
        [dict addEntriesFromDictionary: options];
        
        NSThread *t = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:_database selector:@selector(copyFilesThread:) object:dict] autorelease];
        
        if( [[options objectForKey: @"mountedVolume"] boolValue]) t.name = NSLocalizedString( @"Indexing files from CD/DVD...", nil);
        else t.name = NSLocalizedString( @"Indexing files...", nil);
        t.status = N2LocalizedSingularPluralCount( [filesInput count], NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil));
        t.supportsCancel = YES;
        [[ThreadsManager defaultManager] addThreadAndStart: t];
        
        filesOutput = filesInput;
    }
    
    return;
}

-(void)rebuildDatabaseThread:(NSArray*)io
{
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    @try
    {
        if( self.database != nil)
            NSLog( @"****** WARNING we should not be here if self.database != nil");
        
        DicomDatabase* database = [io objectAtIndex:0];
        BOOL complete = [[io objectAtIndex:1] boolValue];
        [database.independentDatabase rebuild:complete];
        [self performSelectorOnMainThread:@selector(setDatabase:) withObject:database waitUntilDone:NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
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

-(NSThread*)initiateRebuildDatabase:(BOOL)complete
{
    DicomDatabase* database = [[self.database retain] autorelease];
    
    [self setDatabase:nil];
    
    NSArray* io = [NSMutableArray arrayWithObjects: database, [NSNumber numberWithBool:complete], nil];
    
    NSThread* thread = [[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(rebuildDatabaseThread:) object:io];
    thread.name = NSLocalizedString(@"Rebuilding database...", nil);
    
    [thread startModalForWindow:self.window];
    [thread start];
    
    return [thread autorelease];
}

- (IBAction)endReBuildDatabase:(id)sender
{
    HorosEndSheet(rebuildWindow);
    [rebuildWindow orderOut: self];
    
    if ([sender tag])
    {
        for (NSThread* t in [[ThreadsManager defaultManager] threads])
            [t cancel];
        
        [self waitForRunningProcesses];
        
        NSTimeInterval t = [NSDate timeIntervalSinceReferenceDate];
        while ([[[ThreadsManager defaultManager] threads] count] && [NSDate timeIntervalSinceReferenceDate]-t < 10) { // give declared background threads 10 secs to cancel
            for (NSThread* thread in [[ThreadsManager defaultManager] threads])
                if (![thread isCancelled])
                    [thread cancel];
            [NSThread sleepForTimeInterval:0.05];
        }
        
        switch ([rebuildType selectedTag])
        {
            case 0:
                [self initiateRebuildDatabase:YES];
                break;
                
            case 1:
                [self initiateRebuildDatabase:NO];
                break;
        }
    }
}

- (IBAction) ReBuildDatabaseSheet: (id)sender
{
    if (![_database rebuildAllowed])
        [NSException raise:NSGenericException format:@"Current database rebuild not allowed, this shouldn't be executed."];
    
    long totalFiles = 0;
    NSString	*aPath = [_database dataDirPath];
    NSArray	*dirContent = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:aPath error:NULL];
    for(NSString *name in dirContent)
    {
        NSString * itemPath = [aPath stringByAppendingPathComponent: name];
        totalFiles += [[[[NSFileManager defaultManager] attributesOfItemAtPath:itemPath error:NULL] objectForKey: NSFileReferenceCount] intValue];
    }
    
    [noOfFilesToRebuild setIntValue: totalFiles];
    
    long durationFor1000 = 9;
    
    long totalSeconds = totalFiles * durationFor1000 / 1000;
    [estimatedTime setStringValue:[NSString timeString:totalSeconds maxUnits:2]];
    
    [[AppController sharedAppController] closeAllViewers: self];
    
    HorosBeginSheet(rebuildWindow, self.window, nil, nil, nil);
}

-(void)rebuildSqlThread:(DicomDatabase*)database
{
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    @try
    {
        [database rebuildSqlFile];
        [self performSelectorOnMainThread:@selector(setDatabase:) withObject:database waitUntilDone:NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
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

-(NSThread*)initiateRebuildSql
{
    DicomDatabase* database = [[self.database retain] autorelease];
    [self setDatabase:nil];
    [self outlineViewRefresh];
    
    NSThread* thread = [[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(rebuildSqlThread:) object:database];
    thread.name = NSLocalizedString(@"Rebuilding database index...", nil);
    
    [thread startModalForWindow:self.window];
    [thread start];
    
    return [thread autorelease];
}

-(void)_rebuildSqlSheetDidEnd:(NSWindow*)sheet returnCode:(NSInteger)returnCode contextInfo:(void*)contextInfo
{
    [sheet orderOut:self];
    if (returnCode == HorosAlertResponseFirstButton)
        [self initiateRebuildSql];
}

-(IBAction)rebuildSQLFile:(id)sender
{
    if (![_database rebuildAllowed])
        [NSException raise:NSGenericException format:@"Current database rebuild not allowed, this shouldn't be executed."];
    HorosBeginInformationalAlertSheet(nil, nil, NSLocalizedString(@"Cancel", nil), nil, self.window, self, @selector(_rebuildSqlSheetDidEnd:returnCode:contextInfo:), nil, nil, NSLocalizedString(@"Are you sure you want to rebuild this database's SQL index? This operation can take several minutes.", nil));
}

- (void) autoCleanDatabaseDate: (id)sender // __deprecated
{
    [_database cleanOldStuff];
}

+ (BOOL) isHardDiskFull // __deprecated
{
    return [[DicomDatabase activeLocalDatabase] isFileSystemFreeSizeLimitReached];
}

- (void) autoCleanDatabaseFreeSpaceWarning: (NSString*) message
{
    HorosPresentCriticalAlert( NSLocalizedString(@"Warning", nil),  @"%@", NSLocalizedString(@"OK",nil), nil, nil, message);
}

- (void) autoCleanDatabaseFreeSpace: (id)sender // __deprecated
{
    [_database initiateCleanUnlessAlreadyCleaning];
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

#pragma mark-
#pragma mark OutlineView Search & Time Interval Functions

- (IBAction)search: (id)sender
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyPendingSearchString:) object:nil];
    [self applyPendingSearchString:nil];
}

- (IBAction)setSearchType: (id)sender
{
    if( searchType == 0 && [[NSUserDefaults standardUserDefaults] boolForKey: @"HIDEPATIENTNAME"])
        [searchField setTextColor: [NSColor controlBackgroundColor]];
    else
        [searchField setTextColor: [NSColor controlTextColor]];

    for( long i = 0; i < [[sender menu] numberOfItems]; i++)
        [[[sender menu] itemAtIndex: i] setState: NSControlStateValueOff];
    
    [[searchField cell] setPlaceholderString: [[[sender menu] itemWithTag: [sender tag]] title]];
    
    [[[sender menu] itemWithTag: [sender tag]] setState: NSControlStateValueOn];
    [toolbarSearchItem setLabel: [NSString stringWithFormat: NSLocalizedString(@"Search by %@", nil), [sender title]]];
    searchType = [sender tag];
    
    //create new Filter Predicate when changing searchType ans set searchString to nil;
    [self setSearchString:nil];
    [databaseOutline scrollRowToVisible: [databaseOutline selectedRow]];
    
    if( searchType != HorosSeriesDescriptionSearchType && searchType != HorosSurgerySearchType && (_searchString.length > 2 || (_searchString.length >= 2 && searchType == 5)))
    {
        @synchronized( self)
        {
            [distantSearchThread cancel];
            [distantSearchThread release];
            distantSearchThread = nil;
        }
        
        [NSThread detachNewThreadSelector: @selector(searchForSearchField:) toTarget:self withObject: [NSDictionary dictionaryWithObjectsAndKeys: [NSNumber numberWithInt: searchType], @"searchType", _searchString, @"searchString", [NSNumber numberWithInt: albumTable.selectedRow], @"selectedAlbumIndex", nil]];
    }
    else if( timeIntervalStart || timeIntervalEnd)
    {
        @synchronized( self)
        {
            [distantSearchThread cancel];
            [distantSearchThread release];
            distantSearchThread = nil;
        }
        
        if( albumTable.selectedRow == 0 && searchType != HorosSeriesDescriptionSearchType && searchType != HorosSurgerySearchType)
            [NSThread detachNewThreadSelector: @selector(searchForTimeIntervalFromTo:) toTarget:self withObject: [NSDictionary dictionaryWithObjectsAndKeys: timeIntervalStart, @"from", timeIntervalEnd, @"to", nil]];
    }
    else
    {
        @synchronized( self)
        {
            [distantSearchThread cancel];
            [distantSearchThread release];
            distantSearchThread = nil;
        }
    }
    
    [[NSUserDefaults standardUserDefaults] setInteger: [sender tag] forKey:@"searchType"];
}

- (void) computeTimeInterval
{
    switch( self.timeIntervalType)
    {
        case 0:	// None
            [timeIntervalStart release];		timeIntervalStart = nil;
            [timeIntervalEnd release];			timeIntervalEnd = nil;
            break;
            
        case 1:	// 1 hour
            [timeIntervalStart release];		timeIntervalStart = [[NSDate dateWithTimeIntervalSinceNow: -60*60] retain];
            [timeIntervalEnd release];			timeIntervalEnd = nil;
            break;
            
        case 2:	// 6 hours
            [timeIntervalStart release];		timeIntervalStart = [[NSDate dateWithTimeIntervalSinceNow: -60*60*6] retain];
            [timeIntervalEnd release];			timeIntervalEnd = nil;
            break;
            
        case 3:	// 12 hours
            [timeIntervalStart release];		timeIntervalStart = [[NSDate dateWithTimeIntervalSinceNow: -60*60*12] retain];
            [timeIntervalEnd release];			timeIntervalEnd = nil;
            break;
            
        case 7:	// 24 hours
            [timeIntervalStart release];		timeIntervalStart = [[NSDate dateWithTimeIntervalSinceNow: -60*60*24] retain];
            [timeIntervalEnd release];			timeIntervalEnd = nil;
            break;
            
        case 8:	// 48 hours
            [timeIntervalStart release];		timeIntervalStart = [[NSDate dateWithTimeIntervalSinceNow: -60*60*48] retain];
            [timeIntervalEnd release];			timeIntervalEnd = nil;
            break;
            
        case 4:	{ // Today
            NSDate *start = [[NSCalendar currentCalendar] startOfDayForDate:[NSDate date]];

            [timeIntervalStart release];		timeIntervalStart = [start retain];
            [timeIntervalEnd release];			timeIntervalEnd = nil;
        }
            break;
            
        case 5:
        {	// One week
            NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
            calendar.timeZone = [NSTimeZone localTimeZone];
            NSDate *oneWeek = [calendar dateByAddingUnit:NSCalendarUnitDay value:-7 toDate:[NSDate date] options:0];

            [timeIntervalStart release];		timeIntervalStart = [oneWeek retain];
            [timeIntervalEnd release];			timeIntervalEnd = nil;
        }
            break;
            
        case 6:	{ // One month
            NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
            calendar.timeZone = [NSTimeZone localTimeZone];
            NSDate *oneMonth = [calendar dateByAddingUnit:NSCalendarUnitMonth value:-1 toDate:[NSDate date] options:0];

            [timeIntervalStart release];		timeIntervalStart = [oneMonth retain];
            [timeIntervalEnd release];			timeIntervalEnd = nil;
        }
            break;
            
        case 100:	// Custom
            [timeIntervalStart release];
            [timeIntervalEnd release];
            timeIntervalStart = [[CustomIntervalPanel sharedCustomIntervalPanel].fromDate copy];
            timeIntervalEnd = [[CustomIntervalPanel sharedCustomIntervalPanel].toDate copy];
            break;
    }
    
    if( timeIntervalStart || timeIntervalEnd)
    {
        if( [timeIntervalStart isEqualToDate: self.distantTimeIntervalStart] == NO || (timeIntervalEnd != nil && [timeIntervalEnd isEqualToDate: self.distantTimeIntervalEnd] == NO))
        {
            @synchronized( self)
            {
                [distantSearchThread cancel];
                [distantSearchThread release];
                distantSearchThread = nil;
            }
            
        if( albumTable.selectedRow == 0 && searchType != HorosSeriesDescriptionSearchType && searchType != HorosSurgerySearchType)
                [NSThread detachNewThreadSelector: @selector(searchForTimeIntervalFromTo:) toTarget:self withObject: [NSDictionary dictionaryWithObjectsAndKeys: timeIntervalStart, @"from", timeIntervalEnd, @"to", nil]];
        }
    }
    else if( searchType != HorosSeriesDescriptionSearchType && searchType != HorosSurgerySearchType && (_searchString.length > 2 || (_searchString.length >= 2 && searchType == 5)))
        [self setSearchString: _searchString];
    else
    {
        @synchronized( self)
        {
            [distantSearchThread cancel];
            [distantSearchThread release];
            distantSearchThread = nil;
        }
    }
}

- (void) setTimeIntervalType: (int) t
{
    [self willChangeValueForKey: @"timeIntervalType"];
    timeIntervalType = t;
    [self didChangeValueForKey: @"timeIntervalType"];
    
    if( t == 100)
        [[[CustomIntervalPanel sharedCustomIntervalPanel] window] makeKeyAndOrderFront: self];
    
    [self computeTimeInterval];
    [self outlineViewRefresh];
}

- (void) setModalityFilter:(NSString *) m
{
    if( m == nil)
        m = [[modalityFilterMenu itemAtIndex: 0] title];
    
    [self willChangeValueForKey: @"modalityFilter"];
    modalityFilter = m;
    [self didChangeValueForKey: @"modalityFilter"];
    
    self.distantTimeIntervalStart = nil;
    self.distantTimeIntervalEnd = nil;
    [self computeTimeInterval]; // Yes, this is normal : modality filter is only available if a time interval is selected for PACS On-Demand
    [self outlineViewRefresh];
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

#pragma mark-
#pragma mark OutlineView functions

- (NSPredicate*) smartAlbumPredicateString:(NSString*) string
{
    if( string == nil || [string length] == 0)
        return [NSPredicate predicateWithValue: YES];
    
    NSMutableString *pred = [NSMutableString stringWithString: string];
    
    NSDate *now = [NSDate date];
    NSDate *start = [[NSCalendar currentCalendar] startOfDayForDate:now];
    
    NSDictionary	*sub = [NSDictionary dictionaryWithObjectsAndKeys:	[NSString stringWithFormat:@"%lf", [[now dateByAddingTimeInterval: -60*60*1] timeIntervalSinceReferenceDate]],			@"$LASTHOUR",
                            [NSString stringWithFormat:@"%lf", [[now dateByAddingTimeInterval: -60*60*6] timeIntervalSinceReferenceDate]],			@"$LAST6HOURS",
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
    
    NSPredicate *predicate;
    
    if( [string isEqualToString:@""])
        predicate = [NSPredicate predicateWithValue: YES];
    else
        predicate = [NSPredicate predicateWithFormat: pred];
    
    predicate = [predicate predicateWithSubstitutionVariables: [NSDictionary dictionaryWithObjectsAndKeys:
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
    
    return predicate;
}

+ (NSPredicate*)safeSmartAlbumPredicateWithFormat:(NSString*)string
{
    @try
    {
        BrowserController *browser = [self currentBrowser];
        if( browser)
            return [browser smartAlbumPredicateString:string];

        if( string.length == 0)
            return [NSPredicate predicateWithValue:YES];
        return [NSPredicate predicateWithFormat:string];
    }
    @catch (NSException *exception)
    {
        (void)exception;
        return nil;
    }
}

static BOOL HorosSeriesAnyPredicateFormat(NSPredicate *predicate, NSString **innerFormat)
{
    if( [predicate isKindOfClass:[NSComparisonPredicate class]] == NO)
        return NO;

    NSComparisonPredicate *comparison = (NSComparisonPredicate*)predicate;
    if( comparison.comparisonPredicateModifier != NSAnyPredicateModifier || comparison.leftExpression.expressionType != NSKeyPathExpressionType)
        return NO;

    NSString *keyPath = comparison.leftExpression.keyPath;
    if( [keyPath hasPrefix:@"series."] == NO)
        return NO;

    NSString *format = comparison.predicateFormat;
    NSRange prefixRange = [format rangeOfString:@"ANY series." options:NSAnchoredSearch | NSCaseInsensitiveSearch];
    if( prefixRange.location == NSNotFound)
        return NO;

    if( innerFormat)
        *innerFormat = [format stringByReplacingCharactersInRange:prefixRange withString:@"$series."];
    return YES;
}

+ (NSPredicate*)optimizedSmartAlbumPredicate:(NSPredicate*)predicate
{
    if( [predicate isKindOfClass:[NSCompoundPredicate class]] == NO)
        return predicate;

    NSCompoundPredicate *compound = (NSCompoundPredicate*)predicate;
    NSMutableArray *optimizedChildren = [NSMutableArray arrayWithCapacity:compound.subpredicates.count];
    for( NSPredicate *child in compound.subpredicates)
        [optimizedChildren addObject:[self optimizedSmartAlbumPredicate:child]];

    if( compound.compoundPredicateType == NSOrPredicateType)
    {
        NSMutableArray *otherPredicates = [NSMutableArray array];
        NSMutableArray *seriesPredicates = [NSMutableArray array];
        NSMutableArray *seriesFormats = [NSMutableArray array];

        for( NSPredicate *child in optimizedChildren)
        {
            NSString *innerFormat = nil;
            if( HorosSeriesAnyPredicateFormat(child, &innerFormat))
            {
                [seriesPredicates addObject:child];
                [seriesFormats addObject:[NSString stringWithFormat:@"(%@)", innerFormat]];
            }
            else
                [otherPredicates addObject:child];
        }

        if( seriesPredicates.count > 1)
        {
            @try
            {
                NSString *subqueryFormat = [NSString stringWithFormat:@"SUBQUERY(series, $series, %@).@count > 0", [seriesFormats componentsJoinedByString:@" OR "]];
                [otherPredicates addObject:[NSPredicate predicateWithFormat:subqueryFormat]];
            }
            @catch( NSException *exception)
            {
                N2LogExceptionWithStackTrace(exception);
                [otherPredicates addObjectsFromArray:seriesPredicates];
            }
        }
        else
            [otherPredicates addObjectsFromArray:seriesPredicates];

        return [NSCompoundPredicate orPredicateWithSubpredicates:otherPredicates];
    }

    if( compound.compoundPredicateType == NSAndPredicateType)
        return [NSCompoundPredicate andPredicateWithSubpredicates:optimizedChildren];
    if( compound.compoundPredicateType == NSNotPredicateType && optimizedChildren.count)
        return [NSCompoundPredicate notPredicateWithSubpredicate:[optimizedChildren objectAtIndex:0]];

    return predicate;
}

- (IBAction)selectNoAlbums:(id)sender
{
    BOOL copyClearSearchAndTimeIntervalWhenSelectingAlbum = [[NSUserDefaults standardUserDefaults] boolForKey: @"clearSearchAndTimeIntervalWhenSelectingAlbum"];
    
    [[NSUserDefaults standardUserDefaults] setBool: NO forKey: @"clearSearchAndTimeIntervalWhenSelectingAlbum"];
    
    [albumTable selectRowIndexes: [NSIndexSet indexSetWithIndex: 0] byExtendingSelection:NO];
    
    [[NSUserDefaults standardUserDefaults] setBool: copyClearSearchAndTimeIntervalWhenSelectingAlbum forKey: @"clearSearchAndTimeIntervalWhenSelectingAlbum"];
}

- (void) selectAlbumWithName: (NSString*) name
{
    for( DicomAlbum *album in _database.albums)
    {
        if( [album.name isEqualToString: name])
        {
            if( [self.albumArray indexOfObject:album] != NSNotFound)
                [albumTable selectRowIndexes:[NSIndexSet indexSetWithIndex:[self.albumArray indexOfObject:album]] byExtendingSelection:NO];
        }
    }
}

- (NSPredicate*)smartAlbumPredicate: (NSManagedObject*)album
{
    NSPredicate	*pred = nil;
    
    @try
    {
        pred = [[self class] optimizedSmartAlbumPredicate:[self smartAlbumPredicateString:[album valueForKey:@"predicateString"]]];
    }
    
    @catch( NSException *ne)
    {
        pred = [NSPredicate predicateWithValue: NO];
        N2LogExceptionWithStackTrace(ne/*, @"filter error"*/);
    }
    
    return pred;
}

- (void)invalidateSmartAlbumFetch
{
    [_smartAlbumFetchProgress cancel];
    [_smartAlbumActivityThread cancel];

    [_smartAlbumActivityThread release];
    _smartAlbumActivityThread = nil;

    [_smartAlbumFetchProgress release];
    _smartAlbumFetchProgress = nil;

    [_smartAlbumFetchKey release];
    _smartAlbumFetchKey = nil;

    [_smartAlbumFetchResults release];
    _smartAlbumFetchResults = nil;
}

- (void)monitorSmartAlbumFetchActivity:(NSDictionary*)info
{
    @autoreleasepool
    {
        NSThread *thread = [NSThread currentThread];
        NSProgress *progress = [info objectForKey:@"progress"];
        NSString *albumName = [info objectForKey:@"albumName"];
        NSTimeInterval startedAt = [NSDate timeIntervalSinceReferenceDate];
        NSInteger previousElapsedSeconds = -1;

        thread.progress = -1;
        while( thread.isCancelled == NO && progress.isCancelled == NO && progress.isFinished == NO)
        {
            int64_t total = progress.totalUnitCount;
            int64_t completed = progress.completedUnitCount;
            if( total > 0 && completed >= 0)
            {
                thread.progress = MIN(MAX(progress.fractionCompleted, 0), 1);
                thread.status = [NSString stringWithFormat:NSLocalizedString(@"%@ - %lld of %lld studies", nil), albumName, (long long)completed, (long long)total];
            }
            else
            {
                thread.progress = -1;
                NSInteger elapsedSeconds = (NSInteger)([NSDate timeIntervalSinceReferenceDate] - startedAt);
                if( elapsedSeconds != previousElapsedSeconds)
                {
                    previousElapsedSeconds = elapsedSeconds;
                    thread.status = [NSString stringWithFormat:NSLocalizedString(@"Searching %@ - %ld s", nil), albumName, (long)elapsedSeconds];
                }
            }

            [NSThread sleepForTimeInterval:0.1];
        }

        if( thread.isCancelled && progress.isFinished == NO)
            [progress cancel];
    }
}

- (NSArray*)cachedStudiesForSmartAlbum:(NSManagedObject*)album loading:(BOOL*)loading
{
    if( loading)
        *loading = NO;

    NSString *albumIdentifier = album.objectID.URIRepresentation.absoluteString;
    if( albumIdentifier.length == 0)
        albumIdentifier = [album valueForKey:@"name"];

    NSString *predicateString = [album valueForKey:@"predicateString"];
    NSString *fetchKey = [NSString stringWithFormat:@"%@\n%@", albumIdentifier ?: @"", predicateString ?: @""];

    if( [_smartAlbumFetchKey isEqualToString:fetchKey])
    {
        if( _smartAlbumFetchResults == nil && loading)
            *loading = YES;
        return _smartAlbumFetchResults;
    }

    [self invalidateSmartAlbumFetch];
    _smartAlbumFetchKey = [fetchKey copy];
    if( loading)
        *loading = YES;

    DicomDatabase *database = _database;
    NSManagedObjectContext *context = database.managedObjectContext;
    if( context == nil)
    {
        _smartAlbumFetchResults = [[NSArray alloc] init];
        if( loading)
            *loading = NO;
        return _smartAlbumFetchResults;
    }

    NSFetchRequest *fetchRequest = [[[NSFetchRequest alloc] init] autorelease];
    fetchRequest.entity = database.studyEntity;
    fetchRequest.predicate = [self smartAlbumPredicate:album];
    fetchRequest.includesPendingChanges = NO;

    NSAsynchronousFetchRequest *asynchronousRequest = [[[NSAsynchronousFetchRequest alloc] initWithFetchRequest:fetchRequest completionBlock:^(NSAsynchronousFetchResult *result) {
        if( database != _database || [fetchKey isEqualToString:_smartAlbumFetchKey] == NO)
            return;

        NSError *error = result.operationError;
        NSArray *results = result.finalResult;
        if( error)
            NSLog(@"Smart Album fetch failed: %@", error);

        [_smartAlbumFetchResults release];
        _smartAlbumFetchResults = results ? [results copy] : [[NSArray alloc] init];

        [_smartAlbumFetchProgress release];
        _smartAlbumFetchProgress = nil;

        NSThread *activityThread = _smartAlbumActivityThread;
        activityThread.progress = 1;
        activityThread.status = N2LocalizedSingularPluralCount(results.count, NSLocalizedString(@"study found", nil), NSLocalizedString(@"studies found", nil));
        [activityThread cancel];
        [_smartAlbumActivityThread release];
        _smartAlbumActivityThread = nil;

        [self outlineViewRefresh];
    }] autorelease];

    NSError *error = nil;
    @try
    {
        NSPersistentStoreResult *result = [context executeRequest:asynchronousRequest error:&error];
        if( [result isKindOfClass:[NSPersistentStoreAsynchronousResult class]])
        {
            _smartAlbumFetchProgress = [[(NSPersistentStoreAsynchronousResult*)result progress] retain];
            NSThread *activityThread = [[ThreadsManager defaultManager] newActivityThreadWithTarget:self
                                                                                           selector:@selector(monitorSmartAlbumFetchActivity:)
                                                                                             object:@{@"progress": _smartAlbumFetchProgress,
                                                                                                      @"albumName": [album valueForKey:@"name"] ?: @""}];
            activityThread.name = NSLocalizedString(@"Load Smart Album...", nil);
            activityThread.status = [NSString stringWithFormat:NSLocalizedString(@"Searching %@", nil), [album valueForKey:@"name"] ?: @""];
            activityThread.progress = -1;
            _smartAlbumActivityThread = activityThread;
            [[ThreadsManager defaultManager] addThreadAndStart:activityThread];
        }
    }
    @catch( NSException *exception)
    {
        N2LogExceptionWithStackTrace(exception);
        error = [NSError errorWithDomain:@"HorosSmartAlbum" code:1 userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"Unable to load Smart Album"}];
    }

    if( error)
    {
        NSLog(@"Smart Album fetch could not start: %@", error);
        [_smartAlbumFetchProgress cancel];
        [_smartAlbumFetchProgress release];
        _smartAlbumFetchProgress = nil;
        [_smartAlbumActivityThread cancel];
        [_smartAlbumActivityThread release];
        _smartAlbumActivityThread = nil;
        [_smartAlbumFetchResults release];
        _smartAlbumFetchResults = [[NSArray alloc] init];
        if( loading)
            *loading = NO;
    }

    return _smartAlbumFetchResults;
}

- (void) refreshEntireDBResult
{
    if( distantEntireDBResultCount > outlineViewArray.count || localEntireDBResultCount > outlineViewArray.count)
    {
        [searchInEntireDBResult setTitle: N2LocalizedSingularPluralCount( ((distantEntireDBResultCount > localEntireDBResultCount) ? distantEntireDBResultCount : localEntireDBResultCount), NSLocalizedString(@"result in entire DB", @"Try to keep this string **short**"), NSLocalizedString(@"results in entire DB", @"Try to keep this string **short**"))];
        
        [searchInEntireDBResult setHidden: NO];
    }
    else
        [searchInEntireDBResult setHidden: YES];
}

- (NSString*) outlineViewRefresh		// This function creates the 'root' array for the outlineView
{
    if( databaseOutline == nil) return nil;
    if( loadingIsOver == NO) return nil;
    if (_databaseOutlineEditingItem)
    {
        _databaseOutlineRefreshDeferred = YES;
        return nil;
    }
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"hideListenerError"])
    {
        if( [[self window] isVisible] == NO) return nil;
    }
    
    if( [NSThread isMainThread] == NO)
        NSLog( @"******* We HAVE TO be in main thread !");

    NSError				*error =nil;
    NSPredicate			*predicate = nil, *distantPredicate = nil, *subPredicate = nil;
    NSString			*description = [NSString string];
    NSIndexSet			*selectedRowIndexes =  [databaseOutline selectedRowIndexes];
    NSMutableArray		*previousObjects = [NSMutableArray array];
    NSArray				*albumArrayContent = nil;
    BOOL				filtered = NO;
    BOOL                smartAlbumLoading = NO;
    NSString			*exception = nil;
    
    NSInteger index = [selectedRowIndexes firstIndex];
    while (index != NSNotFound)
    {
        if( [databaseOutline itemAtRow: index])
            [previousObjects addObject: [databaseOutline itemAtRow: index]];
        index = [selectedRowIndexes indexGreaterThanIndex:index];
    }
    
    
    if( [_sourcesTableView selectedRow] >= 0)
    {
        DataNodeIdentifier* bs = [self sourceIdentifierAtRow: [_sourcesTableView selectedRow]];
        
        if( bs)
            description = [description stringByAppendingFormat: @"%@ / ", [bs description]];
    }
    
    // ********************
    // ALBUMS
    // ********************
    NSString *smartAlbumName = nil;
    
    if( albumTable.selectedRow > 0)
    {
        NSArray	*albumArray = self.albumArray;
        
        if( [albumArray count] > albumTable.selectedRow)
        {
            NSManagedObject	*album = [albumArray objectAtIndex: albumTable.selectedRow];
            
            if( [[album valueForKey:@"smartAlbum"] boolValue] == YES)
            {
                smartAlbumName = [album valueForKey:@"name"];
                albumArrayContent = [self cachedStudiesForSmartAlbum:album loading:&smartAlbumLoading];
                if( albumArrayContent == nil)
                    albumArrayContent = [NSArray array];
                if( smartAlbumLoading)
                {
                    @synchronized (_albumNoOfStudiesCache)
                    {
                        if( albumTable.selectedRow < _albumNoOfStudiesCache.count)
                            [_albumNoOfStudiesCache replaceObjectAtIndex:albumTable.selectedRow withObject:@"..."];
                    }
                    [albumTable reloadData];
                }
                description = [description stringByAppendingFormat:NSLocalizedString(@"Smart Album selected: %@", nil), smartAlbumName];
            }
            else
            {
                [self invalidateSmartAlbumFetch];
                albumArrayContent = [[album valueForKey:@"studies"] allObjects];
                if ([(DicomAlbum*)album isSeriesCollection])
                {
                    NSMutableArray *studiesWithSeries = [NSMutableArray array];
                    for (DicomStudy *study in albumArrayContent)
                        if ([[self seriesCollectionSeriesForStudy:study onlyImages:YES] count])
                            [studiesWithSeries addObject:study];
                    albumArrayContent = studiesWithSeries;
                }
                description = [description stringByAppendingFormat:[(DicomAlbum*)album isSeriesCollection]
                    ? NSLocalizedString(@"Series Collection selected: %@", nil)
                    : NSLocalizedString(@"Album selected: %@", nil), [album valueForKey:@"name"]];
            }
        }
    }
    else
    {
        [self invalidateSmartAlbumFetch];
        description = [description stringByAppendingString: NSLocalizedString(@"No album selected", nil)];
    }
    
    // ********************
    // TIME INTERVAL
    // ********************
    
    if( timeIntervalStart != nil || timeIntervalEnd != nil)
    {
        if( timeIntervalStart != nil && timeIntervalEnd != nil)
        {
            subPredicate = [NSPredicate predicateWithFormat: @"date >= CAST(%lf, \"NSDate\") AND date <= CAST(%lf, \"NSDate\")", [timeIntervalStart timeIntervalSinceReferenceDate], [timeIntervalEnd timeIntervalSinceReferenceDate]];
            
            description = [description stringByAppendingFormat: NSLocalizedString(@" / Time Interval: from: %@ to: %@", nil),[[NSUserDefaults dateTimeFormatter] stringFromDate: timeIntervalStart],  [[NSUserDefaults dateTimeFormatter] stringFromDate: timeIntervalEnd] ];
        }
        else
        {
            subPredicate = [NSPredicate predicateWithFormat: @"date >= CAST(%lf, \"NSDate\")", [timeIntervalStart timeIntervalSinceReferenceDate]];
            
            description = [description stringByAppendingFormat:NSLocalizedString(@" / Time Interval: since: %@", nil), [[NSUserDefaults dateTimeFormatter] stringFromDate: timeIntervalStart]];
        }
        predicate = [NSCompoundPredicate andPredicateWithSubpredicates: [NSArray arrayWithObjects: subPredicate, predicate, nil]];
        distantPredicate = [NSCompoundPredicate andPredicateWithSubpredicates: [NSArray arrayWithObjects: subPredicate, distantPredicate, nil]];
        filtered = YES;
    }
    
    // ********************
    // MODALITY FILTER
    // ********************
    
    if( [modalityFilterMenu indexOfSelectedItem] > 0 && self.modalityFilter.length)
    {
        subPredicate = [NSPredicate predicateWithFormat: @"modality CONTAINS %@", self.modalityFilter];
        
        description = [description stringByAppendingFormat: NSLocalizedString(@" / Modality: %@", nil), self.modalityFilter];
        
        predicate = [NSCompoundPredicate andPredicateWithSubpredicates: [NSArray arrayWithObjects: subPredicate, predicate, nil]];
        distantPredicate = [NSCompoundPredicate andPredicateWithSubpredicates: [NSArray arrayWithObjects: subPredicate, distantPredicate, nil]];
        filtered = YES;
    }
    
    // ********************
    // SEARCH FIELD
    // ********************
    
    if( self.filterPredicate)
    {
        predicate = [NSCompoundPredicate andPredicateWithSubpredicates: [NSArray arrayWithObjects: self.filterPredicate, predicate, nil]];

        // A study-level PACS query has no series objects to evaluate. Keep its
        // in-memory predicate limited to study fields while allowing the local
        // Core Data search to include the Study -> Series relationship.
        NSPredicate *distantFilterPredicate = self.filterPredicate;
        if( _searchString.length)
        {
            NSPredicate *searchPredicate = [self createFilterPredicateIncludingSeriesDescriptions: NO];
            if( searchPredicate)
                distantFilterPredicate = searchPredicate;
        }
        distantPredicate = [NSCompoundPredicate andPredicateWithSubpredicates: [NSArray arrayWithObjects: distantFilterPredicate, distantPredicate, nil]];

        description = [description stringByAppendingString: self.filterPredicateDescription];
        filtered = YES;
    }
    
    if( testPredicate)
    {
        predicate = testPredicate;
        distantPredicate = testPredicate;
    }
    
    if( predicate == nil)
        predicate = [NSPredicate predicateWithValue: YES];
    if( distantPredicate == nil)
        distantPredicate = [NSPredicate predicateWithValue: YES];

    error = nil;
    [outlineViewArray release];
    outlineViewArray = nil;
    @try
    {
        @try
        {
            [searchInEntireDBResult setHidden: YES];
            
            if( albumArrayContent)
            {
                outlineViewArray = [albumArrayContent filteredArrayUsingPredicate:predicate];
                
                if( self.filterPredicate && searchType != HorosSurgerySearchType)
                {
                    // Entire DB Result
                    
                    distantEntireDBResultCount = 0;
                    BOOL storeBackedPatientNameSearch = searchType == 0 &&
                        [[_searchString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0;

                    if( [self seriesDescriptionSearchIsActive])
                        localEntireDBResultCount = 0;
                    else if( [self searchIncludesSeriesDescriptions] || storeBackedPatientNameSearch)
                        localEntireDBResultCount = [_database countObjectsForEntity:_database.studyEntity
                                                                           predicate:self.filterPredicate
                                                                               error:&error];
                    else
                        localEntireDBResultCount = [[[_database objectsForEntity:_database.studyEntity predicate:nil error:&error]
                            filteredArrayUsingPredicate:self.filterPredicate] count];

                    if( [self seriesDescriptionSearchIsActive] == NO)
                        [self refreshEntireDBResult];
                }
            }
            else if( (searchType == HorosSurgerySearchType || [self searchIncludesSeriesDescriptions] ||
                      (searchType == 0 && [[_searchString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0)) &&
                     testPredicate == nil)
            {
                outlineViewArray = [_database objectsForEntity:_database.studyEntity predicate:predicate error:&error];
            }
            else
            {
                NSArray *allStudies = [_database objectsForEntity:_database.studyEntity predicate:nil error:&error];
                outlineViewArray = [allStudies filteredArrayUsingPredicate:predicate];
            }
        }
        @catch( NSException *ne)
        {
            outlineViewArray = [NSArray array];
            N2LogExceptionWithStackTrace(ne);
        }
        
        if( error)
            NSLog( @"**** executeFetchRequest: %@", error);

        // Smart Album Distant Studies, if available
        @synchronized( self)
        {
            BOOL useDistantArray = NO;
            
            if( smartAlbumDistantArray && smartAlbumName && [self.smartAlbumDistantName isEqualToString: smartAlbumName])
                useDistantArray = YES;
            else if( timeIntervalStart != nil || timeIntervalEnd != nil || self.filterPredicate) // No smart album selected, but time interval or search field
            {
                if( timeIntervalStart != nil || timeIntervalEnd != nil) // Search for the time interval, then apply the search field, if necessary
                {
                    if( [self.distantTimeIntervalStart isEqualToDate: timeIntervalStart] && (timeIntervalEnd == nil || [self.distantTimeIntervalEnd isEqualToDate: timeIntervalEnd]))
                        useDistantArray = YES;
                }
                
                if( self.distantSearchType == searchType && [self.distantSearchString isEqualToString: _searchString])
                    useDistantArray = YES;
            }
            
            if( useDistantArray && searchType != HorosSurgerySearchType)
            {
                NSMutableArray *distantStudies = [NSMutableArray array];
                
                NSArray *filteredAlbumDistantStudies = nil;
                @synchronized( smartAlbumDistantArraySync)
                {
                    filteredAlbumDistantStudies = [smartAlbumDistantArray filteredArrayUsingPredicate: distantPredicate];
                }
                
                // Merge local and distant studies
                
                // Autoretrieve?
                NSMutableArray *studyToAutoretrieve = [NSMutableArray array];
                BOOL autoretrieve = NO;
                
                if( autoretrievingPACSOnDemandSmartAlbum == NO)
                {
                    for( NSDictionary *d in [[NSUserDefaults standardUserDefaults] objectForKey: @"smartAlbumStudiesDICOMNodes"])
                    {
                        if( [[d valueForKey: @"autoretrieve"] boolValue] && [smartAlbumName isEqualToString: [d valueForKey: @"name"]])
                            autoretrieve = YES;
                    }
                }
                
                NSMutableArray *localStudyInstanceUIDs = [outlineViewArray valueForKey: @"studyInstanceUID"];
                for( DCMTKStudyQueryNode *distantStudy in filteredAlbumDistantStudies)
                {
                    if( [localStudyInstanceUIDs containsObject: [distantStudy studyInstanceUID]] == NO)
                    {
                        [distantStudies addObject: distantStudy];
                        
                        if( autoretrieve)
                            [studyToAutoretrieve addObject: distantStudy];
                    }
                    else if( [[NSUserDefaults standardUserDefaults] boolForKey: @"preferStudyWithMoreImages"])
                    {
                        BOOL inTheRetrieveQueue = NO;
                        
                        //Is this study in the retrieve queue? Display the local study
                        @synchronized( comparativeRetrieveQueue)
                        {
                            inTheRetrieveQueue = [[comparativeRetrieveQueue valueForKey: @"studyInstanceUID"] containsObject: [distantStudy studyInstanceUID]];
                        }
                        
                        if( inTheRetrieveQueue == NO)
                        {
                            NSUInteger index = [localStudyInstanceUIDs indexOfObject: [distantStudy studyInstanceUID]];
                            
                            if( index != NSNotFound && [[[outlineViewArray objectAtIndex: index] rawNoFiles] intValue] < [[distantStudy noFiles] intValue])
                            {
                                if( autoretrieve || [[NSUserDefaults standardUserDefaults] boolForKey: @"automaticallyRetrievePartialStudies"])
                                    [studyToAutoretrieve addObject: distantStudy];
                                else
                                {
                                    NSMutableArray *mutableCopy = [[outlineViewArray mutableCopy] autorelease];
                                    [mutableCopy replaceObjectAtIndex: index withObject: distantStudy];
                                    outlineViewArray = mutableCopy;
                                }
                            }
                        }
                    }
                }
                
                @synchronized (_albumNoOfStudiesCache)
                {
                    if( smartAlbumName && filtered == NO && [smartAlbumDistantName isEqualToString: smartAlbumName]) // filtered == NO, we want only if ALL studies are displayed (not limited by Search String or Time Interval, for example
                        [_distantAlbumNoOfStudiesCache setObject: distantStudies forKey: smartAlbumName];
                }
                
                if( autoretrievingPACSOnDemandSmartAlbum == NO && studyToAutoretrieve.count)
                {
                    NSThread* t = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(autoretrievePACSOnDemandSmartAlbum:) object:studyToAutoretrieve] autorelease];
                    t.name = NSLocalizedString( @"Auto-Retrieving...", nil);
                    t.supportsCancel = YES;
                    [[ThreadsManager defaultManager] addThreadAndStart: t];
                }
                
                
                if( [distantStudies count])
                    outlineViewArray = [outlineViewArray arrayByAddingObjectsFromArray: distantStudies];
            }
        }

        if( [self seriesDescriptionSearchIsActive])
            outlineViewArray = [self studiesMatchingSeriesDescriptionSearchInStudies:outlineViewArray];
        
        @synchronized (_albumNoOfStudiesCache)
        {
            if ([_albumNoOfStudiesCache count] > albumTable.selectedRow && filtered == NO && smartAlbumLoading == NO)
            {
                NSUInteger visibleCount = [outlineViewArray count];
                if ([self selectedSeriesCollection])
                {
                    visibleCount = 0;
                    for (DicomStudy *study in outlineViewArray)
                        visibleCount += [[self outlineChildrenArray:study] count];
                }
                [_albumNoOfStudiesCache replaceObjectAtIndex:albumTable.selectedRow withObject:[decimalNumberFormatter stringForObjectValue:[NSNumber numberWithUnsignedInteger:visibleCount]]];
                [albumTable reloadData];
            }
        }
    }
    @catch( NSException *ne)
    {
        N2LogExceptionWithStackTrace(ne);
        
        outlineViewArray = [NSArray array];
        
        exception = [ne description];
    }

    if( albumTable.selectedRow > 0) filtered = YES;
    
    NSSortDescriptor * sortdate = [[[NSSortDescriptor alloc] initWithKey: @"date" ascending:NO] autorelease];
    NSArray * sortDescriptors;
    if( [databaseOutline sortDescriptors] == nil || [[databaseOutline sortDescriptors] count] == 0)
    {
        // By default sort by name
        NSSortDescriptor * sort = [[[NSSortDescriptor alloc] initWithKey:@"name" ascending:YES selector:@selector(caseInsensitiveCompare:)] autorelease];
        sortDescriptors = [NSArray arrayWithObjects: sort, sortdate, nil];
    }
    else if( [[[[databaseOutline sortDescriptors] objectAtIndex: 0] key] isEqualToString:@"name"])
    {
        sortDescriptors = [NSArray arrayWithObjects: [[databaseOutline sortDescriptors] objectAtIndex: 0], sortdate, nil];
    }
    else sortDescriptors = [databaseOutline sortDescriptors];
    
    // Album and series-aware search results must remain exact result sets.
    // Adding every other study for each matching patient would make unrelated
    // studies appear to belong to the selected album or saved cohort.
    // Resolving related studies is useful once a search identifies a small
    // patient cohort. Broad surname/prefix results should display immediately
    // instead of resolving dozens of unrelated patient groups.
    static const NSUInteger samePatientAutoExpansionLimit = 50;
    if( searchType != HorosSurgerySearchType && filtered == YES && albumTable.selectedRow <= 0 && smartAlbumName == nil && [self searchIncludesSeriesDescriptions] == NO && [[NSUserDefaults standardUserDefaults] boolForKey: @"KeepStudiesOfSamePatientTogether"] && outlineViewArray.count > 0 && outlineViewArray.count <= samePatientAutoExpansionLimit)
    {
        @try
        {
            if( [[NSUserDefaults standardUserDefaults] boolForKey: @"KeepStudiesOfSamePatientTogetherAndGrouped"])
            {
                outlineViewArray = [outlineViewArray sortedArrayUsingDescriptors: sortDescriptors];
                [self primeSamePatientStudyGroupCacheForStudies:outlineViewArray];
                
                NSMutableArray *copyOutlineViewArray = [NSMutableArray arrayWithArray: outlineViewArray];
                NSMutableSet *resolvedStudyInstanceUIDs = [NSMutableSet set];
                int studyIndex = 0;
                
                for( id obj in outlineViewArray)
                {
                    @try {
                        NSString *objectStudyInstanceUID = [self samePatientMatchingStringValueForKey:@"studyInstanceUID" item:obj];
                        if( objectStudyInstanceUID.length && [resolvedStudyInstanceUIDs containsObject:objectStudyInstanceUID])
                        {
                            studyIndex++;
                            continue;
                        }

                        NSArray *samePatientStudies = [self resolvedSamePatientStudyGroupForStudy:obj];
                        NSMutableArray *oulineViewArrayStudyInstanceUIDs = [[[copyOutlineViewArray valueForKey: @"studyInstanceUID"] mutableCopy] autorelease];

                        for( id patientStudy in samePatientStudies)
                        {
                            NSString *patientStudyInstanceUID = [self samePatientMatchingStringValueForKey:@"studyInstanceUID" item:patientStudy];
                            if( patientStudyInstanceUID.length)
                                [resolvedStudyInstanceUIDs addObject:patientStudyInstanceUID];
                        }

                        for( id patientStudy in [samePatientStudies sortedArrayUsingDescriptors: [NSArray arrayWithObject: [NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]]])
                        {
                            NSString *patientStudyInstanceUID = [self samePatientMatchingStringValueForKey:@"studyInstanceUID" item:patientStudy];
                            if( patientStudy != obj && patientStudyInstanceUID.length && [oulineViewArrayStudyInstanceUIDs containsObject:patientStudyInstanceUID] == NO)
                            {
                                studyIndex++;
                                [copyOutlineViewArray insertObject: patientStudy atIndex: studyIndex];
                                [oulineViewArrayStudyInstanceUIDs insertObject:patientStudyInstanceUID atIndex:studyIndex];
                            }
                        }
                    } @catch (NSException* e) { // object has become unavailable, who cares, we just won't be showing it anymore
                    }
                    
                    studyIndex++;
                }
                
                [originalOutlineViewArray release];
                originalOutlineViewArray = [outlineViewArray retain];
                outlineViewArray = copyOutlineViewArray;
            }
            else
            {
                NSMutableArray	*patientPredicateArray = [NSMutableArray array];
                for (id obj in outlineViewArray)
                {
                    NSPredicate *samePatientPredicate = [self samePatientStudiesPredicateForStudy: obj];
                    if( samePatientPredicate)
                        [patientPredicateArray addObject: samePatientPredicate];
                }

                if( patientPredicateArray.count)
                {
                    predicate = [NSCompoundPredicate orPredicateWithSubpredicates: patientPredicateArray];
                    [originalOutlineViewArray release];
                    originalOutlineViewArray = [outlineViewArray retain];
                    outlineViewArray = [[_database objectsForEntity:_database.studyEntity predicate:predicate] sortedArrayUsingDescriptors:sortDescriptors];
                }
            }
        }
        @catch( NSException *ne)
        {
            N2LogExceptionWithStackTrace(ne);
        }
    }
    else
    {
        [originalOutlineViewArray release];
        originalOutlineViewArray = nil;
        
        outlineViewArray = [outlineViewArray sortedArrayUsingDescriptors: sortDescriptors];
    }

    [_originalOutlineStudies release];
    _originalOutlineStudies = originalOutlineViewArray ? [[NSSet alloc] initWithArray:originalOutlineViewArray] : nil;

    outlineViewArray = [self arrayByPresentingSurgicalProcedureStudies:outlineViewArray
                                                              sortDescriptors:sortDescriptors
                                                               presentEvents:smartAlbumName == nil && [self seriesDescriptionSearchIsActive] == NO && [self selectedSeriesCollection] == nil];
    
    long images = 0;
    long matchingSeries = 0;
    for( id obj in outlineViewArray)
    {
        if( [self seriesDescriptionSearchIsActive])
        {
            NSArray *series = [self outlineChildrenArray:obj];
            matchingSeries += [series count];
            for( id matchingSeriesObject in series)
                images += [[matchingSeriesObject valueForKey:@"noFiles"] intValue];
        }
        else
            images += [[obj valueForKey:@"noFiles"] intValue];
    }

    if( [self selectedSeriesCollection])
    {
        matchingSeries = 0;
        images = 0;
        for (DicomStudy *study in outlineViewArray)
            for (DicomSeries *series in [self outlineChildrenArray:study]) {
                matchingSeries++;
                images += [[series valueForKey:@"noFiles"] intValue];
            }
        description = [description stringByAppendingFormat:NSLocalizedString(@" / Result = %ld series (%ld images)", nil), matchingSeries, images];
    }
    else if( [self seriesDescriptionSearchIsActive])
        description = [description stringByAppendingFormat:NSLocalizedString(@" / Result = %@ studies (%@ matching series, %@ images)", nil), [decimalNumberFormatter stringForObjectValue:[NSNumber numberWithInteger:[outlineViewArray count]]], [decimalNumberFormatter stringForObjectValue:[NSNumber numberWithLong:matchingSeries]], [decimalNumberFormatter stringForObjectValue:[NSNumber numberWithLong:images]]];
    else
        description = [description stringByAppendingFormat: NSLocalizedString(@" / Result = %@ studies (%@ images)", nil), [decimalNumberFormatter stringForObjectValue:[NSNumber numberWithInt: [outlineViewArray count]]], [decimalNumberFormatter stringForObjectValue:[NSNumber numberWithInt:images]]];

    outlineViewArray = [outlineViewArray retain];
    
    
    [databaseOutline reloadData];
    [comparativeTable reloadData];

    @try
    {
        for( id obj in outlineViewArray)
        {
            BOOL wasExpanded = [[obj valueForKey:@"expanded"] boolValue];
            if( [self seriesDescriptionSearchIsActive] || wasExpanded)
            {
                [databaseOutline expandItem:obj];
                if( [self seriesDescriptionSearchIsActive] && wasExpanded == NO)
                    [obj setValue:[NSNumber numberWithBool:NO] forKey:@"expanded"];
            }
        }
    }
    @catch( NSException *ne)
    {
        N2LogExceptionWithStackTrace(ne);
    }

    if( [previousObjects count] > 0)
    {
        BOOL extend = NO;
        for( id obj in previousObjects)
        {
            NSInteger row = [databaseOutline rowForItem:obj];
            if( row >= 0)
            {
                [databaseOutline selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:extend];
                extend = YES;
            }
        }
    }
    
    if( [outlineViewArray count] > 0)
        [[NSNotificationCenter defaultCenter] postNotificationName: NSOutlineViewSelectionDidChangeNotification  object:databaseOutline userInfo: nil];
    
    NSString *buildTimestamp = [self databaseBuildTimestamp];
    if( description.length > 0)
        description = [description stringByAppendingFormat: @" / %@", buildTimestamp];
    else
        description = buildTimestamp;
    [databaseDescription setStringValue: description];

    return exception;
}

- (void) searchDeadProcesses
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    
    @try
    {
        // Test for deadlock processes lock_process pid in tmp folder
        for( NSString *s in [[NSFileManager defaultManager] contentsOfDirectoryAtPath: @"/tmp" error: nil])
        {
            if( [s hasPrefix: @"lock_process-"])
            {
                int timeIntervalSinceNow = [[[[NSFileManager defaultManager] attributesOfItemAtPath: [@"/tmp/" stringByAppendingPathComponent: s] error: nil] fileCreationDate] timeIntervalSinceNow];
                
                if( timeIntervalSinceNow < -60*60*1)
                {
                    NSLog( @"****** dead process found lock_process %@", s);
                    NSLog( @"****** dead process timeIntervalSinceNow %d", timeIntervalSinceNow);
                    
                    int pid = [[s stringByReplacingOccurrencesOfString: @"lock_process-" withString: @""] intValue];
                    
                    if( pid)
                    {
                        NSLog( @"****** kill pid %@", s);
                        kill( pid, 15);
                        
                        char dir[ 1024];
                        snprintf(dir, sizeof(dir), "%s-%d", "/tmp/lock_process", pid);
                        unlink( dir);
                    }
                }
            }
        }
    }
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
    }
			 
    [pool release];
}


-(void)refreshBonjourSource: (id) sender
{
    if ([_database isKindOfClass:[RemoteDicomDatabase class]])
        [(RemoteDicomDatabase*)_database initiateUpdate];
}

- (void) autoretrievePACSOnDemandSmartAlbum:(NSArray*) studies
{
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    autoretrievingPACSOnDemandSmartAlbum = YES;
    {
        [studies setValue:[NSNumber numberWithBool:YES] forKey:@"isAutoRetrieve"];
        [QueryController retrieveStudies: studies showErrors: NO checkForPreviousAutoRetrieve: YES];
    }
    autoretrievingPACSOnDemandSmartAlbum = NO;
    [pool release];
}

- (void)_computeNumberOfStudiesForAlbumsThread
{
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    @try
    {
        NSThread *activityThread = [NSThread currentThread];
        activityThread.name = NSLocalizedString( @"Compute Albums...", nil);
        activityThread.status = NSLocalizedString(@"Counting database studies...", nil);
        activityThread.progress = -1;
        
        DicomDatabase *currentDatabase = [[self.database retain] autorelease];
        NSManagedObjectContext *displayContext = [[currentDatabase.managedObjectContext retain] autorelease];
        DicomDatabase* idatabase = [currentDatabase independentDatabase];
        NSNumberFormatter *countFormatter = [[decimalNumberFormatter copy] autorelease];
        if (!idatabase)
        {
            _computingNumberOfStudiesForAlbums = NO;
            [self performSelectorOnMainThread:@selector(delayedRefreshAlbums) withObject:nil waitUntilDone:NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
            return;
        }

        __block NSArray *albumObjectIDs = nil;
        @synchronized (self)
        {
            albumObjectIDs = _cachedAlbumsIDs ? [NSArray arrayWithArray:_cachedAlbumsIDs] : [NSArray array];
        }

        N2PerformManagedObjectContextBlockAndWait(idatabase.managedObjectContext, ^{
        @try
        {
            if( albumObjectIDs.count == 0)
                albumObjectIDs = [[[[idatabase albums] valueForKey:@"objectID"] copy] autorelease];

            NSMutableArray* NoOfStudies = [NSMutableArray array];
            
            // compute number of studies in database
            NSInteger count = -1;
            @try
            {
                count = [idatabase countObjectsForEntity:idatabase.studyEntity
                                                 predicate:[self nonSurgicalProcedureStudiesPredicate]];
            }
            @catch (NSException* e)
            {
                N2LogExceptionWithStackTrace(e);
            }
            [NoOfStudies addObject: count >= 0 ? [countFormatter stringForObjectValue:[NSNumber numberWithInteger:count]] : @"#"];

            @synchronized (_albumNoOfStudiesCache)
            {
                if( _albumNoOfStudiesCache.count == 0)
                    [_albumNoOfStudiesCache addObject:[NoOfStudies objectAtIndex:0]];
                else
                    [_albumNoOfStudiesCache replaceObjectAtIndex:0 withObject:[NoOfStudies objectAtIndex:0]];
            }
            [self publishAlbumSidebarCount:NoOfStudies[0] albumID:nil database:currentDatabase context:displayContext];
            
            // compute every album's studies count
            
            NSUInteger albumIndex = 0;
            for (NSManagedObjectID* albumObjectID in albumObjectIDs)
            {
                if( currentDatabase != _database) // We switched the main database...
                {
                    [self performSelectorOnMainThread:@selector(delayedRefreshAlbums) withObject:nil waitUntilDone:NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
                    break;
                }
                
                DicomAlbum* ialbum = [idatabase objectWithID:albumObjectID];
                if (!ialbum || ialbum.isDeleted) continue;
                NSUInteger countCacheIndex = NoOfStudies.count;
                count = -1;
                if( ialbum.smartAlbum.boolValue == YES)
                {
                    activityThread.status = [NSString stringWithFormat:NSLocalizedString(@"Counting %@...", nil), ialbum.name ?: NSLocalizedString(@"Smart Album", nil)];
                    activityThread.progress = -1;

                    @synchronized (_albumNoOfStudiesCache)
                    {
                        while( _albumNoOfStudiesCache.count <= countCacheIndex)
                            [_albumNoOfStudiesCache addObject:@"#"];
                        [_albumNoOfStudiesCache replaceObjectAtIndex:countCacheIndex withObject:@"..."];
                    }
                    [self publishAlbumSidebarCount:@"..." albumID:albumObjectID database:currentDatabase context:displayContext];

                    NSError *countError = nil;
                    NSPredicate *smartAlbumPredicate = [NSCompoundPredicate andPredicateWithSubpredicates:
                        [NSArray arrayWithObjects:[self smartAlbumPredicate:ialbum], [self nonSurgicalProcedureStudiesPredicate], nil]];
                    NSUInteger smartAlbumCount = [idatabase countObjectsForEntity:idatabase.studyEntity
                                                                          predicate:smartAlbumPredicate
                                                                              error:&countError];
                    if( countError)
                        NSLog(@"Smart Album count failed for %@: %@", ialbum.name, countError);
                    else
                        count = (NSInteger)smartAlbumCount;
                }
                else
                {
                    activityThread.status = ialbum.name;
                    if ([ialbum isSeriesCollection])
                    {
                        count = 0;
                        NSSet *keys = [NSSet setWithArray:[ialbum seriesCollectionKeys]];
                        for (DicomStudy *study in ialbum.studies)
                            for (DicomSeries *series in study.series)
                                if ([keys containsObject:[DicomAlbum seriesCollectionKeyForSeries:series]])
                                    count++;
                    }
                    else
                        count = ialbum.studies.count;
                }
                
                NSString *formattedCount = count >= 0 ? [countFormatter stringForObjectValue:[NSNumber numberWithInteger:count]] : @"#";
                [NoOfStudies addObject:formattedCount];

                if( ialbum.smartAlbum.boolValue == YES)
                {
                    @synchronized (_albumNoOfStudiesCache)
                    {
                        if( currentDatabase == _database)
                        {
                            while( _albumNoOfStudiesCache.count <= countCacheIndex)
                                [_albumNoOfStudiesCache addObject:@"#"];
                            [_albumNoOfStudiesCache replaceObjectAtIndex:countCacheIndex withObject:formattedCount];
                        }
                    }
                }
                [self publishAlbumSidebarCount:formattedCount albumID:albumObjectID database:currentDatabase context:displayContext];

                albumIndex++;
                if( albumObjectIDs.count)
                    activityThread.progress = (CGFloat)albumIndex / (CGFloat)albumObjectIDs.count;
                
                if( activityThread.isCancelled)
                    break;
            }
            
            @synchronized (_albumNoOfStudiesCache)
            {
                if (currentDatabase == _database) // Did we switch the main database...
                    [_albumNoOfStudiesCache setArray:NoOfStudies];
            }

            activityThread.progress = 1;
            
        }
        @catch (NSException * e)
        {
            N2LogExceptionWithStackTrace(e);
        }
        });
    } @catch (NSException* e) {
        N2LogExceptionWithStackTrace(e);
    } @finally {
        _computingNumberOfStudiesForAlbums = NO;
        [self performSelectorOnMainThread:@selector(refreshAlbumSidebarViews) withObject:nil waitUntilDone:NO modes:@[NSRunLoopCommonModes]];
        [pool release];
    }
}

- (void)delayedRefreshAlbums
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshAlbums) object:nil];
    [self performSelector:@selector(refreshAlbums) withObject:nil afterDelay:20];
}

- (void)refreshAlbums
{
    if( [NSThread isMainThread] == NO)
    {
        [self performSelectorOnMainThread:@selector(refreshAlbums) withObject:nil waitUntilDone:NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
        return;
    }

    if( _database)
    {
        if( _computingNumberOfStudiesForAlbums)
            [self delayedRefreshAlbums];
        else
        {
            if ([[NSUserDefaults standardUserDefaults] boolForKey: @"hideListenerError"] == NO || [self.window isVisible]) // Server Mode: dont refresh albums
            {
                _computingNumberOfStudiesForAlbums = YES;
                NSThread *thread = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(_computeNumberOfStudiesForAlbumsThread) object:nil] autorelease];
                thread.name = NSLocalizedString(@"Compute Albums...", nil);
                thread.status = NSLocalizedString(@"Counting database studies...", nil);
                thread.progress = -1;
                [[ThreadsManager defaultManager] addThreadAndStart:thread];
            }
        }
    }
}

- (void)refreshDatabase: (id)sender
{
    if( [[AppController sharedAppController] isSessionInactive] || waitForRunningProcess) return;
    if( _database == nil) return;
    if( DatabaseIsEdited) return;
    if( [databaseOutline editedRow] != -1) return;
    
    NSArray *albumArray = self.albumArray;
    
    if( albumTable.selectedRow >= [albumArray count]) return;
    
    if( [[[albumArray objectAtIndex: albumTable.selectedRow] valueForKey:@"smartAlbum"] boolValue] == YES)
    {
        @try
        {
            [self invalidateSmartAlbumFetch];
            [self outlineViewRefresh];
            [self refreshAlbums];
        }
        @catch (NSException * e)
        {
            N2LogExceptionWithStackTrace(e);
        }
    }
    else
    {
        //For filters depending on time....
        [self refreshAlbums];
        [databaseOutline reloadData];
        [comparativeTable reloadData];
    }
    
    if( [QueryController currentQueryController])
        [[QueryController currentQueryController] refresh: self];
    else if( [QueryController currentAutoQueryController])
        [[QueryController currentAutoQueryController] refresh: self];
}

- (BOOL)seriesDescriptionSearchIsActive
{
    if( searchType != HorosSeriesDescriptionSearchType)
        return NO;

    return [[_searchString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] >= 2;
}

- (BOOL)series:(id)series matchesSeriesDescriptionSearch:(NSString*)searchString
{
    if( series == nil || searchString.length == 0)
        return NO;

    return HorosStringContainsStandaloneSearchTerm([series valueForKey:@"name"], searchString) ||
        HorosStringContainsStandaloneSearchTerm([series valueForKey:@"seriesDescription"], searchString);
}

- (NSArray*)outlineChildrenArray:(id)item
{
    NSArray *children = [self childrenArray:item];
    if( children == nil)
        return [NSArray array];

    if( [item isKindOfClass:[DicomStudy class]] && [self selectedSeriesCollection])
        children = [self seriesCollectionSeriesForStudy:item onlyImages:YES];

    if( [self seriesDescriptionSearchIsActive] == NO || ![[item valueForKey:@"type"] isEqualToString:@"Study"])
        return children;

    NSMutableArray *matchingSeries = [NSMutableArray array];
    for( id series in children)
    {
        if( [self series:series matchesSeriesDescriptionSearch:_searchString])
            [matchingSeries addObject:series];
    }

    return matchingSeries;
}

- (NSArray*)studiesMatchingSeriesDescriptionSearchInStudies:(NSArray*)studies
{
    if( [self seriesDescriptionSearchIsActive] == NO)
        return studies ?: [NSArray array];

    NSMutableArray *matchingStudies = [NSMutableArray array];
    for( id study in studies)
    {
        if( [study isDistant] == NO && [[self outlineChildrenArray:study] count] > 0)
            [matchingStudies addObject:study];
    }

    return matchingStudies;
}

- (NSArray*) childrenArray: (id)item onlyImages: (BOOL)onlyImages
{
    if( [item isDistant])
        return [NSArray array];
    
    if( [item isDeleted])
    {
        if( [item isDeleted])
            NSLog( @"----- isDeleted - childrenArray : we have to refresh the outlineView...");
        
        if( [item isDeleted] || item == nil)
            return [NSArray array];
    }
    
    if ([[item valueForKey:@"type"] isEqualToString:@"Series"])
    {
        
        NSArray *sortedArray = [item sortedImages];
        
        
        return sortedArray;
    }
    
    if ([[item valueForKey:@"type"] isEqualToString:@"Study"])
    {
        
        NSArray *sortedArray = nil;
        @try
        {
            if( onlyImages) sortedArray = [item valueForKey:@"imageSeries"];
            else
            {
                sortedArray = [item valueForKey:@"allSeries"];
                
                // Put the ROI, Comments, Reports, ... at the end of the array
                NSMutableArray *resortedArray = [NSMutableArray arrayWithArray: sortedArray];
                NSMutableArray *SRArray = [NSMutableArray array];
                
                for( int i = 0 ; i < [resortedArray count]; i++)
                {
                    if( [DCMAbstractSyntaxUID isStructuredReport: [[resortedArray objectAtIndex: i] valueForKey:@"seriesSOPClassUID"]])
                        [SRArray addObject: [resortedArray objectAtIndex: i]];
                }
                
                [resortedArray removeObjectsInArray: SRArray];
                [resortedArray addObjectsFromArray: SRArray];
                
                sortedArray = resortedArray;
            }
        }
        @catch (NSException * e)
        {
            N2LogExceptionWithStackTrace(e);
        }
        
        
        return sortedArray;
    }
    
    return nil;
}

- (NSArray*) childrenArray: (id) item
{
    return [self childrenArray: item onlyImages: YES];
}

- (NSArray*) imagesArray: (id) item preferredObject: (int) preferredObject onlyImages:(BOOL) onlyImages
{
    NSArray			*childrenArray = [item isKindOfClass:[DicomStudy class]] && [self selectedSeriesCollection]
        ? [self seriesCollectionSeriesForStudy:item onlyImages:onlyImages]
        : [self childrenArray:item onlyImages:onlyImages];
    NSMutableArray	*imagesPathArray = nil;
    
    if( childrenArray == nil)
        return nil;
    
    
    @try
    {
        if ([[item valueForKey:@"type"] isEqualToString:@"Series"])
        {
            imagesPathArray = [NSMutableArray arrayWithArray: childrenArray];
        }
        else if ([[item valueForKey:@"type"] isEqualToString:@"Study"])
        {
            imagesPathArray = [NSMutableArray arrayWithCapacity: [childrenArray count]];
            
            BOOL first = YES;
            
            for( id i in childrenArray)
            {
                int whichObject = preferredObject;
                
                if( preferredObject == oFirstForFirst)
                {
                    if( first == NO) preferredObject = oAny;
                }
                
                first = NO;
                
                if( preferredObject != oMiddle)
                {
                    if( [i primitiveValueForKey:@"thumbnail"] == nil)
                        whichObject = oMiddle;
                }
                
                switch( whichObject)
                {
                    case oAny:
                    {
                        NSManagedObject	*obj = [[i valueForKey:@"images"] anyObject];
                        if( obj) [imagesPathArray addObject: obj];
                    }
                        break;
                        
                    case oMiddle:
                    {
                        NSArray	*seriesArray = [self childrenArray: i onlyImages:onlyImages];
                        
                        // Get the middle image of the series
                        if( [seriesArray count] > 0)
                        {
                            if( [seriesArray count] > 1)
                                [imagesPathArray addObject: [seriesArray objectAtIndex: -1 + [seriesArray count]/2]];
                            else
                                [imagesPathArray addObject: [seriesArray objectAtIndex: [seriesArray count]/2]];
                        }
                    }
                        
                        break;
                        
                    case oFirstForFirst:
                    {
                        NSArray	*seriesArray = [self childrenArray: i onlyImages:onlyImages];
                        
                        // Get the middle image of the series
                        if( [seriesArray count] > 0)
                            [imagesPathArray addObject: [seriesArray objectAtIndex: 0]];
                    }
                        break;
                }
            }
        }
    }
    
    @catch (NSException *e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    
    return imagesPathArray;
}

- (NSArray*) imagesArray: (id) item preferredObject: (int) preferredObject
{
    return [self imagesArray: item preferredObject: oAny onlyImages:YES];
}

- (NSArray*) imagesArray: (id) item onlyImages:(BOOL) onlyImages
{
    return [self imagesArray: item preferredObject: oAny onlyImages: onlyImages];
}

- (NSArray*) imagesArray: (id) item
{
    return [self imagesArray: item preferredObject: oAny];
}

- (NSArray*) imagesPathArray: (id) item
{
    return [[self imagesArray: item] valueForKey: @"completePath"];
}

- (NSManagedObject *)firstObjectForDatabaseOutlineSelection
{
    NSManagedObject *aFile = [databaseOutline itemAtRow:[databaseOutline selectedRow]];
    
    
    if( [[aFile valueForKey:@"type"] isEqualToString:@"Study"])
        aFile = [self selectedSeriesCollection] ? [[self seriesCollectionSeriesForStudy:(DicomStudy*)aFile onlyImages:YES] firstObject] : [[aFile valueForKey:@"series"] anyObject];
    
    if( [[aFile valueForKey:@"type"] isEqualToString:@"Series"])
        aFile = [[aFile valueForKey:@"images"] anyObject];
    
    
    return aFile;
}

#define BONJOURPACKETS 50

- (NSMutableArray*)filesForDatabaseOutlineSelection:(NSMutableArray*)correspondingManagedObjects treeObjects:(NSMutableSet*)treeManagedObjects onlyImages:(BOOL)onlyImages
{
    NSMutableArray *selectedFiles = [NSMutableArray array];
    NSIndexSet *rowEnumerator = [databaseOutline selectedRowIndexes];
    
    if( cachedFilesForDatabaseOutlineSelectionIndex && [[databaseOutline selectedRowIndexes] isEqualToIndexSet: cachedFilesForDatabaseOutlineSelectionIndex] && onlyImages == YES)
    {
        [selectedFiles addObjectsFromArray: cachedFilesForDatabaseOutlineSelectionSelectedFiles];
        
        if( correspondingManagedObjects)
            [correspondingManagedObjects addObjectsFromArray: cachedFilesForDatabaseOutlineSelectionCorrespondingObjects];
        if( treeManagedObjects)
            [treeManagedObjects addObjectsFromArray: cachedFilesForDatabaseOutlineSelectionTreeObjects.allObjects];
        
        return selectedFiles;
    }
    
    NSManagedObjectContext	*context = self.database.managedObjectContext;
    
    if( correspondingManagedObjects == nil) correspondingManagedObjects = [NSMutableArray array];
    if( treeManagedObjects == nil) treeManagedObjects = [NSMutableSet set];
    
    [context retain];
    
    @try
    {
        for (NSUInteger row = [rowEnumerator firstIndex]; row != NSNotFound; row = [rowEnumerator indexGreaterThanIndex: row])
        {
            id selectedItem = [databaseOutline itemAtRow: row];
            NSManagedObject *curObj = selectedItem;
            if( [self isSurgicalProcedureItem:selectedItem])
            {
                NSString *xid = [selectedItem XID];
                if( xid.length)
                    curObj = [self.database objectWithID:[NSManagedObject UidForXid:xid]];
            }
            
            if( [curObj isKindOfClass: [NSManagedObject class]]) // not a distant study
            {
                if( [[curObj valueForKey:@"type"] isEqualToString:@"Series"])
                {
                    @autoreleasepool {
                        NSArray	*imagesArray = [self imagesArray: curObj onlyImages: onlyImages];
                        
                        [correspondingManagedObjects addObjectsFromArray: imagesArray];
                    }
                }
                
                if( [[curObj valueForKey:@"type"] isEqualToString:@"Study"])
                {
                    @autoreleasepool {
                        NSArray	*seriesArray = [self selectedSeriesCollection]
                            ? [self seriesCollectionSeriesForStudy:(DicomStudy*)curObj onlyImages:onlyImages]
                            : [self childrenArray:curObj onlyImages:onlyImages];
                        
                        int totImage = 0;
                        DicomSeries* dontDelete = nil;
                        
                        for (DicomSeries* obj in seriesArray)
                        {
                            NSArray	*imagesArray = [self imagesArray: obj onlyImages: onlyImages];
                            
                            totImage += [imagesArray count];
                            
                            [correspondingManagedObjects addObjectsFromArray: imagesArray];
                            
                            if ([obj.name isEqualToString:@"OsiriX No Autodeletion"] && obj.id.intValue == 5005)
                                dontDelete = obj;
                        }
                        
                        if (totImage && dontDelete) // there are images, remove the "OsiriX No Autodeletion" series
                            [context deleteObject:dontDelete];
                        
                        if (onlyImages == NO && totImage == 0 && dontDelete == nil) // We don't want empty studies, unless the "OsiriX No Autodeletion" series is there...
                            [context deleteObject: curObj];
                    }
                }
                
                if (![curObj isDeleted])
                    [treeManagedObjects addObject:curObj];
            }
        }
        
        [correspondingManagedObjects removeDuplicatedObjects];
        
        if (![_database isLocal])
        {
            Wait *splash = [[Wait alloc] initWithString: NSLocalizedString(@"Downloading files...", nil)];
            [splash showWindow:self];
            [splash setCancel: YES];
            
            [[splash progress] setMaxValue: [correspondingManagedObjects count]];
            
            for( NSManagedObject *obj in correspondingManagedObjects)
            {
                if( [splash aborted] == NO)
                {
                    @autoreleasepool
                    {
                        NSString *p = [self getLocalDCMPath: obj :BONJOURPACKETS];
                        
                        [selectedFiles addObject: p];
                        
                        [splash incrementBy: 1];
                    }
                }
            }
            
            if( [splash aborted])
            {
                [selectedFiles removeAllObjects];
                [correspondingManagedObjects removeAllObjects];
            }
            
            [splash close];
            [splash autorelease];
        }
        else
        {
            [selectedFiles addObjectsFromArray: [correspondingManagedObjects valueForKey: @"completePath"]];
        }
        
        if( [correspondingManagedObjects count] != [selectedFiles count])
            NSLog(@"****** WARNING [correspondingManagedObjects count] != [selectedFiles count]");
    }
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    [context save: nil];
    [context release];
    
    if( onlyImages)
    {
        [cachedFilesForDatabaseOutlineSelectionSelectedFiles release];
        [cachedFilesForDatabaseOutlineSelectionCorrespondingObjects release];
        [cachedFilesForDatabaseOutlineSelectionTreeObjects release];
        [cachedFilesForDatabaseOutlineSelectionIndex release];
        
        cachedFilesForDatabaseOutlineSelectionIndex = [[NSIndexSet alloc] initWithIndexSet: [databaseOutline selectedRowIndexes]];
        cachedFilesForDatabaseOutlineSelectionSelectedFiles = [[NSMutableArray alloc] initWithArray:selectedFiles];
        cachedFilesForDatabaseOutlineSelectionTreeObjects = [[NSMutableSet alloc] initWithSet:treeManagedObjects];
        cachedFilesForDatabaseOutlineSelectionCorrespondingObjects = [[NSMutableArray alloc] initWithArray:correspondingManagedObjects];
    }
    
    return selectedFiles;
}

- (NSMutableArray*)filesForDatabaseOutlineSelection:(NSMutableArray*)correspondingManagedObjects onlyImages:(BOOL)onlyImages {
    return [self filesForDatabaseOutlineSelection:correspondingManagedObjects treeObjects:nil onlyImages:onlyImages];
}

- (NSMutableArray *)filesForDatabaseOutlineSelection :(NSMutableArray*) correspondingManagedObjects
{
    return [self filesForDatabaseOutlineSelection:correspondingManagedObjects onlyImages: YES];
}

- (void) resetROIsAndKeysButton
{
    ROIsAndKeyImagesButtonAvailable = NO;
    
    NSMutableArray *i = [NSMutableArray arrayWithArray: [[toolbar items] valueForKey: @"itemIdentifier"]];
    if( [i containsObject: OpenKeyImagesAndROIsToolbarItemIdentifier] && [_database isLocal])
    {
        if( [[databaseOutline selectedRowIndexes] count] >= 5)	//[[self window] firstResponder] == databaseOutline &&
            ROIsAndKeyImagesButtonAvailable = YES;
        else
        {
            NSEvent *event = [[NSApplication sharedApplication] currentEvent];
            
            if([event modifierFlags] & NSEventModifierFlagOption)
            {
                if( [[self KeyImages: nil] count] == 0) ROIsAndKeyImagesButtonAvailable = NO;
                else ROIsAndKeyImagesButtonAvailable = YES;
            }
            else if([event modifierFlags] & NSEventModifierFlagShift)
            {
                if( [[self ROIImages: nil] count] == 0) ROIsAndKeyImagesButtonAvailable = NO;
                else ROIsAndKeyImagesButtonAvailable = YES;
            }
            else
            {
                if( [[self ROIsAndKeyImages: nil] count] == 0) ROIsAndKeyImagesButtonAvailable = NO;
                else ROIsAndKeyImagesButtonAvailable = YES;
            }
        }
    }
}

+ (NSArray*) comparativeServers
{
    NSMutableArray* servers = [NSMutableArray array];
    NSArray* sources = [DCMNetServiceDelegate DICOMServersList];
    NSMutableArray* comparativeNodesDescription = [NSMutableArray array];
    NSMutableArray* comparativeNodesAddress = [NSMutableArray array];
    for( NSDictionary *si in [[NSUserDefaults standardUserDefaults] arrayForKey: @"comparativeSearchDICOMNodes"])
    {
        if( [[si valueForKey: @"server"] valueForKey: @"Description"])
            [comparativeNodesDescription addObject: [[si valueForKey: @"server"] valueForKey: @"Description"]];
        
        if( [[si valueForKey: @"server"] valueForKey: @"Address"])
            [comparativeNodesAddress addObject: [[si valueForKey: @"server"] valueForKey: @"Address"]];
    }
    
    if( comparativeNodesDescription.count != comparativeNodesAddress.count)
        NSLog( @"**** comparativeNodesDescription.count != comparativeNodesAddress.count");
    else
    {
        for( int x = 0; x < comparativeNodesDescription.count; x++)
        {
            NSString *description = [comparativeNodesDescription objectAtIndex: x];
            NSString *address = [comparativeNodesAddress objectAtIndex: x];
            
            for (NSDictionary* si in sources)
            {
                if( [description isEqualToString: [si objectForKey:@"Description"]] && [address isEqualToString: [si objectForKey:@"Address"]])
                    [servers addObject: si];
            }
        }
    }
    
    return servers;
}

+ (NSString*) stringForSearchType:(int) curSearchType
{
    switch( curSearchType)
    {
        case 7:			// All fields -> Use only the Patient Name for distant nodes
        case 0:			// Patient Name
            return NSLocalizedString( @"Patient Name", nil);
            break;
            
        case 1:			// Patient ID
            return NSLocalizedString( @"Patient ID", nil);
            break;
            
        case 2:			// Study ID
            return NSLocalizedString( @"Study ID", nil);
            break;
            
        case 3:			// Comments
            return NSLocalizedString( @"Comments", nil);
            break;
            
        case 4:			// Description
            return NSLocalizedString( @"Description", nil);
            break;

        case HorosSeriesDescriptionSearchType:
            return NSLocalizedString(@"Series Name / Description", nil);
            break;
            
        case 5:			// Modality
            return NSLocalizedString( @"Modality", nil);
            break;
            
        case 6:			// Accession Number
            return NSLocalizedString( @"AccessionNumber", nil);
            break;
    }
    
    return @"";
}

- (NSArray*) distantStudiesForSearchString: (NSString*) curSearchString type:(int) curSearchType
{
    if( curSearchType == HorosSeriesDescriptionSearchType)
        return [NSArray array];

    if( !searchForComparativeStudiesLock)
        searchForComparativeStudiesLock = [NSRecursiveLock new];
    
    [searchForComparativeStudiesLock lock];
    
    @try
    {
        NSArray *servers = [BrowserController comparativeServers];
        
        // Distant studies
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        
        switch( curSearchType)
        {
            case 7:			// All fields -> Use only the Patient Name for distant nodes
            case 0:			// Patient Name
                curSearchString = [curSearchString stringByReplacingOccurrencesOfString: @", " withString: @" "];
                curSearchString = [curSearchString stringByReplacingOccurrencesOfString: @"," withString: @" "];
                
                [d setObject: [curSearchString stringByAppendingString:@"*"] forKey: @"PatientsName"];
                break;
                
            case 1:			// Patient ID
                [d setObject: curSearchString forKey: @"PatientID"];
                break;
                
            case 2:			// Study ID
                [d setObject: curSearchString forKey: @"StudyID"];
                break;
                
            case 3:			// Comments
                [d setObject: [curSearchString stringByAppendingString:@"*"] forKey: @"Comments"];
                break;
                
            case 4:			// PACS study-level queries can only search Study Description here
                [d setObject: [curSearchString stringByAppendingString:@"*"] forKey: @"StudyDescription"];
                break;
                
            case 5:			// Modality
                [d setObject: [NSArray arrayWithObject: curSearchString] forKey: @"modality"];
                break;
                
            case 6:			// Accession Number
                [d setObject: curSearchString forKey: @"AccessionNumber"];
                break;
        }
        
        // Modality Filter?
        if( [modalityFilterMenu indexOfSelectedItem] > 0 && self.modalityFilter.length)
            [d setObject: [NSArray arrayWithObject: self.modalityFilter] forKey: @"modality"];
        
        NSArray *result = [QueryController queryStudiesForFilters: d servers: servers showErrors: NO];
        
        if(( curSearchType == 0 || curSearchType == 7) && [[curSearchString componentsSeparatedByString: @" "] count] > 1) // For patient name, if several components, try with ^ separator, and add missing results
        {
            NSString *s = [curSearchString stringByAppendingString:@"*"];
            
            // replace last occurence // fan siu hung
            s = [s stringByReplacingCharactersInRange: [s rangeOfString: @" " options: NSBackwardsSearch] withString: @"^"];
            
            [d setObject: s forKey: @"PatientsName"];
            
            NSArray *subResult = [QueryController queryStudiesForFilters: d servers: servers showErrors: NO];
            
            NSArray *resultUIDs = [result valueForKey: @"uid"];
            
            for( DCMTKQueryNode *n in subResult)
            {
                if( [resultUIDs containsObject: n.uid] == NO)
                    result = [result arrayByAddingObject: n];
            }
        }
        
        return result;
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
        [searchForComparativeStudiesLock unlock];
    }
    return nil;
}

- (void) searchForSearchField: (NSDictionary*) dict
{
    if( self.database == nil)
        return;
    
    if( self.database.isReadOnly || !self.database.isLocal)
        return;
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"searchForComparativeStudiesOnDICOMNodes"] == NO)
        return;
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"PACSOnDemandForSearchField"] == NO)
        return;
    
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    
    int selectedAlbumIndex = [[dict objectForKey: @"selectedAlbumIndex"] intValue];
    int curSearchType = [[dict objectForKey: @"searchType"] intValue];
    NSString *curSearchString = [dict objectForKey: @"searchString"];

    if( curSearchType == HorosSeriesDescriptionSearchType || curSearchType == HorosSurgerySearchType)
    {
        [pool release];
        return;
    }
    
    [NSThread currentThread].name = NSLocalizedString( @"Search For Search Field...", nil);
    
    if( curSearchType == searchType && [curSearchString isEqualToString: _searchString]) // There was maybe other locks in the queue...
    {
        NSLog( @"Search For %@: %@", [BrowserController stringForSearchType: curSearchType], curSearchString);
        
        if( [curSearchString length] > 2 || (_searchString.length >= 2 && searchType == 5))
        {
            if( !searchForComparativeStudiesLock)
                searchForComparativeStudiesLock = [NSRecursiveLock new];
            
            @synchronized( smartAlbumDistantArraySync)
            {
                if( smartAlbumDistantSearchArray == nil)
                    smartAlbumDistantSearchArray = [[NSMutableArray alloc] init];
                
                [smartAlbumDistantSearchArray addObject: [NSThread currentThread]];
                distantSearchThread = [[NSThread currentThread] retain];
            }
            
            [searchForComparativeStudiesLock lock];
            
            if( curSearchType == searchType && [curSearchString isEqualToString: _searchString] && [[NSThread currentThread] isCancelled] == NO) // There was maybe other locks in the queue...
            {
                id lastObjectInQueue = nil;
                
                @synchronized( smartAlbumDistantArraySync)
                {
                    lastObjectInQueue = [smartAlbumDistantSearchArray lastObject];
                }
                
                if( [NSThread currentThread] == lastObjectInQueue)
                {
                    [NSThread currentThread].name = [NSString stringWithFormat: NSLocalizedString( @"Search %@: %@", nil), [BrowserController stringForSearchType: curSearchType], curSearchString];
                    [[ThreadsManager defaultManager] addThreadAndStart: [NSThread currentThread]];
                    
                    @try
                    {
                        NSArray *array = [self distantStudiesForSearchString: curSearchString type: curSearchType];
                        
                        if( selectedAlbumIndex == 0)
                        {
                            @synchronized( smartAlbumDistantArraySync)
                            {
                                [smartAlbumDistantArray release];
                                smartAlbumDistantArray = [array retain];
                            }
                        }
                        else distantEntireDBResultCount = array.count;
                        
                        self.distantSearchString = curSearchString;
                        self.distantSearchType = curSearchType;
                        
                        if( curSearchType == searchType && [curSearchString isEqualToString: _searchString]) // There were maybe other locks in the queue...
                        {
                            if( selectedAlbumIndex == 0)
                                [self performSelectorOnMainThread: @selector(_refreshDatabaseDisplay) withObject: nil waitUntilDone: NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
                            else
                                [self performSelectorOnMainThread: @selector(refreshEntireDBResult) withObject: nil waitUntilDone: NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
                        }
                    }
                    @catch (NSException* e)
                    {
                        N2LogExceptionWithStackTrace(e);
                    }
                    @finally
                    {
                        [[ThreadsManager defaultManager] removeThread:[NSThread currentThread]];
                    }
                }
            }
            
            @synchronized( smartAlbumDistantArraySync)
            {
                [smartAlbumDistantSearchArray removeObject: [NSThread currentThread]];
            }
            
            [searchForComparativeStudiesLock unlock];
        }
    }
    
    [pool release];
}

- (NSArray*) distantStudiesForIntervalFrom: (NSDate*) from to:(NSDate*) to
{
    if( !searchForComparativeStudiesLock)
        searchForComparativeStudiesLock = [NSRecursiveLock new];
    
    [searchForComparativeStudiesLock lock];
    
    @try
    {
        NSArray *servers = [BrowserController comparativeServers];
        
        // Distant studies
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        
        if( from && to)
            [d setObject: [NSNumber numberWithInt: between] forKey: @"date"];
        else if( from)
            [d setObject: [NSNumber numberWithInt: after] forKey: @"date"];
        
        [d setObject: from forKey: @"fromDate"];
        
        if( to)
            [d setObject: to forKey: @"toDate"];
        
        // Modality Filter?
        if( [modalityFilterMenu indexOfSelectedItem] > 0 && self.modalityFilter.length)
            [d setObject: [NSArray arrayWithObject: self.modalityFilter] forKey: @"modality"];
        
        return [QueryController queryStudiesForFilters: d servers: servers showErrors: NO];
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
        [searchForComparativeStudiesLock unlock];
    }
    return nil;
}

- (void) searchForTimeIntervalFromTo: (NSDictionary*) dict
{
    if( self.database == nil)
        return;
    
    if( self.database.isReadOnly)
        return;
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"searchForComparativeStudiesOnDICOMNodes"] == NO)
        return;
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"PACSOnDemandForSearchField"] == NO)
        return;
    
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    
    NSDate* from = [dict objectForKey: @"from"];
    NSDate* to = [dict objectForKey: @"to"];
    
    [NSThread currentThread].name = @"Search For Time Interval Studies";
    
    if( [from isEqualToDate: timeIntervalStart] && (to == nil || [to isEqualToDate: timeIntervalEnd])) // There was maybe other locks in the queue...
    {
        NSLog( @"Search time interval: %@ to %@", from, to);
        
        {
            if( !searchForComparativeStudiesLock)
                searchForComparativeStudiesLock = [NSRecursiveLock new];
            
            @synchronized( smartAlbumDistantArraySync)
            {
                if( smartAlbumDistantSearchArray == nil)
                    smartAlbumDistantSearchArray = [[NSMutableArray alloc] init];
                
                [smartAlbumDistantSearchArray addObject: [NSThread currentThread]];
                distantSearchThread = [[NSThread currentThread] retain];
            }
            
            [searchForComparativeStudiesLock lock];
            
            if( [from isEqualToDate: timeIntervalStart] && (to == nil || [to isEqualToDate: timeIntervalEnd]) && [[NSThread currentThread] isCancelled] == NO) // There was maybe other locks in the queue...
            {
                id lastObjectInQueue = nil;
                
                @synchronized( smartAlbumDistantArraySync)
                {
                    lastObjectInQueue = [smartAlbumDistantSearchArray lastObject];
                }
                
                if( [NSThread currentThread] == lastObjectInQueue)
                {
                    [NSThread currentThread].name = NSLocalizedString( @"Search Time Interval...", nil);
                    [[ThreadsManager defaultManager] addThreadAndStart: [NSThread currentThread]];
                    
                    @try
                    {
                        NSArray *array = [self distantStudiesForIntervalFrom: from to: to];
                        @synchronized( smartAlbumDistantArraySync)
                        {
                            [smartAlbumDistantArray release];
                            smartAlbumDistantArray = [array retain];
                        }
                        
                        self.distantTimeIntervalStart = from;
                        self.distantTimeIntervalEnd = to;
                        
                        if( [from isEqualToDate: timeIntervalStart] && (to == nil || [to isEqualToDate: timeIntervalEnd])) // There was maybe other locks in the queue...
                            [self performSelectorOnMainThread: @selector(_refreshDatabaseDisplay) withObject: nil waitUntilDone: NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
                    }
                    @catch (NSException* e)
                    {
                        N2LogExceptionWithStackTrace(e);
                    }
                    @finally
                    {
                        [[ThreadsManager defaultManager] removeThread:[NSThread currentThread]];
                    }
                }
            }
            
            @synchronized( smartAlbumDistantArraySync)
            {
                [smartAlbumDistantSearchArray removeObject: [NSThread currentThread]];
            }
            
            [searchForComparativeStudiesLock unlock];
        }
    }
    
    [pool release];
}

- (NSArray*) distantStudiesForSmartAlbum: (NSString*) albumName
{
    if( self.database.isReadOnly || !self.database.isLocal)
        return [NSArray array];
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"searchForComparativeStudiesOnDICOMNodes"] == NO)
        return [NSArray array];
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"searchForSmartAlbumStudiesOnDICOMNodes"] == NO)
        return [NSArray array];
    
    if( !searchForComparativeStudiesLock)
        searchForComparativeStudiesLock = [NSRecursiveLock new];
    
    [searchForComparativeStudiesLock lock];
    
    @try
    {
        NSArray *servers = [BrowserController comparativeServers];
        
        // Distant studies
        // In current versions, two filters exist: modality & date
        for( NSDictionary *d in [[NSUserDefaults standardUserDefaults] objectForKey: @"smartAlbumStudiesDICOMNodes"])
        {
            if( [[d valueForKey: @"activated"] boolValue] && [albumName isEqualToString: [d valueForKey: @"name"]])
            {
                return [QueryController queryStudiesForFilters: d servers: servers showErrors: NO];
            }
        }
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
        [searchForComparativeStudiesLock unlock];
    }
    return nil;
}

- (void) searchForSmartAlbumDistantStudies: (NSString*) albumName
{
    if( self.database == nil)
        return;
    
    if( self.database.isReadOnly || !self.database.isLocal)
        return;
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"searchForComparativeStudiesOnDICOMNodes"] == NO)
        return;
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"searchForSmartAlbumStudiesOnDICOMNodes"] == NO)
        return;
    
    if( albumName.length == 0)
        return;
    
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    
    [NSThread currentThread].name = @"Search For Smart Album Distant Studies";
    
    if( [albumName isEqualToString: self.selectedAlbumName]) // There was maybe other locks in the queue...
    {
        NSLog( @"Search album: %@", albumName);
        
        lastRefreshSmartAlbumDistantStudies = [NSDate timeIntervalSinceReferenceDate];
        
        {
            if( !searchForComparativeStudiesLock)
                searchForComparativeStudiesLock = [NSRecursiveLock new];
            
            @synchronized( smartAlbumDistantArraySync)
            {
                if( smartAlbumDistantSearchArray == nil)
                    smartAlbumDistantSearchArray = [[NSMutableArray alloc] init];
                
                for( NSThread *t in smartAlbumDistantSearchArray)
                    [t setIsCancelled: YES];
                
                [smartAlbumDistantSearchArray addObject: [NSThread currentThread]];
            }
            
            [searchForComparativeStudiesLock lock];
            
            if( [albumName isEqualToString: self.selectedAlbumName] && [[NSThread currentThread] isCancelled] == NO) // There was maybe other locks in the queue...
            {
                id lastObjectInQueue = nil;
                
                @synchronized( smartAlbumDistantArraySync)
                {
                    lastObjectInQueue = [smartAlbumDistantSearchArray lastObject];
                }
                
                if( [NSThread currentThread] == lastObjectInQueue)
                {
                    [NSThread currentThread].name = [NSString stringWithFormat: NSLocalizedString( @"Search Smart Album...", nil), albumName];
                    [[ThreadsManager defaultManager] addThreadAndStart: [NSThread currentThread]];
                    
                    @try
                    {
                        NSArray *array = [self distantStudiesForSmartAlbum: albumName];
                        
                        @synchronized( smartAlbumDistantArraySync)
                        {
                            [smartAlbumDistantArray release];
                            smartAlbumDistantArray = [array retain];
                        }
                        
                        self.smartAlbumDistantName = albumName;
                        
                        if( [albumName isEqualToString: self.selectedAlbumName])
                            [self performSelectorOnMainThread: @selector(_refreshDatabaseDisplay) withObject: nil waitUntilDone: NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
                    }
                    @catch (NSException* e)
                    {
                        N2LogExceptionWithStackTrace(e);
                    }
                    @finally
                    {
                        [[ThreadsManager defaultManager] removeThread:[NSThread currentThread]];
                    }
                }
            }
            
            @synchronized( smartAlbumDistantArraySync)
            {
                [smartAlbumDistantSearchArray removeObject: [NSThread currentThread]];
            }
            
            [searchForComparativeStudiesLock unlock];
        }
    }
    
    [pool release];
}

- (NSArray*) subSearchForComparativeStudies: (id) studySelectedID
{
    DicomDatabase *database = [NSThread isMainThread] ? self.database : self.database.independentDatabase;
    __block NSArray *result = nil;
    N2PerformManagedObjectContextBlockAndWait(database.managedObjectContext, ^{
        result = [[self subSearchForComparativeStudiesOnContextQueue:studySelectedID database:database] retain];
    });
    return [result autorelease];
}

- (NSArray*)subSearchForComparativeStudiesOnContextQueue:(id)studySelectedID database:(DicomDatabase *)idatabase
{
    @try
    {
        NSMutableArray *mergedStudies = nil;
        
        
        DicomStudy *studySelected = nil;
        
        if( [studySelectedID isKindOfClass: [NSManagedObjectID class]])
            studySelected = [idatabase objectWithID: studySelectedID];
        else
            studySelected = studySelectedID; //DCMTKStudyQueryNode
        
        NSPredicate *samePatientPredicate = [self samePatientStudiesPredicateForStudy: studySelected];
        if( samePatientPredicate == nil)
            return nil;
        
        [NSThread currentThread].name = @"Search For Comparative Studies";
        
        if( self.comparativePatientUID && [self.comparativePatientUID compare: studySelected.patientUID options: NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] == NSOrderedSame) // There was maybe other locks in the queue... Keep only the displayed patientUID
        {
            lastRefreshComparativeStudies = [NSDate timeIntervalSinceReferenceDate];
            
            @try
            {
                // Local studies
                NSArray *localStudies = nil;
                @try
                {
                    localStudies = [idatabase objectsForEntity: idatabase.studyEntity predicate: samePatientPredicate];
                }
                @catch (NSException* e)
                {
                    NSLog( @"*** Comparative Studies exception: %@", e);
                }
                mergedStudies = [NSMutableArray arrayWithArray: localStudies];
                [mergedStudies sortUsingDescriptors: [NSArray arrayWithObject: [NSSortDescriptor sortDescriptorWithKey:@"date" ascending: NO]]];
                
                if( self.comparativePatientUID && [self.comparativePatientUID compare: studySelected.patientUID options: NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] == NSOrderedSame)
                    [self performSelectorOnMainThread: @selector(refreshComparativeStudies:) withObject: mergedStudies waitUntilDone: NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]]; // Already display the local studies, we will display the merged studies later
            }
            @catch (NSException* e)
            {
                N2LogExceptionWithStackTrace(e);
            }
            
            if( [[NSUserDefaults standardUserDefaults] boolForKey: @"searchForComparativeStudiesOnDICOMNodes"] && !self.database.isReadOnly && self.database.isLocal)
            {
                if( !searchForComparativeStudiesLock)
                    searchForComparativeStudiesLock = [NSRecursiveLock new];
                
                @synchronized( smartAlbumDistantArraySync)
                {
                    if( comparativeStudySearchArray == nil)
                        comparativeStudySearchArray = [[NSMutableArray alloc] init];
                    
                    for( NSThread *t in comparativeStudySearchArray)
                        [t setIsCancelled: YES];
                    
                    [comparativeStudySearchArray addObject: [NSThread currentThread]];
                }
                
                [searchForComparativeStudiesLock lock];
                if( self.comparativePatientUID && [self.comparativePatientUID compare: studySelected.patientUID options: NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] == NSOrderedSame && [[NSThread currentThread] isCancelled] == NO) // There was maybe other locks in the queue... Keep only the displayed patientUID
                {
                    id lastObjectInQueue = nil;
                    
                    @synchronized( smartAlbumDistantArraySync)
                    {
                        lastObjectInQueue = [comparativeStudySearchArray lastObject];
                    }
                    
                    if( [NSThread currentThread] == lastObjectInQueue)
                    {
                        [NSThread currentThread].name = [NSString stringWithFormat: NSLocalizedString( @"Search History: %@", nil), studySelected.name];
                        [[ThreadsManager defaultManager] addThreadAndStart: [NSThread currentThread]];
                        
                        @try
                        {
                            NSArray *distantStudies = nil;
                            
                            BOOL usePatientID = [[NSUserDefaults standardUserDefaults] boolForKey: @"UsePatientIDForUID"];
                            BOOL usePatientBirthDate = [[NSUserDefaults standardUserDefaults] boolForKey: @"UsePatientBirthDateForUID"];
                            BOOL usePatientName = [[NSUserDefaults standardUserDefaults] boolForKey: @"UsePatientNameForUID"];
                            
                            // Servers
                            NSArray *servers = [BrowserController comparativeServers];
                            
                            if( servers.count)
                            {
                                // Distant studies
                                distantStudies = [QueryController queryStudiesForPatient: studySelected usePatientID: usePatientID usePatientName: usePatientName usePatientBirthDate: usePatientBirthDate servers: servers showErrors: NO];
                                
                                // Merge local and distant studies
                                NSMutableArray *studyToAutoretrieve = [NSMutableArray array];
                                for( DCMTKStudyQueryNode *distantStudy in distantStudies)
                                {
                                    if( [[mergedStudies valueForKey: @"studyInstanceUID"] containsObject: [distantStudy studyInstanceUID]] == NO)
                                    {
                                        [mergedStudies addObject: distantStudy];
                                    }
                                    else if( [[NSUserDefaults standardUserDefaults] boolForKey: @"preferStudyWithMoreImages"])
                                    {
                                        BOOL inTheRetrieveQueue = NO;
                                        
                                        //Is this study in the retrieve queue? Display the local study
                                        @synchronized( comparativeRetrieveQueue)
                                        {
                                            inTheRetrieveQueue = [[comparativeRetrieveQueue valueForKey: @"studyInstanceUID"] containsObject: [distantStudy studyInstanceUID]];
                                        }
                                        
                                        if( inTheRetrieveQueue == NO)
                                        {
                                            NSUInteger index = [[mergedStudies valueForKey: @"studyInstanceUID"] indexOfObject: [distantStudy studyInstanceUID]];
                                            
                                            if( index != NSNotFound && [[[mergedStudies objectAtIndex: index] rawNoFiles] intValue] < [[distantStudy noFiles] intValue])
                                            {
                                                [mergedStudies replaceObjectAtIndex: index withObject: distantStudy];
                                                
                                                if( [[NSUserDefaults standardUserDefaults] boolForKey: @"automaticallyRetrievePartialStudies"])
                                                    [studyToAutoretrieve addObject: distantStudy];
                                            }
                                        }
                                    }
                                }
                                
                                if( studyToAutoretrieve.count)
                                {
                                    NSThread* t = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(autoretrievePACSOnDemandSmartAlbum:) object:studyToAutoretrieve] autorelease];
                                    t.name = NSLocalizedString( @"Auto-Retrieving...", nil);
                                    t.supportsCancel = YES;
                                    [[ThreadsManager defaultManager] addThreadAndStart: t];
                                }
                            }
                            
                            [mergedStudies sortUsingDescriptors: [NSArray arrayWithObject: [NSSortDescriptor sortDescriptorWithKey:@"date" ascending: NO]]];
                            
                            if( self.comparativePatientUID && [self.comparativePatientUID compare: studySelected.patientUID options: NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] == NSOrderedSame)
                            {
                                [self performSelectorOnMainThread: @selector(refreshComparativeStudiesAndCheck:) withObject: mergedStudies waitUntilDone: NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
                            }
                        }
                        @catch (NSException* e)
                        {
                            N2LogExceptionWithStackTrace(e);
                        }
                        @finally
                        {
                            [[ThreadsManager defaultManager] removeThread:[NSThread currentThread]];
                        }
                    }
                }
                
                @synchronized( smartAlbumDistantArraySync)
                {
                    [comparativeStudySearchArray removeObject: [NSThread currentThread]];
                }
                
                [searchForComparativeStudiesLock unlock];
            }
        }
        
        return mergedStudies;
    }
    @catch (NSException *e) {
        N2LogException( e);
    }
}

- (void) searchForComparativeStudies: (id) studySelectedID
{
    if( self.database == nil)
        return;
    
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    
    [self subSearchForComparativeStudies: studySelectedID];
    
    [pool release];
}

- (IBAction) refreshPACSOnDemandResults:(id) sender
{
    self.comparativePatientUID = nil;
    self.comparativeStudies = nil;
    
    @synchronized( smartAlbumDistantArraySync)
    {
        [smartAlbumDistantArray release];
        smartAlbumDistantArray = nil;
    }
    
    self.smartAlbumDistantName = nil;
    
    [previousItem release];
    previousItem = nil;
    
    [[NSNotificationCenter defaultCenter] postNotificationName: NSTableViewSelectionDidChangeNotification object:albumTable userInfo: nil];
    [[NSNotificationCenter defaultCenter] postNotificationName: NSOutlineViewSelectionDidChangeNotification object:databaseOutline userInfo: nil];
}

- (void) refreshComparativeStudiesAndCheck:(NSArray *)newStudies
{
    [self refreshComparativeStudies: newStudies];
    [self checkIfLocalStudyHasMoreOrSameNumberOfImagesOfADistantStudy: nil];
}

- (void) refreshComparativeStudies: (NSArray*) newStudies
{
    if( [NSThread isMainThread] == NO)
        N2LogStackTrace( @"***** We must be on MAIN thread");
    
    if( _database == nil)
        return;
    
    NSManagedObject *item = [databaseOutline itemAtRow: [[databaseOutline selectedRowIndexes] firstIndex]];
    DicomStudy *studySelected = [[item valueForKey: @"type"] isEqualToString: @"Study"] ? item : [item valueForKey: @"study"];
    
    if( item)
    {
        dontSelectStudyFromComparativeStudies = YES;
        
        NSMutableArray *mainContextStudies = [NSMutableArray array];
        for( id study in newStudies)
        {
            if( [study isKindOfClass: [DicomStudy class]])
            {
                id obj = [self.database objectWithID: [((NSManagedObject *) study) objectID]];
                if( obj)
                    [mainContextStudies addObject: obj];
            }
            else
                [mainContextStudies addObject: study];
        }
        
        self.comparativeStudies = mainContextStudies;
        [comparativeTable reloadData];
        
        if( studySelected.name)
            [[[comparativeTable tableColumnWithIdentifier:@"Cell"] headerCell] setStringValue: studySelected.name];
        
        NSUInteger index = [[self.comparativeStudies valueForKey: @"studyInstanceUID"] indexOfObject: [studySelected valueForKey: @"studyInstanceUID"]];
        
        dontSelectStudyFromComparativeStudies = NO;
        
        if( index != NSNotFound)
            [comparativeTable selectRowIndexes: [NSIndexSet indexSetWithIndex: index] byExtendingSelection: NO];
        else
            [comparativeTable selectRowIndexes: [NSIndexSet indexSetWithIndex: 0] byExtendingSelection: NO];
        
        [comparativeTable scrollRowToVisible: [comparativeTable selectedRow]];
    }
    else
    {
        self.comparativeStudies = nil;
        [comparativeTable reloadData];
    }
}

- (void) refreshComparativeStudiesIfNeeded:(id) timer
{
    if( timer == nil)
        lastRefreshComparativeStudies = 0;
    
    if( [NSDate timeIntervalSinceReferenceDate] - lastRefreshComparativeStudies > 3 * 60) // 3 min
    {
        NSManagedObject *item = [databaseOutline itemAtRow: [[databaseOutline selectedRowIndexes] firstIndex]];
        DicomStudy *studySelected = [[item valueForKey: @"type"] isEqualToString: @"Study"] ? item : [item valueForKey: @"study"];
        
        id object = nil;
        if( [studySelected isKindOfClass: [DicomStudy class]])
            object = [((NSManagedObject *) studySelected) objectID];
        else
            object = studySelected; // DCMTKStudyQueryNode
        
        if( object)
            [NSThread detachNewThreadSelector: @selector(searchForComparativeStudies:) toTarget:self withObject: object];
        
        [self computeTimeInterval];
    }
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"searchForSmartAlbumStudiesOnDICOMNodes"] && albumTable.selectedRow > 0)
    {
        NSArray	*albumArray = self.albumArray;
        
        if( [albumArray count] > albumTable.selectedRow)
        {
            DicomAlbum *album = [albumArray objectAtIndex: albumTable.selectedRow];
            
            if( [[album valueForKey:@"smartAlbum"] boolValue] == YES)
            {
                if( [NSDate timeIntervalSinceReferenceDate] - lastRefreshSmartAlbumDistantStudies > 3 * 60) // 3 min
                    [NSThread detachNewThreadSelector: @selector(searchForSmartAlbumDistantStudies:) toTarget:self withObject: album.name];
            }
        }
    }
    
    if( comparativeStudyWaited) // Select it ! And open it if needed...
    {
        if( [NSDate timeIntervalSinceReferenceDate] - comparativeStudyWaitedTime < 10) // Only try during 10 secs
        {
            [[DicomDatabase activeLocalDatabase] initiateImportFilesFromIncomingDirUnlessAlreadyImporting];
            
            NSFetchRequest *request = [[[NSFetchRequest alloc] init] autorelease];
            [request setEntity: [[self.database.managedObjectModel entitiesByName] objectForKey:@"Study"]];
            [request setPredicate: [NSPredicate predicateWithFormat: @"(studyInstanceUID == %@)", [comparativeStudyWaited studyInstanceUID]]];
            
            NSError *error = nil;
            NSArray *studyArray = nil;
            @try {
                studyArray = [self.database.managedObjectContext executeFetchRequest:request error:&error];
            }
            @catch (NSException *e) {
                N2LogExceptionWithStackTrace(e);
            }
            
            if( [studyArray count] > 0)
            {
                DicomStudy *study = [studyArray objectAtIndex: 0];
                NSArray *seriesArray = [self childrenArray: study];
                
                if( [seriesArray count])
                {
                    BOOL success = NO;
                    
                    if( comparativeStudyWaitedToSelect)
                    {
                        if( [self selectThisStudy: study] == YES)
                            success = YES;
                        
                        if( success)
                        {
                            [comparativeStudyWaited release];
                            comparativeStudyWaited = nil;
                            
                            if( comparativeStudyWaitedToOpen)
                                [self databaseOpenStudy: study];
                            
                            if( [[self window] firstResponder] != searchField && [[self window] firstResponder] != searchField.currentEditor)
                                [[self window] makeFirstResponder: databaseOutline];
                            
                        }
                    }
                    else
                    {
                        [comparativeStudyWaited release];
                        comparativeStudyWaited = nil;
                        
                    }
                }
            }
        }
        else
        {
            [comparativeStudyWaited release];
            comparativeStudyWaited = nil;
            
        }
    }
}

- (void)_newStudiesRefreshComparativeStudies: (NSNotification *)aNotification
{
    if( [NSThread isMainThread] == NO)
        N2LogStackTrace( @"***** We must be on MAIN thread");
    
    if( _database == nil)
        return;
    
    NSArray *newStudies = [aNotification.userInfo objectForKey: OsirixAddToDBNotificationImagesArray];
    
    for( DicomStudy *newStudy in newStudies)
    {
        if( self.comparativePatientUID && [self.comparativePatientUID compare: newStudy.patientUID options: NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] == NSOrderedSame)
        {
            NSMutableArray *copy = [NSMutableArray arrayWithArray: self.comparativeStudies];
            
            id selectedStudy = nil;
            if( [comparativeTable selectedRow] >= 0)
                selectedStudy = [copy objectAtIndex: [comparativeTable selectedRow]];
            
            BOOL found = NO;
            for( DCMTKStudyQueryNode *study in self.comparativeStudies)
            {
                if( [study.studyInstanceUID isEqualToString: newStudy.studyInstanceUID])
                {
                    found = YES;
                    if( [study isKindOfClass: [DCMTKStudyQueryNode class]])
                    {
                        NSUInteger index = [copy indexOfObject: study];
                        if( index != NSNotFound)
                            [copy replaceObjectAtIndex: index withObject: newStudy];
                    }
                }
            }
            
            if( found == NO)
            {
                [copy addObject: newStudy];
                [copy sortUsingDescriptors: [NSArray arrayWithObject: [NSSortDescriptor sortDescriptorWithKey:@"date" ascending: NO]]];
            }
            
            self.comparativeStudies = copy;
            
            [comparativeTable reloadData];
            
            if( selectedStudy)
            {
                NSUInteger index = [[copy valueForKey: @"studyInstanceUID"] indexOfObject: [selectedStudy valueForKey: @"studyInstanceUID"]];
                
                if( index != NSNotFound)
                    [comparativeTable selectRowIndexes: [NSIndexSet indexSetWithIndex: index] byExtendingSelection: NO];
            }
        }
    }
}

- (void)outlineViewSelectionDidChange:(NSNotification * _Nullable)aNotification
{
    if( [NSThread isMainThread] == NO)
        N2LogStackTrace( @"***** We must be on MAIN thread");
    
    if( loadingIsOver == NO) return;
    
    @try
    {
        [cachedFilesForDatabaseOutlineSelectionSelectedFiles release]; cachedFilesForDatabaseOutlineSelectionSelectedFiles = nil;
        [cachedFilesForDatabaseOutlineSelectionCorrespondingObjects release]; cachedFilesForDatabaseOutlineSelectionCorrespondingObjects = nil;
        [cachedFilesForDatabaseOutlineSelectionTreeObjects release]; cachedFilesForDatabaseOutlineSelectionTreeObjects = nil;
        [cachedFilesForDatabaseOutlineSelectionIndex release]; cachedFilesForDatabaseOutlineSelectionIndex = nil;
        
        NSIndexSet *index = [databaseOutline selectedRowIndexes];
        id item = [databaseOutline itemAtRow:[index firstIndex]];
        
        if( [[NSUserDefaults standardUserDefaults] boolForKey: @"displaySamePatientWithColorBackground"])
        {
            if( previousItem)
                [databaseOutline setNeedsDisplay: YES];
        }
        
        if( item)
        {
            if( [self isSurgicalProcedureItem:item])
            {
                [animationSlider setEnabled:NO];
                [animationSlider setNumberOfTickMarks:0];
                [animationSlider setMaxValue:0];
                [animationSlider setIntValue:0];

                @synchronized( previewPixThumbnails)
                {
                    [matrixLoadIconsThread cancel];
                    [matrixLoadIconsThread release];
                    matrixLoadIconsThread = nil;
                }

                [matrixViewArray release];
                matrixViewArray = [[NSArray array] retain];
                [self matrixInit:0];
                [imageView showSurgicalProcedure:item];

                [previousItem release];
                previousItem = [item retain];
                previousNoOfFiles = 0;
                ROIsAndKeyImagesButtonAvailable = NO;
                self.distantStudyMessage = @"";
                self.comparativePatientUID = nil;
                self.comparativeStudies = nil;
                [comparativeTable reloadData];
                [[[comparativeTable tableColumnWithIdentifier:@"Cell"] headerCell] setStringValue:NSLocalizedString(@"History", nil)];
                [self resetROIsAndKeysButton];
                [self splitView:splitViewVert resizeSubviewsWithOldSize:[splitViewVert bounds].size];
                return;
            }

            if( [item isDistant])
            {
                // Check to see if already in retrieving mode, if not download it
                // Retrieve comparative studies only on double-click.
            }
            else
            {
                DicomStudy *studySelected = [[item valueForKey: @"type"] isEqualToString: @"Study"] ? item : [item valueForKey: @"study"];
                
                NSDictionary *userInfo = nil;
                if( studySelected)
                {
                    userInfo = [NSDictionary dictionaryWithObject:studySelected forKey: @"Selected Study"];
                    [[NSNotificationCenter defaultCenter] postNotificationName:OsirixNewStudySelectedNotification object:self userInfo:(NSDictionary *)userInfo];
                }
            }
            
            BOOL refreshMatrix = YES;
            long nowFiles = [[item valueForKey:@"noFiles"] intValue];
            
            if( item == previousItem || ([previousItem isKindOfClass: [NSManagedObject class]] && [item isKindOfClass: [NSManagedObject class]] && [[((NSManagedObject *) previousItem) objectID] isEqual:[((NSManagedObject *) item) objectID]]))
            {
                if( nowFiles == previousNoOfFiles)
                    refreshMatrix = NO;
            }
            else
                DatabaseIsEdited = NO;
            
            previousNoOfFiles = nowFiles;
            
            if( refreshMatrix)
            {
                NSArray *files = nil;
                NSMutableArray *selectedRowColumns = [NSMutableArray array], *selectedCellsIDs = [NSMutableArray array];
                BOOL imageLevel = NO;
                
                @try {
                    [animationSlider setEnabled:NO];
                    [animationSlider setNumberOfTickMarks:0];
                    [animationSlider setMaxValue:0];
                    [animationSlider setIntValue:0];
                    
                    [matrixViewArray release];
                    
                    BOOL isSegmentationSeries = [[item valueForKey:@"type"] isEqualToString:@"Series"] &&
                        [self isDICOMSegmentationSeries:item];

                    if (isSegmentationSeries || ([[item valueForKey:@"type"] isEqualToString:@"Series"] &&
                        [[[item valueForKey:@"images"] allObjects] count] == 1 &&
                        [[[[[item valueForKey:@"images"] allObjects] objectAtIndex:0] valueForKey:@"numberOfFrames"] intValue] > 1))
                        matrixViewArray = [[NSArray arrayWithObject:item] retain];
                    else if ([item isKindOfClass:[DicomStudy class]] && [self selectedSeriesCollection])
                        matrixViewArray = [[self seriesCollectionSeriesForStudy:item onlyImages:YES] retain];
                    else
                        matrixViewArray = [[self childrenArray: item] retain];
                    
                    if( item == previousItem || ([previousItem isKindOfClass: [NSManagedObject class]] && [item isKindOfClass: [NSManagedObject class]] && [[((NSManagedObject *) previousItem) objectID] isEqual:[((NSManagedObject *) item) objectID]]))
                    {
                        for( NSButtonCell *cell in oMatrix.cells)
                        {
                            NSInteger row, column;
                            if( cell.state == NSControlStateValueOn && cell.isTransparent == NO && [oMatrix getRow: &row column: &column ofCell: cell])
                            {
                                if (cell.representedObject)
                                {
                                    [selectedCellsIDs addObject: [cell representedObject]]; // For NSMainThread situation
                                    [selectedRowColumns addObject: [NSDictionary dictionaryWithObjectsAndKeys: [NSNumber numberWithInteger: row], @"row", [NSNumber numberWithInteger: column], @"column", nil]]; //For background thread situation
                                }
                            }
                        }
                    }
                    else
                        [oMatrix selectCellWithTag: 0];
                    
                    [self matrixInit: matrixViewArray.count];
                    
                    if (isSegmentationSeries)
                    {
                        NSArray *segmentationImages = [item sortedImages];
                        files = [segmentationImages count]
                            ? [NSArray arrayWithObject:[segmentationImages objectAtIndex:0]]
                            : [NSArray array];
                        imageLevel = NO;
                    }
                    else
                    {
                        files = [self imagesArray: item preferredObject:oFirstForFirst];
                        imageLevel = [item isKindOfClass:[DicomSeries class]];
                    }
                    
                    @synchronized( previewPixThumbnails)
                    {
                        for (unsigned int i = 0; i < [files count]; i++) [previewPixThumbnails addObject:notFoundImage];
                    }
                } @catch (NSException* e) {
                    N2LogExceptionWithStackTrace(e);
                } @finally {
                }
                
                BOOL separateThread = YES;
                if( imageLevel == NO) // If series level, and less than 5 thumbnails to compute: do it on main thread: faster, and no-blinking icons...
                {
                    int thumbnailsToGenerate = 0;
                    for( DicomImage* im in files)
                    {
                        if( [im.series primitiveValueForKey:@"thumbnail"] == nil)
                            thumbnailsToGenerate++;
                    }
                    
                    if( thumbnailsToGenerate < 5)
                        separateThread = NO;
                }
                
                @synchronized( previewPixThumbnails)
                {
                    [matrixLoadIconsThread cancel];
                    [matrixLoadIconsThread release];
                    matrixLoadIconsThread = nil;
                    
                    NSDictionary* dict = [NSDictionary dictionaryWithObjectsAndKeys: _database, @"DicomDatabase", [files valueForKey:@"objectID"], @"objectIDs", [NSNumber numberWithBool: imageLevel], @"imageLevel", previewPix, @"Context", _database, @"DicomDatabase", nil];
                    if( separateThread)
                    {
                        matrixLoadIconsThread = [[NSThread alloc] initWithTarget: self selector: @selector(matrixLoadIcons:) object: dict];
                        [matrixLoadIconsThread start];
                        
                        if( item == previousItem || ([previousItem isKindOfClass: [NSManagedObject class]] && [item isKindOfClass: [NSManagedObject class]] && [[((NSManagedObject *) previousItem) objectID] isEqual:[((NSManagedObject *) item) objectID]]))
                        {
                            for( NSCell *cell in [oMatrix cells])
                            {
                                [cell setState: NSControlStateValueOff];
                                [cell setHighlighted: NO];
                            }
                            
                            for( NSDictionary *d in selectedRowColumns)
                            {
                                NSCell *cell = [oMatrix cellAtRow: [[d objectForKey: @"row"] intValue] column: [[d objectForKey: @"column"] intValue]];
                                [cell setState: NSControlStateValueOn];
                                [cell setHighlighted: YES];
                            }
                        }
                    }
                    else
                    {
                        [self matrixLoadIcons: dict];
                        if( item == previousItem || ([previousItem isKindOfClass: [NSManagedObject class]] && [item isKindOfClass: [NSManagedObject class]] && [[((NSManagedObject *) previousItem) objectID] isEqual:[((NSManagedObject *) item) objectID]]))
                        {
                            [oMatrix deselectAllCells];
                            BOOL first = YES;
                            for( NSCell *cell in [oMatrix cells])
                            {
                                if( [selectedCellsIDs containsObject: [cell representedObject]])
                                {
                                    if( first) {
                                        [oMatrix selectCell: cell];
                                        first = NO;
                                    }
                                    else {
                                        [cell setHighlighted: YES];
                                        [cell setState: NSControlStateValueOn];
                                    }
                                }
                            }
                            
                            [self matrixPressed: oMatrix];
                        }
                    }
                }
            }
            
            if( previousItem != item)
            {
                [previousItem release];
                previousItem = [item retain];
                
                // COMPARATIVE STUDIES
                id studySelected = [[item valueForKey: @"type"] isEqualToString: @"Study"] ? item : [item valueForKey: @"study"];
                
                if( [[studySelected valueForKey: @"patientUID"] compare: self.comparativePatientUID options: NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] != NSOrderedSame)
                {
                    self.comparativePatientUID = [studySelected valueForKey: @"patientUID"];
                    self.comparativeStudies = nil;
                    [comparativeTable reloadData];
                    [[[comparativeTable tableColumnWithIdentifier:@"Cell"] headerCell] setStringValue: NSLocalizedString( @"History", nil)];
                    
                    id object = nil;
                    if( [studySelected isKindOfClass: [DicomStudy class]])
                        object = [((NSManagedObject *) studySelected) objectID];
                    else
                        object = studySelected; // DCMTKStudyQueryNode
                    
                    [NSThread detachNewThreadSelector: @selector(searchForComparativeStudies:) toTarget:self withObject: object];
                }
                else
                {
                    NSUInteger index = [[self.comparativeStudies valueForKey: @"studyInstanceUID"] indexOfObject: [studySelected valueForKey: @"studyInstanceUID"]];
                    if( index != NSNotFound)
                    {
                        [comparativeTable selectRowIndexes: [NSIndexSet indexSetWithIndex: index] byExtendingSelection: NO];
                        [comparativeTable scrollRowToVisible: [comparativeTable selectedRow]];
                    }
                }
            }
            
            if( [item isDistant])
                self.distantStudyMessage = NSLocalizedString( @"Double-click on the Study line to retrieve the images", nil);
            else
                self.distantStudyMessage = @"";
            
            [self resetROIsAndKeysButton];
        }
        else
        {
            [oMatrix selectCellWithTag: 0];
            [self matrixInit: 0];
            
            [previousItem release];
            previousItem = nil;
            
            ROIsAndKeyImagesButtonAvailable = NO;
            
            self.distantStudyMessage = @"";
            self.comparativePatientUID = nil;
            self.comparativeStudies = nil;
            [comparativeTable reloadData];
            [[[comparativeTable tableColumnWithIdentifier:@"Cell"] headerCell] setStringValue: NSLocalizedString( @"History", nil)];
        }
        
        [self splitView:splitViewVert resizeSubviewsWithOldSize:[splitViewVert bounds].size];
    }
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
    }
}

- (void) selectDatabaseOutline
{
    [[self window] makeFirstResponder: databaseOutline];
}

- (void) refreshMatrix:(id) sender
{
    [previousItem release];
    previousItem = nil;	// This will force the matrix update
    
    BOOL firstResponderMatrix = NO;
    
    if( [[self window] firstResponder] == oMatrix && [[self window] firstResponder] != searchField && [[self window] firstResponder] != searchField.currentEditor)
    {
        [[self window] makeFirstResponder: databaseOutline];
        firstResponderMatrix = YES;
    }
    
    [[NSNotificationCenter defaultCenter] postNotificationName: NSOutlineViewSelectionDidChangeNotification  object:databaseOutline userInfo: nil];
    
    [imageView display];
    
    if( firstResponderMatrix && [[self window] firstResponder] != searchField && [[self window] firstResponder] != searchField.currentEditor)
        [[self window] makeFirstResponder: oMatrix];
}

- (void) mergeSeriesExecute:(NSArray*) seriesArray
{
    NSInteger result = HorosPresentInformationalAlert(NSLocalizedString(@"Merge Series", nil), NSLocalizedString(@"Are you sure you want to merge the selected series? It cannot be cancelled.\r\rWARNING! If you merge multiple patients, the Patient Name and ID will be identical.", nil), NSLocalizedString(@"OK",nil), NSLocalizedString(@"Cancel",nil), nil);
    
    if( result == HorosAlertResponseFirstButton)
    {
        NSManagedObjectContext	*context = self.database.managedObjectContext;
        
        if( [seriesArray count])
        {
            // The destination series
            NSManagedObject	*destSeries = [seriesArray objectAtIndex: 0];
            
            for( NSInteger x = 0; x < [seriesArray count] ; x++)
            {
                NSManagedObject	*series = [seriesArray objectAtIndex: x];
                
                if( [[series valueForKey:@"type"] isEqualToString: @"Series"] == NO)
                    series = [[series valueForKey:@"series"] anyObject];
                
                if( [[series valueForKey:@"type"] isEqualToString: @"Series"])
                {
                    NSManagedObject *image = [[series valueForKey: @"images"] anyObject];
                    
                    if( [[image valueForKey:@"extension"] isEqualToString:@"dcm"])
                        destSeries = series;
                }
            }
            
            if( [[destSeries valueForKey:@"type"] isEqualToString: @"Series"] == NO) destSeries = [destSeries valueForKey:@"Series"];
            
            NSLog(@"MERGING SERIES: %@", destSeries);
            DicomStudy *study = [destSeries valueForKey:@"study"];
            
            for( NSManagedObject *series in seriesArray)
            {
                if( series != destSeries)
                {
                    if( [[series valueForKey:@"type"] isEqualToString:@"Series"])
                    {
                        NSArray *images = [[series valueForKey: @"images"] allObjects];
                        
                        for( id i in images)
                            [i setValue: destSeries forKey: @"series"];
                        
                        [context deleteObject: series];
                    }
                }
            }
            
            // TODO: when merging multiframe series, we should reevaluate the instanceNumbers in order to have a well-sorted [DicomSeries sortedImages] array
            
            [destSeries setValue:[NSNumber numberWithInt:0] forKey:@"numberOfImages"];
            
            [_database save:NULL];
            
            [self outlineViewRefresh];
            
            [databaseOutline selectRowIndexes: [NSIndexSet indexSetWithIndex: [databaseOutline rowForItem: study]] byExtendingSelection: NO];
            [databaseOutline scrollRowToVisible: [databaseOutline selectedRow]];
            
            [self refreshMatrix: self];
        }
        
    }
}

- (IBAction) mergeSeries:(id) sender
{
    NSArray				*cells = [oMatrix selectedCells];
    NSMutableArray		*seriesArray = [NSMutableArray array];
    
    for( NSCell *cell in cells)
    {
        if( [cell isEnabled] == YES)
        {
            NSManagedObject	*series = [matrixViewArray objectAtIndex: [cell tag]];
            
            [seriesArray addObject: series];
        }
    }
    
    [self mergeSeriesExecute: seriesArray];
}

- (IBAction) unifyStudies:(id) sender
{
    DicomStudy *destStudy = [databaseOutline itemAtRow: [databaseOutline selectedRow]];
    if( [[destStudy valueForKey:@"type"] isEqualToString: @"Study"] == NO) destStudy = [destStudy valueForKey:@"study"];
    
    NSInteger result = HorosPresentInformationalAlert( [NSString stringWithFormat: NSLocalizedString(@"Unify Patient Identity to: %@", nil), destStudy.name], [NSString stringWithFormat: NSLocalizedString(@"Are you sure you want to unify the patient identity of the selected studies? It cannot be cancelled. You can choose to modify the database fields only, or also change the DICOM files headers with the new values.\r\rWARNING! The Patient Name and ID will be identical for all these studies to the last selected study (%@ - %@).\r\rThe original Patient Name and Patient ID will be saved in the OtherPatientNames and OtherPatientIDs DICOM fields.", nil), destStudy.name, destStudy.patientID], NSLocalizedString(@"Database & DICOM",nil), NSLocalizedString(@"Database only",nil), NSLocalizedString(@"Cancel",nil), nil);
    
    if( result == HorosAlertResponseFirstButton || result == HorosAlertResponseSecondButton)
    {
        NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
        
        if( result == HorosAlertResponseFirstButton)
        {
            // Now modify the DICOM files
            NSInteger row = [selectedRows firstIndex];
            for( NSInteger x = 0; x < [selectedRows count] ; x++)
            {
                if( x > 0)
                    row = [selectedRows indexGreaterThanIndex: row];
                
                DicomStudy *study = [databaseOutline itemAtRow: row];
                
                if( [[study valueForKey:@"type"] isEqualToString: @"Study"] == NO) study = [study valueForKey:@"study"];
                
                if( study != destStudy)
                {
                    if( [[study valueForKey:@"type"] isEqualToString: @"Study"])
                    {
                        NSInteger confirm = HorosPresentInformationalAlert(NSLocalizedString(@"Unify Patient Identity", nil), NSLocalizedString(@"Do you confirm to DEFINITIVELY change this patient identity:\r\r%@ / %@ / %@\r\rto this new identity:\r\r%@ / %@ ?", nil), NSLocalizedString(@"OK",nil), NSLocalizedString(@"Cancel",nil), nil, study.name, study.patientID, study.studyName, destStudy.name, destStudy.patientID);
                        
                        if( confirm == HorosAlertResponseFirstButton)
                        {
                            WaitRendering *wait = [[[WaitRendering alloc] init: NSLocalizedString(@"Updating files...", nil)] autorelease];
                            [wait showWindow:self];
                            
                            NSMutableArray *params = [NSMutableArray arrayWithObjects:@"dcmodify", @"--ignore-errors", nil];
                            
                            NSError *metadataError = nil;
                            NSXMLElement *metadata = [DicomFile metadataDocumentForFile:[[destStudy paths] anyObject] error:&metadataError].rootElement;
                            if (!metadata)
                            {
                                [wait close];
                                HorosPresentInformationalAlert(NSLocalizedString(@"Unify Patient Identity", nil), @"%@", NSLocalizedString(@"OK", nil), nil, nil, metadataError.localizedDescription);
                                return;
                            }
                            NSString *originalPatientName = HorosDICOMMetadataString(metadata, @"0010,0010");
                            NSString *originalBirthDate = HorosDICOMMetadataString(metadata, @"0010,0030");

                            NSString *existingOtherPatientNames = HorosDICOMMetadataString(metadata, @"0010,1001");
                            NSString *existingOtherPatientIDs = HorosDICOMMetadataString(metadata, @"0010,1000");
                            
                            if( existingOtherPatientNames == nil)
                                existingOtherPatientNames = @"";
                            
                            if( existingOtherPatientIDs == nil)
                                existingOtherPatientIDs = @"";
                            
                            if( existingOtherPatientNames.length)
                                existingOtherPatientNames = [existingOtherPatientNames stringByAppendingString: @" - "];
                            
                            if( existingOtherPatientIDs.length)
                                existingOtherPatientIDs = [existingOtherPatientIDs stringByAppendingString: @" - "];
                            
                            existingOtherPatientNames = [existingOtherPatientNames stringByAppendingString: study.name];
                            existingOtherPatientIDs = [existingOtherPatientIDs stringByAppendingString: study.patientID];
                            
                            if( originalPatientName)
                            {
                                
                                [params addObjectsFromArray: [NSArray arrayWithObjects: @"-i", [NSString stringWithFormat: @"%@=%@", @"(0010,0020)", destStudy.patientID], @"-i", [NSString stringWithFormat: @"%@=%@", @"(0010,0010)", originalPatientName], @"-i", [NSString stringWithFormat: @"%@=%@", @"(0010,0030)", originalBirthDate], nil]];
                                [params addObjectsFromArray: [NSArray arrayWithObjects: @"-i", [NSString stringWithFormat: @"%@=%@", @"(0010,1000)", existingOtherPatientIDs], @"-i", [NSString stringWithFormat: @"%@=%@", @"(0010,1001)", existingOtherPatientNames], nil]];
                                
                                
                                NSArray* tagAndValues = [NSArray arrayWithObjects:
                                                                                    [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0010,0020)"],(destStudy.patientID?destStudy.patientID:@""),nil],
                                                                                    [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0010,0010)"],(originalPatientName?originalPatientName:@""),nil],
                                                                                    [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0010,0030)"],(originalBirthDate?originalBirthDate:@""),nil],
                                                                                    [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0010,1000)"],(existingOtherPatientIDs?existingOtherPatientIDs:@""),nil],
                                                                                    [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0010,1001)"],(existingOtherPatientNames?existingOtherPatientNames:@""),nil],
                                nil];
                                
                                
                                NSMutableArray *files = [NSMutableArray arrayWithArray:[[study paths] allObjects]];
                                
                                if (files)
                                {
                                    [files removeDuplicatedStrings];
                                    
                                    [params addObjectsFromArray: files];
                                    
                                    @try
                                    {
                                        
                                        [XMLController modifyDicom:tagAndValues dicomFiles:files];
                                        
                                        for( id loopItem in files)
                                        {
                                            [[NSFileManager defaultManager] removeItemAtPath:[loopItem stringByAppendingString:@".bak"] error:NULL];
                                        }
                                    }
                                    @catch (NSException * e)
                                    {
                                        NSLog(@"**** DicomStudy setComment: %@", e);
                                    }
                                }
                                
                                [wait close];
                            }
                            else
                            {
                                [wait close];
                                
                                HorosPresentCriticalAlert( NSLocalizedString(@"Unify Patient Identity", nil), NSLocalizedString( @"Failed to change the DICOM files", nil), NSLocalizedString(@"OK",nil), nil, nil);
                            }
                        }
                        else return;
                    }
                }
            }
        }
        
        NSInteger row = [selectedRows firstIndex];
        for( NSInteger x = 0; x < [selectedRows count] ; x++)
        {
            if( x > 0)
                row = [selectedRows indexGreaterThanIndex: row];
            
            DicomStudy *study = [databaseOutline itemAtRow: row];
            if( [[study valueForKey:@"type"] isEqualToString: @"Study"] == NO) study = [study valueForKey:@"study"];
            
            if( study != destStudy)
            {
                if( [[study valueForKey:@"type"] isEqualToString: @"Study"])
                {
                    NSInteger confirm = HorosAlertResponseFirstButton;
                    
                    if( result == HorosAlertResponseSecondButton)
                        confirm = HorosPresentInformationalAlert(NSLocalizedString(@"Unify Patient Identity", nil), NSLocalizedString(@"Do you confirm to DEFINITIVELY change this patient identity:\r\r%@ / %@ / %@\r\rto this new identity:\r\r%@ / %@ ?", nil), NSLocalizedString(@"OK",nil), NSLocalizedString(@"Cancel",nil), nil, study.name, study.patientID, study.studyName, destStudy.name, destStudy.patientID);
                    
                    if( confirm == HorosAlertResponseFirstButton)
                    {
                        [study setValue: destStudy.patientID forKey: @"patientID"];
                        [study setValue: [destStudy valueForKey:@"patientUID"]  forKey: @"patientUID"];
                        [study setValue: destStudy.name  forKey: @"name"];
                        
                        NSLog( @"---- Patient Unify: %@ %@ -> %@ %@", [study valueForKey:@"accessionNumber"], study.patientID, [destStudy valueForKey:@"accessionNumber"], destStudy.patientID);
                    }
                }
            }
        }
        
        [_database save: nil];
        
        [self outlineViewRefresh];
        
        [databaseOutline selectRowIndexes: [NSIndexSet indexSetWithIndex: [databaseOutline rowForItem: destStudy]] byExtendingSelection: NO];
        [databaseOutline scrollRowToVisible: [databaseOutline selectedRow]];
        
        [self refreshMatrix: self];
        
        [self refreshPACSOnDemandResults: self];
    }
}

- (IBAction) mergeStudies:(id) sender
{
    // Is it only series??
    NSIndexSet		*selectedRows = [databaseOutline selectedRowIndexes];
    BOOL	onlySeries = YES;
    NSMutableArray	*seriesArray = [NSMutableArray array];
    
    NSInteger row = 0;
    for( NSInteger x = 0; x < [selectedRows count] ; x++)
    {
        row = ( x == 0) ? [selectedRows firstIndex] : [selectedRows indexGreaterThanIndex: row];
        NSManagedObject	*series = [databaseOutline itemAtRow: row];
        if( [[series valueForKey:@"type"] isEqualToString: @"Series"] == NO) onlySeries = NO;
        
        [seriesArray addObject: series];
    }
    
    if( onlySeries)
    {
        [self mergeSeriesExecute: seriesArray];
        return;
    }
    
    // The destination study : prefer DICOM study
    DicomStudy	*destStudy = [databaseOutline itemAtRow: [databaseOutline selectedRow]];
    if( [[destStudy valueForKey:@"type"] isEqualToString: @"Study"] == NO) destStudy = [destStudy valueForKey:@"study"];
    
    NSString *nameAndStudy = [NSString stringWithFormat: @"%@ / %@", destStudy.name, destStudy.studyName];
    
    NSInteger result = HorosPresentInformationalAlert( NSLocalizedString(@"Merge Studies", nil), [NSString stringWithFormat: NSLocalizedString(@"Are you sure you want to merge the selected studies to: \r\r%@\r\rIt cannot be cancelled.\r\rWARNING! If you merge multiple different patients, the Patient Name, ID and Study Description will be identical.\r\rYou can choose to modify the database fields only, or also change the DICOM files headers with the new values.", nil), nameAndStudy], NSLocalizedString(@"Database & DICOM",nil), NSLocalizedString(@"Database only",nil), NSLocalizedString(@"Cancel",nil), nil);
    
    if( result == HorosAlertResponseFirstButton || result == HorosAlertResponseSecondButton)
    {
        NSManagedObjectContext	*context = self.database.managedObjectContext;
        
        NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
        
        if( result == HorosAlertResponseFirstButton)
        {
            // Now modify the DICOM files
            for( NSInteger x = 0; x < [selectedRows count] ; x++)
            {
                NSUInteger rowIndex = [selectedRows firstIndex];
                for( NSInteger i = 0; i < x && rowIndex != NSNotFound; i++)
                    rowIndex = [selectedRows indexGreaterThanIndex: rowIndex];
                if( rowIndex == NSNotFound)
                    continue;
                NSInteger row = (NSInteger) rowIndex;
                
                DicomStudy *study = [databaseOutline itemAtRow: row];
                if( [[study valueForKey:@"type"] isEqualToString: @"Study"] == NO) study = [study valueForKey:@"study"];
                
                if( study != destStudy)
                {
                    if( [[study valueForKey:@"type"] isEqualToString: @"Study"])
                    {
                        NSInteger confirm = HorosPresentInformationalAlert(NSLocalizedString(@"Merge Studies", nil), NSLocalizedString(@"Do you confirm to DEFINITIVELY change this study identity to this new identity:\r\r%@ / %@ ?", nil), NSLocalizedString(@"OK",nil), NSLocalizedString(@"Cancel",nil), nil, destStudy.name, destStudy.studyName);
                        
                        if( confirm == HorosAlertResponseFirstButton)
                        {
                            NSMutableArray	*params = [NSMutableArray arrayWithObjects:@"dcmodify", @"--ignore-errors", nil];
                            
                            NSError *metadataError = nil;
                            NSXMLElement *metadata = [DicomFile metadataDocumentForFile:[[destStudy paths] anyObject] error:&metadataError].rootElement;
                            if (!metadata)
                            {
                                HorosPresentInformationalAlert(NSLocalizedString(@"Merge Studies", nil), @"%@", NSLocalizedString(@"OK", nil), nil, nil, metadataError.localizedDescription);
                                return;
                            }
                            NSString *originalPatientName = HorosDICOMMetadataString(metadata, @"0010,0010");
                            NSString *originalBirthDate = HorosDICOMMetadataString(metadata, @"0010,0030");
                            NSString *originalStudyID = HorosDICOMMetadataString(metadata, @"0020,0010");
                            NSString *originalStudyInstanceUID = HorosDICOMMetadataString(metadata, @"0020,000d");
                            NSString *originalStudyDescription = HorosDICOMMetadataString(metadata, @"0008,1030");

                            NSString *existingOtherPatientNames = HorosDICOMMetadataString(metadata, @"0010,1001");
                            NSString *existingOtherPatientIDs = HorosDICOMMetadataString(metadata, @"0010,1000");
                            
                            if( existingOtherPatientNames == nil)
                                existingOtherPatientNames = @"";
                            
                            if( existingOtherPatientIDs == nil)
                                existingOtherPatientIDs = @"";
                            
                            if( existingOtherPatientNames.length)
                                existingOtherPatientNames = [existingOtherPatientNames stringByAppendingString: @" - "];
                            
                            if( existingOtherPatientIDs.length)
                                existingOtherPatientIDs = [existingOtherPatientIDs stringByAppendingString: @" - "];
                            
                            existingOtherPatientNames = [existingOtherPatientNames stringByAppendingString: study.name];
                            existingOtherPatientIDs = [existingOtherPatientIDs stringByAppendingString: study.patientID];
                            
                            if( originalPatientName)
                            {
                                
                                NSMutableArray* tagAndValues = [NSMutableArray array];
                                
                                if( [destStudy.patientID isEqualToString: study.patientID] == NO || [destStudy.name isEqualToString: study.name] == NO)
                                {
                                    [params addObjectsFromArray: [NSArray arrayWithObjects: @"-i", [NSString stringWithFormat: @"%@=%@", @"(0010,0020)", destStudy.patientID], @"-i", [NSString stringWithFormat: @"%@=%@", @"(0010,0010)", originalPatientName], @"-i", [NSString stringWithFormat: @"%@=%@", @"(0010,0030)", originalBirthDate], nil]];
                                    [params addObjectsFromArray: [NSArray arrayWithObjects: @"-i", [NSString stringWithFormat: @"%@=%@", @"(0010,1000)", existingOtherPatientIDs], @"-i", [NSString stringWithFormat: @"%@=%@", @"(0010,1001)", existingOtherPatientNames], nil]];
                                    
                                    [tagAndValues addObjectsFromArray:[NSArray arrayWithObjects:
                                                                                                [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0010,0020)"],(destStudy.patientID?destStudy.patientID:@""),nil],
                                                                                                [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0010,0010)"],(originalPatientName?originalPatientName:@""),nil],
                                                                                                [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0010,0030)"],(originalBirthDate?originalBirthDate:@""),nil],
                                                                                                [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0010,1000)"],(existingOtherPatientIDs?existingOtherPatientIDs:@""),nil],
                                                                                                [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0010,1001)"],(existingOtherPatientNames?existingOtherPatientNames:@""),nil],
                                                                                                nil]];
                                }
                                
                                [params addObjectsFromArray: [NSArray arrayWithObjects: @"-i", [NSString stringWithFormat: @"%@=%@", @"(0020,0010)", originalStudyID], @"-i", [NSString stringWithFormat: @"%@=%@", @"(0020,000D)", originalStudyInstanceUID], @"-i", [NSString stringWithFormat: @"%@=%@", @"(0008,1030)", originalStudyDescription], nil]];
                                
                                [tagAndValues addObjectsFromArray:[NSArray arrayWithObjects:
                                                                                            [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0020,0010)"],(originalStudyID?originalStudyID:@""),nil],
                                                                                            [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0020,000D)"],(originalStudyInstanceUID?originalStudyInstanceUID:@""),nil],
                                                                                            [NSArray  arrayWithObjects:[DCMAttributeTag tagWithTagString:@"(0008,1030)"],(originalStudyDescription?originalStudyDescription:@""),nil],
                                                                                            nil]];
                                
                                NSMutableArray *files = [NSMutableArray arrayWithArray: [[study paths] allObjects]];
                                
                                if( files)
                                {
                                    [files removeDuplicatedStrings];
                                    
                                    [params addObjectsFromArray: files];
                                    
                                    @try
                                    {
                                        
                                        [XMLController modifyDicom:tagAndValues dicomFiles:files];
                                        
                                        for( id loopItem in files)
                                        {
                                            [[NSFileManager defaultManager] removeItemAtPath: [loopItem stringByAppendingString:@".bak"] error:NULL];
                                        }
                                    }
                                    @catch (NSException * e)
                                    {
                                        NSLog(@"**** DicomStudy setComment: %@", e);
                                    }
                                }
                            }
                            else
                                HorosPresentCriticalAlert( NSLocalizedString(@"Unify Study Identity", nil), NSLocalizedString( @"Failed to change the DICOM files", nil), NSLocalizedString(@"OK",nil), nil, nil);
                        }
                        else return;
                    }
                }
            }
        }
        
        NSLog(@"MERGING STUDIES: %@", destStudy);
        
        NSInteger row = 0;
        for( NSInteger x = 0; x < [selectedRows count] ; x++)
        {
            row = ( x == 0) ? [selectedRows firstIndex] : [selectedRows indexGreaterThanIndex: row];
            
            NSManagedObject	*study = [databaseOutline itemAtRow: row];
            if( [[study valueForKey:@"type"] isEqualToString: @"Study"] == NO) study = [study valueForKey:@"study"];
            
            if( study != destStudy)
            {
                if( [[study valueForKey:@"type"] isEqualToString: @"Study"])
                {
                    NSArray *series = [[study valueForKey: @"series"] allObjects];
                    
                    for( id s in series)
                        [s setValue: destStudy forKey: @"study"];
                    
                    [context deleteObject: study];
                }
            }
        }
        
        [destStudy setValue:[NSNumber numberWithInt:0] forKey:@"numberOfImages"];
        
        [_database save:NULL];
        
        [self outlineViewRefresh];
        
        [databaseOutline selectRowIndexes: [NSIndexSet indexSetWithIndex: [databaseOutline rowForItem: destStudy]] byExtendingSelection: NO];
        [databaseOutline scrollRowToVisible: [databaseOutline selectedRow]];
        
        [self refreshMatrix: self];
    }
}

- (void) proceedDeleteObjects: (NSArray*) objectsToDelete tree:(NSSet*)treeObjs
{
    if( [NSThread isMainThread] == NO)
        N2LogStackTrace( @"************ This is a MAIN thread only function");
    
    DicomDatabase* database = [_database retain];
    BOOL refreshComparative = NO;
    
    NSMutableSet *seriesSet = [NSMutableSet set], *studiesSet = [NSMutableSet set];
    
    
    @try
    {
        NSManagedObject	*study = nil, *series = nil;
        
        NSLog(@"objects to delete : %d", (int) [objectsToDelete count]);
        
        for( NSManagedObject *obj in objectsToDelete)
        {
            @autoreleasepool
            {
                // ********* SERIES
                if( [obj valueForKey:@"series"] != series)
                {
                    series = [obj valueForKey:@"series"];
                    
                    if([seriesSet containsObject: series] == NO)
                    {
                        if( series)
                            [seriesSet addObject: series];
                        
                    }
                    
                    // ********* STUDY
                    if( [series valueForKey:@"study"] != study)
                    {
                        study = [series valueForKey:@"study"];
                        
                        if([studiesSet containsObject: study] == NO)
                        {
                            if( study)
                                [studiesSet addObject: study];
                            
                        }
                    }
                }
            }
        }
        
        for ( NSManagedObject *obj in objectsToDelete)
            [database.managedObjectContext deleteObject:obj];
        
    }
    @catch ( NSException *e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    for (NSManagedObject* o in treeObjs)
        if ([o isKindOfClass:[DicomSeries class]])
            [studiesSet addObject:[o valueForKey: @"study"]];
        else if ([o isKindOfClass:[DicomStudy class]])
            [studiesSet addObject:o];
    
    @try
    {
        // Remove series without images !
        for (DicomSeries* series in seriesSet)
        {
            @autoreleasepool
            {
                @try
                {
                    if ([series isDeleted] == NO)
                    {
                        if ([series.images count] == 0)
                        {
                            [database.managedObjectContext deleteObject:series];
                        }
                        else
                        {
                            series.numberOfImages = [NSNumber numberWithInt:0];
                            series.thumbnail = nil;
                        }
                    }
                }
                @catch (NSException* e)
                {
                    N2LogExceptionWithStackTrace(e/*, @"context deleteObject: series"*/);
                }
            }
        }
        
        // Remove studies without series !
        for( DicomStudy *study in studiesSet)
        {
            @autoreleasepool
            {
                @try
                {
                    if( self.comparativePatientUID && [self.comparativePatientUID compare: study.patientUID options: NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] == NSOrderedSame)
                        refreshComparative = YES;
                    
                    if( [study isDeleted] == NO)
                    {
                        if( [study.imageSeries count] == 0)
                        {
                            NSLog( @"Delete Study: %@ - %@", study.patientID, study.studyInstanceUID);
                            
                            [database.managedObjectContext deleteObject:study];
                        }
                        else
                        {
                            [study setValue:[NSNumber numberWithInt:0]  forKey:@"numberOfImages"];
                            [study setValue:[study valueForKey: @"modalities"] forKey:@"modality"];
                        }
                    }
                }
                @catch( NSException *e)
                {
                    N2LogExceptionWithStackTrace(e/*, @"context deleteObject: study"*/);
                }
            }
        }
        
        [previousItem release];
        previousItem = nil;
    }
    @catch( NSException *ne)
    {
        N2LogExceptionWithStackTrace(ne);
    }
    
    for( DicomStudy *study in studiesSet)
        [study noFiles];
    [database save];
    [self invalidateSamePatientStudyGroupCache];
    [database release];
    
    [self outlineViewRefresh];
    [self refreshAlbums];
    
    if( refreshComparative)
    {
        NSManagedObject *item = [databaseOutline itemAtRow: [[databaseOutline selectedRowIndexes] firstIndex]];
        DicomStudy *studySelected = [[item valueForKey: @"type"] isEqualToString: @"Study"] ? item : [item valueForKey: @"study"];
        
        id object = nil;
        if( [studySelected isKindOfClass: [DicomStudy class]])
            object = [((NSManagedObject *) studySelected) objectID];
        else
            object = studySelected;
        
        [NSThread detachNewThreadSelector: @selector(searchForComparativeStudies:) toTarget:self withObject: object];
    }
}

- (void) proceedDeleteObjects:(NSArray*)objectsToDelete
{
    [self proceedDeleteObjects:objectsToDelete tree:nil];
}

- (BOOL)path:(NSString *)path isInsideDatabaseManagedDirectory:(NSString *)directory
{
    if (path.length == 0 || directory.length == 0)
        return NO;

    NSString *resolvedPath = [[path stringByResolvingSymlinksAndAliases] stringByStandardizingPath];
    NSString *resolvedDirectory = [[directory stringByResolvingSymlinksAndAliases] stringByStandardizingPath];
    NSString *directoryPrefix = [resolvedDirectory hasSuffix:@"/"] ? resolvedDirectory : [resolvedDirectory stringByAppendingString:@"/"];

    return [resolvedPath isEqualToString:resolvedDirectory] || [resolvedPath hasPrefix:directoryPrefix];
}

- (BOOL)isDatabaseManagedROISidecarPath:(NSString *)path
{
    return [self path:path isInsideDatabaseManagedDirectory:self.database.roisDirPath];
}

- (void) delObjects:(NSMutableArray*) objectsToDelete tree:(NSMutableSet*)treeObjs
{
    int result;
    // Are some images locked?
    NSArray	*lockedImages = [objectsToDelete filteredArrayUsingPredicate: [NSPredicate predicateWithFormat:@"series.study.lockedStudy == YES"]];
    
    if( [lockedImages count] == [objectsToDelete count] && [lockedImages count] > 0)
    {
        HorosPresentAlert( NSLocalizedString(@"Locked Studies", nil),  NSLocalizedString(@"These images are stored in locked studies. First, unlock these studies to delete them.", nil), nil, nil, nil);
    }
    else
    {
        BOOL cancelled = NO;
        
        if( [lockedImages count])
        {
            [objectsToDelete removeObjectsInArray: lockedImages];
            
            HorosPresentInformationalAlert(NSLocalizedString(@"Locked Studies", nil), NSLocalizedString(@"Some images are stored in locked studies. Only unlocked images will be deleted.", nil), NSLocalizedString(@"OK",nil), nil, nil);
        }
        
        // Are some images in albums?
        if( albumTable.selectedRow == 0)
        {
            @try
            {
                NSArray	*albumedImages = [objectsToDelete filteredArrayUsingPredicate: [NSPredicate predicateWithFormat:@"series.study.albums.@count > 0"]];
                
                if( [albumedImages count])
                {
                    result = HorosPresentInformationalAlert(NSLocalizedString(@"Images in Albums", nil), NSLocalizedString(@"Some or all of these images are stored in albums. Do you really want to delete these images, stored in albums?\r\rDelete all images or only those not stored in an album?", nil), NSLocalizedString(@"All",nil), NSLocalizedString(@"Cancel",nil), NSLocalizedString(@"Only if not stored in an album",nil));
                    
                    if( result == HorosAlertResponseThirdButton)
                    {
                        [objectsToDelete removeObjectsInArray: albumedImages];
                    }
                    
                    if( result == HorosAlertResponseSecondButton)
                        cancelled = YES;
                }
            }
            
            @catch (NSException *e)
            {
                NSLog(@"series.study.albums.@count exception: %@", e);
                [e printStackTrace];
            }
        }
        
        if( cancelled == NO)
        {
            NSLog( @"locked images: %d", (int) [lockedImages count]);
            
            // Try to find images that aren't stored in the local database
            
            NSMutableArray	*nonLocalImagesPath = [NSMutableArray array];
            NSMutableArray *databaseManagedSidecarPathsToDelete = [NSMutableArray array];
            
            WaitRendering *wait = [[WaitRendering alloc] init: NSLocalizedString(@"Deleting...", nil)];
            [wait showWindow:self];
            
            for (DicomImage *image in objectsToDelete)
            {
                if ([[image valueForKey:@"inDatabaseFolder"] boolValue])
                    continue;

                NSString *path = [image valueForKey:@"completePath"];
                if ([self isDatabaseManagedROISidecarPath:path])
                    [databaseManagedSidecarPathsToDelete addObject:path];
                else if (path.length)
                    [nonLocalImagesPath addObject:path];
            }
            
            if( [nonLocalImagesPath  count] > 0)
            {
                [wait.window orderOut: self];
                
                NSLog(@"non-local images : %d", (int) [nonLocalImagesPath count]);
                
                result = HorosPresentInformationalAlert(NSLocalizedString(@"Delete/Remove images", nil), NSLocalizedString(@"Some of the selected images are not stored in the Database folder. Do you want to only remove the links of these images from the database or also delete the original files?", nil), NSLocalizedString(@"Remove the links",nil),  NSLocalizedString(@"Cancel",nil), NSLocalizedString(@"Delete the files",nil));
                
                [wait.window makeKeyAndOrderFront: self];
            }
            else result = HorosAlertResponseFirstButton;
            
            @try
            {
                if( result == HorosAlertResponseSecondButton)
                {
                    NSLog( @"Cancel");
                }
                else
                {
                    if( result == HorosAlertResponseFirstButton || result == HorosAlertResponseThirdButton)
                    {
                        for (NSString *path in databaseManagedSidecarPathsToDelete)
                            [self addFileToDeleteQueue:path];

                        [self proceedDeleteObjects:objectsToDelete tree:treeObjs];
                    }
                    
                    if( result == HorosAlertResponseThirdButton)
                    {
                        for( NSString *path in nonLocalImagesPath)
                        {
                            [[NSFileManager defaultManager] removeItemAtPath: path error:NULL];
                            
                            if( [[path pathExtension] isEqualToString:@"hdr"])		// ANALYZE -> DELETE IMG
                            {
                                [[NSFileManager defaultManager] removeItemAtPath:[[path stringByDeletingPathExtension] stringByAppendingPathExtension:@"img"] error:NULL];
                            }
                            
                            NSString *currentDirectory = [[path stringByDeletingLastPathComponent] stringByAppendingString:@"/"];
                            NSArray *dirContent = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:currentDirectory error:NULL];
                            
                            //Is this directory empty?? If yes, delete it!
                            
                            if( [dirContent count] == 0) [[NSFileManager defaultManager] removeItemAtPath:currentDirectory error:NULL];
                            if( [dirContent count] == 1)
                            {
                                if( [[[dirContent objectAtIndex: 0] uppercaseString] hasSuffix:@".DS_STORE"]) [[NSFileManager defaultManager] removeItemAtPath:currentDirectory error:NULL];
                            }
                        }
                    }
                }
            }
            @catch (NSException * e) { NSLog( @"***** exception in %s: %@", __PRETTY_FUNCTION__, e); }
            [wait close];
            [wait autorelease];
            wait = nil;
        }
    }
    
    [self refreshMatrix: self];
    
    [[QueryController currentQueryController] executeRefresh: self];
    [[QueryController currentAutoQueryController] executeRefresh: self];
}

- (void) delObjects:(NSMutableArray*) objectsToDelete {
    [self delObjects:objectsToDelete tree:nil];
}

- (IBAction)delItem: (id)sender
{
    if (self.database.isReadOnly)
        return;
    
    NSInteger				result;
    NSManagedObjectContext	*context = self.database.managedObjectContext;
    BOOL					matrixThumbnails = YES;
    
    
    
    if( sender == nil)
    {
        matrixThumbnails = NO;
    }
    else
    {
        if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
            matrixThumbnails = YES;
        
        if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [databaseOutline menu]) || [[self window] firstResponder] == databaseOutline || [[self window] firstResponder] == comparativeTable)
            matrixThumbnails = NO;
    }

    DicomAlbum *seriesCollection = [self selectedSeriesCollection];
    if (seriesCollection && matrixThumbnails == NO && [_database isLocal])
    {
        NSMutableOrderedSet *seriesToRemove = [NSMutableOrderedSet orderedSet];
        NSIndexSet *rows = databaseOutline.selectedRowIndexes;
        for (NSUInteger row = rows.firstIndex; row != NSNotFound; row = [rows indexGreaterThanIndex:row])
        {
            id item = [databaseOutline itemAtRow:row];
            if ([item isKindOfClass:[DicomStudy class]])
                [seriesToRemove addObjectsFromArray:[self seriesCollectionSeriesForStudy:item onlyImages:NO]];
            else if ([item isKindOfClass:[DicomSeries class]])
                [seriesToRemove addObject:item];
            else if ([item isKindOfClass:[DicomImage class]])
                [seriesToRemove addObject:[item series]];
        }
        for (DicomSeries *series in seriesToRemove)
            [seriesCollection removeSeriesFromCollection:series];
        if (seriesToRemove.count)
        {
            [_database save];
            [self refreshAlbums];
            previousNoOfFiles = -1;
            [self outlineViewRefresh];
        }
        return;
    }
    
    if( matrixThumbnails == NO && [databaseOutline selectedRow] == -1)
        return;

    if( [databaseOutline selectedRow] >= 0)
    {
        for( NSUInteger row = databaseOutline.selectedRowIndexes.firstIndex; row != NSNotFound; row = [databaseOutline.selectedRowIndexes indexGreaterThanIndex:row])
        {
            if( [self isSurgicalProcedureItem:[databaseOutline itemAtRow:row]])
            {
                NSBeep();
                return;
            }
        }
    }

    if( matrixThumbnails == NO && [self seriesDescriptionSearchIsActive])
    {
        NSMutableIndexSet *selectedSeriesRows = [NSMutableIndexSet indexSet];
        NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
        for( NSUInteger row = [selectedRows firstIndex]; row != NSNotFound; row = [selectedRows indexGreaterThanIndex:row])
        {
            id item = [databaseOutline itemAtRow:row];
            if( [item isDistant] == NO && [[item valueForKey:@"type"] isEqualToString:@"Series"])
                [selectedSeriesRows addIndex:row];
        }

        if( [selectedSeriesRows count] == 0)
        {
            NSBeep();
            return;
        }

        [databaseOutline selectRowIndexes:selectedSeriesRows byExtendingSelection:NO];
    }
    
    NSString *level = nil;
    
    if( matrixThumbnails)
        level = NSLocalizedString( @"Selected Thumbnails", nil);
    else if( [self seriesDescriptionSearchIsActive])
        level = NSLocalizedString(@"Selected Series", nil);
    else
        level = NSLocalizedString( @"Selected Lines", nil);
    
    if( matrixThumbnails == NO)
    {
        BOOL onlyDistantStudy = YES;
        
        if( [[databaseOutline selectedRowIndexes] count] > 0)
        {
            NSUInteger idx = databaseOutline.selectedRowIndexes.firstIndex;
            
            while (idx != NSNotFound)
            {
                id object = [databaseOutline itemAtRow: idx];
                
                if( [object isDistant] == NO)
                {
                    onlyDistantStudy = NO;
                    break;
                }
                
                idx = [databaseOutline.selectedRowIndexes indexGreaterThanIndex: idx];
            }
        }
        
        if( onlyDistantStudy)
        {
            HorosPresentInformationalAlert(NSLocalizedString(@"Delete images", nil), NSLocalizedString(@"These studies are not stored locally, you cannot delete them", nil), NSLocalizedString(@"OK",nil), nil, nil);
            return;
        }
    }
    
    NSArray *albumArray = self.albumArray;
    
    if( albumTable.selectedRow > 0 && matrixThumbnails == NO)
    {
        NSManagedObject	*album = [albumArray objectAtIndex: albumTable.selectedRow];
        
        if( [[album valueForKey:@"smartAlbum"] boolValue] == NO)
            result = HorosPresentInformationalAlert(NSLocalizedString(@"Delete/Remove images", nil), NSLocalizedString(@"Do you want to only remove the selected images from the current album or delete them from the database? (%@)", nil), NSLocalizedString(@"Delete",nil), NSLocalizedString(@"Cancel",nil), NSLocalizedString(@"Remove from current album",nil), level);
        else
        {
            result = HorosRunDeleteImagesConfirmationAlert(level);
        }
    }
    else
    {
        result = HorosRunDeleteImagesConfirmationAlert(level);
    }
    
    [context retain];
    
    if( result == HorosAlertResponseThirdButton)	// REMOVE FROM CURRENT ALBUMS, BUT DONT DELETE IT FROM THE DATABASE
    {
        NSIndexSet* selectedRows = [databaseOutline selectedRowIndexes];
        if (selectedRows.count)
        {
            NSMutableArray* studiesToRemove = [NSMutableArray array];
            DicomAlbum* album = [albumArray objectAtIndex:albumTable.selectedRow];
            
            NSInteger row = [selectedRows firstIndex];
            for (NSInteger x = 0; x < selectedRows.count; ++x) {
                if (x > 0)
                    row = [selectedRows indexGreaterThanIndex:row];
                DicomStudy* study = [databaseOutline itemAtRow: row];
                
                if ([study isKindOfClass:[DicomStudy class]])
                    if ([album.studies containsObject:study] && ![studiesToRemove containsObject:study])
                        [studiesToRemove addObject:study];
            }
            
            NSMutableSet* albumStudies = [album mutableSetValueForKey: @"studies"];
            for (DicomStudy* study in studiesToRemove) {
                [albumStudies removeObject:study];
                [study archiveAnnotationsAsDICOMSR];
            }
            
            if (![_database isLocal]) // notify the remote database about the removal of the selected studies from the current album
                [(RemoteDicomDatabase*)_database removeStudies:studiesToRemove fromAlbum:album];
            
            [databaseOutline selectRowIndexes:[NSIndexSet indexSetWithIndex:[selectedRows firstIndex]] byExtendingSelection:NO];
        }
        
        WaitRendering *wait = [[WaitRendering alloc] init: NSLocalizedString(@"Updating database...", nil)];
        [wait showWindow:self];
        
        @try
        {
            [_database save:NULL];
            
            [self outlineViewRefresh];
            [self refreshAlbums];
        }
        @catch( NSException *ne)
        {
            N2LogExceptionWithStackTrace(ne);
        }
        
        [wait close];
        [wait autorelease];
        
        [self refreshMatrix: self];
        
        [[QueryController currentQueryController] executeRefresh: self];
        [[QueryController currentAutoQueryController] executeRefresh: self];
    }
    else if (![_database isLocal])
    {
        [context release];
        
        HorosPresentAlert( NSLocalizedString(@"Distant Database", nil),  NSLocalizedString(@"You cannot modify a Distant Database.", nil), nil, nil, nil);
        return;
    }
    
    if( result == HorosAlertResponseFirstButton)	// REMOVE AND DELETE IT FROM THE DATABASE
    {
        NSMutableArray *objectsToDelete = [NSMutableArray array];
        NSMutableSet *objectsToDeleteTree = [NSMutableSet set];
        
        if( matrixThumbnails)
            [self filesForDatabaseMatrixSelection: objectsToDelete onlyImages: NO];
        else
            [self filesForDatabaseOutlineSelection: objectsToDelete treeObjects:objectsToDeleteTree onlyImages: NO];
        
        if( [databaseOutline selectedRow] >= 0)
        {
            NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
            
            [self delObjects:objectsToDelete tree:objectsToDeleteTree];
            
            [databaseOutline selectRowIndexes: [NSIndexSet indexSetWithIndex: [selectedRows firstIndex]] byExtendingSelection:NO];
        }
    }
    
    [context release];
}

- (void)buildColumnsMenu
{
    [columnsMenu release];
    columnsMenu = [[NSMenu alloc] initWithTitle:@""];
    [columnsMenu setDelegate:self];
    
    NSMutableArray* cols = [NSMutableArray array];
    for (NSTableColumn* col in [databaseOutline tableColumns])
        [cols addObject:[NSArray arrayWithObjects: col, [[col headerCell] stringValue], nil]];
    [cols sortUsingComparator: ^NSComparisonResult(id obj1, id obj2) {
        return [[obj1 objectAtIndex:1] compare:[obj2 objectAtIndex:1]];
    }];
    
    for (NSArray* a in cols)
    {
        NSTableColumn* col = [a objectAtIndex:0];
        NSMenuItem* item = [columnsMenu addItemWithTitle:[[col headerCell] stringValue] action:@selector(columnsMenuAction:) keyEquivalent:@""];
        [item setRepresentedObject:[col identifier]];
    }
    
    [[databaseOutline headerView] setMenu:columnsMenu];
}

-(void)columnsMenuWillOpen {
    NSArray* cols = [databaseOutline tableColumns];
    NSArray* columnIdentifiers = [cols valueForKey:@"identifier"];
    for (NSMenuItem* mi in [columnsMenu itemArray]) {
        id ro = [mi representedObject];
        
        if ([ro isEqualToString:@"name"])
        {
            if ([[NSUserDefaults standardUserDefaults] boolForKey:@"HIDEPATIENTNAME"])
                [mi setState: NSControlStateValueOff];
            else [mi setState: NSControlStateValueOn];
        }
        else
        {
            NSInteger index = [columnIdentifiers indexOfObject:ro];
            if (index != NSNotFound && ![[cols objectAtIndex:index] isHidden])
                [mi setState: NSControlStateValueOn];
            else [mi setState: NSControlStateValueOff];
        }
    }
}

- (void) columnsMenuAction: (id)sender
{
    [sender setState: ![sender state]];
    
    if( [[sender representedObject] isEqualToString:@"name"]) [[NSUserDefaults standardUserDefaults] setBool:![sender state] forKey:@"HIDEPATIENTNAME"];
    else
    {
        NSArray				*titleArray = [[columnsMenu itemArray] valueForKey:@"title"];
        NSMutableDictionary	*dict = [NSMutableDictionary dictionaryWithCapacity: 0];
        
        for( int i = 0; i < [titleArray count]; i++)
        {
            NSString*	key = [titleArray objectAtIndex: i];
            
            if( [key length] > 0)
                [dict setValue: [NSNumber numberWithInt: [[[columnsMenu itemArray] objectAtIndex: i] state]] forKey: key];
        }
        
        [[NSUserDefaults standardUserDefaults] setObject:dict forKey:@"COLUMNSDATABASE"];
        
        [self refreshColumns];
    }

    [self saveDatabaseOutlineViewState];
}

- (void)refreshColumns
{
    NSDictionary	*columnsDatabase	= [[NSUserDefaults standardUserDefaults] objectForKey: @"COLUMNSDATABASE"];
    NSEnumerator	*enumerator			= [columnsDatabase keyEnumerator];
    NSString		*key;
    
    @try
    {
        while( key = [enumerator nextObject])
        {
            NSInteger index = [[[[databaseOutline tableColumns] valueForKey:@"headerCell"] valueForKey:@"title"] indexOfObject: key];
            
            if( index != NSNotFound)
            {
                NSString	*identifier = [[[databaseOutline tableColumns] objectAtIndex: index] identifier];
                
                if( [databaseOutline isColumnWithIdentifierVisible: identifier] != [[columnsDatabase valueForKey: key] intValue])
                {
                    if( [[columnsDatabase valueForKey: key] intValue] == NO && [databaseOutline columnWithIdentifier: identifier] == [databaseOutline selectedColumn])
                        [databaseOutline selectColumnIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
                    
                    [databaseOutline setColumnWithIdentifier:identifier visible: [[columnsDatabase valueForKey: key] intValue]];
                    
                    if( [[columnsDatabase valueForKey: key] intValue] == NSControlStateValueOn)
                    {
                        [databaseOutline scrollColumnToVisible: [databaseOutline columnWithIdentifier: identifier]];
                    }
                }
            }
        }
        
        [self buildColumnsMenu];
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
    }
}

- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item
{
    if (_database == nil) return nil;
    
    id returnVal = nil;
    
    
    @try
    {
        if( item == nil)
        {
            returnVal = [outlineViewArray objectAtIndex: index];
        }
        else
        {
            if( [item isKindOfClass: [DCMTKStudyQueryNode class]])
                returnVal = [[item children]  objectAtIndex: index];
            else
                returnVal = [[self outlineChildrenArray:item] objectAtIndex:index];
        }
    }
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    
    return returnVal;
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item
{
    BOOL returnVal = NO;

    if( [self isSurgicalProcedureItem:item])
        return NO;
    
    
    if( [item isDistant])
    {
        if( [item isKindOfClass: [DCMTKStudyQueryNode class]])
            return YES;
        else
            return NO;
    }
    
    if ([[item valueForKey:@"type"] isEqualToString:@"Series"])
        returnVal = NO;
    else returnVal = YES;
    
    
    return returnVal;
}

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item
{
    if( _database == nil) return 0;

    if( [self isSurgicalProcedureItem:item])
        return 0;
    
    int returnVal = 0;
    
    
    if (!item)
    {
        returnVal = [outlineViewArray count];
    }
    else
    {
        if( [item isDistant])
        {
            @try
            {
                if( [item isKindOfClass: [DCMTKStudyQueryNode class]])
                {
                    NSArray *children = [item children];
                    
                    if( children.count > 0 && [[children lastObject] isKindOfClass: [DCMTKStudyQueryNode class]] == NO && [[children lastObject] isKindOfClass: [DCMTKSeriesQueryNode class]] == NO)
                        [item purgeChildren];
                    
                    if (![item children])
                    {
                        [item queryWithValues:nil];
                        
                        if( [item children] == nil) // It failed... put an empty children...
                            [item setChildren: [NSMutableArray array]];
                    }
                }
                return  (item == nil) ? 0 : [[item children] count];
            }
            @catch (NSException * e)
            {
                N2LogExceptionWithStackTrace(e);
            }
            
            return 0;
        }
        else
            if ([[item valueForKey:@"type"] isEqualToString:@"Image"]) returnVal = 0;
            else if ([[item valueForKey:@"type"] isEqualToString:@"Series"]) returnVal = [[item valueForKey:@"noFiles"] intValue];
            else if ([[item valueForKey:@"type"] isEqualToString:@"Study"]) returnVal = [[self outlineChildrenArray:item] count];
    }
    
    
    return returnVal;
}

- (void)resetDatabaseOutlineDerivedCache
{
    _databaseOutlineCacheGeneration++;
    _databaseOutlineCacheRevision++;
    [_databaseOutlineCacheQueue cancelAllOperations];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadPendingDatabaseOutlineValues) object:nil];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(retryDatabaseOutlineValues) object:nil];
    if (_databaseOutlineCacheContext)
        [[NSNotificationCenter defaultCenter] removeObserver:self name:NSManagedObjectContextDidSaveNotification object:_databaseOutlineCacheContext];
    [_databaseOutlineCacheDatabase release];
    _databaseOutlineCacheDatabase = [_database retain];
    [_databaseOutlineCacheContext release];
    _databaseOutlineCacheContext = [_database.managedObjectContext retain];
    if (_databaseOutlineCacheContext)
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(databaseOutlineContextDidSave:) name:NSManagedObjectContextDidSaveNotification object:_databaseOutlineCacheContext];
    if (!_databaseOutlineDerivedCache)
    {
        _databaseOutlineDerivedCache = [[NSCache alloc] init];
        _databaseOutlineDerivedCache.countLimit = 2048;
        _databaseOutlinePendingIDs = [[NSMutableSet alloc] init];
        _databaseOutlineInFlightIDs = [[NSMutableSet alloc] init];
        _databaseOutlineCacheQueue = [[NSOperationQueue alloc] init];
        _databaseOutlineCacheQueue.maxConcurrentOperationCount = 1;
        _databaseOutlineCacheQueue.qualityOfService = NSQualityOfServiceUtility;
    }
    [_databaseOutlineDerivedCache removeAllObjects];
    [_databaseOutlinePendingIDs removeAllObjects];
    [_databaseOutlineInFlightIDs removeAllObjects];
    _databaseOutlineCacheLoading = NO;
    _databaseOutlineCacheModification = _database.timeOfLastModification;
}

- (void)invalidateDatabaseOutlineDerivedValues
{
    _databaseOutlineCacheRevision++;
    _databaseOutlineCacheModification = _database.timeOfLastModification;
}

- (void)databaseOutlineContextDidSave:(NSNotification *)notification
{
    if (![NSThread isMainThread])
    {
        [self performSelectorOnMainThread:@selector(databaseOutlineContextDidSave:) withObject:notification waitUntilDone:NO];
        return;
    }
    if (notification.object != _database.managedObjectContext) return;
    [self invalidateDatabaseOutlineDerivedValues];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(databaseOutlineNeedsPresentationUpdate:) object:databaseOutline];
    [self performSelector:@selector(databaseOutlineNeedsPresentationUpdate:) withObject:databaseOutline afterDelay:0 inModes:@[NSRunLoopCommonModes]];
}

- (NSDictionary *)cachedDatabaseOutlineStudyValues:(id)item
{
    DicomStudy *study = [item isKindOfClass:DicomSeries.class] ? [item study] : item;
    if (![study isKindOfClass:DicomStudy.class] || study.isDeleted || study.objectID.isTemporaryID) return nil;
    if (_databaseOutlineCacheDatabase != _database || _databaseOutlineCacheContext != _database.managedObjectContext)
        [self resetDatabaseOutlineDerivedCache];
    if (_databaseOutlineCacheModification != _database.timeOfLastModification)
        [self invalidateDatabaseOutlineDerivedValues];
    NSManagedObjectID *objectID = study.objectID;
    NSDictionary *snapshot = [_databaseOutlineDerivedCache objectForKey:objectID];
    NSTimeInterval retryAfter = [snapshot[@"retryAfter"] doubleValue];
    BOOL retryDue = retryAfter > 0 && retryAfter <= NSDate.timeIntervalSinceReferenceDate;
    if ((!snapshot || [snapshot[@"revision"] unsignedIntegerValue] != _databaseOutlineCacheRevision || retryDue) &&
        ![_databaseOutlineInFlightIDs containsObject:objectID] && ![_databaseOutlinePendingIDs containsObject:objectID])
    {
        [_databaseOutlinePendingIDs addObject:objectID];
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadPendingDatabaseOutlineValues) object:nil];
        [self performSelector:@selector(loadPendingDatabaseOutlineValues) withObject:nil afterDelay:0 inModes:@[NSRunLoopCommonModes]];
    }
    return snapshot;
}

- (void)loadPendingDatabaseOutlineValues
{
    if (_databaseOutlineCacheLoading || !_databaseOutlinePendingIDs.count || !_database) return;
    NSArray *studyIDs = [_databaseOutlinePendingIDs allObjects];
    if (studyIDs.count > 32) studyIDs = [studyIDs subarrayWithRange:NSMakeRange(0, 32)];
    for (NSManagedObjectID *objectID in studyIDs)
    {
        [_databaseOutlinePendingIDs removeObject:objectID];
        [_databaseOutlineInFlightIDs addObject:objectID];
    }
    DicomDatabase *database = _database;
    NSManagedObjectContext *displayContext = _database.managedObjectContext;
    NSUInteger generation = _databaseOutlineCacheGeneration, revision = _databaseOutlineCacheRevision;
    _databaseOutlineCacheLoading = YES;
    [_databaseOutlineCacheQueue addOperationWithBlock:^{
        @autoreleasepool {
            NSDictionary *snapshots = nil;
            @try { snapshots = HorosDatabaseOutlineSnapshots(database, studyIDs, revision); }
            @catch (NSException *exception) { N2LogExceptionWithStackTrace(exception); }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != _databaseOutlineCacheGeneration) return;
                if (database != _database || displayContext != _database.managedObjectContext)
                {
                    [self resetDatabaseOutlineDerivedCache];
                    [self refreshVisibleDatabaseOutlineCellsForStudyIDs:nil];
                    return;
                }
                _databaseOutlineCacheLoading = NO;
                NSMutableSet *changed = [NSMutableSet set];
                NSTimeInterval retryDelay = 30;
                for (NSManagedObjectID *objectID in studyIDs)
                {
                    [_databaseOutlineInFlightIDs removeObject:objectID];
                    NSDictionary *old = [[[_databaseOutlineDerivedCache objectForKey:objectID] retain] autorelease];
                    NSDictionary *snapshot = snapshots[objectID];
                    if (!snapshot)
                    {
                        NSMutableDictionary *fallback = !snapshots && old ? [[old mutableCopy] autorelease] :
                            [NSMutableDictionary dictionaryWithDictionary:@{@"reportURL": NSNull.null, @"noSeries": @"", @"albumsNames": @""}];
                        fallback[@"revision"] = @(revision);
                        if (!snapshots)
                        {
                            NSUInteger failures = [old[@"revision"] unsignedIntegerValue] == revision ? [old[@"retryCount"] unsignedIntegerValue] : 0;
                            NSTimeInterval delay = MIN(30.0, pow(2.0, MIN((NSUInteger)5, failures)));
                            fallback[@"retryCount"] = @(MIN((NSUInteger)6, failures + 1));
                            fallback[@"retryAfter"] = @(NSDate.timeIntervalSinceReferenceDate + delay);
                            retryDelay = MIN(retryDelay, delay);
                        }
                        snapshot = [[fallback copy] autorelease];
                    }
                    [_databaseOutlineDerivedCache setObject:snapshot forKey:objectID];
                    if (![old[@"reportURL"] isEqual:snapshot[@"reportURL"]] || ![old[@"noSeries"] isEqual:snapshot[@"noSeries"]] ||
                        ![old[@"albumsNames"] isEqual:snapshot[@"albumsNames"]]) [changed addObject:objectID];
                }
                [self refreshVisibleDatabaseOutlineCellsForStudyIDs:revision == _databaseOutlineCacheRevision ? changed : nil];
                if (!snapshots)
                {
                    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(retryDatabaseOutlineValues) object:nil];
                    [self performSelector:@selector(retryDatabaseOutlineValues) withObject:nil afterDelay:retryDelay inModes:@[NSRunLoopCommonModes]];
                }
                [self loadPendingDatabaseOutlineValues];
            });
        }
    }];
}

- (void)retryDatabaseOutlineValues
{
    [self refreshVisibleDatabaseOutlineCellsForStudyIDs:nil];
}

- (void)databaseOutlineNeedsPresentationUpdate:(NSOutlineView *)outline
{
    if (outline == databaseOutline) [self refreshVisibleDatabaseOutlineCellsForStudyIDs:nil];
}

- (void)refreshVisibleDatabaseOutlineCellsForStudyIDs:(NSSet *)studyIDs
{
    NSRange rows = [databaseOutline rowsInRect:databaseOutline.visibleRect];
    if (rows.location == NSNotFound) return;
    NSUInteger end = MIN(NSMaxRange(rows), (NSUInteger)databaseOutline.numberOfRows);
    for (NSUInteger row = rows.location; row < end; row++)
    {
        id item = [databaseOutline itemAtRow:row];
        if (studyIDs)
        {
            DicomStudy *study = [item isKindOfClass:DicomSeries.class] ? [(DicomSeries *)item study] : item;
            if (![study isKindOfClass:DicomStudy.class] || ![studyIDs containsObject:study.objectID]) continue;
        }
        for (NSUInteger column = 0; column < databaseOutline.tableColumns.count; column++)
        {
            HorosDatabaseOutlineCellView *cell = [databaseOutline viewAtColumn:column row:row makeIfNecessary:NO];
            if ([cell isKindOfClass:HorosDatabaseOutlineCellView.class] && !cell.textField.currentEditor)
                [self configureDatabaseOutlineCell:cell column:databaseOutline.tableColumns[column] item:item];
        }
    }
}

- (id)intOutlineView:(NSOutlineView *)outlineView objectValueForTableColumn:(NSTableColumn *)tableColumn byItem:(id)item
{
    if( [self isSurgicalProcedureItem:item])
        return [item displayValueForColumnIdentifier:[tableColumn identifier]];

    if( [[tableColumn identifier] isEqualToString:@"reportURL"])
    {
        if ([[item valueForKey:@"type"] isEqualToString:@"Study"])
        {
            if( [item valueForKey:@"reportURL"])
            {
                DicomStudy *study = (DicomStudy*) item;
                id date = [self cachedDatabaseOutlineStudyValues:study][@"reportURL"];
                return date == NSNull.null ? nil : date;
            }
            else return nil;
        }
        else return nil;
    }
    
    if( [[tableColumn identifier] isEqualToString:@"stateText"])
    {
        if( [[item valueForKey:@"stateText"] intValue] == 0)
            return nil;
        else
            return [item valueForKey:@"stateText"];
    }
    
    if( [[tableColumn identifier] isEqualToString:@"lockedStudy"])
    {
        if ([[item valueForKey:@"type"] isEqualToString:@"Study"] == NO) return nil;
    }
    
    if( [[tableColumn identifier] isEqualToString:@"modality"])
    {
        return [item valueForKey:@"modality"];
    }
    
    if( [[tableColumn identifier] isEqualToString:@"name"])
    {
        if ([[item valueForKey:@"type"] isEqualToString:@"Study"])
        {
            NSString	*name;
            
            if( [[NSUserDefaults standardUserDefaults] boolForKey: @"HIDEPATIENTNAME"])
                name = [NSString stringWithString: NSLocalizedString( @"Name hidden", nil)];
            else
                name = [item valueForKey:@"name"];
            
            if( [item isDistant])
                return name;
            
            return name; // [NSString stringWithFormat: NSLocalizedString( @"%@ (%d series)", nil), name, [[item valueForKey:@"imageSeries"] count]];
        }
    }
    
    if ([[item valueForKey:@"type"] isEqualToString:@"Study"] == NO)
    {
        if( [[tableColumn identifier] isEqualToString:@"dateOfBirth"])			return @"";
        if( [[tableColumn identifier] isEqualToString:@"referringPhysician"])	return @"";
        if( [[tableColumn identifier] isEqualToString:@"performingPhysician"])	return @"";
        if( [[tableColumn identifier] isEqualToString:@"institutionName"])		return @"";
        if( [[tableColumn identifier] isEqualToString:@"patientID"])			return @"";
        if( [[tableColumn identifier] isEqualToString:@"yearOld"])				return @"";
        if( [[tableColumn identifier] isEqualToString:@"accessionNumber"])		return @"";
        if( [[tableColumn identifier] isEqualToString:@"noSeries"])             return @"";
    }
    
    if( [[tableColumn identifier] isEqualToString:@"yearOld"])
    {
        NSInteger mode = [[NSUserDefaults standardUserDefaults] integerForKey:@"yearOldDatabaseDisplay"];
        NSCalendar *calendar = [NSCalendar currentCalendar];
        NSDate *birthDate = [item valueForKey:@"dateOfBirth"];
        NSDate *studyDate = [item valueForKey:@"date"];
        // NSArray hashes collide for these equal-length tuples, making scrolling cache lookups linear.
        NSString *cacheKey = [NSString stringWithFormat:@"%@|%@|%ld|%.0f|%@|%@|%@",
                              birthDate ? @(birthDate.timeIntervalSinceReferenceDate) : [NSNull null],
                              studyDate ? @(studyDate.timeIntervalSinceReferenceDate) : [NSNull null], (long)mode,
                              [calendar startOfDayForDate:[NSDate date]].timeIntervalSinceReferenceDate,
                              calendar.calendarIdentifier, calendar.timeZone.name,
                              [NSLocale currentLocale].localeIdentifier];
        if (!_databaseAgeDisplayCache)
        {
            _databaseAgeDisplayCache = [[NSCache alloc] init];
            _databaseAgeDisplayCache.countLimit = 2048;
        }
        NSString *cachedAge = [_databaseAgeDisplayCache objectForKey:cacheKey];
        if (cachedAge)
            return cachedAge;
        NSString *displayAge = nil;
        switch (mode)
        {
            case 0:
                displayAge = [item valueForKey: @"yearOld"];
                break;
                
            case 1:
                displayAge = [item valueForKey: @"yearOldAcquisition"];
                break;
                
            case 2:
            default:
            {
                NSString *yearOld = [item valueForKey: @"yearOld"];
                NSString *yearOldAcquisition = [item valueForKey: @"yearOldAcquisition"];
                
                if( [yearOld isEqualToString: yearOldAcquisition])
                    displayAge = yearOld;
                else
                {
                    if( [yearOld hasSuffix: NSLocalizedString( @" y", @"y = year")] && [yearOldAcquisition hasSuffix: NSLocalizedString( @" y", @"y = year")])
                        displayAge = [NSString stringWithFormat: @"%@/%@%@", [yearOld substringToIndex: yearOld.length-[NSLocalizedString( @" y", @"y = year") length]], [yearOldAcquisition substringToIndex: yearOldAcquisition.length-[NSLocalizedString( @" y", @"y = year") length]], NSLocalizedString( @" y", @"y = year")];
                    else
                        displayAge = [NSString stringWithFormat: @"%@/%@", yearOld, yearOldAcquisition];
                }
            }
                break;
        }
        if (displayAge)
            [_databaseAgeDisplayCache setObject:displayAge forKey:cacheKey];
        return displayAge;
    }
    
    if( [[tableColumn identifier] isEqualToString:@"noSeries"])
    {
        if ([item isKindOfClass:[DicomStudy class]] && ![item isDistant])
        {
            return [self cachedDatabaseOutlineStudyValues:item][@"noSeries"] ?: @"";
        }
        NSArray *series = [item valueForKey:@"imageSeries"];
        return series ? [NSString stringWithFormat:@"%lu", (unsigned long)series.count] : @"";
    }
    
    if ([[tableColumn identifier] isEqualToString:@"albumsNames"] && ![item isDistant] &&
        ([item isKindOfClass:DicomStudy.class] || [item isKindOfClass:DicomSeries.class]))
        return [self cachedDatabaseOutlineStudyValues:item][@"albumsNames"] ?: @"";

    id value = nil;
    BOOL accessed = NO;
    
    if ([[item valueForKey:@"type"] isEqualToString:@"Series"] && [[tableColumn identifier] isEqualToString:@"studyName"])
    {
        if( [item isDistant])
            value = [item valueForKey:@"seriesDescription"];
        else
            value = [item valueForKey:@"seriesDescription"];
        accessed = YES;
    }
    
    if (!accessed)
        value = [item valueForKey:[tableColumn identifier]];
    
    if ([[item valueForKey:@"type"] isEqualToString:@"Series"])
    {   // only Series
        if ([[tableColumn identifier] isEqualToString:@"name"] || [[tableColumn identifier] isEqualToString:@"studyName"] || [[tableColumn identifier] isEqualToString:@"modality"])    // only name & description & modality
        {
            if (!value || ([value isKindOfClass:[NSString class]] && [(NSString*)value length] == 0))
                return NSLocalizedString(@"unknown", nil);
        }
    }
    return value;
}

- (void) setDatabaseValue:(id) object item:(id) item forKey:(NSString*) key
{
    if( [item isDistant])
        return;
    
    DatabaseIsEdited = NO;
    
    @try {
        if (![_database isLocal])
            [(RemoteDicomDatabase*)_database object:item setValue:object forKey:key];
        
        if( [key isEqualToString:@"stateText"])
        {
            for( id managedObject in [self databaseSelection])
            {
                if ([managedObject isDistant] || [self isSurgicalProcedureItem:managedObject]) continue;
                if( [object intValue] >= 0)
                    [managedObject setValue:object forKey:key];
            }
        }
        else if( [key isEqualToString:@"lockedStudy"])
        {
            for( id managedObject in [self databaseSelection])
            {
                if ([managedObject isDistant] || [self isSurgicalProcedureItem:managedObject]) continue;
                if( [[managedObject valueForKey:@"type"] isEqualToString:@"Study"])
                    [managedObject setValue:[NSNumber numberWithBool: [object intValue]] forKey: @"lockedStudy"];
            }
        }
        else
        {
            for( id managedObject in [self databaseSelection])
            {
                if ([managedObject isDistant] || [self isSurgicalProcedureItem:managedObject]) continue;
                [managedObject setValue:object forKey:key];
            }
        }
        
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
    }
    
    [_database save:NULL];
    [self invalidateDatabaseOutlineDerivedValues];
    
    if( [QueryController currentQueryController])
        [[QueryController currentQueryController] refresh: self];
    else if( [QueryController currentAutoQueryController])
        [[QueryController currentAutoQueryController] refresh: self];
    
    [databaseOutline reloadData];
}

- (void)outlineView:(NSOutlineView *)outlineView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn byItem:(id)item
{
    if( [item isDistant])
        return;
    
    if ([self.database isReadOnly])
        return;
    
    [self setDatabaseValue: object item: item forKey: [tableColumn identifier]];
}

- (void)outlineView:(NSOutlineView *)outlineView sortDescriptorsDidChange:(NSArray *)oldDescriptors
{
    if (_databaseOutlineEditingItem && ![self.window makeFirstResponder:databaseOutline]) return;
    if( outlineView == databaseOutline)
        [self saveDatabaseOutlineViewState];

    [self outlineViewRefresh];
    
    if( [[databaseOutline sortDescriptors] count] > 0 && [[[[databaseOutline sortDescriptors] objectAtIndex: 0] key] isEqualToString:@"name"] == NO)
        [databaseOutline selectRowIndexes: [NSIndexSet indexSetWithIndex: 0] byExtendingSelection: NO];
    
    [databaseOutline scrollRowToVisible: [databaseOutline selectedRow]];
}

- (BOOL)canEditDatabaseOutlineItem:(id)item column:(NSString *)identifier
{
    return item && _database && !_database.isReadOnly && ![item isDistant] && ![self isSurgicalProcedureItem:item] &&
        [@[@"comment", @"comment2", @"comment3", @"comment4", @"stateText", @"lockedStudy"] containsObject:identifier];
}

- (void)configureDatabaseOutlineCell:(HorosDatabaseOutlineCellView *)cell column:(NSTableColumn *)column item:(id)item
{
    if (!_database || cell.textField.currentEditor) return;
    NSString *identifier = column.identifier;
    BOOL surgery = [self isSurgicalProcedureItem:item];
    BOOL study = !surgery && [[item valueForKey:@"type"] isEqualToString:@"Study"];
    BOOL distant = !surgery && [item isDistant];
    cell.objectValue = item;
    cell.relatedPatient = NO;
    cell.normalTextColor = NSColor.controlTextColor;
    cell.imageView.image = nil;
    cell.imageView.toolTip = nil;
    cell.textField.toolTip = nil;
    cell.toolTip = distant ? NSLocalizedString(@"Double-Click to retrieve", nil) : nil;
    cell.textField.identifier = identifier;
    cell.textField.delegate = self;
    cell.textField.editable = [identifier hasPrefix:@"comment"] && [self canEditDatabaseOutlineItem:item column:identifier];
    cell.textField.selectable = cell.textField.editable;
    cell.textField.stringValue = @"";
    cell.textField.lineBreakMode = surgery ? NSLineBreakByTruncatingTail : NSLineBreakByTruncatingMiddle;
    cell.textField.alignment = [[column dataCell] alignment];
    CGFloat size = [self fontSize:study || surgery ? @"dbFont" : @"dbSeriesFont"];
    NSFont *font = [NSFont boldSystemFontOfSize:size];
    if (surgery) font = [NSFont systemFontOfSize:size weight:NSFontWeightSemibold];
    else if (distant && study) font = [NSFont fontWithName:DISTANTSTUDYFONT size:size] ?: [NSFont systemFontOfSize:size];
    else if (study && originalOutlineViewArray && ![_originalOutlineStudies containsObject:item]) font = [NSFont systemFontOfSize:size];
    cell.textField.font = font;
    @try
    {
        id value = [self intOutlineView:databaseOutline objectValueForTableColumn:column byItem:item];
        if (cell.statusPopup)
        {
            cell.statusPopup.hidden = surgery;
            cell.statusPopup.enabled = [self canEditDatabaseOutlineItem:item column:identifier];
            if (cell.statusPopup.numberOfItems != statesArray.count)
            {
                [cell.statusPopup removeAllItems];
                [cell.statusPopup addItemsWithTitles:statesArray ?: @[]];
            }
            if (cell.statusPopup.numberOfItems)
                [cell.statusPopup selectItemAtIndex:MAX(0, MIN((NSInteger)cell.statusPopup.numberOfItems - 1, [value integerValue]))];
            cell.statusPopup.font = font;
            cell.statusPopup.controlSize = databaseOutline.rowHeight < 17 ? NSControlSizeMini : NSControlSizeSmall;
            cell.statusPopup.target = self;
            cell.statusPopup.action = @selector(databaseOutlineControlChanged:);
            [cell.statusPopup setAccessibilityLabel:[[column headerCell] stringValue]];
        }
        else if (cell.lockButton)
        {
            cell.lockButton.hidden = !study;
            cell.lockButton.enabled = study && [self canEditDatabaseOutlineItem:item column:identifier];
            cell.lockButton.state = [value boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
            cell.lockButton.target = self;
            cell.lockButton.action = @selector(databaseOutlineControlChanged:);
        }
        else
        {
            NSFormatter *formatter = [[column dataCell] formatter];
            NSString *text = value && value != NSNull.null ? (formatter ? [formatter stringForObjectValue:value] : [value description]) : @"";
            cell.textField.stringValue = text ?: @"";
            if (surgery) cell.normalTextColor = NSColor.systemOrangeColor;
            else if (!study && [@[@"name", @"studyName", @"modality"] containsObject:identifier] &&
                     [text isEqualToString:NSLocalizedString(@"unknown", nil)])
                cell.normalTextColor = NSColor.disabledControlTextColor;

            if (study && [identifier isEqualToString:@"name"])
            {
                if ([[NSUserDefaults standardUserDefaults] boolForKey:@"displaySamePatientWithColorBackground"] &&
                    self.window.firstResponder == databaseOutline && [[previousItem valueForKey:@"type"] isEqualToString:@"Study"] &&
                    previousItem != item && [self study:item matchesSamePatientAsStudy:previousItem])
                    cell.relatedPatient = YES;
                NSDate *date = [item valueForKey:@"date"], *added = [item valueForKey:@"dateAdded"];
                NSTimeInterval age = date ? -date.timeIntervalSinceNow : DBL_MAX;
                NSString *icon = nil, *tip = nil;
                if (age < 10 * 60) { icon = @"Realised1.tif"; tip = NSLocalizedString(@"Acquired within the last 10 minutes", nil); }
                else if (age < 60 * 60) { icon = @"Realised2.tif"; tip = NSLocalizedString(@"Acquired within the last hour", nil); }
                else if (age < 4 * 60 * 60) { icon = @"Realised3.tif"; tip = NSLocalizedString(@"Acquired within the last 4 hours", nil); }
                else if (age < 24 * 60 * 60 && [date compare:[[NSCalendar currentCalendar] startOfDayForDate:NSDate.date]] != NSOrderedAscending)
                { icon = @"Realised4.tif"; tip = NSLocalizedString(@"Acquired today", nil); }
                if (!icon && added && -added.timeIntervalSinceNow < 60)
                { icon = @"Receiving.tif"; tip = NSLocalizedString(@"Added within the last 60 seconds", nil); }
                cell.imageView.image = icon ? [NSImage imageNamed:icon] : nil;
                cell.imageView.toolTip = distant ? cell.toolTip : tip;
            }
            else if (study && [identifier isEqualToString:@"reportURL"] && [[item valueForKey:@"reportURL"] length])
            {
                static NSImage *localReportIcon = nil, *webReportIcon = nil;
                static dispatch_once_t once;
                dispatch_once(&once, ^{
                    localReportIcon = [[NSImage imageNamed:@"Report.icns"] copy];
                    localReportIcon.size = NSMakeSize(16, 16);
                    UTType *downloadType = [UTType typeWithFilenameExtension:@"download"] ?: UTTypeData;
                    webReportIcon = [[[NSWorkspace sharedWorkspace] iconForContentType:downloadType] copy];
                    if (!webReportIcon) webReportIcon = [localReportIcon retain];
                    webReportIcon.size = NSMakeSize(16, 16);
                });
                NSString *url = [item valueForKey:@"reportURL"];
                BOOL webLink = [_database isLocal] && ([url hasPrefix:@"http://"] || [url hasPrefix:@"https://"]);
                cell.imageView.image = webLink ? webReportIcon : localReportIcon;
            }
        }
    }
    @catch (NSException *exception) { N2LogExceptionWithStackTrace(exception); }
    cell.needsLayout = YES;
}

- (NSView *)outlineView:(NSOutlineView *)outline viewForTableColumn:(NSTableColumn *)column item:(id)item
{
    if (outline != databaseOutline) return nil;
    NSString *identifier = [@"DatabaseResult." stringByAppendingString:column.identifier];
    HorosDatabaseOutlineCellView *cell = [outline makeViewWithIdentifier:identifier owner:self];
    if (!cell)
    {
        cell = [[[HorosDatabaseOutlineCellView alloc] initWithFrame:NSMakeRect(0, 0, column.width, outline.rowHeight) columnIdentifier:column.identifier] autorelease];
        cell.identifier = identifier;
    }
    [self configureDatabaseOutlineCell:cell column:column item:item];
    return cell;
}

- (void)databaseOutlineControlChanged:(NSControl *)sender
{
    NSInteger row = [databaseOutline rowForView:sender], columnIndex = [databaseOutline columnForView:sender];
    if (row < 0 || columnIndex < 0) return;
    id item = [[[databaseOutline itemAtRow:row] retain] autorelease];
    NSTableColumn *column = databaseOutline.tableColumns[columnIndex];
    if (![self canEditDatabaseOutlineItem:item column:column.identifier]) return;
    NSNumber *value = [sender isKindOfClass:NSPopUpButton.class] ? @([(NSPopUpButton *)sender indexOfSelectedItem]) : @([(NSButton *)sender state] == NSControlStateValueOn);
    if (![self.window makeFirstResponder:databaseOutline]) return;
    row = [databaseOutline rowForItem:item];
    if (row < 0) return;
    if (![databaseOutline isRowSelected:row])
        [databaseOutline selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [self outlineView:databaseOutline setObjectValue:value forTableColumn:column byItem:item];
}

- (BOOL)control:(NSControl *)control textShouldBeginEditing:(NSText *)fieldEditor
{
    NSInteger row = [databaseOutline rowForView:control];
    if (row < 0) return YES;
    id item = [databaseOutline itemAtRow:row];
    NSString *identifier = control.identifier;
    if (![identifier hasPrefix:@"comment"] || ![self canEditDatabaseOutlineItem:item column:identifier]) return NO;
    if (![databaseOutline isRowSelected:row])
        [databaseOutline selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [_databaseOutlineEditingItem release];
    _databaseOutlineEditingItem = [item retain];
    [_databaseOutlineEditingField release];
    _databaseOutlineEditingField = [(NSTextField *)control retain];
    [_databaseOutlineEditingColumn release];
    _databaseOutlineEditingColumn = [identifier copy];
    [_databaseOutlineEditingValue release];
    _databaseOutlineEditingValue = [[control stringValue] copy];
    DatabaseIsEdited = YES;
    return YES;
}

- (void)controlTextDidEndEditing:(NSNotification *)notification
{
    NSTextField *field = notification.object;
    if (field != _databaseOutlineEditingField || !_databaseOutlineEditingItem ||
        ![field.identifier isEqualToString:_databaseOutlineEditingColumn]) return;
    id item = [[_databaseOutlineEditingItem retain] autorelease];
    NSString *identifier = [[_databaseOutlineEditingColumn retain] autorelease];
    NSString *value = [[field.stringValue copy] autorelease];
    BOOL changed = ![value isEqualToString:_databaseOutlineEditingValue];
    BOOL cancelled = [notification.userInfo[@"NSTextMovement"] integerValue] == NSCancelTextMovement;
    if (cancelled) field.stringValue = _databaseOutlineEditingValue ?: @"";
    [_databaseOutlineEditingItem release]; _databaseOutlineEditingItem = nil;
    [_databaseOutlineEditingField release]; _databaseOutlineEditingField = nil;
    [_databaseOutlineEditingColumn release]; _databaseOutlineEditingColumn = nil;
    [_databaseOutlineEditingValue release]; _databaseOutlineEditingValue = nil;
    DatabaseIsEdited = NO;
    NSInteger row = [databaseOutline rowForItem:item];
    if (!cancelled && changed && row >= 0 && [databaseOutline isRowSelected:row] &&
        [self canEditDatabaseOutlineItem:item column:identifier])
        [self outlineView:databaseOutline setObjectValue:value forTableColumn:[databaseOutline tableColumnWithIdentifier:identifier] byItem:item];
    else
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshVisibleDatabaseOutlineCellsForStudyIDs:nil]; });
    if (_databaseOutlineRefreshDeferred)
    {
        _databaseOutlineRefreshDeferred = NO;
        _databaseImportRefreshScheduled = YES;
        [self performSelector:@selector(refreshAfterDatabaseImport) withObject:nil afterDelay:0 inModes:@[NSRunLoopCommonModes]];
    }
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector
{
    if (!_databaseOutlineEditingItem || [databaseOutline rowForView:control] < 0 ||
        (selector != @selector(insertTab:) && selector != @selector(insertBacktab:))) return NO;
    id item = [[_databaseOutlineEditingItem retain] autorelease];
    NSString *identifier = [[_databaseOutlineEditingColumn retain] autorelease];
    NSInteger direction = selector == @selector(insertTab:) ? 1 : -1;
    if (![self.window makeFirstResponder:databaseOutline]) return YES;
    NSInteger row = [databaseOutline rowForItem:item];
    NSInteger column = [databaseOutline columnWithIdentifier:identifier] + direction;
    NSArray *columns = databaseOutline.tableColumns;
    while (row >= 0 && row < databaseOutline.numberOfRows)
    {
        if (column < 0) { row--; column = columns.count - 1; continue; }
        if (column >= (NSInteger)columns.count) { row++; column = 0; continue; }
        NSTableColumn *next = columns[column];
        id nextItem = [databaseOutline itemAtRow:row];
        if (!next.hidden && [next.identifier hasPrefix:@"comment"] && [self canEditDatabaseOutlineItem:nextItem column:next.identifier])
        {
            if (![databaseOutline isRowSelected:row])
                [databaseOutline selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
            [databaseOutline scrollRowToVisible:row];
            [databaseOutline editColumn:column row:row withEvent:nil select:YES];
            return YES;
        }
        column += direction;
    }
    if (direction > 0) [self.window selectNextKeyView:databaseOutline];
    else [self.window selectPreviousKeyView:databaseOutline];
    return YES;
}

- (void)tableView:(NSTableView *)tableView mouseDownInHeaderOfTableColumn:(NSTableColumn *)tableColumn
{
    
}

+ (BOOL)isReportSeriesForFileExport:(DicomSeries *)series
{
    // These SRs contain application state, not reports.
    if ([@[@"OsiriX ROI SR", @"OsiriX Annotations SR", @"OsiriX WindowsState SR"] containsObject:series.name ?: @""])
        return NO;
    return [DCMAbstractSyntaxUID isStructuredReport:series.seriesSOPClassUID] ||
        [DCMAbstractSyntaxUID isPDF:series.seriesSOPClassUID] ||
        [series.modality.lowercaseString isEqualToString:@"pdf"];
}

- (id<NSPasteboardWriting>)outlineView:(NSOutlineView *)outlineView pasteboardWriterForItem:(id)item
{
    if ([item isDistant] || [[item XID] length] == 0)
        return nil;
    id parent = [outlineView parentForItem:item];
    NSInteger parentRow = parent ? [outlineView rowForItem:parent] : -1;
    if (parentRow >= 0 && [outlineView isRowSelected:parentRow])
        return nil; // A selected study already includes its selected series.
    return [self filePromiseForDatabaseObjects:@[item] asJPEG:(NSApp.currentEvent.modifierFlags & NSEventModifierFlagOption) != 0];
}

- (void)outlineView:(NSOutlineView *)outlineView draggingSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)screenPoint forItems:(NSArray *)draggedItems
{
    if (outlineView == databaseOutline)
        [databaseOutline freezeRowDragPreviewsForSession:session];
}

- (void)outlineView:(NSOutlineView *)outlineView draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation
{
    if (outlineView == databaseOutline)
        [databaseOutline clearRowDragPreviewsForSession:session];
}

- (id<NSPasteboardWriting>)filePromiseForDatabaseObjects:(NSArray *)items
{
    return [self filePromiseForDatabaseObjects:items asJPEG:NO];
}

- (id<NSPasteboardWriting>)filePromiseForDatabaseObjects:(NSArray *)items asJPEG:(BOOL)jpeg
{
    NSMutableArray *objects = [NSMutableArray array];
    NSMutableArray *xids = [NSMutableArray array];
    for (id item in items) {
        if ([item isDistant] || [[item XID] length] == 0)
            return nil;
        id object = [self isSurgicalProcedureItem:item] ? [self.database objectWithID:[NSManagedObject UidForXid:[item XID]]] : item;
        if (![object isKindOfClass:[NSManagedObject class]] || [object isDeleted])
            return nil;
        if (![object isKindOfClass:[DicomStudy class]] && ![object isKindOfClass:[DicomSeries class]] && ![object isKindOfClass:[DicomImage class]])
            return nil;
        [objects addObject:object];
        [xids addObject:[item XID]];
    }
    if (objects.count == 0)
        return nil;

    // Capture identities and settings now, not the selection/database at drop time.
    NSDictionary *snapshot = @{
        @"database": self.database,
        @"jpeg": @(jpeg),
        @"rootObjectIDs": [objects valueForKey:@"objectID"],
        @"folderTreeTag": @([folderTree selectedTag]),
        @"compressionTag": @([compressionMatrix selectedTag]),
        @"addDICOMDIR": @([[NSUserDefaults standardUserDefaults] boolForKey:@"AddDICOMDIRForExport"]),
        @"encrypt": @([[NSUserDefaults standardUserDefaults] boolForKey:@"encryptForExport"]),
        @"password": self.passwordForExportEncryption ?: @""
    };
    id object = objects.firstObject;
    NSString *defaultName = jpeg ? @"Image and Report Export" : @"DICOM Export";
    NSString *name = objects.count > 1 ? defaultName :
        ([object isKindOfClass:[DicomImage class]] ? [(DicomImage *)object series].name : [object valueForKey:@"name"]);
    NSMutableString *fileName = [BrowserController replaceNotAdmitted:[NSMutableString stringWithString:name.length ? name : defaultName]];
    if (fileName.length > 100)
    {
        NSUInteger end = NSMaxRange([fileName rangeOfComposedCharacterSequenceAtIndex:99]);
        [fileName deleteCharactersInRange:NSMakeRange(end, fileName.length - end)];
    }
    if ([fileName hasPrefix:@"."] || fileName.length == 0)
        fileName = [NSMutableString stringWithFormat:@"%@ %@", jpeg ? @"Export" : @"DICOM", fileName];
    if (jpeg) [fileName appendString:@" - Export"];

    BrowserFilePromise *promise = [[[BrowserFilePromise alloc] init] autorelease];
    promise.exportName = fileName;
    if (!jpeg)
        promise.objectXIDs = [NSPropertyListSerialization dataWithPropertyList:xids format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    promise.writer = ^(NSURL *url, void (^completion)(NSError *)) {
        NSMutableDictionary *parameters = [NSMutableDictionary dictionaryWithDictionary:snapshot];
        parameters[@"destinationURL"] = url;
        parameters[@"completion"] = [[completion copy] autorelease];
        NSThread *thread = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(writeDatabaseFilePromise:) object:parameters] autorelease];
        thread.name = NSLocalizedString(@"Exporting...", nil);
        thread.supportsCancel = YES;
        [[ThreadsManager defaultManager] addThreadAndStart:thread];
    };
    return promise;
}

- (id<NSPasteboardWriting>)filePromiseForJPEGData:(NSData *)data name:(NSString *)name
{
    if (data.length == 0) return nil;
    BrowserFilePromise *promise = [[[BrowserFilePromise alloc] init] autorelease];
    promise.fileType = UTTypeJPEG.identifier;
    promise.exportName = name;
    promise.writer = ^(NSURL *url, void (^completion)(NSError *)) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            @autoreleasepool {
                NSError *error = nil;
                [data writeToURL:url options:NSDataWritingWithoutOverwriting error:&error];
                completion(error);
            }
        });
    };
    return promise;
}

- (NSError *)writeJPEGImages:(NSArray *)images paths:(NSArray *)paths wholeSeriesIDs:(NSSet *)wholeSeriesIDs directory:(NSURL *)directory reportExports:(NSMutableArray *)reportExports activityThread:(NSThread *)activityThread
{
    NSMutableDictionary *seriesDirectories = [NSMutableDictionary dictionary];
    NSMutableSet *reportPaths = [NSMutableSet set];
    NSUInteger completedImages = 0;
    activityThread.progress = 0.0;
    for (NSUInteger index = 0; index < images.count; ++index)
    {
        DicomImage *image = images[index];
        BOOL isReport = [BrowserController isReportSeriesForFileExport:image.series];
        if (isReport && [reportPaths containsObject:paths[index]])
            continue; // Some indexes contain a database image for every PDF page.
        BOOL expandFrames = !isReport && [wholeSeriesIDs containsObject:image.series.objectID] &&
            image.series.images.count == 1 && image.numberOfFrames.integerValue > 1;
        NSInteger frameCount = expandFrames ? image.numberOfFrames.integerValue : 1;
        for (NSInteger frame = 0; frame < frameCount; ++frame)
        {
            if (activityThread.isCancelled)
                return [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
            NSURL *seriesDirectory = seriesDirectories[image.series.objectID];
            NSError *error = nil;
            if (!seriesDirectory)
            {
                // Never pass a Core Data string to this legacy in-place sanitizer.
                NSMutableString *name = [NSMutableString stringWithString:image.series.name ?: @"Series"];
                [BrowserController replaceNotAdmitted:name];
                if (name.length > 100)
                {
                    NSUInteger end = NSMaxRange([name rangeOfComposedCharacterSequenceAtIndex:99]);
                    [name deleteCharactersInRange:NSMakeRange(end, name.length - end)];
                }
                seriesDirectory = [directory URLByAppendingPathComponent:
                    [NSString stringWithFormat:@"%04lu - %@", (unsigned long)seriesDirectories.count + 1, name] isDirectory:YES];
                if (![[NSFileManager defaultManager] createDirectoryAtURL:seriesDirectory withIntermediateDirectories:NO attributes:nil error:&error])
                    return error;
                seriesDirectories[image.series.objectID] = seriesDirectory;
            }
            if (isReport)
            {
                [reportPaths addObject:paths[index]];
                [reportExports addObject:@{@"path": paths[index],
                    @"sopClassUID": image.series.seriesSOPClassUID ?: @"",
                    @"destination": [seriesDirectory URLByAppendingPathComponent:
                        [NSString stringWithFormat:@"Report-%06lu.pdf", (unsigned long)index + 1]]}];
                continue;
            }
            @autoreleasepool
            {
                NSInteger frameID = expandFrames ? frame : image.frameID.integerValue;
                DCMPix *pix = [[[DCMPix alloc] initWithPath:paths[index] :0 :1 :nil :frameID
                    :image.series.id.longValue isBonjour:NO imageObj:image] autorelease];
                // Match Export to JPEG: saved series windowing, otherwise the DICOM defaults.
                float ww = image.series.windowWidth.floatValue, wl = image.series.windowLevel.floatValue;
                if (ww != 0 && ww != wl)
                    [pix checkImageAvailble:ww :wl];
                else
                    [pix checkImageAvailble:pix.savedWW :pix.savedWL];
                NSData *jpeg = nil;
                if (pix && !pix.notAbleToLoadImage)
                    jpeg = [NSBitmapImageRep representationOfImageRepsInArray:pix.image.representations
                        usingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.9}];
                if (jpeg.length == 0)
                    error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError
                        userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"A dragged image could not be converted to JPEG.", nil)}];
                else {
                    NSURL *destination = [seriesDirectory URLByAppendingPathComponent:
                        [NSString stringWithFormat:@"IM-%06lu-%06ld.jpg", (unsigned long)index + 1, (long)frameID + 1]];
                    [jpeg writeToURL:destination options:NSDataWritingWithoutOverwriting error:&error];
                }
                [error retain];
            }
            if (error) return [error autorelease];
            activityThread.progress = (completedImages + (double)(frame + 1) / frameCount) / images.count;
            activityThread.status = [NSString stringWithFormat:NSLocalizedString(@"JPEG %lu of %lu (frame %ld of %ld)", nil),
                (unsigned long)index + 1, (unsigned long)images.count, (long)frame + 1, (long)frameCount];
        }
        if (!isReport) ++completedImages;
    }
    return nil;
}

- (NSError *)writeReportFileExports:(NSArray *)reports activityThread:(NSThread *)activityThread
{
    float startingProgress = activityThread.progress;
    for (NSUInteger index = 0; index < reports.count; ++index)
    {
        if (activityThread.isCancelled)
            return [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
        activityThread.status = [NSString stringWithFormat:NSLocalizedString(@"PDF report %lu of %lu", nil),
            (unsigned long)index + 1, (unsigned long)reports.count];
        NSError *error = nil;
        @autoreleasepool
        {
            NSDictionary *report = reports[index];
            NSURL *destination = report[@"destination"];
            BOOL succeeded = NO;
            if ([[NSFileManager defaultManager] fileExistsAtPath:destination.path])
                error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteFileExistsError userInfo:nil];
            else if ([DCMAbstractSyntaxUID isStructuredReport:report[@"sopClassUID"]])
                succeeded = [StructuredReportSupport writePDFForDICOMAtPath:report[@"path"] toPath:destination.path error:&error];
            else
            {
                NSData *data = [DCMAbstractSyntaxUID isPDF:report[@"sopClassUID"]]
                    ? [DicomFile encapsulatedPDFForFile:report[@"path"] documentTitle:NULL error:&error]
                    : [NSData dataWithContentsOfFile:report[@"path"] options:0 error:&error];
                PDFDocument *document = data ? [[[PDFDocument alloc] initWithData:data] autorelease] : nil;
                if (document.pageCount > 0)
                    succeeded = [data writeToURL:destination options:NSDataWritingWithoutOverwriting error:&error];
            }
            if (!succeeded && !error)
                error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError
                    userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"A dragged report could not be exported as PDF.", nil)}];
            [error retain];
        }
        if (error) return [error autorelease];
        activityThread.progress = startingProgress + (1.0 - startingProgress) * (index + 1) / reports.count;
    }
    return nil;
}

- (void)writeDatabaseFilePromise:(NSMutableDictionary *)parameters
{
    @autoreleasepool {
        NSURL *destination = parameters[@"destinationURL"];
        NSThread *activityThread = [NSThread currentThread];
        parameters[@"activityThread"] = activityThread;
        __block NSError *resultError = nil;
        NSMutableArray *reportExports = [NSMutableArray array];
        @try {
            DicomDatabase *database = [parameters[@"database"] independentDatabase];
            N2PerformManagedObjectContextBlockAndWait(database.managedObjectContext, ^{
                @try {
                    BOOL jpeg = [parameters[@"jpeg"] boolValue];
                    NSError *error = nil;
                    NSArray *objects = [database objectsWithIDs:parameters[@"rootObjectIDs"]];
                    if (objects.count != [parameters[@"rootObjectIDs"] count])
                        error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
                    NSMutableOrderedSet *selectedImages = [NSMutableOrderedSet orderedSet];
                    NSMutableSet *wholeSeriesIDs = [NSMutableSet set];
                    for (NSManagedObject *object in objects) {
                        if (object.isDeleted) {
                            error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
                            break;
                        }
                        if ([object isKindOfClass:[DicomStudy class]])
                            for (DicomSeries *series in [self childrenArray:object onlyImages:NO]) {
                                [selectedImages addObjectsFromArray:[series sortedImages]];
                                [wholeSeriesIDs addObject:series.objectID];
                            }
                        else if ([object isKindOfClass:[DicomSeries class]]) {
                            [selectedImages addObjectsFromArray:[(DicomSeries *)object sortedImages]];
                            [wholeSeriesIDs addObject:object.objectID];
                        }
                        else if ([object isKindOfClass:[DicomImage class]])
                            [selectedImages addObject:object];
                    }
                    NSArray *images = selectedImages.array;
                    if (jpeg)
                        images = [images filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(DicomImage *image, NSDictionary *bindings) {
                            return image.isImageStorage.boolValue || [BrowserController isReportSeriesForFileExport:image.series];
                        }]];
                    parameters[@"dicomFiles2Export"] = [images valueForKey:@"objectID"];
                    NSMutableArray *paths = [NSMutableArray arrayWithCapacity:images.count];
                    if (images.count == 0)
                        error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:@{NSLocalizedDescriptionKey:
                            jpeg ? NSLocalizedString(@"The dragged selection contains no images or reports that can be exported.", nil)
                                 : NSLocalizedString(@"The dragged images are no longer available.", nil)}];
                    for (DicomImage *image in images) {
                        if (error) break;
                        if (activityThread.isCancelled) {
                            error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
                            break;
                        }
                        NSString *path = database.isLocal ? image.completePath : [(RemoteDicomDatabase *)database cacheDataForImage:image maxFiles:BONJOURPACKETS];
                        if (path.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
                            error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"A dragged image could not be read.", nil)}];
                            break;
                        }
                        [paths addObject:path];
                    }
                    if (!error && !destination.isFileURL)
                        error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnsupportedSchemeError userInfo:nil];
                    if (!error && [[NSFileManager defaultManager] fileExistsAtPath:destination.path])
                        error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteFileExistsError userInfo:nil];
                    if (!error && !jpeg && [parameters[@"encrypt"] boolValue] && [parameters[@"password"] length] == 0)
                        error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"Use Export to DICOM Files to set an encryption password before exporting encrypted files.", nil)}];
                    NSURL *staging = !error ? [[NSFileManager defaultManager] URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:destination create:YES error:&error] : nil;
                    if (staging) {
                        parameters[@"stagingURL"] = staging;
                        parameters[@"location"] = staging.path;
                        parameters[@"filesToExport"] = paths;
                        if (jpeg)
                            error = [self writeJPEGImages:images paths:paths wholeSeriesIDs:wholeSeriesIDs directory:staging reportExports:reportExports activityThread:activityThread];
                        else {
                            [self exportDICOMFileIntOnContextQueue:parameters database:database];
                            error = parameters[@"exportError"];
                        }
                    }
                    resultError = [error retain];
                } @catch (NSException *exception) {
                    // Exceptions must not unwind across Core Data's dispatch boundary.
                    [resultError release];
                    resultError = [[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError
                        userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"Image export failed."}] retain];
                }
            });
            // The SR renderer uses the main thread. Never wait for it while
            // holding a managed-object context; pass only snapshotted file paths.
            if (!resultError)
                resultError = [[self writeReportFileExports:reportExports activityThread:activityThread] retain];
            if (!resultError && activityThread.isCancelled)
                resultError = [[NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil] retain];
            if (!resultError)
            {
                NSError *error = nil;
                NSURL *staging = parameters[@"stagingURL"];
                [[NSFileManager defaultManager] moveItemAtURL:staging toURL:destination error:&error];
                resultError = [error retain];
                if (!resultError) activityThread.progress = 1.0;
            }
        } @catch (NSException *exception) {
            [resultError release];
            resultError = [[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"Image export failed."}] retain];
        }
        NSURL *staging = parameters[@"stagingURL"];
        if (staging)
            [[NSFileManager defaultManager] removeItemAtURL:staging error:NULL];
        [parameters removeObjectForKey:@"activityThread"];
        void (^completion)(NSError *) = parameters[@"completion"];
        completion(resultError);
        [resultError release];
    }
}

- (void)outlineViewItemWillCollapse:(NSNotification *)notification
{
    
    id object = [[notification userInfo] objectForKey:@"NSObject"];
    
    if( [object isDistant] == NO)
        [object setValue:[NSNumber numberWithBool: NO] forKey:@"expanded"];
    
    DicomImage	*image = nil;
    
    if( [matrixViewArray count] > 0)
    {
        image = [matrixViewArray objectAtIndex: 0];
        if( [[image valueForKey:@"type"] isEqualToString:@"Image"]) [self findAndSelectFile: nil image: image shouldExpand :NO];
    }
    
}

- (void)outlineViewItemWillExpand:(NSNotification *)notification
{
    
    id object = [[notification userInfo] objectForKey:@"NSObject"];
    
    if( [object isDistant] == NO)
        [object setValue:[NSNumber numberWithBool:YES] forKey:@"expanded"];
    
}

- (void)printDatabaseSelection:(id)sender
{
    NSMutableArray *selection = [NSMutableArray array];
    if (sender == oMatrix)
    {
        for (NSCell *cell in [[oMatrix selectedCells] sortedArrayUsingDescriptors:
            @[[NSSortDescriptor sortDescriptorWithKey:@"tag" ascending:YES]]])
            if (cell.isEnabled && cell.tag >= 0 && cell.tag < matrixViewArray.count)
                [selection addObject:matrixViewArray[cell.tag]];
    }
    else
        [selection addObjectsFromArray:[self databaseSelection]];

    NSMutableOrderedSet *images = [NSMutableOrderedSet orderedSet];
    NSMutableSet *wholeSeriesImages = [NSMutableSet set];
    NSMutableDictionary *imagePositions = [NSMutableDictionary dictionary];
    NSMutableSet *indexedSeries = [NSMutableSet set];
    for (id selectedItem in selection)
    {
        id item = selectedItem;
        if ([self isSurgicalProcedureItem:item])
        {
            NSString *xid = [item XID];
            item = xid.length ? [self.database objectWithID:[NSManagedObject UidForXid:xid]] : nil;
        }
        NSArray *series = nil;
        if ([item isKindOfClass:[DicomStudy class]])
            series = [[(DicomStudy *)item series] allObjects];
        else if ([item isKindOfClass:[DicomSeries class]])
            series = @[item];
        else if ([item isKindOfClass:[DicomImage class]] && [(DicomImage *)item series])
            series = @[[item series]];

        for (DicomSeries *candidate in [series sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"id" ascending:YES]]])
        {
            BOOL isSR = [DCMAbstractSyntaxUID isStructuredReport:candidate.seriesSOPClassUID];
            BOOL isReport = isSR || [DCMAbstractSyntaxUID isPDF:candidate.seriesSOPClassUID] ||
                [candidate.modality.lowercaseString isEqualToString:@"pdf"];
            // Internal annotation archives are not clinical reports within a selected study.
            if ([item isKindOfClass:[DicomStudy class]] && ([candidate.name hasPrefix:@"OsiriX "] ||
                (!isReport && [DCMAbstractSyntaxUID isNonImageStorage:candidate.seriesSOPClassUID])))
                continue;
            if (!isReport && ![indexedSeries containsObject:candidate.objectID])
            {
                NSArray *seriesImages = candidate.sortedImages ?: @[];
                [seriesImages enumerateObjectsUsingBlock:^(DicomImage *image, NSUInteger index, BOOL *stop) {
                    imagePositions[image.objectID] = @{@"sliceIndex": @(index), @"sliceCount": @(seriesImages.count)};
                }];
                [indexedSeries addObject:candidate.objectID];
            }
            if ([item isKindOfClass:[DicomImage class]])
                [images addObject:item];
            else
            {
                NSArray *seriesImages = candidate.sortedImages ?: @[];
                [images addObjectsFromArray:seriesImages];
                [wholeSeriesImages addObjectsFromArray:seriesImages];
            }
        }
    }
    if (images.count == 0)
    {
        HorosPresentInformationalAlert(NSLocalizedString(@"Print", nil),
            NSLocalizedString(@"No printable images or reports are selected.", nil), NSLocalizedString(@"OK", nil), nil, nil);
        return;
    }

    // Snapshot paths, annotation fields and display settings before preparation services the run loop.
    NSMutableArray *entries = [NSMutableArray array];
    for (DicomImage *image in images)
    {
        @autoreleasepool
        {
            BOOL isReport = [DCMAbstractSyntaxUID isStructuredReport:image.series.seriesSOPClassUID] ||
                [DCMAbstractSyntaxUID isPDF:image.series.seriesSOPClassUID] ||
                [image.series.modality.lowercaseString isEqualToString:@"pdf"];
            // Older indexes may represent an entire multi-frame series with one database image.
            BOOL expandFrames = !isReport && [wholeSeriesImages containsObject:image] &&
                image.series.images.count == 1 && image.numberOfFrames.integerValue > 1;
            NSInteger frameCount = expandFrames ? image.numberOfFrames.integerValue : 1;
            NSString *path = image.completePathResolved ?: @"";
            NSString *title = image.series.name.length ? image.series.name : NSLocalizedString(@"Image", nil);
            NSDictionary *annotationFields = @{};
            NSString *yearOld = @"", *yearOldAcquisition = @"";
            if (!isReport)
            {
                // This initializer snapshots the configured DB annotation fields without loading pixels.
                DCMPix *metadataPix = [[[DCMPix alloc] initWithPath:path :0 :1 :nil
                    :image.frameID.longValue :0 isBonjour:NO imageObj:image] autorelease];
                annotationFields = metadataPix.annotationsDBFields ?: @{};
                yearOld = metadataPix.yearOld ?: @"";
                yearOldAcquisition = metadataPix.yearOldAcquisition ?: @"";
            }
            for (NSInteger frame = 0; frame < frameCount; ++frame)
            {
                NSMutableDictionary *metadata = [NSMutableDictionary dictionaryWithDictionary:imagePositions[image.objectID] ?: @{}];
                metadata[@"title"] = title;
                metadata[@"seriesNumber"] = image.series.id.stringValue ?: @"";
                metadata[@"patientName"] = image.series.study.name ?: @"";
                metadata[@"patientID"] = image.series.study.patientID ?: @"";
                if (image.date) metadata[@"acquisitionDate"] = image.date;
                if (expandFrames)
                {
                    metadata[@"sliceIndex"] = @(frame);
                    metadata[@"sliceCount"] = @(frameCount);
                }
                [entries addObject:@{@"path": path,
                                     @"sopClassUID": image.series.seriesSOPClassUID ?: @"",
                                     @"isReport": @(isReport),
                                     @"frame": expandFrames ? @(frame) : (image.frameID ?: @0),
                                     @"windowWidth": image.series.windowWidth ?: @0,
                                     @"windowLevel": image.series.windowLevel ?: @0,
                                     @"title": title,
                                     @"metadata": metadata,
                                     @"annotationFields": annotationFields,
                                     @"yearOld": yearOld,
                                     @"yearOldAcquisition": yearOldAcquisition}];
            }
        }
    }

    NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSError *error = nil;
    PDFDocument *document = [[[PDFDocument alloc] init] autorelease];
    NSUInteger preparedEntries = 0;
    Wait *wait = nil;
    @try
    {
        if (entries.count > 1)
        {
            wait = [[Wait alloc] initWithString:NSLocalizedString(@"Preparing images and reports for printing...", nil) :YES];
            [wait setCancel:YES];
            [wait.progress setMaxValue:entries.count];
            [wait showWindow:self];
            [wait incrementBy:0];
        }
        for (NSDictionary *entry in entries)
        {
            if (wait.aborted) break;
            NSUInteger previousPreparedEntries = preparedEntries;
            @autoreleasepool
            {
                NSError *entryError = nil;
                if ([entry[@"isReport"] boolValue])
                {
                    NSData *data = nil;
                    if ([DCMAbstractSyntaxUID isPDF:entry[@"sopClassUID"]])
                        data = [DicomFile encapsulatedPDFForFile:entry[@"path"] documentTitle:NULL error:&entryError];
                    else if ([DCMAbstractSyntaxUID isStructuredReport:entry[@"sopClassUID"]])
                    {
                        NSString *path = [directory stringByAppendingPathComponent:@"report.pdf"];
                        if ([[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:&entryError] &&
                            [StructuredReportSupport writePDFForDICOMAtPath:entry[@"path"] toPath:path error:&entryError])
                            data = [NSData dataWithContentsOfFile:path options:0 error:&entryError];
                    }
                    else
                        data = [NSData dataWithContentsOfFile:entry[@"path"] options:0 error:&entryError];

                    PDFDocument *part = data ? [[[PDFDocument alloc] initWithData:data] autorelease] : nil;
                    if (part.pageCount && part.allowsPrinting)
                    {
                        for (NSUInteger page = 0; page < part.pageCount; ++page)
                            [document insertPage:[[[part pageAtIndex:page] copy] autorelease] atIndex:document.pageCount];
                        ++preparedEntries;
                    }
                }
                else
                {
                    DCMPix *pix = [[[DCMPix alloc] initWithPath:entry[@"path"] :0 :1 :nil
                        :[entry[@"frame"] longValue] :0 isBonjour:NO imageObj:nil] autorelease];
                    pix.annotationsDBFields = [[entry[@"annotationFields"] mutableCopy] autorelease];
                    pix.yearOld = entry[@"yearOld"];
                    pix.yearOldAcquisition = entry[@"yearOldAcquisition"];
                    [pix CheckLoad];
                    if (pix && !pix.notAbleToLoadImage && pix.fImage && pix.pwidth > 0 && pix.pheight > 0)
                    {
                        float width = [entry[@"windowWidth"] floatValue], level = [entry[@"windowLevel"] floatValue];
                        if (!isfinite(width) || width <= 0 || !isfinite(level))
                        {
                            width = pix.savedWW;
                            level = pix.savedWL;
                        }
                        if (!isfinite(width) || width <= 0 || !isfinite(level))
                            width = level = 0; // Let DCMPix compute a display window if none is stored.
                        [pix checkImageAvailble:width :level];
                        NSImage *rendered = pix.baseAddr ? [pix image] : nil;
                        double ratio = pix.pixelRatio;
                        if (isfinite(ratio) && ratio > 0)
                            rendered.size = NSMakeSize(pix.pwidth, pix.pheight * ratio);
                        NSData *pageData = rendered ? [MetalViewerPaneView printPDFForImage:rendered pix:pix metadata:entry[@"metadata"]] : nil;
                        PDFDocument *part = pageData ? [[[PDFDocument alloc] initWithData:pageData] autorelease] : nil;
                        PDFPage *page = part.pageCount == 1 ? [part pageAtIndex:0] : nil;
                        if (page)
                        {
                            [document insertPage:page atIndex:document.pageCount];
                            ++preparedEntries;
                        }
                    }
                }
                if (preparedEntries == previousPreparedEntries && !entryError)
                    entryError = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError
                        userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:
                            NSLocalizedString(@"\"%@\" could not be read or does not permit printing. Nothing was printed.", nil), entry[@"title"]]}];
                error = [entryError retain];
            }
            if (error) break;
            [wait incrementBy:1];
        }
        [wait close];
        if (wait.aborted) return;

        NSPrintInfo *printInfo = [[[NSPrintInfo sharedPrintInfo] copy] autorelease];
        printInfo.jobDisposition = NSPrintSpoolJob;
        NSPrintOperation *operation = !error && preparedEntries == entries.count && document.pageCount ?
            [document printOperationForPrintInfo:printInfo scalingMode:kPDFPrintPageScaleDownToFit autoRotate:NO] : nil;
        if (operation)
        {
            NSSet *titles = [NSSet setWithArray:[entries valueForKey:@"title"]];
            operation.jobTitle = titles.count == 1 ? entries[0][@"title"] : NSLocalizedString(@"Selected Images and Reports", nil);
            operation.showsPrintPanel = YES;
            operation.showsProgressPanel = YES;
            [operation runOperation];
        }
        else
            HorosPresentCriticalAlert(NSLocalizedString(@"Print", nil), @"%@", NSLocalizedString(@"OK", nil), nil, nil,
                error.localizedDescription ?: NSLocalizedString(@"No printable pages were found in the selection.", nil));
    }
    @catch (NSException *exception)
    {
        N2LogExceptionWithStackTrace(exception);
        [wait close];
        HorosPresentCriticalAlert(NSLocalizedString(@"Print", nil), @"%@", NSLocalizedString(@"OK", nil), nil, nil,
            NSLocalizedString(@"The selection could not be prepared for printing.", nil));
    }
    @finally
    {
        [[NSFileManager defaultManager] removeItemAtPath:directory error:nil];
        [wait release];
        [error release];
    }
}

- (NSString *)temporaryPDFForImage:(DicomImage *)image
{
    NSError *error = nil;
    NSString *title = nil;
    NSData *pdf = [DicomFile encapsulatedPDFForFile:image.completePathResolved documentTitle:&title error:&error];
    if (pdf == nil)
    {
        HorosPresentCriticalAlert(NSLocalizedString(@"DICOM PDF", nil), @"%@",
                                  NSLocalizedString(@"OK", nil), nil, nil, error.localizedDescription);
        return nil;
    }
    // A DICOM title is a label, never a path. Isolate duplicate titles from other exports.
    NSString *filename = [[title lastPathComponent] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    filename = [filename stringByReplacingOccurrencesOfString:@":" withString:@"-"];
    if (filename.length == 0 || filename.length > 120 || [@[@".", @"..", @"/"] containsObject:filename])
        filename = @"PDFFile.pdf";
    if (![filename.pathExtension.lowercaseString isEqualToString:@"pdf"])
        filename = [filename stringByAppendingPathExtension:@"pdf"];
    NSString *directory = [self.database.tempDirPath stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSFileManager *manager = [NSFileManager defaultManager];
    if (![manager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:&error])
    {
        HorosPresentCriticalAlert(NSLocalizedString(@"DICOM PDF", nil), @"%@",
                                  NSLocalizedString(@"OK", nil), nil, nil, error.localizedDescription);
        return nil;
    }
    NSString *path = [directory stringByAppendingPathComponent:filename];
    if (![pdf writeToFile:path options:NSDataWritingAtomic error:&error])
    {
        [manager removeItemAtPath:directory error:nil];
        HorosPresentCriticalAlert(NSLocalizedString(@"DICOM PDF", nil), @"%@",
                                  NSLocalizedString(@"OK", nil), nil, nil, error.localizedDescription);
        return nil;
    }
    return path;
}

- (BOOL)isUsingExternalViewer: (NSManagedObject*) item
{
    BOOL r = NO;
    
    if ([[item valueForKey:@"type"] isEqualToString:@"Series"])
    {
        NSArray *images = [self childrenArray: item onlyImages: NO];
        
        DicomImage *im = nil;
        
        if( [images count] > [animationSlider intValue])
            im = [images objectAtIndex: [animationSlider intValue]];
        else
            im = [[item valueForKey: @"images"] anyObject];
        
        if ([[im valueForKey:@"fileType"] isEqualToString:@"DICOMMPEG2"])
        {
            NSString *filePath = [im valueForKey: @"completePath"];
            
            NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
            NSURL *vlcURL = [workspace URLForApplicationWithBundleIdentifier:@"org.videolan.vlc"];
            if( vlcURL)
            {
                [workspace openURLs:@[[NSURL fileURLWithPath:filePath]]
              withApplicationAtURL:vlcURL
                     configuration:[NSWorkspaceOpenConfiguration configuration]
                 completionHandler:nil];
            }
            else
            {
                HorosPresentAlert( NSLocalizedString( @"MPEG-2 File", nil), NSLocalizedString( @"MPEG-2 DICOM files require the VLC application. Available for free here: http://www.videolan.org/vlc/", nil), nil, nil, nil);
            }
            [NSThread sleepForTimeInterval: 1];
            
            r = YES;
        }
        
        
        if( ([[[im valueForKey:@"modality"] lowercaseString] isEqualToString:@"pdf"] || [DCMAbstractSyntaxUID isPDF: [im valueForKeyPath: @"series.seriesSOPClassUID"]] || [DCMAbstractSyntaxUID isStructuredReport: [im valueForKeyPath: @"series.seriesSOPClassUID"]]) && [[NSUserDefaults standardUserDefaults] boolForKey: @"openPDFwithPreview"])
        {
            NSString *path = nil;
            
            if( [DCMAbstractSyntaxUID isPDF: [im valueForKeyPath: @"series.seriesSOPClassUID"]])
            {
                path = [self temporaryPDFForImage:im];
            }
            else if( [DCMAbstractSyntaxUID isStructuredReport: [im valueForKeyPath: @"series.seriesSOPClassUID"]])
            {
                [[NSFileManager defaultManager] confirmDirectoryAtPath:@"/tmp/dicomsr_osirix"];

                path = [[@"/tmp/dicomsr_osirix/" stringByAppendingPathComponent:
                         [[im valueForKey: @"completePath"] lastPathComponent]] stringByAppendingPathExtension: @"pdf"];
                if( [[NSFileManager defaultManager] fileExistsAtPath: path] == NO)
                {
                    NSError *conversionError = nil;
                    if( [StructuredReportSupport writePDFForDICOMAtPath:[im completePathResolved]
                                                                 toPath:path
                                                                  error:&conversionError] == NO)
                        NSLog( @"Failed to render structured report PDF %@: %@", [im completePathResolved], conversionError);
                }
            }
            else path = [im valueForKey: @"completePath"];
            
            if( path == nil || [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:path]] == NO)
                r = NO;
            else
                r = YES;
            
            [NSThread sleepForTimeInterval: 1];
        }
        
        // RTSTRUCT
        if( [[[im valueForKey:@"modality"] lowercaseString] isEqualToString:@"rtstruct"])
        {
            if( HorosPresentInformationalAlert(NSLocalizedString(@"RTSTRUCT", nil),
                                             NSLocalizedString(@"This series contains RTSTRUCT ROIs. Should I generate the corresponding ROIs on the images series?", nil),
                                             NSLocalizedString(@"OK",nil),
                                             NSLocalizedString(@"Cancel",nil),
                                             nil) == HorosAlertResponseFirstButton)
            {
                DCMPix *pix = nil;
                @synchronized( previewPixThumbnails)
                {
                    pix = [previewPix objectAtIndex: 0];  // Should only be one DCMPix associated w/ an RTSTRUCT
                }
                
                [pix createROIsFromRTSTRUCTFile:im.completePathResolved];
                
                r = YES;
            }
        }
        
        
    }
    
    return r;
}

- (void) databaseOpenStudy:(DicomStudy*)currentStudy withProtocol:(NSDictionary*)currentHangingProtocol
{
    (void)currentHangingProtocol;
    [self openMetalViewerForDatabaseObject:currentStudy];
}

- (BOOL)isDICOMSegmentationSeries:(id)series
{
    if( series == nil)
        return NO;

    NSString *objectType = [series valueForKey:@"type"];
    if( [objectType isEqualToString:@"Image"])
        series = [series valueForKey:@"series"];
    else if( [objectType isEqualToString:@"Series"] == NO)
        return NO;

    NSString *seriesSOPClassUID = [series valueForKey:@"seriesSOPClassUID"];
    NSString *modality = [[series valueForKey:@"modality"] uppercaseString];
    return [DCMAbstractSyntaxUID isSegmentation:seriesSOPClassUID] || [modality isEqualToString:@"SEG"];
}

- (NSManagedObject*) localStudyContainingNonPixelViewerItem:(id)item
{
    if( item == nil || [item isDistant])
        return nil;

    NSString *itemType = [item valueForKey:@"type"];
    NSManagedObject *series = nil;
    NSManagedObject *study = nil;

    if( [itemType isEqualToString:@"Series"])
    {
        series = item;
        study = [item valueForKey:@"study"];
    }
    else if( [itemType isEqualToString:@"Image"])
    {
        series = [item valueForKey:@"series"];
        study = [item valueForKeyPath:@"series.study"];
    }

    NSString *seriesSOPClassUID = [series valueForKey:@"seriesSOPClassUID"];
    NSString *modality = [[series valueForKey:@"modality"] uppercaseString];
    BOOL isReport = [DCMAbstractSyntaxUID isStructuredReport:seriesSOPClassUID]
        || [DCMAbstractSyntaxUID isPDF:seriesSOPClassUID]
        || [modality isEqualToString:@"SR"];
    BOOL isSegmentation = [self isDICOMSegmentationSeries:series];

    return (isReport || isSegmentation) ? study : nil;
}

- (void) displayWaitWindowIfNecessary
{
    if( waitOpeningWindow == nil) waitOpeningWindow  = [[WaitRendering alloc] init: NSLocalizedString(@"Opening...", nil)];
    [waitOpeningWindow showWindow:self];
}

- (void) closeWaitWindowIfNecessary
{
    [waitOpeningWindow close];
    [waitOpeningWindow autorelease];
    waitOpeningWindow = nil;
}

- (void) databaseOpenStudy:(NSManagedObject*)item
{
    if( [item isKindOfClass:[DCMTKStudyQueryNode class]])
    {
        [self retrieveComparativeStudy:(DCMTKStudyQueryNode*)item select:YES open:YES];
        return;
    }

    [self openMetalViewerForDatabaseObject:item];
}

- (IBAction) databasePressed:(id)sender
{
    [self resetROIsAndKeysButton];
}

- (IBAction)databaseDoublePressed:(id)sender
{
    if( [sender clickedRow] != -1)
    {
        id item;
        if ([databaseOutline clickedRow] != -1)
            item = [databaseOutline itemAtRow:[databaseOutline clickedRow]];
        else
            item = [databaseOutline itemAtRow:[databaseOutline selectedRow]];

        if( [self isSurgicalProcedureItem:item])
        {
            [self openMetalViewerForSurgicalProcedure:item];
            return;
        }

        NSManagedObject *artifactStudy = [self localStudyContainingNonPixelViewerItem:item];
        if( artifactStudy)
        {
            [self openMetalViewerForDatabaseObject:artifactStudy];
            return;
        }
        
        if ([[item numberOfImages] intValue] != 0)
        {
            if( [item isDistant])
            {
                id study = item;
                
                if( [item isKindOfClass: [DCMTKSeriesQueryNode class]])
                    study = [item study];
                
                // Check to see if already in retrieving mode, if not download it
                [self retrieveComparativeStudy: study select: YES open: NO];
            }
            else
            {
                [self openMetalViewerForDatabaseObject:item];
            }
        }
        else
        {
            [self querySelectedStudy:self];
        }
    }
}

- (BOOL)outlineView:(NSOutlineView *)outlineView shouldEditTableColumn:(NSTableColumn *)tableColumn item:(id)item
{
    return outlineView == databaseOutline && [[tableColumn identifier] hasPrefix:@"comment"] &&
        [self canEditDatabaseOutlineItem:item column:[tableColumn identifier]];
}

- (IBAction) displayImagesOfSeries: (id) sender
{
    NSMutableArray *dicomFiles = [NSMutableArray array];
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
    {
        if( [matrixViewArray count] > [[oMatrix selectedCell] tag])
        {
            NSManagedObject		*curObj = [matrixViewArray objectAtIndex: [[oMatrix selectedCell] tag]];
            
            if( [[curObj valueForKey:@"type"] isEqualToString:@"Image"])
            {
                [self filesForDatabaseMatrixSelection: dicomFiles];
                
                if( [databaseOutline isItemExpanded: [curObj valueForKeyPath:@"series.study"]])
                    [databaseOutline collapseItem: [curObj valueForKeyPath:@"series.study"]];
                
            }
            else
            {
                [self filesForDatabaseMatrixSelection: dicomFiles];
                [self findAndSelectFile:nil image:[dicomFiles objectAtIndex: 0] shouldExpand:YES];
            }
        }
    }
}

-(BOOL) findAndSelectFile: (NSString*) path image: (DicomImage*) curImage shouldExpand: (BOOL) expand
{
    return [self findAndSelectFile: (NSString*) path image: (DicomImage*) curImage shouldExpand: (BOOL) expand extendingSelection: NO];
}

-(BOOL) findAndSelectFile: (NSString*) path image: (DicomImage*) curImage shouldExpand: (BOOL) expand extendingSelection: (BOOL) extendingSelection
{
    if( curImage == nil)
    {
        BOOL isDirectory;
        
        if([[NSFileManager defaultManager] fileExistsAtPath: path isDirectory: &isDirectory])     // A directory
        {
            DicomFile *curFile = nil;
            
            @try
            {
                if( isDirectory == YES)
                {
                    BOOL go = YES;
                    NSString *pathname, *aPath = path;
                    NSDirectoryEnumerator *enumer = [[NSFileManager defaultManager] enumeratorAtPath:aPath];
                    
                    while( (pathname = [enumer nextObject]) && go == YES)
                    {
                        NSString * itemPath = [aPath stringByAppendingPathComponent:pathname];
                        id fileType = [[enumer fileAttributes] objectForKey:NSFileType];
                        
                        if ([fileType isEqual:NSFileTypeRegular])
                        {
                            
                            if( [[itemPath lastPathComponent] characterAtIndex: 0] != '.')
                                curFile = [[DicomFile alloc] init: itemPath];
                            
                            if( curFile) go = NO;
                        }
                    }
                }
                else curFile = [[DicomFile alloc] init: path];
            }
            @catch ( NSException *e)
            {
                N2LogExceptionWithStackTrace(e);
                curFile = nil;
            }
            
            //We have first to find the image object from the path
            
            NSError *error = nil;
            NSUInteger index;
            
            if( curFile)
            {
                NSManagedObject	*study, *seriesTable;
                NSManagedObjectContext *context = self.database.managedObjectContext;
                
                NSFetchRequest *dbRequest = [[[NSFetchRequest alloc] init] autorelease];
                [dbRequest setEntity: [[self.database.managedObjectModel entitiesByName] objectForKey:@"Study"]];
                [dbRequest setPredicate: [NSPredicate predicateWithValue:YES]];
                
                @try
                {
                    error = nil;
                    NSArray *studiesArray = [context executeFetchRequest:dbRequest error:&error];
                    
                    index = [[studiesArray  valueForKey:@"studyInstanceUID"] indexOfObject:[curFile elementForKey: @"studyID"]];
                    if( index != NSNotFound)
                    {
                        study = [studiesArray objectAtIndex: index];
                        NSArray		*seriesArray = [[study valueForKey:@"series"] allObjects];
                        index = [[seriesArray valueForKey:@"seriesInstanceUID"] indexOfObject:[curFile elementForKey: @"seriesID"]];
                        if( index != NSNotFound)
                        {
                            seriesTable = [seriesArray objectAtIndex: index];
                            NSArray		*imagesArray = [[seriesTable valueForKey:@"images"] allObjects] ;
                            index = [[imagesArray valueForKey:@"sopInstanceUID"] indexOfObject:[curFile elementForKey: @"SOPUID"]];
                            if( index != NSNotFound) curImage = [imagesArray objectAtIndex: index];
                        }
                    }
                }
                @catch (NSException * e)
                {
                    N2LogExceptionWithStackTrace(e);
                }
                
                [curFile release];
                
            }
        }
    }
    
    NSManagedObject	*study = curImage.series.study;
    
    NSInteger index = [outlineViewArray indexOfObject: study];
    
    if( index != NSNotFound)
    {
        if( expand) // || [databaseOutline isItemExpanded: study])
        {
            [databaseOutline expandItem: study];
            
            if( [databaseOutline rowForItem: [curImage valueForKey:@"series"]] != [databaseOutline selectedRow])
            {
                [databaseOutline selectRowIndexes: [NSIndexSet indexSetWithIndex: [databaseOutline rowForItem: [curImage valueForKey:@"series"]]] byExtendingSelection: extendingSelection];
                [databaseOutline scrollRowToVisible: [databaseOutline selectedRow]];
            }
        }
        else
        {
            if( [databaseOutline rowForItem: study] != [databaseOutline selectedRow])
            {
                [databaseOutline selectRowIndexes: [NSIndexSet indexSetWithIndex: [databaseOutline rowForItem: study]] byExtendingSelection: extendingSelection];
                [databaseOutline scrollRowToVisible: [databaseOutline selectedRow]];
            }
            
            if( [[oMatrix selectedCell] representedObject] == [((NSManagedObject *) curImage.series) objectID])
                return YES;
            
            for( NSCell *cell in oMatrix.cells)
            {
                if( [cell representedObject] == [((NSManagedObject *) curImage.series) objectID])
                {
                    [oMatrix selectCell: cell];
                    [self matrixPressed: oMatrix];
                    return YES;
                }
            }
            
            NSArray	*seriesArray = [self childrenArray: study];
            
            [self outlineViewSelectionDidChange: nil];
            
            [self matrixDisplayIcons: self];	//Display the icons, if necessary
            
            NSInteger seriesPosition = [seriesArray indexOfObject: [curImage valueForKey:@"series"]];
            
            if( seriesPosition != NSNotFound)
            {
                if( [[oMatrix selectedCell] tag] != seriesPosition)
                {
                    // Select the right thumbnail matrix
                    NSInteger rows, cols; [oMatrix getNumberOfRows:&rows columns:&cols];  if( cols < 1) cols = 1;
                    [oMatrix selectCellAtRow: seriesPosition/cols column: seriesPosition%cols];
                    [self matrixPressed: oMatrix];
                }
                
                return YES;
            }
        }
    }
    
    return NO;
}

- (BOOL) displayStudy: (DicomStudy*) study object:(NSManagedObject*) element command:(NSString*) execute
{
    if( [self selectThisStudy: study])
    {
        if( [execute isEqualToString: @"Open"])
        {
            if( [[element valueForKey: @"type"] isEqualToString: @"Series"])
            {
                [self findAndSelectFile:nil image: [[element valueForKey: @"images"] anyObject] shouldExpand:NO];
                [self databaseOpenStudy: element];
            }
            else if( [[element valueForKey: @"type"] isEqualToString: @"Image"])
            {
                [self findAndSelectFile:nil image: (DicomImage*) element shouldExpand:NO];
                [self databaseOpenStudy: [element valueForKey: @"series"]];
            }
            else
                [browserWindow databaseOpenStudy: element];
        }
        
        return YES;
    }
    
    return NO;
}

- (int) findObject:(NSString*) request table:(NSString*) table execute: (NSString*) execute elements:(NSString**) elements { // __deprecated
    __block int result = -1;
    N2PerformManagedObjectContextBlockAndWait(self.database.managedObjectContext, ^{
        result = [self findObjectOnContextQueue:request table:table execute:execute elements:elements];
    });
    return result;
}

- (int) findObjectOnContextQueue:(NSString*) request table:(NSString*) table execute:(NSString*) execute elements:(NSString**) elements {
    if( elements)
        *elements = nil;
    
    if( !request) return -32;
    if( !table) return -33;
    if( !execute) return -34;
    
    NSError				*error = nil;
    
    NSManagedObject			*element = nil;
    NSArray					*array = nil;
    NSManagedObjectContext	*context = self.database.managedObjectContext;
    
    [[DicomDatabase activeLocalDatabase] initiateImportFilesFromIncomingDirUnlessAlreadyImporting];
    // We cannot call checkIncomingNow, because we currently have the lock for context, and IF a separate checkIncoming thread has started, he is currently waiting for the context lock, and we will wait for the checkIncomingLock...
    
    NSFetchRequest *dbRequest = [[[NSFetchRequest alloc] init] autorelease];
    [dbRequest setEntity: [[self.database.managedObjectModel entitiesByName] objectForKey: table]];
    [dbRequest setPredicate: [NSPredicate predicateWithFormat: request]];
    
    @try
    {
        error = nil;
        array = [context executeFetchRequest:dbRequest error:&error];
        
        if( error)
        {
            return [error code];
        }
        
        if( [array count])
        {
            element = [array objectAtIndex: 0];	// We select the first object
            
            if( [execute isEqualToString: @"Delete"] == NO)
            {
                NSManagedObject	*study = nil;
                
                if( [[element valueForKey: @"type"] isEqualToString: @"Image"]) study = [element valueForKeyPath: @"series.study"];
                else if( [[element valueForKey: @"type"] isEqualToString: @"Series"]) study = [element valueForKey: @"study"];
                else if( [[element valueForKey: @"type"] isEqualToString: @"Study"]) study = element;
                
                if( [[study valueForKey: @"imageSeries"] count] == 0)
                    element = nil;
            }
        }
    }
    
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    if( element)
    {
        if( [execute isEqualToString: @"Select"] || [execute isEqualToString: @"Open"])		// These 2 functions apply only to the first found element
        {
            DicomStudy *study = nil;
            
            if( [[element valueForKey: @"type"] isEqualToString: @"Image"]) study = [element valueForKeyPath: @"series.study"];
            else if( [[element valueForKey: @"type"] isEqualToString: @"Series"]) study = [element valueForKey: @"study"];
            else if( [[element valueForKey: @"type"] isEqualToString: @"Study"]) study = (DicomStudy*)element;
            else NSLog( @"DB selectObject : Unknown table");
            
            BOOL succeed = [self displayStudy: study object: element command: execute];
            
            if( succeed == NO)
                return -1;
        }
        
        // Generate an answer containing the elements
        NSMutableString *a = [NSMutableString stringWithString: @"<value><array><data>"];
        
        for( NSManagedObject *obj in array)
        {
            NSMutableString *c = [NSMutableString stringWithString: @"<value><struct>"];
            
            NSArray *allKeys = [[[[self.database.managedObjectModel entitiesByName] objectForKey: table] attributesByName] allKeys];
            
            for (NSString *keyname in allKeys)
            {
                @try
                {
                    if( [[obj valueForKey: keyname] isKindOfClass:[NSString class]] ||
                       [[obj valueForKey: keyname] isKindOfClass:[NSDate class]] ||
                       [[obj valueForKey: keyname] isKindOfClass:[NSNumber class]])
                    {
                        NSString *value = [[obj valueForKey: keyname] description];
                        value = [(NSString*)CFXMLCreateStringByEscapingEntities(NULL, (CFStringRef)value, NULL)  autorelease];
                        [c appendFormat: @"<member><name>%@</name><value>%@</value></member>", keyname, value];
                    }
                }
                
                @catch (NSException * e)
                {
                    N2LogExceptionWithStackTrace(e);
                }
            }
            
            [c appendString: @"</struct></value>"];
            
            [a appendString: c];
        }
        
        [a appendString: @"</data></array></value>"];
        
        if( elements)
            *elements = a;
        
        if( [execute isEqualToString: @"Delete"])
        {
            @try
            {
                
                for( NSManagedObject *curElement in array)
                {
                    NSManagedObject	*study = nil;
                    
                    if( [[curElement valueForKey: @"type"] isEqualToString: @"Image"]) study = [curElement valueForKeyPath: @"series.study"];
                    else if( [[curElement valueForKey: @"type"] isEqualToString: @"Series"]) study = [curElement valueForKey: @"study"];
                    else if( [[curElement valueForKey: @"type"] isEqualToString: @"Study"]) study = curElement;
                    else NSLog( @"DB selectObject : Unknown table");
                    
                    if( study)
                        [context deleteObject: study];
                }
                
                [_database save:NULL];
            }
            
            @catch (NSException * e)
            {
                N2LogExceptionWithStackTrace(e);
            }
            
        }
        
        return 0;
    }
    
    return -1;
}

- (NSString*) exportDBListOnlySelected:(BOOL) onlySelected
{
    NSIndexSet *rowIndex;
    
    if( onlySelected) rowIndex = [databaseOutline selectedRowIndexes];
    else rowIndex = [NSIndexSet indexSetWithIndexesInRange: NSMakeRange( 0, [databaseOutline numberOfRows])];
    
    NSMutableString	*string = [NSMutableString string];
    NSArray	*columns = [[databaseOutline tableColumns] valueForKey:@"identifier"];
    NSArray	*descriptions = [[databaseOutline tableColumns] valueForKey:@"headerCell"];
    int r;
    
    for( NSInteger x = 0; x < rowIndex.count; x++)
    {
        if( x == 0) r = rowIndex.firstIndex;
        else r = [rowIndex indexGreaterThanIndex: r];
        
        NSManagedObject *aFile = [databaseOutline itemAtRow: r];
        
        if( aFile && [[aFile valueForKey: @"type"] isEqualToString:@"Study"])
        {
            if( [string length])
                [string appendString: @"\r"];
            else // Header
            {
                int i = 0;
                for( NSCell *s in descriptions)
                {
                    @try
                    {
                        [string appendString: [s stringValue]];
                        i++;
                        if( i !=  [columns count])
                            [string appendFormat: @"%c", NSTabCharacter];
                    }
                    @catch ( NSException *e) {
                        N2LogException( e);
                    }
                }
                [string appendString: @"\r"];
            }
            
            int i = 0;
            for( NSString *identifier in columns)
            {
                @try
                {
                    if( [[aFile valueForKey: identifier] description])
                    {
                        NSCell *c = [[databaseOutline.tableColumns objectAtIndex: i] dataCell];
                        
                        if( c.formatter)
                            [string appendString: [c.formatter stringForObjectValue: [aFile valueForKey: identifier]]];
                        else
                            [string appendString: [[aFile valueForKey: identifier] description]];
                    }
                    i++;
                    
                    if( i !=  [columns count])
                        [string appendFormat: @"%c", NSTabCharacter];
                }
                @catch ( NSException *e) {
                    N2LogException( e);
                }
            }
        }
    }
    
    return string;
}


- (IBAction) pasteImageForSourceFile: (NSString*) sourceFile
{
    // If the clipboard contains an image -> generate a SC DICOM file corresponding to the selected patient
    if( [[NSPasteboard generalPasteboard] dataForType: NSPasteboardTypeTIFF])
    {
        NSImage *image = [[[NSImage alloc] initWithData: [[NSPasteboard generalPasteboard] dataForType: NSPasteboardTypeTIFF]] autorelease];
        
        if( sourceFile)
        {
            if( [[NSFileManager defaultManager] fileExistsAtPath: sourceFile] == NO)
                sourceFile = nil;
        }
        
        if( sourceFile == nil)
        {
            NSMutableArray *images = [NSMutableArray array];
            
            if( [[self window] firstResponder] == oMatrix) [self filesForDatabaseMatrixSelection: images];
            else [self filesForDatabaseOutlineSelection: images];
            
            if( [images count])
                sourceFile = [[images objectAtIndex: 0] valueForKey:@"completePath"];
        }
        
        DICOMExport *e = [[[DICOMExport alloc] init] autorelease];
        
        [e setSeriesDescription: [NSString stringWithFormat: NSLocalizedString( @"Clipboard - %@", nil), [BrowserController DateTimeWithSecondsFormat: [NSDate date]]]];
        [e setSeriesNumber: 66532 + [DICOMExport currentTimeSeriesNumberOffset]];
        
        NSBitmapImageRep *rep = (NSBitmapImageRep*) [image bestRepresentationForRect:NSMakeRect(0, 0, image.size.width, image.size.height) context:nil hints:nil];
        
        if ([rep isMemberOfClass: [NSBitmapImageRep class]])
        {
            [e setSourceFile: sourceFile];
            
            int bpp = [rep bitsPerPixel] / [rep samplesPerPixel];
            int spp = [rep samplesPerPixel];
            
            if( [rep bitsPerPixel] == 32 && spp == 3)
            {
                bpp = 8;
                spp = 4;
            }
            
            [e setPixelData: [rep bitmapData] samplesPerPixel: spp bitsPerSample: bpp width:[rep pixelsWide] height:[rep pixelsHigh]];
            
            if( [rep isPlanar])
                NSLog( @"********** BrowserController Paste : Planar is not yet supported....");
            else
            {
                NSString *f = [e writeDCMFile: nil];
                
                if( f)
                {
                    [_database addFilesAtPaths: [NSArray arrayWithObject: f]
                             postNotifications: YES
                                     dicomOnly: YES
                           rereadExistingItems: YES
                             generatedByOsiriX: YES];
                    
                    return;
                }
            }
        }
    }
    
    NSBeep();
}


- (IBAction) paste: (id)sender
{
    [self pasteImageForSourceFile: nil];
}


- (IBAction) copy: (id)sender
{
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    
    [pb declareTypes:[NSArray arrayWithObject:NSPasteboardTypeString] owner:self];
    
    NSString *string;
    
    if( [[databaseOutline selectedRowIndexes] count] == 1)
        string = [[databaseOutline itemAtRow: [databaseOutline selectedRowIndexes].firstIndex] valueForKey: @"name"];
    else
        string = [self exportDBListOnlySelected: YES];
    
    [pb setString: string forType:NSPasteboardTypeString];
}

- (IBAction) saveDBListAs:(id) sender
{
    NSString *list = [self exportDBListOnlySelected: NO];
    
    NSSavePanel *sPanel	= [NSSavePanel savePanel];
    sPanel.allowedContentTypes = HorosContentTypesForFilenameExtensions(@[@"txt"]);
    sPanel.nameFieldStringValue = NSLocalizedString(@"Horos Database List", nil);
    
    [sPanel beginWithCompletionHandler:^(NSInteger result) {
        if (result != NSModalResponseOK)
            return;
        
        [list writeToURL:sPanel.URL atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }];
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

#pragma mark-
#pragma mark Thumbnails Matrix & Preview functions

static BOOL withReset = NO;

- (DCMPix *)previewPix:(int)i
{
    @synchronized( previewPixThumbnails)
    {
        return [previewPix objectAtIndex:i];
    }
    
    return nil;
}

- (void) initAnimationSlider
{
    BOOL	animate = NO;
    long	noOfImages = 0;
    
    NSButtonCell    *cell = [oMatrix selectedCell];
    
    if( cell)
    {
        if( [cell tag] >= [matrixViewArray count])
        {
            [oMatrix selectCellWithTag: 0];
            cell = [oMatrix selectedCell];
        }
        
        
        
        
        
        NSManagedObject *aFile = [databaseOutline itemAtRow:[databaseOutline selectedRow]];
        id selectedMatrixObject = [cell tag] < [matrixViewArray count]
            ? [matrixViewArray objectAtIndex:[cell tag]]
            : nil;
        BOOL selectedSegmentation = [self isDICOMSegmentationSeries:aFile]
            || [self isDICOMSegmentationSeries:selectedMatrixObject];

        if (selectedSegmentation)
        {
            // DICOM SEG is represented as one database artifact, not as an
            // animatable stack of its individual mask frames.
        }
        else if ([[aFile valueForKey:@"type"] isEqualToString:@"Series"] &&
            [[[aFile valueForKey:@"images"] allObjects] count] == 1 &&
            [[[[[aFile valueForKey:@"images"] allObjects] objectAtIndex:0] valueForKey:@"numberOfFrames"] intValue] > 1)
        {
            noOfImages = [[[[[aFile valueForKey:@"images"] allObjects] objectAtIndex:0] valueForKey:@"numberOfFrames"] intValue];
            animate = YES;
        }
        else if([[aFile valueForKey:@"type"] isEqualToString:@"Series"] && [[[aFile valueForKey:@"images"] allObjects] count] > 1)
        {
            noOfImages = [[[aFile valueForKey:@"images"] allObjects] count];
            animate = YES;
        }
        else if([[aFile valueForKey:@"type"] isEqualToString:@"Study"])
        {
            
            NSArray *images = matrixViewArray.count? [self imagesArray: [matrixViewArray objectAtIndex: [cell tag]]] : nil;
            
            if( [images count])
            {
                if( [images count] > 1) noOfImages = [images count];
                else noOfImages = [[[images objectAtIndex:0] valueForKey:@"numberOfFrames"] intValue];
                
                if( [images count] > 1)
                {
                    animate = YES;
                }
                else if( noOfImages > 1)	// It's a multi-frame single image
                {
                    animate = YES;
                }
            }
            if( images == nil)
            {
                [self outlineViewRefresh];
                [self refreshMatrix: self];
                return;
            }
        }
        
        if( animate == NO)
        {
            [animationSlider setEnabled:NO];
            [animationSlider setNumberOfTickMarks:0];
            [animationSlider setMaxValue:0];
            [animationSlider setIntValue:0];
        }
        else if( [animationSlider isEnabled] == NO)
        {
            [animationSlider setEnabled:YES];
            [animationSlider setMaxValue: noOfImages-1];
            [animationSlider setNumberOfTickMarks: noOfImages];
            [animationSlider setIntValue:0];	//noOfImages/2
        }
    }
    else
    {
        [animationSlider setEnabled:NO];
        [animationSlider setNumberOfTickMarks:0];
        [animationSlider setMaxValue:0];
        [animationSlider setIntValue:0];
    }

    withReset = YES;
    [self previewSliderAction: animationSlider];
    withReset = NO;
}

- (void) previewSliderAction:(id) sender
{
    BOOL	animate = NO;
    long	noOfImages = 0;
    
    NSButtonCell *cell = [oMatrix selectedCell];
    if( cell && dontUpdatePreviewPane == NO)
    {
        if( [cell isEnabled])
        {
            if( [cell tag] >= [matrixViewArray count]) return;
            
            NSManagedObject *aFile = [databaseOutline itemAtRow:[databaseOutline selectedRow]];
            id selectedMatrixObject = [matrixViewArray objectAtIndex:[cell tag]];
            if( [self isDICOMSegmentationSeries:aFile] ||
                [self isDICOMSegmentationSeries:selectedMatrixObject])
            {
                [imageView setPixels:nil files:nil rois:nil firstImage:0 level:0 reset:YES];
                return;
            }

            if ([[aFile valueForKey:@"type"] isEqualToString:@"Series"] &&
                [[[aFile valueForKey:@"images"] allObjects] count] == 1 &&
                [[[[[aFile valueForKey:@"images"] allObjects] objectAtIndex:0] valueForKey:@"numberOfFrames"] intValue] > 1) // multi frame image that is directly selected
            {
                NSManagedObject* image = [[[aFile valueForKey:@"images"] allObjects] objectAtIndex:0];
                
                noOfImages = [[image valueForKey:@"numberOfFrames"] intValue];
                animate = YES;
                
                DCMPix *dcmPix = nil;
                
                if( dcmPix == nil)
                    dcmPix = [[DCMPix alloc] initWithPath: [image valueForKey:@"completePath"] :[animationSlider intValue] :noOfImages :nil :[animationSlider intValue] :[[image valueForKeyPath:@"series.id"] intValue] isBonjour:![_database isLocal] imageObj:image];
                
                if( dcmPix)
                {
                    float   wl, ww;
                    
                    [imageView getWLWW:&wl :&ww];
                    
                    @synchronized( previewPixThumbnails)
                    {
                        [previewPix replaceObjectAtIndex:[cell tag] withObject:(id) dcmPix];
                    }
                    
                    [dcmPix release];
                    
                    [imageView setIndex:[cell tag]];
                    [imageView setDisplayedImageIndex:[animationSlider intValue] totalCount:noOfImages];
                }
            }
            else if( [[aFile valueForKey:@"type"] isEqualToString:@"Study"] || ([[aFile valueForKey:@"type"] isEqualToString:@"Series"] && [[[aFile valueForKey:@"images"] allObjects] count] > 1))
            {
                NSArray *images;
                
                if( [[aFile valueForKey:@"type"] isEqualToString:@"Study"])
                    images = [self imagesArray: [matrixViewArray objectAtIndex: [cell tag]]];
                else
                {
                    images = [self imagesArray: aFile];
                    if( sender)
                    {
                        [oMatrix selectCellWithTag: [animationSlider intValue]];
                        cell = [oMatrix selectedCell];
                        if( cell == nil || [cell tag] >= [matrixViewArray count])
                            return;
                    }
                }
                
                if( [images count])
                {
                    if( [images count] > 1) noOfImages = [images count];
                    else noOfImages = [[[images objectAtIndex:0] valueForKey:@"numberOfFrames"] intValue];
                    
                    if( [images count] > 1 || noOfImages == 1)
                    {
                        animate = YES;
                        
                        if( [animationSlider intValue] >= [images count]) return;
                        
                        DicomImage *imageObj = [images objectAtIndex: [animationSlider intValue]];

                        DCMPix *dcmPix = nil;

                        if( dcmPix == nil)
                            dcmPix = [[DCMPix alloc] initWithPath: [imageObj valueForKey:@"completePath"] :[animationSlider intValue] :[images count] :nil :[[imageObj valueForKey: @"frameID"] intValue] :[[imageObj valueForKeyPath:@"series.id"] intValue] isBonjour:![_database isLocal] imageObj: imageObj];

                        if( dcmPix)
                        {
                            float   wl, ww;

                            [imageView getWLWW:&wl :&ww];

                            @synchronized( previewPixThumbnails)
                            {
                                DCMPix *previousDcmPix = [[previewPix objectAtIndex: [cell tag]] retain];	// To allow the cached system in DCMPix to avoid reloading

                                [previewPix replaceObjectAtIndex:[cell tag] withObject:(id) dcmPix];

                                [dcmPix release];

                                @try
                                {
                                    for( DCMPix *p in previewPix)
                                    {
                                        if( p != dcmPix)
                                        {
                                            [p kill8bitsImage];
                                            [p revert: NO];
                                        }
                                    }
                                }
                                @catch (NSException *e) {}

                                [previousDcmPix release];
                            }
                        }

                        if( withReset) [imageView setIndexWithReset:[cell tag] :YES];
                        else [imageView setIndex:[cell tag]];
                        [imageView setDisplayedImageIndex:[animationSlider intValue] totalCount:[images count]];
                    }
                    else if( noOfImages > 1)	// It's a multi-frame single image
                    {
                        animate = YES;

                        DCMPix *dcmPix = nil;

                        if( dcmPix == nil)
                            dcmPix = [[DCMPix alloc] initWithPath: [[images objectAtIndex: 0] valueForKey:@"completePath"] :[animationSlider intValue] :noOfImages :nil :[animationSlider intValue] :[[[images objectAtIndex: 0] valueForKeyPath:@"series.id"] intValue] isBonjour:![_database isLocal] imageObj:[images objectAtIndex: 0]];

                        if( dcmPix)
                        {
                            float   wl, ww;

                            [imageView getWLWW:&wl :&ww];

                            @synchronized( previewPixThumbnails)
                            {
                                DCMPix *previousDcmPix = [[previewPix objectAtIndex: [cell tag]] retain];	// To allow the cached system in DCMPix to avoid reloading

                                [previewPix replaceObjectAtIndex:[cell tag] withObject:(id) dcmPix];
                                [dcmPix release];

                                @try
                                {
                                    for( DCMPix *p in previewPix)
                                    {
                                        if( p != dcmPix)
                                        {
                                            [p kill8bitsImage];
                                            [p revert: NO];
                                        }
                                    }
                                }
                                @catch (NSException *e) {}

                                [previousDcmPix release];
                            }
                        }

                        if( withReset) [imageView setIndexWithReset:[cell tag] :YES];
                        else [imageView setIndex:[cell tag]];
                        [imageView setDisplayedImageIndex:[animationSlider intValue] totalCount:noOfImages];
                    }
                }
            }
        }
    }
}


- (void)scrollWheel: (NSEvent *)theEvent
{
    static float preciseScrollAccumulator = 0;
    float reverseScrollWheel;
    float deltaY = [theEvent deltaY];
    float scrollScale = 2.5f;
    BOOL preciseScrolling = NO;

    preciseScrolling = [theEvent hasPreciseScrollingDeltas];
    if( preciseScrolling)
    {
        deltaY = [theEvent scrollingDeltaY];
        scrollScale = 8.0f;
    }
    else
        deltaY = [theEvent scrollingDeltaY];
    
    if ([[NSUserDefaults standardUserDefaults] boolForKey: @"Scroll Wheel Reversed"])
        reverseScrollWheel = -1.0;
    else
        reverseScrollWheel = 1.0;
    
    float change = reverseScrollWheel * deltaY / scrollScale;
    
    if( deltaY == 0)
        return;
    
    int maxValue = [animationSlider maxValue];
    if( maxValue < 1)
        return;

    int	pos = [animationSlider intValue];
    int step = 0;
    
    if( preciseScrolling)
    {
        if( (preciseScrollAccumulator > 0 && change < 0) || (preciseScrollAccumulator < 0 && change > 0))
            preciseScrollAccumulator = 0;

        preciseScrollAccumulator += change;

        if( fabs( preciseScrollAccumulator) < 1.0f)
            return;

        if( preciseScrollAccumulator > 0)
            step = floor( preciseScrollAccumulator);
        else
            step = ceil( preciseScrollAccumulator);

        preciseScrollAccumulator -= step;
    }
    else
    {
        preciseScrollAccumulator = 0;

        if( change > 0)
        {
            change = ceil( change);
            if( change < 1)
                change = 1;
        }
        else
        {
            change = floor( change);
            if( change > -1)
                change = -1;
        }

        step = change;
    }

    if( step == 0)
        return;

    pos += step;

    if( pos > maxValue) pos = maxValue;
    if( pos < 0) pos = 0;
    
    [animationSlider setIntValue: pos];
    [self previewSliderAction: animationSlider];
}

- (IBAction) matrixPressed: (id)sender
{
    id theCell = [sender selectedCell];
    int index;
    
    [self.window makeFirstResponder: oMatrix];
    
    if( [theCell tag] >= 0)
    {
        NSManagedObject *dcmFile = [databaseOutline itemAtRow:[databaseOutline selectedRow]];
        
        
        
        if( [[dcmFile valueForKey:@"type"] isEqualToString: @"Series"] && [[[dcmFile valueForKey:@"images"] allObjects] count] > 1)
        {
            [animationSlider setIntValue: [theCell tag]];
            [self previewSliderAction: nil];
            
            // ******************************
            
            return;
        }
    }
    
    
    [animationSlider setEnabled:NO];
    [animationSlider setNumberOfTickMarks:0];
    [animationSlider setMaxValue:0];
    [animationSlider setIntValue:0];
    
    if( [theCell tag] >= 0)
    {
        NSManagedObject *dcmFile = [databaseOutline itemAtRow:[databaseOutline selectedRow]];
        
        if (dcmFile)
        {
        }
        
        if( [[dcmFile valueForKey:@"type"] isEqualToString: @"Study"] == NO)
        {
            index = [theCell tag];
            [imageView setIndex: index];
        }
        
        [self initAnimationSlider];
    }
    
    [self resetROIsAndKeysButton];
}

- (IBAction) matrixDoublePressed:(id)sender
{
    id  theCell = [oMatrix selectedCell];
    
    if( [theCell tag] >= 0)
    {
        [self openMetalViewer: [[oMatrix menu] itemAtIndex:0]];
    }
}

-(void) matrixInit:(long) noOfImages
{
    @synchronized( previewPixThumbnails)
    {
        [previewPix release]; previewPix = nil;
        previewPix = [[NSMutableArray alloc] init];
        
        [previewPixThumbnails removeAllObjects];
    }
    
    @synchronized( self)
    {
        setDCMDone = NO;
        loadPreviewIndex = 0;
        
        [self previewMatrixScrollViewFrameDidChange: nil];
        
        NSInteger rows, columns;
        [oMatrix getNumberOfRows:&rows columns:&columns];  if( columns < 1) columns = 1;
        
        for( long i=0; i < rows*columns; i++)
        {
            NSButtonCell* cell = [oMatrix cellAtRow:i/columns column:i%columns];
            cell.tag = i;
            [cell setTransparent:(i>=noOfImages)];
            [cell setEnabled:NO];
            [cell setFont:[NSFont systemFontOfSize: [self fontSize: @"dbMatrixFont"]]];
            [cell setImagePosition: NSImageBelow];
            cell.title = NSLocalizedString(@"loading...", nil);
            cell.image = nil;
            cell.bezelStyle = NSBezelStyleShadowlessSquare;
        }
        
        [imageView setPixels:nil files:nil rois:nil firstImage:0 level:0 reset:YES];
    }
}

- (void) matrixNewIcon:(long) index :(NSManagedObject*)curFile
{
    {
        long i = index;
        NSImage *img = nil;
        
        if( curFile == nil)
        {
            [oMatrix setNeedsDisplay:YES];
            return;
        }
        
        @synchronized( previewPixThumbnails)
        {
            if( i >= [previewPix count]) return;
            if( i >= [previewPixThumbnails count]) return;
            
            img = [[previewPixThumbnails objectAtIndex: i] retain];
            if( img == nil) NSLog( @"Error: [previewPixThumbnails objectAtIndex: i] == nil");
        }
        
        @try
        {
            NSString *modality, *seriesSOPClassUID, *fileType;
            
            if( [[curFile valueForKey:@"type"] isEqualToString:@"Image"])
            {
                modality = [curFile valueForKey: @"modality"];
                seriesSOPClassUID = [curFile valueForKeyPath: @"series.seriesSOPClassUID"];
                fileType = [curFile valueForKey: @"fileType"];
            }
            else	// Series
            {
                seriesSOPClassUID = [curFile valueForKey: @"seriesSOPClassUID"];
                
                DicomImage *im = [[curFile valueForKey:@"images"] anyObject];
                modality = [im valueForKey: @"modality"];
                fileType = [im valueForKey: @"fileType"];
                
                if( img != notFoundImage)
                {
                    if( [curFile valueForKey:@"thumbnail"] == nil)
                    {
                        if( [[NSUserDefaults standardUserDefaults] boolForKey:@"StoreThumbnailsInDB"])
                        {
                            NSData *data = [BrowserController produceJPEGThumbnail: img];
                            [curFile setValue: data forKey:@"thumbnail"];
                        }
                    }
                }
            }
            
            if( img || [modality  hasPrefix: @"RT"])
            {
                NSInteger rows, cols; [oMatrix getNumberOfRows:&rows columns:&cols]; if( cols < 1) cols = 1;
                NSButtonCell* cell = [oMatrix cellAtRow:i/cols column:i%cols];
                
                [cell setLineBreakMode: NSLineBreakByCharWrapping];
                [cell setFont:[NSFont systemFontOfSize: [self fontSize: @"dbMatrixFont"]]];
                
                [cell setRepresentedObject: [curFile objectID]];

                [cell setImagePosition: NSImageBelow];
                [cell setTransparent:NO];
                [cell setEnabled:YES];

                [cell setButtonType:NSButtonTypePushOnPushOff];
                [cell setBezelStyle:NSBezelStyleShadowlessSquare];
                [cell setImageScaling:NSImageScaleProportionallyDown];
                [cell setBordered:YES];
                
                [cell setAction: @selector(matrixPressed:)];
                
                if ( [modality isEqualToString: @"RTSTRUCT"])
                {
                    [[contextualRT itemAtIndex: 0] setAction:@selector(createROIsFromRTSTRUCT:)];
                    [cell setMenu: contextualRT];
                }
                else
                    [cell setMenu: contextual];
                
                NSString *name = [curFile valueForKey:@"name"];
                
                if( name == nil)
                    name = @"";
                
                if( name.length > 18)
                {
                    [cell setFont:[NSFont systemFontOfSize: [self fontSize: @"dbSmallMatrixFont"]]];
                    name = [name stringByTruncatingToLength: 36]; // 2 lines
                }
                
                if( name.length == 0)
                    name = modality;
                
                if ( [modality hasPrefix: @"RT"])
                {
                    [cell setTitle: [NSString stringWithFormat: @"%@\r%@", name, modality]];
                }
                else if ([fileType isEqualToString: @"DICOMMPEG2"])
                {
                    long count = [[curFile valueForKey:@"noFiles"] intValue];
                    [cell setTitle:[NSString stringWithFormat: NSLocalizedString(@"MPEG-2 Series\r%@\r%ld Images", nil), name, count]];
                    img = [[NSImage alloc] initWithContentsOfFile:[[NSBundle mainBundle] pathForImageResource:@"mpeg2"]];
                }
                else if( [[curFile valueForKey:@"type"] isEqualToString: @"Series"])
                {
                    int count = [[curFile valueForKey:@"noFiles"] intValue];
                    NSString *singleType = nil, *pluralType = nil;
                    
                    if( [DCMAbstractSyntaxUID isStructuredReport: seriesSOPClassUID] || [DCMAbstractSyntaxUID isPDF: seriesSOPClassUID])
                    {
                        if( count <= 1 && [[[[curFile valueForKey:@"images"] anyObject] valueForKey:@"numberOfFrames"] intValue] >= 1)
                            count = [[[[curFile valueForKey:@"images"] anyObject] valueForKey:@"numberOfFrames"] intValue];
                        
                        singleType = NSLocalizedString(@"Page", nil);
                        pluralType = NSLocalizedString(@"Pages", nil);
                    }
                    else if( count == 1 && [[[[curFile valueForKey:@"images"] anyObject] valueForKey:@"numberOfFrames"] intValue] > 1)
                    {
                        count = [[[[curFile valueForKey:@"images"] anyObject] valueForKey:@"numberOfFrames"] intValue];
                        singleType = NSLocalizedString(@"Frame", nil);
                        pluralType = NSLocalizedString(@"Frames", nil);
                    }
                    else if( count == 0)
                    {
                        count = [[curFile valueForKey: @"rawNoFiles"] intValue];
                        if( count <= 1 && [[[[curFile valueForKey:@"images"] anyObject] valueForKey:@"numberOfFrames"] intValue] >= 1)
                            count = [[[[curFile valueForKey:@"images"] anyObject] valueForKey:@"numberOfFrames"] intValue];
                        
                        singleType = NSLocalizedString(@"Object", nil);
                        pluralType = NSLocalizedString(@"Objects", nil);
                    }
                    else
                    {
                        singleType = NSLocalizedString(@"Image", nil);
                        pluralType = NSLocalizedString(@"Images", nil);
                    }
                    
                    [cell setTitle:[NSString stringWithFormat: @"%@\r%@", name, N2LocalizedSingularPluralCount(count, singleType, pluralType)]];
                }
                else if( [[curFile valueForKey:@"type"] isEqualToString: @"Image"])
                {
                    if( [DCMAbstractSyntaxUID isStructuredReport: seriesSOPClassUID] || [DCMAbstractSyntaxUID isPDF: seriesSOPClassUID])
                        [cell setTitle:[NSString stringWithFormat:NSLocalizedString(@"Page %ld", nil), (long)i+1]];
                    else if( [[curFile valueForKey: @"sliceLocation"] floatValue])
                        [cell setTitle:[NSString stringWithFormat:NSLocalizedString(@"Image %ld\r%.2f", nil), (long)i+1, [[curFile valueForKey: @"sliceLocation"] floatValue]]];
                    else
                        [cell setTitle:[NSString stringWithFormat:NSLocalizedString(@"Image %ld", nil), (long)i+1]];
                }
                
                [cell setButtonType:NSButtonTypePushOnPushOff];
                
                if( [[[[NSUserDefaults standardUserDefaults] persistentDomainForName: @"com.apple.CoreGraphics"] objectForKey: @"DisplayUseInvertedPolarity"] boolValue])
                {
                    NSImage *ii = [img imageInverted];
                    
                    [img release];
                    img = [ii retain];
                }
                
                [cell setHighlightsBy:NSNoCellMask]; // don't show highlight
                switch( [[NSUserDefaults standardUserDefaults] integerForKey: @"dbFontSize"])
                {
                    case -1:
                        [cell setImage: [img imageByScalingProportionallyUsingNSImage: 0.6]];
                        break;
                    case 0:
                        [cell setImage: img];
                        break;
                    case 1:
                        [cell setImage: [img imageByScalingProportionallyUsingNSImage: 1.3]];
                        break;
                }
                
                if( setDCMDone == NO)
                {
                    NSIndexSet  *index = [databaseOutline selectedRowIndexes];
                    if( [index count] >= 1)
                    {
                        NSManagedObject* aFile = [databaseOutline itemAtRow:[index firstIndex]];
                        NSInteger selectedTag = [[oMatrix selectedCell] tag];
                        id selectedMatrixObject = selectedTag >= 0 && selectedTag < [matrixViewArray count]
                            ? [matrixViewArray objectAtIndex:selectedTag]
                            : nil;

                        if( [self isDICOMSegmentationSeries:aFile] ||
                            [self isDICOMSegmentationSeries:selectedMatrixObject])
                        {
                            [imageView setPixels:nil files:nil rois:nil firstImage:0 level:0 reset:YES];
                        }
                        else
                        {
                            @synchronized( previewPixThumbnails)
                            {
                                [imageView setPixels:previewPix files:[self imagesArray: aFile preferredObject: oAny] rois:nil firstImage:selectedTag level:'i' reset:YES];
                            }
                        }
                        
                        [imageView setStringID:@"previewDatabase"];
                        setDCMDone = YES;
                    }
                }
            }
            else
            {  // Show Error Button
                NSInteger rows, cols; [oMatrix getNumberOfRows:&rows columns:&cols];  if( cols < 1) cols = 1;
                NSButtonCell* cell = [oMatrix cellAtRow:i/cols column:i%cols];
                
                [cell setLineBreakMode: NSLineBreakByCharWrapping];
                [cell setFont:[NSFont systemFontOfSize: [self fontSize: @"dbMatrixFont"]]];
                
                [cell setRepresentedObject: nil];
                
                [cell setImagePosition: NSImageBelow];
                [cell setTransparent:NO];
                [cell setEnabled:NO];
                
                [cell setButtonType:NSButtonTypePushOnPushOff];
                [cell setBezelStyle:NSBezelStyleShadowlessSquare];
                [cell setImageScaling:NSImageScaleProportionallyDown];
                [cell setBordered:YES];
                
                [oMatrix setToolTip: NSLocalizedString(@"File not readable", nil) forCell:cell];
                [cell setTitle: NSLocalizedString(@"File not readable", nil)];
                [cell setImage:nil];
                [cell setTag:i];
            }
        }
        @catch( NSException *ne)
        {
            if (![[ne name] isEqualToString:NSObjectInaccessibleException])
                N2LogExceptionWithStackTrace(ne);
        }
        @finally
        {
        }
        
        [img release];
    }
    [oMatrix setNeedsDisplay:YES];
}

- (void) pdfPreview:(id)sender
{
    [self matrixPressed:sender];
    @try
    {
        NSInteger index = [[sender selectedCell] tag];
        if (index < 0 || index >= matrixViewArray.count)
            return;
        NSManagedObject *curObj = [matrixViewArray objectAtIndex:index];
        if( [[curObj valueForKey:@"type"] isEqualToString: @"Series"])
            curObj = [[self childrenArray: curObj] firstObject];
        if (![curObj isKindOfClass:[DicomImage class]])
            return;
        NSString *path = [self temporaryPDFForImage:(DicomImage *)curObj];
        if (path)
            [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:path]];
    }
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
    }
}

- (void)matrixDisplayIcons:(id) sender
{
    if( _database == nil) return;
    if( [[AppController sharedAppController] isSessionInactive] || waitForRunningProcess) return;
    
    @try
    {
        @synchronized( previewPixThumbnails)
        {
            if ([previewPix count] && loadPreviewIndex < [previewPix count])
            {
                long i;
                for( i = 0; i < [previewPix count]; i++)
                {
                    NSInteger rows, cols; [oMatrix getNumberOfRows:&rows columns:&cols];  if( cols < 1) cols = 1;
                    NSButtonCell* cell = [oMatrix cellAtRow:i/cols column:i%cols];
                    
                    if( [cell isEnabled] == NO)
                    {
                        if( i < [previewPix count])
                        {
                            if( [previewPix objectAtIndex: i] != nil)
                            {
                                if( i < [matrixViewArray count])
                                {
                                    [self matrixNewIcon:i :[matrixViewArray objectAtIndex: i]];
                                }
                            }
                        }
                    }
                }
                
                if( [oMatrix selectedCell] == 0)
                {
                    if( [matrixViewArray count] > 0)
                        [oMatrix selectCellWithTag: 0];
                }
                
                if( loadPreviewIndex == 0)
                    [self initAnimationSlider];
                
                loadPreviewIndex = i;
                [imageView refreshMetalPixListIfNeeded];
            }
        }
    }
    
    @catch( NSException *ne)
    {
        N2LogExceptionWithStackTrace(ne);
    }
}

+(NSData*)produceJPEGThumbnail:(NSImage*)image
{
    return [image JPEGRepresentationWithQuality:0.3];
}

- (void) buildThumbnail:(DicomSeries*)series
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    
    [series thumbnail];
    
    [pool release];
}

- (IBAction) buildAllThumbnails:(id) sender
{
    if( [DCMPix isRunOsiriXInProtectedModeActivated]) return;
    if( [[NSUserDefaults standardUserDefaults] boolForKey:@"StoreThumbnailsInDB"] == NO) return;
    
    NSManagedObjectContext *context = self.database.managedObjectContext;
    NSManagedObjectModel *model = self.database.managedObjectModel;
    
    NSString *recoveryPath = [[[[BrowserController currentBrowser] database] baseDirPath] stringByAppendingPathComponent:@"ThumbnailPath"];
    if( [[NSFileManager defaultManager] fileExistsAtPath: recoveryPath])
    {
        [self outlineViewRefresh];
        [self refreshMatrix: self];
        NSString *uri = [NSString stringWithContentsOfFile:recoveryPath usedEncoding:NULL error:NULL];
        
        [[NSFileManager defaultManager] removeItemAtPath: recoveryPath error:NULL];
        
        NSManagedObject *studyObject = nil;
        
        @try
        {
            studyObject = [context existingObjectWithID: [[context persistentStoreCoordinator] managedObjectIDForURIRepresentation: [NSURL URLWithString: uri]] error: nil];
        }
        
        @catch( NSException *ne)
        {
            N2LogExceptionWithStackTrace(ne);
        }
        
        if( studyObject)
        {
            int r;
            
            if( [[NSUserDefaults standardUserDefaults] boolForKey: @"hideListenerError"])
                r = HorosAlertResponseFirstButton;
            else
                r = HorosPresentAlert( NSLocalizedString(@"Corrupted files", nil), NSLocalizedString(@"A corrupted study crashed OsiriX:\r\r%@ / %@\r\rThis file will be deleted.\r\rYou can run OsiriX in Protected Mode (shift + option keys at startup) if you have more crashes.\r\rShould I delete this corrupted study? (Highly recommended)", nil), NSLocalizedString(@"OK", nil), NSLocalizedString(@"Cancel", nil), nil, [studyObject valueForKey:@"name"], [studyObject valueForKey:@"studyName"]);
            
            if( r == HorosAlertResponseFirstButton)
            {
                @try
                {
                    [context deleteObject: studyObject];
                    [_database save:NULL];
                }
                
                @catch( NSException *ne)
                {
                    N2LogExceptionWithStackTrace(ne);
                }
                
                [self outlineViewRefresh];
                [self refreshMatrix: self];
            }
        }
        
    }
    
    if( [[NSUserDefaults standardUserDefaults] boolForKey: @"hideListenerError"] == NO)
    {
        DatabaseIsEdited = YES;

        @try
        {
            NSFetchRequest *dbRequest = [[[NSFetchRequest alloc] init] autorelease];
            [dbRequest setEntity: [[model entitiesByName] objectForKey:@"Series"]];
            [dbRequest setPredicate: [NSPredicate predicateWithFormat:@"thumbnail == NIL"]];
            [dbRequest setFetchLimit: 60];

            NSError	*error = nil;
            NSArray *seriesArray = [context executeFetchRequest:dbRequest error:&error];

            int maxSeries = [seriesArray count];
            if( maxSeries > 60) maxSeries = 60;	// We will continue next time...

            for( int i = 0; i < maxSeries; i++)
                [self buildThumbnail: [seriesArray objectAtIndex: i]];

            [_database save:NULL];
        }
        @catch( NSException *ne)
        {
            N2LogExceptionWithStackTrace(ne);
        }
    }
    
    DatabaseIsEdited = NO;
}

- (IBAction) resetWindowsState:(id)sender
{
    NSInteger				x, row;
    @try
    {
        NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
        
        if( [databaseOutline selectedRow] >= 0)
        {
            for( x = 0; x < [selectedRows count] ; x++)
            {
                if( x == 0) row = [selectedRows firstIndex];
                else row = [selectedRows indexGreaterThanIndex: row];
                
                NSManagedObject	*object = [databaseOutline itemAtRow: row];
                
                if( [[object valueForKey:@"type"] isEqualToString: @"Study"])
                {
                    [[self childrenArray: object] setValue:nil forKey:@"rotationAngle"];
                    [[self childrenArray: object] setValue:nil forKey:@"scale"];
                    [[self childrenArray: object] setValue:nil forKey:@"windowLevel"];
                    [[self childrenArray: object] setValue:nil forKey:@"windowWidth"];
                    [[self childrenArray: object] setValue:nil forKey:@"xFlipped"];
                    [[self childrenArray: object] setValue:nil forKey:@"yFlipped"];
                    [[self childrenArray: object] setValue:nil forKey:@"xOffset"];
                    [[self childrenArray: object] setValue:nil forKey:@"yOffset"];
                    [[self childrenArray: object] setValue:nil forKey:@"displayStyle"];
                    
                    [object setValue:nil forKey:@"windowsState"];
                }
                else if( [[object valueForKey:@"type"] isEqualToString: @"Series"])
                {
                    [object setValue:nil forKey:@"rotationAngle"];
                    [object setValue:nil forKey:@"scale"];
                    [object setValue:nil forKey:@"windowLevel"];
                    [object setValue:nil forKey:@"windowWidth"];
                    [object setValue:nil forKey:@"xFlipped"];
                    [object setValue:nil forKey:@"yFlipped"];
                    [object setValue:nil forKey:@"xOffset"];
                    [object setValue:nil forKey:@"yOffset"];
                    [object setValue:nil forKey:@"displayStyle"];
                    
                    [object setValue:nil forKeyPath:@"study.windowsState"];
                }
            }
        }
        
        [_database save:NULL];
    }
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
}

-(IBAction)retrieveSelectedPODStudies:(id) sender
{
    @try
    {
        NSIndexSet* selectedRows = [databaseOutline selectedRowIndexes];
        NSInteger row;
        
        if( [databaseOutline selectedRow] >= 0)
        {
            for (NSInteger x = 0; x < selectedRows.count; x++)
            {
                if (x == 0) row = selectedRows.firstIndex;
                else row = [selectedRows indexGreaterThanIndex:row];
                
                id object = [databaseOutline itemAtRow:row];
                
                if( [object isDistant])
                {
                    // Check to see if already in retrieving mode, if not download it
                    [self retrieveComparativeStudy: object select: NO open: NO showGUI: NO];
                }
            }
        }
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
}

-(IBAction)rebuildThumbnails:(id)sender
{
    @try
    {
        NSIndexSet* selectedRows = [databaseOutline selectedRowIndexes];
        NSInteger row;
        
        if ([databaseOutline selectedRow] >= 0)
            for (NSInteger x = 0; x < selectedRows.count; x++)
            {
                if (x == 0) row = selectedRows.firstIndex;
                else row = [selectedRows indexGreaterThanIndex:row];
                
                NSManagedObject* object = [databaseOutline itemAtRow:row];
                
                if ([[object valueForKey:@"type"] isEqualToString:@"Study"])
                    [[self childrenArray:object] setValue:nil forKey:@"thumbnail"];
                if ([[object valueForKey:@"type"] isEqualToString:@"Series"])
                    [object setValue:nil forKey:@"thumbnail"];
            }
        
        [_database save:NULL];
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
    }
    
    [self refreshMatrix: self];
}

- (void)matrixLoadIcons: (NSDictionary*)dict
{
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    
    if( [NSThread isMainThread] == NO)
        [NSThread currentThread].name = @"matrixLoadIcons";
    
    @try
    {
        NSArray* objectIDs = [dict valueForKey: @"objectIDs"];
        BOOL imageLevel = [[dict valueForKey:@"imageLevel"] boolValue];
        DicomDatabase *idatabase = [dict valueForKey:@"DicomDatabase"];
        id context = [dict valueForKey:@"Context"];
        
        if( [NSThread isMainThread] == NO)
            idatabase = [idatabase independentDatabase]; // INDEPENDANT CONTEXT !
        
        NSMutableArray *tempPreviewPixThumbnails = nil;
        NSMutableArray *tempPreviewPix = nil;
        
        @synchronized( previewPixThumbnails)
        {
            if( [[NSThread currentThread] isCancelled])
                return;
            
            tempPreviewPixThumbnails = [[previewPixThumbnails mutableCopy] autorelease];
            tempPreviewPix = [[previewPix mutableCopy] autorelease];
        }
        
        N2PerformManagedObjectContextBlockAndWait(idatabase.managedObjectContext, ^{
        for (int i = 0; i < objectIDs.count; i++)
        {
            @try
            {
                if( [[NSThread currentThread] isCancelled])
                    break;
                
                if( i != 0)
                {
                    // only do it on a delayed basis
                    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
                    if (now-_timeIntervalOfLastLoadIconsDisplayIcons > 0.5)
                    {
                        _timeIntervalOfLastLoadIconsDisplayIcons = now;
                        @synchronized( previewPixThumbnails)
                        {
                            if( [[NSThread currentThread] isCancelled] == NO)
                            {
                                if( previewPix == context)
                                {
                                    [previewPixThumbnails removeAllObjects];
                                    [previewPixThumbnails addObjectsFromArray: tempPreviewPixThumbnails];
                                    
                                    [previewPix removeAllObjects];
                                    [previewPix addObjectsFromArray: tempPreviewPix];
                                }
                            }
                        }
                        
                        if( [NSThread isMainThread] == NO && [[NSThread currentThread] isCancelled] == NO)
                            [self performSelectorOnMainThread:@selector(matrixDisplayIcons:) withObject:nil waitUntilDone:NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
                    }
                }
                
                DicomImage* image = [idatabase objectWithID:[objectIDs objectAtIndex:i]];
                if (!image) break; // the objects don't exist anymore, the selection has very likely changed after this call
                
                int frame = 0;
                if (image.numberOfFrames.intValue > 1)
                    frame = image.numberOfFrames.intValue/2;
                if (image.frameID) frame = image.frameID.intValue;
                
                DCMPix* dcmPix = nil;
                if (dcmPix == nil)
                    dcmPix = [[[DCMPix alloc] initWithPath:image.completePath :0 :1 :nil :frame :0 isBonjour:![idatabase isLocal] imageObj: image] autorelease];
                
                if (!imageLevel)
                {
                    NSData* dbThmb = image.series.thumbnail;
                    if (dbThmb)
                    {
                        NSImageRep* rep = [[[NSBitmapImageRep alloc] initWithData:dbThmb] autorelease];
                        NSImage* dbIma = [[[NSImage alloc] initWithSize:[rep size]] autorelease];
                        [dbIma addRepresentation:rep];
                        
                        DCMPix *pix = (dcmPix? dcmPix : [[[DCMPix alloc] myinitEmpty] autorelease]);
                        
                        [tempPreviewPixThumbnails replaceObjectAtIndex: i withObject: dbIma];
                        [tempPreviewPix addObject: pix];
                        continue;
                    }
                }
                
                if (dcmPix)
                {
                    if ([DCMAbstractSyntaxUID isStructuredReport:image.series.seriesSOPClassUID] || [DCMAbstractSyntaxUID isPDF:image.series.seriesSOPClassUID])
                    {
                        NSImage *icon = [[NSWorkspace sharedWorkspace] iconForContentType:UTTypePlainText];
                        
                        NSImage *thumbnail = [NSImage imageWithSize:NSMakeSize(THUMBNAILSIZE, THUMBNAILSIZE) flipped:NO drawingHandler:^BOOL(NSRect destinationRect) {
                            [icon drawInRect:destinationRect fromRect:[icon alignmentRect] operation:NSCompositingOperationCopy fraction:1.0];
                            return YES;
                        }];
                        
                        [tempPreviewPixThumbnails replaceObjectAtIndex: i withObject: thumbnail];
                        [tempPreviewPix addObject: dcmPix];
                    }
                    else
                    {
                        NSImage* thumbnail = [dcmPix generateThumbnailImageWithWW:image.series.windowWidth.floatValue WL:image.series.windowLevel.floatValue];
                        [dcmPix revert:NO];	// <- Kill the raw data
                        if (thumbnail == nil || dcmPix.notAbleToLoadImage == YES) thumbnail = notFoundImage;
                        
                        [tempPreviewPixThumbnails replaceObjectAtIndex: i withObject: thumbnail];
                        [tempPreviewPix addObject: dcmPix];
                    }
                    continue;
                }
            }
            @catch (NSException* e)
            {
                N2LogExceptionWithStackTrace(e);
            }
            // successful iterations don't execute this (they continue to the next iteration), this is in case no image has been provided by this iteration (exception, no file, ...)
            
            [tempPreviewPixThumbnails replaceObjectAtIndex: i withObject: notFoundImage];
            [tempPreviewPix addObject: [[[DCMPix alloc] myinitEmpty] autorelease]];
        }
        });
        
        
        @synchronized( previewPixThumbnails)
        {
            if( [[NSThread currentThread] isCancelled] == NO)
            {
                if( previewPix == context)
                {
                    [previewPixThumbnails removeAllObjects];
                    [previewPixThumbnails addObjectsFromArray: tempPreviewPixThumbnails];
                    
                    [previewPix removeAllObjects];
                    [previewPix addObjectsFromArray: tempPreviewPix];
                }
            }
            
            if( [NSThread isMainThread] == NO)
                [self performSelectorOnMainThread:@selector(matrixDisplayIcons:) withObject:nil waitUntilDone:NO modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
            else
                [self matrixDisplayIcons: nil];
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

- (CGFloat)splitView:(NSSplitView*)sender
constrainSplitPosition:(CGFloat)proposedPosition
         ofSubviewAt:(NSInteger)offset
{
    
    if (sender == splitViewVert)
    {
        _splitViewVertDividerRatio = proposedPosition/sender.bounds.size.width;
        
        CGFloat rcs = oMatrix.cellSize.width+oMatrix.intercellSpacing.width;
        
        CGFloat scrollbarWidth = 0;
        if ([thumbnailsScrollView isKindOfClass:[NSScrollView class]])
        {
            NSScroller* scroller = [thumbnailsScrollView verticalScroller];
            if (scroller.scrollerStyle != NSScrollerStyleOverlay)
                if ([thumbnailsScrollView hasVerticalScroller] && ![scroller isHidden])
                    scrollbarWidth = [scroller frame].size.width;
        }
        
        proposedPosition -= scrollbarWidth;
        
        int hcells = MAX(roundf((proposedPosition+oMatrix.intercellSpacing.width)/rcs), 1);
        proposedPosition = rcs*hcells-oMatrix.intercellSpacing.width;
        proposedPosition = MIN(proposedPosition, [sender maxPossiblePositionOfDividerAtIndex:offset]);
        
        proposedPosition += (scrollbarWidth?scrollbarWidth+3:2);
        
        return proposedPosition;
    }
    
    if (sender == splitDrawer)
    {
        proposedPosition = MAX(proposedPosition, [sender minPossiblePositionOfDividerAtIndex:offset]);
        proposedPosition = MIN(proposedPosition, [sender maxPossiblePositionOfDividerAtIndex:offset]);
    }
    
    if (sender == splitComparative)
    {
        proposedPosition = MAX(proposedPosition, [sender minPossiblePositionOfDividerAtIndex:offset]);
        proposedPosition = MIN(proposedPosition, [sender maxPossiblePositionOfDividerAtIndex:offset]);
    }
    
    if ([sender isEqual: bannerSplit])
    {
        return [sender frame].size.height - (banner.image.size.height+3);
    }
    
    if ([sender isEqual: splitAlbums])
    {
        proposedPosition = MAX(proposedPosition, [sender minPossiblePositionOfDividerAtIndex:offset]);
        proposedPosition = MIN(proposedPosition, [sender maxPossiblePositionOfDividerAtIndex:offset]);
    }
    
    return proposedPosition;
}

-(void)observeScrollerStyleDidChangeNotification:(NSNotification*)n {
    NSRect frame = [thumbnailsScrollView.superview bounds];
    if (thumbnailsScrollView.verticalScroller.scrollerStyle == NSScrollerStyleOverlay) {
        frame.origin.x += 2; frame.size.width -= 2;
        [thumbnailsScrollView setFrame:frame];
    } else {
        frame.origin.x += 2; frame.size.width -= 3;
        [thumbnailsScrollView setFrame:frame];
    }
    [splitViewVert resizeSubviewsWithOldSize:[splitViewVert bounds].size];
}

- (void) windowDidChangeScreen:(NSNotification *)aNotification
{
    NSArray<NSScreen *> *screens = [NSScreen screens];
    NSUInteger count = MIN(screens.count, 40);
    for (NSUInteger index = 0; index < count; index++)
        visibleScreenRect[index] = screens[index].visibleFrame;
}

-(void)previewMatrixScrollViewFrameDidChange:(NSNotification*)note
{
    if( matrixViewArray.count == 0)
        return;
    
    NSInteger selectedCellTag = [oMatrix.selectedCell tag];
    
    CGFloat rcs = oMatrix.cellSize.width+oMatrix.intercellSpacing.width;
    
    NSSize size = thumbnailsScrollView.bounds.size;
    size.width += oMatrix.intercellSpacing.width;
    
    if( rcs > 0)
    {
        NSInteger hcells = (NSInteger)roundf(size.width/rcs);
        
        if( hcells > 0)
        {
            NSInteger vcells = ceilf(1.0*matrixViewArray.count/hcells); //MAX(1, (NSInteger)ceilf(1.0*matrixViewArray.count/hcells));
            
            if( vcells < 1)
                vcells = 1;
            
            if( vcells > 0 && hcells > 0)
            {
                [oMatrix renewRows:vcells columns:hcells];
                
                @synchronized( previewPixThumbnails)
                {
                    for (int i = [previewPix count]; i < hcells*vcells; ++i)
                    {
                        NSButtonCell* cell = [oMatrix cellAtRow:i/hcells column:i%hcells];
                        [cell setTransparent:YES];
                        [cell setEnabled:NO];
                    }
                }
                
                [oMatrix sizeToCells];
                [oMatrix selectCellWithTag:selectedCellTag];
            }
        }
    }
}

#pragma mark - NSSplitViewDelegate

-(void)splitView:(NSSplitView*)sender resizeSubviewsWithOldSize:(NSSize)oldSize
{
    
    if (sender == splitDrawer)
    {
        NSView* left = [[sender subviews] objectAtIndex:0];
        NSView* right = [[sender subviews] objectAtIndex:1];
        
        NSRect splitFrame = [sender frame];
        CGFloat dividerThickness = [sender dividerThickness];
        CGFloat availableWidth = splitFrame.size.width - dividerThickness;
        
        NSRect leftFrame = [left frame];
        NSRect rightFrame = [right frame];
        
        leftFrame.size.height = splitFrame.size.height;
        [left setFrame:leftFrame];
        
        if ([splitDrawer isSubviewCollapsed: [[splitDrawer subviews] objectAtIndex:0]] || [left isHidden])
            leftFrame.size.width = 0;
        
        rightFrame.origin.x = leftFrame.origin.x + leftFrame.size.width + dividerThickness;
        rightFrame.size.height = splitFrame.size.height;
        rightFrame.size.width = availableWidth - leftFrame.size.width;
        [right setFrame:rightFrame];
        
        return;
    }
    
    if (sender == splitComparative)
    {
#define MINIMUMSIZEFORCOMPARATIVEDRAWER_HORZ 50
        if( gHorizontalHistory)
        {
            NSView* top = [[sender subviews] objectAtIndex:0];
            NSView* bottom = [[sender subviews] objectAtIndex:1];
            
            NSRect splitFrame = [sender frame];
            CGFloat dividerThickness = [sender dividerThickness];
            CGFloat availableHeight = splitFrame.size.height - dividerThickness;
            
            NSRect topFrame = [top frame];
            NSRect bottomFrame = [bottom frame];
            
            topFrame.origin.x = 0;
            bottomFrame.origin.x = 0;
            
            topFrame.size.height += oldSize.height - splitFrame.size.height;
            bottomFrame.size.height -= oldSize.height - splitFrame.size.height;
            
            if ([splitComparative isSubviewCollapsed: [[splitComparative subviews] objectAtIndex:0]] || [top isHidden])
                bottomFrame.size.height = availableHeight;
            else if( topFrame.size.height < MINIMUMSIZEFORCOMPARATIVEDRAWER_HORZ || availableHeight - bottomFrame.size.height < MINIMUMSIZEFORCOMPARATIVEDRAWER_HORZ)
                bottomFrame.size.height = availableHeight - MINIMUMSIZEFORCOMPARATIVEDRAWER_HORZ;
            
            if( bottomFrame.size.height > availableHeight)
                bottomFrame.size.height = availableHeight;
            
            topFrame.size.width = splitFrame.size.width;
            topFrame.size.height = availableHeight - bottomFrame.size.height;
            
            bottomFrame.size.width = splitFrame.size.width;
            bottomFrame.size.height = availableHeight - topFrame.size.height;
            bottomFrame.origin.y = topFrame.origin.y + topFrame.size.height + dividerThickness;
            
            topFrame.size.height = availableHeight - bottomFrame.size.height;
            
            [top setFrame:topFrame];
            [bottom setFrame:bottomFrame];
        }
        else
        {
#define MINIMUMSIZEFORCOMPARATIVEDRAWER 192
            NSView* left = [[sender subviews] objectAtIndex:0];
            NSView* right = [[sender subviews] objectAtIndex:1];
            
            NSRect splitFrame = [sender frame];
            CGFloat dividerThickness = [sender dividerThickness];
            CGFloat availableWidth = splitFrame.size.width - dividerThickness;
            
            NSRect leftFrame = [left frame];
            NSRect rightFrame = [right frame];
            
            leftFrame.size.width -= oldSize.width - splitFrame.size.width;
            rightFrame.size.width += oldSize.width - splitFrame.size.width;
            
            if ([splitComparative isSubviewCollapsed: [[splitComparative subviews] objectAtIndex:1]] || [right isHidden])
                leftFrame.size.width = availableWidth;
            else if( rightFrame.size.width < MINIMUMSIZEFORCOMPARATIVEDRAWER || availableWidth - leftFrame.size.width < MINIMUMSIZEFORCOMPARATIVEDRAWER)
                leftFrame.size.width = availableWidth - MINIMUMSIZEFORCOMPARATIVEDRAWER;
            
            if( leftFrame.size.width > availableWidth)
                leftFrame.size.width = availableWidth;
            
            rightFrame.size.height = splitFrame.size.height;
            rightFrame.origin.x = leftFrame.origin.x + leftFrame.size.width + dividerThickness;
            rightFrame.size.width = availableWidth - leftFrame.size.width;
            if( rightFrame.size.width >= 192)
                rightFrame.size.width = 192;
            
            leftFrame.size.height = splitFrame.size.height;
            leftFrame.size.width = availableWidth - rightFrame.size.width;
            
            rightFrame.origin.x = leftFrame.origin.x + leftFrame.size.width + dividerThickness;
            rightFrame.size.width = availableWidth - leftFrame.size.width;
            
            [right setFrame:rightFrame];
            [left setFrame:leftFrame];
        }
        return;
    }
    
    if (sender == splitViewVert)
    {
        if (!_splitViewVertDividerRatio)
            _splitViewVertDividerRatio = [[[sender subviews] objectAtIndex:0] bounds].size.width/oldSize.width;
        
        CGFloat dividerPosition = [sender bounds].size.width*_splitViewVertDividerRatio;
        CGFloat save = _splitViewVertDividerRatio;
        dividerPosition = [self splitView:sender constrainSplitPosition:dividerPosition ofSubviewAt:0];
        _splitViewVertDividerRatio = save;
        
        NSRect splitFrame = [sender frame];
        
        [[[sender subviews] objectAtIndex:0] setFrame:NSMakeRect(0, 0, dividerPosition, splitFrame.size.height)];
        [[[sender subviews] objectAtIndex:1] setFrame:NSMakeRect(dividerPosition+sender.dividerThickness, 0, splitFrame.size.width-dividerPosition-sender.dividerThickness, splitFrame.size.height)];
        
        return;
    }
    
    if (sender == _bottomSplit)
    {
        [self splitViewDidResizeSubviews:[NSNotification notificationWithName:NSSplitViewDidResizeSubviewsNotification object:splitViewVert]];
        return;
    }
    
    [sender adjustSubviews];
}

- (void)splitViewDidResizeSubviews: (NSNotification *)notification
{
    
    if ([notification object] == splitViewVert)
    {
        NSView* theView = [[splitViewVert subviews] objectAtIndex:0];
        NSRect theRect = [theView.window.contentView convertRect:theView.bounds fromView:theView];
        CGFloat dividerPosition = theRect.origin.x+theRect.size.width;
        NSRect splitFrame = [_bottomSplit frame];
        CGFloat availableWidth = MAX(0, splitFrame.size.width - _bottomSplit.dividerThickness);
        dividerPosition = MIN(MAX(0, dividerPosition), availableWidth);
        CGFloat rightWidth = availableWidth - dividerPosition;
        [[[_bottomSplit subviews] objectAtIndex:0] setFrame:NSMakeRect(0, 0, dividerPosition, splitFrame.size.height)];
        [[[_bottomSplit subviews] objectAtIndex:1] setFrame:NSMakeRect(dividerPosition+_bottomSplit.dividerThickness, 0, rightWidth, splitFrame.size.height)];
        
        [animationSlider setFrameSize:NSMakeSize(rightWidth, animationSlider.frame.size.height)]; // Keep the slider in sync with the right pane.
    }
#ifdef WITH_BANNER
    else
        if ([notification object] == bannerSplit)
        {
            static BOOL noReentry = 1;
            if( noReentry)
            {
                noReentry = 0;
                CGFloat position = bannerSplit.frame.size.height - (banner.image.size.height + 3);
                [bannerSplit setPosition: position ofDividerAtIndex: 0];
                noReentry = 1;
            }
        }
#endif // WITH_BANNER
}

- (BOOL)splitView: (NSSplitView *)sender canCollapseSubview: (NSView *)subview
{
    if (sender == splitViewVert)
        return NO;
    
    if (sender == splitAlbums)
        return NO;
    
    if (sender == splitDrawer && subview == [[splitDrawer subviews] objectAtIndex:1])
        return NO;
    
    if (sender == splitComparative)
    {
        if( gHorizontalHistory)
        {
            if( subview == [[splitComparative subviews] objectAtIndex: 1])
                return NO;
        }
        else
        {
            if( subview == [[splitComparative subviews] objectAtIndex: 0])
                return NO;
        }
    }
    if (sender == _bottomSplit)
        return NO;
    
    return YES;
}

- (IBAction)comparativeToggle:(id)sender
{
    if( gHorizontalHistory)
    {
        NSView* top = [[splitComparative subviews] objectAtIndex:0];
        BOOL shouldExpand = [top isHidden] || [splitComparative isSubviewCollapsed:[[splitComparative subviews] objectAtIndex:0]];
        
        [top setHidden:!shouldExpand];
    }
    else
    {
        NSView* right = [[splitComparative subviews] objectAtIndex:1];
        BOOL shouldExpand = [right isHidden] || [splitComparative isSubviewCollapsed:[[splitComparative subviews] objectAtIndex:1]];
        
        [right setHidden:!shouldExpand];
    }
    
    [splitComparative resizeSubviewsWithOldSize:splitComparative.bounds.size];
}

- (IBAction)drawerToggle: (id)sender
{
    NSView* left = [[splitDrawer subviews] objectAtIndex:0];
    BOOL shouldExpand = [left isHidden] || [splitDrawer isSubviewCollapsed:[[splitDrawer subviews] objectAtIndex:0]];
    
    [left setHidden:!shouldExpand];
    
    [splitDrawer resizeSubviewsWithOldSize:splitDrawer.bounds.size];
}

- (CGFloat)splitView:(NSSplitView *)sender constrainMinCoordinate: (CGFloat)proposedMin ofSubviewAt: (NSInteger)offset
{
    if (sender == splitViewHorz)
        return oMatrix.cellSize.height;
    
    if (sender == splitViewVert)
        return oMatrix.cellSize.width;
    
    if (sender == splitDrawer)
        return MINIMUMSIZEFORCOMPARATIVEDRAWER;
    
    if (sender == splitAlbums)
    {
        if( offset == 0) return 20;
        else
            return [[[sender subviews] objectAtIndex: offset - 1] frame].origin.y + [[[sender subviews] objectAtIndex: offset - 1] frame].size.height + 20;
    }
    
    if( sender == splitComparative)
    {
        if( gHorizontalHistory)
            return MINIMUMSIZEFORCOMPARATIVEDRAWER_HORZ;
        else
            return [sender bounds].size.width-192;
    }
    
    if ([sender isEqual: bannerSplit])
    {
        return [sender frame].size.height - (banner.image.size.height+3);
    }
    
    return proposedMin;
}

- (CGFloat)splitView:(NSSplitView *)sender constrainMaxCoordinate: (CGFloat)proposedMax ofSubviewAt: (NSInteger)offset
{
    if (sender == splitViewVert)
        return [sender bounds].size.width-200;
    
    if (sender == splitViewHorz)
        return [sender bounds].size.height- (2*[oMatrix cellSize].height);
    
    if (sender == splitDrawer)
        return 192;
    
    if (sender == splitComparative)
    {
        if( gHorizontalHistory)
        {
            return [sender bounds].size.height-150;
        }
        else
            return [sender bounds].size.width-MINIMUMSIZEFORCOMPARATIVEDRAWER;
    }
    
    if (sender == bannerSplit)
    {
        return [sender frame].size.height - (banner.image.size.height+3);
    }
    
    if (sender == splitAlbums)
    {
        if( offset == [[sender subviews] count]) return [sender bounds].size.width-20;
        else
            return [[[sender subviews] objectAtIndex: offset + 1] frame].origin.y + [[[sender subviews] objectAtIndex: offset + 1] frame].size.height - 20;
    }
    
    return proposedMax;
}

- (DicomImage *)firstObjectForDatabaseMatrixSelection
{
    NSArray				*cells = [oMatrix selectedCells];
    NSManagedObject		*aFile = [databaseOutline itemAtRow:[databaseOutline selectedRow]];
    
    if( cells != nil && aFile != nil)
    {
        
        for( NSCell *cell in cells)
        {
            if( [cell isEnabled] == YES)
            {
                NSManagedObject	*curObj = [matrixViewArray objectAtIndex: [cell tag]];
                
                if( [[curObj valueForKey:@"type"] isEqualToString:@"Image"])
                {
                    return (DicomImage*) curObj;
                }
                
                if( [[curObj valueForKey:@"type"] isEqualToString:@"Series"])
                {
                    return [[curObj valueForKey:@"images"] anyObject];
                }
            }
        }
    }
    return nil;
}

- (NSMutableArray *) filesForDatabaseMatrixSelection :(NSMutableArray*) correspondingManagedObjects onlyImages:(BOOL) onlyImages
{
    NSMutableArray		*selectedFiles = [NSMutableArray array];
    NSArray				*cells = [oMatrix selectedCells];
    NSManagedObject		*aFile = [databaseOutline itemAtRow:[databaseOutline selectedRow]];
    
    if( correspondingManagedObjects == nil) correspondingManagedObjects = [NSMutableArray array];
    
    @try
    {
        if( cells != nil && aFile != nil)
        {
            for( NSCell *cell in cells)
            {
                @autoreleasepool
                {
                    if( [cell isEnabled] == YES)
                    {
                        NSManagedObject	*curObj = [matrixViewArray objectAtIndex: [cell tag]];
                        
                        if( [[curObj valueForKey:@"type"] isEqualToString:@"Image"])
                            [correspondingManagedObjects addObject: curObj];
                        
                        if( [[curObj valueForKey:@"type"] isEqualToString:@"Series"])
                            [correspondingManagedObjects addObjectsFromArray: [self imagesArray: curObj onlyImages: onlyImages]];
                    }
                }
            }
        }
        
        [correspondingManagedObjects removeDuplicatedObjects];
        
        if (![_database isLocal])
        {
            Wait *splash = [[Wait alloc] initWithString: NSLocalizedString(@"Downloading files...", nil)];
            [splash showWindow:self];
            [splash setCancel: YES];
            
            [[splash progress] setMaxValue: [correspondingManagedObjects count]];
            
            for( NSManagedObject *img in correspondingManagedObjects)
            {
                @autoreleasepool
                {
                    if( [splash aborted] == NO)
                    {
                        [selectedFiles addObject: [self getLocalDCMPath: img :BONJOURPACKETS]];
                        
                        [splash incrementBy: 1];
                    }
                }
            }
            
            if( [splash aborted])
            {
                [selectedFiles removeAllObjects];
                [correspondingManagedObjects removeAllObjects];
            }
            
            [splash close];
            [splash autorelease];
        }
        else
        {
            [selectedFiles addObjectsFromArray: [correspondingManagedObjects valueForKey: @"completePath"]];
        }
        
        if( [correspondingManagedObjects count] != [selectedFiles count])
            NSLog(@"****** WARNING [correspondingManagedObjects count] != [selectedFiles count]");
    }
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    return selectedFiles;
}

- (NSMutableArray *) filesForDatabaseMatrixSelection :(NSMutableArray*) correspondingManagedObjects
{
    return [self filesForDatabaseMatrixSelection: correspondingManagedObjects onlyImages: YES];
}

- (IBAction) saveAlbums:(id) sender
{
    NSSavePanel *sPanel	= [NSSavePanel savePanel];
    sPanel.allowedContentTypes = HorosContentTypesForFilenameExtensions(@[@"albums"]);
    sPanel.nameFieldStringValue = NSLocalizedString(@"DatabaseAlbums.albums", nil);
    
    [sPanel beginWithCompletionHandler:^(NSInteger result) {
        if (result != NSModalResponseOK)
            return;
        
        [self.database saveAlbumsToPath:sPanel.URL.path];
    }];
}

- (void) addAlbumsFile: (NSString*) file
{
    [self.database loadAlbumsFromPath: file];
    
    [self refreshAlbums];
    
    [self outlineViewRefresh];
}

- (IBAction) addAlbums:(id) sender
{
    NSOpenPanel *oPanel = [NSOpenPanel openPanel];
    oPanel.allowedContentTypes = HorosContentTypesForFilenameExtensions(@[@"albums"]);
    
    [oPanel beginWithCompletionHandler:^(NSInteger result) {
        if (result != NSModalResponseOK)
            return;
        
        [self addAlbumsFile:oPanel.URL.path];
    }];
}

- (void) initContextualMenus // MATRIX contextual menu
{
    NSMenuItem		*item;
    
    // ****************
    
    if ( contextual == nil) contextual	= [[NSMenu alloc] initWithTitle: NSLocalizedString(@"Tools", nil)];
    [contextual addItemWithTitle:NSLocalizedString(@"Open in Frame", nil) action:@selector(openFrameViewer:) keyEquivalent:@""];
    
    [contextual addItemWithTitle: NSLocalizedString(@"Export to DICOM Network Node", nil) action:@selector(export2PACS:) keyEquivalent:@""];
    [contextual addItemWithTitle: NSLocalizedString(@"Export to Movie", nil) action:@selector(exportQuicktime:) keyEquivalent:@""];
    [contextual addItemWithTitle: NSLocalizedString(@"Export to JPEG", nil) action:@selector(exportJPEG:) keyEquivalent:@""];
    [contextual addItemWithTitle: NSLocalizedString(@"Export to TIFF", nil) action:@selector(exportTIFF:) keyEquivalent:@""];
    [contextual addItemWithTitle: NSLocalizedString(@"Export to DICOM File(s)", nil) action:@selector(exportDICOMFile:) keyEquivalent:@""];
    [contextual addItemWithTitle: NSLocalizedString(@"Export ROI and Key Images as a DICOM Series", nil) action:@selector(exportROIAndKeyImagesAsDICOMSeries:) keyEquivalent:@""];
    [contextual addItem: [NSMenuItem separatorItem]];
    
    [contextual addItemWithTitle: NSLocalizedString(@"Toggle Images/Series Displaying", nil) action:@selector(displayImagesOfSeries:) keyEquivalent:@""];
    [contextual addItem: [NSMenuItem separatorItem]];
    
    [contextual addItemWithTitle: NSLocalizedString(@"Merge Selected Series", nil) action:@selector(mergeSeries:) keyEquivalent:@""];
    [contextual addItem: [NSMenuItem separatorItem]];
    
    [contextual addItemWithTitle: NSLocalizedString(@"Delete", nil) action:@selector(delItem:) keyEquivalent:@""];
    [contextual addItem: [NSMenuItem separatorItem]];
    
    [contextual addItemWithTitle: NSLocalizedString(@"Query Selected Patient from Q&R Window...", nil) action:@selector(querySelectedStudy:) keyEquivalent:@""];
    [oMatrix setMenu: contextual];
    
    // Create alternate contextual menu for RT objects
    
    if( contextualRT == nil) contextualRT = [contextual copy];
    
    item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Create ROIs from RTSTRUCT", nil)  action:@selector(createROIsFromRTSTRUCT:) keyEquivalent:@""] autorelease];
    [contextualRT insertItem: item atIndex: 0];
    
    [contextualRT insertItem: [NSMenuItem separatorItem] atIndex: 1];
    
    // Now remove non-applicable items - usually related to images (most RT objects don't have embedded images)
    
    NSInteger indx = [contextualRT indexOfItemWithTitle: NSLocalizedString( @"Export to Movie", nil)];
    if ( indx >= 0) [contextualRT removeItemAtIndex: indx];
    indx = [contextualRT indexOfItemWithTitle: NSLocalizedString( @"Export to JPEG", nil)];
    if ( indx >= 0) [contextualRT removeItemAtIndex: indx];
    indx = [contextualRT indexOfItemWithTitle: NSLocalizedString( @"Export to TIFF", nil)];
    if ( indx >= 0) [contextualRT removeItemAtIndex: indx];
    
    // init albums contextual menu
    
    NSMenu* acm = [[[NSMenu alloc] initWithTitle:@""] autorelease];
    [acm setDelegate:self];
    [albumTable setMenu:acm];
}

-(void) annotMenu:(id) sender
{
    [imageView annotMenu: sender];
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

#pragma mark-
#pragma mark Albums functions

- (DicomAlbum*)selectedSeriesCollection
{
    NSInteger row = albumTable.selectedRow;
    NSArray *albums = self.albumArray;
    if (row <= 0 || row >= albums.count) return nil;
    DicomAlbum *album = [albums objectAtIndex:row];
    return [album isSeriesCollection] ? album : nil;
}

- (NSArray*)seriesCollectionSeriesForStudy:(DicomStudy*)study onlyImages:(BOOL)onlyImages
{
    DicomAlbum *album = [self selectedSeriesCollection];
    NSArray *series = [self childrenArray:study onlyImages:onlyImages];
    if (!album || ![album.studies containsObject:study]) return series;
    NSMutableArray *selected = [NSMutableArray array];
    NSSet *keys = [NSSet setWithArray:[album seriesCollectionKeys]];
    for (DicomSeries *candidate in series)
        if ([keys containsObject:[DicomAlbum seriesCollectionKeyForSeries:candidate]])
            [selected addObject:candidate];
    return selected;
}

- (IBAction) addSmartAlbum: (id)sender
{
    NSArray *existingNames = [[self albumsInDatabase] valueForKey:@"name"];
    [HorosSmartAlbumEditor presentForParentWindow:self.window
                             managedObjectContext:self.database.independentContext
                                        albumName:nil
                                   predicateFormat:nil
                               existingAlbumNames:existingNames
                                       completion:^(NSString *name, NSString *predicateFormat) {
        [self saveSmartAlbumWithName:name predicateFormat:predicateFormat album:nil];
    }];
}

- (void)saveSmartAlbumWithName:(NSString*)name predicateFormat:(NSString*)predicateFormat album:(DicomAlbum*)album
{
    @try
    {
        [self invalidateSmartAlbumFetch];

        NSArray *previousAlbumIDs = nil;
        NSArray *previousAlbumCounts = nil;
        @synchronized (self)
        {
            previousAlbumIDs = [[_cachedAlbumsIDs copy] autorelease];
        }
        @synchronized (_albumNoOfStudiesCache)
        {
            previousAlbumCounts = [[_albumNoOfStudiesCache copy] autorelease];
        }

        if( album == nil)
            album = [self.database newObjectForEntity:self.database.albumEntity];

        album.name = name;
        album.smartAlbum = [NSNumber numberWithBool:YES];
        album.predicateString = predicateFormat;
        [self.database save];

        @synchronized (self)
        {
            [_cachedAlbums release];
            _cachedAlbums = nil;
            [_cachedAlbumsIDs release];
            _cachedAlbumsIDs = nil;
            _cachedAlbumsContext = nil;
        }

        // Keep cached counts aligned by album ID so drawing the new row does not start a full recount.
        NSArray *albumArray = self.albumArray;
        NSMutableDictionary *countsByAlbumID = [NSMutableDictionary dictionary];
        NSUInteger preservedAlbumCount = MIN(previousAlbumIDs.count, previousAlbumCounts.count > 0 ? previousAlbumCounts.count - 1 : 0);
        for( NSUInteger albumIndex = 0; albumIndex < preservedAlbumCount; albumIndex++)
        {
            NSString *albumID = [[[previousAlbumIDs objectAtIndex:albumIndex] URIRepresentation] absoluteString];
            if( albumID)
                [countsByAlbumID setObject:[previousAlbumCounts objectAtIndex:albumIndex + 1] forKey:albumID];
        }

        NSMutableArray *updatedAlbumCounts = [NSMutableArray arrayWithCapacity:albumArray.count];
        [updatedAlbumCounts addObject:previousAlbumCounts.count ? [previousAlbumCounts objectAtIndex:0] : @"#"];
        for( NSUInteger albumIndex = 1; albumIndex < albumArray.count; albumIndex++)
        {
            NSManagedObject *albumObject = [albumArray objectAtIndex:albumIndex];
            NSString *albumID = albumObject.objectID.URIRepresentation.absoluteString;
            [updatedAlbumCounts addObject:[countsByAlbumID objectForKey:albumID] ?: @"#"];
        }
        @synchronized (_albumNoOfStudiesCache)
        {
            [_albumNoOfStudiesCache setArray:updatedAlbumCounts];
        }

        [albumTable reloadData];
        NSInteger index = [albumArray indexOfObject:album];
        BOOL selectionWillChange = index != NSNotFound && albumTable.selectedRow != index;
        if( index != NSNotFound)
            [albumTable selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];

        if( selectionWillChange == NO)
            [self outlineViewRefresh];
    }
    @catch (NSException *exception)
    {
        N2LogExceptionWithStackTrace(exception);
    }
}

- (IBAction) addAlbum:(id)sender
{
    [self createAlbumAsSeriesCollection:NO];
}

- (IBAction)addSeriesCollection:(id)sender
{
    [self createAlbumAsSeriesCollection:YES];
}

- (NSDictionary*)promptForSeriesCollectionCriteria:(DicomAlbum*)album name:(NSString**)name
{
    NSDictionary *previous = [album seriesCollectionCriteria];
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    alert.messageText = album ? NSLocalizedString(@"Update Series Collection", nil) : NSLocalizedString(@"New Series Collection", nil);
    alert.informativeText = NSLocalizedString(@"Scan the database now. Updates are manual; you can still add or remove series by hand. MRI type is inferred from series names. Image/frame count does not verify spatial coverage, so review every candidate before image-guidance use.", nil);
    [alert addButtonWithTitle:album ? NSLocalizedString(@"Add Matches", nil) : NSLocalizedString(@"Create and Scan", nil)];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];

    NSView *form = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 390, 172)] autorelease];
    NSTextField *nameField = [[[NSTextField alloc] initWithFrame:NSMakeRect(148, 138, 235, 24)] autorelease];
    nameField.stringValue = album.name ?: @"Image Guidance";
    nameField.editable = album == nil;
    [form addSubview:HorosSeriesCollectionLabel(NSLocalizedString(@"Name", nil), NSMakeRect(0, 140, 140, 21))];
    [form addSubview:nameField];

    NSPopUpButton *modality = [[[NSPopUpButton alloc] initWithFrame:NSMakeRect(145, 100, 240, 27) pullsDown:NO] autorelease];
    [modality addItemsWithTitles:@[NSLocalizedString(@"CT and MRI", nil), @"CT", @"MRI"]];
    NSString *modalityValue = [previous objectForKey:@"modality"] ?: @"CT+MR";
    [modality selectItemAtIndex:[modalityValue isEqualToString:@"CT"] ? 1 : ([modalityValue isEqualToString:@"MR"] ? 2 : 0)];
    [form addSubview:HorosSeriesCollectionLabel(NSLocalizedString(@"Modality", nil), NSMakeRect(0, 104, 140, 21))];
    [form addSubview:modality];

    NSPopUpButton *weighting = [[[NSPopUpButton alloc] initWithFrame:NSMakeRect(145, 62, 240, 27) pullsDown:NO] autorelease];
    [weighting addItemsWithTitles:@[NSLocalizedString(@"T1 (name-based)", nil), NSLocalizedString(@"Any MRI", nil), NSLocalizedString(@"T2 (name-based)", nil), NSLocalizedString(@"FLAIR (name-based)", nil)]];
    NSString *weightingValue = [previous objectForKey:@"mriType"] ?: @"T1";
    [weighting selectItemAtIndex:[weightingValue isEqualToString:@"Any"] ? 1 : ([weightingValue isEqualToString:@"T2"] ? 2 : ([weightingValue isEqualToString:@"FLAIR"] ? 3 : 0))];
    [form addSubview:HorosSeriesCollectionLabel(NSLocalizedString(@"MRI type", nil), NSMakeRect(0, 66, 140, 21))];
    [form addSubview:weighting];

    NSTextField *slices = [[[NSTextField alloc] initWithFrame:NSMakeRect(148, 26, 100, 24)] autorelease];
    slices.integerValue = [[previous objectForKey:@"minimumSlices"] integerValue] > 0 ? [[previous objectForKey:@"minimumSlices"] integerValue] : 100;
    [form addSubview:HorosSeriesCollectionLabel(NSLocalizedString(@"Minimum slices", nil), NSMakeRect(0, 28, 140, 21))];
    [form addSubview:slices];
    alert.accessoryView = form;

    if ([alert runModal] != NSAlertFirstButtonReturn) return nil;
    NSString *trimmedName = [nameField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmedName.length || slices.integerValue < 2) {
        HorosPresentInformationalAlert(NSLocalizedString(@"Invalid Series Collection", nil),
            NSLocalizedString(@"Enter a name and a minimum of at least two slices.", nil),
            NSLocalizedString(@"OK", nil), nil, nil);
        return nil;
    }
    if (name) *name = [[trimmedName copy] autorelease];
    NSArray *modalityCodes = @[@"CT+MR", @"CT", @"MR"];
    NSArray *weightingCodes = @[@"T1", @"Any", @"T2", @"FLAIR"];
    return @{ @"modality": [modalityCodes objectAtIndex:modality.indexOfSelectedItem],
              @"mriType": [weightingCodes objectAtIndex:weighting.indexOfSelectedItem],
              @"minimumSlices": @(slices.integerValue) };
}

- (NSInteger)addMatchingSeriesToCollection:(DicomAlbum*)album criteria:(NSDictionary*)criteria
{
    NSString *modality = [criteria objectForKey:@"modality"];
    NSArray *modalities = [modality isEqualToString:@"CT"] ? @[@"CT"] :
        ([modality isEqualToString:@"MR"] ? @[@"MR"] : @[@"CT", @"MR"]);
    NSFetchRequest *request = [[[NSFetchRequest alloc] init] autorelease];
    request.entity = self.database.seriesEntity;
    request.predicate = [NSPredicate predicateWithFormat:@"modality IN %@", modalities];
    request.fetchBatchSize = 200;

    WaitRendering *wait = [[WaitRendering alloc] init:NSLocalizedString(@"Scanning series in database...", nil)];
    [wait showWindow:self];
    NSInteger added = -1;
    @try {
        NSError *error = nil;
        NSArray *seriesList = [self.database.managedObjectContext executeFetchRequest:request error:&error];
        if (!seriesList) {
            NSLog(@"Series Collection scan failed: %@", error);
            return -1;
        }
        NSMutableOrderedSet *keys = [NSMutableOrderedSet orderedSetWithArray:[album seriesCollectionKeys]];
        NSSet *excluded = [NSSet setWithArray:[album seriesCollectionExcludedKeys]];
        NSMutableSet *studies = [NSMutableSet set];
        NSUInteger minimum = (NSUInteger)MAX(2, [[criteria objectForKey:@"minimumSlices"] integerValue]);
        NSString *mriType = [criteria objectForKey:@"mriType"] ?: @"T1";
        added = 0;
        for (DicomSeries *series in seriesList) {
            if (!series.study || HorosSeriesCollectionSliceCount(series) < minimum) continue;
            if ([series.modality isEqualToString:@"MR"] && !HorosSeriesCollectionMatchesWeighting(series, mriType)) continue;
            NSString *key = [DicomAlbum seriesCollectionKeyForSeries:series];
            if (!key.length || [excluded containsObject:key]) continue;
            if (![keys containsObject:key]) {
                [keys addObject:key];
                [studies addObject:series.study];
                added++;
            }
        }
        [album setSeriesCollectionCriteria:criteria];
        [album setSeriesCollectionKeys:keys.array];
        if (studies.count) [album addStudies:studies];
        [self.database save:NULL];
    }
    @catch (NSException *exception) {
        NSLog(@"Series Collection scan failed: %@", exception);
        added = -1;
    }
    @finally {
        [wait close];
        [wait release];
    }
    return added;
}

- (IBAction)updateSeriesCollection:(id)sender
{
    if (![_database isLocal] || [_database isReadOnly]) return;
    NSInteger row = [albumTable clickedRow];
    if (row <= 0) row = albumTable.selectedRow;
    if (row <= 0 || row >= self.albumArray.count) return;
    DicomAlbum *album = [self.albumArray objectAtIndex:row];
    if (![album isSeriesCollection]) return;
    NSDictionary *criteria = [self promptForSeriesCollectionCriteria:album name:NULL];
    if (!criteria) return;
    NSInteger added = [self addMatchingSeriesToCollection:album criteria:criteria];
    if (added < 0) {
        HorosPresentInformationalAlert(NSLocalizedString(@"Series Collection Scan Failed", nil),
            NSLocalizedString(@"Could not scan the database. The collection was not refreshed.", nil),
            NSLocalizedString(@"OK", nil), nil, nil);
        return;
    }
    previousNoOfFiles = -1;
    [self refreshAlbums];
    [self outlineViewRefresh];
    HorosPresentInformationalAlert(NSLocalizedString(@"Series Collection Updated", nil),
        NSLocalizedString(@"Added %ld matching series. Existing and manually added series were kept.", nil),
        NSLocalizedString(@"OK", nil), nil, nil, (long)added);
}

- (void)createAlbumAsSeriesCollection:(BOOL)isSeriesCollection
{
    if (isSeriesCollection && (![_database isLocal] || [_database isReadOnly])) return;

    if (isSeriesCollection) {
        NSString *requestedName = nil;
        NSDictionary *criteria = [self promptForSeriesCollectionCriteria:nil name:&requestedName];
        if (!criteria) return;
        NSFetchRequest *request = [[[NSFetchRequest alloc] init] autorelease];
        request.entity = self.database.albumEntity;
        NSArray *existing = [self.database.managedObjectContext executeFetchRequest:request error:NULL];
        if (!existing) return;
        NSString *name = requestedName;
        for (NSUInteger suffix = 2; [[existing valueForKey:@"name"] containsObject:name]; suffix++)
            name = [NSString stringWithFormat:@"%@ #%lu", requestedName, (unsigned long)suffix];
        DicomAlbum *album = [self.database newObjectForEntity:self.database.albumEntity];
        album.name = name;
        album.smartAlbum = [NSNumber numberWithBool:NO];
        [album setSeriesCollectionKeys:@[]];
        NSInteger added = [self addMatchingSeriesToCollection:album criteria:criteria];
        if (added < 0) {
            [self.database.managedObjectContext deleteObject:album];
            HorosPresentInformationalAlert(NSLocalizedString(@"Series Collection Scan Failed", nil),
                NSLocalizedString(@"Could not scan the database. No collection was created.", nil),
                NSLocalizedString(@"OK", nil), nil, nil);
            return;
        }
        @synchronized (self) {
            [_cachedAlbums release]; _cachedAlbums = nil;
            [_cachedAlbumsIDs release]; _cachedAlbumsIDs = nil;
            _cachedAlbumsContext = nil;
        }
        [self refreshAlbums];
        [self outlineViewRefresh];
        HorosPresentInformationalAlert(NSLocalizedString(@"Series Collection Created", nil),
            NSLocalizedString(@"Added %ld matching series. You can update the scan later from the collection's menu.", nil),
            NSLocalizedString(@"OK", nil), nil, nil, (long)added);
        return;
    }

    NSString *previousTitle = [[newAlbum.title copy] autorelease];
    HorosBeginSheet(newAlbum, self.window, nil, nil, nil);
    
    int result = [NSApp runModalForWindow: newAlbum];
    [newAlbum makeFirstResponder: nil];
    
    HorosEndSheet(newAlbum);
    [newAlbum orderOut: self];
    newAlbum.title = previousTitle;
    
    if( result == NSModalResponseStop)
    {
        NSString *name;
        int i = 2;
        
        NSFetchRequest *dbRequest = [[[NSFetchRequest alloc] init] autorelease];
        [dbRequest setEntity: [[self.database.managedObjectModel entitiesByName] objectForKey:@"Album"]];
        [dbRequest setPredicate: [NSPredicate predicateWithValue:YES]];
        
        NSManagedObjectContext *context = self.database.managedObjectContext;
        
        @try
        {
            NSError *error = nil;
            NSArray *albumsArray = [context executeFetchRequest:dbRequest error:&error];
            
            name = [newAlbumName stringValue];
            while( [[albumsArray valueForKey:@"name"] indexOfObject: name] != NSNotFound)
            {
                name = [NSString stringWithFormat:@"%@ #%d", [newAlbumName stringValue], i++];
            }
            
            DicomAlbum *album = [NSEntityDescription insertNewObjectForEntityForName:@"Album" inManagedObjectContext:context];
            album.name = name;
            if (isSeriesCollection)
                [album setSeriesCollectionKeys:@[]];
            
            [_database save];

            @synchronized (self)
            {
                [_cachedAlbums release];
                _cachedAlbums = nil;
                [_cachedAlbumsIDs release];
                _cachedAlbumsIDs = nil;
                _cachedAlbumsContext = nil;
            }

            [albumTable reloadData];
            
            [self refreshAlbums];
        }
        @catch (NSException * e)
        {
            NSLog( @"***** exception in %s: %@", __PRETTY_FUNCTION__, e);
            [e printStackTrace];
        }
        
        [self outlineViewRefresh];
    }
}

- (IBAction) deleteAlbum: (id)sender
{
    if( albumTable.selectedRow > 0)
    {
        DicomAlbum* album = [self.albumArray objectAtIndex:albumTable.selectedRow];
        
        [self removeAlbumObject:album];
    }
}

-(void)removeAlbum:(id)sender // contextual menu action
{
    NSInteger row = [albumTable clickedRow];
    if (!row) return;
    
    DicomAlbum* album = [self.albumArray objectAtIndex:row];
    
    [self removeAlbumObject:album];
}

-(void)removeAlbumObject:(DicomAlbum*)album {
    if ((album.smartAlbum.boolValue == NO && album.studies.count == 0 && (![album isSeriesCollection] || [album seriesCollectionKeys].count == 0)) ||
        HorosPresentInformationalAlert(NSLocalizedString(@"Delete Album", nil),
                                     NSLocalizedString(@"Are you sure you want to delete the album named %@?", nil),
                                     NSLocalizedString(@"OK",nil),
                                     NSLocalizedString(@"Cancel",nil),
                                     nil,
                                     album.name) == HorosAlertResponseFirstButton)
    {
        @try
        {
            [self.database.managedObjectContext deleteObject:album];
            
            @synchronized (self) {
                _cachedAlbumsContext = nil;
            }
            @synchronized(_albumNoOfStudiesCache) {
                [_albumNoOfStudiesCache removeAllObjects];
                [_distantAlbumNoOfStudiesCache removeAllObjects];
                [albumTable reloadData];
            }
            
            [self.database save:NULL];
            [self refreshAlbums];
            [self outlineViewRefresh];
        }
        @catch (NSException* e)
        {
            N2LogException(e);
        }
        @finally
        {
        }
    }
}

- (IBAction) albumTableDoublePressed: (id)sender
{
    if( albumTable.selectedRow > 0 && [_database isLocal])
    {
        DicomAlbum* album = [self.albumArray objectAtIndex:albumTable.selectedRow];
        
        if ([[album valueForKey:@"smartAlbum"] boolValue] == YES)
        {
            NSArray *existingNames = [[self albumsInDatabase] valueForKey:@"name"];
            [HorosSmartAlbumEditor presentForParentWindow:self.window
                                     managedObjectContext:self.database.independentContext
                                                albumName:album.name
                                           predicateFormat:album.predicateString
                                       existingAlbumNames:existingNames
                                               completion:^(NSString *name, NSString *predicateFormat) {
                [self saveSmartAlbumWithName:name predicateFormat:predicateFormat album:album];
            }];
        }
        else
        {
            [newAlbumName setStringValue: [album valueForKey:@"name"]];
            
            HorosBeginSheet(newAlbum, self.window, nil, nil, nil);
            
            int result = [NSApp runModalForWindow: newAlbum];
            [newAlbum makeFirstResponder: nil];
            
            HorosEndSheet(newAlbum);
            [newAlbum orderOut: self];
            
            if( result == NSModalResponseStop)
            {
                int i = 2;
                
                if( [[newAlbumName stringValue] isEqualToString: [album valueForKey:@"name"]] == NO)
                {
                    NSFetchRequest *dbRequest = [[[NSFetchRequest alloc] init] autorelease];
                    [dbRequest setEntity: [[self.database.managedObjectModel entitiesByName] objectForKey:@"Album"]];
                    [dbRequest setPredicate: [NSPredicate predicateWithValue:YES]];
                    NSManagedObjectContext *context = self.database.managedObjectContext;
                    
                    NSError *error = nil;
                    
                    @try
                    {
                        NSArray *albumsArray = [context executeFetchRequest:dbRequest error:&error];
                        
                        NSString *name = newAlbumName.stringValue;
                        while( [[albumsArray valueForKey:@"name"] indexOfObject: name] != NSNotFound)
                        {
                            name = [NSString stringWithFormat:@"%@ #%d", [newAlbumName stringValue], i++];
                        }
                        
                        [album setValue:name forKey:@"name"];
                        
                        
                        [_database save:NULL];
                        
                        [albumTable selectRowIndexes: [NSIndexSet indexSetWithIndex: [self.albumArray indexOfObject:album]] byExtendingSelection: NO];
                        
                        [albumTable reloadData];
                    }
                    @catch (NSException * e)
                    {
                        N2LogExceptionWithStackTrace(e);
                    }
                    
                }
            }
        }
    }
}

- (NSArray*) albumArray
{
    if( !_database) return [NSArray array];
    if( !_database.managedObjectContext) return [NSArray array];
    
    return [[NSArray arrayWithObject:[NSDictionary dictionaryWithObject: NSLocalizedString(@"Database", nil) forKey:@"name"]] arrayByAddingObjectsFromArray:[self albumsInDatabase]];
}

- (NSManagedObjectID*) currentAlbumID: (DicomDatabase*) d
{
    if( d == nil)
        d = [NSThread isMainThread] ? _database : _database.independentDatabase;
    
    NSString *albumName = self.selectedAlbumName;

    if (!albumName)
        return nil;

    __block NSManagedObjectID *result = nil;
    N2PerformManagedObjectContextBlockAndWait(d.managedObjectContext, ^{
        NSManagedObject *album = [[d objectsForEntity:d.albumEntity predicate:[NSPredicate predicateWithFormat:@"name == %@", albumName]] lastObject];
        result = [album.objectID retain];
    });
    return [result autorelease];
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ
#pragma mark-
#pragma mark Albums TableView functions

//NSTableView delegate and datasource
- (void)ensureAlbumSidebarCountCache
{
    if (!_albumSidebarCounts) _albumSidebarCounts = [[NSMutableDictionary alloc] init];
    if (_albumSidebarCountDatabase != _database || _albumSidebarCountContext != _database.managedObjectContext)
    {
        [_albumSidebarCounts removeAllObjects];
        [_albumSidebarCountDatabase release]; _albumSidebarCountDatabase = [_database retain];
        [_albumSidebarCountContext release]; _albumSidebarCountContext = [_database.managedObjectContext retain];
    }
}

- (void)scheduleAlbumSidebarCountRefresh
{
    if (_albumSidebarCountRefreshScheduled || _computingNumberOfStudiesForAlbums || !_database) return;
    _albumSidebarCountRefreshScheduled = YES;
    [self performSelector:@selector(refreshAlbumSidebarCountsIfNeeded) withObject:nil afterDelay:1 inModes:@[NSRunLoopCommonModes]];
}

- (void)refreshAlbumSidebarCountsIfNeeded
{
    _albumSidebarCountRefreshScheduled = NO;
    if (!_computingNumberOfStudiesForAlbums && _database) [self refreshAlbums];
}

- (void)publishAlbumSidebarCount:(NSString *)count albumID:(NSManagedObjectID * _Nullable)albumID database:(DicomDatabase *)database context:(NSManagedObjectContext *)context
{
    if (!database || !context) return;
    NSDictionary *update = @{@"database": database, @"context": context, @"key": albumID ?: (id)@"Database", @"count": count ?: @"#"};
    [self performSelectorOnMainThread:@selector(applyAlbumSidebarCountUpdate:) withObject:update waitUntilDone:NO modes:@[NSRunLoopCommonModes]];
}

- (void)applyAlbumSidebarCountUpdate:(NSDictionary *)update
{
    if (update[@"database"] != _database || update[@"context"] != _database.managedObjectContext) return;
    [self ensureAlbumSidebarCountCache];
    id key = update[@"key"];
    if ([_albumSidebarCounts[key] isEqual:update[@"count"]]) return;
    _albumSidebarCounts[key] = update[@"count"];
    NSRange rows = [albumTable rowsInRect:albumTable.visibleRect];
    if (rows.location == NSNotFound) return;
    NSArray *albums = self.albumArray;
    NSUInteger end = MIN(NSMaxRange(rows), albums.count);
    for (NSUInteger row = rows.location; row < end; row++)
    {
        id album = albums[row];
        id rowKey = [album isKindOfClass:DicomAlbum.class] ? (id)[(DicomAlbum *)album objectID] : @"Database";
        if (![key isEqual:rowKey]) continue;
        HorosSidebarCellView *cell = [albumTable viewAtColumn:0 row:row makeIfNecessary:NO];
        if ([cell isKindOfClass:HorosSidebarCellView.class]) [self configureAlbumSidebarCell:cell row:row];
    }
}

- (void)configureAlbumSidebarCell:(HorosSidebarCellView *)cell row:(NSInteger)row
{
    NSArray *albums = self.albumArray;
    if (row < 0 || row >= (NSInteger)albums.count) return;
    [self ensureAlbumSidebarCountCache];
    id album = albums[row];
    BOOL smart = [[album valueForKey:@"smartAlbum"] boolValue];
    NSString *icon = [_database isLocal] ? (smart ? @"small_smartAlbum.tif" : @"small_album.tif") :
        (smart ? @"small_sharedSmartAlbum.tif" : @"small_sharedAlbum.tif");
    NSString *name = [album valueForKey:@"name"] ?: @"";
    BOOL collection = [album isKindOfClass:DicomAlbum.class] && [(DicomAlbum *)album isSeriesCollection];
    cell.objectValue = album;
    cell.textField.stringValue = collection ? [name stringByAppendingString:@" (Series Collection)"] : name;
    cell.textField.font = row == 0 ? [NSFont boldSystemFontOfSize:[self fontSize:@"dbAlbumFont"]] : [NSFont systemFontOfSize:[self fontSize:@"dbAlbumFont"]];
    cell.countField.font = cell.textField.font;
    cell.imageView.image = [NSImage imageNamed:icon];
    cell.maximumImageSize = 16;
    id key = [album isKindOfClass:DicomAlbum.class] ? (id)[(DicomAlbum *)album objectID] : @"Database";
    NSString *count = _albumSidebarCounts[key];
    cell.countField.stringValue = count ?: @"#";
    if (!count) [self scheduleAlbumSidebarCountRefresh];
    cell.toolTip = cell.textField.stringValue;
    cell.textField.toolTip = cell.toolTip;
    cell.countField.toolTip = cell.countField.stringValue;
    cell.imageView.toolTip = nil;
    [cell updateSelectionColors];
    cell.needsLayout = YES;
}

- (NSView *)albumSidebarViewForTable:(NSTableView *)table column:(NSTableColumn *)column row:(NSInteger)row
{
    if (table != albumTable || row < 0 || row >= (NSInteger)self.albumArray.count) return nil;
    HorosSidebarCellView *cell = [table makeViewWithIdentifier:@"BrowserAlbum" owner:self];
    if (!cell)
    {
        cell = [[[HorosSidebarCellView alloc] initWithFrame:NSMakeRect(0, 0, column.width, table.rowHeight)] autorelease];
        cell.identifier = @"BrowserAlbum";
    }
    [self configureAlbumSidebarCell:cell row:row];
    return cell;
}

- (void)refreshAlbumSidebarViews
{
    NSRange rows = [albumTable rowsInRect:albumTable.visibleRect];
    if (rows.location == NSNotFound) return;
    NSUInteger end = MIN(NSMaxRange(rows), (NSUInteger)albumTable.numberOfRows);
    for (NSUInteger row = rows.location; row < end; row++)
    {
        HorosSidebarCellView *cell = [albumTable viewAtColumn:0 row:row makeIfNecessary:NO];
        if ([cell isKindOfClass:HorosSidebarCellView.class]) [self configureAlbumSidebarCell:cell row:row];
    }
}

- (NSInteger)numberOfRowsInTableView: (NSTableView *)aTableView
{
    if ([aTableView isEqual:albumTable] && _database)
    {
        return [self.albumArray count];
    }
    
    if ([aTableView isEqual: comparativeTable] && _database)
    {
        return [comparativeStudies count];
    }
    
    return 0;
}

- (id)tableView: (NSTableView *)aTableView objectValueForTableColumn: (NSTableColumn *)aTableColumn row: (NSInteger)rowIndex
{
    return nil;
}

- (void)configureComparativeHistoryCell:(HorosComparativeHistoryCellView *)cell row:(NSInteger)row
{
    NSString *name = @"", *modality = @"", *dateText = @"", *imageCountText = @"";
    BOOL local = NO, distant = NO;
    @try
    {
        if (_database && row >= 0 && row < (NSInteger)comparativeStudies.count)
        {
            id study = comparativeStudies[row];
            local = [study isKindOfClass:DicomStudy.class];
            distant = [study isDistant];
            name = [study studyName] ?: @"";
            modality = [study modality] ?: @"";
            NSDate *date = [study date];
            if (date) dateText = [[NSUserDefaults dateFormatter] stringFromDate:date] ?: @"";
            imageCountText = N2LocalizedSingularPluralCount(abs([[study numberOfImages] intValue]), NSLocalizedString(@"image", nil), NSLocalizedString(@"images", nil));
        }
    }
    @catch (NSException *exception)
    {
        N2LogException(exception);
        name = modality = dateText = imageCountText = @"";
        local = distant = NO;
    }
    CGFloat size = [self fontSize:@"dbComparativeFont"];
    NSFont *font = local ? [NSFont boldSystemFontOfSize:size] : [NSFont fontWithName:DISTANTSTUDYFONT size:size];
    font = font ?: [NSFont systemFontOfSize:size];
    [cell configureWithStudyName:name modality:modality dateText:dateText imageCountText:imageCountText font:font
              horizontalHistory:gHorizontalHistory lineSpacing:[self fontSize:@"comparativeLineSpace"]];
    cell.toolTip = distant ? NSLocalizedString(@"Double-Click to retrieve", nil) : nil;
    for (NSTextField *field in @[cell.textField, cell.dateField, cell.modalityField, cell.imageCountField]) field.toolTip = cell.toolTip;
}

- (NSView *)comparativeHistoryViewForTable:(NSTableView *)table column:(NSTableColumn *)column row:(NSInteger)row
{
    if (table != comparativeTable || !_database || row < 0 || row >= (NSInteger)comparativeStudies.count) return nil;
    HorosComparativeHistoryCellView *cell = [table makeViewWithIdentifier:@"BrowserComparativeHistory" owner:self];
    if (!cell)
    {
        cell = [[[HorosComparativeHistoryCellView alloc] initWithFrame:NSMakeRect(0, 0, column.width, table.rowHeight)] autorelease];
        cell.identifier = @"BrowserComparativeHistory";
    }
    [self configureComparativeHistoryCell:cell row:row];
    return cell;
}

- (void)refreshComparativeHistoryViews
{
    NSRange rows = [comparativeTable rowsInRect:comparativeTable.visibleRect];
    if (rows.location == NSNotFound) return;
    NSUInteger end = MIN(NSMaxRange(rows), MIN((NSUInteger)comparativeTable.numberOfRows, comparativeStudies.count));
    for (NSUInteger row = rows.location; row < end; row++)
    {
        HorosComparativeHistoryCellView *cell = [comparativeTable viewAtColumn:0 row:row makeIfNecessary:NO];
        if ([cell isKindOfClass:HorosComparativeHistoryCellView.class]) [self configureComparativeHistoryCell:cell row:row];
    }
}

- (NSManagedObject*) findStudyUID: (NSString*) uid
{
    __block NSManagedObject *result = nil;
    __block NSError				*error = nil;
    NSFetchRequest				*request = [[[NSFetchRequest alloc] init] autorelease];
    NSManagedObjectContext		*context = BrowserController.currentBrowser.database.managedObjectContext;
    NSPredicate					*predicate = [NSPredicate predicateWithFormat: @"(studyInstanceUID == %@)", uid];
    
    [request setEntity: [[self.database.managedObjectModel entitiesByName] objectForKey:@"Study"]];
    [request setPredicate: predicate];
    
    N2PerformManagedObjectContextBlockAndWait(context, ^{
        @try
        {
            NSArray *studyArray = [context executeFetchRequest:request error:&error];
            result = [[studyArray firstObject] retain];
        }
        @catch (NSException * e)
        {
            N2LogExceptionWithStackTrace(e);
        }
    });
    return [result autorelease];
}

- (NSManagedObject*) findSeriesUID: (NSString*) uid
{
    __block NSManagedObject *result = nil;
    __block NSError				*error = nil;
    NSFetchRequest				*request = [[[NSFetchRequest alloc] init] autorelease];
    NSManagedObjectContext		*context = BrowserController.currentBrowser.database.managedObjectContext;
    NSPredicate					*predicate = [NSPredicate predicateWithFormat: @"(seriesDICOMUID == %@)", uid];
    
    [request setEntity: [[BrowserController.currentBrowser.database.managedObjectModel entitiesByName] objectForKey:@"Series"]];
    [request setPredicate: predicate];
    
    N2PerformManagedObjectContextBlockAndWait(context, ^{
        @try
        {
            NSArray *seriesArray = [context executeFetchRequest:request error:&error];
            result = [[seriesArray firstObject] retain];
        }
        @catch (NSException * e)
        {
            N2LogExceptionWithStackTrace(e);
        }
    });
    return [result autorelease];
}

- (void) sendFilesToCurrentBonjourDB: (NSArray*) files
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    
    if (![_database isLocal])
        [(RemoteDicomDatabase*)_database uploadFilesAtPaths:files imageObjects:nil generatedByOsiriX:NO];
    
    [pool release];
}

- (void) sendFilesToCurrentBonjourGeneratedByOsiriXDB: (NSArray*) files
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    
    if (![_database isLocal])
        [(RemoteDicomDatabase*)_database uploadFilesAtPaths:files imageObjects:nil generatedByOsiriX:YES];
    
    [pool release];
}

+ (NSArray<NSString *> *)DatabaseObjectXIDsPasteboardTypes {
    return @[O2PasteboardTypeDatabaseObjectXIDs];
}

+ (NSArray<NSString *> *)databaseObjectXIDsFromPasteboard:(NSPasteboard *)pasteboard
{
    NSMutableOrderedSet *xids = [NSMutableOrderedSet orderedSet];
    for (NSPasteboardItem *item in pasteboard.pasteboardItems) {
        NSString *type = [item availableTypeFromArray:self.DatabaseObjectXIDsPasteboardTypes];
        id values = type ? [item propertyListForType:type] : nil;
        // BrowserMatrix wraps the plist in NSData; file promises may expose it directly.
        if ([values isKindOfClass:[NSData class]])
            values = [NSPropertyListSerialization propertyListWithData:values options:NSPropertyListImmutable format:NULL error:NULL];
        if (![values isKindOfClass:[NSArray class]]) continue;
        for (id value in values)
            if ([value isKindOfClass:[NSString class]] && [value length])
                [xids addObject:value];
    }
    return xids.array;
}

- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id <NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)operation
{
    if ([tableView isEqual:albumTable])
    {
        NSArray* albumArray = self.albumArray;
        
        if (row <= 0 || row >= [albumArray count]) // can't add to database
            return NO;
        if ([[[albumArray objectAtIndex:row] valueForKey:@"smartAlbum"] boolValue]) // // can't add to smart album -- this should not be happening: validateDrop avoids it...
            return NO;
        
        DicomAlbum* album = [albumArray objectAtIndex:row];

        if ([_database isReadOnly] || ([album isSeriesCollection] && ![_database isLocal]))
            return NO;
        
        NSPasteboard* pb = [info draggingPasteboard];
        NSArray* xids = [BrowserController databaseObjectXIDsFromPasteboard:pb];
        NSMutableArray* items = [NSMutableArray array];
        for (NSString* xid in xids)
        {
            NSManagedObject *object = [_database objectWithID:[NSManagedObject UidForXid:xid]];
            if (object) [items addObject:object];
        }

        if ([album isSeriesCollection])
        {
            NSMutableOrderedSet *series = [NSMutableOrderedSet orderedSet];
            for (NSManagedObject *object in items)
            {
                if ([object isKindOfClass:[DicomSeries class]])
                    [series addObject:object];
                else if ([object isKindOfClass:[DicomImage class]])
                    [series addObject:[(DicomImage*)object series]];
                else if ([object isKindOfClass:[DicomStudy class]])
                    [series addObjectsFromArray:[(DicomStudy*)object imageSeries]];
            }
            if (!series.count) return NO;
            for (DicomSeries *item in series)
                [album addSeriesToCollection:item];
            [_database save];
            [self refreshAlbums];
            previousNoOfFiles = -1;
            [self outlineViewRefresh];
            return YES;
        }
        
        NSMutableArray* studies = [NSMutableArray array];
        for (NSManagedObject* object in items)
        {
            if ([object isKindOfClass:[DicomStudy class]])
                [studies addObject:object];
            if ([object isKindOfClass:[DicomSeries class]])
                [studies addObject:[(DicomSeries*)object study]];
            if ([object isKindOfClass:[DicomImage class]])
                [studies addObject:[[(DicomImage*)object series] study]];
        }
        
        if ([studies count])
        {
            [_database addStudies:studies toAlbum:album];
            [_database save];
            [self refreshAlbums];
            return YES;
        }
    }
    
    return NO;
}

- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id <NSDraggingInfo>)info proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)operation
{
    if( operation != NSTableViewDropOn)
        return NSDragOperationNone;
    
    if ([tableView isEqual:albumTable])
    {
        NSArray* array = self.albumArray;
        
        if (row <= 0 || row >= [array count] || [[[array objectAtIndex:row] valueForKey:@"smartAlbum"] boolValue] || [_database isReadOnly]) return NSDragOperationNone;
        if ([[array objectAtIndex:row] isSeriesCollection] && ![_database isLocal]) return NSDragOperationNone;
        
        [albumTable setDropRow:row dropOperation:NSTableViewDropOn];
        
        return NSDragOperationLink;
    }
    
    return NSDragOperationNone;
}

-(NSString*)databaseAlbumSortDescriptorsPlistPath {
    return [_database.dataBaseDirPath stringByAppendingPathComponent:@"AlbumSortDescriptors.plist"];
}

-(void)saveSortDescriptors:(DicomAlbum*)album {
    // save the sortDescriptor
    if (_database && album) {
        NSArray* albums = self.albumArray;
        
        NSArray* albumSortDescriptors = [databaseOutline sortDescriptors];
        
        NSMutableDictionary* plist = [NSMutableDictionary dictionaryWithContentsOfFile:self.databaseAlbumSortDescriptorsPlistPath];
        if (!plist) plist = [NSMutableDictionary dictionary];
        
        NSArray* livingAlbumsXIDs = [albums valueForKeyPath:@"XID"];
        for (NSString* key in plist.allKeys)
            if (![key isEqualToString:@"Database"] && ![livingAlbumsXIDs containsObject:key])
                [plist removeObjectForKey:key];
        
        NSString* key = nil;
        if ([album isKindOfClass:[DicomAlbum class]])
            key = album.XID;
        else key = @"Database";
        
        NSMutableArray* cols = [NSMutableArray array];
        for (NSTableColumn* column in [databaseOutline tableColumns])
            if (![column isHidden]) {
                NSArray* col = [NSArray arrayWithObjects: column.identifier, [NSNumber numberWithInteger:column.width], nil];
                [cols addObject:col];
            }
        
        [plist setObject:[NSArray arrayWithObjects:HorosArchiveKeyedObject(albumSortDescriptors, nil), cols, nil] forKey:key];
        
        [plist writeToFile:self.databaseAlbumSortDescriptorsPlistPath atomically:YES];
    }
}

-(void)saveDatabaseOutlineViewState
{
    if( databaseOutline == nil || _restoringDatabaseOutlineViewState)
        return;

    NSArray *sortDescriptors = [databaseOutline sortDescriptors];
    if( [sortDescriptors count] > 0)
    {
        NSSortDescriptor *sortDescriptor = [sortDescriptors objectAtIndex: 0];
        NSDictionary *sort = [NSDictionary dictionaryWithObjectsAndKeys:
                              [NSNumber numberWithBool: [sortDescriptor ascending]], @"order",
                              [sortDescriptor key], @"key",
                              nil];
        [[NSUserDefaults standardUserDefaults] setObject: sort forKey: @"databaseSortDescriptor"];
    }

    [[NSUserDefaults standardUserDefaults] setObject: [databaseOutline columnState]
                                              forKey: @"databaseColumns2"];

    if( _database)
    {
        NSArray *albums = self.albumArray;
        NSInteger selectedRow = [albumTable selectedRow];
        if( selectedRow >= 0 && selectedRow < (NSInteger)[albums count])
            [self saveSortDescriptors: [albums objectAtIndex: selectedRow]];
    }
}

-(void)databaseOutlineColumnLayoutDidChange:(NSNotification*)notification
{
    if( notification.object == databaseOutline)
        [self saveDatabaseOutlineViewState];
}

-(void)loadSortDescriptors:(DicomAlbum*)album
{
    if ([[[NSApplication sharedApplication] currentEvent] modifierFlags] & NSEventModifierFlagCommand)
        return;
    
    if (_database && album)
    {
        BOOL wasRestoring = _restoringDatabaseOutlineViewState;
        _restoringDatabaseOutlineViewState = YES;
        @try
        {
            // load the sortDescriptor

            NSString* key = nil;
            if ([album isKindOfClass:[DicomAlbum class]])
                key = album.XID;
            else key = @"Database";

            NSDictionary* plist = [NSDictionary dictionaryWithContentsOfFile:self.databaseAlbumSortDescriptorsPlistPath];

            NSArray* a = [plist objectForKey:key];
            if (a) {
                [databaseOutline setSortDescriptors:HorosUnarchiveKeyedObject([a objectAtIndex:0], nil)];
                NSArray* cols = [a objectAtIndex:1];

                NSArray* tableColumns = [databaseOutline tableColumns];
                NSMutableArray* unvisitedColumns = [[tableColumns mutableCopy] autorelease];
                NSInteger index = 0;
                for (NSArray* col in cols) {
                    NSTableColumn* column = nil;
                    for (NSTableColumn* icolumn in tableColumns)
                        if ([icolumn.identifier isEqualToString:[col objectAtIndex:0]]) {
                            column = icolumn;
                            break;
                        }
                    if (column) {
                        [unvisitedColumns removeObject:column];
                        if ([databaseOutline columnWithIdentifier:column.identifier] == -1)
                            [databaseOutline addTableColumn:column];
                        [column setHidden:NO];
                        [column setWidth:[[col objectAtIndex:1] integerValue]];
                        [databaseOutline moveColumn:[databaseOutline columnWithIdentifier:column.identifier] toColumn:index++];
                    } else {
                        DLog(@"Warning: invalid column identifier %@", col);
                    }
                }
                for (NSTableColumn* column in unvisitedColumns)
                    [column setHidden:YES];
            }
        }
        @finally
        {
            _restoringDatabaseOutlineViewState = wasRestoring;
        }
    }
}

-(DicomAlbum*)_albumWithID:(id)theId {
    if ([theId isKindOfClass:[NSManagedObjectID class]])
        return [_database objectWithID:theId];
    if (theId)
        return (id)[NSDictionary dictionary];
    return nil;
}

-(void)saveLoadAlbumsSortDescriptors
{
    if (!databaseOutline)
        return;
    
    static id previousSelectedAlbumId = nil;
    static void* previousDatabase = nil;
    if (_database != previousDatabase)
    {
        [previousSelectedAlbumId release];
        previousSelectedAlbumId = nil;
    }
    previousDatabase = _database;
    
    NSArray* albums = self.albumArray;
    if (albums.count == 0)
        return;
    
    if (previousSelectedAlbumId)
        [self saveSortDescriptors:[self _albumWithID:previousSelectedAlbumId]];
    
    DicomAlbum* selectedAlbum = nil;
    
    NSInteger selection = albumTable.selectedRow;
    if( selection >= 0)
    {
        selectedAlbum = [albums objectAtIndex:selection];
        if ([selectedAlbum isEqual:previousSelectedAlbumId])
            return;
    }
    
    [previousSelectedAlbumId release];
    if (!_database)
        previousSelectedAlbumId = nil;
    else previousSelectedAlbumId = [selectedAlbum isKindOfClass:[DicomAlbum class]]? [[((NSManagedObject *) selectedAlbum) objectID] retain] : [[NSDictionary dictionary] retain];
    
    if (previousSelectedAlbumId)
        [self loadSortDescriptors:[self _albumWithID:previousSelectedAlbumId]];
}

- (void) comparativeRetrieve:(DCMTKStudyQueryNode*) study
{
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    
    if( comparativeRetrieveQueue == nil)
        comparativeRetrieveQueue = [[NSMutableArray alloc] init];
    
#define MAX_CONCURRENT_comparativeRetrieve 5
    static dispatch_semaphore_t sid = 0;
    if (!sid)
        sid = dispatch_semaphore_create(MAX_CONCURRENT_comparativeRetrieve);
    
    dispatch_semaphore_wait(sid, DISPATCH_TIME_FOREVER);
    
    if( [[NSThread currentThread] isCancelled] == NO)
    {
        @synchronized( comparativeRetrieveQueue)
        {
            [comparativeRetrieveQueue addObject: study];
        }
        
        int copy = [[NSUserDefaults standardUserDefaults] integerForKey: @"ListenerCompressionSettings"];
        [[NSUserDefaults standardUserDefaults] setInteger: 0 forKey: @"ListenerCompressionSettings"]; //No time for decompression....
        
        [QueryController retrieveStudies: [NSArray arrayWithObject: study] showErrors: NO checkForPreviousAutoRetrieve: NO];
        
        DicomDatabase *idb = [[DicomDatabase activeLocalDatabase] independentDatabase];
        
        [idb importFilesFromIncomingDir];
        
        //Files in the decompress/compress thread?
        if( [idb waitForCompressThread])
            [idb importFilesFromIncomingDir];
        
        [[NSUserDefaults standardUserDefaults] setInteger: copy forKey: @"ListenerCompressionSettings"];
        
        @synchronized( comparativeRetrieveQueue)
        {
            [comparativeRetrieveQueue removeObject: study];
        }
    }
    dispatch_semaphore_signal(sid);
    
    [pool release];
}

- (void) retrieveComparativeStudy: (DCMTKStudyQueryNode*) study select: (BOOL) select open: (BOOL) open
{
    [self retrieveComparativeStudy: study select: select open: open showGUI: YES];
}

- (void) retrieveComparativeStudy: (DCMTKStudyQueryNode*) study select: (BOOL) select open: (BOOL) open showGUI: (BOOL) showGUI
{
    BOOL retrieveStudy = YES;
    
    @synchronized( comparativeRetrieveQueue)
    {
        if( [comparativeRetrieveQueue containsObject: study])
            retrieveStudy = NO;
    }
    
    if( retrieveStudy)
    {
        WaitRendering *w = nil;
        
        if( showGUI)
            w = [[[WaitRendering alloc] init: NSLocalizedString(@"Retrieving...", nil)] autorelease];
        [w showWindow: self];
        
        NSThread *t = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(comparativeRetrieve:) object:study] autorelease];
        t.name = NSLocalizedString( @"Retrieving images...", nil);
        t.status = N2LocalizedSingularPluralCount( 1, NSLocalizedString(@"study", nil), NSLocalizedString(@"studies", nil));
        t.supportsCancel = YES;
        [[ThreadsManager defaultManager] addThreadAndStart: t];
        
        if( showGUI)
            [NSThread sleepForTimeInterval: 0.5];
        [w close];
    }
    
    // see refreshComparativeStudiesIfNeeded timer
    if( open || select)
    {
        comparativeStudyWaitedToOpen = open;
        comparativeStudyWaitedToSelect = select;
        [comparativeStudyWaited release];
        comparativeStudyWaited = [study retain];
        comparativeStudyWaitedTime = [NSDate timeIntervalSinceReferenceDate];
    }
}

- (void) doubleClickComparativeStudy: (id) sender
{
    [self checkIfLocalStudyHasMoreOrSameNumberOfImagesOfADistantStudy: nil];
    
    NSInteger row = comparativeTable.selectedRow;
    if (row < 0 || row >= (NSInteger)comparativeStudies.count) return;
    id study = [comparativeStudies objectAtIndex:row];
    
    if( study)
    {
        if( [study isDistant])
        {
            // Check to see if already in retrieving mode, if not download it
            [self retrieveComparativeStudy: study select: YES open: NO];
        }
        else
        {
            [self selectThisStudy: study];
            [[self window] makeFirstResponder: databaseOutline];
            [self databaseOpenStudy: study];
        }
    }
}

- (void)tableViewSelectionDidChange:(NSNotification*)aNotification
{
    @try
    {
        if (aNotification.object == albumTable)
        {
            NSArray	*albumArray = self.albumArray;

            previousNoOfFiles = -1; // The same study can expose a different subset of series.
            
            self.selectedAlbumName = nil;
            
            if( [albumArray count] > albumTable.selectedRow)
                self.selectedAlbumName = [[albumArray objectAtIndex: albumTable.selectedRow] valueForKey: @"name"];
            
            if( [[NSUserDefaults standardUserDefaults] boolForKey: @"clearSearchAndTimeIntervalWhenSelectingAlbum"])
            {
                // Clear search field
                [self setSearchString: nil];
                
                // Clear the time interval
                if( [[[CustomIntervalPanel sharedCustomIntervalPanel] window] isVisible] == NO)
                    [self setTimeIntervalType: 0];
                
                [self setModalityFilter: nil];
            }
            else
                [self setSearchString: self.searchString];
            
            // Distant Smart Albums
            if( [[NSUserDefaults standardUserDefaults] boolForKey: @"searchForSmartAlbumStudiesOnDICOMNodes"] && albumTable.selectedRow > 0)
            {
                if( [albumArray count] > albumTable.selectedRow)
                {
                    DicomAlbum *album = [albumArray objectAtIndex: albumTable.selectedRow];
                    
                    if( [[album valueForKey:@"smartAlbum"] boolValue] == YES)
                    {
                        [NSThread detachNewThreadSelector: @selector(searchForSmartAlbumDistantStudies:) toTarget:self withObject: album.name];
                    }
                }
            }
            
            // outlineview sortdescriptors
            
            [self saveLoadAlbumsSortDescriptors];
        }
        
        if (aNotification.object == comparativeTable)
        {
            if( comparativeTable.selectedRow >= 0 && comparativeTable.selectedRow < comparativeStudies.count)
            {
                id study = [comparativeStudies objectAtIndex: comparativeTable.selectedRow];
                
                if( study && dontSelectStudyFromComparativeStudies == NO)
                {
                    {
                        if( [self selectThisStudy: study] && [[self window] firstResponder] != searchField && [[self window] firstResponder] != searchField.currentEditor)
                            [[self window] makeFirstResponder: databaseOutline];
                    }
                }
            }
        }
    }
    @catch (NSException *e)
    {
        NSLog( @"tableViewSelectionDidChange exception: %@", e);
        [e printStackTrace];
    }
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ
#pragma mark-
#pragma mark Metal viewer functions

- (BOOL)canOpenMetal3DForCurrentSelection
{
    if( [[databaseOutline selectedRowIndexes] count] != 1)
        return NO;

    NSInteger row = [databaseOutline selectedRow];
    if( row < 0)
        return NO;

    id object = [databaseOutline itemAtRow: row];
    if( object == nil || [object respondsToSelector:@selector(isDistant)] == NO || [object isDistant])
        return NO;

    if( [object respondsToSelector:@selector(entity)] && [[object entity] isEqual: _database.seriesEntity])
        return YES;

    return NO;
}

- (IBAction)openMetal3DViewer:(id)sender
{
    NSMutableArray *selectedItems = [NSMutableArray array];

    if (([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        [self filesForDatabaseMatrixSelection:selectedItems onlyImages:YES];
    else
        [self filesForDatabaseOutlineSelection:selectedItems onlyImages:YES];

    if ([selectedItems count] == 0)
    {
        NSBeep();
        return;
    }

    [self openMetal3DViewerForImages:selectedItems];
}

- (void)openMetal3DViewerForImages:(NSArray*)loadList
{
    [self openVolumeImages:loadList launcherName:@"HorosMetal3DViewerLauncher"];
}

- (IBAction)openFaceOff:(id)sender
{
    NSMutableArray *images = [NSMutableArray array];
    if (([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        [self filesForDatabaseMatrixSelection:images onlyImages:YES];
    else
        [self filesForDatabaseOutlineSelection:images onlyImages:YES];

    if (images.count == 0 || (images.count == 1 && [[[images objectAtIndex:0] valueForKey:@"numberOfFrames"] integerValue] < 2)) {
        HorosPresentCriticalAlert(@"FaceOff", @"Select one CT or MRI series with at least two images.", @"OK", nil, nil);
        return;
    }
    NSManagedObject *series = [[images objectAtIndex:0] valueForKey:@"series"];
    NSString *modality = [[series valueForKey:@"modality"] uppercaseString];
    if (!([modality isEqualToString:@"CT"] || [modality isEqualToString:@"MR"])) {
        HorosPresentCriticalAlert(@"FaceOff", @"FaceOff currently supports CT and MRI series only.", @"OK", nil, nil);
        return;
    }
    for (NSManagedObject *image in images) {
        if (![[image valueForKey:@"series"] isEqual:series]) {
            HorosPresentCriticalAlert(@"FaceOff", @"Select one CT or MRI series at a time.", @"OK", nil, nil);
            return;
        }
    }
    [self openVolumeImages:images launcherName:@"HorosFaceOffLauncher"];
}

- (IBAction)openFrameViewer:(id)sender
{
    NSMutableArray *images = [NSMutableArray array];
    if (([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        [self filesForDatabaseMatrixSelection:images onlyImages:YES];
    else
        [self filesForDatabaseOutlineSelection:images onlyImages:YES];
    if (images.count == 0) { NSBeep(); return; }
    NSManagedObject *series = [[images objectAtIndex:0] valueForKey:@"series"];
    for (NSManagedObject *image in images)
        if (![[image valueForKey:@"series"] isEqual:series])
        {
            HorosPresentCriticalAlert(@"Frame", @"Select one MRI or CT series for Frame planning.", @"OK", nil, nil);
            return;
        }
    [self openVolumeImages:images launcherName:@"HorosFrameViewerLauncher"];
}

- (void)openVolumeImages:(NSArray*)loadList launcherName:(NSString*)launcherName
{
    if ([loadList count] == 0)
        return;

    BOOL multiFrame = NO;
    NSMutableArray *viewerPix = nil;
    NSMutableArray *correspondingObjects = nil;

    NSManagedObject *curFile = [loadList objectAtIndex:0];
    if ([loadList count] == 1 && ([[curFile valueForKey:@"numberOfFrames"] intValue] > 1 || [[curFile valueForKey:@"numberOfSeries"] intValue] > 1))
        multiFrame = YES;

    viewerPix = [[NSMutableArray alloc] initWithCapacity:0];
    correspondingObjects = [[NSMutableArray alloc] initWithCapacity:0];

    if (multiFrame)
    {
        NSManagedObject *multiFrameObject = [loadList objectAtIndex:0];
        int numberOfFrames = [[multiFrameObject valueForKey:@"numberOfFrames"] intValue];
        NSString *resolvedPath = [multiFrameObject respondsToSelector:@selector(completePathResolved)] ? [multiFrameObject valueForKey:@"completePathResolved"] : [multiFrameObject valueForKey:@"completePath"];
        
        for (unsigned long i = 0; i < numberOfFrames; i++)
        {
            DCMPix *dcmPix = [[DCMPix alloc] initWithPath:resolvedPath :i :numberOfFrames :nil :i :[[multiFrameObject valueForKeyPath:@"series.id"] intValue] isBonjour:![_database isLocal] imageObj:multiFrameObject];
            
            if (dcmPix)
            {
                [viewerPix addObject:dcmPix];
                [correspondingObjects addObject:multiFrameObject];
                [dcmPix release];
            }
        }
    }
    else
    {
        for (unsigned long i = 0; i < [loadList count]; i++)
        {
            NSManagedObject *imageObject = [loadList objectAtIndex:i];
            NSString *resolvedPath = [imageObject respondsToSelector:@selector(completePathResolved)] ? [imageObject valueForKey:@"completePathResolved"] : [imageObject valueForKey:@"completePath"];
            DCMPix *dcmPix = [[DCMPix alloc] initWithPath:resolvedPath :i :[loadList count] :nil :[[imageObject valueForKey:@"frameID"] intValue] :[[imageObject valueForKeyPath:@"series.id"] intValue] isBonjour:![_database isLocal] imageObj:imageObject];
            
            if (dcmPix)
            {
                [viewerPix addObject:dcmPix];
                [correspondingObjects addObject:imageObject];
                [dcmPix release];
            }
        }
    }
    
    if ([viewerPix count] == 0)
    {
        HorosPresentCriticalAlert(NSLocalizedString(@"Files not available", nil), NSLocalizedString(@"No readable files were found in this selection.", nil), NSLocalizedString(@"OK", nil), nil, nil);
        [viewerPix release];
        [correspondingObjects release];
        return;
    }
    
    NSManagedObject *firstObject = [correspondingObjects objectAtIndex:0];
    NSString *patientName = [firstObject valueForKeyPath:@"series.study.name"] ?: NSLocalizedString(@"Patient", nil);
    NSString *seriesName = [firstObject valueForKeyPath:@"series.name"] ?: NSLocalizedString(@"Series", nil);
    NSString *title = [NSString stringWithFormat:@"%@ - %@", patientName, seriesName];
    NSDictionary *context = [NSDictionary dictionaryWithObjectsAndKeys:viewerPix, @"pixList", title, @"title", nil];
    
    Class launcherClass = NSClassFromString(launcherName);
    if (launcherClass)
    {
        if (![launcherName isEqualToString:@"HorosFaceOffLauncher"])
            [self markImagesAsOpened:correspondingObjects];
        [launcherClass launchWithContext:context];
    }
    else
    {
        HorosPresentCriticalAlert(NSLocalizedString(@"Viewer unavailable", nil), NSLocalizedString(@"The requested viewer is not available in this build.", nil), NSLocalizedString(@"OK", nil), nil, nil);
    }
    
    [viewerPix release];
    [correspondingObjects release];
}

- (IBAction)openMetalViewer:(id)sender
{
    NSMutableArray *selectedItems = [NSMutableArray array];
    
    if (([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        [self filesForDatabaseMatrixSelection:selectedItems onlyImages:YES];
    else
        [self filesForDatabaseOutlineSelection:selectedItems onlyImages:YES];
    
    if ([selectedItems count] == 0)
    {
        NSBeep();
        return;
    }
    
    [self openMetalViewerForImages:selectedItems];
}

- (void)openMetalViewerForImages:(NSArray*)loadList
{
    [self openMetalViewerForImages:loadList forceDynamicInterpretation:NO];
}

- (void)markImagesAsOpened:(NSArray*)images
{
    if ([images count] == 0)
        return;

    NSMutableSet *openedSeries = [NSMutableSet set];
    NSMutableSet *openedStudies = [NSMutableSet set];
    for (NSManagedObject *image in images)
    {
        NSManagedObject *series = [image valueForKey:@"series"];
        NSManagedObject *study = [image valueForKeyPath:@"series.study"];
        if (series)
            [openedSeries addObject:series];
        if (study)
            [openedStudies addObject:study];
    }

    NSDate *openedDate = [NSDate date];
    for (NSManagedObject *series in openedSeries)
        [series setValue:openedDate forKey:@"dateOpened"];
    for (NSManagedObject *study in openedStudies)
        [study setValue:openedDate forKey:@"dateOpened"];
    [self.database save];
}

- (void)markStudiesAsOpened:(NSArray*)studies
{
    if ([studies count] == 0)
        return;

    NSDate *openedDate = [NSDate date];
    for (NSManagedObject *study in studies)
        [study setValue:openedDate forKey:@"dateOpened"];
    [self.database save];
}

- (void)openMetalViewerForImages:(NSArray*)loadList forceDynamicInterpretation:(BOOL)forceDynamicInterpretation
{
    [self presentMetalViewerForImages:loadList forceDynamicInterpretation:forceDynamicInterpretation addToCurrentViewer:NO];
}

- (void)addMetalViewerPatientForImages:(NSArray*)loadList
{
    [self presentMetalViewerForImages:loadList forceDynamicInterpretation:NO addToCurrentViewer:YES];
}

- (void)presentMetalViewerForImages:(NSArray*)loadList forceDynamicInterpretation:(BOOL)forceDynamicInterpretation addToCurrentViewer:(BOOL)addToCurrentViewer
{
    if ([loadList count] == 0)
        return;

    NSManagedObject *selectedObject = [loadList objectAtIndex:0];
    NSManagedObject *selectedSeries = [[selectedObject valueForKey:@"type"] isEqualToString:@"Series"]
        ? selectedObject
        : [selectedObject valueForKey:@"series"];
    if ([self isDICOMSegmentationSeries:selectedSeries])
    {
        NSManagedObject *study = [selectedSeries valueForKey:@"study"];
        if (study)
            [self openMetalViewerForDatabaseObject:study];
        return;
    }
    
    BOOL multiFrame = NO;
    NSMutableArray *viewerPix = nil;
    NSMutableArray *correspondingObjects = nil;
    
    NSManagedObject *curFile = [loadList objectAtIndex:0];
    if ([loadList count] == 1 && ([[curFile valueForKey:@"numberOfFrames"] intValue] > 1 || [[curFile valueForKey:@"numberOfSeries"] intValue] > 1))
        multiFrame = YES;
    
    viewerPix = [[NSMutableArray alloc] initWithCapacity:0];
    correspondingObjects = [[NSMutableArray alloc] initWithCapacity:0];
    if (multiFrame)
    {
        NSManagedObject *multiFrameObject = [loadList objectAtIndex:0];
        int numberOfFrames = [[multiFrameObject valueForKey:@"numberOfFrames"] intValue];
        NSString *resolvedPath = [multiFrameObject respondsToSelector:@selector(completePathResolved)] ? [multiFrameObject valueForKey:@"completePathResolved"] : [multiFrameObject valueForKey:@"completePath"];
        
        for (unsigned long i = 0; i < numberOfFrames; i++)
        {
            DCMPix *dcmPix = [[DCMPix alloc] initWithPath:resolvedPath :i :numberOfFrames :nil :i :[[multiFrameObject valueForKeyPath:@"series.id"] intValue] isBonjour:![_database isLocal] imageObj:multiFrameObject];
            
            if (dcmPix)
            {
                [viewerPix addObject:dcmPix];
                [correspondingObjects addObject:multiFrameObject];
                [dcmPix release];
            }
        }
    }
    else
    {
        for (unsigned long i = 0; i < [loadList count]; i++)
        {
            NSManagedObject *imageObject = [loadList objectAtIndex:i];
            NSString *resolvedPath = [imageObject respondsToSelector:@selector(completePathResolved)] ? [imageObject valueForKey:@"completePathResolved"] : [imageObject valueForKey:@"completePath"];
            DCMPix *dcmPix = [[DCMPix alloc] initWithPath:resolvedPath :i :[loadList count] :nil :[[imageObject valueForKey:@"frameID"] intValue] :[[imageObject valueForKeyPath:@"series.id"] intValue] isBonjour:![_database isLocal] imageObj:imageObject];
            
            if (dcmPix)
            {
                [viewerPix addObject:dcmPix];
                [correspondingObjects addObject:imageObject];
                [dcmPix release];
            }
        }
    }
    
    if ([viewerPix count] == 0)
    {
        HorosPresentCriticalAlert(NSLocalizedString(@"Files not available", nil), NSLocalizedString(@"No readable files were found in this selection.", nil), NSLocalizedString(@"OK", nil), nil, nil);
        [viewerPix release];
        [correspondingObjects release];
        return;
    }
    NSManagedObject *firstObject = [correspondingObjects objectAtIndex:0];
    NSString *patientName = [firstObject valueForKeyPath:@"series.study.name"] ?: NSLocalizedString(@"Patient", nil);
    NSString *seriesName = [firstObject valueForKeyPath:@"series.name"] ?: NSLocalizedString(@"Series", nil);
    NSString *title = [NSString stringWithFormat:@"%@ - %@", patientName, seriesName];
    NSDictionary *context = [NSDictionary dictionaryWithObjectsAndKeys:
                             viewerPix, @"pixList",
                             title, @"title",
                             [NSNumber numberWithBool:forceDynamicInterpretation], @"forceDynamicInterpretation",
                             nil];
    
    Class launcherClass = NSClassFromString(@"HorosMetalViewerLauncher");
    if (launcherClass)
    {
        [self markImagesAsOpened:correspondingObjects];

        if (addToCurrentViewer)
            [launcherClass addPatientWithContext:context];
        else
            [launcherClass launchWithContext:context];
    }
    else
    {
        HorosPresentCriticalAlert(NSLocalizedString(@"Metal Viewer", nil), NSLocalizedString(@"The Metal viewer is not available in this build.", nil), NSLocalizedString(@"OK", nil), nil, nil);
    }
    
    [viewerPix release];
    [correspondingObjects release];
}

- (void)addDatabaseObjectToCurrentMetalViewer:(id)sender
{
    NSInteger row = [databaseOutline clickedRow];
    if (row < 0)
        row = [databaseOutline selectedRow];
    if (row < 0)
    {
        NSBeep();
        return;
    }
    id selectedItem = [databaseOutline itemAtRow:row];
    NSManagedObject *item = [selectedItem isKindOfClass:[NSManagedObject class]] ? selectedItem : nil;
    if (item)
        [self addMetalViewerPatientForDatabaseObject:item];
    else
        NSBeep();
}

- (void)addMetalViewerPatientForDatabaseObject:(NSManagedObject*)item
{
    NSMutableArray *loadList = [NSMutableArray array];
    NSString *itemType = [item valueForKey:@"type"];
    NSManagedObject *study = nil;
    NSManagedObject *itemSeries = nil;

    if ([itemType isEqualToString:@"Series"])
        itemSeries = item;
    else if ([itemType isEqualToString:@"Image"])
        itemSeries = [item valueForKey:@"series"];

    if ([self isDICOMSegmentationSeries:itemSeries])
    {
        item = [itemSeries valueForKey:@"study"];
        itemType = [item valueForKey:@"type"];
    }

    if ([itemType isEqualToString:@"Image"])
    {
        [loadList addObject:item];
        study = [item valueForKeyPath:@"series.study"];
    }
    else if ([itemType isEqualToString:@"Series"])
    {
        [loadList addObjectsFromArray:[self childrenArray:item onlyImages:YES]];
        study = [item valueForKey:@"study"];
    }
    else if ([itemType isEqualToString:@"Study"])
    {
        study = item;
        NSArray *seriesToOpen = [self seriesCollectionSeriesForStudy:(DicomStudy*)item onlyImages:YES];
        for (NSManagedObject *series in seriesToOpen)
        {
            if ([self isDICOMSegmentationSeries:series] == NO)
                [loadList addObjectsFromArray:[self childrenArray:series onlyImages:YES]];
        }
    }

    if ([loadList count] == 0)
    {
        NSBeep();
        return;
    }
    if (study)
        [[AppController sharedAppController] addStudyToRecentStudiesMenu:[study objectID]];
    [self addMetalViewerPatientForImages:loadList];
}

- (void)openMetalViewerForSurgicalProcedure:(SurgicalProcedureEvent *)event
{
    NSManagedObject *backingStudy = event.backingStudyXID.length
        ? [self.database objectWithID:[NSManagedObject UidForXid:event.backingStudyXID]] : nil;
    NSMutableOrderedSet *images = [NSMutableOrderedSet orderedSet];
    NSManagedObject *firstImagingStudy = nil;
    if (backingStudy && !backingStudy.isDeleted)
    {
        for (NSManagedObject *study in [self studiesForDisplayOnlyThisPatientMatchingStudy:backingStudy])
        {
            for (NSManagedObject *series in [self childrenArray:study onlyImages:YES])
            {
                if ([self isDICOMSegmentationSeries:series])
                    continue;
                NSArray *seriesImages = [self childrenArray:series onlyImages:YES];
                if (seriesImages.count)
                {
                    if (firstImagingStudy == nil)
                        firstImagingStudy = study;
                    [images addObjectsFromArray:seriesImages];
                }
            }
        }
    }
    if (images.count)
    {
        [[AppController sharedAppController] addStudyToRecentStudiesMenu:firstImagingStudy.objectID];
        [self openMetalViewerForImages:images.array];
    }
    else
        HorosPresentCriticalAlert(NSLocalizedString(@"No associated images", nil),
            NSLocalizedString(@"No imaging studies are available in this database for this surgical procedure's patient.", nil),
            NSLocalizedString(@"OK", nil), nil, nil);
}

- (void)openMetalViewerForDatabaseObject:(NSManagedObject*)item
{
    NSMutableArray *loadList = [NSMutableArray array];
    NSString *itemType = [item valueForKey:@"type"];
    NSManagedObject *study = nil;

    NSManagedObject *itemSeries = nil;
    if( [itemType isEqualToString:@"Series"])
        itemSeries = item;
    else if( [itemType isEqualToString:@"Image"])
        itemSeries = [item valueForKey:@"series"];

    if( [self isDICOMSegmentationSeries:itemSeries])
    {
        item = [itemSeries valueForKey:@"study"];
        itemType = [item valueForKey:@"type"];
    }

    if( [itemType isEqualToString:@"Image"])
    {
        [loadList addObject:item];
        study = [item valueForKeyPath:@"series.study"];
    }
    else if( [itemType isEqualToString:@"Series"])
    {
        [loadList addObjectsFromArray:[self childrenArray:item onlyImages:YES]];
        study = [item valueForKey:@"study"];
    }
    else if( [itemType isEqualToString:@"Study"])
    {
        study = item;
        NSArray *seriesToOpen = [self seriesCollectionSeriesForStudy:(DicomStudy*)item onlyImages:YES];
        for( NSManagedObject *series in seriesToOpen)
        {
            if( [self isDICOMSegmentationSeries:series] == NO)
                [loadList addObjectsFromArray:[self childrenArray:series onlyImages:YES]];
        }
    }

    if( [loadList count])
    {
        if( study)
            [[AppController sharedAppController] addStudyToRecentStudiesMenu:[study objectID]];
        [self openMetalViewerForImages:loadList];
    }
    else
        NSBeep();
}

- (void) viewerDICOM: (id)sender
{
    [self openMetalViewer:sender];
}


//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ



//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

- (void) viewerDICOMROIsImages:(id) sender
{
    NSArray *roisImagesArray = [self ROIImages: sender];
    
    if( [roisImagesArray count])
        [self openMetalViewerForImages:roisImagesArray];
    else
        HorosPresentInformationalAlert(NSLocalizedString(@"ROIs Images", nil), NSLocalizedString(@"No images containing ROIs are found in this selection.", nil), NSLocalizedString(@"OK",nil), nil, nil);
}

- (void) viewerDICOMKeyImages:(id) sender
{
    NSMutableArray *selectedItems = [NSMutableArray array];
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        [self filesForDatabaseMatrixSelection:selectedItems onlyImages:YES];
    else
        [self filesForDatabaseOutlineSelection:selectedItems onlyImages:YES];

    NSMutableArray *keyImages = [NSMutableArray array];
    for( NSManagedObject *image in selectedItems)
    {
        if( [[image valueForKey:@"isKeyImage"] boolValue])
            [keyImages addObject:image];
    }

    if( [keyImages count])
        [self openMetalViewerForImages:keyImages];
    else if( [selectedItems count] &&
             HorosPresentInformationalAlert(NSLocalizedString(@"Key Images", nil), NSLocalizedString(@"No key images in these images.", nil), NSLocalizedString(@"All Images", nil), NSLocalizedString(@"Cancel", nil), nil) == HorosAlertResponseFirstButton)
        [self openMetalViewerForImages:selectedItems];
    else if( [selectedItems count] == 0)
        NSBeep();
}

#pragma mark GUI functions

+ (unsigned int)_currentModifierFlags
{
    unsigned int flags = 0;
    NSUInteger currentKeyModifiers = [NSEvent modifierFlags];
    if (currentKeyModifiers & NSEventModifierFlagCommand)
        flags |= NSEventModifierFlagCommand;
    if (currentKeyModifiers & NSEventModifierFlagShift)
        flags |= NSEventModifierFlagShift;
    if (currentKeyModifiers & NSEventModifierFlagOption)
        flags |= NSEventModifierFlagOption;
    if (currentKeyModifiers & NSEventModifierFlagControl)
        flags |= NSEventModifierFlagControl;
    
    return flags;
}

// For the DB: fullscreen is equivalent to 'go to the search field'

- (IBAction) switchSoundex: (id)sender
{
    [self setSearchString: _searchString];
}

- (IBAction) searchField: (id)sender
{
    // Is the item available in the toolbar?
    NSArray	*visibleItems = [toolbar visibleItems];
    
    for( id toolbarItem in visibleItems)
    {
        if( [[toolbarItem itemIdentifier] isEqualToString: SearchToolbarItemIdentifier])
        {
            [self.window makeFirstResponder: searchField];
            return;
        }
    }
    
    HorosPresentCriticalAlert(NSLocalizedString(@"Search", nil), NSLocalizedString(@"The search field is currently not displayed in the toolbar. Customize your toolbar to add it.", nil), NSLocalizedString(@"OK", nil), nil, nil);
}

static BOOL HorosIsStaleTemporaryLocalDatabaseSource(NSDictionary *source)
{
    NSString *path = [source valueForKey:@"Path"];
    if (path.length == 0 || [[NSFileManager defaultManager] fileExistsAtPath:path])
        return NO;

    NSString *tempPath = [NSTemporaryDirectory() stringByResolvingSymlinksAndAliases];
    NSString *standardizedPath = [path stringByStandardizingPath];
    NSString *resolvedPath = [standardizedPath stringByResolvingSymlinksAndAliases];
    NSString *candidatePath = resolvedPath.length ? resolvedPath : standardizedPath;

    if (![candidatePath hasPrefix:tempPath])
        return NO;

    NSString *databaseFolderName = candidatePath.lastPathComponent;
    NSString *parentFolderName = candidatePath.stringByDeletingLastPathComponent.lastPathComponent;
    return [databaseFolderName hasPrefix:@"Horos_"] && [parentFolderName hasPrefix:@"Horos_"];
}

- (id)initWithWindow: (NSWindow *)window
{
    
    [AppController initialize];
    
    for( int i = 0 ; i < [[NSScreen screens] count] ; i++)
    {
        visibleScreenRect[ i] = [[[NSScreen screens] objectAtIndex: i] visibleFrame];
    }
    
    self = [super initWithWindow: window];
    if( self)
    {
        // Remove identical local sources, and prune old temporary databases whose backing folders are gone.
        
        NSArray *dbArray = [[NSUserDefaults standardUserDefaults] arrayForKey: @"localDatabasePaths"];
        NSMutableArray *filteredArray = [NSMutableArray arrayWithCapacity: [dbArray count]];
        
        for( NSDictionary *dict in dbArray)
        {
            if( HorosIsStaleTemporaryLocalDatabaseSource( dict))
            {
                NSLog( @"Removing stale temporary database source: %@", [dict valueForKey: @"Path"]);
                continue;
            }

            BOOL duplicated = NO;
            
            for( NSDictionary *c in filteredArray)
            {
                if( c != dict)
                {
                    if( [[dict valueForKey:@"Path"] isEqualToString: [c valueForKey: @"Path"]])
                        duplicated = YES;
                }
            }
            
            if( duplicated == NO)
                [filteredArray addObject: dict];
        }
        
        [[NSUserDefaults standardUserDefaults] setObject: filteredArray forKey: @"localDatabasePaths"];
        
        if( [BrowserController _currentModifierFlags] & NSEventModifierFlagShift && [BrowserController _currentModifierFlags] & NSEventModifierFlagOption)
        {
            NSLog( @"WARNING ---- Protected Mode Activated");
            [DCMPix setRunOsiriXInProtectedMode: YES];
        }
        
        if( [DCMPix isRunOsiriXInProtectedModeActivated])
        {
            HorosPresentCriticalAlert(NSLocalizedString(@"Protected Mode", nil), NSLocalizedString(@"Horos is now running in Protected Mode (shift + option keys at startup): no images are displayed, allowing you to delete crashing or corrupted images/studies.", nil), NSLocalizedString(@"OK", nil), nil, nil);
        }
        
        _distantAlbumNoOfStudiesCache = [[NSMutableDictionary alloc] init];
        _albumNoOfStudiesCache = [[NSMutableArray alloc] init];
        databaseIndexDictionary = [[NSMutableDictionary alloc] initWithCapacity: 0];
        
        notFoundImage = [[NSImage imageNamed:@"FileNotFound.tif"] retain];
        
        
        pressedKeys = [[NSMutableString stringWithString:@""] retain];
        
        processorsLock = [[NSConditionLock alloc] initWithCondition: 1];
        
        DatabaseIsEdited = NO;
        
        previousBonjourIndex = -1;
        toolbarSearchItem = nil;
        
        _filterPredicateDescription = nil;
        _filterPredicate = nil;
        _fetchPredicate = nil;
        
        matrixViewArray = nil;
        
        previousNoOfFiles = 0;
        previousItem = nil;
        
        searchType = 7;
        self.timeIntervalType = 0;
        
        outlineViewArray = [[NSArray array] retain];
        browserWindow = self;
        
        [[NSUserDefaults standardUserDefaults] setInteger: [[NSUserDefaults standardUserDefaults] integerForKey: @"DEFAULT_DATABASELOCATION"] forKey: @"DATABASELOCATION"];
        [[NSUserDefaults standardUserDefaults] setObject: [[NSUserDefaults standardUserDefaults] stringForKey: @"DEFAULT_DATABASELOCATIONURL"] forKey: @"DATABASELOCATIONURL"];
        
        NSThread* thread = [NSThread currentThread];
        NSString* oldThreadName = thread.name;
        DicomDatabase* theDatabase = nil;
        [thread enterOperation];
        NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
        @try
        {
            
            theDatabase = [[DicomDatabase activeLocalDatabase] retain]; // explicitly released later
            
        }
        @catch (NSException* e)
        {
            N2LogExceptionWithStackTrace(e);
        }
        @finally
        {
            [thread exitOperation];
            [pool release];
        }
        
        thread.name = oldThreadName;
        self.database = [theDatabase autorelease]; // explicitly retained earlier
        
        previewPix = [[NSMutableArray alloc] init];
        previewPixThumbnails = [[NSMutableArray alloc] init];
        
        if( [[NSUserDefaults standardUserDefaults] integerForKey:@"LISTENERCHECKINTERVAL"] < 1)
            [[NSUserDefaults standardUserDefaults] setInteger:1 forKey:@"LISTENERCHECKINTERVAL"];
        
        [NSTimer scheduledTimerWithTimeInterval: 10 target:self selector:@selector(emptyDeleteQueue:) userInfo:self repeats:YES]; // 10
        [NSTimer scheduledTimerWithTimeInterval: 1 target:self selector:@selector(refreshComparativeStudiesIfNeeded:) userInfo:self repeats:YES];
        
        loadPreviewIndex = 0;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(alternateButtonPressed:) name:OsirixAlternateButtonPressedNotification object:nil];
    }
    return self;
}
- (void) setDBDate
{
    [TimeFormat release];
    TimeFormat = [[NSDateFormatter alloc] init];
    [TimeFormat setTimeStyle: NSDateFormatterShortStyle];
    
    [TimeWithSecondsFormat release];
    TimeWithSecondsFormat = [[NSDateFormatter alloc] init];
    [TimeWithSecondsFormat setTimeStyle: NSDateFormatterMediumStyle];
    
    [DateTimeWithSecondsFormat release];
    DateTimeWithSecondsFormat = [[NSDateFormatter alloc] init];
    [DateTimeWithSecondsFormat setDateStyle: NSDateFormatterShortStyle];
    [DateTimeWithSecondsFormat setTimeStyle: NSDateFormatterMediumStyle];
    
    [[[databaseOutline tableColumnWithIdentifier: @"dateOpened"] dataCell] setFormatter:[NSUserDefaults dateTimeFormatter]];
    [[[databaseOutline tableColumnWithIdentifier: @"date"] dataCell] setFormatter:[NSUserDefaults dateTimeFormatter]];
    [[[databaseOutline tableColumnWithIdentifier: @"dateAdded"] dataCell] setFormatter:[NSUserDefaults dateTimeFormatter]];
    
    [[[databaseOutline tableColumnWithIdentifier: @"dateOfBirth"] dataCell] setFormatter:[NSUserDefaults dateFormatter]];
    [[[databaseOutline tableColumnWithIdentifier: @"reportURL"] dataCell] setFormatter:[NSUserDefaults dateFormatter]];
    [[[databaseOutline tableColumnWithIdentifier: @"noFiles"] dataCell] setFormatter: decimalNumberFormatter];
    [self refreshVisibleDatabaseOutlineCellsForStudyIDs:nil];
    [self refreshComparativeHistoryViews];
}

+ (NSString*) DateTimeWithSecondsFormat:(NSDate*) t
{
    NSString *s = nil;
    
    @synchronized( [[BrowserController currentBrowser] DateTimeWithSecondsFormat])
    {
        s = [[[BrowserController currentBrowser] DateTimeWithSecondsFormat] stringFromDate: t];
    }
    
    return s;
}

+ (NSString*) TimeWithSecondsFormat:(NSDate*) t
{
    NSString *s = nil;
    
    @synchronized( [[BrowserController currentBrowser] TimeWithSecondsFormat])
    {
        s = [[[BrowserController currentBrowser] TimeWithSecondsFormat] stringFromDate: t];
    }
    
    return s;
}

+ (NSString*) TimeFormat:(NSDate*) t
{
    NSString *s = nil;
    
    @synchronized( [[BrowserController currentBrowser] TimeFormat])
    {
        s = [[[BrowserController currentBrowser] TimeFormat] stringFromDate: t];
    }
    return s;
}

- (NSDateFormatter*)DateOfBirthFormat // __deprecated
{
    return  [NSUserDefaults dateFormatter];
}

+ (NSString*)DateOfBirthFormat:(NSDate*)d // __deprecated
{
    return  [[NSUserDefaults dateFormatter] stringFromDate:d];
}

- (NSDateFormatter*)DateTimeFormat // __deprecated
{
    return [NSUserDefaults dateTimeFormatter];
}

+ (NSString*)DateTimeFormat:(NSDate*)d // __deprecated
{
    return [[NSUserDefaults dateTimeFormatter] stringFromDate:d];
}

-(void)menuWillOpen:(NSMenu*)menu // DATABASE contextual menu and ALBUMS contextualMenu
{
    if (menu == columnsMenu) {
        [self columnsMenuWillOpen];
        return;
    }
    
    [menu removeAllItems];
    
    BOOL isWritable = ![self.database isReadOnly];
    
    if (menu == [albumTable menu])
    {
        if ([self.database isLocal])
        {
            int row = [albumTable clickedRow];
            NSMenuItem* item;
            
            if (![_database isReadOnly])
            {
                item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Edit Album", nil) action:@selector(albumTableDoublePressed:) keyEquivalent:@""] autorelease];
                [item setTarget:self];
                [menu addItem:item];

                if (row > 0 && row < self.albumArray.count && [[self.albumArray objectAtIndex:row] isSeriesCollection]) {
                    item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Update Series Collection...", nil) action:@selector(updateSeriesCollection:) keyEquivalent:@""] autorelease];
                    [item setTarget:self];
                    [menu addItem:item];
                }
                
                [menu addItem: [NSMenuItem separatorItem]];
                
                item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Add Album", nil) action:@selector(addAlbum:) keyEquivalent:@""] autorelease];
                [item setTarget:self];
                [menu addItem:item];

                item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Add Series Collection", nil) action:@selector(addSeriesCollection:) keyEquivalent:@""] autorelease];
                [item setTarget:self];
                [menu addItem:item];
                
                item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Add Smart Album", nil) action:@selector(addSmartAlbum:) keyEquivalent:@""] autorelease];
                [item setTarget:self];
                [menu addItem:item];
                
                [menu addItem: [NSMenuItem separatorItem]];
                
                if (row > 0) { // index 0 is database, cannot be removed. Negative index = click on empty table (not on a particular item)
                    item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Delete Album", nil) action:@selector(removeAlbum:) keyEquivalent:@""] autorelease];
                    [item setTarget:self];
                    [menu addItem:item];
                    
                    [menu addItem: [NSMenuItem separatorItem]];
                }
            }
            
            item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Save Albums", nil) action:@selector(saveAlbums:) keyEquivalent:@""] autorelease];
            [item setTarget: self]; // required because the drawner is the first responder
            [menu addItem:item];
            
            item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Import Albums", nil) action:@selector(addAlbums:) keyEquivalent:@""] autorelease];
            [item setTarget: self]; // required because the drawner is the first responder
            [menu addItem:item];
            
            [menu addItem: [NSMenuItem separatorItem]];
            
            item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Create Default Albums", nil) action:@selector(defaultAlbums:) keyEquivalent:@""] autorelease];
            [item setTarget: self]; // required because the drawner is the first responder
            [menu addItem:item];
        }
        
        return;
    }
    
    [menu addItemWithTitle: NSLocalizedString(@"Display only this patient", nil) action: @selector(searchForCurrentPatient:) keyEquivalent:@""];
    NSMenuItem *patientQueryItem = [menu addItemWithTitle: NSLocalizedString(@"Query Selected Patient from Q&R Window...", nil) action: @selector(querySelectedStudy:) keyEquivalent:@""];
    NSInteger patientQueryRow = databaseOutline.clickedRow;
    if (patientQueryRow >= 0)
        patientQueryItem.representedObject = [databaseOutline itemAtRow:patientQueryRow];
    Class metalLauncherClass = NSClassFromString(@"HorosMetalViewerLauncher");
    [menu addItemWithTitle:NSLocalizedString(@"Open in Frame", nil) action:@selector(openFrameViewer:) keyEquivalent:@""];
    if (metalLauncherClass && [metalLauncherClass canAddPatientToCurrentViewer])
        [menu addItemWithTitle: NSLocalizedString(@"Add to Current Metal Planar Viewer", nil) action: @selector(addDatabaseObjectToCurrentMetalViewer:) keyEquivalent:@""];
    [menu addItemWithTitle: NSLocalizedString(@"Export to DICOM File(s)", nil) action: @selector(exportDICOMFile:) keyEquivalent:@""];
    
    [menu addItem: [NSMenuItem separatorItem]];
    [menu addItemWithTitle: NSLocalizedString(@"Export to DICOM Network Node", nil) action: @selector(export2PACS:) keyEquivalent:@""];
    [menu addItemWithTitle: NSLocalizedString(@"Export to Movie", nil) action: @selector(exportQuicktime:) keyEquivalent:@""];
    [menu addItemWithTitle: NSLocalizedString(@"Export to JPEG", nil) action: @selector(exportJPEG:) keyEquivalent:@""];
    [menu addItemWithTitle: NSLocalizedString(@"Export to TIFF", nil) action: @selector(exportTIFF:) keyEquivalent:@""];
    [menu addItemWithTitle: NSLocalizedString(@"Export to Email", nil)  action:@selector(sendMail:) keyEquivalent:@""];
    [menu addItemWithTitle: NSLocalizedString(@"Export ROI and Key Images as a DICOM Series", nil) action:@selector(exportROIAndKeyImagesAsDICOMSeries:) keyEquivalent:@""];
    
    if (isWritable) {
        [menu addItem: [NSMenuItem separatorItem]];
        [menu addItemWithTitle: NSLocalizedString(@"Merge Selected Studies", nil) action: @selector(mergeStudies:) keyEquivalent:@""];
        [menu addItemWithTitle: NSLocalizedString(@"Unify patient identity", nil) action: @selector(unifyStudies:) keyEquivalent:@""];
    }
    
    if (isWritable) {
        [menu addItem: [NSMenuItem separatorItem]];
        [menu addItemWithTitle: NSLocalizedString(@"Delete", nil) action: @selector(delItem:) keyEquivalent:@""];
    }
    
    NSArray *autoroutingRules = [[NSUserDefaults standardUserDefaults] arrayForKey: @"AUTOROUTINGDICTIONARY"];
    
    if(isWritable && [autoroutingRules count])
    {
        [menu addItem: [NSMenuItem separatorItem]];
        
        NSMenu *submenu = nil;
        
        if( [autoroutingRules count] > 0)
        {
            submenu = [[[NSMenu alloc] initWithTitle: NSLocalizedString(@"Apply this Routing Rule to Selection", nil)] autorelease];
            
            NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"All routing rules", nil)  action:@selector(applyRoutingRule:) keyEquivalent:@""] autorelease];
            [submenu addItem: item];
            [submenu addItem: [NSMenuItem separatorItem]];
            
            for( NSDictionary *routingRule in autoroutingRules)
            {
                NSString *s = [routingRule valueForKey: @"description"];
                
                if( [s length] > 0)
                    item = [[[NSMenuItem alloc] initWithTitle: [NSString stringWithFormat: @"%@ - %@", [routingRule valueForKey: @"name"], s] action: @selector(applyRoutingRule:) keyEquivalent:@""] autorelease];
                else
                    item = [[[NSMenuItem alloc] initWithTitle: [routingRule valueForKey: @"name"] action: @selector(applyRoutingRule:) keyEquivalent:@""] autorelease];
                
                [item setRepresentedObject: routingRule];
                
                if( [routingRule valueForKey:@"activated"] == nil || [[routingRule valueForKey:@"activated"] boolValue])
                    [item setEnabled: NO];
                else
                    [item setEnabled: NO];
                
                [submenu addItem: item];
            }
            
            item = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Apply this Routing Rule to Selection", nil)  action: nil keyEquivalent:@""] autorelease];
            [item setSubmenu: submenu];
            [menu addItem: item];
        }
    }
}

- (NSString*)databaseBuildTimestamp
{
    static NSString *timestamp = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSDate *buildDate = nil;
        NSString *executablePath = [[NSBundle mainBundle] executablePath];
        if( executablePath.length)
            buildDate = [[[NSFileManager defaultManager] attributesOfItemAtPath: executablePath error: nil] fileModificationDate];
        if( buildDate == nil)
            buildDate = [NSDate date];

        NSDateFormatter *formatter = [[[NSDateFormatter alloc] init] autorelease];
        [formatter setLocale: [[[NSLocale alloc] initWithLocaleIdentifier: @"en_US_POSIX"] autorelease]];
        [formatter setDateFormat: @"MMM-dd-yyyy HH:mm"];
        timestamp = [[formatter stringFromDate: buildDate] retain];
    });
    return timestamp;
}

- (void)configureDatabaseDescriptionFooter
{
    [databaseDescription setFont: [NSFont systemFontOfSize: 12]];
    [databaseDescription setTextColor: [NSColor redColor]];
}

-(void) awakeFromNib
{
    @try
    {
        
        NSRect r = NSMakeRect(0, 0, 0, 0);
        
        r = NSRectFromString( [[NSUserDefaults standardUserDefaults] stringForKey: @"DBWindowFrame"]);
        
        if( NSIsEmptyRect( r)) // No position for the window -> fullscreen
            [[self window] zoom: self];
        else
            [self.window setFrame: r display: YES];
        
        [self configureDatabaseDescriptionFooter];

        gHorizontalHistory = [[NSUserDefaults standardUserDefaults] boolForKey: @"horizontalHistory"];
        
        if( gHorizontalHistory)
        {
            NSSplitView * s = [[NSSplitView alloc] initWithFrame: splitViewVert.bounds];
            
            [s setDelegate: self];
            [s addSubview: comparativeScrollView];
            [s addSubview: matrixView];
            
            [splitViewVert addSubview: s];
            [splitViewVert addSubview: imageView];
            
            splitComparative = s;
        }
        
        [self setTableViewRowHeight];
        
        [self saveLoadAlbumsSortDescriptors];
        
        WaitRendering *wait = [[AppController sharedAppController] splashScreen];
        
        
        
        [oMatrix setIntercellSpacing:NSMakeSize(-1, -1)];
        
        [wait showWindow:self];
        
        
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(observeScrollerStyleDidChangeNotification:) name:@"NSPreferredScrollerStyleDidChangeNotification" object:nil];
        [self observeScrollerStyleDidChangeNotification:nil];
        
        @try
        {
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(previewMatrixScrollViewFrameDidChange:) name:NSViewFrameDidChangeNotification object:thumbnailsScrollView];
            [self previewMatrixScrollViewFrameDidChange:nil];
            
            // thumbnails : no background color
            [thumbnailsScrollView setDrawsBackground:NO];
            [[thumbnailsScrollView contentView] setDrawsBackground:NO];
            
            [self awakeSources];
            [oMatrix setDelegate:self];
            [oMatrix setSelectionByRect: NO];
            [oMatrix setDoubleAction:@selector(matrixDoublePressed:)];
            [oMatrix setFocusRingType: NSFocusRingTypeExterior];
            [oMatrix renewRows:0 columns: 0];
            
            [imageView setTheMatrix:oMatrix];
            
            
            [databaseOutline setAction:@selector(databasePressed:)];
            [databaseOutline setDoubleAction:@selector(databaseDoublePressed:)];
            [databaseOutline registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
            [databaseOutline setAllowsMultipleSelection:YES];
            [databaseOutline setAutosaveName: nil];
            [databaseOutline setAutosaveTableColumns: NO];
            [databaseOutline setAllowsTypeSelect: NO];
            
            [self setupToolbar];
            // NSMenu for DatabaseOutline
            NSMenu* menu = [[[NSMenu alloc] initWithTitle:@""] autorelease];
            [menu setDelegate:self];
            [databaseOutline setMenu:menu];
            
            [self addHelpMenu];
            
            _albumSidebarDelegate = [[HorosAlbumSidebarDelegate alloc] initWithBrowser:self];
            [albumTable setDelegate:_albumSidebarDelegate];
            [albumTable reloadData];
            [albumTable registerForDraggedTypes:BrowserController.DatabaseObjectXIDsPasteboardTypes];

            
            statesArray = [[NSArray arrayWithObjects:NSLocalizedString(@"empty", nil), NSLocalizedString(@"unread", nil), NSLocalizedString(@"reviewed", nil), NSLocalizedString(@"dictated", nil), NSLocalizedString(@"validated", nil), nil] retain];
            
            
            // Set International dates for columns
            [self setDBDate];
            
            if( [[NSUserDefaults standardUserDefaults] objectForKey: @"databaseColumns2"])
                [databaseOutline restoreColumnState: [[NSUserDefaults standardUserDefaults] objectForKey: @"databaseColumns2"]];
            
            if( [[NSUserDefaults standardUserDefaults] objectForKey: @"databaseSortDescriptor"])
            {
                NSDictionary	*sort = [[NSUserDefaults standardUserDefaults] objectForKey: @"databaseSortDescriptor"];
                {
                    if( [databaseOutline isColumnWithIdentifierVisible: [sort objectForKey:@"key"]])
                    {
                        NSSortDescriptor *prototype = [[databaseOutline tableColumnWithIdentifier: [sort objectForKey:@"key"]] sortDescriptorPrototype];
                        
                        [databaseOutline setSortDescriptors: [NSArray arrayWithObject: [[[NSSortDescriptor alloc] initWithKey:[sort objectForKey:@"key"] ascending:[[sort objectForKey:@"order"] boolValue]  selector: [prototype selector]] autorelease]]];
                    }
                    else
                        [databaseOutline setSortDescriptors:[NSArray arrayWithObject: [[[NSSortDescriptor alloc] initWithKey:@"name" ascending:YES selector:@selector(caseInsensitiveCompare:)] autorelease]]];
                }
            }
            else
                [databaseOutline setSortDescriptors:[NSArray arrayWithObject: [[[NSSortDescriptor alloc] initWithKey:@"name" ascending:YES selector:@selector(caseInsensitiveCompare:)] autorelease]]];
            
            [self loadSortDescriptors:nil];
            
            [databaseOutline selectRowIndexes: [NSIndexSet indexSetWithIndex: 0] byExtendingSelection:NO];
            [databaseOutline scrollRowToVisible: 0];
            [self buildColumnsMenu];
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(databaseOutlineColumnLayoutDidChange:) name:NSOutlineViewColumnDidMoveNotification object:databaseOutline];
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(databaseOutlineColumnLayoutDidChange:) name:NSOutlineViewColumnDidResizeNotification object:databaseOutline];
            
            self.modalityFilter = nil;
            
            activeSends = [[NSMutableDictionary dictionary] retain];
            sendLog = [[NSMutableArray array] retain];
            activeReceives = [[NSMutableDictionary dictionary] retain];
            receiveLog = [[NSMutableArray array] retain];
            
            // bonjour
            bonjourBrowser = [[BonjourBrowser alloc] initWithBrowserController:self];
            [self displayBonjourServices];
            
            [[NSUserDefaultsController sharedUserDefaultsController] addObserver:self forValuesKey:OsirixBonjourSharingIsActiveDefaultsKey options:NSKeyValueObservingOptionInitial context:bonjourBrowser];
            
            [splitDrawer restoreDefault: @"SplitDrawer"];
            [splitAlbums restoreDefault: @"SplitAlbums"];
            [splitViewHorz restoreDefault: @"SplitHorz2"];
            [splitComparative restoreDefault: @"SplitComparative"];
            [splitViewVert restoreDefault: @"SplitVert2"];
            
            if( gHorizontalHistory)
            {
                NSView* top = [[splitComparative subviews] objectAtIndex:0];
                BOOL hidden = [top isHidden] || [splitComparative isSubviewCollapsed: top];
                if( [[NSUserDefaults standardUserDefaults] boolForKey: @"SplitComparativeHidden"] != hidden)
                    [self comparativeToggle: self];
            }
            else
            {
                NSView* right = [[splitComparative subviews] objectAtIndex:1];
                BOOL hidden = [right isHidden] || [splitComparative isSubviewCollapsed: right];
                if( [[NSUserDefaults standardUserDefaults] boolForKey: @"SplitComparativeHidden"] != hidden)
                    [self comparativeToggle: self];
            }
            {
                NSView* left = [[splitDrawer subviews] objectAtIndex:0];
                BOOL hidden = [left isHidden] || [splitDrawer isSubviewCollapsed:left];
                if( [[NSUserDefaults standardUserDefaults] boolForKey: @"SplitDrawerHidden"] != hidden)
                    [self drawerToggle: self];
            }
            
            
            _comparativeHistoryDelegate = [[HorosComparativeHistoryDelegate alloc] initWithBrowser:self];
            [comparativeTable setDelegate:_comparativeHistoryDelegate];
            comparativeTable.gridStyleMask = NSTableViewSolidHorizontalGridLineMask;
            comparativeTable.gridColor = NSColor.separatorColor;
            [comparativeTable setTarget:self];
            [comparativeTable setDoubleAction: @selector(doubleClickComparativeStudy:)];
            [comparativeTable reloadData];
            
            [self initContextualMenus];
            
            //start timer for monitoring incoming logs on main thread
            [LogManager currentLogManager];
            
            // SCAN FOR AN IPOD!
            // Mounted-media loading is handled by AppController+Mount.
        }
        
        @catch( NSException *ne)
        {
            N2LogExceptionWithStackTrace(ne);
            [@"" writeToFile:_database.loadingFilePath atomically:NO encoding:NSUTF8StringEncoding error:NULL];
            
            NSString *message = [NSString stringWithFormat:NSLocalizedString(@"A problem occured during start-up of Horos:\r\r%@\r\r%@", nil), [ne description], [ne printStackTrace]];
            
            HorosPresentCriticalAlert(NSLocalizedString(@"Error",nil), @"%@", NSLocalizedString( @"OK",nil), nil, nil, message);
            
            exit( 0);
        }
        
        [wait close];
        
        [self testAutorouting];
        
        [self setDBWindowTitle];
        
        loadingIsOver = YES;
        
        [self outlineViewRefresh];
        
        [self awakeActivity];
        HorosBrowserFitSidebarTable(albumTable);
        HorosBrowserFitSidebarTable(_sourcesTableView);
        HorosBrowserFitSidebarTable(_activityTableView);
        [self.window makeKeyAndOrderFront: self];
        
        [self refreshMatrix: self];
        
        if( [[NSUserDefaults standardUserDefaults] boolForKey: @"restartAutoQueryAndRetrieve"] == YES && [[NSUserDefaults standardUserDefaults] objectForKey: @"savedAutoDICOMQuerySettingsArray"] != nil)
        {
            [[AppController sharedAppController] notificationTitle: NSLocalizedString( @"Auto-Query", nil) description: NSLocalizedString( @"DICOM Auto-Query is restarting...", nil)  name:@"autoquery"];
            NSLog( @"-------- automatically restart DICOM AUTO-QUERY --------");
            
            WaitRendering *wait = [[WaitRendering alloc] init: NSLocalizedString(@"Restarting Auto Query/Retrieve...", nil)];
            [wait showWindow:self];
            [[QueryController alloc] initAutoQuery: YES];
            [[QueryController currentAutoQueryController] switchAutoRetrieving: self];
            [NSThread sleepForTimeInterval: 0.5];
            [wait close];
            [wait autorelease];
        }
        else
            [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"autoRetrieving"];
        
#ifdef WITH_BANNER
        [self checkForBanner:nil];
        
        CGFloat position = bannerSplit.frame.size.height - (banner.image.size.height+3);
        [bannerSplit setPosition: position ofDividerAtIndex: 0];
#else
#endif
        
        [[self window] setAnimationBehavior: NSWindowAnimationBehaviorNone];
        
        // Responder chain
        
        [albumTable setNextKeyView: databaseOutline];
        [_sourcesTableView setNextKeyView: databaseOutline];
        [databaseOutline setNextKeyView: searchField];
        [searchField setNextKeyView: databaseOutline];
        
        NSMenu *databaseSearchMenu = [[searchField cell] searchMenuTemplate];
        if ([databaseSearchMenu itemWithTag:HorosSurgerySearchType] == nil)
        {
            NSMenuItem *surgerySearch = [[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Surgeries", nil)
                action:@selector(setSearchType:) keyEquivalent:@""] autorelease];
            surgerySearch.tag = HorosSurgerySearchType;
            surgerySearch.target = self;
            [databaseSearchMenu addItem:surgerySearch];
            [[searchField cell] setSearchMenuTemplate:databaseSearchMenu];
        }
        NSMenuItem *savedSearchType = [databaseSearchMenu itemWithTag:[[NSUserDefaults standardUserDefaults] integerForKey:@"searchType"]];
        if( savedSearchType == nil)
            savedSearchType = [databaseSearchMenu itemWithTag:0];
        [self setSearchType:savedSearchType];
        
    }
    @catch (NSException *e) {
        N2LogException( e);
    }
    
    BOOL firstTimeExecution = ([[NSUserDefaults standardUserDefaults] objectForKey:@"FIRST_TIME_EXECUTION_2_0"] == nil);
    if (firstTimeExecution)
    {
        [[NSUserDefaults standardUserDefaults] setObject:[NSNumber numberWithBool:YES] forKey:@"FIRST_TIME_EXECUTION_2_0"];

        dispatch_async(dispatch_get_main_queue(), ^() {
            
            [self restoreWindowState:self];
            
        });
    }
    NSUserDefaults *userDefaults= [NSUserDefaults standardUserDefaults];
    if ([[[userDefaults dictionaryRepresentation] allKeys] containsObject:@"ROIColorRotation"] == NO)
    {
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"ROIColorRotation"];
    }
    
    [ICloudDriveDetector performStartupICloudDriveTasks:self];
}

- (IBAction) clickBanner:(id) sender
{
#ifdef WITH_BANNER
    if( [[self window] isKeyWindow])
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:URL_CLICK_BANNER]];
#endif
}

- (void) installBanner: (NSImage*) bannerImage
{
#ifdef WITH_BANNER
    [banner setImage: bannerImage];
    [bannerSplit setPosition: bannerSplit.frame.size.height - (banner.image.size.height+3) ofDividerAtIndex: 0];
#endif
}

- (void) checkForBanner: (id) sender
{
#ifdef WITH_BANNER
    NSURLRequest *request = [[[NSURLRequest alloc] initWithURL: [NSURL URLWithString:URL_HOROS_BANNER] cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData timeoutInterval: 30] autorelease];
    HorosActivityToken *activity = [HorosActivityToken beginActivity];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *imageData, NSURLResponse *response, NSError *error) {
        @try {
        @autoreleasepool
        {
            if( imageData && error == nil && [response.MIMEType isEqualToString:@"image/png"])
            {
                NSImage *bannerImage = [[[NSImage alloc] initWithData:imageData] autorelease];
                if( bannerImage)
                    [self performSelectorOnMainThread:@selector(installBanner:) withObject:bannerImage waitUntilDone:NO modes:@[NSRunLoopCommonModes]];
            }
        }
        } @finally {
            [activity stop];
        }
    }];
    [task resume];
#endif
}

-(void)dealloc
{
    if (comparativeTable.delegate == _comparativeHistoryDelegate) comparativeTable.delegate = nil;
    [_comparativeHistoryDelegate release];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshAlbumSidebarCountsIfNeeded) object:nil];
    if (albumTable.delegate == _albumSidebarDelegate) albumTable.delegate = nil;
    [_albumSidebarDelegate release];
    [_albumSidebarCounts release];
    [_albumSidebarCountDatabase release];
    [_albumSidebarCountContext release];
    if (_databaseOutlineCacheContext)
        [[NSNotificationCenter defaultCenter] removeObserver:self name:NSManagedObjectContextDidSaveNotification object:_databaseOutlineCacheContext];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadPendingDatabaseOutlineValues) object:nil];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(retryDatabaseOutlineValues) object:nil];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(databaseOutlineNeedsPresentationUpdate:) object:databaseOutline];
    [_databaseOutlineCacheQueue cancelAllOperations];
    [_databaseOutlineCacheQueue release];
    [_databaseOutlineDerivedCache release];
    [_databaseOutlinePendingIDs release];
    [_databaseOutlineInFlightIDs release];
    [_databaseOutlineCacheDatabase release];
    [_databaseOutlineCacheContext release];
    [_databaseOutlineEditingItem release];
    [_databaseOutlineEditingField release];
    [_databaseOutlineEditingColumn release];
    [_databaseOutlineEditingValue release];
    [_originalOutlineStudies release];
    [_databaseAgeDisplayCache release];
    [self cancelPendingDatabaseImportRefresh];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyPendingSearchString:) object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NSOutlineViewColumnDidMoveNotification object:databaseOutline];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NSOutlineViewColumnDidResizeNotification object:databaseOutline];
    [self invalidateSmartAlbumFetch];
    [self invalidateSamePatientStudyGroupCache];
    [self deallocActivity];
    [[NSUserDefaultsController sharedUserDefaultsController] removeObserver:self forValuesKey:OsirixBonjourSharingIsActiveDefaultsKey];
    [self deallocSources];
    [super dealloc];
}

-(void)observeValueForKeyPath:(NSString*)keyPath ofObject:(id)object change:(NSDictionary*)change context:(void*)context
{
    if (object == [NSUserDefaultsController sharedUserDefaultsController])
    {
        keyPath = [keyPath substringFromIndex:7];
        if ([keyPath isEqual:OsirixBonjourSharingIsActiveDefaultsKey])
        {
            NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
            NSString *defaultPath = [DicomDatabase baseDirPathForMode:[defaults integerForKey:@"DEFAULT_DATABASELOCATION"]
                                                                  path:[defaults stringForKey:@"DEFAULT_DATABASELOCATIONURL"]];
            if (![_database.baseDirPath isEqualToString:defaultPath])
                [self resetToLocalDatabase];
            return;
        }
    }
    
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (IBAction)customize:(id)sender
{
    [toolbar runCustomizationPalette:sender];
}

- (IBAction)showhide:(id)sender
{
    [toolbar setVisible:![toolbar isVisible]];
}

- (void)waitForRunningProcesses
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    
    if( waitForRunningProcess == YES)
        return;
    
    waitForRunningProcess = YES;
    
    WaitRendering *wait = nil;
    
    if( [NSThread isMainThread] && [[self window] isVisible])
        wait = [[WaitRendering alloc] init: NSLocalizedString(@"Wait for running processes...", nil)];
    
    @try
    {
        // ----------
        
        BOOL hideListenerError_copy = [[NSUserDefaults standardUserDefaults] boolForKey: @"hideListenerError"];
        
        [[NSUserDefaults standardUserDefaults] setBool: hideListenerError_copy forKey: @"copyHideListenerError"];
        [[NSUserDefaults standardUserDefaults] setBool: YES forKey: @"hideListenerError"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        
        [[NSFileManager defaultManager] createFileAtPath: @"/tmp/kill_all_storescu" contents: [NSData data] attributes: nil];
        
        unlink( "/tmp/kill_all_storescu");
        [[NSUserDefaults standardUserDefaults] setBool: hideListenerError_copy forKey: @"hideListenerError"];
        [[NSUserDefaults standardUserDefaults] removeObjectForKey: @"copyHideListenerError"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        
        // ----------
        
        [BrowserController tryLock:searchForComparativeStudiesLock during: 120];
        
        //Something in the delete queue? Write it to the disk
        [self saveDeleteQueue];
    }
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    waitForRunningProcess = NO;
    
    [wait close];
    [wait autorelease];
    
    [pool release];
}

- (void) browserPrepareForClose
{
    
    [self saveDatabaseWindowFramePreference];
    
    NSLog( @"browserPrepareForClose");

    [self shutdownBonjourSources];
    
    [self saveLoadAlbumsSortDescriptors];
    
    [[DicomStudy dbModifyLock] lock];
    [[DicomStudy dbModifyLock] unlock];
    
    [_database save:NULL];
    
    [self waitForRunningProcesses];
    
    [_database save:NULL];
    
    self.database = nil;
    
    
    [splitViewVert saveDefault:@"SplitVert2"];
    [splitViewHorz saveDefault:@"SplitHorz2"];
    [splitAlbums saveDefault:@"SplitAlbums"];
    [splitComparative saveDefault:@"SplitComparative"];
    [splitDrawer saveDefault:@"SplitDrawer"];
    
    {
        NSView* left = [[splitDrawer subviews] objectAtIndex:0];
        BOOL hidden = [left isHidden] || [splitDrawer isSubviewCollapsed:[[splitDrawer subviews] objectAtIndex:0]];
        
        [[NSUserDefaults standardUserDefaults] setBool: hidden forKey: @"SplitDrawerHidden"];
    }
    
    if( gHorizontalHistory)
    {
        NSView* top = [[splitComparative subviews] objectAtIndex:0];
        BOOL hidden = [top isHidden] || [splitComparative isSubviewCollapsed:[[splitComparative subviews] objectAtIndex:0]];
        
        [[NSUserDefaults standardUserDefaults] setBool: hidden forKey: @"SplitComparativeHidden"];
    }
    else
    {
        NSView* right = [[splitComparative subviews] objectAtIndex:1];
        BOOL hidden = [right isHidden] || [splitComparative isSubviewCollapsed:[[splitComparative subviews] objectAtIndex:1]];
        
        [[NSUserDefaults standardUserDefaults] setBool: hidden forKey: @"SplitComparativeHidden"];
    }
    
    if( [[databaseOutline sortDescriptors] count] >= 1)
    {
        NSDictionary	*sort = [NSDictionary	dictionaryWithObjectsAndKeys: [NSNumber numberWithBool:[[[databaseOutline sortDescriptors] objectAtIndex: 0] ascending]], @"order", [[[databaseOutline sortDescriptors] objectAtIndex: 0] key], @"key", nil];
        [[NSUserDefaults standardUserDefaults] setObject:sort forKey: @"databaseSortDescriptor"];
    }
    [[NSUserDefaults standardUserDefaults] setObject:[databaseOutline columnState] forKey: @"databaseColumns2"];
    
    [self.window setDelegate:nil];
    
    [[NSUserDefaults standardUserDefaults] synchronize];
    
    [[NSFileManager defaultManager] removeItemAtPath: @"/tmp/OsiriXTemporaryDatabase" error:NULL];
    [[NSFileManager defaultManager] removeItemAtPath: @"/tmp/dicomsr_osirix" error:NULL];
}

-(void)shouldTerminateCallback:(NSTimer*) tt
{
    if(/* newFilesInIncoming || */[[ThreadsManager defaultManager] threadsCount] > 0)
    {
    }
    else
        [[NSApplication sharedApplication] stopModalWithCode:NSAlertSecondButtonReturn];
}

- (BOOL)shouldTerminate: (id)sender
{
    // Do not terminate while a window is using native full-screen mode.
    for( NSWindow *window in [NSApp orderedWindows])
    {
        if( (window.styleMask & NSWindowStyleMaskFullScreen) != 0)
        {
            NSBeep();
            return NO;
        }
    }
    
    [_database save:NULL];
    
    if(/* newFilesInIncoming ||*/ [[ThreadsManager defaultManager] threadsCount] > 0)
    {
        NSAlert *w = [[[NSAlert alloc] init] autorelease];
        w.alertStyle = NSAlertStyleWarning;
        w.messageText = NSLocalizedString(@"Background Operations", nil);
        w.informativeText = NSLocalizedString(@"Background operations are currently running. Are you sure you want to quit now? These operations will be cancelled.", nil);
        [w addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];
        [w addButtonWithTitle:NSLocalizedString(@"Quit", nil)];
        
        NSTimer *t = [NSTimer timerWithTimeInterval: 0.3 target:self selector:@selector(shouldTerminateCallback:) userInfo: w repeats:YES];
        
        [[NSRunLoop currentRunLoop] addTimer: t forMode:NSModalPanelRunLoopMode];
        
        NSInteger r = [w runModal];
        
        [t invalidate];
        
        if( /*newFilesInIncoming ||*/ [[ThreadsManager defaultManager] threadsCount] > 0)
        {
            if (r == NSAlertFirstButtonReturn)
                return NO;
        }
        
        // AppController will cancel these threads and give them 10 secs to finish... then kill them
    }
    
    if( [SendController sendControllerObjects] > 0)
    {
        if( HorosPresentInformationalAlert( NSLocalizedString(@"DICOM Sending - STORE", nil), NSLocalizedString(@"Files are currently being sent to a DICOM node. Are you sure you want to quit now? The sending will be stopped.", nil), NSLocalizedString(@"No", nil), NSLocalizedString(@"Quit", nil), nil) == HorosAlertResponseFirstButton) return NO;
    }
    
    [self setDatabase:nil];
    
    return YES;
}

- (void)showDatabase: (id)sender
{
    [NSApp activateIgnoringOtherApps:YES];
    
    [self.window makeKeyAndOrderFront:sender];
    [self outlineViewRefresh];
}

- (void)keyDown:(NSEvent *)event
{
    NSResponder* firstResponder = [[self window] firstResponder];
    if (firstResponder == albumTable || firstResponder == _sourcesTableView || firstResponder == _activityTableView) {
        [super keyDown:event];
        return;
    }
    
    if( [[event characters] length] == 0) return;
    
    unichar c = [[event characters] characterAtIndex:0];
    
    if (c == NSDeleteFunctionKey || c == NSDeleteCharacter || c == NSBackspaceCharacter || c == NSDeleteCharFunctionKey)
        [self delItem: [[self window] firstResponder]];
    
    else if(c == NSNewlineCharacter ||
            c == NSEnterCharacter ||
            c == NSCarriageReturnCharacter)
        [self viewerDICOM: [[self window] firstResponder]];
    
    else
    {
        [pressedKeys appendString: [event characters]];
        
        NSLog(@"%@", pressedKeys);
        
        NSArray		*result = [outlineViewArray filteredArrayUsingPredicate: [NSPredicate predicateWithFormat:@"name BEGINSWITH[cd] %@", [NSString stringWithFormat:@"%@", pressedKeys]]];
        
        [NSObject cancelPreviousPerformRequestsWithTarget: pressedKeys selector:@selector(setString:) object:@""];
        [pressedKeys performSelector:@selector(setString:) withObject:@"" afterDelay:0.5];
        
        if( [result count])
        {
            [databaseOutline selectRowIndexes: [NSIndexSet indexSetWithIndex: [databaseOutline rowForItem: [result objectAtIndex: 0]]] byExtendingSelection: NO];
            [databaseOutline scrollRowToVisible: databaseOutline.selectedRow];
        }
        else NSBeep();
    }
}

- (IBAction) unlockStudies: (id) sender
{
    NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
    
    for( NSInteger x = 0, row; x < selectedRows.count; x++)
    {
        if( x == 0) row = selectedRows.firstIndex;
        else row = [selectedRows indexGreaterThanIndex: row];
        
        NSManagedObject	*object = [databaseOutline itemAtRow: row];
        
        if( [[object valueForKey:@"type"] isEqualToString: @"Study"] && [[object valueForKey: @"lockedStudy"] boolValue])
            [object setValue: [NSNumber numberWithBool: NO] forKey: @"lockedStudy"];
    }
    
    [self refreshDatabase: self];
}

- (IBAction) lockStudies: (id) sender
{
    NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
    
    for( NSInteger x = 0, row; x < selectedRows.count; x++)
    {
        if( x == 0) row = selectedRows.firstIndex;
        else row = [selectedRows indexGreaterThanIndex: row];
        
        NSManagedObject	*object = [databaseOutline itemAtRow: row];
        
        if( [[object valueForKey:@"type"] isEqualToString: @"Study"] && [[object valueForKey: @"lockedStudy"] boolValue] == NO)
            [object setValue: [NSNumber numberWithBool: YES] forKey: @"lockedStudy"];
    }
    
    [self refreshDatabase: self];
}

- (BOOL) validateMenuItem: (NSMenuItem*) menuItem
{
#ifdef EXPORTTOOLBARITEM
    return YES;
#endif
    
    BOOL containsDistantStudy = NO;
    
    if( [[databaseOutline selectedRowIndexes] count] > 0)
    {
        NSUInteger idx = databaseOutline.selectedRowIndexes.firstIndex;
        
        while (idx != NSNotFound)
        {
            id object = [databaseOutline itemAtRow: idx];
            
            if( [object isDistant])
            {
                containsDistantStudy = YES;
                break;
            }
            
            idx = [databaseOutline.selectedRowIndexes indexGreaterThanIndex: idx];
        }
    }
    
    if( [[databaseOutline selectedRowIndexes] count] < 1 || containsDistantStudy == YES) // No Database Selection or Distant Study
    {
        if( containsDistantStudy == YES && [menuItem action] == @selector(querySelectedStudy:))
            return YES;
        
        if(	[menuItem action] == @selector(rebuildThumbnails:) ||
           [menuItem action] == @selector(searchForCurrentPatient:) ||
           [menuItem action] == @selector(viewerDICOM:) ||
           [menuItem action] == @selector(revealInFinder:) ||
           [menuItem action] == @selector(export2PACS:) ||
           [menuItem action] == @selector(exportQuicktime:) ||
           [menuItem action] == @selector(exportJPEG:) ||
           [menuItem action] == @selector(exportTIFF:) ||
           [menuItem action] == @selector(exportDICOMFile:) ||
           [menuItem action] == @selector(sendMail:) ||
           [menuItem action] == @selector(compressSelectedFiles:) ||
           [menuItem action] == @selector(decompressSelectedFiles:) ||
           [menuItem action] == @selector(delItem:) ||
           [menuItem action] == @selector(querySelectedStudy:) ||
           [menuItem action] == @selector(burnDICOM:) ||
           [menuItem action] == @selector(anonymizeDICOM:) ||
           [menuItem action] == @selector(viewXML:) ||
           [menuItem action] == @selector(applyRoutingRule:) ||
           [menuItem action] == @selector(regenerateAutoComments:) ||
           [menuItem action] == @selector(unifyStudies:) ||
           [menuItem action] == @selector(copyToDBFolder:)
           )
            return NO;
    }
    
    if( [[databaseOutline selectedRowIndexes] count] < 1 || containsDistantStudy == NO)
    {
        if(	[menuItem action] == @selector(retrieveSelectedPODStudies:))
            return NO;
    }
    
    if ([_database isReadOnly])
    {
        if([menuItem action] == @selector(compressSelectedFiles:) ||
           [menuItem action] == @selector(decompressSelectedFiles:) ||
           [menuItem action] == @selector(delItem:) ||
           [menuItem action] == @selector(regenerateAutoComments:) ||
           [menuItem action] == @selector(copyToDBFolder:) ||
           [menuItem action] == @selector(querySelectedStudy:) ||
           [menuItem action] == @selector(unifyStudies:) ||
           [menuItem action] == @selector(retrieveSelectedPODStudies:))
            return NO;
    }
    
    if ([_database isLocal] == NO)
    {
        if( [menuItem action] == @selector(deleteAlbum:) ||
           [menuItem action] == @selector(addAlbum:) ||
           [menuItem action] == @selector(addSeriesCollection:) ||
           [menuItem action] == @selector(updateSeriesCollection:) ||
           [menuItem action] == @selector(addSmartAlbum:) ||
           [menuItem action] == @selector(addAlbums:) ||
           [menuItem action] == @selector(defaultAlbums:))
            return NO;
        
        if( [menuItem action] == @selector(selectFilesAndFoldersToAdd:) ||
           [menuItem action] == @selector(addURLToDatabase:) ||
           [menuItem action] == @selector(importRawData:))
            return NO;
        
        if( [menuItem action] == @selector(anonymizeDICOM:))
            return NO;
        
        if( [menuItem action] == @selector(compressSelectedFiles:) ||
           [menuItem action] == @selector(decompressSelectedFiles:))
            return NO;
    }
    
    if( menuItem.menu == imageTileMenu)
    {
        return NO;
    }
    else if( [menuItem action] == @selector(unifyStudies:))
    {
        if (![_database isLocal]) return NO;
        
        if( [[databaseOutline selectedRowIndexes] count] <= 1) return NO;
        
        return YES;
    }
    else if( [menuItem action] == @selector(regenerateAutoComments:))
    {
        if( [[NSUserDefaults standardUserDefaults] boolForKey: @"COMMENTSAUTOFILL"]) return YES;
        else return NO;
    }
    else if( [menuItem action] == @selector(viewerDICOMROIsImages:))
    {
        if( containsDistantStudy)
            return NO;
        
        if ([_database isLocal])
        {
            if( [[databaseOutline selectedRowIndexes] count] < 10 && [[self ROIImages: menuItem] count] == 0) return NO;
        }
        else return YES;
    }
    else if( [menuItem action] == @selector(viewerKeyImagesAndROIsImages:))
    {
        if( containsDistantStudy)
            return NO;
        
        if ([_database isLocal])
        {
            if( [[databaseOutline selectedRowIndexes] count] < 10 && [[self ROIsAndKeyImages: menuItem] count] == 0) return NO;
        }
        else return YES;
    }
    else if( [menuItem action] == @selector(exportROIAndKeyImagesAsDICOMSeries:))
    {
        if( containsDistantStudy)
            return NO;
        
        if ([_database isLocal])
        {
            if( [[databaseOutline selectedRowIndexes] count] < 10 && [[self ROIsAndKeyImages: menuItem] count] == 0) return NO;
        }
        else return YES;
    }
    else if( [menuItem action] == @selector(viewerDICOMKeyImages:))
    {
        if( containsDistantStudy)
            return NO;
        
        if ([_database isLocal])
        {
            if( [[databaseOutline selectedRowIndexes] count] < 10 && [[self KeyImages: menuItem] count] == 0) return NO;
        }
        else return YES;
    }
    else if( [menuItem action] == @selector(createROIsFromRTSTRUCT:))
    {
        if( containsDistantStudy)
            return NO;
        
        if (![_database isLocal])
            return NO;
    }
    else if( [menuItem action] == @selector(compressSelectedFiles:))
    {
        if( containsDistantStudy)
            return NO;
    }
    else if( [menuItem action] == @selector(decompressSelectedFiles:))
    {
        if( containsDistantStudy)
            return NO;
    }
    else if( [menuItem action] == @selector(copyToDBFolder:))
    {
        if( containsDistantStudy)
            return NO;
        
        if (![_database isLocal])
            return NO;
        
        if( [[databaseOutline selectedRowIndexes] count] < 10)
        {
            BOOL matrixThumbnails;
            
            if( menuItem.menu == contextual) matrixThumbnails = YES;
            else matrixThumbnails = NO;
            
            NSMutableArray *files, *objects = [NSMutableArray array];
            
            if( matrixThumbnails)
                files = [self filesForDatabaseMatrixSelection: objects onlyImages: NO];
            else
                files = [self filesForDatabaseOutlineSelection: objects onlyImages: NO];
            
            [files removeDuplicatedStringsInSyncWithThisArray: objects];
            
            for( NSManagedObject *im in objects)
            {
                if( [[im valueForKey: @"inDatabaseFolder"] boolValue] == NO)
                    return YES;
            }
            
            return NO;
        }
        else return YES;
    }
    else if( [menuItem action] == @selector(lockStudies:))
    {
        if( containsDistantStudy)
            return NO;
        
        NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
        
        for( NSInteger x = 0, row; x < selectedRows.count; x++)
        {
            if( x == 0) row = selectedRows.firstIndex;
            else row = [selectedRows indexGreaterThanIndex: row];
            
            NSManagedObject	*object = [databaseOutline itemAtRow: row];
            
            if( [[object valueForKey:@"type"] isEqualToString: @"Study"] && [[object valueForKey: @"lockedStudy"] boolValue] == NO)
                return YES;
        }
        
        return NO;
    }
    else if( [menuItem action] == @selector(unlockStudies:))
    {
        if( containsDistantStudy)
            return NO;
        
        NSIndexSet *selectedRows = [databaseOutline selectedRowIndexes];
        
        for( NSInteger x = 0, row; x < selectedRows.count; x++)
        {
            if( x == 0) row = selectedRows.firstIndex;
            else row = [selectedRows indexGreaterThanIndex: row];
            
            NSManagedObject	*object = [databaseOutline itemAtRow: row];
            
            if( [[object valueForKey:@"type"] isEqualToString: @"Study"] && [[object valueForKey: @"lockedStudy"] boolValue])
                return YES;
        }
        
        return NO;
    }
    else if( [menuItem action] == @selector(delItem:))
    {
        if( containsDistantStudy)
            return NO;
        
        if (![_database isLocal]) return NO;
        
        BOOL matrixThumbnails = YES;
        
        if( menuItem.menu == [oMatrix menu] || [[self window] firstResponder] == oMatrix)
            matrixThumbnails = YES;
        
        if( menuItem.menu == [databaseOutline menu] || [[self window] firstResponder] == databaseOutline || [[self window] firstResponder] == comparativeTable)
            matrixThumbnails = NO;
        
        if( matrixThumbnails)
            [menuItem setTitle: NSLocalizedString( @"Delete Selected Series Thumbnails", nil)];
        else
            [menuItem setTitle: NSLocalizedString( @"Delete Selected Lines", nil)];
    }
    else if( [menuItem action] == @selector(mergeStudies:))
    {
        if( containsDistantStudy)
            return NO;
        
        if (![_database isLocal]) return NO;
        
        NSIndexSet		*selectedRows = [databaseOutline selectedRowIndexes];
        BOOL	onlySeries = YES;
        
        NSInteger row = 0;
        for( NSInteger x = 0; x < [selectedRows count] ; x++)
        {
            row = ( x == 0) ? [selectedRows firstIndex] : [selectedRows indexGreaterThanIndex: row];
            NSManagedObject	*series = [databaseOutline itemAtRow: row];
            if( [[series valueForKey:@"type"] isEqualToString: @"Series"] == NO) onlySeries = NO;
        }
        
        if( onlySeries && [selectedRows count])
            [menuItem setTitle: NSLocalizedString( @"Merge Selected Series", nil)];
        else
            [menuItem setTitle: NSLocalizedString( @"Merge Selected Studies", nil)];
        
        if( [selectedRows count] > 1) return YES;
        else return NO;
    }
    else if( [menuItem action] == @selector(mergeSeries:))
    {
        if( containsDistantStudy)
            return NO;
        
        if (![_database isLocal]) return NO;
        
        if( [[oMatrix selectedCells] count] > 1) return YES;
        else return NO;
    }
    else if( [menuItem action] == @selector(annotMenu:))
    {
        if( [menuItem tag] == [[NSUserDefaults standardUserDefaults] integerForKey:@"ANNOTATIONS"]) [menuItem setState: NSControlStateValueOn];
        else [menuItem setState: NSControlStateValueOff];
    }
    return YES;
}

- (BOOL)is2DViewer
{
    return NO;
}

- (IBAction)customizeViewerToolBar:(id)sender
{
    [toolbar runCustomizationPalette:sender];
}

- (void)addHelpMenu
{
    NSMenu *mainMenu = [[NSApplication sharedApplication] mainMenu];
    NSMenuItem *helpItem = [mainMenu addItemWithTitle:NSLocalizedString(@"Help", nil) action:nil keyEquivalent:@""];
    NSMenu *helpMenu = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"Help", nil)];
    [helpItem setSubmenu:helpMenu];
    
    [helpMenu addItemWithTitle: NSLocalizedString(@"Professional support", nil) action: @selector(openHorosSupport:) keyEquivalent: @""];
    [helpMenu addItemWithTitle: NSLocalizedString(@"Community support", nil) action: @selector(openCommunityPage:) keyEquivalent: @""];
    [helpMenu addItem: [NSMenuItem separatorItem]];
    [helpMenu addItemWithTitle: NSLocalizedString(@"Report a bug", nil) action: @selector(openBugReportPage:) keyEquivalent: @""];
    
    [helpMenu release];
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

#pragma mark-
#pragma mark DICOM Network & Files functions

- (void) resetListenerTimer // __deprecated
{
    [DicomDatabase syncImportFilesFromIncomingDirTimerWithUserDefaults];
}

- (void) saveDeleteQueue
{
    [deleteQueue lock];
    NSArray	*copyArray = [NSArray arrayWithArray: deleteQueueArray];
    [deleteQueueArray removeAllObjects];
    
    if( copyArray.count)
    {
        if ([[NSFileManager defaultManager] fileExistsAtPath:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"]])
        {
            NSArray *oldQueue = [NSArray arrayWithContentsOfFile:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"]];
            
            copyArray = [copyArray arrayByAddingObjectsFromArray: oldQueue];
            
            NSLog( @"---- old Delete Queue List found (%d files) add it to current queue.", (int) [oldQueue count]);
            
            [[NSFileManager defaultManager] removeItemAtPath:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"] error:nil];
        }
        
        NSLog( @"---- save delete queue: %d objects", (int) [copyArray count]);
        
        [[NSFileManager defaultManager] removeItemAtPath:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"] error:nil];
        [copyArray writeToFile:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"] atomically:YES];
    }
    [deleteQueue unlock];
}

- (void) emptyDeleteQueueThread
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    
    [deleteInProgress lock];
    [deleteQueue lock];
    NSArray	*copyArray = [NSArray arrayWithArray: deleteQueueArray];
    [deleteQueueArray removeAllObjects];
    
    if ([[NSFileManager defaultManager] fileExistsAtPath:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"]])
    {
        NSArray *oldQueue = [NSArray arrayWithContentsOfFile:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"]];
        
        copyArray = [copyArray arrayByAddingObjectsFromArray: oldQueue];
        
        NSLog( @"---- old Delete Queue List found (%d files) add it to current queue.", (int) [oldQueue count]);
        
        [[NSFileManager defaultManager] removeItemAtPath:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"] error:nil];
    }
    
    if( copyArray.count)
    {
        NSMutableArray *folders = [NSMutableArray array];
        
        NSLog( @"delete Queue start: %d objects", (int) [copyArray count]);
        
        [[NSFileManager defaultManager] removeItemAtPath:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"] error:nil];
        [copyArray writeToFile:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"] atomically:YES];
        
        [deleteQueue unlock];
        
        long f = 0;
        NSString *lastFolder = nil;
        NSTimeInterval date = 0;
        for( NSString *file in copyArray)
        {
            unlink( [file UTF8String]);		// <- this is faster
            
            NSString *parentFolder = [file stringByDeletingLastPathComponent];
            if( [lastFolder isEqualToString: parentFolder] == NO)
            {
                if (![folders containsObject:parentFolder])
                    [folders addObject: parentFolder];
                
                [lastFolder release];
                lastFolder = [[NSString alloc] initWithString: parentFolder];
            }
            
            if( [NSDate timeIntervalSinceReferenceDate] - date > 1)
            {
                date = [NSDate timeIntervalSinceReferenceDate];
                [NSThread currentThread].progress = (float)f / (float)[copyArray count];
                [NSThread currentThread].status = N2LocalizedSingularPluralCount( (long)copyArray.count-f, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil));
                
                if( [NSThread currentThread].isCancelled) //The queue is saved as a plist, we can continue later...
                    break;
            }
            f++;
        }
        [NSThread currentThread].progress = (float) f / (float) [copyArray count];
        [NSThread currentThread].status = N2LocalizedSingularPluralCount( [copyArray count]-f, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil));
        
        [lastFolder release];
        
        if( [NSThread currentThread].isCancelled == NO)
            [[NSFileManager defaultManager] removeItemAtPath:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"] error:nil];
        
        [deleteInProgress unlock];
        
        [NSThread currentThread].status = NSLocalizedString(@"Cleaning database folders...", nil);
        [NSThread currentThread].progress = -1;
        
        @try
        {
            for( NSString *f in folders)
            {
                NSDictionary *fileAttributes = [[NSFileManager defaultManager] attributesOfItemAtPath:f error:NULL];
                
                if( [[fileAttributes objectForKey: NSFileType] isEqualToString: NSFileTypeDirectory])
                {
                    NSDate* dirCreationDate = [fileAttributes objectForKey:NSFileCreationDate];
                    if ((!dirCreationDate || -[dirCreationDate timeIntervalSinceNow] > 120) // if it has been created at least 2 minutes ago (or if we don't know)
                        && [[fileAttributes objectForKey: NSFileReferenceCount] intValue] < 4) // if it contains less than 3 files
                    { // check if this folder is empty, and delete it if necessary
                        int numberOfValidFiles = 0;
                        for( NSString *s in [[NSFileManager defaultManager] contentsOfDirectoryAtPath: f error: nil])
                        {
                            if( [[s lastPathComponent] characterAtIndex: 0] != '.')
                                numberOfValidFiles++;
                        }
                        
                        if( numberOfValidFiles == 0 && [[f lastPathComponent] isEqualToString: @"ROIs"] == NO)
                        {
                            NSLog( @"delete Queue: delete folder: %@", f);
                            [[NSFileManager defaultManager] removeItemAtPath: f error:NULL];
                            
                        }
                    }
                }
                
            }
        }
        @catch (NSException * e)
        {
            N2LogExceptionWithStackTrace(e);
        }
        
        NSLog(@"delete Queue end");
    }
    else {
        [deleteQueue unlock];
        [deleteInProgress unlock];
    }
    
    [pool release];
}

- (void) emptyDeleteQueueNow: (id) sender
{
    [deleteInProgress lock];
    [deleteInProgress unlock];
    
    [self emptyDeleteQueueThread];
    
    [deleteInProgress lock];
    [deleteInProgress unlock];
}

- (void) emptyDeleteQueue: (id)sender
{
    if( [[AppController sharedAppController] isSessionInactive] || waitForRunningProcess) return;
    
    // Check for the errors generated by the Q&R DICOM functions -- see dcmqrsrv.mm
    
    NSString *str = [NSString stringWithContentsOfFile:@"/tmp/error_message" encoding:NSUTF8StringEncoding error:NULL];
    if( str)
    {
        [[NSFileManager defaultManager] removeItemAtPath: @"/tmp/error_message" error:NULL];
        
        NSString *alertSuppress = @"hideListenerError";
        if ([[NSUserDefaults standardUserDefaults] boolForKey: alertSuppress] == NO)
        {
            NSAlert* alert = [[NSAlert new] autorelease];
            [alert setMessageText: NSLocalizedString( @"DICOM Network Error", nil)];
            [alert setInformativeText: str];
            [alert setShowsSuppressionButton:YES ];
            [alert addButtonWithTitle: NSLocalizedString(@"OK", nil)];
            
            if ([[alert suppressionButton] state] == NSControlStateValueOn)
                [[NSUserDefaults standardUserDefaults] setBool:YES forKey:alertSuppress];
        }
        else
            NSLog( @"*** DICOM Network Error (not displayed - hideListenerError): %@", str);
    }
    
    //////////////////////////////////////////////////
    
    if( deleteQueueArray == nil) deleteQueueArray = [[NSMutableArray array] retain];
    if( deleteQueue == nil) deleteQueue = [[NSRecursiveLock alloc] init];
    if( deleteInProgress == nil) deleteInProgress = [[NSRecursiveLock alloc] init];
    
    if( [deleteInProgress tryLock])
    {
        if ([[NSFileManager defaultManager] fileExistsAtPath:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"]])
        {
            NSArray *oldQueue = [NSArray arrayWithContentsOfFile:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"]];
            
            NSLog( @"---- old Delete Queue List found (%d files) add it to current queue.", (int) [oldQueue count]);
            [[NSFileManager defaultManager] removeItemAtPath:[_database.baseDirPath stringByAppendingPathComponent:@"DeleteQueueFile.plist"] error:nil];
            
            [deleteQueue lock];
            
            @try
            {
                [deleteQueueArray addObjectsFromArray: oldQueue];
            }
            @catch (NSException *e)
            {
                N2LogExceptionWithStackTrace(e);
            }
            
            [deleteQueue unlock];
        }
        [deleteInProgress unlock];
    }
    
    if( [deleteQueueArray count] > 0)
    {
        if( [deleteInProgress tryLock])
        {
            [deleteInProgress unlock];
            
            NSThread *t = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(emptyDeleteQueueThread) object:nil] autorelease];
            t.name = NSLocalizedString( @"Deleting files...", nil);
            t.status = N2LocalizedSingularPluralCount(deleteQueueArray.count, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil));
            t.progress = 0;
            t.supportsCancel = YES;
            [[ThreadsManager defaultManager] addThreadAndStart: t];
        }
    }
    
    if( self.database.managedObjectContext.deletedObjects.count)
    {
        NSLog( @"---- self.database.managedObjectContext.deletedObjects.count (%d) > 0 -> save db", (int) self.database.managedObjectContext.deletedObjects.count);
        [self.database save];
    }
}

- (void)addFileToDeleteQueue: (NSString*)file
{
    if( deleteQueueArray == nil) deleteQueueArray = [[NSMutableArray array] retain];
    if( deleteQueue == nil) deleteQueue = [[NSRecursiveLock alloc] init];
    if( deleteInProgress == nil) deleteInProgress = [[NSRecursiveLock alloc] init];
    
    [deleteQueue lock];
    if( file)
        [deleteQueueArray addObject: file];
    [deleteQueue unlock];
}

+ (BOOL) unzipFile: (NSString*) file withPassword: (NSString*) pass destination: (NSString*) destination
{
    return [BrowserController unzipFile:  file withPassword:  pass destination:  destination showGUI: YES];
}

+ (BOOL) unzipFile: (NSString*) file withPassword: (NSString*) pass destination: (NSString*) destination showGUI: (BOOL) showGUI
{
    [[NSFileManager defaultManager] removeItemAtPath: destination error:NULL];
    
    NSTask *t;
    NSArray *args;
    WaitRendering *wait = nil;
    
    if( [NSThread isMainThread] && showGUI == YES)
    {
        wait = [[WaitRendering alloc] init: NSLocalizedString(@"Decompressing the files...", nil)];
        [wait showWindow:self];
    }
    
    t = [[[NSTask alloc] init] autorelease];
    
    @try
    {
        [t setExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/unzip"]];
        
        if( [[NSFileManager defaultManager] fileExistsAtPath: @"/tmp/"] == NO)
            [[NSFileManager defaultManager] createDirectoryAtPath: @"/tmp/" withIntermediateDirectories:YES attributes:nil error:NULL];
        
        [t setCurrentDirectoryURL:[NSURL fileURLWithPath:@"/tmp/" isDirectory:YES]];
        if( pass)
            args = [NSArray arrayWithObjects: @"-qq", @"-o", @"-d", destination, @"-P", pass, file, nil];
        else
            args = [NSArray arrayWithObjects: @"-qq", @"-o", @"-d", destination, file, nil];
        [t setArguments: args];
        HorosLaunchTaskOrRaise(t);
        while( [t isRunning])
            [NSThread sleepForTimeInterval: 0.1];
        
        // Avoid waitUntilExit here: it allows the main run loop to continue.
    }
    @catch ( NSException *e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    [wait close];
    [wait autorelease];
    
    BOOL fileExist = NO;
    
    NSDirectoryEnumerator *dirEnum = [[NSFileManager defaultManager] enumeratorAtPath: destination];
    NSString *item = nil;
    while( item = [dirEnum nextObject])
    {
        BOOL isDirectory;
        if( [[NSFileManager defaultManager] fileExistsAtPath: [destination stringByAppendingPathComponent: item] isDirectory: &isDirectory])
        {
            if( isDirectory == NO && [[[[NSFileManager defaultManager] attributesOfItemAtPath: [destination stringByAppendingPathComponent: item] error: nil] valueForKey: NSFileSize] longLongValue] > 0)
            {
                fileExist = YES;
                break;
            }
        }
    }
    
    if( fileExist)
    {
        // Is it on writable media? Ask if the user want to delete the original file?
        
        if( [NSThread isMainThread] && [[NSFileManager defaultManager] isWritableFileAtPath: file] && showGUI == YES)
        {
            if ([[NSUserDefaults standardUserDefaults] boolForKey: @"HideZIPSuppressionMessage"] == NO)
            {
                NSAlert* alert = [[NSAlert new] autorelease];
                [alert setMessageText: NSLocalizedString(@"Delete ZIP file", nil)];
                [alert setInformativeText: NSLocalizedString(@"The ZIP file was successfully decompressed and the images successfully incorporated in OsiriX database. Should I delete the ZIP file?", nil)];
                [alert setShowsSuppressionButton: YES];
                [alert addButtonWithTitle: NSLocalizedString( @"Yes", nil)];
                [alert addButtonWithTitle: NSLocalizedString( @"No", nil)];
                int result = [alert runModal];
                
                if( result == NSAlertFirstButtonReturn)
                    [[NSUserDefaults standardUserDefaults] setBool: YES forKey: @"deleteZIPfile"];
                else
                    [[NSUserDefaults standardUserDefaults] setBool: NO forKey: @"deleteZIPfile"];
                
                if ([[alert suppressionButton] state] == NSControlStateValueOn)
                    [[NSUserDefaults standardUserDefaults] setBool:YES forKey: @"HideZIPSuppressionMessage"];
            }
            
            if( [[NSUserDefaults standardUserDefaults] boolForKey: @"deleteZIPfile"])
                [[NSFileManager defaultManager] removeItemAtPath: file error: nil];
        }
        return YES;
    }
    
    return NO;
}

- (int) askForZIPPassword: (NSString*) file destination: (NSString*) destination
{
    // first, try without password
    int result = 0;
    
    if( [BrowserController unzipFile: file withPassword: nil destination: destination] == NO)
    {
        self.pathToEncryptedFile = [NSString stringWithFormat: NSLocalizedString( @"File: %@", nil), file];
        self.CDpassword = @"";
        do
        {
            HorosBeginSheet(CDpasswordWindow, self.window, nil, nil, nil);
            
            result = [NSApp runModalForWindow: CDpasswordWindow];
            [CDpasswordWindow makeFirstResponder: nil];
            
            HorosEndSheet(CDpasswordWindow);
            [CDpasswordWindow orderOut: self];
        }
        while( result == NSModalResponseStop && [BrowserController unzipFile: file withPassword: self.CDpassword destination: destination] == NO);
    }
    else
        result = NSModalResponseStop;
    
    return result;
}

-(void) ReadDicomCDRom:(id) sender
{
    // TODO: something
}

+(BOOL) isItCD:(NSString*) path
{
    NSArray *pathFilesComponent = [path pathComponents];
    
    if( [pathFilesComponent count] > 2 && [[[pathFilesComponent objectAtIndex: 1] uppercaseString] isEqualToString:@"VOLUMES"])
    {
        NSArray *removeableMedia = HorosMountedRemovableVolumePaths();
        
        for( NSString *mediaPath in removeableMedia)
        {
            if( [[mediaPath commonPrefixWithString: path options: NSCaseInsensitiveSearch] isEqualToString: mediaPath])
            {
                BOOL		isWritable, isUnmountable, isRemovable, hasDICOMDIR = NO;
                NSString	*description = nil, *type = nil;
                
                [[NSWorkspace sharedWorkspace] getFileSystemInfoForPath: mediaPath isRemovable:&isRemovable isWritable:&isWritable isUnmountable:&isUnmountable description:&description type:&type];
                
                if( isRemovable == YES)
                {
                    // has encryptedDICOM.zip ?
                    {
                        NSString *aPath = mediaPath;
                        NSDirectoryEnumerator *enumer = [[NSFileManager defaultManager] enumeratorAtPath:aPath];
                        
                        if( enumer == nil)
                            aPath = [NSString stringWithFormat:@"/Volumes/Untitled"];
                        
                        for( NSString *p in [[NSFileManager defaultManager] contentsOfDirectoryAtPath: aPath error: nil])
                        {
                            if( [[p lastPathComponent] isEqualToString: @"encryptedDICOM.zip"]) // See BurnerWindowController
                            {
                                return YES;
                            }
                        }
                    }
                    
                    // hasDICOMDIR ?
                    {
                        NSString *aPath = mediaPath;
                        NSDirectoryEnumerator *enumer = [[NSFileManager defaultManager] enumeratorAtPath:aPath];
                        
                        if( enumer == nil)
                            aPath = [NSString stringWithFormat:@"/Volumes/Untitled"];
                        
                        DicomDirScanDepth = 0;
                        NSArray *mediaFiles = [[[NSFileManager defaultManager] enumeratorAtPath:aPath filesOnly:YES] allObjects];
                        aPath = [DicomDatabase _findDicomdirIn:[aPath stringsByAppendingPaths:mediaFiles]];
                        
                        if( [[NSFileManager defaultManager] fileExistsAtPath:aPath])
                            hasDICOMDIR = YES;
                        
                        if(  hasDICOMDIR == YES)
                            return YES;
                    }
                }
            }
        }
    }
    return NO;
}


- (IBAction)revealInFinder: (id)sender
{
    NSMutableArray *dicomFiles2Export = [NSMutableArray array];
    NSMutableArray *filesToExport;
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
    {
        filesToExport = [self filesForDatabaseMatrixSelection: dicomFiles2Export];
    }
    else filesToExport = [self filesForDatabaseOutlineSelection: dicomFiles2Export];
    
    if( [filesToExport count])
    {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:filesToExport.firstObject]]];
    }
}

static volatile int numberOfThreadsForJPEG = 0;

- (BOOL) waitForAProcessor
{
    int processors =  [[NSProcessInfo processInfo] processorCount];
    
    if( processors < 1)
        processors = 1;
    
    [processorsLock lockWhenCondition: 1];
    BOOL result = numberOfThreadsForJPEG >= processors;
    if( result == NO)
    {
        numberOfThreadsForJPEG++;
        if( numberOfThreadsForJPEG >= processors)
        {
            [processorsLock unlockWithCondition: 0];
        }
        else
        {
            [processorsLock unlockWithCondition: 1];
        }
    }
    else
    {
        NSLog( @"waitForAProcessor ?? We should not be here...");
        [processorsLock unlockWithCondition: 0];
    }
    
    return result;
}

// Keep this function in sync with the database compression implementation.
+ (int) compressionForModality: (NSString*) mod quality:(int*) quality resolution: (int) resolution
{
    NSArray *array;
    if( resolution < [[NSUserDefaults standardUserDefaults] integerForKey: @"CompressionResolutionLimit"])
        array = [[NSUserDefaults standardUserDefaults] arrayForKey: @"CompressionSettingsLowRes"];
    else
        array = [[NSUserDefaults standardUserDefaults] arrayForKey: @"CompressionSettings"];
    
    if( [mod isEqualToString: @"SR"]) // No compression for DICOM SR
        return compression_none;
    
    for( NSDictionary *dict in array)
    {
        if( [mod rangeOfString: [dict valueForKey: @"modality"]].location != NSNotFound)
        {
            int compression = compression_none;
            if( [[dict valueForKey: @"compression"] intValue] == compression_sameAsDefault)
                dict = [array objectAtIndex: 0];
            
            compression = [[dict valueForKey: @"compression"] intValue];
            
            if( quality)
            {
                if( compression == compression_JPEG2000 || compression == compression_JPEGLS)
                    *quality = [[dict valueForKey: @"quality"] intValue];
                else
                    *quality = 0;
            }
            
            return compression;
        }
    }
    
    if( [array count] == 0)
        return compression_none;
    
    if( quality)
        *quality = [[[array objectAtIndex: 0] valueForKey: @"quality"] intValue];
    
    return [[[array objectAtIndex: 0] valueForKey: @"compression"] intValue];
}


- (IBAction) compressSelectedFiles: (id)sender
{
    if( /*bonjourDownloading == NO &&*/ [_database isLocal])
    {
        NSMutableArray *dicomFiles2Export = [NSMutableArray array];
        NSMutableArray *filesToExport;
        
        if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        {
            filesToExport = [self filesForDatabaseMatrixSelection: dicomFiles2Export];
        }
        else filesToExport = [self filesForDatabaseOutlineSelection: dicomFiles2Export];
        
        [filesToExport removeDuplicatedStringsInSyncWithThisArray: dicomFiles2Export];
        
        NSMutableArray *result = [NSMutableArray array];
        
        for( int i = 0 ; i < [filesToExport count] ; i++)
        {
            if( [[[dicomFiles2Export objectAtIndex:i] valueForKey:@"fileType"] hasPrefix:@"DICOM"])
                [result addObject: [filesToExport objectAtIndex: i]];
        }
        
        
        [_database initiateCompressFilesAtPaths:result];
    }
    else HorosPresentInformationalAlert(NSLocalizedString(@"Non-Local Database", nil), NSLocalizedString(@"Cannot compress images in a distant database.", nil), NSLocalizedString(@"OK",nil), nil, nil);
}

- (IBAction)decompressSelectedFiles: (id)sender
{
    if( /*bonjourDownloading == NO &&*/ [_database isLocal])
    {
        NSMutableArray *dicomFiles2Export = [NSMutableArray array];
        NSMutableArray *filesToExport;
        
        if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        {
            filesToExport = [self filesForDatabaseMatrixSelection: dicomFiles2Export];
        }
        else filesToExport = [self filesForDatabaseOutlineSelection: dicomFiles2Export];
        
        [filesToExport removeDuplicatedStringsInSyncWithThisArray: dicomFiles2Export];
        
        NSMutableArray *result = [NSMutableArray array];
        
        for( int i = 0 ; i < [filesToExport count] ; i++)
        {
            if( [[[dicomFiles2Export objectAtIndex:i] valueForKey:@"fileType"] hasPrefix:@"DICOM"])
                [result addObject: [filesToExport objectAtIndex: i]];
        }
        
        
        [_database initiateDecompressFilesAtPaths:result];
    }
    else HorosPresentInformationalAlert(NSLocalizedString(@"Non-Local Database", nil), NSLocalizedString(@"Cannot decompress images in a distant database.", nil), NSLocalizedString(@"OK",nil), nil, nil);
}


+ (void)writeMovieToPath:(NSString*)fileName images:(NSArray*)imagesArray framesPerSecond:(NSInteger)fps
{
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    
    @try
    {
        if (fps <= 0)
            fps = [[NSUserDefaults standardUserDefaults] integerForKey: @"quicktimeExportRateValue"];
        if (fps <= 0)
            fps = 10;
        
        CMTimeValue timeValue = 600 / fps;
        CMTime frameDuration = CMTimeMake( timeValue, 600);
        
        NSError *error = nil;
        AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:[NSURL fileURLWithPath: fileName] fileType: AVFileTypeQuickTimeMovie error:&error];
        
        if (!error)
        {
            NSImage *im = [imagesArray lastObject];
            
            double bitsPerSecond = im.size.width * im.size.height * fps * 4;
            
            if( bitsPerSecond > 0)
            {
                NSDictionary *videoSettings = [NSDictionary dictionaryWithObjectsAndKeys:
                                               AVVideoCodecTypeH264, AVVideoCodecKey,
                                               [NSDictionary dictionaryWithObjectsAndKeys:
                                                [NSNumber numberWithDouble: bitsPerSecond], AVVideoAverageBitRateKey,
                                                [NSNumber numberWithInteger: 1], AVVideoMaxKeyFrameIntervalKey,
                                                nil], AVVideoCompressionPropertiesKey,
                                               [NSNumber numberWithInt: im.size.width], AVVideoWidthKey,
                                               [NSNumber numberWithInt: im.size.height], AVVideoHeightKey, nil];
                
                // Instanciate the AVAssetWriterInput
                AVAssetWriterInput *writerInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:videoSettings];
                
                if( writerInput == nil)
                    N2LogStackTrace( @"**** writerInput == nil : %@", videoSettings);
                
                // Instanciate the AVAssetWriterInputPixelBufferAdaptor to be connected to the writer input
                AVAssetWriterInputPixelBufferAdaptor *pixelBufferAdaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:writerInput sourcePixelBufferAttributes:nil];
                // Add the writer input to the writer and begin writing
                [writer addInput:writerInput];
                [writer startWriting];
                
                CMTime nextPresentationTimeStamp;
                
                nextPresentationTimeStamp = kCMTimeZero;
                
                [writer startSessionAtSourceTime:nextPresentationTimeStamp];
                
                for( NSImage *im in imagesArray)
                {
                    NSAutoreleasePool *pool = [NSAutoreleasePool new];
                    
                    CVPixelBufferRef buffer = nil;
                    
                    buffer = [QuicktimeExport CVPixelBufferFromNSImage: im];
                    
                    [pool release];
                    
                    if( buffer)
                    {
                        CVPixelBufferLockBaseAddress(buffer, 0);
                        while( writerInput && [writerInput isReadyForMoreMediaData] == NO)
                            [NSThread sleepForTimeInterval: 0.1];
                        [pixelBufferAdaptor appendPixelBuffer:buffer withPresentationTime:nextPresentationTimeStamp];
                        CVPixelBufferUnlockBaseAddress(buffer, 0);
                        CVPixelBufferRelease(buffer);
                        buffer = nil;
                        
                        nextPresentationTimeStamp = CMTimeAdd(nextPresentationTimeStamp, frameDuration);
                        
                        CVPixelBufferRelease(buffer);
                    }
                }
                [writerInput markAsFinished];
            }
            else
                N2LogStackTrace( @"********** bitsPerSecond == 0");
            
            HorosFinishAssetWriter(writer);
        }
    }
    @catch( NSException *e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    @finally
    {
        [pool release];
    }
}

+ (void)writeMovieToPath:(NSString*)fileName images:(NSArray*)imagesArray {
    [self writeMovieToPath:fileName images:imagesArray framesPerSecond:0];
}

- (void)writeMovie:(NSArray*)imagesArray name:(NSString*)fileName
{
    [BrowserController writeMovieToPath:fileName images:imagesArray];
}

+(void)setPath:(NSString*)path relativeTo:(NSString*)dirPath forSeriesId:(int)seriesId kind:(NSString*)kind toSeriesPaths:(NSMutableDictionary*)seriesPaths
{
    
    if (seriesId == -1)
        NSLog(@"SeriesId %d", seriesId);
    
    if (seriesPaths)
    {
        NSNumber* seriesIdK = [NSNumber numberWithInt:seriesId];
        
        path = [path stringByReplacingCharactersInRange:dirPath.range withString:@""];
        if ([path characterAtIndex:0] == '/')
            path = [path stringByReplacingCharactersInRange:NSMakeRange(0,1) withString:@""];
        
        NSMutableDictionary* pathsForSeries = [seriesPaths objectForKey:seriesIdK];
        if (!pathsForSeries)
        {
            pathsForSeries = [NSMutableDictionary dictionary];
            [seriesPaths setObject:pathsForSeries forKey:seriesIdK];
        }
        
        [pathsForSeries setObject:path forKey:kind];
    }
}

+(void) exportQuicktime:(NSArray*)dicomFiles2Export :(NSString*)path :(BOOL)html :(BrowserController*)browser :(NSMutableDictionary*)seriesPaths
{
    Wait                *splash = nil;
    NSMutableArray		*imagesArray = [NSMutableArray array], *imagesArrayObjects = [NSMutableArray array];
    NSString			*tempPath, *previousPath = nil;
    long				previousSeries = -1;
    NSString			*previousStudy = @"", *previousPatientUID = @"", *previousSeriesInstanceUID = @"";
    BOOL				createHTML = html;
    
    NSMutableDictionary *htmlExportDictionary = [NSMutableDictionary dictionary];
    
    if([NSThread isMainThread])
        splash = [[Wait alloc] initWithString: NSLocalizedString(@"Export...", nil) :YES];
    
    [splash setCancel: YES];
    [splash showWindow: browser];
    [[splash progress] setMaxValue:[dicomFiles2Export count]];
    
    NSManagedObjectContext* managedObjectContext = NULL;
    if (dicomFiles2Export.count)
        managedObjectContext = [[dicomFiles2Export objectAtIndex:0] managedObjectContext];
    
    @try
    {
        int uniqueSeriesID = 0;
        BOOL first = YES;
        BOOL cineRateSet = NO;
        
        NSInteger fps = 10;
        
        for( DicomImage *curImage in dicomFiles2Export)
        {
            NSString *patientDirName = [curImage.series.study.name filenameString];
            
            tempPath = [path stringByAppendingPathComponent: patientDirName];
            
            NSMutableArray *htmlExportSeriesArray;
            if(![htmlExportDictionary objectForKey:curImage.series.study.name])
            {
                htmlExportSeriesArray = [NSMutableArray array];
                [htmlExportSeriesArray addObject:[curImage valueForKey: @"series"]];
                [htmlExportDictionary setObject:htmlExportSeriesArray forKey:[curImage valueForKeyPath: @"series.study.name"]];
            }
            else
            {
                htmlExportSeriesArray = [htmlExportDictionary objectForKey:[curImage valueForKeyPath: @"series.study.name"]];
                [htmlExportSeriesArray addObject:[curImage valueForKey: @"series"]];
            }
            
            // Find the PATIENT folder
            if (![[NSFileManager defaultManager] fileExistsAtPath:tempPath]) [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
            else
            {
                if( first)
                {
                    if( HorosPresentInformationalAlert( NSLocalizedString(@"Export", nil), NSLocalizedString(@"A folder already exists. Should I replace it? It will delete the entire content of this folder (%@)", nil), NSLocalizedString(@"Replace", nil), NSLocalizedString(@"Cancel", nil), nil, [tempPath lastPathComponent]) == HorosAlertResponseFirstButton)
                    {
                        [[NSFileManager defaultManager] removeItemAtPath:tempPath error:NULL];
                        [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
                    }
                    else break;
                }
            }
            first = NO;
            
            tempPath = [tempPath stringByAppendingPathComponent: [[NSMutableString stringWithFormat: @"%@ - %@", [curImage valueForKeyPath: @"series.study.studyName"], [curImage valueForKeyPath: @"series.study.id"]] filenameString]];
            if( [[curImage valueForKeyPath: @"series.study.id"] isEqualToString: previousStudy] == NO || [[curImage valueForKeyPath: @"series.study.patientUID"] compare: previousPatientUID options: NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch] != NSOrderedSame)
            {
                previousPatientUID = [curImage valueForKeyPath: @"series.study.patientUID"];
                previousStudy = [curImage valueForKeyPath: @"series.study.id"];
                previousSeries = -1;
                uniqueSeriesID = 0;
                previousSeriesInstanceUID = @"";
            }
            
            // Find the STUDY folder
            if (![[NSFileManager defaultManager] fileExistsAtPath:tempPath])
                [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
            
            NSString *seriesName = [curImage.series.name filenameString];
            if( seriesName.length == 0)
                seriesName = @"series";
            
            NSMutableString *seriesStr = [NSMutableString stringWithString: seriesName];
            [BrowserController replaceNotAdmitted: seriesStr];
            
            tempPath = [tempPath stringByAppendingPathComponent: seriesStr ];
            tempPath = [tempPath stringByAppendingFormat: @"_%@", [curImage valueForKeyPath: @"series.id"]];
            
            
            if( previousSeries != [[curImage valueForKeyPath: @"series.id"] intValue] || [[curImage valueForKeyPath: @"series.seriesInstanceUID"] isEqualToString: previousSeriesInstanceUID] == NO)
            {
                previousSeriesInstanceUID = [curImage valueForKeyPath: @"series.seriesInstanceUID"];
                uniqueSeriesID++;
                
                // DONT FORGET TO MODIFY THE SAME FUNCTIONS AT THE END OF THIS LOOP !
                
                if( [imagesArray count])
                {
                    NSPDFImageRep *pdfRepresentation = nil;
                    for (NSImageRep *representation in [[imagesArray lastObject] representations])
                    {
                        if ([representation isKindOfClass:[NSPDFImageRep class]])
                        {
                            pdfRepresentation = (NSPDFImageRep *)representation;
                            break;
                        }
                    }
                    if (pdfRepresentation)
                    {
                        NSString* fullPath = [previousPath stringByAppendingPathExtension: @"pdf"];
                        [[pdfRepresentation PDFRepresentation] writeToFile:fullPath atomically:YES];
                        [BrowserController setPath:fullPath relativeTo:path forSeriesId:previousSeries kind:@"pdf" toSeriesPaths:seriesPaths];
                        [imagesArray removeAllObjects];
                        [imagesArrayObjects removeAllObjects];
                    }
                }
                
                if( [imagesArray count] > 1)
                {
                    int width, height;
                    [QTExportHTMLSummary getMovieWidth: &width height: &height imagesArray: imagesArrayObjects];
                    
                    for( int index = 0 ; index < [imagesArray count]; index++)
                    {
                        NSImage *im = [imagesArray objectAtIndex: index];
                        
                        if( width != 0 && height != 0)
                        {
                            if( (int) [im size].width != width || height != (int) [im size].height)
                            {
                                @autoreleasepool
                                {
                                    NSImage *newImage = [im imageByScalingProportionallyToSize:NSMakeSize( width, height)];
                                    if( newImage)
                                        [imagesArray replaceObjectAtIndex: index withObject: newImage];
                                    
                                }
                            }
                        }
                    }
                    
                    NSString* fullPath = [previousPath stringByAppendingPathExtension: @"mp4"];
                    [BrowserController writeMovieToPath:fullPath images:imagesArray];
                    [BrowserController setPath:fullPath relativeTo:path forSeriesId:previousSeries kind:@"mp4" toSeriesPaths:seriesPaths];
                }
                else if( [imagesArray count] == 1)
                {
                    NSArray *representations = [[imagesArray objectAtIndex: 0] representations];
                    NSData *bitmapData = [NSBitmapImageRep representationOfImageRepsInArray:representations usingType:NSBitmapImageFileTypeJPEG properties:[NSDictionary dictionaryWithObject:[NSDecimalNumber numberWithFloat:0.9] forKey:NSImageCompressionFactor]];
                    NSString* fullPath = [previousPath stringByAppendingPathExtension: @"jpg"];
                    [bitmapData writeToFile:fullPath atomically:YES];
                    [BrowserController setPath:fullPath relativeTo:path forSeriesId:previousSeries kind:@"jpg" toSeriesPaths:seriesPaths];
                }
                
                //
                if(createHTML)
                {
                    NSImage	*thumbnail = [[[NSImage alloc] initWithData: [curImage valueForKeyPath: @"series.thumbnail"]] autorelease];
                    
                    @try
                    {
                        if( thumbnail == nil)
                        {
                            if (browser)
                            {
                                [browser buildThumbnail: [curImage valueForKey: @"series"]];
                                thumbnail = [[[NSImage alloc] initWithData: [curImage valueForKeyPath: @"series.thumbnail"]] autorelease];
                            }
                            else
                            {
                                // TODO: write thumb on TMP, assign thumbnail to its filecontents, delete tmp file
                            }
                        }
                    }
                    @catch ( NSException *e)
                    {
                        N2LogExceptionWithStackTrace(e);
                    }
                    
                    if(!thumbnail)
                        thumbnail = [[[NSImage alloc] initWithContentsOfFile:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"/Empty.tif"]] autorelease];
                    
                    if( thumbnail)
                    {
                        NSData *bitmapData = nil;
                        NSArray *representations = [thumbnail representations];
                        bitmapData = [NSBitmapImageRep representationOfImageRepsInArray:representations usingType:NSBitmapImageFileTypeJPEG properties:[NSDictionary dictionaryWithObject:[NSDecimalNumber numberWithFloat:0.9] forKey:NSImageCompressionFactor]];
                        NSString* fullPath = [[tempPath stringByAppendingFormat: @"_%d", uniqueSeriesID] stringByAppendingString:@"_thumb.jpg"];
                        [bitmapData writeToFile:fullPath atomically:YES];
                        [BrowserController setPath:fullPath relativeTo:path forSeriesId:[[curImage valueForKeyPath:@"series.id"] intValue] kind:@"thumb" toSeriesPaths:seriesPaths];
                    }
                }
                
                [imagesArrayObjects removeAllObjects];
                [imagesArray removeAllObjects];
                previousSeries = [[curImage valueForKeyPath: @"series.id"] intValue];
            }
            
            tempPath = [tempPath stringByAppendingFormat: @"_%d", uniqueSeriesID];
            previousPath = [NSString stringWithString: tempPath];
            
            if( [DCMAbstractSyntaxUID isPDF: [curImage valueForKeyPath: @"series.seriesSOPClassUID"]])
            {
                @try
                {
                    NSError *pdfError = nil;
                    NSData *pdfData = [DicomFile encapsulatedPDFForFile:[curImage valueForKey:@"completePathResolved"] documentTitle:NULL error:&pdfError];
                    if (pdfData)
                    {
                        NSImage *im = [[[NSImage alloc] initWithData:pdfData] autorelease];
                        if (im)
                        {
                            [imagesArray addObject:im];
                            [imagesArrayObjects addObject:curImage];
                        }
                    }
                    else
                        NSLog(@"Cannot export embedded PDF: %@", pdfError.localizedDescription);
                }
                @catch (NSException * e)
                {
                    N2LogExceptionWithStackTrace(e);
                }
            }
            else if( [DCMAbstractSyntaxUID isStructuredReport: [curImage valueForKeyPath: @"series.seriesSOPClassUID"]])
            {
                [[NSFileManager defaultManager] confirmDirectoryAtPath:@"/tmp/dicomsr_osirix/"];

                NSString *pdfPath = [[@"/tmp/dicomsr_osirix/" stringByAppendingPathComponent:
                                      [[curImage valueForKey: @"completePath"] lastPathComponent]] stringByAppendingPathExtension: @"pdf"];
                if( [[NSFileManager defaultManager] fileExistsAtPath: pdfPath] == NO)
                {
                    NSError *conversionError = nil;
                    if( [StructuredReportSupport writePDFForDICOMAtPath:[curImage valueForKey: @"completePath"]
                                                                 toPath:pdfPath
                                                                  error:&conversionError] == NO)
                        NSLog( @"Failed to render structured report PDF %@: %@", [curImage valueForKey: @"completePath"], conversionError);
                }

                NSImage *im = [[[NSImage alloc] initWithData: [NSData dataWithContentsOfFile: pdfPath]] autorelease];
                
                if( im)
                {
                    [imagesArray addObject: im];
                    [imagesArrayObjects addObject: curImage];
                }
            }
            else
            {
                @autoreleasepool
                {
                    @try
                    {
                        int frame = 0;
                        
                        if( [curImage valueForKey:@"frameID"])
                            frame = [[curImage valueForKey:@"frameID"] intValue];
                        
                        DCMPix* dcmPix = [[DCMPix alloc] initWithPath: [curImage valueForKey:@"completePathResolved"] :0 :1 :nil :frame :[[curImage valueForKeyPath:@"series.id"] intValue] isBonjour:browser.isCurrentDatabaseBonjour imageObj:curImage];
                        
                        if( dcmPix)
                        {
                            float curWW = 0;
                            float curWL = 0;
                            
                            if( [[curImage valueForKey:@"series"] valueForKey:@"windowWidth"])
                            {
                                curWW = [[[curImage valueForKey:@"series"] valueForKey:@"windowWidth"] floatValue];
                                curWL = [[[curImage valueForKey:@"series"] valueForKey:@"windowLevel"] floatValue];
                            }
                            
                            if( curWW != 0 && curWW !=curWL)
                                [dcmPix checkImageAvailble :curWW :curWL];
                            else
                                [dcmPix checkImageAvailble :[dcmPix savedWW] :[dcmPix savedWL]];
                            
                            NSImage *im = [dcmPix image];
                            
                            if( im)
                            {
                                [imagesArray addObject: im];
                                [imagesArrayObjects addObject: curImage];
                                
                                if( cineRateSet == NO && [dcmPix cineRate])
                                {
                                    fps = [dcmPix cineRate];
                                }
                            }
                            
                            [dcmPix release];
                        }
                    }
                    @catch( NSException *e)
                    {
                        N2LogExceptionWithStackTrace(e);
                    }
                }
            }
            
            [splash incrementBy:1];
            
            if( [splash aborted]) break;
        }
        
        if( [imagesArray count])
        {
            NSPDFImageRep *pdfRepresentation = nil;
            for (NSImageRep *representation in [[imagesArray lastObject] representations])
            {
                if ([representation isKindOfClass:[NSPDFImageRep class]])
                {
                    pdfRepresentation = (NSPDFImageRep *)representation;
                    break;
                }
            }
            if (pdfRepresentation)
            {
                NSString* fullPath = [previousPath stringByAppendingPathExtension: @"pdf"];
                [[pdfRepresentation PDFRepresentation] writeToFile:fullPath atomically:YES];
                [BrowserController setPath:fullPath relativeTo:path forSeriesId:previousSeries kind:@"pdf" toSeriesPaths:seriesPaths];
                [imagesArray removeAllObjects];
                [imagesArrayObjects removeAllObjects];
            }
        }
        
        if( [imagesArray count] > 1)
        {
            int width, height;
            [QTExportHTMLSummary getMovieWidth: &width height: &height imagesArray: imagesArrayObjects];
            
            for( int index = 0 ; index < [imagesArray count]; index++)
            {
                NSImage *im = [imagesArray objectAtIndex: index];
                
                if( width != 0 && height != 0)
                {
                    if( (int) [im size].width != width || height != (int) [im size].height)
                    {
                        @autoreleasepool
                        {
                            NSImage *newImage = [im imageByScalingProportionallyToSize:NSMakeSize( width, height)];
                            
                            if( newImage)
                                [imagesArray replaceObjectAtIndex: index withObject: newImage];
                        }
                    }
                }
            }
            
            NSString* fullPath = [previousPath stringByAppendingPathExtension:@"mp4"];
            [BrowserController writeMovieToPath:fullPath images:imagesArray framesPerSecond:fps];
            [BrowserController setPath:fullPath relativeTo:path forSeriesId:previousSeries kind:@"mp4" toSeriesPaths:seriesPaths];
        }
        else if( [imagesArray count] == 1)
        {
            NSArray *representations = [[imagesArray objectAtIndex: 0] representations];
            NSData *bitmapData = [NSBitmapImageRep representationOfImageRepsInArray:representations usingType:NSBitmapImageFileTypeJPEG properties:[NSDictionary dictionaryWithObject:[NSDecimalNumber numberWithFloat:0.9] forKey:NSImageCompressionFactor]];
            NSString* fullPath = [previousPath stringByAppendingPathExtension: @"jpg"];
            [bitmapData writeToFile:fullPath atomically:YES];
            [BrowserController setPath:fullPath relativeTo:path forSeriesId:previousSeries kind:@"jpg" toSeriesPaths:seriesPaths];
        }
        
        if( createHTML && imagesArray.count)
        {
            QTExportHTMLSummary *htmlExport = [[QTExportHTMLSummary alloc] init];
            [htmlExport setPatientsDictionary:htmlExportDictionary];
            [htmlExport setPath:path];
            [htmlExport createHTMLfiles];
            [htmlExport release];
        }
    }
    
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    @finally
    {
        [splash close];
        [splash autorelease];
    }
}

-(void) exportQuicktimeInt:(NSArray*) dicomFiles2Export :(NSString*) path :(BOOL) html
{
    [BrowserController exportQuicktime:dicomFiles2Export :path :html :self :NULL];
}

- (void)exportQuicktime: (id)sender
{
    NSOpenPanel *sPanel	= [NSOpenPanel openPanel];
    
    NSMutableArray *dicomFiles2Export = [NSMutableArray array];
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        [self filesForDatabaseMatrixSelection: dicomFiles2Export onlyImages: YES];
    else
        [self filesForDatabaseOutlineSelection: dicomFiles2Export onlyImages: YES];
    
    [sPanel setCanChooseDirectories:YES];
    [sPanel setCanChooseFiles:NO];
    [sPanel setAllowsMultipleSelection:NO];
    [sPanel setMessage: NSLocalizedString(@"Select the location where to export the Movie files:",nil)];
    [sPanel setPrompt: NSLocalizedString(@"Choose",nil)];
    [sPanel setTitle: NSLocalizedString(@"Export",nil)];
    [sPanel setCanCreateDirectories:YES];
    
    [sPanel setAccessoryView:exportQuicktimeView];
    
    if ([sPanel runModal] == NSModalResponseOK)
    {
        [self exportQuicktimeInt:dicomFiles2Export :sPanel.URL.path :[exportHTMLButton state]];
    }
}

- (void) exportImageAs:(NSString*) format sender:(id) sender
{
    NSOpenPanel			*sPanel			= [NSOpenPanel openPanel];
    long				previousSeries = -1;
    long				serieCount		= 0;
    
    NSMutableArray *dicomFiles2Export = [NSMutableArray array], *renameArray = [NSMutableArray array];
    NSMutableArray *filesToExport;
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
    {
        filesToExport = [self filesForDatabaseMatrixSelection: dicomFiles2Export];
        NSLog(@"Files from contextual menu: %d", (int) [filesToExport count]);
    }
    else filesToExport = [self filesForDatabaseOutlineSelection: dicomFiles2Export];
    
    [sPanel setCanChooseDirectories:YES];
    [sPanel setCanChooseFiles:NO];
    [sPanel setAllowsMultipleSelection:NO];
    [sPanel setMessage: NSLocalizedString(@"Select the location where to export the image files:",nil)];
    [sPanel setPrompt: NSLocalizedString(@"Choose",nil)];
    [sPanel setTitle: NSLocalizedString(@"Export",nil)];
    [sPanel setCanCreateDirectories:YES];
    
    if ([sPanel runModal] == NSModalResponseOK)
    {
        NSString *dest, *path = sPanel.URL.path;
        Wait *splash = [[Wait alloc] initWithString:NSLocalizedString(@"Export...", nil) :YES];
        
        [splash setCancel:YES];
        [splash showWindow:self];
        [[splash progress] setMaxValue:[filesToExport count]];
        
        for( int i = 0; i < [filesToExport count]; i++)
        {
            NSManagedObject	*curImage = [dicomFiles2Export objectAtIndex:i];
            NSString *extension = format;
            
            NSString *tempPath = [path stringByAppendingPathComponent:[curImage valueForKeyPath: @"series.study.name"]];
            
            // Find the PATIENT folder
            if (![[NSFileManager defaultManager] fileExistsAtPath:tempPath]) [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
            else
            {
                if( i == 0)
                {
                    if( HorosPresentInformationalAlert( NSLocalizedString(@"Export", nil), NSLocalizedString(@"A folder already exists. Should I replace it? It will delete the entire content of this folder (%@)", nil), NSLocalizedString(@"Replace", nil), NSLocalizedString(@"Cancel", nil), nil, [tempPath lastPathComponent]) == HorosAlertResponseFirstButton)
                    {
                        [[NSFileManager defaultManager] removeItemAtPath:tempPath error:NULL];
                        [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
                    }
                    else break;
                }
            }
            
            tempPath = [tempPath stringByAppendingPathComponent: [BrowserController replaceNotAdmitted: [NSMutableString stringWithFormat: @"%@ - %@", [curImage valueForKeyPath: @"series.study.studyName"], [curImage valueForKeyPath: @"series.study.id"]]]];
            
            // Find the STUDY folder
            if (![[NSFileManager defaultManager] fileExistsAtPath:tempPath]) [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
            
            NSMutableString *seriesStr = [NSMutableString stringWithString: @"series"];
            if( [curImage valueForKeyPath: @"series.name"])
                seriesStr = [NSMutableString stringWithString: [curImage valueForKeyPath: @"series.name"]];
            
            [BrowserController replaceNotAdmitted:seriesStr];
            tempPath = [tempPath stringByAppendingPathComponent: seriesStr ];
            tempPath = [tempPath stringByAppendingFormat:@"_%@", [curImage valueForKeyPath: @"series.id"]];
            
            // Find the SERIES folder
            if (![[NSFileManager defaultManager] fileExistsAtPath:tempPath]) [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
            
            long imageNo = [[curImage valueForKey:@"instanceNumber"] intValue];
            
            if( previousSeries != [[curImage valueForKeyPath: @"series.id"] intValue])
            {
                previousSeries = [[curImage valueForKeyPath: @"series.id"] intValue];
                serieCount++;
            }
            
            dest = [NSString stringWithFormat:@"%@/IM-%4.4d-%4.4d.%@", tempPath, (int) serieCount, (int) imageNo, extension];
            
            int t = 2;
            while( [[NSFileManager defaultManager] fileExistsAtPath: dest])
            {
                dest = [NSString stringWithFormat:@"%@/IM-%4.4d-%4.4d-%4.4d.%@", tempPath, (int) serieCount, (int) imageNo, t, extension];
                t++;
            }
            
            if( t != 2)
            {
                [renameArray addObject: [NSDictionary dictionaryWithObjectsAndKeys: [NSString stringWithFormat:@"%@/IM-%4.4d-%4.4d.%@", tempPath, (int) serieCount, (int) imageNo, extension], @"oldName", [NSString stringWithFormat:@"%@/IM-%4.4d-%4.4d-%4.4d.%@", tempPath, (int) serieCount, (int) imageNo, 1, extension], @"newName", nil]];
            }
            
            DCMPix* dcmPix = [[DCMPix alloc] initWithPath: [curImage valueForKey:@"completePathResolved"] :0 :1 :nil :[[curImage valueForKey:@"frameID"] intValue] :[[curImage valueForKeyPath:@"series.id"] intValue] isBonjour:![_database isLocal] imageObj:curImage];
            
            if( dcmPix)
            {
                float curWW = 0;
                float curWL = 0;
                
                if( [[curImage valueForKey:@"series"] valueForKey:@"windowWidth"])
                {
                    curWW = [[[curImage valueForKey:@"series"] valueForKey:@"windowWidth"] floatValue];
                    curWL = [[[curImage valueForKey:@"series"] valueForKey:@"windowLevel"] floatValue];
                }
                
                if( curWW != 0 && curWW !=curWL)
                    [dcmPix checkImageAvailble :curWW :curWL];
                else
                    [dcmPix checkImageAvailble :[dcmPix savedWW] :[dcmPix savedWL]];
                
                if( [format isEqualToString:@"jpg"])
                {
                    NSArray *representations = [[dcmPix image] representations];
                    NSData *bitmapData = [NSBitmapImageRep representationOfImageRepsInArray:representations usingType:NSBitmapImageFileTypeJPEG properties:[NSDictionary dictionaryWithObject:[NSDecimalNumber numberWithFloat:0.9] forKey:NSImageCompressionFactor]];
                    [bitmapData writeToFile:dest atomically:YES];
                }
                else
                {
                    [[[dcmPix image] TIFFRepresentation] writeToFile:dest atomically:YES];
                }
                
                [dcmPix release];
            }
            
            [splash incrementBy:1];
            
            if( [splash aborted])
                i = [filesToExport count];
        }
        
        for( NSDictionary *d in renameArray)
            [[NSFileManager defaultManager] moveItemAtPath: [d objectForKey: @"oldName"] toPath: [d objectForKey: @"newName"] error: nil];
        
        //close progress window
        [splash close];
        [splash autorelease];
    }
}

- (void)exportJPEG: (id)sender
{
    [self exportImageAs: @"jpg" sender: sender];
}

- (void)exportTIFF: (id)sender
{
    [self exportImageAs: @"tif" sender: sender];
}



-(IBAction)sendMail:(id)sender
{
    NSLog(@"Email export is disabled: Mail integration has been removed.");
}


+ (NSMutableString*) replaceNotAdmitted: (NSString*)name
{
    NSMutableString* mstr;
    if ([name isKindOfClass:[NSMutableString class]])
        mstr = (NSMutableString*) name;
    else
        mstr = [[name mutableCopy] autorelease];
    
    [mstr replaceOccurrencesOfString:@" " withString:@"_" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"." withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"," withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"^" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"/" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"\\" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"|" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"-" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@":" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"*" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"<" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@">" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"?" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"#" withString:@"" options:0 range:mstr.range];
    [mstr replaceOccurrencesOfString:@"%" withString:@"" options:0 range:mstr.range];
    
    return mstr;
}

- (NSArray*) exportDICOMFileInt: (NSString*) location files: (NSMutableArray*) filesToExport objects: (NSMutableArray*) dicomFiles2Export
{
    return [self exportDICOMFileInt: [NSMutableDictionary dictionaryWithObjectsAndKeys: location, @"location", filesToExport, @"filesToExport", dicomFiles2Export, @"dicomFiles2Export", nil]];
}

- (void) runInformationAlertPanel:(NSMutableDictionary*) dict
{
    int a = HorosPresentInformationalAlert( [dict objectForKey: @"title"], @"%@", [dict objectForKey: @"button1"], [dict objectForKey: @"button2"], [dict objectForKey: @"button3"], [dict objectForKey: @"message"]);
    
    [dict setObject: [NSNumber numberWithInt: a] forKey: @"result"];
}

- (NSArray*) exportDICOMFileInt: (NSMutableDictionary*) parameters
{
    DicomDatabase *database = [NSThread isMainThread] ? self.database : self.database.independentDatabase;
    __block NSArray *result = nil;
    N2PerformManagedObjectContextBlockAndWait(database.managedObjectContext, ^{
        result = [[self exportDICOMFileIntOnContextQueue:parameters database:database] retain];
    });
    return [result autorelease];
}

- (NSArray*)exportDICOMFileIntOnContextQueue:(NSMutableDictionary*)parameters database:(DicomDatabase *)idatabase
{
    NSAutoreleasePool *pool = nil;
    
    if( [NSThread isMainThread] == NO) // This is IMPORTANT for the result ! A thread cannot return a 'autorelease' object without a pool.... DO NOT MODIFY !
        pool = [[NSAutoreleasePool alloc] init];
    
    NSMutableArray *result = [NSMutableArray array];
    
    @synchronized( parameters)
    {
        [parameters setObject: result forKey: @"result"];
    }
    
    @try
    {
        NSString *location = [parameters objectForKey: @"location"];
        NSMutableArray *filesToExport = [parameters objectForKey: @"filesToExport"];
        NSMutableArray *dicomFiles2Export = [NSMutableArray arrayWithArray: [idatabase objectsWithIDs: [parameters objectForKey: @"dicomFiles2Export"]]];
        NSThread *activityThread = parameters[@"activityThread"] ?: [NSThread currentThread];
        
        [filesToExport removeDuplicatedStringsInSyncWithThisArray: dicomFiles2Export];
        
        NSString			*dest = nil, *path = location;
        Wait                *splash = nil;
        BOOL addDICOMDIR = parameters[@"addDICOMDIR"] ? [parameters[@"addDICOMDIR"] boolValue] : [[NSUserDefaults standardUserDefaults] boolForKey:@"AddDICOMDIRForExport"];
        BOOL encrypt = parameters[@"encrypt"] ? [parameters[@"encrypt"] boolValue] : [[NSUserDefaults standardUserDefaults] boolForKey:@"encryptForExport"];
        NSString *exportPassword = parameters[@"password"] ?: self.passwordForExportEncryption;
        __block NSInteger folderTreeSelectedTag = 0;
        __block NSInteger compressionMatrixSelectedTag = 0;
        if (parameters[@"folderTreeTag"] && parameters[@"compressionTag"]) {
            folderTreeSelectedTag = [parameters[@"folderTreeTag"] integerValue];
            compressionMatrixSelectedTag = [parameters[@"compressionTag"] integerValue];
        } else {
            void (^readSettings)(void) = ^{
                folderTreeSelectedTag = [folderTree selectedTag];
                compressionMatrixSelectedTag = [compressionMatrix selectedTag];
            };
            if ([NSThread isMainThread]) readSettings();
            else dispatch_sync(dispatch_get_main_queue(), readSettings);
        }
        long				previousSeries = -1, serieCount = 0;
        
        if( [NSThread isMainThread])
            splash = [[Wait alloc] initWithString:NSLocalizedString( @"Exporting...", nil) :YES];
        
        DicomStudy			*previousStudy = nil;
        BOOL				exportAborted = NO;
        NSMutableArray		*renameArray = [NSMutableArray array];
        
        [splash setCancel:YES];
        [splash showWindow:self];
        [[splash progress] setMaxValue:[filesToExport count]];
        
        [[DicomStudy dbModifyLock] lock];
        
        @try
        {
            for( int i = 0; i < [filesToExport count]; i++)
            {
                if (activityThread.isCancelled) {
                    exportAborted = YES;
                    break;
                }
                NSManagedObject	*curImage = [dicomFiles2Export objectAtIndex:i];
                NSString		*extension = [[filesToExport objectAtIndex:i] pathExtension];
                
                if( [curImage valueForKey: @"fileType"])
                {
                    if( [[curImage valueForKey: @"fileType"] hasPrefix:@"DICOM"])
                        extension = @"dcm";
                }
                
                if([extension isEqualToString:@""])
                    extension = @"dcm";
                
                NSString *tempPath;
                // if creating DICOMDIR. Limit length to 8 char
                if (!addDICOMDIR)
                {
                    NSString *name = [curImage valueForKeyPath: @"series.study.name"];
                    
                    if( name.length == 0)
                        name = @"unnamed";
                    
                    tempPath = [path stringByAppendingPathComponent: [BrowserController replaceNotAdmitted: [NSMutableString stringWithString: name]]];
                }
                else
                {
                    NSMutableString *name;
                    
                    if( [[curImage valueForKeyPath: @"series.study.name"] length] == 0)
                        name = [NSMutableString stringWithString: @"unnamed"];
                    
                    else if ([(NSString*) [curImage valueForKeyPath: @"series.study.name"] length] > 8)
                        name = [NSMutableString stringWithString:[[[curImage valueForKeyPath: @"series.study.name"] substringToIndex:7] uppercaseString]];
                    else
                        name = [NSMutableString stringWithString:[[curImage valueForKeyPath: @"series.study.name"] uppercaseString]];
                    
                    NSData* asciiData = [name dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:YES];
                    name = [[[NSMutableString alloc] initWithData:asciiData encoding:NSASCIIStringEncoding] autorelease];
                    
                    [BrowserController replaceNotAdmitted: name];
                    
                    tempPath = [path stringByAppendingPathComponent:name];
                }
                
                @synchronized( parameters)
                {
                    [result addObject: [tempPath lastPathComponent]];
                }
                
                // Find the DICOM-PATIENT folder
                if ( ![[NSFileManager defaultManager] fileExistsAtPath:tempPath])
                {
                    [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
                }
                else
                {
                    if( i == 0)
                    {
                        NSMutableDictionary *options = [NSMutableDictionary dictionaryWithObjectsAndKeys:	NSLocalizedString(@"Export", nil), @"title",
                                                        [NSString stringWithFormat: NSLocalizedString(@"A folder already exists. Should I replace it? It will delete the entire content of this folder (%@), or merge the existing content with the new files?", nil), [tempPath lastPathComponent]], @"message",
                                                        NSLocalizedString(@"Replace", nil), @"button1",
                                                        NSLocalizedString(@"Cancel", nil), @"button2",
                                                        NSLocalizedString(@"Merge", nil), @"button3",
                                                        nil];
                        
                        [self performSelectorOnMainThread: @selector(runInformationAlertPanel:) withObject: options waitUntilDone: YES]; // YES : because we are waiting the result
                        
                        int a;
                        if( [options objectForKey: @"result"])
                            a = [[options objectForKey: @"result"] intValue];
                        else a = HorosAlertResponseSecondButton; // Cancel
                        
                        if( a == HorosAlertResponseFirstButton)
                        {
                            [[NSFileManager defaultManager] removeItemAtPath:tempPath error:NULL];
                            [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
                        }
                        else if( a == HorosAlertResponseThirdButton)
                        {
                            // Merge
                        }
                        else break;
                    }
                }
                
                NSString *studyPath = nil;
                
                if(folderTreeSelectedTag == 0)
                {
                    NSString *name = [curImage valueForKeyPath: @"series.study.studyName"];
                    NSString *idstring = [curImage valueForKeyPath: @"series.study.id"];
                    
                    if( name.length == 0)
                        name = @"unnamed";
                    
                    if( idstring == nil)
                        idstring = @"0";
                    
                    NSString *studyId = [BrowserController replaceNotAdmitted: [NSMutableString stringWithString: idstring]];
                    NSString *studyName = [BrowserController replaceNotAdmitted: [NSMutableString stringWithString: name]];
                    
                    if( studyId == nil || [studyId length] == 0)
                        studyId = @"0";
                    
                    if( studyName.length == 0)
                        studyName = @"unnamed";
                    
                    if (!addDICOMDIR)
                        tempPath = [tempPath stringByAppendingPathComponent: [NSString stringWithFormat: @"%@ - %@", studyName, studyId]];
                    else
                    {
                        NSMutableString *name;
                        if ([(NSString*)studyId length] > 8)
                            name = [NSMutableString stringWithString:[[studyId substringToIndex:7] uppercaseString]];
                        else
                            name = [NSMutableString stringWithString:[studyId uppercaseString]];
                        
                        NSData* asciiData = [name dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:YES];
                        name = [[[NSMutableString alloc] initWithData:asciiData encoding:NSASCIIStringEncoding] autorelease];
                        
                        [BrowserController replaceNotAdmitted: name];
                        tempPath = [tempPath stringByAppendingPathComponent:name];
                    }
                    
                    // Find the DICOM-STUDY folder
                    if (![[NSFileManager defaultManager] fileExistsAtPath:tempPath])
                        [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
                    
                    studyPath = tempPath;
                    
                    NSString *sname = [curImage valueForKeyPath: @"series.name"];
                    if( sname.length == 0)
                        sname = @"series";
                    
                    NSString *seriesName = [BrowserController replaceNotAdmitted: [NSMutableString stringWithString: sname]];
                    
                    NSNumber *seriesId = [curImage valueForKeyPath: @"series.id"];
                    
                    if( seriesId == nil)
                        seriesId = [NSNumber numberWithInt: 0];
                    
                    if( seriesName.length == 0)
                        seriesName = @"unnamed";
                    
                    if ( !addDICOMDIR)
                    {
                        NSMutableString *seriesStr = [NSMutableString stringWithString: seriesName];
                        
                        [BrowserController replaceNotAdmitted:seriesStr];
                        
                        tempPath = [tempPath stringByAppendingPathComponent: seriesStr ];
                        tempPath = [tempPath stringByAppendingFormat:@"_%@", seriesId];
                    }
                    else
                    {
                        NSMutableString *name;
                        
                        name = [NSMutableString stringWithString: [[seriesId stringValue] uppercaseString]];
                        
                        NSData* asciiData = [name dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:YES];
                        name = [[[NSMutableString alloc] initWithData:asciiData encoding:NSASCIIStringEncoding] autorelease];
                        
                        [BrowserController replaceNotAdmitted: name];
                        tempPath = [tempPath stringByAppendingPathComponent:name];
                    }
                    
                    // Find the DICOM-SERIE folder
                    if (![[NSFileManager defaultManager] fileExistsAtPath:tempPath])
                        [[NSFileManager defaultManager] createDirectoryAtPath:tempPath withIntermediateDirectories:YES attributes:nil error:NULL];
                }
                else studyPath = tempPath;
                
                if( previousStudy != [curImage valueForKeyPath: @"series.study"])
                {
                    previousStudy = [curImage valueForKeyPath: @"series.study"];
                }
                
                long imageNo = [[curImage valueForKey:@"instanceNumber"] intValue];
                
                if( previousSeries != [[curImage valueForKeyPath: @"series.id"] intValue])
                {
                    previousSeries = [[curImage valueForKeyPath: @"series.id"] intValue];
                    serieCount++;
                }
                if (!addDICOMDIR)
                    dest = [NSString stringWithFormat:@"%@/IM-%4.4d-%4.4d.%@", tempPath, (int) serieCount, (int) imageNo, extension];
                else
                    dest = [NSString stringWithFormat:@"%@/%4.4d%4.4d", tempPath, (int) serieCount, (int) imageNo];
                
                int t = 2;
                while( [[NSFileManager defaultManager] fileExistsAtPath: dest])
                {
                    if (!addDICOMDIR)
                        dest = [NSString stringWithFormat:@"%@/IM-%4.4d-%4.4d-%4.4d.%@", tempPath, (int) serieCount, (int) imageNo, t, extension];
                    else
                        dest = [NSString stringWithFormat:@"%@/%4.4d%d", tempPath, (int) imageNo, t];
                    t++;
                }
                
                if( t != 2)
                {
                    if (!addDICOMDIR)
                        [renameArray addObject: [NSDictionary dictionaryWithObjectsAndKeys: [NSString stringWithFormat:@"%@/IM-%4.4d-%4.4d.%@", tempPath, (int) serieCount, (int) imageNo, extension], @"oldName", [NSString stringWithFormat:@"%@/IM-%4.4d-%4.4d-%4.4d.%@", tempPath, (int) serieCount, (int) imageNo, 1, extension], @"newName", nil]];
                    else
                        [renameArray addObject: [NSDictionary dictionaryWithObjectsAndKeys: [NSString stringWithFormat:@"%@/%4.4d%4.4d", tempPath, (int) serieCount, (int) imageNo], @"oldName", [NSString stringWithFormat:@"%@/%4.4d%d", tempPath, (int) imageNo, 1], @"newName", nil]];
                }
                
                NSError *error = nil;
                BOOL isDICOM = [[curImage valueForKey: @"fileType"] hasPrefix:@"DICOM"];
                BOOL written = dest && (isDICOM ?
                    [DicomDatabase exportDicomFileAtPath:[filesToExport objectAtIndex:i] toPath:dest compressionTag:compressionMatrixSelectedTag activityThread:activityThread error:&error] :
                    [[NSFileManager defaultManager] copyItemAtPath:[filesToExport objectAtIndex:i] toPath:dest error:&error]);
                if( !written)
                {
                    if (activityThread.isCancelled) {
                        exportAborted = YES;
                        break;
                    }
                    NSLog( @"***** %@", error);
                    NSLog( @"***** src = %@", [filesToExport objectAtIndex:i]);
                    NSLog( @"***** dst = %@", dest);
                    parameters[@"exportError"] = error ?: [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
                    exportAborted = YES;
                    break;
                }
                
                
                if( [extension isEqualToString:@"hdr"])		// ANALYZE -> COPY IMG
                {
                    if (![[NSFileManager defaultManager] copyItemAtPath:[[[filesToExport objectAtIndex:i] stringByDeletingPathExtension] stringByAppendingPathExtension:@"img"] toPath:[[dest stringByDeletingPathExtension] stringByAppendingPathExtension:@"img"] error:&error]) {
                        parameters[@"exportError"] = error;
                        exportAborted = YES;
                        break;
                    }
                }
                
                [splash incrementBy:1];
                
                activityThread.progress = (float) (i + 1) / (float) [filesToExport count];
                activityThread.status = N2LocalizedSingularPluralCount( [filesToExport count]-i-1, NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil));
                
                if( [splash aborted] || activityThread.isCancelled)
                {
                    i = [filesToExport count];
                    exportAborted = YES;
                }
            }
        }
        @catch (NSException * e)
        {
            N2LogExceptionWithStackTrace(e);
            parameters[@"exportError"] = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:@{NSLocalizedDescriptionKey: e.reason ?: @"DICOM export failed."}];
            exportAborted = YES;
        }
        
        [[DicomStudy dbModifyLock] unlock];
        
        for( NSDictionary *d in renameArray)
            [[NSFileManager defaultManager] moveItemAtPath: [d objectForKey: @"oldName"] toPath: [d objectForKey: @"newName"] error: nil];
        
        //close progress window
        [splash close];
        [splash autorelease];
        
        
        // ANR - I had to create this loop, otherwise, if I export a folder on the desktop, the dcmkdir will scan all files and folders available on the desktop.... not only the exported folder.
        
        if (addDICOMDIR && exportAborted == NO)
        {
            for( int i = 0; i < [filesToExport count]; i++)
            {
                NSManagedObject	*curImage = [dicomFiles2Export objectAtIndex:i];
                NSString *studyName = [curImage valueForKeyPath: @"series.study.name"];
                
                if( studyName.length == 0)
                    studyName = @"unnamed";
                
                NSMutableString *name;
                
                if ([studyName length] > 8)
                    name = [NSMutableString stringWithString:[[studyName substringToIndex:7] uppercaseString]];
                else
                    name = [NSMutableString stringWithString:[studyName uppercaseString]];
                
                NSData* asciiData = [name dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:YES];
                name = [[[NSMutableString alloc] initWithData:asciiData encoding:NSASCIIStringEncoding] autorelease];
                
                [BrowserController replaceNotAdmitted: name];
                
                NSString *tempPath = [path stringByAppendingPathComponent:name];
                
                if( [[NSFileManager defaultManager] fileExistsAtPath: [tempPath stringByAppendingPathComponent:@"DICOMDIR"]] == NO)
                {
                    activityThread.status = NSLocalizedString( @"Writing DICOMDIR...", nil);
                    [DicomDir createDicomDirAtDir: tempPath];
                    if (![[NSFileManager defaultManager] fileExistsAtPath:[tempPath stringByAppendingPathComponent:@"DICOMDIR"]]) {
                        parameters[@"exportError"] = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"The DICOM directory could not be written.", nil)}];
                        exportAborted = YES;
                        break;
                    }
                }
            }
        }
        if( encrypt && exportAborted == NO)
        {
            for( int i = 0; i < [filesToExport count]; i++)
            {
                NSManagedObject	*curImage = [dicomFiles2Export objectAtIndex:i];
                
                NSString *studyName = [curImage valueForKeyPath: @"series.study.name"];
                
                if( studyName.length == 0)
                    studyName = @"unnamed";
                
                NSMutableString *name;
                NSString *tempPath;
                
                if( !addDICOMDIR)
                    tempPath = [path stringByAppendingPathComponent: [BrowserController replaceNotAdmitted: [NSMutableString stringWithString: studyName]]];
                else
                {
                    if ([studyName length] > 8)
                        name = [NSMutableString stringWithString:[[studyName substringToIndex:7] uppercaseString]];
                    else
                        name = [NSMutableString stringWithString:[studyName uppercaseString]];
                    
                    NSData* asciiData = [name dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:YES];
                    name = [[[NSMutableString alloc] initWithData:asciiData encoding:NSASCIIStringEncoding] autorelease];
                    
                    [BrowserController replaceNotAdmitted: name];
                    
                    tempPath = [path stringByAppendingPathComponent:name];
                }
                
                [[NSFileManager defaultManager] removeItemAtPath: [tempPath stringByAppendingPathExtension: @"zip"] error: nil];
            }
            
            for( int i = 0; i < [filesToExport count]; i++)
            {
                NSManagedObject	*curImage = [dicomFiles2Export objectAtIndex:i];
                NSString *studyName = [curImage valueForKeyPath: @"series.study.name"];
                
                if( studyName.length == 0)
                    studyName = @"unnamed";
                
                NSMutableString *name;
                NSString *tempPath;
                
                if( !addDICOMDIR)
                    tempPath = [path stringByAppendingPathComponent: [BrowserController replaceNotAdmitted: [NSMutableString stringWithString: studyName]]];
                else
                {
                    if ([studyName length] > 8)
                        name = [NSMutableString stringWithString:[[studyName substringToIndex:7] uppercaseString]];
                    else
                        name = [NSMutableString stringWithString:[studyName uppercaseString]];
                    
                    NSData* asciiData = [name dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:YES];
                    name = [[[NSMutableString alloc] initWithData:asciiData encoding:NSASCIIStringEncoding] autorelease];
                    
                    [BrowserController replaceNotAdmitted: name];
                    
                    tempPath = [path stringByAppendingPathComponent:name];
                }
                
                if( [[NSFileManager defaultManager] fileExistsAtPath: [tempPath stringByAppendingPathExtension: @"zip"]] == NO)
                {
                    [BrowserController encryptFileOrFolder: tempPath inZIPFile: [tempPath stringByAppendingPathExtension: @"zip"] password: exportPassword];
                    if ([[NSFileManager defaultManager] fileExistsAtPath:tempPath] ||
                        ![[NSFileManager defaultManager] fileExistsAtPath:[tempPath stringByAppendingPathExtension:@"zip"]]) {
                        parameters[@"exportError"] = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:@{NSLocalizedDescriptionKey: NSLocalizedString(@"The encrypted export could not be completed.", nil)}];
                        exportAborted = YES;
                        break;
                    }
                }
            }
        }
    }
    @catch (NSException * e)
    {
        N2LogExceptionWithStackTrace(e);
        parameters[@"exportError"] = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:@{NSLocalizedDescriptionKey: e.reason ?: @"DICOM export failed."}];
    }
    
    if (!parameters[@"password"])
        self.passwordForExportEncryption = @"";
    
    [pool release];
    
    if( [NSThread isMainThread])
        return result;
    else
        return nil;
}

+ (void) encryptFiles: (NSArray*) srcFiles inZIPFile: (NSString*) destFile password: (NSString*) password
{
    NSTask *t;
    NSArray *args;
    
    if( destFile)
        [[NSFileManager defaultManager] removeItemAtPath: destFile error: nil];
    
    WaitRendering *wait = nil;
    if( [NSThread isMainThread])
    {
        wait = [[WaitRendering alloc] init: NSLocalizedString(@"Compressing the files...", nil)];
        [wait showWindow:self];
    }
    
    @try
    {
#define CHUNKZIP 1000
        
        int total = [srcFiles count];
        
        for( int i = 0; i < total;)
        {
            int no;
            
            if( i + CHUNKZIP >= total) no = total - i;
            else no = CHUNKZIP;
            
            NSRange range = NSMakeRange( i, no);
            
            id *objs = (id*) malloc( no * sizeof( id));
            if( objs)
            {
                [srcFiles getObjects: objs range: range];
                
                NSArray *subArray = [NSArray arrayWithObjects: objs count: no];
                
                t = [[[NSTask alloc] init] autorelease];
                [t setExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/zip"]];
                
                if( [password length] > 0)
                    args = [NSArray arrayWithObjects: @"-q", @"-j", @"-e", @"-P", password, destFile, nil];
                else
                    args = [NSArray arrayWithObjects: @"-q", @"-j", destFile, nil];
                
                args = [args arrayByAddingObjectsFromArray: subArray];
                
                [t setArguments: args];
                HorosLaunchTaskOrRaise(t);
                while( [t isRunning]) [NSThread sleepForTimeInterval: 0.01];
                
                free( objs);
            }
            
            i += no;
        }
    }
    @catch (NSException *e)
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    [wait close];
    [wait autorelease];
}

+ (void) encryptFileOrFolder: (NSString*) srcFolder inZIPFile: (NSString*) destFile password: (NSString*) password
{
    return [BrowserController encryptFileOrFolder: srcFolder inZIPFile: destFile password: password deleteSource: YES showGUI: YES];
}

+ (void) encryptFileOrFolder: (NSString*) srcFolder inZIPFile: (NSString*) destFile password: (NSString*) password deleteSource: (BOOL) deleteSource
{
    return [BrowserController encryptFileOrFolder: srcFolder inZIPFile: destFile password: password deleteSource: deleteSource showGUI: YES];
}

+ (void) encryptFileOrFolder: (NSString*) srcFolder inZIPFile: (NSString*) destFile password: (NSString*) password deleteSource: (BOOL) deleteSource showGUI: (BOOL) showGUI
{
    NSTask *t;
    NSArray *args;
    
    if( destFile)
        [[NSFileManager defaultManager] removeItemAtPath: destFile error: nil];
    
    @synchronized (destFile) {
        WaitRendering *wait = nil;
        if( [NSThread isMainThread] && showGUI == YES)
        {
            wait = [[WaitRendering alloc] init: NSLocalizedString(@"Compressing the files...", nil)];
            [wait showWindow:self];
        }
        
        [NSThread currentThread].status = NSLocalizedString( @"Compressing the files...", nil);
        
        @try
        {
            t = [[[NSTask alloc] init] autorelease];
            [t setExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/zip"]];
            
            BOOL isDirectory;
            
            if( [[NSFileManager defaultManager] fileExistsAtPath: srcFolder isDirectory: &isDirectory])
            {
                [t setCurrentDirectoryURL:[NSURL fileURLWithPath:[srcFolder stringByDeletingLastPathComponent] isDirectory:YES]];
                
                if( [password length] > 0)
                    args = [NSArray arrayWithObjects: @"-q", @"-r", @"-e", @"-P", password, destFile, [srcFolder lastPathComponent], nil];
                else
                    args = [NSArray arrayWithObjects: @"-q", @"-r", destFile, [srcFolder lastPathComponent], nil];
                
                [t setArguments: args];
                HorosLaunchTaskOrRaise(t);
                while( [t isRunning])
                    [NSThread sleepForTimeInterval: 0.1];
                
                // Avoid waitUntilExit here: it allows the main run loop to continue.
                
                if( [t terminationStatus] == 0 && deleteSource == YES)
                {
                    if( srcFolder)
                        [[NSFileManager defaultManager] removeItemAtPath: srcFolder error: nil];
                }
            }
        }
        @catch (NSException *e)
        {
            N2LogExceptionWithStackTrace(e);
        }
        
        [wait close];
        [wait autorelease];
    }
}

#ifdef OSIRIX_VIEWER
- (void) exportROIAndKeyImagesAsDICOMSeries: (id) sender
{
    WaitRendering *wait = [[WaitRendering alloc] init: NSLocalizedString(@"Generating the DICOM files...", nil)];
    [wait showWindow: self];
    
    DICOMExport *exporter = [[[DICOMExport alloc] init] autorelease];
    NSMutableArray *producedFiles = [NSMutableArray array];
    
    [exporter setSeriesDescription: NSLocalizedString( @"ROIs and Key Images", nil)];
    [exporter setSeriesNumber: 0];
    
    NSEvent *event = [[NSApplication sharedApplication] currentEvent];
    NSArray *images = nil;
    if([event modifierFlags] & NSEventModifierFlagOption)
        images = [self KeyImages: self];
    else if([event modifierFlags] & NSEventModifierFlagShift)
        images = [self ROIImages: self];
    else
        images = [self ROIsAndKeyImages: self];
    
    for( DicomImage *image in images)
    {
        NSDictionary *d = [image imageAsDICOMScreenCapture: exporter];
        if( d)
            [producedFiles addObject: d];
    }
    
    if( [producedFiles count])
    {
        NSArray *objects = [BrowserController.currentBrowser.database addFilesAtPaths: [producedFiles valueForKey: @"file"]
                                                                    postNotifications: YES
                                                                            dicomOnly: YES
                                                                  rereadExistingItems: YES
                                                                    generatedByOsiriX: YES];
        
        objects = [BrowserController.currentBrowser.database objectsWithIDs: objects];
        
        if( objects.count)
            [self findAndSelectFile: nil image: objects.lastObject shouldExpand: NO];
    }
    
    [wait close];
    [wait autorelease];
}
#endif

- (void) exportDICOMFile: (id)sender
{
    NSOpenPanel *sPanel = [NSOpenPanel openPanel];
    
    [sPanel setCanChooseDirectories:YES];
    [sPanel setCanChooseFiles:NO];
    [sPanel setAllowsMultipleSelection:NO];
    [sPanel setMessage: NSLocalizedString(@"Select the location where to export the DICOM files:",nil)];
    [sPanel setPrompt: NSLocalizedString(@"Choose",nil)];
    [sPanel setTitle: NSLocalizedString(@"Export",nil)];
    [sPanel setCanCreateDirectories:YES];
    [sPanel setAccessoryView:exportAccessoryView];
    self.passwordForExportEncryption = @"";
    
    [compressionMatrix selectCellWithTag: [[NSUserDefaults standardUserDefaults] integerForKey: @"Compression Mode for Export"]];
    
    if ([sPanel runModal] == NSModalResponseOK)
    {
        [sPanel makeFirstResponder: nil];
        
        NSMutableArray *dicomFiles2Export = [NSMutableArray array];
        NSMutableArray *filesToExport;
        
        WaitRendering *wait = [[WaitRendering alloc] init: NSLocalizedString(@"Preparing the files...", nil)];
        [wait showWindow: self];
        
        if( ([sender isKindOfClass: [NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
            filesToExport = [self filesForDatabaseMatrixSelection: dicomFiles2Export onlyImages: NO];
        else
            filesToExport = [self filesForDatabaseOutlineSelection: dicomFiles2Export onlyImages: NO];
        
        if( [[NSUserDefaults standardUserDefaults] boolForKey: @"AddROIsForExport"] == NO)
        {
            NSPredicate *predicate = nil;
            
            @try
            {
                predicate = [NSPredicate predicateWithFormat: @"!(series.name CONTAINS[c] %@) AND !(series.id == %@)", @"OsiriX ROI SR", @"5002"];
                dicomFiles2Export = [[[dicomFiles2Export filteredArrayUsingPredicate: predicate] mutableCopy] autorelease];
                
                predicate = [NSPredicate predicateWithFormat: @"!(series.name CONTAINS[c] %@) AND !(series.id == %@)", @"OsiriX Report SR", @"5003"];
                dicomFiles2Export = [[[dicomFiles2Export filteredArrayUsingPredicate: predicate] mutableCopy] autorelease];
                
                predicate = [NSPredicate predicateWithFormat: @"!(series.name CONTAINS[c] %@) AND !(series.id == %@)", @"OsiriX Annotations SR", @"5004"];
                dicomFiles2Export = [[[dicomFiles2Export filteredArrayUsingPredicate: predicate] mutableCopy] autorelease];
                
                predicate = [NSPredicate predicateWithFormat: @"!(series.name CONTAINS[c] %@) AND !(series.id == %@)", @"OsiriX No Autodeletion", @"5005"];
                dicomFiles2Export = [[[dicomFiles2Export filteredArrayUsingPredicate: predicate] mutableCopy] autorelease];
                
                predicate = [NSPredicate predicateWithFormat: @"!(series.name CONTAINS[c] %@) AND !(series.id == %@)", @"OsiriX WindowsState SR", @"5006"];
                dicomFiles2Export = [[[dicomFiles2Export filteredArrayUsingPredicate: predicate] mutableCopy] autorelease];
            }
            @catch (NSException *e)
            {
                N2LogExceptionWithStackTrace(e);
            }
            
            filesToExport = [[[dicomFiles2Export valueForKey: @"completePath"] mutableCopy] autorelease];
        }
        
        [wait close];
        [wait autorelease];
        
        NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObjectsAndKeys:sPanel.URL.path, @"location", filesToExport, @"filesToExport", [dicomFiles2Export valueForKey:@"objectID"], @"dicomFiles2Export", nil];
        
        NSThread* t = [[[ThreadsManager defaultManager] newActivityThreadWithTarget:self selector:@selector(exportDICOMFileInt:) object:d] autorelease];
        t.name = NSLocalizedString( @"Exporting...", nil);
        t.supportsCancel = YES;
        t.status = N2LocalizedSingularPluralCount( [filesToExport count], NSLocalizedString(@"file", nil), NSLocalizedString(@"files", nil));
        
        [[ThreadsManager defaultManager] addThreadAndStart: t];
        
        //Workaround for UI calls from background UI (runtime warnings) - Binding could be the definitive resolution for this
        __block NSInteger compressionMatrixSelectedTag = 1;
        if ([NSThread isMainThread])
        {
            compressionMatrixSelectedTag = [compressionMatrix selectedTag];
        }
        else
        {
            dispatch_sync(dispatch_get_main_queue(), ^(void) {
                compressionMatrixSelectedTag = [compressionMatrix selectedTag];
            });
        }
        
        [[NSUserDefaults standardUserDefaults] setInteger:[compressionMatrix selectedTag] forKey:@"Compression Mode for Export"];
    }
}

- (void)burnDICOM: (id)sender
{
    for( NSWindow *win in [NSApp windows])
    {
        if( [[win windowController] isKindOfClass:[BurnerWindowController class]])
        {
            HorosPresentInformationalAlert( NSLocalizedString(@"Burn", nil), NSLocalizedString(@"A burn session is already opened. Close it to burn a new study.", nil), NSLocalizedString(@"OK", nil), nil, nil);
            [win makeKeyAndOrderFront:self];
            return;
        }
    }
    
    NSMutableArray *managedObjects = [NSMutableArray array];
    NSMutableArray *filesToBurn;
    //Burn additional Files. Not just images. Add SRs
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix) filesToBurn = [self filesForDatabaseMatrixSelection:managedObjects onlyImages:NO];
    else filesToBurn = [self filesForDatabaseOutlineSelection: managedObjects onlyImages:NO];
    
    BurnerWindowController *burnerWindowController = [[BurnerWindowController alloc] initWithFiles:filesToBurn managedObjects:managedObjects];
    
    [burnerWindowController showWindow:self];
}

- (IBAction)anonymizeDICOM:(id)sender
{
    NSMutableArray *dicomFiles2Anonymize = [NSMutableArray array];
    NSMutableArray *filesToAnonymize;
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        filesToAnonymize = [self filesForDatabaseMatrixSelection: dicomFiles2Anonymize];
    else
        filesToAnonymize = [self filesForDatabaseOutlineSelection: dicomFiles2Anonymize];
    
    [filesToAnonymize removeDuplicatedStringsInSyncWithThisArray: dicomFiles2Anonymize];
    
    for( int i = 0 ; i < dicomFiles2Anonymize.count; i++)
    {
        if( [[[dicomFiles2Anonymize objectAtIndex: i] fileType] isEqualToString: @"DICOM"] == NO)
        {
            [dicomFiles2Anonymize removeObjectAtIndex: i];
            [filesToAnonymize removeObjectAtIndex: i];
            
            i--;
        }
    }
    
    if( dicomFiles2Anonymize.count == 0)
    {
        HorosPresentAlert( NSLocalizedString(@"Anonymize Error", nil), NSLocalizedString(@"No DICOM files in this selection.", nil), nil, nil, nil);
    }
    else
    {
        NSArray* ref = [NSArray arrayWithObjects: filesToAnonymize, dicomFiles2Anonymize, NULL];
        [Anonymization showSavePanelForDefaultsKey:@"AnonymizationFields" modalForWindow:self.window modalDelegate:self didEndSelector:@selector(anonymizationSavePanelDidEnd:) representedObject:ref];
    }
}

-(void)anonymizationSavePanelDidEnd:(AnonymizationSavePanelController*)aspc
{
    NSArray* imagePaths = [aspc.representedObject objectAtIndex:0];
    NSArray* imageObjs = [aspc.representedObject objectAtIndex:1];
    
    switch (aspc.end)
    {
        case AnonymizationSavePanelSaveAs:
        {
            [Anonymization anonymizeFiles:imagePaths dicomImages: imageObjs toPath:aspc.outputDir withTags:aspc.anonymizationViewController.tagsValues];
        }
            break;
            
        case AnonymizationSavePanelAdd:
        case AnonymizationSavePanelReplace:
        {
            NSString* tempDir = [[NSFileManager defaultManager] tmpFilePathInTmp];
            NSDictionary* anonymizedFiles = [Anonymization anonymizeFiles:imagePaths dicomImages: imageObjs toPath:tempDir withTags:aspc.anonymizationViewController.tagsValues];
            
            // remove old files?
            if (aspc.end == AnonymizationSavePanelReplace)
                [self delItem:self]; // this assumes the selection hasn't changed since the user clicked the Anonymize button
            
            BOOL COPYDATABASE = [[NSUserDefaults standardUserDefaults] integerForKey: @"COPYDATABASE"];
            int COPYDATABASEMODE = [[NSUserDefaults standardUserDefaults] integerForKey: @"COPYDATABASEMODE"];
            
            [[NSUserDefaults standardUserDefaults] setBool: YES forKey: @"COPYDATABASE"];
            [[NSUserDefaults standardUserDefaults] setInteger: always forKey: @"COPYDATABASEMODE"];
            
            // add new files
            [self addFilesAndFolderToDatabase:anonymizedFiles.allValues];
            
            [[NSUserDefaults standardUserDefaults] setBool: COPYDATABASE forKey: @"COPYDATABASE"];
            [[NSUserDefaults standardUserDefaults] setInteger: COPYDATABASEMODE forKey: @"COPYDATABASEMODE"];
        }
            break;
    }
}


- (void) unmountPath:(NSString*) path
{
    [_sourcesTableView display];
    
    int attempts = 0;
    BOOL success = NO;
    while( success == NO)
    {
        success = [[NSWorkspace sharedWorkspace] unmountAndEjectDeviceAtPath:  path];
        if( success == NO)
        {
            attempts++;
            if( attempts < 5)
            {
                [NSThread sleepForTimeInterval: 1.0];
            }
            else success = YES;
        }
    }
    
    [_sourcesTableView display];
    _sourcesTableView.needsDisplay = YES;
    
    if( attempts == 5)
    {
        HorosPresentCriticalAlert(NSLocalizedString(@"Failed", nil), NSLocalizedString(@"Unable to unmount this disk. This disk is probably in used by another application.", nil), NSLocalizedString(@"OK",nil),nil, nil);
    }
}

- (void)alternateButtonPressed: (NSNotification*)n
{
    int i = [_sourcesTableView selectedRow];
    if( i > 0)
    {
        NSString *path = [[[bonjourBrowser services] objectAtIndex: i-1] valueForKey:@"Path"];
        
        [self resetToLocalDatabase];
        [self unmountPath: path];
    }
}



- (void) selectServer: (NSArray*)objects
{
    if( [objects count] > 0) [SendController sendFiles: objects];
    else HorosPresentCriticalAlert(NSLocalizedString(@"DICOM Send",nil),NSLocalizedString( @"No files are selected...",nil),NSLocalizedString( @"OK",nil), nil, nil);
}

- (void)export2PACS: (id)sender
{
    [self.window makeKeyAndOrderFront:sender];
    
    NSMutableArray	*objects = [NSMutableArray array];
    NSMutableArray  *files;
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        files = [self filesForDatabaseMatrixSelection:objects onlyImages: NO];
    else
        files = [self filesForDatabaseOutlineSelection:objects onlyImages: NO];
    
    [self selectServer: objects];
}

- (IBAction)querySelectedStudy: (id)sender
{
    id item = [sender isKindOfClass:[NSMenuItem class]] ? [sender representedObject] : nil;
    if (item == nil && databaseOutline.selectedRow >= 0)
        item = [databaseOutline itemAtRow:databaseOutline.selectedRow];
    if (item == nil)
        return;

    if ([self isSurgicalProcedureItem:item])
    {
        SurgicalProcedureEvent *event = item;
        NSString *patientID = [event.patientID stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *name = [[[event.name stringByReplacingOccurrencesOfString:@"^" withString:@" "]
            stringByReplacingOccurrencesOfString:@"," withString:@" "] uppercaseString];
        name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (patientID.length == 0 && name.length == 0)
        {
            HorosPresentCriticalAlert(NSLocalizedString(@"Patient details unavailable", nil),
                NSLocalizedString(@"This surgery has no patient ID or name to query.", nil),
                NSLocalizedString(@"OK", nil), nil, nil);
            return;
        }
        if (![QueryController openPatientQueryWithID:patientID name:name])
            HorosPresentCriticalAlert(NSLocalizedString(@"Query/Retrieve", nil),
                NSLocalizedString(@"The Query/Retrieve window is busy. Finish or cancel its current query, then try again.", nil),
                NSLocalizedString(@"OK", nil), nil, nil);
        return;
    }
    
    [self.window makeKeyAndOrderFront:sender];
    
    if( [QueryController currentQueryController] == nil) [[QueryController alloc] initAutoQuery : NO];
    
    [[QueryController currentQueryController] showWindow:self];
    
    // *****
    
    NSManagedObject		*studySelected;
    
    if (item)
    {
        if ([[item valueForKey: @"type"] isEqualToString:@"Study"])
            studySelected = item;
        else
            studySelected = [item valueForKey:@"study"];
        
        [[QueryController currentQueryController] queryPatientID: [studySelected valueForKey:@"patientID"]];
    }
}

- (void)queryDICOM: (id) sender
{
    
    if ([[[NSApplication sharedApplication] currentEvent] modifierFlags]  & NSEventModifierFlagShift)	// Query selected patient
        [self querySelectedStudy: self];
    else
    {
        
        if ([sender tag] == 0 && [QueryController currentQueryController] == nil)
            [[QueryController alloc] initAutoQuery: NO];
        else if ([sender tag] == 1 && [QueryController currentAutoQueryController] == nil)
            [[QueryController alloc] initAutoQuery: YES];
        
        if( [sender tag] == 0)
            [[QueryController currentQueryController] showWindow:self];
        
        if( [sender tag] == 1)
            [[QueryController currentAutoQueryController] showWindow:self];
    }
}

- (void)storeSCPComplete: (id)sender
{
    //release storescp when done
    [sender release];
}

- (IBAction)importRawData:(id)sender
{
    [[rdPatientForm cellWithTag:0] setStringValue: @"Raw Data"]; //Patient Name
    [[rdPatientForm cellWithTag:1] setStringValue: @"RD0001"];	//Patient ID
    [[rdPatientForm cellWithTag:2] setStringValue: @"Raw Data Secondary Capture"]; //Study Descripition
    
    [[rdPixelForm cellWithTag:0] setObjectValue:[NSNumber numberWithInt:512]];		//rows
    [[rdPixelForm cellWithTag:1] setObjectValue:[NSNumber numberWithInt:512]];		//columns
    [[rdPixelForm cellWithTag:2] setObjectValue:[NSNumber numberWithInt:1]];		//slices
    
    [[rdVoxelForm cellWithTag:0] setObjectValue:[NSNumber numberWithInt:1]];		//voxel width
    [[rdVoxelForm cellWithTag:1] setObjectValue:[NSNumber numberWithInt:1]];		//voxel height
    [[rdVoxelForm cellWithTag:2] setObjectValue:[NSNumber numberWithInt:1]];		//voxel depth
    
    [[rdOffsetForm cellWithTag:0] setObjectValue:[NSNumber numberWithInt:0]];		//offset
    
    NSOpenPanel *openPanel = [NSOpenPanel openPanel];
    [openPanel setAccessoryView:rdAccessory];
    [openPanel setPrompt:NSLocalizedString(@"Import", nil)];
    [openPanel setTitle:NSLocalizedString(@"Import Raw Data", nil)];
    
    [openPanel setMessage:NSLocalizedString(@"Choose file containing raw data:", nil)];
    
    if ([openPanel runModal] == NSModalResponseOK)
    {
        NSData *data = [NSData dataWithContentsOfFile:openPanel.URL.path];
        if (data)
        {
            NSString *patientName = [[rdPatientForm cellWithTag:0] stringValue];
            NSString *patientID = [[rdPatientForm cellWithTag:1] stringValue];
            NSString *studyDescription = [[rdPatientForm cellWithTag:2] stringValue];
            
            NSNumber *rows = [[rdPixelForm cellWithTag:0] objectValue];
            NSNumber *columns = [[rdPixelForm cellWithTag:1] objectValue];
            NSNumber *slices = [[rdPixelForm cellWithTag:2] objectValue];
            
            NSNumber *width = [[rdVoxelForm cellWithTag:0] objectValue];
            NSNumber *height = [[rdVoxelForm cellWithTag:1] objectValue];
            NSNumber *depth = [[rdVoxelForm cellWithTag:2] objectValue];
            
            NSNumber *offset = [[rdOffsetForm cellWithTag:0] objectValue];
            
            NSInteger pixelType = [(NSCell *)[rdPixelTypeMatrix selectedCell] tag];
            NSInteger rowCount = rows.integerValue, columnCount = columns.integerValue;
            NSInteger sliceCount = slices.integerValue, byteOffset = offset.integerValue;
            NSUInteger samples = pixelType == 0 ? 3 : 1;
            NSUInteger bytesPerSample = pixelType < 2 ? 1 : 2;

            BOOL valid = pixelType >= 0 && pixelType <= 5 &&
                rowCount > 0 && rowCount <= UINT16_MAX && columnCount > 0 && columnCount <= UINT16_MAX &&
                rowCount == rows.doubleValue && columnCount == columns.doubleValue &&
                sliceCount > 0 && sliceCount == slices.doubleValue &&
                byteOffset >= 0 && byteOffset == offset.doubleValue && (NSUInteger)byteOffset <= data.length &&
                isfinite(width.doubleValue) && width.doubleValue > 0 &&
                isfinite(height.doubleValue) && height.doubleValue > 0 &&
                isfinite(depth.doubleValue) && depth.doubleValue > 0;
            NSUInteger frameLength = valid ? (NSUInteger)rowCount * columnCount * samples * bytesPerSample : 0;
            if (!valid || frameLength > 0xfffffffeUL ||
                (NSUInteger)sliceCount > (data.length - byteOffset) / frameLength)
            {
                HorosPresentInformationalAlert(NSLocalizedString(@"Import Raw Data", nil),
                    NSLocalizedString(@"Check the dimensions, spacing and offset. The file must contain all requested slices.", nil),
                    NSLocalizedString(@"OK", nil), nil, nil);
                return;
            }

            NSString *studyUID = [DicomFile generatedDICOMUID];
            NSString *seriesUID = [DicomFile generatedDICOMUID];
            if (!studyUID || !seriesUID)
            {
                HorosPresentInformationalAlert(NSLocalizedString(@"Import Raw Data", nil),
                    NSLocalizedString(@"The DCMTK raw image writer is unavailable. Rebuild the bundled bridge.", nil),
                    NSLocalizedString(@"OK", nil), nil, nil);
                return;
            }
            NSInteger studyID = [[NSUserDefaults standardUserDefaults] integerForKey:@"SCStudyID"] + 1;
            [[NSUserDefaults standardUserDefaults] setInteger:studyID forKey:@"SCStudyID"];
            NSString *studyIdentifier = [NSString stringWithFormat:@"%ld", (long)studyID];
            DCMCalendarDate *now = [DCMCalendarDate date];
            NSString *date = now.dateString, *time = now.timeString;

            HorosModernDCMTKRawImage image = {0};
            image.rows = rowCount;
            image.columns = columnCount;
            image.samplesPerPixel = samples;
            image.bitsAllocated = bytesPerSample * 8;
            image.isSigned = pixelType == 3 || pixelType == 5;
            image.isBigEndian = pixelType == 4 || pixelType == 5;
            // The accessory's first spacing field is row height, then column width.
            image.rowSpacing = width.doubleValue;
            image.columnSpacing = height.doubleValue;
            image.sliceThickness = depth.doubleValue;
            image.patientName = patientName.UTF8String;
            image.patientID = patientID.UTF8String;
            image.studyDescription = studyDescription.UTF8String;
            image.studyInstanceUID = studyUID.UTF8String;
            image.seriesInstanceUID = seriesUID.UTF8String;
            image.studyID = studyIdentifier.UTF8String;
            image.date = date.UTF8String;
            image.time = time.UTF8String;
            image.length = frameLength;
            for (NSInteger index = 0; index < sliceCount; ++index)
            {
                @autoreleasepool
                {
                    image.pixels = (const unsigned char *)data.bytes + byteOffset + frameLength * index;
                    image.instanceNumber = index;
                    image.slicePosition = index * image.sliceThickness;
                    NSString *destination = [_database.incomingDirPath stringByAppendingPathComponent:
                        [NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"dcm"]];
                    NSError *error = nil;
                    if (![DicomFile writeRawSecondaryCapture:&image toFile:destination error:&error])
                    {
                        HorosPresentInformationalAlert(NSLocalizedString(@"Import Raw Data", nil),
                            NSLocalizedString(@"Import stopped after %ld of %ld slices.\n\n%@", nil),
                            NSLocalizedString(@"OK", nil), nil, nil, (long)index, (long)sliceCount, error.localizedDescription);
                        return;
                    }
                }
            }
        }
        else
            HorosPresentInformationalAlert(NSLocalizedString(@"Import Raw Data", nil),
                NSLocalizedString(@"The selected raw data file could not be read.", nil),
                NSLocalizedString(@"OK", nil), nil, nil);
    }
}

- (IBAction) viewXML:(id) sender
{
    XMLController * xmlController = [[XMLController alloc] initWithImage: [self firstObjectForDatabaseMatrixSelection]
                                                              windowName:[NSString stringWithFormat: NSLocalizedString( @"Meta-Data: %@", nil), [[self firstObjectForDatabaseMatrixSelection] valueForKey:@"completePath"]]];
    
    [xmlController showWindow:self];
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

#pragma mark -
#pragma mark RTSTRUCT

- (void)createROIsFromRTSTRUCT: (id)sender
{
    NSMutableArray *filesArray = [NSMutableArray array];
    NSMutableArray *filePaths = [self filesForDatabaseMatrixSelection: filesArray];
    
    for( int i = 0; i < [filesArray count]; i++)
    {
        NSString *modality = [[filesArray objectAtIndex: i] valueForKey: @"modality"];
        if( [modality isEqualToString: @"RTSTRUCT"])
        {
            DCMPix *pix = nil;
            @synchronized( previewPixThumbnails)
            {
                pix = [previewPix objectAtIndex: 0];  // Should only be one DCMPix associated w/ an RTSTRUCT
            }
            
            [pix createROIsFromRTSTRUCTFile:[filePaths objectAtIndex:i]];
        }
    }
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

#pragma mark-
#pragma mark Toolbar functions

// ============================================================
// NSToolbar Related Methods
// ============================================================

- (void)windowDidResignKey:(NSNotification *)notification
{
    DatabaseIsEdited = NO;
}

- (void)saveDatabaseWindowFramePreference
{
    if (self.window)
        [[NSUserDefaults standardUserDefaults] setObject:NSStringFromRect(self.window.frame) forKey:@"DBWindowFrame"];
}

- (void)windowDidMove:(NSNotification *)notification
{
    [self saveDatabaseWindowFramePreference];
}

- (void)windowDidResize:(NSNotification *)notification
{
    [self saveDatabaseWindowFramePreference];
}

- (void)windowDidEndLiveResize:(NSNotification *)notification
{
    [self saveDatabaseWindowFramePreference];
}

- (void)windowDidBecomeKey:(NSNotification *)notification
{
    [self flagsChanged:[NSApp currentEvent]];
    
    @synchronized (_albumNoOfStudiesCache)
    {
        if (_albumNoOfStudiesCache.count == 0)
            [self refreshAlbums];
    }
}

- (void) flagsChanged:(NSEvent *)event
{
    if( previousFlags == [event modifierFlags])
        return;
    
    for( NSToolbarItem *toolbarItem in [toolbar items])
    {
        if( [[toolbarItem itemIdentifier] isEqualToString: OpenKeyImagesAndROIsToolbarItemIdentifier])
        {
            if([event modifierFlags] & NSEventModifierFlagOption)
            {
                [toolbarItem setImage: [NSImage imageNamed: OpenKeyImagesToolbarItemIdentifier]];
                [toolbarItem setAction: @selector(viewerDICOMKeyImages:)];
                
                [toolbarItem setLabel: NSLocalizedString(@"Keys", nil)];
                [toolbarItem setPaletteLabel: NSLocalizedString(@"Keys", nil)];
                [toolbarItem setToolTip: NSLocalizedString(@"View all Key Images", nil)];
            }
            else if([event modifierFlags] & NSEventModifierFlagShift)
            {
                [toolbarItem setImage: [NSImage imageNamed: OpenROIsToolbarItemIdentifier]];
                [toolbarItem setAction: @selector(viewerDICOMROIsImages:)];
                
                [toolbarItem setLabel: NSLocalizedString(@"ROIs", nil)];
                [toolbarItem setPaletteLabel: NSLocalizedString(@"ROIs", nil)];
                [toolbarItem setToolTip: NSLocalizedString(@"View all ROIs Images", nil)];
            }
            else
            {
                [toolbarItem setImage: [NSImage imageNamed: OpenKeyImagesAndROIsToolbarItemIdentifier]];
                [toolbarItem setAction: @selector(viewerKeyImagesAndROIsImages:)];
                
                [toolbarItem setLabel: NSLocalizedString(@"ROIs & Keys", nil)];
                [toolbarItem setPaletteLabel: NSLocalizedString(@"ROIs & Keys", nil)];
                [toolbarItem setToolTip: NSLocalizedString(@"View all Key Images and ROIs", nil)];
            }
        }
        
        if( [[toolbarItem itemIdentifier] isEqualToString: ExportROIAndKeyImagesToolbarItemIdentifier])
        {
            if([event modifierFlags] & NSEventModifierFlagOption)
            {
                [toolbarItem setImage: [NSImage imageNamed: ExportROIAndKeyImagesToolbarItemIdentifier]];
                [toolbarItem setAction: @selector(exportROIAndKeyImagesAsDICOMSeries:)];
                
                [toolbarItem setLabel: NSLocalizedString(@"Export Keys", nil)];
                [toolbarItem setPaletteLabel: NSLocalizedString(@"Export Keys", nil)];
                [toolbarItem setToolTip: NSLocalizedString(@"Export Key images of selected study/series as a DICOM Series", nil)];
            }
            else if([event modifierFlags] & NSEventModifierFlagShift)
            {
                [toolbarItem setImage: [NSImage imageNamed: ExportROIAndKeyImagesToolbarItemIdentifier]];
                [toolbarItem setAction: @selector(exportROIAndKeyImagesAsDICOMSeries:)];
                
                [toolbarItem setLabel: NSLocalizedString(@"Export ROIs", nil)];
                [toolbarItem setPaletteLabel: NSLocalizedString(@"Export ROIs", nil)];
                [toolbarItem setToolTip: NSLocalizedString(@"Export ROI images of selected study/series as a DICOM Series", nil)];
            }
            else
            {
                [toolbarItem setImage: [NSImage imageNamed: ExportROIAndKeyImagesToolbarItemIdentifier]];
                [toolbarItem setAction: @selector(exportROIAndKeyImagesAsDICOMSeries:)];
                
                [toolbarItem setLabel: NSLocalizedString(@"Export ROIs & Keys", nil)];
                [toolbarItem setPaletteLabel: NSLocalizedString(@"Export ROIs & Keys", nil)];
                [toolbarItem setToolTip: NSLocalizedString(@"Export ROI and Key images of selected study/series as a DICOM Series", nil)];
            }
        }
    }
    
    [self outlineViewSelectionDidChange: nil];
    
    previousFlags = [event modifierFlags];
}

- (void) setupToolbar
{
    // Create a new toolbar instance, and attach it to our document window 
    toolbar = [[NSToolbar alloc] initWithIdentifier: DatabaseToolbarIdentifier];
    
    // Set up toolbar properties: Allow customization, give a default display mode.
    [toolbar setAllowsUserCustomization: YES];
    // We are the delegate
    [toolbar setDelegate: self];
    [toolbar setAutosavesConfiguration: YES];
    
    // Attach the toolbar to the document window 
    [self.window setToolbar: toolbar];
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"FrameToolbarIntroduced"])
    {
        NSArray *identifiers = [[toolbar items] valueForKey:@"itemIdentifier"];
        if (![identifiers containsObject:FrameToolbarItemIdentifier])
        {
            NSUInteger index = [identifiers indexOfObject:MetalToolbarItemIdentifier];
            [toolbar insertItemWithItemIdentifier:FrameToolbarItemIdentifier atIndex:index == NSNotFound ? 0 : index + 1];
        }
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"FrameToolbarIntroduced"];
    }
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"FaceOffToolbarIntroduced"])
    {
        NSArray *identifiers = [[toolbar items] valueForKey:@"itemIdentifier"];
        if (![identifiers containsObject:FaceOffToolbarItemIdentifier])
        {
            NSUInteger index = [identifiers indexOfObject:Metal3DToolbarItemIdentifier];
            [toolbar insertItemWithItemIdentifier:FaceOffToolbarItemIdentifier atIndex:index == NSNotFound ? 0 : index + 1];
        }
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"FaceOffToolbarIntroduced"];
    }
    [self.window setTitleVisibility: NSWindowTitleHidden];
    [self.window setShowsToolbarButton:NO];
    [[self.window toolbar] setVisible: YES];
    [self performSelector:@selector(removeForbiddenDatabaseToolbarItems) withObject:nil afterDelay:0.0];
    
    
#ifdef EXPORTTOOLBARITEM
    NSLog(@"************** WARNING EXPORTTOOLBARITEM ACTIVATED");
    for( id s in [self toolbarAllowedItemIdentifiers: toolbar])
    {
        @try
        {
            id item = [self toolbar: toolbar itemForItemIdentifier: s willBeInsertedIntoToolbar: YES];
            
            
            NSImage *im = [item image];
            
            if( im == nil)
            {
                @try
                {
                    if( [item respondsToSelector:@selector(setRecursiveEnabled:)])
                        [item setRecursiveEnabled: YES];
                    else if( [[item view] respondsToSelector:@selector(setRecursiveEnabled:)])
                        [[item view] setRecursiveEnabled: YES];
                    else if( item)
                        NSLog( @"%@", item);
                    
                    im = [[item view] screenshotByCreatingPDF];
                }
                @catch (NSException * e)
                {
                    N2LogExceptionWithStackTrace(e);
                }
            }
            
            if( im)
            {
                NSBitmapImageRep *bits = [[[NSBitmapImageRep alloc] initWithData:[im TIFFRepresentation]] autorelease];
                
                NSString *path = [NSString stringWithFormat: @"/tmp/sc/%@.png", [[[[item label] stringByReplacingOccurrencesOfString: @"&" withString:@"And"] stringByReplacingOccurrencesOfString: @" " withString:@""] stringByReplacingOccurrencesOfString: @"/" withString:@"-"]];
                [[bits representationUsingType:NSBitmapImageFileTypePNG properties:nil] writeToFile:path atomically:NO];
            }
        }
        @catch (NSException * e)
        {
            N2LogExceptionWithStackTrace(e);
        }
    }
#endif
}

- (NSToolbarItem *) toolbar: (NSToolbar *)toolbar itemForItemIdentifier: (NSString *) itemIdent willBeInsertedIntoToolbar:(BOOL) willBeInserted
{
    NSToolbarItem *toolbarItem = [[[NSToolbarItem alloc] initWithItemIdentifier: itemIdent] autorelease];
    
    if ([itemIdent isEqualToString: ImportToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Import",nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Import",nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Import a DICOM file or folder",@"Import a DICOM file or folder")];
        [toolbarItem setImage: [NSImage imageNamed: ImportToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(selectFilesAndFoldersToAdd:)];
    }
    else if ([itemIdent isEqualToString: QTSaveToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Movie Export", nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Movie Export", nil)];
        [toolbarItem setImage: [NSImage imageNamed: QTSaveToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(exportQuicktime:)];
    }
    else if ([itemIdent isEqualToString: FrameToolbarItemIdentifier])
    {
        [toolbarItem setLabel:@"Frame"];
        [toolbarItem setPaletteLabel:@"Frame"];
        [toolbarItem setToolTip:NSLocalizedString(@"Plan electrodes on the selected MRI or CT series", nil)];
        [toolbarItem setImage:[NSImage imageNamed:@"FrameViewer"]];
        [toolbarItem setTarget:self];
        [toolbarItem setAction:@selector(openFrameViewer:)];
    }
    else if ([itemIdent isEqualToString: Metal3DToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Volume", nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Volume", nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Volume", nil)];
        NSImage *metalImage = [NSImage imageNamed: MetalToolbarItemIdentifier];
        if (metalImage == nil)
        {
            NSString *metalPath = [[NSBundle mainBundle] pathForResource: @"MetalToolbar" ofType: @"png" inDirectory: @"Icons"];
            if (metalPath == nil)
                metalPath = [[NSBundle mainBundle] pathForResource: @"MetalToolbar" ofType: @"png"];
            if (metalPath)
                metalImage = [[[NSImage alloc] initWithContentsOfFile: metalPath] autorelease];
        }
        [toolbarItem setImage: metalImage];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(openMetal3DViewer:)];
    }
    else if ([itemIdent isEqualToString: FaceOffToolbarItemIdentifier])
    {
        [toolbarItem setLabel:@"FaceOff"];
        [toolbarItem setPaletteLabel:@"FaceOff"];
        [toolbarItem setToolTip:@"Inspect the extracted face surface and detected landmarks for one CT or MRI series"];
        NSImage *image = [NSImage imageWithSystemSymbolName:@"person.crop.square" accessibilityDescription:@"FaceOff"];
        [toolbarItem setImage:image ?: [NSImage imageNamed:MetalToolbarItemIdentifier]];
        [toolbarItem setTarget:self];
        [toolbarItem setAction:@selector(openFaceOff:)];
    }
    else if ([itemIdent isEqualToString: MetalToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Planar", nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Planar", nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Planar", nil)];
        NSImage *metalImage = [NSImage imageNamed: MetalToolbarItemIdentifier];
        if (metalImage == nil)
        {
            NSString *metalPath = [[NSBundle mainBundle] pathForResource: @"MetalToolbar" ofType: @"png" inDirectory: @"Icons"];
            if (metalPath == nil)
                metalPath = [[NSBundle mainBundle] pathForResource: @"MetalToolbar" ofType: @"png"];
            if (metalPath)
                metalImage = [[[NSImage alloc] initWithContentsOfFile: metalPath] autorelease];
        }
        [toolbarItem setImage: metalImage];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(openMetalViewer:)];
    }
    else if ([itemIdent isEqualToString: ExportToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Export",nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Export",nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Export selected study/series to a DICOM folder", nil)];
        [toolbarItem setImage: [NSImage imageNamed: ExportToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(exportDICOMFile:)];
    }
    else if ([itemIdent isEqualToString: ExportROIAndKeyImagesToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Export ROIs & Keys",nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Export ROIs & Keys",nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Export ROI and Key images of selected study/series as a DICOM Series", nil)];
        [toolbarItem setImage: [NSImage imageNamed: ExportROIAndKeyImagesToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(exportROIAndKeyImagesAsDICOMSeries:)];
    }
    else if ([itemIdent isEqualToString: AnonymizerToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Anonymize",nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Anonymize",nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Anonymize selected study/series to a DICOM folder", nil)];
        [toolbarItem setImage: [NSImage imageNamed: AnonymizerToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(anonymizeDICOM:)];
    } 
    else if ([itemIdent isEqualToString: QueryToolbarItemIdentifier])
    {
        
        [toolbarItem setLabel: NSLocalizedString(@"Query",nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Query",nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Query and retrieve a DICOM study from a DICOM node\rShift + click to query selected patient.",nil)];
        [toolbarItem setImage: [NSImage imageNamed: QueryToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(queryDICOM:)];
        [toolbarItem setTag: 0];
    }
    else if ([itemIdent isEqualToString: SendToolbarItemIdentifier])
    {
        
        [toolbarItem setLabel: NSLocalizedString(@"Send",nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Send",nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Send selected study/series to a DICOM node",@"Send selected study/series to a DICOM node")];
        [toolbarItem setImage: [NSImage imageNamed: SendToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(export2PACS:)];
    }
    else if ([itemIdent isEqualToString: TrashToolbarItemIdentifier])
    {
        
        [toolbarItem setLabel: NSLocalizedString(@"Delete",nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Delete",nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Delete selected images from the database",nil)];
        [toolbarItem setImage: [NSImage imageNamed: TrashToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(delItem:)];
    }
    else if ([itemIdent isEqualToString: OpenKeyImagesAndROIsToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"ROIs & Keys", nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"ROIs & Keys", nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"View all Key Images and ROIs", nil)];
        [toolbarItem setImage: [NSImage imageNamed: OpenKeyImagesAndROIsToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(viewerKeyImagesAndROIsImages:)];
    }
    else if ([itemIdent isEqualToString: XMLToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Meta-Data", nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Meta-Data", nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"View meta-data of this image", nil)];
        [toolbarItem setImage: [NSImage imageNamed: XMLToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(viewXML:)];
    } 
    else if ([itemIdent isEqualToString: BurnerToolbarItemIdentifier])
    {
        
        [toolbarItem setLabel: NSLocalizedString(@"Burn",nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Burn",nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Burn a DICOM-compatible CD or DVD",@"Burn a DICOM-compatible CD or DVD")];
        [toolbarItem setImage: [NSImage imageNamed: BurnerToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(burnDICOM:)];
    } 
    else if ([itemIdent isEqualToString: ToggleDrawerToolbarItemIdentifier])
    {
        
        [toolbarItem setLabel: NSLocalizedString(@"Albums & Sources",nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Albums & Sources",nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Toggle Albums & Sources drawer",nil)];
        [toolbarItem setImage: [NSImage imageNamed:  ToggleDrawerToolbarItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(drawerToggle:)];
    }
    else if ([itemIdent isEqualToString: SearchToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Search by All Fields", nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Search", nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Search", nil)];
        
        // Use a custom view, a text field, for the search item 
        HorosBrowserSetToolbarItemSizedView(toolbarItem, searchView);
    }
    else if ([itemIdent isEqualToString: TimeIntervalToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Time Interval", nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Time Interval", nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Time Interval", nil)];
        
        // Use a custom view, a text field, for the search item 
        HorosBrowserSetToolbarItemSizedView(toolbarItem, timeIntervalView);
    }
    else if ([itemIdent isEqualToString: ModalityFilterToolbarItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Modality", nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Modality", nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Modality", nil)];
        
        // Use a custom view, a text field, for the search item
        HorosBrowserSetToolbarItemSizedView(toolbarItem, modalityFilterView);
    }
    else if ([itemIdent isEqualToString: ResetSplitViewsItemIdentifier])
    {
        [toolbarItem setLabel: NSLocalizedString(@"Restore Views",nil)];
        [toolbarItem setPaletteLabel: NSLocalizedString(@"Restore Views",nil)];
        [toolbarItem setToolTip: NSLocalizedString(@"Restore Views To Original State",nil)];
        [toolbarItem setImage: [NSImage imageNamed: ResetSplitViewsItemIdentifier]];
        [toolbarItem setTarget: self];
        [toolbarItem setAction: @selector(restoreWindowState:)];
    }
    else
    {
        if( [itemIdent isEqualToString: @"Cloud Dashboard"] || [itemIdent isEqualToString: @"Cloud Report"] || [itemIdent isEqualToString: @"Cloud Sharing"] )
            return nil;
        toolbarItem = nil;
    }
    
    if (![toolbarItem view] && [toolbarItem image])
    {
        NSImage *toolbarImage = [[toolbarItem image] copy];
        [toolbarImage setSize:NSMakeSize(32, 32)];
        [toolbarItem setImage:[toolbarImage autorelease]];
    }
    
    return toolbarItem;
}


- (void)spaceEvenly:(NSSplitView *)splitView
{
    // get the subviews of the split view
    NSArray *subviews = [splitView subviews];
    unsigned int n = [subviews count];
    
    // compute the new height of each subview
    float divider = [splitView dividerThickness];
    float height = ([splitView bounds].size.height - (n - 1) * divider) / n;
    
    // adjust the frames of all subviews
    float y = 0;
    NSView *subview;
    NSEnumerator *e = [subviews objectEnumerator];
    while ((subview = [e nextObject]) != nil)
    {
        NSRect frame = [subview frame];
        frame.origin.y = rintf(y);
        frame.size.height = rintf(y + height) - frame.origin.y;
        [subview setFrame:frame];
        y += height + divider;
    }
    
    // have the AppKit redraw the dividers
    [splitView adjustSubviews];
}


- (void) restoreWindowState:(id) sender
{
    NSView* left = [[splitDrawer subviews] objectAtIndex:0];
    [left setHidden:NO];
    NSRect f = left.frame;
    f.size.width  = 192;
    [left setFrame:f];
    
    
    [splitDrawer setHidden:NO];
    [self spaceEvenly:splitDrawer];
    
    [splitAlbums setHidden:NO];
    [self spaceEvenly:splitAlbums];
    [splitViewHorz setHidden:NO];
    [self spaceEvenly:splitViewHorz];
    [splitComparative setHidden:NO];
    [self spaceEvenly:splitComparative];
    [splitViewHorz setHidden:NO];
    [self spaceEvenly:splitViewVert];
    
    [splitDrawer saveDefault: @"SplitDrawer"];
    [splitAlbums saveDefault: @"SplitAlbums"];
    [splitViewHorz saveDefault: @"SplitHorz2"];
    [splitComparative saveDefault: @"SplitComparative"];
    [splitViewVert saveDefault: @"SplitVert2"];
    
}

- (NSArray *)toolbarDefaultItemIdentifiers: (NSToolbar *)toolbar
{
    return [NSArray arrayWithObjects:
            //          ToggleDrawerToolbarItemIdentifier, // removed from default items because we have a dedicated button on the bottom left of this window
            ImportToolbarItemIdentifier,
            ExportToolbarItemIdentifier,
            Metal3DToolbarItemIdentifier,
            FaceOffToolbarItemIdentifier,
            FrameToolbarItemIdentifier,
            MetalToolbarItemIdentifier,
            QTSaveToolbarItemIdentifier,
            QueryToolbarItemIdentifier,
            SendToolbarItemIdentifier,
            AnonymizerToolbarItemIdentifier,
            BurnerToolbarItemIdentifier,
            XMLToolbarItemIdentifier,
            TrashToolbarItemIdentifier,
            NSToolbarFlexibleSpaceItemIdentifier,
            OpenKeyImagesAndROIsToolbarItemIdentifier,
            NSToolbarFlexibleSpaceItemIdentifier,
            TimeIntervalToolbarItemIdentifier,
            ModalityFilterToolbarItemIdentifier,
            SearchToolbarItemIdentifier,
            nil];
}

- (NSArray *)toolbarAllowedItemIdentifiers: (NSToolbar *)toolbar
{	
    NSMutableArray *array = [NSMutableArray arrayWithObjects:
                             SearchToolbarItemIdentifier,
                             TimeIntervalToolbarItemIdentifier,
                             ModalityFilterToolbarItemIdentifier,
                             NSToolbarFlexibleSpaceItemIdentifier,
                             NSToolbarSpaceItemIdentifier,
                             ImportToolbarItemIdentifier,
                             //			 CDRomToolbarItemIdentifier,
                             Metal3DToolbarItemIdentifier,
                             FaceOffToolbarItemIdentifier,
                             FrameToolbarItemIdentifier,
                             MetalToolbarItemIdentifier,
                             QTSaveToolbarItemIdentifier,
                             QueryToolbarItemIdentifier,
                             ExportToolbarItemIdentifier,
                             ExportROIAndKeyImagesToolbarItemIdentifier,
                             AnonymizerToolbarItemIdentifier,
                             SendToolbarItemIdentifier,
                             OpenKeyImagesAndROIsToolbarItemIdentifier,
                             BurnerToolbarItemIdentifier,
                             XMLToolbarItemIdentifier,
                             TrashToolbarItemIdentifier,
                             ToggleDrawerToolbarItemIdentifier,
                             ResetSplitViewsItemIdentifier,
                             nil];
    
    [array removeObject: @"Cloud Dashboard"];
    [array removeObject: @"Cloud Report"];
    [array removeObject: @"Cloud Sharing"];
    
    return array;
}

- (void)removeForbiddenDatabaseToolbarItems
{
    NSArray *forbiddenItems = [NSArray arrayWithObjects:@"Cloud Dashboard", @"Cloud Report", @"Cloud Sharing", @"Report.icns", nil];

    for( NSInteger i = [[toolbar items] count]-1; i >= 0; --i)
    {
        NSToolbarItem *item = [[toolbar items] objectAtIndex:i];
        if( [forbiddenItems containsObject:[item itemIdentifier]] || [forbiddenItems containsObject:[item label]] || [forbiddenItems containsObject:[item paletteLabel]])
            [toolbar removeItemAtIndex:i];
    }
}

- (void)toolbarWillAddItem:(NSNotification *) notif
{
    // Optional delegate method:  Before an new item is added to the toolbar, this notification is posted.
    // This is the best place to notice a new item is going into the toolbar.  For instance, if you need to 
    // cache a reference to the toolbar item or need to set up some initial state, this is the best place 
    // to do it.  The notification object is the toolbar to which the item is being added.  The item being 
    // added is found by referencing the @"item" key in the userInfo 
    
    NSToolbarItem *addedItem = [[notif userInfo] objectForKey: @"item"];
    
    if( [[addedItem itemIdentifier] isEqualToString:SearchToolbarItemIdentifier])
    {
        [toolbarSearchItem release];
        toolbarSearchItem = [addedItem retain];
    }

    if( [[addedItem itemIdentifier] isEqualToString:@"Report.icns"] || [[NSArray arrayWithObjects:@"Cloud Dashboard", @"Cloud Report", @"Cloud Sharing", nil] containsObject:[addedItem itemIdentifier]] || [[NSArray arrayWithObjects:@"Cloud Dashboard", @"Cloud Report", @"Cloud Sharing", nil] containsObject:[addedItem label]] || [[NSArray arrayWithObjects:@"Cloud Dashboard", @"Cloud Report", @"Cloud Sharing", nil] containsObject:[addedItem paletteLabel]])
        [self performSelector:@selector(removeForbiddenDatabaseToolbarItems) withObject:nil afterDelay:0.0];
}  

- (void)toolbarDidRemoveItem: (NSNotification *)notif
{
    // Optional delegate method:  After an item is removed from a toolbar, this notification is sent.   This allows 
    // the chance to tear down information related to the item that may have been cached.   The notification object
    // is the toolbar from which the item is being removed.  The item being added is found by referencing the @"item"
    // key in the userInfo 
    NSToolbarItem *removedItem = [[notif userInfo] objectForKey: @"item"];
    
    if( [[removedItem itemIdentifier] isEqualToString:SearchToolbarItemIdentifier])
    {
        [toolbarSearchItem release];
        toolbarSearchItem = nil;
    }
}

- (NSArray*) ROIsAndKeyImages: (id) sender sameSeries: (BOOL*) sameSeries
{
    NSMutableArray *selectedItems = [NSMutableArray array];
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        [self filesForDatabaseMatrixSelection: selectedItems];
    else
        [self filesForDatabaseOutlineSelection: selectedItems];
    
    if( [selectedItems isEqual: lastROIsAndKeyImagesSelectedFiles] && ROIsAndKeyImagesCache)
    {
        if( sameSeries)
            *sameSeries = ROIsAndKeyImagesCacheSameSeries;
        
        return ROIsAndKeyImagesCache;
    }
    
    NSMutableArray *roisImagesArray = [NSMutableArray array];
    
    if( [selectedItems count] > 0)
    {
        DicomStudy *study = nil;
        NSArray *roisArray = nil;
        
        for( DicomImage *image in selectedItems)
        {
            if( study != image.series.study)
            {
                study = image.series.study;
                roisArray = [[[study roiSRSeries] valueForKey: @"images"] allObjects];
            }
            
            @try
            {
                DicomImage *roiImage = [study roiForImage: image inArray: roisArray];
                
                if( roiImage && ( [roiImage valueForKey: @"scale"] == nil || [[roiImage valueForKey: @"scale"] intValue] > 0)) // @"scale" contains the number of ROI objects
                    [roisImagesArray addObject: image];
                else if( [[image valueForKey:@"isKeyImage"] boolValue] == YES)
                    [roisImagesArray addObject: image];
            }
            @catch (NSException * e) 
            {
                N2LogExceptionWithStackTrace(e);
            }
        }
        
        NSManagedObject *series = [[roisImagesArray lastObject] valueForKey: @"series"];
        
        ROIsAndKeyImagesCacheSameSeries = YES;
        if( sameSeries)
            *sameSeries = ROIsAndKeyImagesCacheSameSeries;
        
        for( DicomImage *image in roisImagesArray)
        {
            if( [image valueForKey: @"series"] != series)
            {
                ROIsAndKeyImagesCacheSameSeries = NO;
                if( sameSeries)
                    *sameSeries = ROIsAndKeyImagesCacheSameSeries;
                break;
            }
        }
    }
    
    [ROIsAndKeyImagesCache release];
    ROIsAndKeyImagesCache = [roisImagesArray retain];
    
    [lastROIsAndKeyImagesSelectedFiles release];
    lastROIsAndKeyImagesSelectedFiles = [selectedItems retain];
    
    return roisImagesArray;
}

- (NSArray*) ROIsAndKeyImages: (id) sender
{
    return [self ROIsAndKeyImages: sender sameSeries: nil];
}

- (IBAction)viewerKeyImagesAndROIsImages:(id)sender
{
    NSArray *images = [self ROIsAndKeyImages:sender];
    if( [images count])
        [self openMetalViewerForImages:images];
    else
        HorosPresentInformationalAlert(NSLocalizedString(@"ROIs Images", nil), NSLocalizedString(@"No images containing ROIs or Key Images are found in this selection.", nil), NSLocalizedString(@"OK", nil), nil, nil);
}

- (NSArray*) ROIImages: (id) sender sameSeries:(BOOL*) sameSeries
{
    NSMutableArray *selectedItems = [NSMutableArray array];
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        [self filesForDatabaseMatrixSelection: selectedItems];
    else
        [self filesForDatabaseOutlineSelection: selectedItems];
    
    if( [selectedItems isEqual: lastROIsImagesSelectedFiles] && ROIsImagesCache)
    {
        if( sameSeries)
            *sameSeries = ROIsImagesCacheSameSeries;
        
        return ROIsImagesCache;
    }
    
    NSMutableArray *roisImagesArray = [NSMutableArray array];
    
    if( [selectedItems count] > 0)
    {
        for( DicomImage *image in selectedItems)
        {
            NSString *str = [image.series.study roiPathForImage: image];
            
            @try {
                if (str && [[SRAnnotation unarchiveROIsFromCompatibilityData:[SRAnnotation roiFromDICOM:str]] count] > 0)
                    [roisImagesArray addObject: image];
            }
            @catch (NSException *exception) {
                N2LogException( exception);
            }
        }
        
        NSManagedObject *series = [[roisImagesArray lastObject] valueForKey: @"series"];
        
        ROIsImagesCacheSameSeries = YES;
        if( sameSeries)
            *sameSeries = ROIsImagesCacheSameSeries;
        for( DicomImage *image in roisImagesArray)
        {
            if( [image valueForKey: @"series"] != series)
            {
                ROIsImagesCacheSameSeries = NO;
                if( sameSeries)
                    *sameSeries = ROIsImagesCacheSameSeries;
                break;
            }
        }
    }
    
    [ROIsImagesCache release];
    ROIsImagesCache = [roisImagesArray retain];
    
    [lastROIsImagesSelectedFiles release];
    lastROIsImagesSelectedFiles = [selectedItems retain];
    
    return roisImagesArray;
}

- (NSArray*) ROIImages: (id) sender
{
    return [self ROIImages: sender sameSeries: nil];
}

- (NSArray*) KeyImages: (id) sender
{
    NSMutableArray *selectedItems = [NSMutableArray array];
    
    if( ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] == [oMatrix menu]) || [[self window] firstResponder] == oMatrix)
        [self filesForDatabaseMatrixSelection: selectedItems];
    else
        [self filesForDatabaseOutlineSelection: selectedItems];
    
    if( [selectedItems isEqual: lastKeyImagesSelectedFiles] && KeyImagesCache)
        return KeyImagesCache;
    
    NSMutableArray *keyImagesArray = [NSMutableArray array];
    
    for( NSManagedObject *image in selectedItems)
    {
        if( [[image valueForKey:@"isKeyImage"] boolValue] == YES)
            [keyImagesArray addObject: image];
    }
    
    [KeyImagesCache release];
    KeyImagesCache = [keyImagesArray retain];
    
    [lastKeyImagesSelectedFiles release];
    lastKeyImagesSelectedFiles = [selectedItems retain];
    
    return keyImagesArray;
}

- (BOOL)validateToolbarItem: (NSToolbarItem *)toolbarItem
{
#ifdef EXPORTTOOLBARITEM
    return YES;
#endif
    
    BOOL containsDistantStudy = NO;
    
    if( [[databaseOutline selectedRowIndexes] count] > 0)
    {
        NSUInteger idx = databaseOutline.selectedRowIndexes.firstIndex;
        
        while (idx != NSNotFound)
        {
            id object = [databaseOutline itemAtRow: idx];
            
            if( [object isDistant])
            {
                containsDistantStudy = YES;
                break;
            }
            
            idx = [databaseOutline.selectedRowIndexes indexGreaterThanIndex:idx];
        }
    }
    
    if ([self.database isReadOnly])
    {
        if ([toolbarItem.itemIdentifier isEqualToString:ImportToolbarItemIdentifier] || 
            [toolbarItem.itemIdentifier isEqualToString:AnonymizerToolbarItemIdentifier] || 
            [toolbarItem.itemIdentifier isEqualToString:TrashToolbarItemIdentifier] || 
            [toolbarItem.itemIdentifier isEqualToString:BurnerToolbarItemIdentifier] || 
            [toolbarItem.itemIdentifier isEqualToString:QueryToolbarItemIdentifier]
            )
            return NO;
    }
    
    if( containsDistantStudy)
    {
        if ([toolbarItem.itemIdentifier isEqualToString:AnonymizerToolbarItemIdentifier] ||
            [toolbarItem.itemIdentifier isEqualToString:TrashToolbarItemIdentifier] || 
            [toolbarItem.itemIdentifier isEqualToString:BurnerToolbarItemIdentifier]
            )
            return NO;
    }
    
    if( [[databaseOutline selectedRowIndexes] count] < 1 || containsDistantStudy) // No Database Selection
    {
        if( containsDistantStudy == YES && [toolbarItem action] == @selector(querySelectedStudy:))
            return YES;
        
        if(	[toolbarItem action] == @selector(rebuildThumbnails:) ||
           [toolbarItem action] == @selector(searchForCurrentPatient:) || 
           [toolbarItem action] == @selector(viewerDICOM:) || 
[toolbarItem action] == @selector(openMetalViewer:) || 
[toolbarItem action] == @selector(openMetal3DViewer:) ||
[toolbarItem action] == @selector(openFaceOff:) ||
[toolbarItem action] == @selector(openFrameViewer:) ||
           [toolbarItem action] == @selector(revealInFinder:) || 
           [toolbarItem action] == @selector(export2PACS:) || 
           [toolbarItem action] == @selector(exportQuicktime:) || 
           [toolbarItem action] == @selector(exportJPEG:) || 
           [toolbarItem action] == @selector(exportTIFF:) || 
           [toolbarItem action] == @selector(exportDICOMFile:) ||
           [toolbarItem action] == @selector(exportROIAndKeyImagesAsDICOMSeries:) ||
           [toolbarItem action] == @selector(compressSelectedFiles:) || 
           [toolbarItem action] == @selector(decompressSelectedFiles:) || 
           [toolbarItem action] == @selector(delItem:) || 
           [toolbarItem action] == @selector(querySelectedStudy:) || 
           [toolbarItem action] == @selector(burnDICOM:) || 
           [toolbarItem action] == @selector(viewXML:) || 
           [toolbarItem action] == @selector(anonymizeDICOM:) || 
           [toolbarItem action] == @selector(applyRoutingRule:)
           )
            return NO;
    }
    
    if (![_database isLocal])
    {
        if ([[toolbarItem itemIdentifier] isEqualToString: ImportToolbarItemIdentifier]) return NO;
        if ([[toolbarItem itemIdentifier] isEqualToString: TrashToolbarItemIdentifier]) return NO;
        if ([[toolbarItem itemIdentifier] isEqualToString: QueryToolbarItemIdentifier]) return NO;
    }
    
    if ([[toolbarItem itemIdentifier] isEqualToString: Metal3DToolbarItemIdentifier])
        return [self canOpenMetal3DForCurrentSelection];

    if ([[toolbarItem itemIdentifier] isEqualToString: FaceOffToolbarItemIdentifier])
        return [self canOpenMetal3DForCurrentSelection];

    if ([[toolbarItem itemIdentifier] isEqualToString: FrameToolbarItemIdentifier])
        return [self canOpenMetal3DForCurrentSelection];

    if ([[toolbarItem itemIdentifier] isEqualToString: OpenKeyImagesAndROIsToolbarItemIdentifier])
    {
        if( containsDistantStudy)
            return NO;
        
        return ROIsAndKeyImagesButtonAvailable;
    }
    
    if ([[toolbarItem itemIdentifier] isEqualToString: ExportROIAndKeyImagesToolbarItemIdentifier])
    {
        if( containsDistantStudy)
            return NO;
        
        return ROIsAndKeyImagesButtonAvailable;
    }
    
    return YES;
}

//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

#pragma mark-
#pragma mark Bonjour

-(NSString*)askPassword
{
    [password setStringValue:@""];
    
    HorosBeginSheet(bonjourPasswordWindow, self.window, nil, nil, nil);
    
    int result = [NSApp runModalForWindow:bonjourPasswordWindow];
    [bonjourPasswordWindow makeFirstResponder: nil];
    
    HorosEndSheet(bonjourPasswordWindow);
    [bonjourPasswordWindow orderOut: self];
    
    if( result == NSModalResponseStop)
    {
        return [password stringValue];
    }
    
    return nil;
}

- (NSString*)getLocalDCMPath: (NSManagedObject*)obj : (long)no
{
    if (![_database isLocal]) return [(RemoteDicomDatabase*)_database cacheDataForImage:(DicomImage*)obj maxFiles:no];
    else return [obj valueForKey:@"completePath"];
}

- (void)displayBonjourServices
{
    [_sourcesTableView reloadData];
}

- (void)openDatabasePath: (NSString*)path
{
    NSThread* thread = [NSThread currentThread];
    [thread setName:NSLocalizedString(@"Opening database...", nil)];
    ThreadModalForWindowController* tmc = [thread startModalForWindow:self.window];
    
    @try
    {
        DicomDatabase* db = [DicomDatabase databaseAtPath:path];
        if( db)
            [self setDatabase:db];
        else
            [NSException raise:NSGenericException format: @"DicomDatabase == nil"];
    }
    @catch (NSException* e)
    {
        N2LogExceptionWithStackTrace(e);
        HorosPresentAlert(NSLocalizedString(@"Horos Database", nil), NSLocalizedString( @"Horos cannot read/create this file/folder. Permissions error?", nil), nil, nil, nil);
        [self resetToLocalDatabase];
    }
    
    [tmc invalidate];
}


//ÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑÑ

- (void)setNetworkLogs
{
    isNetworkLogsActive = [[NSUserDefaults standardUserDefaults] boolForKey: @"NETWORKLOGS"];
}

- (BOOL)isNetworkLogsActive
{
    return isNetworkLogsActive;
}

- (IBAction)showLogWindow: (id)sender
{
    if(!logWindowController)
        logWindowController = [[LogWindowController alloc] init];
    [logWindowController showWindow:self];
}

- (void) resetLogWindowController
{
    [logWindowController close];
    [logWindowController release];
    logWindowController = nil;
}

- (NSString *) searchString
{
    return _searchString;
}

- (void)setSearchString: (NSString *)searchString
{
    if( searchType == 0 && [[NSUserDefaults standardUserDefaults] boolForKey: @"HIDEPATIENTNAME"])
        [searchField setTextColor: [NSColor controlBackgroundColor]];
    else
        [searchField setTextColor: [NSColor controlTextColor]];

    if( _searchString != searchString)
    {
        [_searchString release];
        _searchString = [searchString retain];
    }

    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyPendingSearchString:) object:nil];

    id firstResponder = [[self window] firstResponder];
    BOOL searchFieldIsBeingEdited = searchString != nil &&
        (firstResponder == searchField || firstResponder == [searchField currentEditor]);

    if( searchFieldIsBeingEdited && searchString.length > 1)
    {
        [self performSelector:@selector(applyPendingSearchString:)
                   withObject:nil
                   afterDelay:0.15
                      inModes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
    }
    else
        [self applyPendingSearchString:nil];
}

- (void)applyPendingSearchString:(id)sender
{
    self.distantSearchString = nil;
    self.distantSearchType = searchType;
    
    [self setFilterPredicate:[self createFilterPredicate] description:[self createFilterDescription]];
    [self outlineViewRefresh];
    [databaseOutline scrollRowToVisible: [databaseOutline selectedRow]];
    
    if( searchType != HorosSeriesDescriptionSearchType && searchType != HorosSurgerySearchType && (_searchString.length > 2 || (_searchString.length >= 2 && searchType == 5)))
    {
        @synchronized( self)
        {
            [distantSearchThread cancel];
            [distantSearchThread release];
            distantSearchThread = nil;
        }
        
        [NSThread detachNewThreadSelector: @selector(searchForSearchField:) toTarget:self withObject: [NSDictionary dictionaryWithObjectsAndKeys: [NSNumber numberWithInt: searchType], @"searchType", _searchString, @"searchString", [NSNumber numberWithInt: albumTable.selectedRow], @"selectedAlbumIndex", nil]];
    }
    else if( timeIntervalStart || timeIntervalEnd)
    {
        @synchronized( self)
        {
            [distantSearchThread cancel];
            [distantSearchThread release];
            distantSearchThread = nil;
        }
        
        if( albumTable.selectedRow == 0 && searchType != HorosSeriesDescriptionSearchType && searchType != HorosSurgerySearchType)
            [NSThread detachNewThreadSelector: @selector(searchForTimeIntervalFromTo:) toTarget:self withObject: [NSDictionary dictionaryWithObjectsAndKeys: timeIntervalStart, @"from", timeIntervalEnd, @"to", nil]];
    }
    else
    {
        @synchronized( self)
        {
            [distantSearchThread cancel];
            [distantSearchThread release];
            distantSearchThread = nil;
        }
    }

}

- (IBAction)searchForCurrentPatient: (id)sender
{
    if( [databaseOutline selectedRow] != -1)
    {
        id aFile = [databaseOutline itemAtRow:[databaseOutline selectedRow]];

        if( aFile)
        {
            id study = [self studyForDisplayOnlyThisPatientItem: aFile];
            NSPredicate *predicate = [self resolvedSamePatientStudiesPredicateForStudy: study];

            if( predicate == nil)
                return;

            NSString *patientName = [self patientNameForDisplayOnlyThisPatientItem: study];
            NSString *description = patientName.length ? [NSString stringWithFormat: NSLocalizedString(@" / Patient: %@", nil), patientName] : NSLocalizedString(@" / Patient", nil);

            [_searchString release];
            _searchString = nil;
            [searchField setStringValue: @""];

            self.distantSearchString = nil;
            self.distantSearchType = searchType;

            @synchronized( self)
            {
                [distantSearchThread cancel];
                [distantSearchThread release];
                distantSearchThread = nil;
            }

            [self setFilterPredicate: predicate description: description];
            [self outlineViewRefresh];
            [databaseOutline scrollRowToVisible: [databaseOutline selectedRow]];
        }
    }
}

- (id)studyForDisplayOnlyThisPatientItem: (id)item
{
    if( item == nil)
        return nil;

    @try {
        if( [[item valueForKey: @"type"] isEqualToString: @"Study"])
            return item;
    }
    @catch (NSException *exception) {
    }

    @try {
        id study = [item valueForKey: @"study"];
        if( study)
            return study;
    }
    @catch (NSException *exception) {
    }

    return item;
}

- (NSString*) patientNameForDisplayOnlyThisPatientItem: (id)item
{
    if( item == nil)
        return nil;

    NSString *patientName = nil;
    @try {
        if( [[item valueForKey: @"type"] isEqualToString: @"Study"])
            patientName = [item valueForKey: @"name"];
        else
            patientName = [item valueForKeyPath: @"study.name"];
    }
    @catch (NSException *exception) {
        patientName = nil;
    }

    if( patientName.length == 0)
    {
        @try {
            patientName = [item valueForKey: @"name"];
        }
        @catch (NSException *exception) {
            patientName = nil;
        }
    }

    return patientName;
}

- (void)setFilterPredicate: (NSPredicate *)predicate description: (NSString*)desc
{
    [_filterPredicate release];
    _filterPredicate = [predicate retain];
    
    [_filterPredicateDescription release];
    _filterPredicateDescription = [desc retain];
}

- (NSString *)createFilterDescription
{
    if (searchType == HorosSurgerySearchType)
        return [NSString stringWithFormat:NSLocalizedString(@" / Search: Surgeries = %@", nil), _searchString ?: @""];
    NSString *description = nil;
    
    if( [_searchString length] > 0)
    {
        switch(searchType) 
        {
            case 7:			// All fields 
                description = [[NSString alloc] initWithFormat: NSLocalizedString(@" / Search: All fields = %@", nil), _searchString];
                break;
                
            case 0:			// Patient Name
                description = [[NSString alloc] initWithFormat: NSLocalizedString(@" / Search: Patient's name = %@", nil), _searchString];
                break;
                
            case 1:			// Patient ID
                description = [[NSString alloc] initWithFormat:@" / Search: Patient's ID = %@", _searchString];
                break;
                
            case 2:			// Study/Series ID
                description = [[NSString alloc] initWithFormat:@" / Search: Study's ID = %@", _searchString];
                break;
                
            case 3:			// Comments
                description = [[NSString alloc] initWithFormat: NSLocalizedString(@" / Search: Comments = %@", nil), _searchString];
                break;
                
            case 4:			// Study or Series Description
                description = [[NSString alloc] initWithFormat: NSLocalizedString(@" / Search: Description = %@", nil), _searchString];
                break;

            case HorosSeriesDescriptionSearchType:
                description = [[NSString alloc] initWithFormat:NSLocalizedString(@" / Search: Series Name / Description = %@", nil), _searchString];
                break;
                
            case 5:			// Modality
                description = [[NSString alloc] initWithFormat: NSLocalizedString(@" / Search: Modality = %@", nil), _searchString];
                break;
                
            case 6:			// Accession Number 
                description = [[NSString alloc] initWithFormat: NSLocalizedString(@" / Search: Accession Number = %@", nil), _searchString];
                break;
                
            case 8:			// Comments
                description = [[NSString alloc] initWithFormat: NSLocalizedString(@" / Search: Comments 2 = %@", nil), _searchString];
                break;
                
            case 9:			// Comments
                description = [[NSString alloc] initWithFormat: NSLocalizedString(@" / Search: Comments 3 = %@", nil), _searchString];
                break;
                
            case 10:			// Comments
                description = [[NSString alloc] initWithFormat: NSLocalizedString(@" / Search: Comments 4 = %@", nil), _searchString];
                break;
                
            case 100:		
                // Advanced
                break;
        }
        
    }
    return [description autorelease];
}

- (NSPredicate*) patientsnamePredicate: (NSString*) s
{
    return [self patientsnamePredicate: s soundex: [[NSUserDefaults standardUserDefaults] boolForKey: @"useSoundexForName"]];
}

- (NSPredicate*) patientsnamePredicate: (NSString*) s soundex:(BOOL) soundex
{
    s = [s stringByReplacingOccurrencesOfString: @"^" withString: @" "];
    s = [s stringByReplacingOccurrencesOfString: @", " withString: @" "];
    s = [s stringByReplacingOccurrencesOfString: @"," withString: @" "];
    
    NSMutableArray *predicates = [NSMutableArray array];
    
    @try {
        BOOL firstComponent = YES;
        NSArray *nameComponents = [s componentsSeparatedByString: @" "];
        
        for( NSString *component in nameComponents)
        {
            NSPredicate *p = nil;
            
            while( [component hasPrefix: @"*"])
            {
                component = [component substringFromIndex: 1];
                firstComponent = NO;
            }
            
            while( [component hasSuffix: @"*"])
                component = [component substringToIndex: component.length-1];

            component = [component stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if( component.length == 0)
                continue;
            
            if( firstComponent == NO)
            {
                if( soundex && [component length] >= 2)
                    p = [NSPredicate predicateWithFormat: @"(soundex CONTAINS[cd] %@) OR (name CONTAINS[cd] %@)", [DicomStudy soundex: component], component];
                else
                    p = [NSPredicate predicateWithFormat: @"name CONTAINS[cd] %@", component];
            }
            else
            {
                if( soundex && [component length] >= 2)
                    p = [NSPredicate predicateWithFormat: @"(soundex BEGINSWITH[cd] %@) OR (name BEGINSWITH[cd] %@)", [DicomStudy soundex: component], component];
                else
                    p = [NSPredicate predicateWithFormat: @"name BEGINSWITH[cd] %@", component];
            }
            
            if( p)
                [predicates addObject: p];
            
            firstComponent = NO;
        }
    }
    @catch (NSException *exception) {
        N2LogException( exception);
    }
    
    return [NSCompoundPredicate andPredicateWithSubpredicates: predicates];
}

- (NSPredicate*) patientNameSearchPredicate: (NSString*) s
{
    s = [s stringByReplacingOccurrencesOfString: @"^" withString: @" "];
    s = [s stringByReplacingOccurrencesOfString: @", " withString: @" "];
    s = [s stringByReplacingOccurrencesOfString: @"," withString: @" "];

    BOOL soundex = [[NSUserDefaults standardUserDefaults] boolForKey: @"useSoundexForName"];
    NSMutableArray *predicates = [NSMutableArray array];
    NSMutableArray *namePrefixComponents = [NSMutableArray array];

    @try {
        BOOL firstComponent = YES;
        NSArray *nameComponents = [s componentsSeparatedByString: @" "];

        for( NSString *rawComponent in nameComponents)
        {
            NSString *component = [rawComponent stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            NSPredicate *p = nil;
            BOOL leadingWildcard = NO;

            while( [component hasPrefix: @"*"])
            {
                leadingWildcard = YES;
                component = [component substringFromIndex: 1];
                firstComponent = NO;
            }

            while( [component hasSuffix: @"*"])
                component = [component substringToIndex: component.length-1];

            component = [component stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if( component.length == 0)
                continue;

            if( firstComponent && leadingWildcard == NO)
            {
                if( soundex && [component length] >= 2)
                    p = [NSPredicate predicateWithFormat: @"(soundex BEGINSWITH[cd] %@) OR (name BEGINSWITH[cd] %@)", [DicomStudy soundex: component], component];
                else
                    p = [NSPredicate predicateWithFormat: @"name BEGINSWITH[cd] %@", component];

                [namePrefixComponents addObject: component];
            }
            else if( leadingWildcard || namePrefixComponents.count == 0)
            {
                if( soundex && [component length] >= 2)
                    p = [NSPredicate predicateWithFormat: @"(soundex CONTAINS[cd] %@) OR (name CONTAINS[cd] %@)", [DicomStudy soundex: component], component];
                else
                    p = [NSPredicate predicateWithFormat: @"name CONTAINS[cd] %@", component];
            }
            else
            {
                [namePrefixComponents addObject: component];

                NSString *spacePrefix = [namePrefixComponents componentsJoinedByString: @" "];
                NSString *caretPrefix = [namePrefixComponents componentsJoinedByString: @"^"];
                NSString *commaPrefix = nil;
                NSString *tightCommaPrefix = nil;

                if( namePrefixComponents.count > 1)
                {
                    NSArray *givenNameComponents = [namePrefixComponents subarrayWithRange: NSMakeRange( 1, namePrefixComponents.count-1)];
                    commaPrefix = [NSString stringWithFormat: @"%@, %@", [namePrefixComponents objectAtIndex: 0], [givenNameComponents componentsJoinedByString: @" "]];
                    tightCommaPrefix = [NSString stringWithFormat: @"%@,%@", [namePrefixComponents objectAtIndex: 0], [givenNameComponents componentsJoinedByString: @" "]];
                }
                else
                {
                    commaPrefix = spacePrefix;
                    tightCommaPrefix = spacePrefix;
                }

                p = [NSPredicate predicateWithFormat: @"(name BEGINSWITH[cd] %@) OR (name BEGINSWITH[cd] %@) OR (name BEGINSWITH[cd] %@) OR (name BEGINSWITH[cd] %@)", spacePrefix, caretPrefix, commaPrefix, tightCommaPrefix];
            }

            if( p)
                [predicates addObject: p];

            firstComponent = NO;
        }
    }
    @catch (NSException *exception) {
        N2LogException( exception);
    }

    return [NSCompoundPredicate andPredicateWithSubpredicates: predicates];
}

- (NSString*) samePatientMatchingStringValueForKey:(NSString*) key item:(id)item
{
    id value = nil;

    @try {
        value = [item valueForKey: key];
    }
    @catch (NSException *exception) {
        value = nil;
    }

    if( value == nil || value == [NSNull null])
        return nil;

    if( [value isKindOfClass: [NSString class]] == NO)
        value = [value description];

    return [value stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (NSDate*) samePatientMatchingDateValueForKey:(NSString*) key item:(id)item
{
    id value = nil;

    @try {
        value = [item valueForKey: key];
    }
    @catch (NSException *exception) {
        value = nil;
    }

    if( [value isKindOfClass: [NSDate class]])
        return value;

    return nil;
}

- (NSPredicate *)directSamePatientStudiesPredicateForStudy:(id)study
{
    if( study == nil)
        return nil;

    study = [self studyForDisplayOnlyThisPatientItem: study];
    if( study == nil)
        return nil;

    NSMutableArray *samePatientPredicates = [NSMutableArray array];

    NSString *patientUID = [self samePatientMatchingStringValueForKey: @"patientUID" item: study];
    if( patientUID.length > 1)
        [samePatientPredicates addObject: [NSPredicate predicateWithFormat: @"(patientUID BEGINSWITH[cd] %@)", patientUID]];

    NSString *patientName = [self patientNameForDisplayOnlyThisPatientItem: study];
    NSPredicate *patientNamePredicate = nil;
    if( patientName.length)
        patientNamePredicate = [self patientsnamePredicate: patientName];

    NSMutableArray *identityPredicates = [NSMutableArray array];

    NSString *patientID = [self samePatientMatchingStringValueForKey: @"patientID" item: study];
    NSPredicate *patientIDPredicate = nil;
    if( patientID.length)
    {
        patientIDPredicate = [NSPredicate predicateWithFormat: @"patientID == %@", patientID];
        [identityPredicates addObject: patientIDPredicate];
    }

    NSDate *dateOfBirth = [self samePatientMatchingDateValueForKey: @"dateOfBirth" item: study];
    NSPredicate *dateOfBirthPredicate = nil;
    if( dateOfBirth)
    {
        NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        calendar.timeZone = [NSTimeZone localTimeZone];
        NSDate *birthDateStart = [calendar startOfDayForDate:dateOfBirth];
        NSDate *birthDateEnd = [calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:birthDateStart options:0];
        dateOfBirthPredicate = [NSPredicate predicateWithFormat: @"(dateOfBirth >= %@) AND (dateOfBirth < %@)", birthDateStart, birthDateEnd];
        [identityPredicates addObject: dateOfBirthPredicate];
    }

    // An exact Patient ID and birth date pair is stronger than a minor name variation.
    if( patientIDPredicate && dateOfBirthPredicate)
        [samePatientPredicates addObject: [NSCompoundPredicate andPredicateWithSubpredicates: [NSArray arrayWithObjects: patientIDPredicate, dateOfBirthPredicate, nil]]];

    if( patientNamePredicate && identityPredicates.count)
    {
        NSPredicate *identityPredicate = [NSCompoundPredicate orPredicateWithSubpredicates: identityPredicates];
        [samePatientPredicates addObject: [NSCompoundPredicate andPredicateWithSubpredicates: [NSArray arrayWithObjects: patientNamePredicate, identityPredicate, nil]]];
    }
    else if( patientNamePredicate && samePatientPredicates.count == 0)
        [samePatientPredicates addObject: patientNamePredicate];
    else if( identityPredicates.count && samePatientPredicates.count == 0)
        [samePatientPredicates addObject: [NSCompoundPredicate orPredicateWithSubpredicates: identityPredicates]];

    if( samePatientPredicates.count == 0)
        return nil;

    if( samePatientPredicates.count == 1)
        return [samePatientPredicates objectAtIndex: 0];

    return [NSCompoundPredicate orPredicateWithSubpredicates: samePatientPredicates];
}

- (NSArray *)samePatientStudyGroupForStudy:(id)study database:(DicomDatabase *)database
{
    if( study == nil || database == nil)
        return [NSArray array];

    study = [self studyForDisplayOnlyThisPatientItem:study];
    if( [study isKindOfClass:[NSManagedObject class]] == NO)
        return [NSArray arrayWithObject:study];

    static const NSUInteger samePatientPredicateBatchSize = 64;

    NSMutableOrderedSet *patientStudies = [NSMutableOrderedSet orderedSetWithObject:study];
    NSMutableSet *processedPredicates = [NSMutableSet set];
    NSArray *pendingStudies = [NSArray arrayWithObject:study];

    while( pendingStudies.count)
    {
        NSMutableArray *pendingPredicates = [NSMutableArray array];
        for( id patientStudy in pendingStudies)
        {
            NSPredicate *predicate = [self directSamePatientStudiesPredicateForStudy:patientStudy];
            if( predicate == nil)
                continue;

            NSString *predicateKey = predicate.predicateFormat;
            if( [processedPredicates containsObject:predicateKey])
                continue;
            [processedPredicates addObject:predicateKey];
            [pendingPredicates addObject:predicate];
        }

        if( pendingPredicates.count == 0)
            break;

        NSMutableOrderedSet *nextStudies = [NSMutableOrderedSet orderedSet];
        for( NSUInteger predicateIndex = 0; predicateIndex < pendingPredicates.count; predicateIndex += samePatientPredicateBatchSize)
        {
            NSRange batchRange = NSMakeRange(predicateIndex, MIN(samePatientPredicateBatchSize, pendingPredicates.count - predicateIndex));
            NSArray *predicateBatch = [pendingPredicates subarrayWithRange:batchRange];
            NSPredicate *batchPredicate = predicateBatch.count == 1 ? [predicateBatch objectAtIndex:0] : [NSCompoundPredicate orPredicateWithSubpredicates:predicateBatch];

            NSPredicate *visibleStudyPredicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[
                batchPredicate,
                [self nonSurgicalProcedureStudiesPredicate]
            ]];
            NSArray *directMatches = [database objectsForEntity:database.studyEntity predicate:visibleStudyPredicate];
            for( id directMatch in directMatches)
            {
                if( directMatch && [patientStudies containsObject:directMatch] == NO)
                {
                    [patientStudies addObject:directMatch];
                    [nextStudies addObject:directMatch];
                }
            }
        }

        pendingStudies = nextStudies.array;
    }

    return [patientStudies array];
}

- (NSPredicate *)samePatientStudiesPredicateForStudy:(id)study
{
    return [self directSamePatientStudiesPredicateForStudy:study];
}

- (void)invalidateSamePatientStudyGroupCache
{
    [_surgerySearchEvents release];
    _surgerySearchEvents = nil;
    [_samePatientStudyGroupCache release];
    _samePatientStudyGroupCache = nil;
    _samePatientStudyGroupDatabaseModification = 0;
}

- (void)primeSamePatientStudyGroupCacheForStudies:(NSArray *)studies
{
    if( studies.count < 2 || [NSThread isMainThread] == NO || self.database == nil)
        return;

    NSManagedObjectContext *context = self.database.managedObjectContext;
    NSTimeInterval databaseModification = self.database.timeOfLastModification;
    if( _samePatientStudyGroupCache && _samePatientStudyGroupDatabaseModification != databaseModification)
        [self invalidateSamePatientStudyGroupCache];

    if( _samePatientStudyGroupCache == nil)
    {
        _samePatientStudyGroupCache = [[NSCache alloc] init];
        [_samePatientStudyGroupCache setName:@"Horos same-patient study groups"];
        [_samePatientStudyGroupCache setCountLimit:4096];
    }
    _samePatientStudyGroupDatabaseModification = databaseModification;

    NSMutableOrderedSet *seedStudies = [NSMutableOrderedSet orderedSet];
    for( id item in studies)
    {
        id study = [self studyForDisplayOnlyThisPatientItem:item];
        if( [study isKindOfClass:[NSManagedObject class]] == NO ||
            ((NSManagedObject *)study).managedObjectContext != context ||
            [self isSurgicalProcedureStudy:study])
            continue;

        if( [_samePatientStudyGroupCache objectForKey:((NSManagedObject *)study).objectID] == nil)
            [seedStudies addObject:study];
    }

    if( seedStudies.count < 2)
        return;

    static const NSUInteger samePatientPredicateBatchSize = 64;
    NSMutableOrderedSet *candidateStudies = [NSMutableOrderedSet orderedSetWithOrderedSet:seedStudies];
    NSMutableSet *processedPredicateFormats = [NSMutableSet set];
    NSArray *pendingStudies = seedStudies.array;

    // Resolve the union of every requested patient group in a few batched
    // store queries. Further rounds preserve the existing transitive matching.
    while( pendingStudies.count)
    {
        NSMutableArray *pendingPredicates = [NSMutableArray array];
        for( id study in pendingStudies)
        {
            NSPredicate *predicate = [self directSamePatientStudiesPredicateForStudy:study];
            NSString *predicateFormat = predicate.predicateFormat;
            if( predicate && [processedPredicateFormats containsObject:predicateFormat] == NO)
            {
                [processedPredicateFormats addObject:predicateFormat];
                [pendingPredicates addObject:predicate];
            }
        }

        if( pendingPredicates.count == 0)
            break;

        NSMutableOrderedSet *nextStudies = [NSMutableOrderedSet orderedSet];
        for( NSUInteger predicateIndex = 0; predicateIndex < pendingPredicates.count; predicateIndex += samePatientPredicateBatchSize)
        {
            NSRange batchRange = NSMakeRange(predicateIndex, MIN(samePatientPredicateBatchSize, pendingPredicates.count - predicateIndex));
            NSArray *predicateBatch = [pendingPredicates subarrayWithRange:batchRange];
            NSPredicate *batchPredicate = predicateBatch.count == 1
                ? [predicateBatch objectAtIndex:0]
                : [NSCompoundPredicate orPredicateWithSubpredicates:predicateBatch];
            NSPredicate *visibleStudyPredicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[
                batchPredicate,
                [self nonSurgicalProcedureStudiesPredicate]
            ]];

            for( id match in [self.database objectsForEntity:self.database.studyEntity predicate:visibleStudyPredicate])
            {
                if( match && [candidateStudies containsObject:match] == NO)
                {
                    [candidateStudies addObject:match];
                    [nextStudies addObject:match];
                }
            }
        }
        pendingStudies = nextStudies.array;
    }

    NSArray *candidates = candidateStudies.array;
    for( NSManagedObject *seedStudy in seedStudies)
    {
        if( [_samePatientStudyGroupCache objectForKey:seedStudy.objectID])
            continue;

        NSMutableOrderedSet *patientStudies = [NSMutableOrderedSet orderedSetWithObject:seedStudy];
        NSMutableArray *pendingGroupStudies = [NSMutableArray arrayWithObject:seedStudy];
        NSMutableSet *groupPredicateFormats = [NSMutableSet set];

        while( pendingGroupStudies.count)
        {
            id patientStudy = [[[pendingGroupStudies objectAtIndex:0] retain] autorelease];
            [pendingGroupStudies removeObjectAtIndex:0];

            NSPredicate *patientPredicate = [self directSamePatientStudiesPredicateForStudy:patientStudy];
            NSString *predicateFormat = patientPredicate.predicateFormat;
            if( patientPredicate == nil || [groupPredicateFormats containsObject:predicateFormat])
                continue;
            [groupPredicateFormats addObject:predicateFormat];

            for( id candidate in candidates)
            {
                if( [patientStudies containsObject:candidate] == NO && [patientPredicate evaluateWithObject:candidate])
                {
                    [patientStudies addObject:candidate];
                    [pendingGroupStudies addObject:candidate];
                }
            }
        }

        NSArray *patientGroup = patientStudies.array;
        for( NSManagedObject *patientStudy in patientGroup)
            [_samePatientStudyGroupCache setObject:patientGroup forKey:patientStudy.objectID];
    }
}

- (NSArray *)resolvedSamePatientStudyGroupForStudy:(id)study
{
    study = [self studyForDisplayOnlyThisPatientItem:study];
    if( study == nil)
        return [NSArray array];
    if( [study isKindOfClass:[NSManagedObject class]] == NO)
        return [NSArray arrayWithObject:study];

    NSManagedObject *managedStudy = study;
    NSManagedObjectContext *context = managedStudy.managedObjectContext;
    DicomDatabase *database = context ? [DicomDatabase databaseForContext:context] : nil;
    if( database == nil)
        return [NSArray arrayWithObject:study];

    NSManagedObjectID *referenceID = managedStudy.objectID;
    NSTimeInterval databaseModification = database.timeOfLastModification;
    BOOL mayUseCache = [NSThread isMainThread] && context == self.database.managedObjectContext;

    if( mayUseCache && _samePatientStudyGroupCache && _samePatientStudyGroupDatabaseModification != databaseModification)
        [self invalidateSamePatientStudyGroupCache];

    if( mayUseCache)
    {
        NSArray *cachedPatientStudies = [_samePatientStudyGroupCache objectForKey:referenceID];
        if( cachedPatientStudies)
            return cachedPatientStudies;
    }

    NSArray *patientStudies = [self samePatientStudyGroupForStudy:study database:database];
    if( mayUseCache)
    {
        if( _samePatientStudyGroupCache == nil)
        {
            _samePatientStudyGroupCache = [[NSCache alloc] init];
            [_samePatientStudyGroupCache setName:@"Horos same-patient study groups"];
            [_samePatientStudyGroupCache setCountLimit:4096];
        }
        _samePatientStudyGroupDatabaseModification = databaseModification;

        for( id patientStudy in patientStudies)
        {
            if( [patientStudy isKindOfClass:[NSManagedObject class]])
            {
                NSManagedObject *managedPatientStudy = (NSManagedObject *)patientStudy;
                [_samePatientStudyGroupCache setObject:patientStudies forKey:managedPatientStudy.objectID];
            }
        }
    }

    return patientStudies;
}

- (NSPredicate *)resolvedSamePatientStudiesPredicateForStudy:(id)study
{
    NSArray *patientStudies = [self resolvedSamePatientStudyGroupForStudy:study];
    NSMutableOrderedSet *predicates = [NSMutableOrderedSet orderedSetWithCapacity:patientStudies.count];

    for( id patientStudy in patientStudies)
    {
        NSPredicate *predicate = [self directSamePatientStudiesPredicateForStudy:patientStudy];
        if( predicate)
            [predicates addObject:predicate];
    }

    if( predicates.count == 0)
        return nil;
    if( predicates.count == 1)
        return [predicates objectAtIndex:0];

    return [NSCompoundPredicate orPredicateWithSubpredicates:predicates.array];
}

- (BOOL)study:(id)study matchesSamePatientAsStudy:(id)referenceStudy
{
    study = [self studyForDisplayOnlyThisPatientItem:study];
    referenceStudy = [self studyForDisplayOnlyThisPatientItem:referenceStudy];
    if( study == nil || referenceStudy == nil)
        return NO;

    NSArray *patientStudies = [self resolvedSamePatientStudyGroupForStudy:referenceStudy];
    if( [study isKindOfClass:[NSManagedObject class]])
    {
        NSManagedObjectID *studyID = ((NSManagedObject *)study).objectID;
        for( id patientStudy in patientStudies)
        {
            if( [patientStudy isKindOfClass:[NSManagedObject class]] &&
                [((NSManagedObject *)patientStudy).objectID isEqual:studyID])
                return YES;
        }
        return NO;
    }

    for( id patientStudy in patientStudies)
    {
        NSPredicate *predicate = [self directSamePatientStudiesPredicateForStudy:patientStudy];
        if( predicate && [predicate evaluateWithObject:study])
            return YES;
    }
    return NO;
}

- (BOOL)isSurgicalProcedureItem:(id)item
{
    return [item isKindOfClass:[SurgicalProcedureEvent class]];
}

- (BOOL)isSurgicalProcedureStudy:(id)item
{
    if( [item isKindOfClass:[DicomStudy class]] == NO)
        return NO;

    NSString *modality = [self samePatientMatchingStringValueForKey:@"modality" item:item];
    if (!modality.length || [modality caseInsensitiveCompare:@"SR"] != NSOrderedSame)
        return NO;
    NSString *studyDescription = [self samePatientMatchingStringValueForKey:@"studyName" item:item];
    return studyDescription.length &&
        [studyDescription caseInsensitiveCompare:[StructuredReportSupport surgicalProcedureStudyDescription]] == NSOrderedSame;
}

- (NSArray *)arrayByRemovingSurgicalProcedureStudies:(NSArray *)items
{
    if( items.count == 0)
        return items ?: [NSArray array];

    NSMutableArray *visibleItems = [NSMutableArray arrayWithCapacity:items.count];
    for( id item in items)
        if( [self isSurgicalProcedureStudy:item] == NO)
            [visibleItems addObject:item];
    return visibleItems;
}

- (NSArray *)arrayByPresentingSurgicalProcedureStudies:(NSArray *)items
                                       sortDescriptors:(NSArray *)sortDescriptors
                                        presentEvents:(BOOL)presentEvents
{
    if (searchType == HorosSurgerySearchType)
    {
        NSTimeInterval modification = self.database.timeOfLastModification;
        if (_surgerySearchEvents == nil || modification != _surgerySearchDatabaseModification)
        {
            [_surgerySearchEvents release];
            _surgerySearchEvents = [[NSMutableDictionary alloc] init];
            _surgerySearchDatabaseModification = modification;
        }
        NSMutableArray *events = [NSMutableArray array];
        for (id study in items)
        {
            if (![self isSurgicalProcedureStudy:study])
                continue;
            NSString *key = [study XID];
            NSArray *studyEvents = [_surgerySearchEvents objectForKey:key];
            if (studyEvents == nil)
            {
                studyEvents = [SurgicalProcedureTimelineStore eventsForSurgicalProcedureStudies:@[study]];
                [_surgerySearchEvents setObject:studyEvents forKey:key];
            }
            [events addObjectsFromArray:studyEvents];
        }
        return [[SurgicalProcedureTimelineStore events:events matchingWords:_searchString ?: @""]
            sortedArrayUsingDescriptors:sortDescriptors];
    }
    if( items.count == 0)
        return items ?: [NSArray array];

    NSMutableArray *regularStudies = [NSMutableArray arrayWithCapacity:items.count];
    NSMutableArray *procedureStudies = [NSMutableArray array];
    for( id item in items)
    {
        if( [self isSurgicalProcedureStudy:item])
            [procedureStudies addObject:item];
        else
            [regularStudies addObject:item];
    }

    // Procedure rows are useful in a single-patient timeline, but would add
    // thousands of entries to the unfiltered database view.
    if( presentEvents == NO || items.count > 500)
        return regularStudies;

    if( regularStudies.count == 0)
    {
        NSArray *procedureEvents = [SurgicalProcedureTimelineStore eventsForSurgicalProcedureStudies:procedureStudies];
        return [procedureEvents sortedArrayUsingDescriptors:sortDescriptors];
    }

    // A patient search, album, modality filter, or date filter may omit the
    // backing SR study. Resolve each patient group represented by this small
    // result set and use the same patient-linked lookup as the Metal Planar
    // scout. Historical patient IDs can create more than one group, so merge
    // and deduplicate their procedure events rather than rejecting them all.
    NSMutableArray *procedureEvents = [NSMutableArray array];
    NSMutableSet *processedStudyIDs = [NSMutableSet set];
    NSMutableSet *procedureEventIDs = [NSMutableSet set];
    for( id referenceStudy in regularStudies)
    {
        if( [referenceStudy isDistant] || [[referenceStudy valueForKey:@"type"] isEqualToString:@"Study"] == NO)
            return regularStudies;

        NSManagedObjectID *referenceID = [referenceStudy isKindOfClass:[NSManagedObject class]]
            ? [(NSManagedObject *)referenceStudy objectID] : nil;
        if( referenceID && [processedStudyIDs containsObject:referenceID])
            continue;

        NSArray *patientStudies = [self resolvedSamePatientStudyGroupForStudy:referenceStudy];
        for( id patientStudy in patientStudies)
            if( [patientStudy isKindOfClass:[NSManagedObject class]])
                [processedStudyIDs addObject:[(NSManagedObject *)patientStudy objectID]];

        for( SurgicalProcedureEvent *event in [self surgicalProcedureEventsForStudy:referenceStudy])
        {
            if( event.identifier.length && [procedureEventIDs containsObject:event.identifier] == NO)
            {
                [procedureEventIDs addObject:event.identifier];
                [procedureEvents addObject:event];
            }
        }
    }
    if( procedureEvents.count == 0)
        return regularStudies;

    return [[regularStudies arrayByAddingObjectsFromArray:procedureEvents] sortedArrayUsingDescriptors:sortDescriptors];
}

- (NSPredicate *)nonSurgicalProcedureStudiesPredicate
{
    return [NSPredicate predicateWithFormat:@"NOT (modality ==[cd] %@ AND studyName ==[cd] %@)",
        @"SR",
        [StructuredReportSupport surgicalProcedureStudyDescription]];
}

- (NSDictionary *)surgicalProcedureImportDatabasePaths
{
    if( _database.isLocal == NO || _database.isReadOnly || _database.sqlFilePath.length == 0 || _database.baseDirPath.length == 0)
        return nil;

    return [NSDictionary dictionaryWithObjectsAndKeys:
        _database.sqlFilePath, @"databasePath",
        _database.baseDirPath, @"basePath", nil];
}

- (NSArray *)surgicalProcedureEventsForStudy:(id)study
{
    if( study == nil || _database.isLocal == NO || _database.baseDirPath.length == 0)
        return [NSArray array];

    NSArray *patientStudies = [self resolvedSamePatientStudyGroupForStudy:study];
    NSMutableArray *patientPredicates = [NSMutableArray arrayWithCapacity:patientStudies.count];
    NSMutableSet *patientPredicateFormats = [NSMutableSet setWithCapacity:patientStudies.count];
    for( id patientStudy in patientStudies)
    {
        NSPredicate *predicate = [self directSamePatientStudiesPredicateForStudy:patientStudy];
        NSString *predicateFormat = predicate.predicateFormat;
        if( predicate && [patientPredicateFormats containsObject:predicateFormat] == NO)
        {
            [patientPredicates addObject:predicate];
            [patientPredicateFormats addObject:predicateFormat];
        }
    }

    if( patientPredicates.count == 0)
        return [NSArray array];

    NSPredicate *patientPredicate = patientPredicates.count == 1
        ? [patientPredicates objectAtIndex:0]
        : [NSCompoundPredicate orPredicateWithSubpredicates:patientPredicates];
    NSPredicate *surgicalProcedurePredicate = [NSPredicate predicateWithFormat:
        @"ANY series.name ==[cd] %@ OR ANY series.seriesDescription ==[cd] %@",
        [StructuredReportSupport surgicalProcedureSeriesDescription],
        [StructuredReportSupport surgicalProcedureSeriesDescription]];
    NSPredicate *matchingProcedurePredicate = [NSCompoundPredicate andPredicateWithSubpredicates:@[
        patientPredicate,
        surgicalProcedurePredicate
    ]];
    NSArray *surgicalProcedureStudies = [_database objectsForEntity:_database.studyEntity
                                                           predicate:matchingProcedurePredicate];
    NSArray *events = [SurgicalProcedureTimelineStore eventsForSurgicalProcedureStudies:surgicalProcedureStudies];
    if( events.count == 0)
        return events;

    return events;
}

- (BOOL)searchIncludesSeriesDescriptions
{
    if( _searchString.length == 0)
        return NO;

    return searchType == 4 || searchType == HorosSeriesDescriptionSearchType || (searchType == 7 && _searchString.length >= 3);
}

- (NSPredicate *)createFilterPredicateIncludingSeriesDescriptions:(BOOL)includeSeriesDescriptions
{
    if (searchType == HorosSurgerySearchType)
        return [NSPredicate predicateWithFormat:@"modality ==[c] %@ AND studyName ==[c] %@",
            @"SR", [StructuredReportSupport surgicalProcedureStudyDescription]];
    NSPredicate *predicate = nil;
    NSString *s = nil;
    
    if ([_searchString length] > 0)
    {
        switch (searchType)
        {
            case 7:			// All Fields
                s = _searchString;
                
                if( [s length] >= 3)
                {
                    NSMutableArray *predicates = [NSMutableArray arrayWithObject: [NSPredicate predicateWithFormat: @"(name CONTAINS[cd] %@) OR (patientID CONTAINS[cd] %@) OR (id CONTAINS[cd] %@) OR (comment CONTAINS[cd] %@) OR (comment2 CONTAINS[cd] %@) OR (comment3 CONTAINS[cd] %@) OR (comment4 CONTAINS[cd] %@) OR (studyName CONTAINS[cd] %@) OR (modality CONTAINS[cd] %@) OR (accessionNumber CONTAINS[cd] %@) OR (performingPhysician CONTAINS[cd] %@) OR (referringPhysician CONTAINS[cd] %@) OR (institutionName CONTAINS[cd] %@)", s, s, s, s, s, s, s, s, s, s, s, s, s]];
                    if( includeSeriesDescriptions)
                    {
                        [predicates addObject: [NSPredicate predicateWithFormat: @"ANY series.name CONTAINS[cd] %@", s]];
                        [predicates addObject: [NSPredicate predicateWithFormat: @"ANY series.seriesDescription CONTAINS[cd] %@", s]];
                    }
                    predicate = [NSCompoundPredicate orPredicateWithSubpredicates: predicates];
                }
                else if( [s length] >= 1)
                    predicate = [self patientNameSearchPredicate: _searchString];
                break;
                
            case 0:			// Patient Name
                predicate = [self patientNameSearchPredicate: _searchString];
                break;
                
            case 1:			// Patient ID
                predicate = [NSPredicate predicateWithFormat: @"patientID CONTAINS[cd] %@", _searchString];
                break;
                
            case 2:			// Study/Series ID
                predicate = [NSPredicate predicateWithFormat: @"id CONTAINS[cd] %@", _searchString];
                break;
                
            case 3:			// Comments
                predicate = [NSPredicate predicateWithFormat: @"comment CONTAINS[cd] %@", _searchString];
                break;
                
            case 4:			// Study or Series Description
                if( includeSeriesDescriptions)
                {
                    predicate = [NSCompoundPredicate orPredicateWithSubpredicates: [NSArray arrayWithObjects:
                        [NSPredicate predicateWithFormat: @"studyName CONTAINS[cd] %@", _searchString],
                        [NSPredicate predicateWithFormat: @"ANY series.name CONTAINS[cd] %@", _searchString],
                        [NSPredicate predicateWithFormat: @"ANY series.seriesDescription CONTAINS[cd] %@", _searchString], nil]];
                }
                else
                    predicate = [NSPredicate predicateWithFormat: @"studyName CONTAINS[cd] %@", _searchString];
                break;

            case HorosSeriesDescriptionSearchType:
                if( includeSeriesDescriptions)
                {
                    predicate = [NSCompoundPredicate orPredicateWithSubpredicates:[NSArray arrayWithObjects:
                        [NSPredicate predicateWithFormat:@"ANY series.name CONTAINS[cd] %@", _searchString],
                        [NSPredicate predicateWithFormat:@"ANY series.seriesDescription CONTAINS[cd] %@", _searchString], nil]];
                }
                else
                    predicate = [NSPredicate predicateWithValue:NO];
                break;
                
            case 5:			// Modality
                predicate = [NSPredicate predicateWithFormat: @"modality CONTAINS[cd] %@", _searchString];
                break;
                
            case 6:			// Accession Number 
                predicate = [NSPredicate predicateWithFormat: @"accessionNumber CONTAINS[cd] %@", _searchString];
                break;
                
            case 8:			// Comments
                predicate = [NSPredicate predicateWithFormat: @"comment2 CONTAINS[cd] %@", _searchString];
                break;
                
            case 9:			// Comments
                predicate = [NSPredicate predicateWithFormat: @"comment3 CONTAINS[cd] %@", _searchString];
                break;
                
            case 10:			// Comments
                predicate = [NSPredicate predicateWithFormat: @"comment4 CONTAINS[cd] %@", _searchString];
                break;
                
            case 100:		// Advanced
                break;
        }
    }
    return predicate;
}

- (NSPredicate *)createFilterPredicate
{
    return [self createFilterPredicateIncludingSeriesDescriptions: YES];
}

- (NSArray *) databaseSelection
{
    NSMutableArray* selectedItems = [NSMutableArray array];
    
    NSIndexSet* selectedRowIndexes = [databaseOutline selectedRowIndexes];
    for ( NSInteger index = [selectedRowIndexes firstIndex]; 1+[selectedRowIndexes lastIndex] != index; ++index)
    {
        if ([selectedRowIndexes containsIndex:index])
        {
            [selectedItems addObject: [databaseOutline itemAtRow:index]];
        }
    }
    return selectedItems;
}

// Comparisons
// Finding Comparisons
- (NSArray *)studiesForDisplayOnlyThisPatientMatchingStudy:(id)study
{
    if( study == nil || self.database == nil)
        return nil;

    NSArray *studies = [self resolvedSamePatientStudyGroupForStudy:study];
    if( studies.count == 0)
        return nil;

    studies = [self arrayByRemovingSurgicalProcedureStudies:studies];
    return [studies sortedArrayUsingDescriptors: [NSArray arrayWithObject: [NSSortDescriptor sortDescriptorWithKey: @"date" ascending: NO]]];
}

- (NSArray *)relatedStudiesForStudy: (id)study
{
    if( study == nil || self.database == nil)
        return nil;

    __block NSArray *result = nil;
    N2PerformManagedObjectContextBlockAndWait(self.database.managedObjectContext, ^{
        result = [[self relatedStudiesForStudyOnContextQueue:study] retain];
    });
    return [result autorelease];
}

- (NSArray *)relatedStudiesForStudyOnContextQueue:(id)study
{
    if( study == nil || self.database == nil)
        return nil;

    NSArray *studiesArray = [self resolvedSamePatientStudyGroupForStudy:study];
    
    @try 
    {
        if ([studiesArray count] > 0)
        {
            NSSortDescriptor * sort = [[NSSortDescriptor alloc] initWithKey:@"date" ascending:NO];
            NSArray * sortDescriptors = [NSArray arrayWithObject: sort];
            [sort release];
            NSMutableArray* s = [[[studiesArray sortedArrayUsingDescriptors: sortDescriptors] mutableCopy] autorelease];

            // remove original study from array
            [s removeObject:study];
            
            NSString *studyInstanceUID = [self samePatientMatchingStringValueForKey: @"studyInstanceUID" item: study];
            if( studyInstanceUID.length)
            {
                for( id relatedStudy in [NSArray arrayWithArray: s])
                {
                    if( [studyInstanceUID isEqualToString: [self samePatientMatchingStringValueForKey: @"studyInstanceUID" item: relatedStudy]])
                        [s removeObject: relatedStudy];
                }
            }

            studiesArray = [NSArray arrayWithArray: s];
        }
    }
    @catch (NSException * e) 
    {
        N2LogExceptionWithStackTrace(e);
    }
    
    return [self arrayByRemovingSurgicalProcedureStudies:studiesArray];
}

-(BOOL)isCurrentDatabaseBonjour
{
    return ![_database isLocal];
}

@end
