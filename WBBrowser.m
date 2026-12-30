/*
   Project: WebBrowser
   Module:  WBBrowser

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBBrowser.h"
#import "WBAddressWell.h"
#import "WBBookmarksController.h"
#import "WBController.h"
#import "WBHistory.h"
#import "WBInspector.h"
#import "WBSourceWindow.h"

@implementation WBBrowser {
    NSMutableArray *_pages, *_trail;
    WBPage *_page;
    BOOL _private, _completing, _deleting;
    NSString *_visited, *_saveTo, *_typed;
}

static NSMutableArray *WBBrowsers;

- (instancetype)initPrivate:(BOOL)private {
    if ((self = [super init])) {
        _private = private;
        _pages = [NSMutableArray array];
        _trail = [NSMutableArray array];
        if (![NSBundle loadNibNamed:@"BrowserWindow" owner:self]) return nil;
        if (!WBBrowsers) WBBrowsers = [NSMutableArray array];
        // The first takes the place of the last time; the rest, one beside another.
        NSWindow *last = [[WBBrowsers lastObject] window];
        [window setReleasedWhenClosed:NO];
        if (last) {
            [window setFrame:[last frame] display:NO];
            [window setFrameTopLeftPoint:NSMakePoint(NSMinX([last frame]) + 24, NSMaxY([last frame]) - 24)];
        } else if (![window setFrameUsingName:@"Browser"]) {
            NSRect screen = [[window screen] visibleFrame];
            [window setContentSize:NSMakeSize(MIN(900, NSWidth(screen) - 80), MIN(680, NSHeight(screen) - 80))];
            [window center];
        }
        [window setMinSize:NSMakeSize(664, 320)];
        [WBBrowsers addObject:self];
        [window setDelegate:self];
        [pagesView setTarget:self];
        [addressField setTarget:self];
        [addressField setAction:@selector(takeAddress:)];
        [[addressField cell] setSendsActionOnEndEditing:NO];
        [addressField setDelegate:self];
        [addressField setUsesDataSource:YES];
        [addressField setDataSource:self];
        [self _update];
        [window makeKeyAndOrderFront:nil];
    }
    return self;
}

+ (NSArray *)allPages {
    NSMutableArray *all = [NSMutableArray array];
    for (WBBrowser *browser in WBBrowsers) [all addObjectsFromArray:browser->_pages];
    return all;
}

- (NSWindow *)window { return window; }
- (WBPage *)page { return _page; }
- (NSArray *)trail { return _trail; }

// MARK: - Pages

- (WBPage *)addPage:(WBPage *)page select:(BOOL)select {
    [page setOwner:self];
    NSUInteger here = _page ? [_pages indexOfObjectIdenticalTo:_page] : NSNotFound;
    [_pages insertObject:page atIndex:here == NSNotFound ? [_pages count] : here + 1];
    if (select || !_page) [self _select:page];
    else [pagesView showPage:_page of:_pages];
    return page;
}

- (void)_select:(WBPage *)page {
    _page = page;
    [pagesView showPage:page of:_pages];
    _visited = [page address];
    [self _update];
}

- (void)load:(NSString *)address {
    if (!_page) [self addPage:[[WBPage alloc] initPrivate:_private] select:YES];
    [_page load:address];
    [self _update];
    [window makeFirstResponder:[_page view]];
}

- (void)_close:(WBPage *)page {
    if (![_pages containsObject:page]) return;
    if ([_pages count] == 1) { [window performClose:nil]; return; }
    NSUInteger index = [_pages indexOfObjectIdenticalTo:page];
    [_pages removeObjectAtIndex:index];
    if (page == _page) [self _select:_pages[MIN(index, [_pages count] - 1)]];
    else [pagesView showPage:_page of:_pages];
    [[page view] removeFromSuperview];
    [page close];
}

- (void)pageArea:(WBPageArea *)area selects:(NSUInteger)index { [self _select:_pages[index]]; }
- (void)pageArea:(WBPageArea *)area closes:(NSUInteger)index { [self _close:_pages[index]]; }

- (void)windowWillClose:(NSNotification *)notification {
    if ([WBBrowsers count] == 1) [window saveFrameUsingName:@"Browser"];
    for (WBPage *page in _pages) [page close];
    [_pages removeAllObjects];
    _page = nil;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [window setDelegate:nil];
    // Its window is still closing.
    [WBBrowsers performSelector:@selector(removeObject:) withObject:self afterDelay:0];
}

- (void)windowDidResize:(NSNotification *)notification { [window saveFrameUsingName:@"Browser"]; }
- (void)windowDidMove:(NSNotification *)notification { [window saveFrameUsingName:@"Browser"]; }

// MARK: - What is seen

- (BOOL)_isEditing {
    id text = [window firstResponder];
    return [text isKindOfClass:[NSText class]] && [text delegate] == addressField;
}

- (void)_update {
    NSString *address = [_page address] ?: @"";
    if ([address isEqualToString:[WBController startPage]]) address = @"";
    NSString *title = [[_page title] length] ? [_page title] : [address length] ? address : @"WebBrowser";
    if (![[window title] isEqualToString:title]) [window setTitle:title];
    // Not under the fingers of who writes.
    if (![self _isEditing] && ![[addressField stringValue] isEqualToString:address])
        [addressField setStringValue:address];
    [addressWell setAddress:address];
    [addressWell setTitle:title];
    BOOL secure = [address hasPrefix:@"https:"] && [[_page security] isEqualToString:@"good"];
    if ([addressWell secure] != secure) [addressWell setSecure:secure];
    [backButton setEnabled:[_page canGoBack]];
    [forwardButton setEnabled:[_page canGoForward]];
    [stopButton setEnabled:[_page isLoading]];
    [pagesView update];
    [[WBInspector sharedInspector] update];
}

// A page may change its title after it is loaded.
- (void)_visit:(WBPage *)page {
    if ([[_trail lastObject][@"address"] isEqualToString:[page address]]) [_trail removeLastObject];
    [_trail addObject:@{ @"address" : [page address], @"title" : [page title] ?: @"", @"date" : [NSDate date] }];
    if ([page isPrivate]) [[NSNotificationCenter defaultCenter] postNotificationName:@"WBHistoryChanged" object:self];
    else [[WBHistory sharedHistory] visit:[page address] title:[page title]];
}

// A moment later: the address of the next page comes before its load starts.
- (void)_arrived:(WBPage *)page {
    if ([page isLoading] || [page hasEnded] || [page isMissing] || [page progress] < 1
        || [[page address] isEqualToString:[WBController startPage]]) return;
    NSString *visit = [NSString stringWithFormat:@"%@\n%@", [page address], [page title]];
    if (![visit isEqualToString:_visited]) [self _visit:page];
    _visited = visit;
}

- (void)pageChanged:(WBPage *)page {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_arrived:) object:page];
    [self performSelector:@selector(_arrived:) withObject:page afterDelay:.3];
    if (page == _page) [self _update];
    else [pagesView update];
}

- (void)page:(WBPage *)page opens:(NSString *)address {
    WBPage *made = [self addPage:[[WBPage alloc] initPrivate:[page isPrivate]] select:NO];
    [made load:address];
}

- (void)page:(WBPage *)page made:(int)number {
    [self addPage:[[WBPage alloc] initWithNumber:number private:[page isPrivate]] select:YES];
}

- (void)pageWantsToClose:(WBPage *)page { [self _close:page]; }
- (void)page:(WBPage *)page found:(NSUInteger)count { [[WBController sharedController] found:count]; }

- (NSString *)textForPage:(WBPage *)page message:(NSString *)message initial:(NSString *)initial {
    return [[WBController sharedController] textForMessage:message
        title:[[NSURL URLWithString:[page address]] host] ?: @"" initial:initial];
}

// MARK: - The address

- (void)selectAddress:(id)sender {
    [window makeKeyAndOrderFront:nil];
    [addressField selectText:nil];
}

- (void)takeAddress:(id)sender {
    NSString *typed = [[addressField stringValue]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([typed length]) [self load:[WBController addressFrom:typed]];
}

- (void)takeAddressFromWell:(id)sender { [self load:[WBController addressFrom:[sender address]]]; }

// Those of this window or those of all.
- (NSArray *)_offered {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"HistoryOfWindow"]) return [[WBHistory sharedHistory] visits];
    NSMutableArray *offered = [NSMutableArray array];
    for (NSDictionary *visit in [_trail reverseObjectEnumerator])
        if (![[offered valueForKey:@"address"] containsObject:visit[@"address"]]) [offered addObject:visit];
    return offered;
}

- (void)comboBoxWillPopUp:(NSNotification *)notification {
    NSInteger lines = [[NSUserDefaults standardUserDefaults] integerForKey:@"HistoryLines"];
    [addressField setNumberOfVisibleItems:MAX(1, MIN(lines, [self numberOfItemsInComboBox:addressField]))];
}

- (NSInteger)numberOfItemsInComboBox:(NSComboBox *)box { return MIN(100, [[self _offered] count]); }

- (id)comboBox:(NSComboBox *)box objectValueForItemAtIndex:(NSInteger)index {
    NSArray *visits = [self _offered];
    return index >= 0 && index < (NSInteger)[visits count] ? visits[index][@"address"] : @"";
}

- (void)comboBoxSelectionDidChange:(NSNotification *)notification {
    NSInteger index = [addressField indexOfSelectedItem];
    NSArray *visits = [self _offered];
    if (index >= 0 && index < (NSInteger)[visits count])
        [self performSelector:@selector(load:) withObject:visits[index][@"address"] afterDelay:0];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)text doCommandBySelector:(SEL)command {
    // GNUstep gives Escape the name of the other one.
    if (sel_isEqual(command, @selector(cancelOperation:)) || sel_isEqual(command, @selector(complete:))) {
        [window makeFirstResponder:[_page view]];
        [self _update];
        return YES;
    }
    // What was just erased is not put again.
    _deleting = sel_isEqual(command, @selector(deleteBackward:)) || sel_isEqual(command, @selector(deleteForward:));
    return NO;
}

- (void)controlTextDidChange:(NSNotification *)notification {
    NSText *text = [[notification userInfo] objectForKey:@"NSFieldEditor"];
    BOOL deleting = _deleting;
    _deleting = NO;
    if (_completing || deleting) return;
    NSString *typed = [text string];
    if ([text selectedRange].location != [typed length]) return;
    // The text view has not finished with this key: its cursor is still to be moved.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_complete:) object:nil];
    _typed = [typed copy];
    [self performSelector:@selector(_complete:) withObject:nil afterDelay:0];
}

- (void)_complete:(id)sender {
    NSText *text = (NSText *)[window firstResponder];
    if (![self _isEditing] || ![[text string] isEqualToString:_typed]) return;
    NSString *whole = [[WBHistory sharedHistory] completionOf:_typed];
    if ([whole length] <= [_typed length]) return;
    _completing = YES;
    [text setString:whole];
    [text setSelectedRange:NSMakeRange([_typed length], [whole length] - [_typed length])];
    _completing = NO;
}

// MARK: - Actions

- (void)goBack:(id)sender { [_page order:@"back" with:nil]; }
- (void)goForth:(id)sender { [_page order:@"forward" with:nil]; }
- (void)goHome:(id)sender { [self load:[WBController homePage]]; }
- (void)stopLoad:(id)sender { [_page order:@"stop" with:nil]; }

- (void)reload:(id)sender {
    if ([_page hasEnded]) [_page load:[_page address]];
    else [_page order:[[NSApp currentEvent] modifierFlags] & NSShiftKeyMask ? @"refetch" : @"reload" with:nil];
}

- (void)newPage:(id)sender {
    [self addPage:[[WBPage alloc] initPrivate:_private] select:YES];
    [_page load:[WBController startPage]];
    [self _update];
    [self selectAddress:nil];
}

- (void)closePage:(id)sender { [self _close:_page]; }

- (void)_step:(NSInteger)step {
    NSInteger count = [_pages count], index = [_pages indexOfObjectIdenticalTo:_page];
    if (count > 1) [self _select:_pages[(index + step + count) % count]];
}

- (void)selectNextPage:(id)sender { [self _step:1]; }
- (void)selectPreviousPage:(id)sender { [self _step:-1]; }

- (void)makeLarger:(id)sender { [_page setZoom:MIN(5, [_page zoom] * 1.15)]; }
- (void)makeSmaller:(id)sender { [_page setZoom:MAX(.25, [_page zoom] / 1.15)]; }
- (void)makeNormalSize:(id)sender { [_page setZoom:1]; }

- (NSString *)_temporaryFile:(NSString *)extension {
    return [[NSTemporaryDirectory() stringByAppendingPathComponent:[[NSProcessInfo processInfo] globallyUniqueString]]
        stringByAppendingPathExtension:extension];
}

- (void)addToBookmarks:(id)sender {
    if (![self _hasAddress]) return;
    [[WBBookmarksController sharedController] add:[_page address] title:[_page isMissing] ? nil : [_page title]];
}

- (BOOL)_hasAddress { return [[_page address] length] && ![[_page address] isEqualToString:[WBController startPage]]; }

- (void)viewSource:(id)sender { _saveTo = nil; [_page order:@"source" with:@[ [self _temporaryFile:@"html"] ]]; }

- (void)saveSourceTo:(id)sender {
    NSSavePanel *panel = [NSSavePanel savePanel];
    NSString *name = [[[NSURL URLWithString:[_page address]] path] lastPathComponent];
    if ([name length] < 2) name = @"index.html";
    if ([panel runModalForDirectory:nil file:name] != NSOKButton) return;
    _saveTo = [panel filename];
    [_page order:@"source" with:@[ [self _temporaryFile:@"html"] ]];
}

- (void)page:(WBPage *)page showsSource:(NSString *)path {
    NSString *to = _saveTo;
    _saveTo = nil;
    NSData *data = [path length] ? [NSData dataWithContentsOfFile:path] : nil;
    if ([path length]) [[NSFileManager defaultManager] removeFileAtPath:path handler:nil];
    if (!data) NSRunAlertPanel(@"Source", @"The source of this page could not be read.", @"OK", nil, nil);
    else if (!to) [WBSourceWindow showSource:data title:[page address]];
    else if (![data writeToFile:to atomically:YES])
        NSRunAlertPanel(@"Save", @"The source could not be saved in %@.", @"OK", nil, nil, to);
}

- (void)printDocument:(id)sender {
    NSPrintInfo *info = [NSPrintInfo sharedPrintInfo];
    NSSize paper = [info paperSize];
    NSMutableArray *parts = [NSMutableArray arrayWithObject:[self _temporaryFile:@"pdf"]];
    CGFloat sizes[] = { paper.width, paper.height, [info leftMargin], [info rightMargin], [info topMargin],
                        [info bottomMargin] };
    for (int i = 0; i < 6; i++) [parts addObject:[NSString stringWithFormat:@"%.1f", sizes[i]]];
    [_page order:@"print" with:parts];
}

- (void)page:(WBPage *)page printed:(NSString *)path error:(NSString *)error {
    if (![path length]) { NSRunAlertPanel(@"Print", @"The page could not be printed. %@", @"OK", nil, nil, error); return; }
    [[WBController sharedController] printFile:path title:[page title]];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if ([NSApp modalWindow]) return NO;
    SEL action = [item action];
    if (sel_isEqual(action, @selector(goBack:))) return [_page canGoBack];
    if (sel_isEqual(action, @selector(goForth:))) return [_page canGoForward];
    if (sel_isEqual(action, @selector(addToBookmarks:))) return [self _hasAddress];
    if (sel_isEqual(action, @selector(stopLoad:))) return [_page isLoading];
    if (sel_isEqual(action, @selector(selectNextPage:)) || sel_isEqual(action, @selector(selectPreviousPage:))) return [_pages count] > 1;
    return YES;
}

@end
