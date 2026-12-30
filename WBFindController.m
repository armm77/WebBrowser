/*
   Project: WebBrowser
   Module:  WBFindController

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBFindController.h"
#import "WBBrowser.h"
#import "WBController.h"

@implementation WBFindController

static WBFindController *WBFinder;

- (instancetype)init {
    if ((self = [super init])) WBFinder = self;
    return self;
}

+ (WBFindController *)sharedController { return WBFinder ?: [[WBFindController alloc] init]; }

- (void)_load {
    if (!findPanel) [NSBundle loadNibNamed:@"FindPanel" owner:self];
}

- (void)showFindPanel:(id)sender {
    [self _load];
    NSString *last = [[NSPasteboard pasteboardWithName:NSFindPboard] stringForType:NSStringPboardType];
    if ([last length] && [last length] < 200) [searchField setStringValue:last];
    [findPanel makeKeyAndOrderFront:nil];
    [searchField selectText:nil];
}

- (BOOL)_findBack:(BOOL)back {
    [self _load];
    NSString *text = [searchField stringValue];
    WBPage *page = [[[WBController sharedController] currentBrowser] page];
    if (![text length] || !page) { NSBeep(); return NO; }
    NSPasteboard *board = [NSPasteboard pasteboardWithName:NSFindPboard];
    [board declareTypes:@[ NSStringPboardType ] owner:nil];
    [board setString:text forType:NSStringPboardType];
    [page order:@"find" with:@[ text, [ignoreCaseButton state] ? @"1" : @"0", back ? @"1" : @"0" ]];
    return YES;
}

- (void)found:(NSUInteger)count { if (!count) NSBeep(); }

- (void)findNext:(id)sender { [self _findBack:NO]; }
- (void)findPrevious:(id)sender { [self _findBack:YES]; }
- (void)findAndClose:(id)sender { if ([self _findBack:NO]) [findPanel orderOut:nil]; }

- (void)enterSelection:(id)sender {
    [NSApp sendAction:@selector(copy:) to:nil from:self];
    [self performSelector:@selector(_enterCopied) withObject:nil afterDelay:.3];
}

- (void)_enterCopied {
    [self _load];
    NSString *text = [[NSPasteboard generalPasteboard] stringForType:NSStringPboardType];
    if ([text length] && [text length] < 200) [searchField setStringValue:text];
}

@end
