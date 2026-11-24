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


#import "MyOutlineView.h"
#import "BrowserController.h"
#import "DicomDatabase.h"
#import "DicomStudy.h"
#import "N2Debug.h"
#import <QuartzCore/QuartzCore.h>

@interface NSObject (DatabaseOutlinePresentation)
- (void)databaseOutlineNeedsPresentationUpdate:(NSOutlineView *)outline;
@end

@interface MyOutlineView ()
- (void)restoreRowDragPreviewsForSession:(NSDraggingSession *)session;
@end

@implementation HorosDatabaseOutlineCellView
@synthesize statusPopup = _statusPopup, lockButton = _lockButton;
@synthesize normalTextColor = _normalTextColor, relatedPatient = _relatedPatient;

- (instancetype)initWithFrame:(NSRect)frame columnIdentifier:(NSString *)identifier
{
    if ((self = [super initWithFrame:frame]))
    {
        self.clipsToBounds = YES;
        self.wantsLayer = YES;
        self.canDrawSubviewsIntoLayer = NO;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        if ([identifier isEqualToString:@"stateText"])
        {
            _statusPopup = [[[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO] autorelease];
            _statusPopup.bordered = NO;
            [self addSubview:_statusPopup];
        }
        else if ([identifier isEqualToString:@"lockedStudy"])
        {
            _lockButton = [[[NSButton alloc] initWithFrame:NSZeroRect] autorelease];
            _lockButton.buttonType = NSButtonTypeToggle;
            _lockButton.bordered = NO;
            _lockButton.imagePosition = NSImageOnly;
            _lockButton.image = [NSImage imageNamed:NSImageNameRemoveTemplate];
            _lockButton.alternateImage = [NSImage imageNamed:NSImageNameLockLockedTemplate];
            _lockButton.title = @"";
            [_lockButton setAccessibilityLabel:NSLocalizedString(@"Lock study", nil)];
            [self addSubview:_lockButton];
        }
        else
        {
            NSTextField *label = [[[NSTextField alloc] initWithFrame:NSZeroRect] autorelease];
            label.bordered = NO;
            label.drawsBackground = NO;
            label.editable = NO;
            label.selectable = NO;
            label.usesSingleLineMode = YES;
            label.lineBreakMode = NSLineBreakByTruncatingMiddle;
            [self addSubview:label];
            self.textField = label;
            NSImageView *image = [[[NSImageView alloc] initWithFrame:NSZeroRect] autorelease];
            image.imageScaling = NSImageScaleProportionallyDown;
            [self addSubview:image];
            self.imageView = image;
        }
    }
    return self;
}

- (BOOL)hasNativeRowSelection
{
    NSView *view = self.superview;
    while (view && ![view isKindOfClass:NSTableRowView.class]) view = view.superview;
    return [(NSTableRowView *)view isSelected];
}

- (void)updateTextColor
{
    NSColor *color = _normalTextColor ?: NSColor.controlTextColor;
    if ([self hasNativeRowSelection])
        color = self.backgroundStyle == NSBackgroundStyleEmphasized ? NSColor.alternateSelectedControlTextColor : NSColor.unemphasizedSelectedTextColor;
    else if (_relatedPatient)
        color = NSColor.unemphasizedSelectedTextColor;
    self.textField.textColor = color;
}

- (void)setNormalTextColor:(NSColor *)color
{
    if (_normalTextColor != color)
    {
        [_normalTextColor release];
        _normalTextColor = [color retain];
    }
    [self updateTextColor];
}

- (void)setRelatedPatient:(BOOL)related
{
    _relatedPatient = related;
    [self updateTextColor];
    self.needsDisplay = YES;
}

- (void)setBackgroundStyle:(NSBackgroundStyle)style
{
    [super setBackgroundStyle:style];
    [self updateTextColor];
    self.needsDisplay = YES;
}

- (BOOL)wantsUpdateLayer { return YES; }

- (void)updateLayer
{
    NSColor *background = _relatedPatient && ![self hasNativeRowSelection] ? NSColor.unemphasizedSelectedContentBackgroundColor : NSColor.clearColor;
    self.layer.backgroundColor = background.CGColor;
}

- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    [self updateTextColor];
    self.needsDisplay = YES;
}

- (void)viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    [self updateTextColor];
    self.needsDisplay = YES;
}

