/*
   Project: WebBrowser
   Module:  WBBookmarksController

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>
#import "WBBookmarks.h"

// The window of the personal bookmarks.
@interface WBBookmarksController : NSObject {
    id window, outlineView, noteText, splitView;
    id addressWell, newButton, unreachableButton;
}

+ (WBBookmarksController *)sharedController;

- (void)showWindow:(id)sender;
- (NSWindow *)window;
- (WBBookmark *)selected;
- (void)add:(NSString *)address title:(NSString *)title;

- (void)nextNewBookmark:(id)sender;
- (void)nextUnreachableBookmark:(id)sender;
- (void)takeAddressFromWell:(id)sender;
- (void)showInspectorPanel:(id)sender;
- (void)insertItem:(id)sender;
- (void)removeItem:(id)sender;
- (void)expandAll:(id)sender;
- (void)contractAll:(id)sender;
- (void)expandSelection:(id)sender;
- (void)contractSelection:(id)sender;
- (void)checkUnderSelection:(id)sender;
- (void)markAsReadUnderSelection:(id)sender;
- (void)markAsAliveUnderSelection:(id)sender;
- (void)deleteDeadUnderSelection:(id)sender;

@end
