/*
   Project: WebBrowser
   Module:  WBBookmarks

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBBookmarks.h"

NSString *const WBBookmarksDidChange = @"WBBookmarksDidChange";

@implementation WBBookmark

- (instancetype)init {
    if ((self = [super init])) {
        _children = [NSMutableArray array];
        _title = _address = _note = _signature = @"";
        _added = [NSDate date];
    }
    return self;
}

+ (WBBookmark *)bookmark:(NSString *)address title:(NSString *)title {
    WBBookmark *item = [[WBBookmark alloc] init];
    [item setAddress:address ?: @""];
    [item setTitle:[title length] ? title : address ?: @""];
    return item;
}

- (BOOL)isInside:(WBBookmark *)other {
    for (WBBookmark *item = self; item; item = [item parent])
        if (item == other) return YES;
    return NO;
}

- (NSArray *)all {
    NSMutableArray *all = [NSMutableArray arrayWithObject:self];
    for (WBBookmark *item in _children) [all addObjectsFromArray:[item all]];
    return all;
}

@end

// MARK: - The file

static NSString *WBEscaped(NSString *text) {
    NSMutableString *s = [NSMutableString stringWithString:text ?: @""];
    NSString *signs[][2] = { { @"&", @"&amp;" }, { @"<", @"&lt;" }, { @">", @"&gt;" }, { @"\"", @"&quot;" } };
    for (int i = 0; i < 4; i++)
        [s replaceOccurrencesOfString:signs[i][0] withString:signs[i][1] options:0 range:NSMakeRange(0, [s length])];
    return s;
}

static NSString *WBPlain(NSString *text) {
    if ([text rangeOfString:@"&"].location == NSNotFound) return text;
    static NSDictionary *names;
    if (!names) names = @{ @"amp" : @"&", @"lt" : @"<", @"gt" : @">", @"quot" : @"\"", @"apos" : @"'", @"nbsp" : @" " };
    NSMutableString *s = [NSMutableString string];
    NSUInteger at = 0, length = [text length];
    while (at < length) {
        NSRange sign = [text rangeOfString:@"&" options:0 range:NSMakeRange(at, length - at)];
        if (sign.location == NSNotFound) break;
        [s appendString:[text substringWithRange:NSMakeRange(at, sign.location - at)]];
        NSRange end = [text rangeOfString:@";" options:0
                                    range:NSMakeRange(sign.location, MIN((NSUInteger)10, length - sign.location))];
        NSString *is = nil;
        if (end.location != NSNotFound) {
            NSString *name = [text substringWithRange:NSMakeRange(sign.location + 1, end.location - sign.location - 1)];
            is = names[name];
            if ([name hasPrefix:@"#"]) {
                const char *digits = [name UTF8String] + 1;
                unsigned long code = *digits == 'x' || *digits == 'X' ? strtoul(digits + 1, NULL, 16)
                                                                      : strtoul(digits, NULL, 10);
                uint32_t one = NSSwapHostIntToLittle((uint32_t)code);
                if (code) is = [[NSString alloc] initWithBytes:&one length:4 encoding:NSUTF32LittleEndianStringEncoding];
            }
        }
        [s appendString:is ?: @"&"];
        at = is ? NSMaxRange(end) : sign.location + 1;
    }
    [s appendString:[text substringFromIndex:at]];
    return s;
}

// Those of a tag: its name first, in "". The names, in lower case.
static NSDictionary *WBTag(NSString *text) {
    NSMutableDictionary *parts = [NSMutableDictionary dictionary];
    NSScanner *scanner = [NSScanner scannerWithString:text];
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSMutableCharacterSet *stops = [spaces mutableCopy];
    [stops addCharactersInString:@"="];
    NSString *name = @"";
    if ([scanner scanUpToCharactersFromSet:spaces intoString:&name]) parts[@""] = [name lowercaseString];
    while (![scanner isAtEnd] && [scanner scanUpToCharactersFromSet:stops intoString:&name]) {
        NSString *value = @"";
        if ([scanner scanString:@"=" intoString:NULL]) {
            if ([scanner scanString:@"\"" intoString:NULL]) {
                [scanner scanUpToString:@"\"" intoString:&value];
                [scanner scanString:@"\"" intoString:NULL];
            } else [scanner scanUpToCharactersFromSet:spaces intoString:&value];
        }
        parts[[name lowercaseString]] = WBPlain(value);
    }
    return parts;
}

static NSDate *WBDate(NSString *seconds) {
    return [seconds doubleValue] > 0 ? [NSDate dateWithTimeIntervalSince1970:[seconds doubleValue]] : nil;
}

@interface WBBookmarks () <NSURLConnectionDelegate>
@end

@implementation WBBookmarks {
    BOOL _changed;
    NSMutableArray *_toCheck;
    NSURLConnection *_connection;
    WBBookmark *_checking;
}

+ (WBBookmarks *)sharedBookmarks {
    static WBBookmarks *bookmarks;
    if (!bookmarks) bookmarks = [[WBBookmarks alloc] init];
    return bookmarks;
}

+ (NSString *)path {
    NSString *path = [[NSUserDefaults standardUserDefaults] stringForKey:@"BookmarksFile"];
    if ([path length]) return [path stringByExpandingTildeInPath];
    return [[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject]
        stringByAppendingPathComponent:@"WebBrowser/Bookmarks.html"];
}

- (instancetype)init {
    if ((self = [super init])) {
        _toCheck = [NSMutableArray array];
        [self reload];
        [NSTimer scheduledTimerWithTimeInterval:300 target:self selector:@selector(_checkDue:) userInfo:nil repeats:YES];
    }
    return self;
}

- (void)reload {
    _root = [self import:[WBBookmarks path]] ?: [[WBBookmark alloc] init];
    [[NSNotificationCenter defaultCenter] postNotificationName:WBBookmarksDidChange object:self];
}

// Reads that of Netscape, which all write, and that of OmniWeb: a list may follow any item.
- (WBBookmark *)import:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] : nil;
    if (!text) return nil;
    WBBookmark *root = [[WBBookmark alloc] init], *group = root, *last = nil;
    NSMutableString *title = nil;
    NSScanner *scanner = [NSScanner scannerWithString:text];
    [scanner setCharactersToBeSkipped:nil];
    while (![scanner isAtEnd]) {
        NSString *words = nil, *inside = @"";
        if ([scanner scanUpToString:@"<" intoString:&words]) {
            if (title) [title appendString:WBPlain(words)];
            else if (last) {
                words = [WBPlain(words) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if ([words length]) [last setNote:[[last note] length]
                    ? [[last note] stringByAppendingFormat:@"\n%@", words] : words];
            }
        }
        if (![scanner scanString:@"<" intoString:NULL]) break;
        if ([scanner scanString:@"!--" intoString:NULL]) {
            [scanner scanUpToString:@"-->" intoString:NULL];
            [scanner scanString:@"-->" intoString:NULL];
            continue;
        }
        [scanner scanUpToString:@">" intoString:&inside];
        [scanner scanString:@">" intoString:NULL];
        NSDictionary *tag = WBTag(inside);
        NSString *name = tag[@""];
        if ([name isEqualToString:@"a"] || [name isEqualToString:@"h3"]) {
            last = [[WBBookmark alloc] init];
            [last setAddress:tag[@"href"]];
            if (![last address]) [last setAddress:@""];
            [last setAdded:WBDate(tag[@"add_date"])];
            [last setChecked:WBDate(tag[@"last_checked"])];
            [last setSignature:tag[@"etag"] ?: @""];
            [last setEvery:[tag[@"check_every"] integerValue]];
            [last setIsUnreachable:tag[@"unreachable"] != nil];
            [last setHasChanged:tag[@"changed"] != nil];
            [last setIsOpen:!tag[@"folded"]];
            [last setParent:group];
            [[group children] addObject:last];
            title = [NSMutableString string];
        } else if ([name isEqualToString:@"/a"] || [name isEqualToString:@"/h3"]) {
            [last setTitle:[title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
            title = nil;
        } else if ([name isEqualToString:@"dl"] || [name isEqualToString:@"ul"]) {
            if (last) {
                if (tag[@"x-collapsed"]) [last setIsOpen:NO];
                group = last;
            }
            last = nil;
        } else if ([name isEqualToString:@"/dl"] || [name isEqualToString:@"/ul"]) {
            if ([group parent]) group = [group parent];
            last = nil;
        } else if ([name isEqualToString:@"title"] || [name isEqualToString:@"h1"]) last = nil;
    }
    return root;
}

- (void)_write:(WBBookmark *)group in:(NSMutableString *)text margin:(NSString *)margin {
    [text appendFormat:@"%@<DL><p>\n", margin];
    NSString *inner = [margin stringByAppendingString:@"    "];
    for (WBBookmark *item in [group children]) {
        // A group without an address, as the rest of the browsers write it.
        BOOL address = [[item address] length] || ![[item children] count];
        [text appendFormat:@"%@<DT><%@", inner, address ? @"A" : @"H3"];
        if (address) [text appendFormat:@" HREF=\"%@\"", WBEscaped([item address])];
        if ([item added]) [text appendFormat:@" ADD_DATE=\"%.0f\"", [[item added] timeIntervalSince1970]];
        if ([item checked]) [text appendFormat:@" LAST_CHECKED=\"%.0f\"", [[item checked] timeIntervalSince1970]];
        if ([[item signature] length]) [text appendFormat:@" ETAG=\"%@\"", WBEscaped([item signature])];
        if ([item every]) [text appendFormat:@" CHECK_EVERY=\"%d\"", (int)[item every]];
        if ([item isUnreachable]) [text appendString:@" UNREACHABLE"];
        if ([item hasChanged]) [text appendString:@" CHANGED"];
        if ([[item children] count] && ![item isOpen]) [text appendString:@" FOLDED"];
        [text appendFormat:@">%@</%@>\n", WBEscaped([item title]), address ? @"A" : @"H3"];
        if ([[item note] length]) [text appendFormat:@"%@<DD>%@\n", inner, WBEscaped([item note])];
        if ([[item children] count]) [self _write:item in:text margin:inner];
    }
    [text appendFormat:@"%@</DL><p>\n", margin];
}

- (void)changed {
    if (!_changed) [self performSelector:@selector(save) withObject:nil afterDelay:2];
    _changed = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:WBBookmarksDidChange object:self];
}

- (void)save {
    if (!_changed) return;
    _changed = NO;
    NSMutableString *text = [NSMutableString stringWithString:
        @"<!DOCTYPE NETSCAPE-Bookmark-file-1>\n"
        @"<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">\n"
        @"<TITLE>Bookmarks</TITLE>\n<H1>Bookmarks</H1>\n"];
    [self _write:_root in:text margin:@""];
    NSString *path = [WBBookmarks path];
    [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
                              withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL])
        NSLog(@"The bookmarks were not saved in %@", path);
}

- (void)insert:(WBBookmark *)item in:(WBBookmark *)group at:(NSInteger)index {
    if (!group) group = _root;
    NSUInteger count = [[group children] count];
    [item setParent:group];
    [[group children] insertObject:item atIndex:index < 0 || (NSUInteger)index > count ? count : (NSUInteger)index];
    [self changed];
}

- (void)remove:(WBBookmark *)item {
    [_toCheck removeObjectsInArray:[item all]];
    [[[item parent] children] removeObjectIdenticalTo:item];
    [item setParent:nil];
    [self changed];
}

// MARK: - Changes in the pages

- (void)_checkDue:(NSTimer *)timer {
    NSMutableArray *due = [NSMutableArray array];
    for (WBBookmark *item in [_root all])
        if ([item every] && (![item checked] || -[[item checked] timeIntervalSinceNow] >= [item every] * 60))
            [due addObject:item];
    if ([due count]) [self check:due];
}

- (void)check:(NSArray *)items {
    for (WBBookmark *item in items)
        if ([[item address] hasPrefix:@"http"] && [_toCheck indexOfObjectIdenticalTo:item] == NSNotFound)
            [_toCheck addObject:item];
    if (!_connection) [self _next];
}

- (void)_next {
    _connection = nil;
    while ([_toCheck count] && !_connection) {
        NSURL *url = [NSURL URLWithString:[_toCheck[0] address]];
        if (!url) { [_toCheck removeObjectAtIndex:0]; continue; }
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
            cachePolicy:NSURLRequestReloadIgnoringCacheData timeoutInterval:20];
        [request setHTTPMethod:@"HEAD"];
        _connection = [NSURLConnection connectionWithRequest:request delegate:self];
        _checking = _toCheck[0];
        [_toCheck removeObjectAtIndex:0];
    }
}

- (void)_checked:(NSHTTPURLResponse *)response {
    WBBookmark *item = _checking;
    [item setChecked:[NSDate date]];
    NSInteger code = [response respondsToSelector:@selector(statusCode)] ? [response statusCode] : 0;
    // Some servers do not want to be asked in this way, but they are there.
    [item setIsUnreachable:!response || code == 404 || code == 410 || code >= 500];
    if (code >= 200 && code < 300) {
        NSString *is = nil;
        for (NSString *name in @[ @"etag", @"last-modified" ])
            for (NSString *key in [response allHeaderFields])
                if (!is && [[key lowercaseString] isEqualToString:name]) is = [response allHeaderFields][key];
        if ([is length]) {
            if ([[item signature] length] && ![[item signature] isEqualToString:is]) [item setHasChanged:YES];
            [item setSignature:is];
        }
    }
    [self changed];
    [self performSelector:@selector(_next) withObject:nil afterDelay:0];
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if (connection != _connection) return;
    [connection cancel];
    [self _checked:(NSHTTPURLResponse *)response];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    if (connection == _connection) [self _checked:nil];
}

@end
