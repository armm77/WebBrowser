/*
   Project: WebBrowser
   Module:  WBBookmarksController

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBBookmarksController.h"
#import "WBAddressWell.h"
#import "WBController.h"
#import "WBInspector.h"
#import "WBOutlineView.h"

static NSString *const WBBookmarkType = @"WBBookmarkPboardType";

@implementation WBBookmarksController {
    NSArray *_dragged;
    BOOL _loading;
}

+ (WBBookmarksController *)sharedController {
    static WBBookmarksController *controller;
    if (!controller) controller = [[WBBookmarksController alloc] init];
    return controller;
}

- (void)_load {
    if (window || ![NSBundle loadNibNamed:@"Bookmarks" owner:self]) return;
    [window setReleasedWhenClosed:NO];
    [window setDelegate:self];
    [window setMinSize:NSMakeSize(180, 240)];
    if (![window setFrameUsingName:@"Bookmarks"]) {
        NSRect screen = [[window screen] visibleFrame];
        [window setFrameTopLeftPoint:NSMakePoint(NSMinX(screen) + 120, NSMaxY(screen) - 60)];
    }
    [window setFrameAutosaveName:@"Bookmarks"];
    NSColor *paper = [NSColor colorWithCalibratedRed:.89 green:.87 blue:.78 alpha:1];
    [outlineView setBackgroundColor:paper];
    [[outlineView enclosingScrollView] setBackgroundColor:paper];
    [outlineView setDataSource:self];
    [outlineView setDelegate:self];
    [outlineView registerForDraggedTypes:@[ WBBookmarkType, NSURLPboardType, NSStringPboardType ]];
    [noteText setDelegate:self];
    [noteText setRichText:NO];
    [addressWell setTarget:self];
    [addressWell setAction:@selector(takeAddressFromWell:)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_changed:)
                                                 name:WBBookmarksDidChange object:nil];
    [self _changed:nil];
}

- (void)showWindow:(id)sender {
    [self _load];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:outlineView];
}

- (NSWindow *)window { return window; }
- (WBBookmark *)selected { return [outlineView numberOfSelectedRows] == 1 ? [outlineView selectedItem] : nil; }

- (WBBookmark *)_root { return [[WBBookmarks sharedBookmarks] root]; }

// Those selected, without the ones that are inside others.
- (NSArray *)_selection {
    NSMutableArray *items = [NSMutableArray array];
    NSIndexSet *rows = [outlineView selectedRowIndexes];
    for (NSUInteger row = [rows firstIndex]; row != NSNotFound; row = [rows indexGreaterThanIndex:row]) {
        WBBookmark *item = [outlineView itemAtRow:row];
        BOOL inside = NO;
        for (WBBookmark *other in items) if ([item isInside:other]) inside = YES;
        if (!inside) [items addObject:item];
    }
    return items;
}

// Those selected and all in them; without a selection, all.
- (NSArray *)_under {
    NSMutableArray *all = [NSMutableArray array];
    NSArray *selection = [self _selection];
    for (WBBookmark *item in [selection count] ? selection : [[self _root] children])
        [all addObjectsFromArray:[item all]];
    return all;
}

// MARK: - What is seen

- (void)_open:(WBBookmark *)group {
    for (WBBookmark *item in [group children])
        if ([[item children] count] && [item isOpen]) {
            [outlineView expandItem:item];
            [self _open:item];
        }
}

- (void)_changed:(NSNotification *)notification {
    // While a title or a note is being written the list only has to be drawn.
    if ([outlineView editedRow] >= 0) return;
    NSArray *selected = [self _selection];
    _loading = YES;
    [outlineView reloadData];
    [self _open:[self _root]];
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    for (WBBookmark *item in selected) {
        NSInteger row = [outlineView rowForItem:item];
        if (row >= 0) [rows addIndex:row];
    }
    [outlineView selectRowIndexes:rows byExtendingSelection:NO];
    _loading = NO;
    int changes = 0, dead = 0;
    for (WBBookmark *item in [[self _root] all]) {
        if ([item hasChanged]) changes++;
        if ([item isUnreachable]) dead++;
    }
    // How many there are of each; without any the button is not seen.
    [newButton setTitle:[NSString stringWithFormat:@"%d", changes]];
    [newButton setTransparent:NO];
    [newButton setHidden:!changes];
    [newButton setEnabled:changes > 0];
    [unreachableButton setTitle:[NSString stringWithFormat:@"%d", dead]];
    [unreachableButton setTransparent:NO];
    [unreachableButton setHidden:!dead];
    [unreachableButton setEnabled:dead > 0];
    [self _showSelected];
}

- (void)_showSelected {
    WBBookmark *item = [self selected];
    NSString *note = [item note] ?: @"";
    if (![[noteText string] isEqualToString:note]) [noteText setString:note];
    [noteText setEditable:item != nil];
    [addressWell setAddress:[item address]];
    [addressWell setTitle:[item title]];
    [[WBInspector sharedInspector] update];
}

- (void)textDidChange:(NSNotification *)notification {
    [[self selected] setNote:[noteText string]];
    [[WBBookmarks sharedBookmarks] changed];
}

- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item {
    return [[(WBBookmark *)item ?: [self _root] children] count];
}

- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item {
    return [(WBBookmark *)item ?: [self _root] children][index];
}

- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item { return [[(WBBookmark *)item children] count] > 0; }

- (id)outlineView:(NSOutlineView *)view objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item {
    return [(WBBookmark *)item title];
}

- (void)outlineView:(NSOutlineView *)view setObjectValue:(id)value forTableColumn:(NSTableColumn *)column byItem:(id)item {
    if (![value length] || [value isEqualToString:[(WBBookmark *)item title]]) return;
    [(WBBookmark *)item setTitle:value];
    [[WBBookmarks sharedBookmarks] performSelector:@selector(changed) withObject:nil afterDelay:0];
}

- (void)outlineView:(NSOutlineView *)view willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)column item:(id)item {
    WBBookmark *bookmark = item;
    [cell setFont:[bookmark hasChanged] ? [NSFont boldSystemFontOfSize:12] : [NSFont systemFontOfSize:12]];
    [cell setTextColor:[bookmark isUnreachable] ? [NSColor darkGrayColor] : [NSColor blackColor]];
}

// A double click opens it: the name is changed in the inspector.
- (BOOL)outlineView:(NSOutlineView *)view shouldEditTableColumn:(NSTableColumn *)column item:(id)item { return NO; }

- (void)outlineViewSelectionDidChange:(NSNotification *)notification { if (!_loading) [self _showSelected]; }
- (void)outlineViewItemDidExpand:(NSNotification *)notification { [self _item:notification isOpen:YES]; }
- (void)outlineViewItemDidCollapse:(NSNotification *)notification { [self _item:notification isOpen:NO]; }

- (void)_item:(NSNotification *)notification isOpen:(BOOL)open {
    if (_loading) return;
    [(WBBookmark *)[[notification userInfo] objectForKey:@"NSObject"] setIsOpen:open];
    [[WBBookmarks sharedBookmarks] performSelector:@selector(changed) withObject:nil afterDelay:0];
}

- (void)outlineViewOpens:(WBOutlineView *)view {
    WBBookmark *item = [view selectedItem];
    if (![[item address] length]) {
        if ([view isItemExpanded:item]) [view collapseItem:item];
        else [view expandItem:item];
        return;
    }
    if ([item hasChanged]) { [item setHasChanged:NO]; [[WBBookmarks sharedBookmarks] changed]; }
    [[WBController sharedController] openFromList:[item address]];
}

- (void)outlineViewDeletes:(WBOutlineView *)view { [self removeItem:nil]; }

// MARK: - Dragging

- (BOOL)outlineView:(NSOutlineView *)view writeItems:(NSArray *)items toPasteboard:(NSPasteboard *)board {
    _dragged = [items copy];
    WBBookmark *first = items[0];
    NSURL *url = [[first address] length] ? [NSURL URLWithString:[first address]] : nil;
    NSMutableArray *types = [NSMutableArray arrayWithObject:WBBookmarkType];
    if (url) [types addObjectsFromArray:@[ NSURLPboardType, NSStringPboardType ]];
    [board declareTypes:types owner:nil];
    [board setString:@"" forType:WBBookmarkType];
    if (url) {
        [url writeToPasteboard:board];
        [board setString:[first address] forType:NSStringPboardType];
    }
    return YES;
}

- (NSDragOperation)outlineView:(NSOutlineView *)view validateDrop:(id<NSDraggingInfo>)info proposedItem:(id)item
            proposedChildIndex:(NSInteger)index {
    if ([info draggingSource] != view) return NSDragOperationCopy;
    for (WBBookmark *dragged in _dragged) if (item && [item isInside:dragged]) return NSDragOperationNone;
    return NSDragOperationMove;
}

- (BOOL)outlineView:(NSOutlineView *)view acceptDrop:(id<NSDraggingInfo>)info item:(id)item childIndex:(NSInteger)index {
    WBBookmarks *bookmarks = [WBBookmarks sharedBookmarks];
    WBBookmark *group = item ?: [self _root];
    if (item) [group setIsOpen:YES];
    if ([info draggingSource] == view) {
        NSArray *dragged = _dragged;
        _dragged = nil;
        for (WBBookmark *one in dragged) {
            if ([group isInside:one]) continue;
            // Those before it in the same group leave their place.
            NSUInteger was = [one parent] == group ? [[group children] indexOfObjectIdenticalTo:one] : NSNotFound;
            if (was != NSNotFound && index >= 0 && was < (NSUInteger)index) index--;
            [bookmarks remove:one];
            [bookmarks insert:one in:group at:index];
            if (index >= 0) index++;
            [outlineView selectItem:one];
        }
        return YES;
    }
    NSPasteboard *board = [info draggingPasteboard];
    NSString *address = [[NSURL URLFromPasteboard:board] absoluteString] ?: [board stringForType:NSStringPboardType];
    if (![address length]) return NO;
    id source = [info draggingSource];
    NSString *title = [source isKindOfClass:[WBAddressWell class]] ? [source title] : nil;
    [bookmarks insert:[WBBookmark bookmark:address title:title] in:group at:index];
    return YES;
}

// MARK: - Actions

- (void)add:(NSString *)address title:(NSString *)title {
    [self _load];
    [window orderFront:nil];
    WBBookmark *item = [WBBookmark bookmark:address title:title];
    [[WBBookmarks sharedBookmarks] insert:item in:nil at:-1];
    [outlineView selectItem:item];
}

- (void)takeAddressFromWell:(id)sender { [self add:[sender address] title:nil]; }
- (void)showInspectorPanel:(id)sender { [[WBInspector sharedInspector] showPanel:sender]; }

- (void)insertItem:(id)sender {
    WBBookmark *item = [WBBookmark bookmark:@"" title:@"New Bookmark"], *here = [self selected];
    WBBookmark *group = [here parent];
    [[WBBookmarks sharedBookmarks] insert:item in:group
        at:here ? (NSInteger)[[group children] indexOfObjectIdenticalTo:here] + 1 : -1];
    [outlineView selectItem:item];
    [[WBInspector sharedInspector] showPanel:nil];
}

- (void)removeItem:(id)sender {
    NSArray *items = [self _selection];
    NSUInteger inside = 0;
    for (WBBookmark *item in items) inside += [[item all] count];
    if (inside > [items count] && NSRunAlertPanel(@"Delete", @"%d bookmarks will be deleted.", @"Delete", @"Cancel",
                                                  nil, (int)inside) != NSAlertDefaultReturn) return;
    NSInteger row = [outlineView selectedRow];
    [outlineView deselectAll:nil];
    for (WBBookmark *item in items) [[WBBookmarks sharedBookmarks] remove:item];
    row = MIN(row, [outlineView numberOfRows] - 1);
    if (row >= 0) [outlineView selectItem:[outlineView itemAtRow:row]];
}

- (void)delete:(id)sender { [self removeItem:sender]; }

- (void)copy:(id)sender {
    NSArray *items = [self _selection];
    if ([items count]) [self outlineView:outlineView writeItems:items toPasteboard:[NSPasteboard generalPasteboard]];
}

- (void)_groups:(NSArray *)items open:(BOOL)open {
    for (WBBookmark *item in items) if ([[item children] count]) [item setIsOpen:open];
    [[WBBookmarks sharedBookmarks] changed];
}

- (void)expandAll:(id)sender { [self _groups:[[self _root] all] open:YES]; }
- (void)contractAll:(id)sender { [self _groups:[[self _root] all] open:NO]; }
- (void)expandSelection:(id)sender { [self _groups:[self _under] open:YES]; }
- (void)contractSelection:(id)sender { [self _groups:[self _under] open:NO]; }

- (void)checkUnderSelection:(id)sender { [[WBBookmarks sharedBookmarks] check:[self _under]]; }

- (void)markAsReadUnderSelection:(id)sender {
    for (WBBookmark *item in [self _under]) [item setHasChanged:NO];
    [[WBBookmarks sharedBookmarks] changed];
}

- (void)markAsAliveUnderSelection:(id)sender {
    for (WBBookmark *item in [self _under]) [item setIsUnreachable:NO];
    [[WBBookmarks sharedBookmarks] changed];
}

- (void)deleteDeadUnderSelection:(id)sender {
    NSMutableArray *dead = [NSMutableArray array];
    // One that holds others stays.
    for (WBBookmark *item in [self _under]) if ([item isUnreachable] && ![[item children] count]) [dead addObject:item];
    if (![dead count]) return;
    if (NSRunAlertPanel(@"Delete", @"%d bookmarks that were not reached will be deleted.", @"Delete", @"Cancel", nil,
                        (int)[dead count]) != NSAlertDefaultReturn) return;
    for (WBBookmark *item in dead) [[WBBookmarks sharedBookmarks] remove:item];
}

- (void)_next:(BOOL (^)(WBBookmark *))wanted {
    NSArray *all = [[self _root] all];
    WBBookmark *here = [outlineView selectedItem];
    NSUInteger from = here ? [all indexOfObjectIdenticalTo:here] : 0;
    if (from == NSNotFound) from = 0;
    for (NSUInteger i = 1; i <= [all count]; i++) {
        WBBookmark *item = all[(from + i) % [all count]];
        if (!wanted(item)) continue;
        for (WBBookmark *group = [item parent]; group; group = [group parent]) [group setIsOpen:YES];
        [self _changed:nil];
        [outlineView selectItem:item];
        return;
    }
}

- (void)nextNewBookmark:(id)sender { [self _next:^BOOL(WBBookmark *item) { return [item hasChanged]; }]; }
- (void)nextUnreachableBookmark:(id)sender { [self _next:^BOOL(WBBookmark *item) { return [item isUnreachable]; }]; }

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if ([NSApp modalWindow]) return NO;
    SEL action = [item action];
    if (sel_isEqual(action, @selector(removeItem:)) || sel_isEqual(action, @selector(delete:)) || sel_isEqual(action, @selector(copy:))
        || sel_isEqual(action, @selector(expandSelection:)) || sel_isEqual(action, @selector(contractSelection:)))
        return [outlineView numberOfSelectedRows] > 0;
    return YES;
}

@end
