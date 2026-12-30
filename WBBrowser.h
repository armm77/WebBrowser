/*
   Project: WebBrowser
   Module:  WBBrowser

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>
#import "WBPage.h"
#import "WBPageArea.h"

// A window of the browser, with its pages.
@interface WBBrowser : NSObject <WBPageOwner, WBPageAreaTarget> {
    id window, pagesView;
    id addressWell, addressField;
    id backButton, forwardButton, stopButton;
}

- (instancetype)initPrivate:(BOOL)private;
// Those of all the windows.
+ (NSArray *)allPages;
- (NSWindow *)window;
- (WBPage *)page;
// What was seen in this window, in its order.
- (NSArray *)trail;
- (void)load:(NSString *)address;
- (WBPage *)addPage:(WBPage *)page select:(BOOL)select;

- (void)goBack:(id)sender;
- (void)goForth:(id)sender;
- (void)goHome:(id)sender;
- (void)reload:(id)sender;
- (void)stopLoad:(id)sender;
- (void)takeAddress:(id)sender;
- (void)takeAddressFromWell:(id)sender;
- (void)selectAddress:(id)sender;
- (void)newPage:(id)sender;
- (void)closePage:(id)sender;
- (void)selectNextPage:(id)sender;
- (void)selectPreviousPage:(id)sender;
- (void)makeLarger:(id)sender;
- (void)makeSmaller:(id)sender;
- (void)makeNormalSize:(id)sender;
- (void)viewSource:(id)sender;
- (void)saveSourceTo:(id)sender;
- (void)printDocument:(id)sender;
- (void)addToBookmarks:(id)sender;

@end
