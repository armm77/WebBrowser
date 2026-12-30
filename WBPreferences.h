/*
   Project: WebBrowser
   Module:  WBPreferences

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

// The panel of preferences: a list, and the options of what is selected in it.
@interface WBPreferences : NSObject {
    id window, box, paneMatrix;
}

+ (WBPreferences *)sharedPreferences;
+ (void)registerDefaults;
// Tells the engine those that are for it.
+ (void)apply;

- (void)showPanel:(id)sender;
- (void)restoreDefaults:(id)sender;

@end

// One of the options: each has its own interface, and what is not in it is nothing.
@interface WBPreferencePane : NSObject {
    id paneView;
    id homeWell, homeField, bookmarksWell, bookmarksField, searchWell, searchField;
    id showHomeButton, showBookmarksButton, newWindowButton;
    id normalFontView, fixedPitchFontView;
    id imagesButton, autoplayButton, javaScriptButton;
    id titlesButton, linesField, sourceMatrix;
    id saveButton, forgetButton, daysField;
    id downloadDirectoryTextField, askButton;
    id cookieBrowser, refuseAllCookiesButton, refuseForeignCookiesButton;
    id siteTableView, hideAdvertisementsButton, updateButton, filterStatusTextField;
    id identityTableView, identityPopUp;
    id shortcutTableView;
}

- (instancetype)initWithInterface:(NSString *)name;
- (NSView *)view;
- (void)show;
- (void)restoreDefaults;

- (void)valueChanged:(id)sender;
- (void)takeURLFrom:(id)sender;
- (void)addShortcut:(id)sender;
- (void)removeSelectedShortcuts:(id)sender;
- (void)pickDownloadDirectory:(id)sender;
- (void)deleteSelectedDomains:(id)sender;
- (void)deleteAllDomains:(id)sender;
- (void)addSite:(id)sender;
- (void)removeSelectedSites:(id)sender;
- (void)updateFilter:(id)sender;
- (void)addIdentitySite:(id)sender;
- (void)removeSelectedIdentitySites:(id)sender;

@end

// A font, written with itself.
@interface WBFontView : NSView

@property (nonatomic, strong) NSFont *font;
// Receives valueChanged: when it changes.
@property (nonatomic, weak) id owner;

- (void)setFontUsingFontPanel:(id)sender;

@end
