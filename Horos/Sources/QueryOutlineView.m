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

#import "QueryOutlineView.h"
#import <QuartzCore/QuartzCore.h>

@interface NSObject (QueryOutlineViewHighlightEditing)
- (void)queryOutlineView:(NSOutlineView *)outlineView toggleHighlightAtRow:(NSInteger)row;
- (void)queryOutlineView:(NSOutlineView *)outlineView retrieveAndViewAtRow:(NSInteger)row;
- (void)queryOutlineViewNeedsPresentationUpdate:(NSOutlineView *)outlineView;
@end

@implementation HorosQueryOutlineCellView
@synthesize queryBackgroundColor = _queryBackgroundColor, queryTextColor = _queryTextColor, retrieveButton = _retrieveButton;

- (instancetype)initWithFrame:(NSRect)frame retrieveButton:(BOOL)hasButton
{
    if ((self = [super initWithFrame:frame]))
    {
        self.clipsToBounds = YES;
        self.wantsLayer = YES;
        self.canDrawSubviewsIntoLayer = NO;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        if (hasButton)
        {
            _retrieveButton = [[[NSButton alloc] initWithFrame:NSZeroRect] autorelease];
            _retrieveButton.controlSize = NSControlSizeMini;
            _retrieveButton.bezelStyle = NSBezelStyleRoundRect;
            _retrieveButton.buttonType = NSButtonTypeMomentaryPushIn;
            _retrieveButton.image = [NSImage imageNamed:@"InArrow.tif"];
            _retrieveButton.imagePosition = NSImageOnly;
            _retrieveButton.title = @"";
            _retrieveButton.toolTip = NSLocalizedString(@"Retrieve the images", nil);
            [_retrieveButton setAccessibilityLabel:_retrieveButton.toolTip];
            [self addSubview:_retrieveButton];
        }
        else
        {
            NSTextField *label = [[[NSTextField alloc] initWithFrame:NSZeroRect] autorelease];
            label.editable = NO;
            label.selectable = NO;
            label.bordered = NO;
            label.drawsBackground = NO;
            label.font = [NSFont systemFontOfSize:13];
            label.lineBreakMode = NSLineBreakByTruncatingTail;
            label.usesSingleLineMode = YES;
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

- (void)setQueryBackgroundColor:(NSColor *)color
{
    if (_queryBackgroundColor != color)
    {
        [_queryBackgroundColor release];
        _queryBackgroundColor = [color retain];
    }
    [self updateQueryTextColor];
    self.needsDisplay = YES;
}

- (void)setQueryTextColor:(NSColor *)color
{
    if (_queryTextColor != color)
    {
        [_queryTextColor release];
        _queryTextColor = [color retain];
    }
    [self updateQueryTextColor];
}

- (BOOL)hasNativeRowSelection
{
    NSView *row = self.superview;
    while (row && ![row isKindOfClass:NSTableRowView.class])
        row = row.superview;
    return [(NSTableRowView *)row isSelected];
}

- (void)updateQueryTextColor
{
    BOOL nativeSelection = [self hasNativeRowSelection];
    NSColor *color = NSColor.controlTextColor;
    if (!nativeSelection && _queryBackgroundColor && _queryTextColor)
        color = _queryTextColor;
    else if (self.backgroundStyle == NSBackgroundStyleEmphasized)
        color = NSColor.alternateSelectedControlTextColor;
    else if (nativeSelection)
        color = NSColor.unemphasizedSelectedTextColor;
    if (![self.textField.textColor isEqual:color])
        self.textField.textColor = color;
}

- (void)setBackgroundStyle:(NSBackgroundStyle)style
{
    [super setBackgroundStyle:style];
    [self updateQueryTextColor];
    self.needsDisplay = YES;
}

- (BOOL)wantsUpdateLayer
{
    return YES;
}

- (void)updateLayer
{
    // Keep the highlight behind child views and confined to this cell's bounds.
    NSColor *background = [self hasNativeRowSelection] ? nil : _queryBackgroundColor;
    self.layer.backgroundColor = (background ?: NSColor.clearColor).CGColor;
}

- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    [self updateQueryTextColor];
    self.needsDisplay = YES;
}

- (void)viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    [self updateQueryTextColor];
    self.needsDisplay = YES;
}

- (void)layout
{
    [super layout];
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    if (_retrieveButton)
    {
        CGFloat buttonWidth = MIN(26, width);
        _retrieveButton.frame = NSMakeRect((width - buttonWidth) / 2, (height - 17) / 2, buttonWidth, 17);
    }
    else
    {
        BOOL hasImage = self.imageView.image != nil;
        self.imageView.hidden = !hasImage;
        self.imageView.frame = NSMakeRect(2, (height - 14) / 2, 14, 14);
        CGFloat inset = hasImage ? 20 : 2;
        self.textField.frame = NSMakeRect(inset, (height - 17) / 2, MAX(0, width - inset - 2), 17);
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
    if (!hit || (_retrieveButton && (hit == _retrieveButton || [hit isDescendantOf:_retrieveButton])))
        return hit;

    // Passive labels/images must not swallow the outline's highlight/double-click handling.
    NSView *outline = self.superview;
    while (outline && ![outline isKindOfClass:NSOutlineView.class])
        outline = outline.superview;
    return outline ?: hit;
}

- (void)dealloc
{
    [_queryBackgroundColor release];
    [_queryTextColor release];
    [super dealloc];
}
@end

@implementation QueryOutlineView

- (void)awakeFromNib
{
    [super awakeFromNib];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(querySystemColorsDidChange:) name:NSSystemColorsDidChangeNotification object:nil];
}

- (void)querySystemColorsDidChange:(NSNotification *)notification
{
    [self schedulePresentationUpdate];
}

- (void)viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    [self schedulePresentationUpdate];
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint point = [self convertPoint: [event locationInWindow] fromView: nil];
    NSInteger row = [self rowAtPoint: point];
    NSInteger column = [self columnAtPoint: point];

    if( column >= 0 && [[[[self tableColumns] objectAtIndex: column] identifier] isEqualToString: @"Button"])
    {
        [super mouseDown: event];
        return;
    }

    if( row >= 0 && NSPointInRect( point, [self frameOfOutlineCellAtRow: row]) == NO)
    {
        id controller = [[self window] windowController];

        // Highlighting consumes mouseDown, so AppKit never sends the double action.
        if( [event clickCount] == 2 && [controller respondsToSelector: @selector(queryOutlineView:retrieveAndViewAtRow:)])
        {
            [[self window] makeFirstResponder: self];
            [controller queryOutlineView: self retrieveAndViewAtRow: row];
            return;
        }

        if( [controller respondsToSelector: @selector(queryOutlineView:toggleHighlightAtRow:)])
        {
            [[self window] makeFirstResponder: self];
            [controller queryOutlineView: self toggleHighlightAtRow: row];
            return;
        }
    }

    [super mouseDown: event];
}

