/*
   Project: WebBrowser
   Module:  WBAddressWell

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBAddressWell.h"

@implementation WBAddressWell

- (void)setTarget:(id)object { target = object; }
- (void)setAction:(SEL)selector { action = selector; }

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame]))
        [self registerForDraggedTypes:@[ NSURLPboardType, NSStringPboardType, NSFilenamesPboardType ]];
    return self;
}

- (void)setSecure:(BOOL)secure {
    _secure = secure;
    [self setNeedsDisplay:YES];
}

- (NSImage *)_image { return [NSImage imageNamed:_secure ? @"URL_Secure" : @"URL"]; }

- (void)drawRect:(NSRect)rect {
    NSDrawGrayBezel([self bounds], rect);
    NSImage *image = [self _image];
    NSSize s = [image size], all = [self bounds].size;
    [image compositeToPoint:NSMakePoint(floor((all.width - s.width) / 2), floor((all.height - s.height) / 2))
                  operation:NSCompositeSourceOver];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (void)mouseDown:(NSEvent *)event {
    if (![_address length]) return;
    NSPoint from = [event locationInWindow];
    NSEvent *next;
    do {
        next = [[self window] nextEventMatchingMask:NSLeftMouseUpMask | NSLeftMouseDraggedMask];
        if ([next type] == NSLeftMouseUp) return;
    } while (fabs([next locationInWindow].x - from.x) < 3 && fabs([next locationInWindow].y - from.y) < 3);
    NSPasteboard *board = [NSPasteboard pasteboardWithName:NSDragPboard];
    NSURL *url = [NSURL URLWithString:_address];
    [board declareTypes:url ? @[ NSURLPboardType, NSStringPboardType ] : @[ NSStringPboardType ] owner:nil];
    [url writeToPasteboard:board];
    [board setString:_address forType:NSStringPboardType];
    [self dragImage:[self _image] at:NSMakePoint(2, 2) offset:NSZeroSize event:event pasteboard:board source:self
          slideBack:YES];
}

- (NSDragOperation)draggingSourceOperationMaskForLocal:(BOOL)local { return NSDragOperationCopy | NSDragOperationLink; }

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info {
    return [info draggingSource] == self ? NSDragOperationNone
        : [info draggingSourceOperationMask] & (NSDragOperationCopy | NSDragOperationLink);
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
    NSPasteboard *board = [info draggingPasteboard];
    NSArray *files = [board propertyListForType:NSFilenamesPboardType];
    NSString *address = [[NSURL URLFromPasteboard:board] absoluteString] ?: [board stringForType:NSStringPboardType];
    if ([files count]) address = [[NSURL fileURLWithPath:files[0]] absoluteString];
    if (![address length]) return NO;
    _address = [address copy];
    [NSApp sendAction:action to:target from:self];
    return YES;
}

@end
