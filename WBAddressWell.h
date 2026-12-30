/*
   Project: WebBrowser
   Module:  WBAddressWell

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

// The address of the page as an icon: it can be dragged, and others dropped on it.
@interface WBAddressWell : NSView {
    id target;
    SEL action;
}

- (void)setTarget:(id)object;
- (void)setAction:(SEL)selector;

@property (nonatomic, copy) NSString *address, *title;
@property (nonatomic) BOOL secure;

@end
