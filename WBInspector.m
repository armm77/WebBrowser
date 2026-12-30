/*
   Project: WebBrowser
   Module:  WBInspector

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBInspector.h"
#import "WBAddressWell.h"
#import "WBBookmarksController.h"
#import "WBBrowser.h"
#import "WBController.h"

@implementation WBInspectorWindow
- (BOOL)canBecomeMainWindow { return NO; }
@end

@implementation WBInspector {
    WBBookmark *_item;
    BOOL _leaving;
    NSWindow *window;
}

+ (WBInspector *)sharedInspector {
    static WBInspector *inspector;
    if (!inspector) inspector = [[WBInspector alloc] init];
    return inspector;
}

- (void)showPanel:(id)sender {
    if (!window) {
        [NSBundle loadNibNamed:@"Inspector" owner:self];
        window = [label window];
        [window setReleasedWhenClosed:NO];
        [window setFrameAutosaveName:@"InspectorPanel"];
        [addressWell setTarget:self];
        [addressWell setAction:@selector(urlEntry:)];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_window:)
                                                     name:NSWindowDidBecomeMainNotification object:nil];
    }
    [window orderFront:nil];
    [self update];
}

- (void)_window:(NSNotification *)notification { [self performSelector:@selector(update) withObject:nil afterDelay:0]; }

static const int WBUnits[] = { 1, 60, 1440, 43200 };

- (void)update {
    if (![window isVisible]) return;
    WBBookmarksController *bookmarks = [WBBookmarksController sharedController];
    WBBrowser *browser = [[NSApp mainWindow] delegate] == bookmarks ? nil : [[WBController sharedController] currentBrowser];
    WBBookmark *item = browser ? nil : [bookmarks selected];
    if (item != _item) {
        // What is being written is for the one that was shown.
        if (_leaving) return;
        _leaving = YES;
        if ([label currentEditor]) [self labelEntry:label];
        if ([url currentEditor]) [self _setAddress:[url stringValue]];
        [window makeFirstResponder:nil];
        _leaving = NO;
        _item = item;
    }
    WBPage *page = _item ? nil : [browser page];
    NSString *address = _item ? [_item address] : [page address] ?: @"";
    [window setTitle:page ? @"Page Inspector" : @"Bookmark Inspector"];
    [addressWell setAddress:address];
    [addressWell setSecure:page && [[page security] isEqualToString:@"good"]];
    if (![label currentEditor]) [label setStringValue:_item ? [_item title] : [page title] ?: @""];
    if (![url currentEditor]) [url setStringValue:address];
    [label setEditable:_item != nil];
    [url setEditable:_item != nil];

    BOOL checks = [[_item address] hasPrefix:@"http"];
    for (id control in @[ checkAmount ?: label, checkPopup ?: label, unreachable ?: label,
                          unviewedChanges ?: label, checkButton ?: label ])
        if (control != label) [control setEnabled:checks];
    [unreachable setState:[_item isUnreachable]];
    [unviewedChanges setState:[_item hasChanged]];
    [lastChecked setStringValue:[_item checked]
        ? [[_item checked] descriptionWithCalendarFormat:@"%Y-%m-%d %H:%M" timeZone:nil locale:nil] : @""];
    NSInteger every = [_item every];
    int unit = 3;
    while (unit > 0 && every % WBUnits[unit]) unit--;
    if (every) [checkPopup selectItemAtIndex:unit];
    else [checkPopup selectItemWithTitle:@"never"];
    if (![checkAmount currentEditor]) [checkAmount setStringValue:every
        ? [NSString stringWithFormat:@"%d", (int)(every / WBUnits[unit])] : @""];
}

- (void)labelEntry:(id)sender {
    if (!_item || ![[label stringValue] length] || [[label stringValue] isEqualToString:[_item title]]) return;
    [_item setTitle:[label stringValue]];
    [[WBBookmarks sharedBookmarks] changed];
}

- (void)_setAddress:(NSString *)typed {
    typed = [typed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *address = [typed length] ? [WBController addressFrom:typed] : @"";
    if (!_item || [address isEqualToString:[_item address]]) return;
    [_item setAddress:address];
    [_item setSignature:@""];
    [_item setIsUnreachable:NO];
    [[WBBookmarks sharedBookmarks] changed];
}

// Dropped in the icon.
- (void)urlEntry:(id)sender {
    [self _setAddress:[sender respondsToSelector:@selector(address)] ? [sender address] : [url stringValue]];
    [self update];
}

- (void)_setEvery {
    NSInteger unit = [checkPopup indexOfSelectedItem], amount = MAX(1, [checkAmount integerValue]);
    [_item setEvery:unit >= 0 && unit < 4 ? amount * WBUnits[unit] : 0];
    [[WBBookmarks sharedBookmarks] changed];
}

- (void)checkAmount:(id)sender { [self _setEvery]; }
- (void)checkPopup:(id)sender { [self _setEvery]; }
- (void)checkNow:(id)sender { if (_item) [[WBBookmarks sharedBookmarks] check:@[ _item ]]; }

- (void)unreachableClick:(id)sender {
    [_item setIsUnreachable:[unreachable state] == NSOnState];
    [[WBBookmarks sharedBookmarks] changed];
}

- (void)unviewedClick:(id)sender {
    [_item setHasChanged:[unviewedChanges state] == NSOnState];
    [[WBBookmarks sharedBookmarks] changed];
}

@end