- (void)layout
{
    [super layout];
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    if (_statusPopup)
        _statusPopup.frame = NSMakeRect(0, 0, width, height);
    else if (_lockButton)
        _lockButton.frame = NSMakeRect(MAX(0, (width - 20) / 2), 0, MIN(width, 20), height);
    else
    {
        CGFloat imageSize = MIN(16, height);
        BOOL hasImage = self.imageView.image != nil;
        self.imageView.hidden = !hasImage;
        self.imageView.frame = NSMakeRect(1, (height - imageSize) / 2, imageSize, imageSize);
        CGFloat inset = hasImage ? imageSize + 4 : 2;
        NSFont *font = self.textField.font;
        CGFloat textHeight = MIN(height, ceil(font.ascender - font.descender + font.leading) + 2);
        self.textField.frame = NSMakeRect(inset, (height - textHeight) / 2, MAX(0, width - inset - 2), textHeight);
    }
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize
{
    [super resizeSubviewsWithOldSize:oldSize];
    self.needsLayout = YES;
}

- (NSView *)hitTest:(NSPoint)point
{
    NSView *hit = [super hitTest:point];
    if (!hit || hit == _statusPopup || hit == _lockButton ||
        (_statusPopup && [hit isDescendantOf:_statusPopup]) || (_lockButton && [hit isDescendantOf:_lockButton]))
        return hit;
    NSView *outline = self.superview;
    while (outline && ![outline isKindOfClass:NSOutlineView.class]) outline = outline.superview;
    NSEvent *event = NSApp.currentEvent;
    NSInteger row = [(NSOutlineView *)outline rowForView:self];
    // First click selects; subsequent clicks in an editable comment enter the field editor.
    BOOL editClick = event.type == NSEventTypeLeftMouseDown &&
        !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift));
    if (self.textField.editable && (self.textField.currentEditor ||
        (editClick && row >= 0 && [(NSOutlineView *)outline isRowSelected:row])))
        return hit;
    return outline ?: hit;
}

- (void)dealloc
{
    [_normalTextColor release];
    [super dealloc];
}
@end

@implementation MyOutlineView

- (void)awakeFromNib
{
    [super awakeFromNib];
    // Keep the scrolling viewport composited instead of repainting the window backing store.
    self.enclosingScrollView.wantsLayer = YES;
    self.wantsLayer = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(databaseSystemColorsDidChange:) name:NSSystemColorsDidChangeNotification object:nil];
}

- (void)schedulePresentationUpdate
{
    id controller = self.window.windowController;
    if ([controller respondsToSelector:@selector(databaseOutlineNeedsPresentationUpdate:)])
    {
        [NSObject cancelPreviousPerformRequestsWithTarget:controller selector:@selector(databaseOutlineNeedsPresentationUpdate:) object:self];
        [controller performSelector:@selector(databaseOutlineNeedsPresentationUpdate:) withObject:self afterDelay:0];
    }
}

- (void)databaseSystemColorsDidChange:(NSNotification *)notification { [self schedulePresentationUpdate]; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self schedulePresentationUpdate]; }
- (BOOL)becomeFirstResponder { BOOL result = [super becomeFirstResponder]; [self schedulePresentationUpdate]; return result; }
- (BOOL)resignFirstResponder { BOOL result = [super resignFirstResponder]; [self schedulePresentationUpdate]; return result; }
- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend
{
    [super selectRowIndexes:indexes byExtendingSelection:extend];
    [self schedulePresentationUpdate];
}

- (void)setRowHeight:(CGFloat)height
{
    [super setRowHeight:height];
    [self schedulePresentationUpdate];
}

- (void)print:(id)sender
{
    id controller = self.window.windowController;
    if ([controller isKindOfClass:[BrowserController class]])
    {
        [controller printDatabaseSelection:self];
        return;
    }
    [super print:sender];
}

- (void)removeTableColumn:(NSTableColumn*)tableColumn {
    N2LogStackTrace(@"this is not allowed");
}

- (BOOL)acceptsFirstMouse:(NSEvent*)theEvent
{
	return YES;
}

- (void)keyDown:(NSEvent*)event
{
    if ([[event characters] length] == 0) return;
    
	unichar c = [[event characters] characterAtIndex:0];
	 
	if ((c >= 0xF700 && c <= 0xF8FF) || c == 9) // Functions keys, 9 == Tab Key
		[super keyDown:event];
	else
		[[[self window] windowController] keyDown:event];
}

