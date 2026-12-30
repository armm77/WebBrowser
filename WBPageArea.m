/*
   Project: WebBrowser
   Module:  WBPageArea

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBPageArea.h"
#import "WBPage.h"

static const CGFloat WBTabsHeight = 22, WBStatusHeight = 20, WBSlant = 9;

@implementation WBPageArea {
    NSArray *_pages;
    WBPage *_page;
    NSView *_place;
    NSInteger _pressed;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _pressed = -1;
        _place = [[NSView alloc] initWithFrame:[self _pageFrame]];
        [_place setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        [self addSubview:_place];
    }
    return self;
}

- (BOOL)_hasTabs { return [_pages count] > 1; }

- (NSRect)_pageFrame {
    NSRect r = [self bounds];
    r.origin.y += WBStatusHeight;
    r.size.height -= WBStatusHeight + ([self _hasTabs] ? WBTabsHeight : 0);
    // The line of the relief.
    return NSInsetRect(r, 1, 1);
}

- (void)showPage:(WBPage *)page of:(NSArray *)pages {
    _pages = [pages copy];
    [_place setFrame:[self _pageFrame]];
    if (page != _page) {
        [[_page view] setHidden:YES];
        _page = page;
    }
    if (page && [[page view] superview] != _place) {
        [[page view] setFrame:[_place bounds]];
        [_place addSubview:[page view]];
    }
    [[page view] setHidden:NO];
    [[page view] attach];
    [self setNeedsDisplay:YES];
}

- (void)update { [self setNeedsDisplayInRect:NSMakeRect(0, 0, NSWidth([self bounds]), WBStatusHeight)];
                 if ([self _hasTabs]) [self setNeedsDisplayInRect:[self _tabs]]; }

// MARK: - Tabs

- (NSRect)_tabs {
    NSRect r = [self bounds];
    return NSMakeRect(0, NSMaxY(r) - WBTabsHeight, NSWidth(r), WBTabsHeight);
}

- (NSRect)_tab:(NSUInteger)index {
    NSRect r = [self _tabs];
    CGFloat width = MIN(170, (NSWidth(r) - WBSlant - 4) / [_pages count]);
    return NSMakeRect(2 + floor(index * width), NSMinY(r), floor(width) + WBSlant, WBTabsHeight - 3);
}

- (NSRect)_closeOf:(NSUInteger)index {
    NSRect r = [self _tab:index];
    return NSMakeRect(NSMaxX(r) - WBSlant - 13, NSMinY(r) + 4, 11, 11);
}

- (void)_drawText:(NSString *)text in:(NSRect)rect color:(NSColor *)color size:(CGFloat)size {
    NSMutableParagraphStyle *style = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    [style setLineBreakMode:NSLineBreakByTruncatingTail];
    NSDictionary *look = @{ NSFontAttributeName : [NSFont systemFontOfSize:size],
                            NSForegroundColorAttributeName : color, NSParagraphStyleAttributeName : style };
    NSSize s = [text sizeWithAttributes:look];
    rect.origin.y += floor((NSHeight(rect) - s.height) / 2);
    rect.size.height = s.height;
    [text drawInRect:rect withAttributes:look];
}

- (void)_drawTab:(NSUInteger)index {
    WBPage *page = _pages[index];
    BOOL chosen = page == _page;
    NSRect r = [self _tab:index];
    CGFloat left = NSMinX(r) + .5, right = NSMaxX(r) - .5, low = NSMinY(r), high = NSMaxY(r) - .5;
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(left, low)];
    [path lineToPoint:NSMakePoint(left + WBSlant - 2, high - 2)];
    [path lineToPoint:NSMakePoint(left + WBSlant, high)];
    [path lineToPoint:NSMakePoint(right - WBSlant, high)];
    [path lineToPoint:NSMakePoint(right - WBSlant + 2, high - 2)];
    [path lineToPoint:NSMakePoint(right, low)];
    [chosen ? [NSColor controlBackgroundColor] : [NSColor colorWithCalibratedWhite:.5 alpha:1] set];
    [path fill];
    [[NSColor blackColor] set];
    [path stroke];
    [[NSColor whiteColor] set];
    NSBezierPath *light = [NSBezierPath bezierPath];
    [light moveToPoint:NSMakePoint(left + 1, low)];
    [light lineToPoint:NSMakePoint(left + WBSlant - 1, high - 2)];
    [light lineToPoint:NSMakePoint(left + WBSlant, high - 1)];
    [light lineToPoint:NSMakePoint(right - WBSlant, high - 1)];
    [light stroke];
    NSString *title = [[page title] length] ? [page title] : [[page address] length] ? [page address] : @"Untitled";
    NSRect text = NSMakeRect(left + WBSlant + 3, low, NSWidth(r) - 2 * WBSlant - 19, NSHeight(r) - 1);
    [self _drawText:title in:text color:[NSColor blackColor] size:11];
    NSRect close = [self _closeOf:index];
    [[NSColor blackColor] set];
    NSBezierPath *cross = [NSBezierPath bezierPath];
    CGFloat in = _pressed == (NSInteger)index ? 3 : 2.5;
    [cross moveToPoint:NSMakePoint(NSMinX(close) + in, NSMinY(close) + in)];
    [cross lineToPoint:NSMakePoint(NSMaxX(close) - in, NSMaxY(close) - in)];
    [cross moveToPoint:NSMakePoint(NSMinX(close) + in, NSMaxY(close) - in)];
    [cross lineToPoint:NSMakePoint(NSMaxX(close) - in, NSMinY(close) + in)];
    [cross stroke];
}

- (void)mouseDown:(NSEvent *)event {
    if (![self _hasTabs]) return;
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    for (NSUInteger i = 0; i < [_pages count]; i++) {
        if (!NSPointInRect(p, [self _tab:i])) continue;
        if (!NSPointInRect(p, NSInsetRect([self _closeOf:i], -2, -2))) { [_target pageArea:self selects:i]; return; }
        _pressed = i;
        [self setNeedsDisplayInRect:[self _tab:i]];
        NSEvent *up = [[self window] nextEventMatchingMask:NSLeftMouseUpMask];
        _pressed = -1;
        [self setNeedsDisplayInRect:[self _tab:i]];
        p = [self convertPoint:[up locationInWindow] fromView:nil];
        if (NSPointInRect(p, NSInsetRect([self _closeOf:i], -2, -2))) [_target pageArea:self closes:i];
        return;
    }
}

// MARK: - Below

- (NSString *)_status {
    if ([_page hasEnded]) return @"The engine ended. Reload to start it again.";
    if ([[_page link] length]) return [[_page link] stringByRemovingPercentEncoding] ?: [_page link];
    if ([_page isLoading]) return [NSString stringWithFormat:@"Loading %@", [[NSURL URLWithString:[_page address]] host]
                                                                              ?: @"page"];
    if ([[_page security] isEqualToString:@"mixed"]) return @"Secure page with parts that are not";
    return @"";
}

- (void)_drawStatus {
    CGFloat width = NSWidth([self bounds]), bar = [_page isLoading] ? 120 : 0;
    NSString *kind = [_page isPrivate] ? @"Private" : @"";
    CGFloat right = width - 6;
    if (bar) {
        NSRect r = NSMakeRect(right - bar, 4, bar, 12);
        NSDrawGrayBezel(r, r);
        r = NSInsetRect(r, 2, 2);
        r.size.width = floor(NSWidth(r) * MAX(0, MIN(1, [_page progress])));
        [[NSColor darkGrayColor] set];
        NSRectFill(r);
        right -= bar + 8;
    }
    if ([kind length]) {
        CGFloat w = 50;
        [self _drawText:kind in:NSMakeRect(right - w, 0, w, WBStatusHeight) color:[NSColor darkGrayColor] size:11];
        right -= w + 8;
    }
    [self _drawText:[self _status] in:NSMakeRect(8, 0, right - 8, WBStatusHeight) color:[NSColor blackColor] size:11];
}

- (void)drawRect:(NSRect)rect {
    [[NSColor controlBackgroundColor] set];
    NSRectFill(rect);
    if ([self _hasTabs] && NSIntersectsRect(rect, [self _tabs])) {
        NSRect tabs = [self _tabs];
        [[NSColor darkGrayColor] set];
        NSRectFill(tabs);
        NSUInteger chosen = [_pages indexOfObjectIdenticalTo:_page];
        for (NSUInteger i = [_pages count]; i-- > 0;) if (i != chosen) [self _drawTab:i];
        if (chosen != NSNotFound) [self _drawTab:chosen];
    }
    NSRect page = NSInsetRect([self _pageFrame], -1, -1);
    if (NSIntersectsRect(rect, page)) {
        [[NSColor darkGrayColor] set];
        NSFrameRect(page);
    }
    if (NSMinY(rect) < WBStatusHeight) [self _drawStatus];
}

@end
