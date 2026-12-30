/*
   Project: WebBrowser
   Module:  WBHistory

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <Foundation/Foundation.h>

// The pages that were visited, the last one first, kept between launches.
@interface WBHistory : NSObject

+ (WBHistory *)sharedHistory;

// Each one has "address", "title" and "date".
@property (nonatomic, readonly) NSArray *visits;

- (void)visit:(NSString *)address title:(NSString *)title;
- (void)remove:(NSArray *)visits;
- (void)removeAll;
// Those older than what is preferred.
- (void)forgetOld;
- (NSString *)completionOf:(NSString *)typed;
- (void)save;

@end
