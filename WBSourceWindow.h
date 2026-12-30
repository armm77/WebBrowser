/*
   Project: WebBrowser
   Module:  WBSourceWindow

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

// The source of a page, in colors.
@interface WBSourceWindow : NSObject

+ (void)showSource:(NSData *)data title:(NSString *)title;

@end
