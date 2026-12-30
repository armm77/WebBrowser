/*
   Project: WebBrowser
   Module:  WBLoginPanel

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

// Asks for the name and the password of a server.
@interface WBLoginPanel : NSObject {
    id titleField, promptField, loginField, passwordField;
}

// The name and the password, or nothing if the person cancels.
+ (NSArray *)askFor:(NSString *)host zone:(NSString *)zone again:(BOOL)again secure:(BOOL)secure;

- (void)ok:(id)sender;
- (void)cancel:(id)sender;

@end
