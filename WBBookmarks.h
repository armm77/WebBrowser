/*
   Project: WebBrowser
   Module:  WBBookmarks

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <Foundation/Foundation.h>

// An address, a group of them or both.
@interface WBBookmark : NSObject

@property (nonatomic, copy) NSString *title, *address, *note;
@property (nonatomic, readonly) NSMutableArray *children;
@property (nonatomic, weak) WBBookmark *parent;
@property (nonatomic) BOOL isOpen, isUnreachable, hasChanged;
@property (nonatomic, strong) NSDate *added, *checked;
// What the server says of the version of the page.
@property (nonatomic, copy) NSString *signature;
// How often it is looked at, in minutes: 0 is never.
@property (nonatomic) NSInteger every;

+ (WBBookmark *)bookmark:(NSString *)address title:(NSString *)title;
- (BOOL)isInside:(WBBookmark *)other;
// This one and all those in it.
- (NSArray *)all;

@end

extern NSString *const WBBookmarksDidChange;

// The personal bookmarks, in the file of HTML that all browsers read.
@interface WBBookmarks : NSObject

+ (WBBookmarks *)sharedBookmarks;
+ (NSString *)path;

@property (nonatomic, readonly) WBBookmark *root;

- (void)insert:(WBBookmark *)item in:(WBBookmark *)group at:(NSInteger)index;
- (void)remove:(WBBookmark *)item;
- (void)changed;
- (void)save;
- (void)reload;
// The group with what is in the file, or nothing.
- (WBBookmark *)import:(NSString *)path;

// Asks the servers whether the pages are still there and whether they are new.
- (void)check:(NSArray *)items;

@end
