/*
   Project: WebBrowser
   Module:  WBStatusController

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

@class WBDownload;

// The panel of what is being done: the pages that are loading and the files that are received.
@interface WBStatusController : NSObject {
    id activityPanel, outlineView, addressField, statusField, progressField, stopButton;
}

+ (WBStatusController *)sharedController;
- (void)showPanel:(id)sender;
- (void)showDownload:(WBDownload *)download;
- (void)stopSelected:(id)sender;

@end
