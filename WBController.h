/*
   Project: WebBrowser
   Module:  WBController

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

@class WBBrowser;

// The application: its menu, its panels and its windows.
@interface WBController : NSObject {
    id infoPanel, versionTextField, copyrightText;
    id thePanel, titleField, messageField, inputField;
}

+ (WBController *)sharedController;
+ (NSString *)startPage;
+ (NSString *)homePage;
// What somebody types: an address, a file or something to look for.
+ (NSString *)addressFrom:(NSString *)typed;

- (WBBrowser *)currentBrowser;
- (WBBrowser *)openAddress:(NSString *)address;
// In the window in front, or in another one if it is preferred.
- (void)openFromList:(NSString *)address;
- (void)found:(NSUInteger)count;
- (NSString *)textForMessage:(NSString *)message title:(NSString *)title initial:(NSString *)initial;
- (void)printFile:(NSString *)path title:(NSString *)title;

- (void)newWindow:(id)sender;
- (void)newPrivateWindow:(id)sender;
- (void)openURLPanel:(id)sender;
- (void)openFilePanel:(id)sender;
- (void)openSelectedURL:(id)sender;
- (void)showInfoPanel:(id)sender;
- (void)showPreferencesPanel:(id)sender;
- (void)showBookmarks:(id)sender;
- (void)importBookmarks:(id)sender;
- (void)showInspectorPanel:(id)sender;
- (void)newSearchPanel:(id)sender;
- (void)showSearchPanel:(id)sender;
- (void)showActivity:(id)sender;
- (void)emptyCache:(id)sender;
- (void)openHelpBrowser:(id)sender;
- (void)showHistoryByDay:(id)sender;
- (void)showHistoryOfWindow:(id)sender;
- (void)showHistoryBySite:(id)sender;
- (void)continuePanel:(id)sender;
- (void)cancelPanel:(id)sender;

@end
