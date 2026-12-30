/*
   Project: WebBrowser
   Module:  WBEngine

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

@class WBEngine;

// Who receives the news of a page of the engine.
@protocol WBEngineClient
- (void)engine:(WBEngine *)engine says:(NSString *)what with:(NSArray *)parts;
- (void)engineEnded:(WBEngine *)engine;
@end

// The process that makes the pages (see Engine/engine.c).
@interface WBEngine : NSObject

+ (WBEngine *)sharedEngine;

// The number of a new page; if the engine made it, its number is known.
- (int)addClient:(id<WBEngineClient>)client private:(BOOL)private;
- (void)addClient:(id<WBEngineClient>)client number:(int)number;
- (void)removeClient:(int)number;

- (void)order:(NSString *)order page:(int)number with:(NSArray *)parts;
- (void)setOption:(NSString *)name value:(NSString *)value;
- (void)stop;

@end
