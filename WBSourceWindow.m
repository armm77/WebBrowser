/*
   Project: WebBrowser
   Module:  WBSourceWindow

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBSourceWindow.h"

@implementation WBSourceWindow {
    NSWindow *_window;
}

static NSMutableArray *WBSources;

+ (void)showSource:(NSData *)data title:(NSString *)title {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    if (!WBSources) WBSources = [NSMutableArray array];
    [WBSources addObject:[[WBSourceWindow alloc] initWithText:text title:title]];
}

- (instancetype)initWithText:(NSString *)text title:(NSString *)title {
    if ((self = [super init])) {
        CGFloat step = 24 * ([WBSources count] % 8);
        _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(180 + step, 220 - step, 640, 500)
            styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask | NSResizableWindowMask
            backing:NSBackingStoreBuffered defer:YES];
        [_window setReleasedWhenClosed:NO];
        [_window setTitle:[@"Source of " stringByAppendingString:title]];
        [_window setDelegate:(id)self];
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:[[_window contentView] bounds]];
        [scroll setHasVerticalScroller:YES];
        [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        NSSize size = [scroll contentSize];
        NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
        [view setMinSize:size];
        [view setMaxSize:NSMakeSize(1e7, 1e7)];
        [view setVerticallyResizable:YES];
        [view setAutoresizingMask:NSViewWidthSizable];
        [[view textContainer] setWidthTracksTextView:YES];
        [view setEditable:NO];
        [[view textStorage] setAttributedString:[WBSourceWindow _colored:text]];
        [scroll setDocumentView:view];
        [[_window contentView] addSubview:scroll];
        [_window makeFirstResponder:view];
        [_window makeKeyAndOrderFront:nil];
    }
    return self;
}

- (void)windowWillClose:(NSNotification *)notification {
    [_window setDelegate:nil];
    [WBSources performSelector:@selector(removeObject:) withObject:self afterDelay:0];
}

+ (NSAttributedString *)_colored:(NSString *)text {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:text
        attributes:@{ NSFontAttributeName : [NSFont userFixedPitchFontOfSize:12] }];
    // Each part that is not text, its values inside, and the names that stand for a character.
    NSColor *tag = [NSColor colorWithCalibratedRed:0 green:0 blue:.6 alpha:1],
        *value = [NSColor colorWithCalibratedRed:.6 green:0 blue:0 alpha:1],
        *comment = [NSColor colorWithCalibratedRed:0 green:.45 blue:0 alpha:1],
        *entity = [NSColor colorWithCalibratedRed:.5 green:0 blue:.5 alpha:1];
    NSUInteger length = [text length], i = 0;
    // Very long ones are shown as they are: coloring them would take too long.
    if (length > 2000000) return s;
    unichar *c = malloc((length + 1) * sizeof(unichar));
    [text getCharacters:c range:NSMakeRange(0, length)];
    c[length] = 0;
    [s beginEditing];
    while (i < length) {
        NSUInteger from = i;
        if (c[i] == '&') {
            while (i < length && i - from < 12 && c[i] != ';' && c[i] > ' ' && c[i] != '<') i++;
            if (c[i] == ';') [s addAttribute:NSForegroundColorAttributeName value:entity
                                       range:NSMakeRange(from, ++i - from)];
            else i = from + 1;
        } else if (c[i] == '<' && i + 3 < length && c[i + 1] == '!' && c[i + 2] == '-' && c[i + 3] == '-') {
            NSRange end = [text rangeOfString:@"-->" options:0 range:NSMakeRange(i + 4, length - i - 4)];
            i = end.length ? NSMaxRange(end) : length;
            [s addAttribute:NSForegroundColorAttributeName value:comment range:NSMakeRange(from, i - from)];
        } else if (c[i] == '<' && (isalpha(c[i + 1]) || c[i + 1] == '/' || c[i + 1] == '!')) {
            NSMutableArray *values = [NSMutableArray array];
            while (i < length && c[i] != '>') {
                if (c[i] == '"' || c[i] == '\'') {
                    NSUInteger open = i;
                    for (i++; i < length && c[i] != c[open]; i++);
                    [values addObject:[NSValue valueWithRange:NSMakeRange(open, MIN(i + 1, length) - open)]];
                }
                i++;
            }
            i = MIN(i + 1, length);
            [s addAttribute:NSForegroundColorAttributeName value:tag range:NSMakeRange(from, i - from)];
            for (NSValue *v in values) [s addAttribute:NSForegroundColorAttributeName value:value range:[v rangeValue]];
            // What is inside is not HTML.
            for (NSString *name in @[ @"script", @"style" ]) {
                NSUInteger n = [name length];
                if (from + n + 1 >= length || [text compare:name options:NSCaseInsensitiveSearch
                                                      range:NSMakeRange(from + 1, n)] != NSOrderedSame) continue;
                NSRange end = [text rangeOfString:[@"</" stringByAppendingString:name] options:NSCaseInsensitiveSearch
                                            range:NSMakeRange(i, length - i)];
                i = end.length ? end.location : length;
            }
        } else i++;
    }
    [s endEditing];
    free(c);
    return s;
}

@end
