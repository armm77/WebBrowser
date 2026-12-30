/*
   Project: WebBrowser
   Module:  WBPreferences

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBPreferences.h"
#import "WBAddressWell.h"
#import "WBBookmarks.h"
#import "WBBrowser.h"
#import "WBController.h"
#import "WBDownloads.h"
#import "WBEngine.h"
#import "WBFilter.h"
#import "WBHistory.h"

static NSUserDefaults *WBDefaults(void) { return [NSUserDefaults standardUserDefaults]; }

@implementation WBPreferences {
    NSArray *_panes;
    NSMutableDictionary *_loaded;
    WBPreferencePane *_pane;
}

+ (WBPreferences *)sharedPreferences {
    static WBPreferences *preferences;
    if (!preferences) preferences = [[WBPreferences alloc] init];
    return preferences;
}

+ (void)registerDefaults {
    [WBDefaults() registerDefaults:@{
        @"SearchAddress" : @"https://duckduckgo.com/?q=%@",
        @"ShowHomePage" : @YES,
        @"ShowBookmarks" : @NO,
        @"BookmarksOpenWindow" : @NO,
        @"NormalFont" : @"", @"NormalFontSize" : @16,
        @"FixedFont" : @"", @"FixedFontSize" : @13,
        @"LoadImages" : @YES,
        @"PlayMedia" : @NO,
        @"UseJavaScript" : @YES,
        @"HistoryTitles" : @YES,
        @"HistoryLines" : @15,
        @"HistoryOfWindow" : @NO,
        @"SaveHistory" : @YES,
        @"ForgetHistory" : @YES,
        @"HistoryDays" : @30,
        @"DownloadDirectory" : @"",
        @"AskForDownloads" : @NO,
        @"RefuseCookies" : @NO,
        @"RefuseForeignCookies" : @YES,
        @"HideAdvertisements" : @YES,
        @"AdvertisementSites" : @[],
        @"Identity" : @"WebBrowser",
        @"IdentitySites" : @{},
        @"Shortcuts" : @{ @"w" : @"https://en.wikipedia.org/wiki/Special:Search?search=%@" },
    }];
}

// The number of those that come out now and then: a site refuses what it believes old.
// Never beyond the real one: they come out faster than what is counted here.
static int WBVersion(int version, int days) {
    // That of the 29th of December of 2026.
    NSTimeInterval since = [[NSDate date] timeIntervalSinceReferenceDate] - 820195200;
    return version + MAX(0, (int)(since / (days * 86400.0)));
}

// How the engine says it to the sites; nothing is as it is.
static NSString *WBAgent(NSString *name) {
    if ([name isEqualToString:@"Firefox"]) {
        int version = WBVersion(160, 35);
        return [NSString stringWithFormat:@"Mozilla/5.0 (X11; Linux x86_64; rv:%d.0) Gecko/20100101 Firefox/%d.0", version, version];
    }
    if ([name isEqualToString:@"Chrome"])
        return [NSString stringWithFormat:@"Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) "
            @"Chrome/%d.0.0.0 Safari/537.36", WBVersion(158, 35)];
    if ([name isEqualToString:@"Safari"])
        return [NSString stringWithFormat:@"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
            @"(KHTML, like Gecko) Version/%d.0 Safari/605.1.15", WBVersion(26, 365)];
    return @"";
}

+ (void)apply {
    WBEngine *engine = [WBEngine sharedEngine];
    NSString *(^family)(NSString *, NSString *) = ^(NSString *key, NSString *usual) {
        NSString *name = [WBDefaults() stringForKey:key];
        return [name length] ? [[NSFont fontWithName:name size:12] familyName] ?: usual : usual;
    };
    [engine setOption:@"font" value:family(@"NormalFont", @"sans-serif")];
    [engine setOption:@"fixedfont" value:family(@"FixedFont", @"monospace")];
    NSDictionary *numbers = @{ @"fontsize" : @"NormalFontSize", @"fixedsize" : @"FixedFontSize",
        @"images" : @"LoadImages", @"autoplay" : @"PlayMedia", @"javascript" : @"UseJavaScript" };
    for (NSString *name in numbers)
        [engine setOption:name value:[NSString stringWithFormat:@"%d", (int)[WBDefaults() integerForKey:numbers[name]]]];
    [engine setOption:@"cookies" value:[WBDefaults() boolForKey:@"RefuseCookies"] ? @"none"
        : [WBDefaults() boolForKey:@"RefuseForeignCookies"] ? @"own" : @"all"];
    [engine setOption:@"agent" value:WBAgent([WBDefaults() stringForKey:@"Identity"])];
    NSMutableArray *lines = [NSMutableArray array];
    NSDictionary *sites = [WBDefaults() dictionaryForKey:@"IdentitySites"];
    for (NSString *site in sites) [lines addObject:[NSString stringWithFormat:@"%@ %@", site, WBAgent(sites[site])]];
    [engine setOption:@"agents" value:[lines componentsJoinedByString:@"\n"]];
    [[WBFilter sharedFilter] apply];
}

- (void)showPanel:(id)sender {
    if (!window) {
        _loaded = [NSMutableDictionary dictionary];
        _panes = @[
            @[ @"Home", @"HomePreferences", @"Home" ],
            @[ @"Fonts", @"FontPreferences", @"FontPreferences" ],
            @[ @"Pages", @"PagePreferences", @"HTMLPreferences" ],
            @[ @"Ads", @"FilterPreferences", @"ImagingPreferences" ],
            @[ @"Identity", @"IdentityPreferences", @"WebBrowser" ],
            @[ @"Cookies", @"CookiePreferences", @"CookiePreferences" ],
            @[ @"Downloads", @"DownloadPreferences", @"DownloadPreferences" ],
            @[ @"History", @"HistoryPreferences", @"HistoryPreferences" ],
            @[ @"Shortcuts", @"ShortcutPreferences", @"ShortcutPreferences" ],
        ];
        if (![NSBundle loadNibNamed:@"Preferences" owner:self]) return;
        [window setReleasedWhenClosed:NO];
        [window center];
        [window setFrameAutosaveName:@"PreferencesPanel"];
        [[paneMatrix cells] enumerateObjectsUsingBlock:^(id cell, NSUInteger i, BOOL *stop) {
            [cell setTitle:_panes[i][0]];
            [cell setImage:[NSImage imageNamed:_panes[i][2]]];
        }];
        [self _show];
    }
    [_pane show];
    [window makeKeyAndOrderFront:nil];
}

- (void)showPane:(id)sender { [self _show]; }

- (void)_show {
    NSInteger row = MAX(0, [paneMatrix selectedColumn]);
    // What is being written in the one that goes away counts.
    [window makeFirstResponder:nil];
    NSArray *what = _panes[row];
    WBPreferencePane *pane = _loaded[what[1]];
    if (!pane) pane = _loaded[what[1]] = [[WBPreferencePane alloc] initWithInterface:what[1]];
    _pane = pane;
    [box setTitle:what[0]];
    NSView *place = [box contentView], *view = [pane view];
    for (NSView *old in [[place subviews] copy]) [old removeFromSuperview];
    NSSize all = [place bounds].size, one = [view frame].size;
    [view setFrameOrigin:NSMakePoint(floor((all.width - one.width) / 2), floor((all.height - one.height) / 2))];
    [place addSubview:view];
    [place setNeedsDisplay:YES];
    [pane show];
}

- (void)restoreDefaults:(id)sender { [_pane restoreDefaults]; }

@end

// MARK: - The options

// The name of a site, of what was written.
static NSString *WBSite(NSString *typed) {
    typed = [[typed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    // Also a whole address, or what comes from the well of a page.
    NSRange scheme = [typed rangeOfString:@"://"];
    if (scheme.length) typed = [typed substringFromIndex:NSMaxRange(scheme)];
    typed = [typed componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:?# "]][0];
    if ([typed hasPrefix:@"www."]) typed = [typed substringFromIndex:4];
    return typed;
}

@implementation WBPreferencePane {
    NSMutableArray *_shortcuts, *_sites, *_identities;
    NSArray *_domains;
}

- (instancetype)initWithInterface:(NSString *)name {
    if ((self = [super init])) {
        [NSBundle loadNibNamed:name owner:self];
        // Its window is only a place to make it.
        [paneView removeFromSuperview];
        [normalFontView setOwner:self];
        [fixedPitchFontView setOwner:self];
        [shortcutTableView setDataSource:self];
        [shortcutTableView setDelegate:self];
        for (NSTableColumn *column in [shortcutTableView tableColumns]) [column setEditable:YES];
        [siteTableView setDataSource:self];
        [siteTableView setDelegate:self];
        for (NSTableColumn *column in [siteTableView tableColumns]) [column setEditable:YES];
        [identityTableView setDataSource:self];
        [identityTableView setDelegate:self];
        for (NSTableColumn *column in [identityTableView tableColumns])
            [column setEditable:column == [identityTableView tableColumns][0]];
        [identityPopUp removeAllItems];
        [identityPopUp addItemsWithTitles:@[ @"WebBrowser", @"Safari", @"Firefox", @"Chrome" ]];
        [cookieBrowser setDelegate:self];
        [cookieBrowser setMaxVisibleColumns:1];
        [cookieBrowser setTakesTitleFromPreviousColumn:NO];
        [cookieBrowser setHasHorizontalScroller:NO];
        [cookieBrowser setAllowsMultipleSelection:YES];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        if (cookieBrowser) [center addObserver:self selector:@selector(_gotDomains:) name:@"WBEngineNews" object:nil];
        if (siteTableView) [center addObserver:self selector:@selector(_showFilter:) name:@"WBFilterChanged" object:nil];
    }
    return self;
}

- (NSView *)view { return paneView; }

- (void)_text:(NSTextField *)field well:(WBAddressWell *)well value:(NSString *)value {
    [field setStringValue:value ?: @""];
    [well setAddress:value];
}

static NSFont *WBFont(NSString *key, NSString *sizeKey) {
    NSString *name = [WBDefaults() stringForKey:key];
    CGFloat size = [WBDefaults() integerForKey:sizeKey];
    return [name length] ? [NSFont fontWithName:name size:size] : nil;
}

- (void)show {
    NSUserDefaults *defaults = WBDefaults();
    NSString *home = [defaults stringForKey:@"HomePage"];
    [self _text:homeField well:homeWell value:home];
    [self _text:bookmarksField well:bookmarksWell value:[[WBBookmarks path] stringByAbbreviatingWithTildeInPath]];
    [bookmarksWell setAddress:[[NSURL fileURLWithPath:[WBBookmarks path]] absoluteString]];
    [self _text:searchField well:searchWell value:[defaults stringForKey:@"SearchAddress"]];
    [showHomeButton setState:[defaults boolForKey:@"ShowHomePage"]];
    [showBookmarksButton setState:[defaults boolForKey:@"ShowBookmarks"]];
    [newWindowButton setState:[defaults boolForKey:@"BookmarksOpenWindow"]];

    [normalFontView setFont:WBFont(@"NormalFont", @"NormalFontSize")];
    [fixedPitchFontView setFont:WBFont(@"FixedFont", @"FixedFontSize")];

    [imagesButton setState:[defaults boolForKey:@"LoadImages"]];
    [autoplayButton setState:[defaults boolForKey:@"PlayMedia"]];
    [javaScriptButton setState:[defaults boolForKey:@"UseJavaScript"]];

    [titlesButton setState:[defaults boolForKey:@"HistoryTitles"]];
    [linesField setIntegerValue:[defaults integerForKey:@"HistoryLines"]];
    [sourceMatrix selectCellAtRow:[defaults boolForKey:@"HistoryOfWindow"] ? 0 : 1 column:0];
    [saveButton setState:[defaults boolForKey:@"SaveHistory"]];
    [forgetButton setState:[defaults boolForKey:@"ForgetHistory"]];
    [daysField setIntegerValue:[defaults integerForKey:@"HistoryDays"]];

    [downloadDirectoryTextField setStringValue:[[WBDownloads directory] stringByAbbreviatingWithTildeInPath]];
    [askButton setState:[defaults boolForKey:@"AskForDownloads"]];

    [refuseAllCookiesButton setState:[defaults boolForKey:@"RefuseCookies"]];
    [refuseForeignCookiesButton setState:[defaults boolForKey:@"RefuseForeignCookies"] || [defaults boolForKey:@"RefuseCookies"]];
    [refuseForeignCookiesButton setEnabled:![defaults boolForKey:@"RefuseCookies"]];
    if (cookieBrowser) [[WBEngine sharedEngine] order:@"sites" page:0 with:nil];

    [hideAdvertisementsButton setState:[defaults boolForKey:@"HideAdvertisements"]];
    if (siteTableView) {
        _sites = [[defaults arrayForKey:@"AdvertisementSites"] mutableCopy];
        [siteTableView reloadData];
        [self _showFilter:nil];
    }

    if (identityTableView) {
        NSInteger row = MAX(0, [identityTableView selectedRow]);
        NSDictionary *all = [defaults dictionaryForKey:@"IdentitySites"];
        _identities = [NSMutableArray arrayWithObject:
            [NSMutableArray arrayWithObjects:@"Every other site", [defaults stringForKey:@"Identity"], nil]];
        for (NSString *site in [[all allKeys] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)])
            [_identities addObject:[NSMutableArray arrayWithObjects:site, all[site], nil]];
        [identityTableView reloadData];
        [identityTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row < (NSInteger)[_identities count] ? row : 0]
                       byExtendingSelection:NO];
        [self _showIdentity];
    }

    if (shortcutTableView) {
        NSDictionary *all = [defaults dictionaryForKey:@"Shortcuts"];
        _shortcuts = [NSMutableArray array];
        for (NSString *name in [[all allKeys] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)])
            [_shortcuts addObject:[NSMutableArray arrayWithObjects:name, all[name], nil]];
        [shortcutTableView reloadData];
    }
}

- (NSArray *)_keys {
    if (homeField) return @[ @"HomePage", @"BookmarksFile", @"SearchAddress", @"ShowHomePage", @"ShowBookmarks",
                                     @"BookmarksOpenWindow" ];
    if (normalFontView) return @[ @"NormalFont", @"NormalFontSize", @"FixedFont", @"FixedFontSize" ];
    if (imagesButton) return @[ @"LoadImages", @"PlayMedia", @"UseJavaScript" ];
    if (shortcutTableView) return @[ @"Shortcuts" ];
    if (identityTableView) return @[ @"Identity", @"IdentitySites" ];
    if (downloadDirectoryTextField) return @[ @"DownloadDirectory", @"AskForDownloads" ];
    if (cookieBrowser) return @[ @"RefuseCookies", @"RefuseForeignCookies" ];
    if (siteTableView) return @[ @"HideAdvertisements", @"AdvertisementSites" ];
    return @[ @"HistoryTitles", @"HistoryLines", @"HistoryOfWindow", @"SaveHistory", @"ForgetHistory", @"HistoryDays" ];
}

- (void)restoreDefaults {
    BOOL bookmarks = [WBDefaults() objectForKey:@"BookmarksFile"] != nil && homeField;
    if (bookmarks) [[WBBookmarks sharedBookmarks] save];
    for (NSString *key in [self _keys]) [WBDefaults() removeObjectForKey:key];
    if (bookmarks) [[WBBookmarks sharedBookmarks] reload];
    [self show];
    [WBPreferences apply];
}

- (void)takeURLFrom:(id)sender {
    NSString *address = [sender address];
    if (sender == homeWell) [homeField setStringValue:address];
    else if (sender == searchWell) [searchField setStringValue:address];
    else [bookmarksField setStringValue:[[NSURL URLWithString:address] isFileURL]
        ? [[NSURL URLWithString:address] path] : @""];
    [self valueChanged:sender];
}

- (void)_setBookmarksFile:(NSString *)path {
    path = [path stringByExpandingTildeInPath];
    if (![path length] || [path isEqualToString:[WBBookmarks path]]) return;
    // What is there is read, never written over.
    [[WBBookmarks sharedBookmarks] save];
    [WBDefaults() setObject:path forKey:@"BookmarksFile"];
    [[WBBookmarks sharedBookmarks] reload];
}

- (void)valueChanged:(id)sender {
    NSUserDefaults *defaults = WBDefaults();
    if (homeField) {
        [defaults setObject:[homeField stringValue] forKey:@"HomePage"];
        [self _setBookmarksFile:[bookmarksField stringValue]];
        NSString *search = [searchField stringValue];
        // Without a place for the words there is nothing to look for.
        if ([search length] && [search rangeOfString:@"%@"].location == NSNotFound) search = [search stringByAppendingString:@"%@"];
        if ([search length]) [defaults setObject:search forKey:@"SearchAddress"];
        else [defaults removeObjectForKey:@"SearchAddress"];
        [defaults setBool:[showHomeButton state] forKey:@"ShowHomePage"];
        [defaults setBool:[showBookmarksButton state] forKey:@"ShowBookmarks"];
        [defaults setBool:[newWindowButton state] forKey:@"BookmarksOpenWindow"];
    } else if (normalFontView) {
        for (WBFontView *view in @[ normalFontView, fixedPitchFontView ]) {
            if (![view font]) continue;
            NSString *key = view == normalFontView ? @"NormalFont" : @"FixedFont";
            [defaults setObject:[[view font] fontName] forKey:key];
            [defaults setInteger:[[view font] pointSize] forKey:[key stringByAppendingString:@"Size"]];
        }
    } else if (imagesButton) {
        [defaults setBool:[imagesButton state] forKey:@"LoadImages"];
        [defaults setBool:[autoplayButton state] forKey:@"PlayMedia"];
        [defaults setBool:[javaScriptButton state] forKey:@"UseJavaScript"];
    } else if (downloadDirectoryTextField) {
        [defaults setObject:[[downloadDirectoryTextField stringValue] stringByAbbreviatingWithTildeInPath]
                     forKey:@"DownloadDirectory"];
        [defaults setBool:[askButton state] forKey:@"AskForDownloads"];
    } else if (cookieBrowser) {
        if (sender == refuseForeignCookiesButton) [defaults setBool:[sender state] forKey:@"RefuseForeignCookies"];
        else [defaults setBool:[refuseAllCookiesButton state] forKey:@"RefuseCookies"];
    } else if (identityTableView) {
        [[identityTableView selectedRowIndexes] enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
            _identities[row][1] = [identityPopUp titleOfSelectedItem];
        }];
        [self _saveIdentities];
        return;
    } else if (siteTableView) [defaults setBool:[hideAdvertisementsButton state] forKey:@"HideAdvertisements"];
    else if (linesField) {
        [defaults setBool:[titlesButton state] forKey:@"HistoryTitles"];
        [defaults setInteger:MIN(40, MAX(3, [linesField integerValue])) forKey:@"HistoryLines"];
        [defaults setBool:[sourceMatrix selectedRow] == 0 forKey:@"HistoryOfWindow"];
        [defaults setBool:[saveButton state] forKey:@"SaveHistory"];
        [defaults setBool:[forgetButton state] forKey:@"ForgetHistory"];
        [defaults setInteger:MAX(1, [daysField integerValue]) forKey:@"HistoryDays"];
        [[WBHistory sharedHistory] forgetOld];
        [[WBHistory sharedHistory] save];
    }
    [self show];
    [WBPreferences apply];
}

// MARK: - Shortcuts

- (void)_saveShortcuts {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSArray *pair in _shortcuts) if ([pair[0] length]) all[pair[0]] = pair[1];
    [WBDefaults() setObject:all forKey:@"Shortcuts"];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)view {
    return view == siteTableView ? [_sites count] : view == identityTableView ? [_identities count] : [_shortcuts count];
}

- (id)tableView:(NSTableView *)view objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (view == siteTableView) return _sites[row];
    if (view == identityTableView) return _identities[row][[view tableColumns][0] == column ? 0 : 1];
    return _shortcuts[row][[view tableColumns][0] == column ? 0 : 1];
}

- (void)tableView:(NSTableView *)view setObjectValue:(id)value forTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (row >= [self numberOfRowsInTableView:view]) return;
    BOOL name = [view tableColumns][0] == column;
    if (view == siteTableView) { [self _setSite:value at:row]; return; }
    if (view == identityTableView) {
        value = WBSite(value);
        BOOL twice = NO;
        for (NSArray *one in _identities) twice = twice || (one != _identities[row] && [one[0] isEqualToString:value]);
        if (row && [value length] && !twice) _identities[row][0] = value;
        [self _saveIdentities];
        // Return goes on to the next row, and it is this one that is being prepared.
        [self performSelector:@selector(_selectIdentity:) withObject:@(row) afterDelay:0];
        return;
    }
    value = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (name && (![value length] || [value rangeOfString:@" "].length)) return;
    _shortcuts[row][name ? 0 : 1] = value;
    [self _saveShortcuts];
}

- (void)addShortcut:(id)sender {
    [_shortcuts addObject:[NSMutableArray arrayWithObjects:@"new", @"https://", nil]];
    [shortcutTableView reloadData];
    NSInteger row = [_shortcuts count] - 1;
    [shortcutTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [shortcutTableView editColumn:0 row:row withEvent:nil select:YES];
}

- (void)removeSelectedShortcuts:(id)sender {
    [_shortcuts removeObjectsAtIndexes:[shortcutTableView selectedRowIndexes]];
    [shortcutTableView deselectAll:nil];
    [shortcutTableView reloadData];
    [self _saveShortcuts];
}

// MARK: - Downloads

- (void)pickDownloadDirectory:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    [panel setCanChooseDirectories:YES];
    [panel setCanChooseFiles:NO];
    [panel setAllowsMultipleSelection:NO];
    [panel setTitle:@"Download Directory"];
    if ([panel runModalForDirectory:[WBDownloads directory] file:nil types:nil] != NSOKButton) return;
    [downloadDirectoryTextField setStringValue:[panel filename]];
    [self valueChanged:sender];
}

// MARK: - Cookies

- (void)_gotDomains:(NSNotification *)notification {
    NSString *what = [notification userInfo][@"what"];
    if ([what isEqualToString:@"forgotten"]) [[WBEngine sharedEngine] order:@"sites" page:0 with:nil];
    if (![what isEqualToString:@"sites"]) return;
    NSString *names = [[notification userInfo][@"parts"] firstObject];
    NSArray *domains = [names length] ? [[names componentsSeparatedByString:@"\n"]
        sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)] : @[];
    if ([domains isEqualToArray:_domains]) return;
    _domains = domains;
    [cookieBrowser loadColumnZero];
    [cookieBrowser setTitle:@"Site" ofColumn:0];
}

- (NSInteger)browser:(NSBrowser *)browser numberOfRowsInColumn:(NSInteger)column { return column ? 0 : [_domains count]; }

- (void)browser:(NSBrowser *)browser willDisplayCell:(id)cell atRow:(NSInteger)row column:(NSInteger)column {
    [cell setLeaf:YES];
    [cell setStringValue:_domains[row]];
}

- (void)deleteSelectedDomains:(id)sender {
    NSArray *names = [[cookieBrowser selectedCells] valueForKey:@"stringValue"];
    if ([names count]) [[WBEngine sharedEngine] order:@"forgetsites" page:0 with:@[ [names componentsJoinedByString:@"\n"] ]];
    else NSBeep();
}

- (void)deleteAllDomains:(id)sender {
    NSInteger answer = NSRunAlertPanel(@"Delete All", @"Everything that the sites keep here will be deleted: cookies, data "
        @"and copies of pages. You will have to sign in again in all of them.", @"Delete", @"Cancel", @"Delete with History");
    if (answer == NSAlertAlternateReturn) return;
    [[WBEngine sharedEngine] order:@"forget" page:0 with:@[ @"all" ]];
    if (answer == NSAlertOtherReturn) [[WBHistory sharedHistory] removeAll];
}

// MARK: - Identity

- (void)_showIdentity {
    NSInteger row = [identityTableView selectedRow];
    [identityPopUp setEnabled:row >= 0];
    if (row >= 0) [identityPopUp selectItemWithTitle:_identities[row][1]];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if ([notification object] == identityTableView) [self _showIdentity];
}

// The first one is all the others: it has no name to change.
- (BOOL)tableView:(NSTableView *)view shouldEditTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return view != identityTableView || (row > 0 && column == [view tableColumns][0]);
}

- (void)_selectIdentity:(NSNumber *)row {
    if ([row integerValue] < (NSInteger)[_identities count])
        [identityTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:[row integerValue]] byExtendingSelection:NO];
    [self _showIdentity];
}

- (void)_saveIdentities {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSArray *one in _identities) if (one != _identities[0]) all[one[0]] = one[1];
    [WBDefaults() setObject:_identities[0][1] forKey:@"Identity"];
    [WBDefaults() setObject:all forKey:@"IdentitySites"];
    [identityTableView reloadData];
    [self _showIdentity];
    [WBPreferences apply];
}

// That of the page in front, that is why one comes here.
- (void)addIdentitySite:(id)sender {
    NSString *site = WBSite([[[[WBController sharedController] currentBrowser] page] address] ?: @"");
    // A page of a file has no site.
    if ([site rangeOfString:@"."].location == NSNotFound) site = @"example.com";
    NSUInteger row = [_identities indexOfObjectPassingTest:^BOOL(NSArray *one, NSUInteger i, BOOL *stop) {
        return [one[0] isEqualToString:site];
    }];
    if (row == NSNotFound) {
        row = [_identities count];
        [_identities addObject:[NSMutableArray arrayWithObjects:site, @"Firefox", nil]];
        [self _saveIdentities];
    }
    [identityTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [identityTableView editColumn:0 row:row withEvent:nil select:YES];
}

- (void)removeSelectedIdentitySites:(id)sender {
    NSMutableIndexSet *rows = [[identityTableView selectedRowIndexes] mutableCopy];
    [rows removeIndex:0];
    if (![rows count]) { NSBeep(); return; }
    [identityTableView abortEditing];
    [_identities removeObjectsAtIndexes:rows];
    [identityTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [self _saveIdentities];
}

// MARK: - Advertisements

- (void)_showFilter:(NSNotification *)notification {
    [filterStatusTextField setStringValue:[[WBFilter sharedFilter] status]];
    [updateButton setEnabled:![[WBFilter sharedFilter] isBusy]];
}

- (void)updateFilter:(id)sender { [[WBFilter sharedFilter] update]; }

- (void)_saveSites {
    [WBDefaults() setObject:_sites forKey:@"AdvertisementSites"];
    [siteTableView reloadData];
    [WBPreferences apply];
}

- (void)_setSite:(NSString *)typed at:(NSInteger)row {
    typed = WBSite(typed);
    if ([typed length]) _sites[row] = typed;
    [self _saveSites];
}

// That of the page in front, that is why one comes here.
- (void)addSite:(id)sender {
    NSString *address = [[[[WBController sharedController] currentBrowser] page] address];
    NSString *host = [[NSURL URLWithString:address ?: @""] host];
    if ([host hasPrefix:@"www."]) host = [host substringFromIndex:4];
    if (![host length] || [_sites containsObject:host]) host = @"example.com";
    [_sites addObject:host];
    [self _saveSites];
    NSInteger row = [_sites count] - 1;
    [siteTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [siteTableView editColumn:0 row:row withEvent:nil select:YES];
}

- (void)removeSelectedSites:(id)sender {
    NSIndexSet *rows = [siteTableView selectedRowIndexes];
    [siteTableView abortEditing];
    [_sites removeObjectsAtIndexes:rows];
    [siteTableView deselectAll:nil];
    [self _saveSites];
}

@end

@implementation WBFontView

- (void)setFont:(NSFont *)font { _font = font; [self setNeedsDisplay:YES]; }
- (BOOL)acceptsFirstResponder { return YES; }

- (void)drawRect:(NSRect)rect {
    NSRect all = [self bounds];
    NSDrawGrayBezel(all, rect);
    NSString *name = _font ? [NSString stringWithFormat:@"%@ %.0f", [_font displayName] ?: [_font fontName], [_font pointSize]]
                           : @"That of each page";
    NSFont *font = _font ? [NSFont fontWithName:[_font fontName] size:MIN(20, [_font pointSize])]
                         : [NSFont systemFontOfSize:12];
    NSDictionary *look = @{ NSFontAttributeName : font };
    NSSize size = [name sizeWithAttributes:look];
    [name drawInRect:NSMakeRect(MAX(4, floor((NSWidth(all) - size.width) / 2)), floor((NSHeight(all) - size.height) / 2),
                                NSWidth(all) - 8, size.height) withAttributes:look];
}

- (void)setFontUsingFontPanel:(id)sender {
    [[self window] makeFirstResponder:self];
    [[NSFontManager sharedFontManager] setSelectedFont:_font ?: [NSFont userFontOfSize:16] isMultiple:NO];
    [[NSFontPanel sharedFontPanel] makeKeyAndOrderFront:nil];
}

- (void)changeFont:(id)sender {
    [self setFont:[sender convertFont:_font ?: [NSFont userFontOfSize:16]]];
    [_owner valueChanged:self];
}

@end
