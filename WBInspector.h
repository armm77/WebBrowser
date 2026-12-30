/*
   Project: WebBrowser
   Module:  WBInspector

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

// It shows what the window in front has: it never is that one.
@interface WBInspectorWindow : NSWindow
@end

// What is known of the selected bookmark, or of the page of the window in front.
@interface WBInspector : NSObject {
    id addressWell, label, url;
    id checkAmount, checkPopup, lastChecked, unreachable, unviewedChanges, checkButton;
}

+ (WBInspector *)sharedInspector;

- (void)showPanel:(id)sender;
- (void)update;

- (void)labelEntry:(id)sender;
- (void)urlEntry:(id)sender;
- (void)checkAmount:(id)sender;
- (void)checkPopup:(id)sender;
- (void)checkNow:(id)sender;
- (void)unreachableClick:(id)sender;
- (void)unviewedClick:(id)sender;

@end
