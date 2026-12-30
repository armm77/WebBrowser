/*
   Project: WebBrowser
   Module:  WBHistoryController

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBHistoryController.h"
#import "WBBrowser.h"
#import "WBController.h"
#import "WBHistory.h"
#import "WBOutlineView.h"

// A day or a site, with its visits.
@interface WBHistoryGroup : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic) NSMutableArray *visits;
@end

@implementation WBHistoryGroup
@end

@implementation WBHistoryController {
    WBHistoryKind _kind;
    NSArray *_items;
    NSMutableSet *_open;
}

static WBHistoryController *WBLists[3];

+ (void)show:(WBHistoryKind)kind {
    if (!WBLists[kind]) WBLists[kind] = [[WBHistoryController alloc] initWithKind:kind];
    [WBLists[kind] _update:nil];
    [[WBLists[kind] _window] makeKeyAndOrderFront:nil];
}

- (NSWindow *)_window { return [outlineView window]; }

- (instancetype)initWithKind:(WBHistoryKind)kind {
    if (!(self = [super init])) return nil;
    _kind = kind;
    _open = [NSMutableSet set];
    if (![NSBundle loadNibNamed:@"History" owner:self]) return nil;
    NSArray *titles = @[ @"History by Day", @"History by Site", @"History of This Window" ];
    [[self _window] setReleasedWhenClosed:NO];
    [[self _window] setTitle:titles[kind]];
    [[self _window] setMinSize:NSMakeSize(200, 120)];
    [[self _window] setDelegate:self];
    [[self _window] setFrameAutosaveName:titles[kind]];
    [outlineView setBackgroundColor:[NSColor controlBackgroundColor]];
    [outlineView setDataSource:self];
    [outlineView setDelegate:self];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(_later:) name:@"WBHistoryChanged" object:nil];
    [center addObserver:self selector:@selector(_later:) name:NSUserDefaultsDidChangeNotification object:nil];
    if (kind == WBHistoryOfWindow)
        [center addObserver:self selector:@selector(_later:) name:NSWindowDidBecomeMainNotification object:nil];
    return self;
}

- (void)_later:(NSNotification *)notification {
    if (![[self _window] isVisible]) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_update:) object:nil];
    [self performSelector:@selector(_update:) withObject:nil afterDelay:.2];
}

static NSString *WBDay(NSDate *date) {
    NSCalendarDate *day = [date dateWithCalendarFormat:nil timeZone:nil], *today = [NSCalendarDate calendarDate];
    NSInteger ago = [today dayOfCommonEra] - [day dayOfCommonEra];
    return ago <= 0 ? @"Today" : ago == 1 ? @"Yesterday"
        : [day descriptionWithCalendarFormat:ago < 7 ? @"%A" : @"%A %e %B %Y"];
}

- (void)_update:(id)sender {
    if (_kind == WBHistoryOfWindow) _items = [[[[WBController sharedController] currentBrowser] trail] copy] ?: @[];
    else {
        NSMutableArray *groups = [NSMutableArray array];
        NSMutableDictionary *named = [NSMutableDictionary dictionary];
        for (NSDictionary *visit in [[WBHistory sharedHistory] visits]) {
            NSString *name = _kind == WBHistoryByDay ? WBDay(visit[@"date"])
                : [[NSURL URLWithString:visit[@"address"]] host] ?: @"file";
            WBHistoryGroup *group = named[name];
            if (!group) {
                group = named[name] = [[WBHistoryGroup alloc] init];
                [group setTitle:name];
                [group setVisits:[NSMutableArray array]];
                [groups addObject:group];
            }
            [[group visits] addObject:visit];
        }
        if (_kind == WBHistoryBySite) [groups sortUsingComparator:^(WBHistoryGroup *a, WBHistoryGroup *b) {
            return [[a title] caseInsensitiveCompare:[b title]]; }];
        _items = groups;
        if (_kind == WBHistoryByDay && ![_open count] && [groups count]) [_open addObject:[groups[0] title]];
    }
    [outlineView reloadData];
    for (WBHistoryGroup *group in _items)
        if ([group isKindOfClass:[WBHistoryGroup class]] && [_open containsObject:[group title]]) [outlineView expandItem:group];
}

- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item {
    return item ? [[(WBHistoryGroup *)item visits] count] : [_items count];
}

- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item {
    return item ? [(WBHistoryGroup *)item visits][index] : _items[index];
}

- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item { return [item isKindOfClass:[WBHistoryGroup class]]; }

- (id)outlineView:(NSOutlineView *)view objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item {
    if ([item isKindOfClass:[WBHistoryGroup class]]) return [(WBHistoryGroup *)item title];
    NSString *title = item[@"title"];
    BOOL titles = [[NSUserDefaults standardUserDefaults] boolForKey:@"HistoryTitles"];
    return titles && [title length] ? title : item[@"address"];
}

- (BOOL)outlineView:(NSOutlineView *)view shouldEditTableColumn:(NSTableColumn *)column item:(id)item { return NO; }

- (void)outlineViewItemDidExpand:(NSNotification *)notification {
    [_open addObject:[(WBHistoryGroup *)[[notification userInfo] objectForKey:@"NSObject"] title]];
}

- (void)outlineViewItemDidCollapse:(NSNotification *)notification {
    [_open removeObject:[(WBHistoryGroup *)[[notification userInfo] objectForKey:@"NSObject"] title]];
}

- (void)outlineViewOpens:(WBOutlineView *)view {
    id item = [view selectedItem];
    if (![item isKindOfClass:[WBHistoryGroup class]]) [[WBController sharedController] openFromList:item[@"address"]];
    else if ([view isItemExpanded:item]) [view collapseItem:item];
    else [view expandItem:item];
}

- (NSArray *)_selected {
    NSMutableArray *visits = [NSMutableArray array];
    NSIndexSet *rows = [outlineView selectedRowIndexes];
    for (NSUInteger row = [rows firstIndex]; row != NSNotFound; row = [rows indexGreaterThanIndex:row]) {
        id item = [outlineView itemAtRow:row];
        if ([item isKindOfClass:[WBHistoryGroup class]]) [visits addObjectsFromArray:[(WBHistoryGroup *)item visits]];
        else [visits addObject:item];
    }
    return visits;
}

- (void)outlineViewDeletes:(WBOutlineView *)view { [self delete:nil]; }

- (void)delete:(id)sender {
    if (_kind == WBHistoryOfWindow) return;
    NSArray *visits = [self _selected];
    [outlineView deselectAll:nil];
    [[WBHistory sharedHistory] remove:visits];
}

- (BOOL)outlineView:(NSOutlineView *)view writeItems:(NSArray *)items toPasteboard:(NSPasteboard *)board {
    if ([items[0] isKindOfClass:[WBHistoryGroup class]]) return NO;
    NSURL *url = [NSURL URLWithString:items[0][@"address"]];
    [board declareTypes:@[ NSURLPboardType, NSStringPboardType ] owner:nil];
    [url writeToPasteboard:board];
    [board setString:items[0][@"address"] forType:NSStringPboardType];
    return YES;
}

- (void)copy:(id)sender {
    NSMutableArray *addresses = [NSMutableArray array];
    for (NSDictionary *visit in [self _selected]) [addresses addObject:visit[@"address"]];
    if (![addresses count]) return;
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board declareTypes:@[ NSStringPboardType ] owner:nil];
    [board setString:[addresses componentsJoinedByString:@"\n"] forType:NSStringPboardType];
}

@end
