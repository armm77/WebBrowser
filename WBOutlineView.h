/*
   Project: WebBrowser
   Module:  WBOutlineView

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <AppKit/AppKit.h>

// A list with levels and without a title: that of the bookmarks and that of the history.
@interface WBOutlineView : NSOutlineView

- (id)selectedItem;
- (void)selectItem:(id)item;

@end

// Its delegate may also have these.
@interface NSObject (WBOutlineViewDelegate)
- (void)outlineViewOpens:(WBOutlineView *)view;
- (void)outlineViewDeletes:(WBOutlineView *)view;
@end