- (NSObject<NSCoding>*)columnState
{
    NSArray* columns = [self tableColumns];
    NSMutableArray* state = [NSMutableArray arrayWithCapacity:[columns count]];

    for (NSTableColumn* column in columns)
        if (![column isHidden])
            [state addObject:
                [NSDictionary dictionaryWithObjectsAndKeys:
                    [column identifier], @"Identifier",
                    [NSNumber numberWithFloat:[column width]], @"Width",
                    nil]];

    return state;
}

- (void)restoreColumnState:(NSArray*)state
{
    NSAssert(state != nil, @"nil columnState!" );
    NSAssert([state isKindOfClass:[NSArray class]], @"columnState is not an NSArray!" );

    [self hideAllColumns];
    for (NSDictionary* params in state )
    {
		if ([[params objectForKey:@"Identifier"] isEqualToString:@"name"] == NO)
		{
			NSTableColumn* column = [self tableColumnWithIdentifier:[params objectForKey:@"Identifier"]];
			if (column != nil)
			{
				[column setHidden:NO];
				[column setWidth:[[params objectForKey:@"Width"] floatValue]];
				[self setIndicatorImage:nil inTableColumn:column];
				[self setNeedsDisplay:YES];
			}
		}
		else
		{
			[[self outlineTableColumn] setWidth:[[params objectForKey:@"Width"] floatValue]];
			[self setNeedsDisplay:YES];
		}
    }

    [self sizeLastColumnToFit];
}

- (void)setColumnWithIdentifier:(id)identifier visible:(BOOL)visible
{
	if ([identifier isEqualToString:@"name"])
        return;

    NSTableColumn* column = [self tableColumnWithIdentifier:identifier];// [self initialColumnWithIdentifier:identifier];
    NSAssert(column != nil, @"nil column!");

    BOOL hidden = !visible;
    
    if (column.isHidden != hidden) {
        [column setHidden:hidden];
        
        if (visible)
            [self moveColumn:[self columnWithIdentifier:identifier] toColumn:1];
        
        [self sizeLastColumnToFit];
        [self setNeedsDisplay:YES];
    }
}

- (BOOL)isColumnWithIdentifierVisible:(id)identifier
{
    NSTableColumn* column = [self tableColumnWithIdentifier:identifier];
    return column && !column.isHidden;
}

- (NSTableColumn *)initialColumnWithIdentifier:(id)identifier
{
    return [self tableColumnWithIdentifier:identifier];
}

- (void)hideAllColumns
{
    for (NSTableColumn* column in [self tableColumns])
		if ([[column identifier] isEqualToString:@"name"] == NO)
            [column setHidden:YES];
}

- (void)removeAllColumns // __deprecated
{
    [self hideAllColumns];
}

- (NSArray*)allColumns // __deprecated
{
	return [self tableColumns];
}

- (NSDragOperation)draggingEntered:(id <NSDraggingInfo>)sender
{
	if ([[sender draggingSource] isEqual:self]) {
		return NSDragOperationNone;
	}
    
    if ([[[BrowserController currentBrowser] database] isReadOnly]) {
		return NSDragOperationNone;
    }
    
    if ((NSDragOperationGeneric & [sender draggingSourceOperationMask]) == NSDragOperationGeneric)
    {
        //this means that the sender is offering the type of operation we want
        //return that we want the NSDragOperationGeneric operation that they 
            //are offering
        return NSDragOperationGeneric;
    }
    else
    {
        //since they aren't offering the type of operation we want, we have 
            //to tell them we aren't interested
        
    }
	
	return NSDragOperationNone;
}

- (void)draggingExited:(id <NSDraggingInfo>)sender
{
    //we aren't particularily interested in this so we will do nothing
    //this is one of the methods that we do not have to implement
}

- (NSDragOperation)draggingUpdated:(id <NSDraggingInfo>)sender
{
    
    if ([[[BrowserController currentBrowser] database] isReadOnly]) {
		return NSDragOperationNone;
    }
    
    if ((NSDragOperationGeneric & [sender draggingSourceOperationMask]) 
                    == NSDragOperationGeneric)
    {
        //this means that the sender is offering the type of operation we want
        //return that we want the NSDragOperationGeneric operation that they 
            //are offering
        return NSDragOperationGeneric;
    }
    else
    {
        //since they aren't offering the type of operation we want, we have 
            //to tell them we aren't interested
        return NSDragOperationNone;
    }
}

