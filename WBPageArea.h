/*
   Project: WebBrowser
   Module:  WBPageArea

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

@class WBPage, WBPageArea;

@protocol WBPageAreaTarget
- (void)pageArea:(WBPageArea *)area selects:(NSUInteger)index;
- (void)pageArea:(WBPageArea *)area closes:(NSUInteger)index;
@end

// The page that is seen, the tabs above it if there are several, and what happens below.
@interface WBPageArea : NSView

@property (nonatomic, weak) id<WBPageAreaTarget> target;

- (void)showPage:(WBPage *)page of:(NSArray *)pages;
- (void)update;

@end
