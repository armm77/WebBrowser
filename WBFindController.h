/*
   Project: WebBrowser
   Module:  WBFindController

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

// The panel to find text in the page.
@interface WBFindController : NSObject {
    id findPanel, searchField, ignoreCaseButton;
}

+ (WBFindController *)sharedController;

- (void)found:(NSUInteger)count;
- (void)showFindPanel:(id)sender;
- (void)findNext:(id)sender;
- (void)findPrevious:(id)sender;
- (void)enterSelection:(id)sender;
- (void)findAndClose:(id)sender;

@end
