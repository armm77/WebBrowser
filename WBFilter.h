/*
   Project: WebBrowser
   Module:  WBFilter

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <Foundation/Foundation.h>

// The advertisements that are not loaded: those of a list like EasyList, written as WebKit wants it.
@interface WBFilter : NSObject

+ (WBFilter *)sharedFilter;

// Tells the engine what is preferred.
- (void)apply;
// Brings the last list from its site. It is only done when the person asks for it.
- (void)update;

// What to say of the list: its date, or what is being done with it.
@property (nonatomic, readonly) NSString *status;
@property (nonatomic, readonly) BOOL isBusy;

// The rules of WebKit, in JSON, for the lines of a list.
+ (NSData *)rulesFrom:(NSString *)list count:(NSUInteger *)count;

@end