- (NSMenu*)menuForEvent:(NSEvent*)event
{
    [[self window] makeFirstResponder:self];

    NSPoint menuPoint = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger row = [self rowAtPoint:menuPoint];

    if( row >= 0)
    {
        BOOL currentRowIsSelected = [[self selectedRowIndexes] containsIndex: row];
        if( currentRowIsSelected == NO)
            [self selectRowIndexes: [NSIndexSet indexSetWithIndex: row] byExtendingSelection: NO];
    }

    if( [self numberOfSelectedRows] <= 0)
    {
        NSMenu *tableViewMenu = [[self menu] copy];

        for( NSInteger i = 0; i < [tableViewMenu numberOfItems]; i++)
            [[tableViewMenu itemAtIndex: i] setEnabled: NO];

        return [tableViewMenu autorelease];
    }

    return [self menu];
}

- (void)rightMouseDown:(NSEvent*)event
{
    [[self window] makeKeyAndOrderFront: self];
    [[self window] makeFirstResponder: self];
    [super rightMouseDown: event];
}

- (void)keyDown:(NSEvent *)event
{
    if( [[event characters] length] == 0) return;
    
	unichar c = [[event characters] characterAtIndex:0];
	 
	if( c >= 0xF700 && c <= 0xF8FF) // Functions keys
		[super keyDown: event];
	else if( c == 9) // Tab Key
		[super keyDown: event];
	else
		[[[self window] windowController] keyDown: event];
}

- (BOOL)becomeFirstResponder
{
    BOOL result = [super becomeFirstResponder];
    [self schedulePresentationUpdate];
    return result;
}

- (BOOL)resignFirstResponder
{
    BOOL result = [super resignFirstResponder];
    [self schedulePresentationUpdate];
    return result;
}

- (void)schedulePresentationUpdate
{
    id controller = self.window.windowController;
    if ([controller respondsToSelector:@selector(queryOutlineViewNeedsPresentationUpdate:)])
    {
        [NSObject cancelPreviousPerformRequestsWithTarget:controller selector:@selector(queryOutlineViewNeedsPresentationUpdate:) object:self];
        [controller performSelector:@selector(queryOutlineViewNeedsPresentationUpdate:) withObject:self afterDelay:0];
    }
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super dealloc];
}
@end
