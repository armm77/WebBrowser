/*
   Project: WebBrowser
   Module:  WBHistoryController

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

typedef enum { WBHistoryByDay, WBHistoryBySite, WBHistoryOfWindow } WBHistoryKind;

// The pages that were seen: by days, by sites or those of a window, in their order.
@interface WBHistoryController : NSObject {
    id outlineView;
}

+ (void)show:(WBHistoryKind)kind;

@end
