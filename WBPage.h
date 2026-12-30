/*
   Project: WebBrowser
   Module:  WBPage

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>
#import "WBEngine.h"

@class WBPage, WBPageView;

@protocol WBPageOwner
- (void)pageChanged:(WBPage *)page;
- (void)page:(WBPage *)page opens:(NSString *)address;
- (void)page:(WBPage *)page made:(int)number;
- (void)pageWantsToClose:(WBPage *)page;
- (void)page:(WBPage *)page showsSource:(NSString *)path;
- (void)page:(WBPage *)page printed:(NSString *)path error:(NSString *)error;
- (void)page:(WBPage *)page found:(NSUInteger)count;
// Nothing, if the person cancels.
- (NSString *)textForPage:(WBPage *)page message:(NSString *)message initial:(NSString *)initial;
@end

// A page: what is known of it, and the view that shows it.
@interface WBPage : NSObject <WBEngineClient>

@property (nonatomic, weak) id<WBPageOwner> owner;
@property (nonatomic, readonly) WBPageView *view;
@property (nonatomic, readonly) BOOL isPrivate, isLoading, canGoBack, canGoForward, hasEnded;
// What is shown is only that it could not be opened.
@property (nonatomic, readonly) BOOL isMissing;
@property (nonatomic, readonly) double progress;
@property (nonatomic, readonly, copy) NSString *address, *title, *link;
// "none", "good", "mixed" or "bad".
@property (nonatomic, readonly, copy) NSString *security;
@property (nonatomic) double zoom;

- (instancetype)initPrivate:(BOOL)private;
- (instancetype)initWithNumber:(int)number private:(BOOL)private;
- (void)load:(NSString *)address;
- (void)order:(NSString *)order with:(NSArray *)parts;
- (void)close;

@end

// The keyboard goes to the window that AppKit says.
void WBKeepFocus(void);

// The one of the browser: its panels have the keyboard from the start.
@interface WBApplication : NSApplication
@end

// The place of a page in a window: the engine draws in it.
@interface WBPageView : NSView

- (instancetype)initWithPage:(WBPage *)page;
- (void)attach;
- (void)plugged:(unsigned long)plug;
- (void)detach;
- (void)moveToView:(NSView *)view frame:(NSRect)frame;

@end