- (void)draggingEnded:(id <NSDraggingInfo>)sender
{

}

- (BOOL)prepareForDragOperation:(id <NSDraggingInfo>)sender
{
    
    if ([[[BrowserController currentBrowser] database] isReadOnly]) {
		return NO;
    }
    
    return YES;
}

- (BOOL)performDragOperation:(id <NSDraggingInfo>)sender
{
    
    if ([[[BrowserController currentBrowser] database] isReadOnly]) {
		return NO;
    }
    
    if (![[sender draggingSource] isEqual:self])
	{
		NSPasteboard *paste = [sender draggingPasteboard];
		
		NSArray<NSURL *> *fileURLs = [paste readObjectsForClasses:@[[NSURL class]]
										 options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
	
		if (fileURLs.count == 0)
		{
			return NO;
		}
		else
		{
        //the pasteboard was able to give us some meaningful data
			return YES;
		}
	}
	return NO;
}

- (void) terminateDrag:(NSArray*) fileArray
{
	BOOL	directory;
	BOOL	done = NO;
	
	if( [fileArray count] == 1 && [[NSFileManager defaultManager] fileExistsAtPath: [fileArray objectAtIndex: 0]  isDirectory: &directory])
	{
		if( [[[fileArray objectAtIndex: 0] lastPathComponent] isEqualToString: @"Horos Data"])	// It's a database folder !
		{
			if( [[NSFileManager defaultManager] fileExistsAtPath: [[fileArray objectAtIndex: 0] stringByAppendingPathComponent: @"Database.sql"]])
			{
                [[BrowserController currentBrowser] setDatabase:[DicomDatabase databaseAtPath:[[fileArray objectAtIndex:0] stringByDeletingLastPathComponent]]];
				done = YES;
			}
		}
	}
	
	if( done == NO)
	{
		if( [fileArray count] == 1 && [[[fileArray objectAtIndex: 0] pathExtension] isEqualToString: @"sql"])  // It's a database file !
		{
            [[BrowserController currentBrowser] setDatabase:[DicomDatabase databaseAtPath:[[fileArray objectAtIndex:0] stringByDeletingLastPathComponent]]];
		}
		else if( [fileArray count] == 1 && [[[fileArray objectAtIndex: 0] pathExtension] isEqualToString: @"albums"])  // It's a database albums file !
		{
            
			[[BrowserController currentBrowser] addAlbumsFile: [fileArray objectAtIndex: 0]];
		}
		else
		{
			[[BrowserController currentBrowser] addFilesAndFolderToDatabase:fileArray];
		}
	}
}

- (void)concludeDragOperation:(id <NSDraggingInfo>)sender
{
    if ([[[BrowserController currentBrowser] database] isReadOnly])
		return;
    
    NSPasteboard *paste = [sender draggingPasteboard];
        //gets the dragging-specific pasteboard from the sender
	NSArray<NSURL *> *fileURLs = [paste readObjectsForClasses:@[[NSURL class]]
									 options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
	
    if (fileURLs.count == 0)
    {
        return;
    }
    else
    {
        //the pasteboard was able to give us some meaningful data
        NSArray *fileArray = [fileURLs valueForKey:@"path"];
		[self performSelector:@selector(terminateDrag:) withObject:fileArray afterDelay:0.1];
    }
    [self setNeedsDisplay:YES];
}

- (void)freezeRowDragPreviewsForSession:(NSDraggingSession *)session
{
    NSPoint pointer = session.draggingLocation;
    NSMutableDictionary *snapshots = [NSMutableDictionary dictionary];
    [session enumerateDraggingItemsWithOptions:0 forView:nil classes:@[NSPasteboardItem.class] searchOptions:@{}
        usingBlock:^(NSDraggingItem *item, NSInteger index, BOOL *stop) {
            NSRect frame = item.draggingFrame;
            NSArray<NSDraggingImageComponent *> *components = item.imageComponents;
            if (NSIsEmptyRect(frame) || components.count == 0) return;
            NSMutableArray *frozenComponents = [NSMutableArray arrayWithCapacity:components.count];
            for (NSDraggingImageComponent *component in components)
            {
                // Opaque keys keep the row's rendered parts out of icon/label reformatting.
                NSDraggingImageComponent *frozen = [NSDraggingImageComponent draggingImageComponentWithKey:
                    [NSString stringWithFormat:@"org.horosproject.database-row.%lu", (unsigned long)frozenComponents.count]];
                id contents = component.contents;
                if ([contents isKindOfClass:NSImage.class]) contents = [[contents copy] autorelease];
                frozen.contents = contents;
                frozen.frame = component.frame;
                [frozenComponents addObject:frozen];
            }
            // Store point-sized frames relative to the pointer, not to the scrolling table.
            frame.origin.x -= pointer.x;
            frame.origin.y -= pointer.y;
            snapshots[@(index)] = @{@"frame": [NSValue valueWithRect:frame],
                                    @"components": [NSArray arrayWithArray:frozenComponents]};
        }];
    [_rowDragPreviewSnapshots release];
    _rowDragPreviewSnapshots = [snapshots copy];
    _rowDragPreviewSequenceNumber = session.draggingSequenceNumber;
    [self restoreRowDragPreviewsForSession:session];
}

- (void)restoreRowDragPreviewsForSession:(NSDraggingSession *)session
{
    if (_rowDragPreviewSnapshots.count == 0 || _rowDragPreviewSequenceNumber != session.draggingSequenceNumber) return;
    NSPoint pointer = session.draggingLocation;
    session.draggingFormation = NSDraggingFormationNone;
    [session enumerateDraggingItemsWithOptions:0 forView:nil classes:@[NSPasteboardItem.class] searchOptions:@{}
        usingBlock:^(NSDraggingItem *item, NSInteger index, BOOL *stop) {
            NSDictionary *snapshot = _rowDragPreviewSnapshots[@(index)];
            if (!snapshot) return;
            NSRect frame = [snapshot[@"frame"] rectValue];
            frame.origin.x += pointer.x;
            frame.origin.y += pointer.y;
            NSArray *components = snapshot[@"components"];
            item.draggingFrame = frame;
            item.imageComponentsProvider = ^{ return components; };
        }];
}

- (void)clearRowDragPreviewsForSession:(NSDraggingSession *)session
{
    if (_rowDragPreviewSequenceNumber != session.draggingSequenceNumber) return;
    [_rowDragPreviewSnapshots release];
    _rowDragPreviewSnapshots = nil;
}

- (void)draggingSession:(NSDraggingSession *)session movedToPoint:(NSPoint)screenPoint
{
    if ([NSOutlineView instancesRespondToSelector:_cmd])
        [super draggingSession:session movedToPoint:screenPoint];
    [self restoreRowDragPreviewsForSession:session];
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    if (context == NSDraggingContextOutsideApplication) return NSDragOperationCopy;
    else return NSDragOperationEvery;
}

-(NSMenu*)menuForEvent:(NSEvent*)event
{
	//Find which row is under the cursor
	[[self window] makeFirstResponder:self];
	NSPoint menuPoint = [self convertPoint:[event locationInWindow] fromView:nil];
	int row = [self rowAtPoint:menuPoint];
	
	/* Update the table selection before showing menu
	 Preserves the selection if the row under the mouse is selected (to allow for
	 multiple items to be selected), otherwise selects the row under the mouse */
	BOOL currentRowIsSelected = row >= 0 && [[self selectedRowIndexes] containsIndex:row];
	if (row >= 0 && !currentRowIsSelected)
		[self selectRowIndexes: [NSIndexSet indexSetWithIndex: row] byExtendingSelection:NO];
	
	if ([self numberOfSelectedRows] <=0)
	{
        //No rows are selected, so the table should be displayed with all items disabled
		NSMenu* tableViewMenu = [[self menu] copy];
		int i;
		for (i=0;i<[tableViewMenu numberOfItems];i++)
			[[tableViewMenu itemAtIndex:i] setEnabled:NO];
		return [tableViewMenu autorelease];
	}
	else
		return [self menu];
}

- (void)rightMouseDown:(NSEvent *)theEvent
{
	[[self window] makeKeyAndOrderFront: self];
	[[self window] makeFirstResponder: self];
	[super rightMouseDown: theEvent];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_rowDragPreviewSnapshots release];
    [super dealloc];
}

@end
