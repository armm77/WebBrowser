/*
   Project: WebBrowser
   Module:  WBOutlineView

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBOutlineView.h"

@implementation WBOutlineView

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"title"];
        [column setWidth:NSWidth(frame)];
        [column setEditable:YES];
        [column setResizable:YES];
        [[column dataCell] setFont:[NSFont systemFontOfSize:12]];
        [[column dataCell] setLineBreakMode:NSLineBreakByTruncatingTail];
        [self addTableColumn:column];
        [self setOutlineTableColumn:column];
        [self setHeaderView:nil];
        [self setCornerView:nil];
        [self setDrawsGrid:NO];
        [self setRowHeight:16];
        [self setIndentationPerLevel:14];
        [self setIntercellSpacing:NSMakeSize(4, 0)];
        [self setAllowsMultipleSelection:YES];
        [self setVerticalMotionCanBeginDrag:YES];
        [self setAutoresizesAllColumnsToFit:YES];
        [self setTarget:self];
        [self setDoubleAction:@selector(_open:)];
    }
    return self;
}

- (void)_open:(id)sender {
    if ([self selectedRow] >= 0 && [[self delegate] respondsToSelector:@selector(outlineViewOpens:)])
        [(id)[self delegate] outlineViewOpens:self];
}

// The one pressed is dragged, also when it was not selected before.
- (void)mouseDown:(NSEvent *)event {
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger row = [self rowAtPoint:point];
    NSUInteger keys = NSShiftKeyMask | NSControlKeyMask | NSAlternateKeyMask | NSCommandKeyMask;
    if (row >= 0 && [event clickCount] == 1 && !([event modifierFlags] & keys) && ![self isRowSelected:row]
        && point.x > ([self levelForRow:row] + 1) * [self indentationPerLevel])
        [self selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [super mouseDown:event];
}

- (void)keyDown:(NSEvent *)event {
    unichar key = [[event characters] length] ? [[event characters] characterAtIndex:0] : 0;
    if (key == NSCarriageReturnCharacter || key == NSEnterCharacter) [self _open:nil];
    else if ((key == NSDeleteCharacter || key == NSDeleteFunctionKey || key == NSBackspaceCharacter)
             && [self selectedRow] >= 0 && [[self delegate] respondsToSelector:@selector(outlineViewDeletes:)])
        [(id)[self delegate] outlineViewDeletes:self];
    else if (key == NSRightArrowFunctionKey) [self expandItem:[self selectedItem]];
    else if (key == NSLeftArrowFunctionKey) [self collapseItem:[self selectedItem]];
    else [super keyDown:event];
}

- (id)selectedItem { return [self selectedRow] < 0 ? nil : [self itemAtRow:[self selectedRow]]; }

- (void)selectItem:(id)item {
    NSInteger row = item ? [self rowForItem:item] : -1;
    if (row < 0) { [self deselectAll:nil]; return; }
    [self selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [self scrollRowToVisible:row];
}

- (NSDragOperation)draggingSourceOperationMaskForLocal:(BOOL)local {
    return local ? NSDragOperationMove | NSDragOperationCopy : NSDragOperationCopy | NSDragOperationLink;
}

@end
