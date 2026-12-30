/*
   Project: WebBrowser
   Module:  WBFilter

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBFilter.h"
#import "WBEngine.h"

static NSString *const WBListAddress = @"https://easylist.to/easylist/easylist.txt";
// It changes with the way of writing the rules, so that the old ones are made again.
static const int WBRulesVersion = 1;
// WebKit takes no more than 150000.
static const NSUInteger WBMostRules = 140000;

@implementation WBFilter {
    NSString *_what, *_making, *_used;
    NSURLConnection *_connection;
    NSMutableData *_received;
}

+ (WBFilter *)sharedFilter {
    static WBFilter *filter;
    if (!filter) filter = [[WBFilter alloc] init];
    return filter;
}

- (instancetype)init {
    if ((self = [super init]))
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_news:) name:@"WBEngineNews" object:nil];
    return self;
}

static NSString *WBPlace(NSSearchPathDirectory place, NSString *name) {
    return [[[NSSearchPathForDirectoriesInDomains(place, NSUserDomainMask, YES) firstObject]
        stringByAppendingPathComponent:@"WebBrowser"] stringByAppendingPathComponent:name];
}

- (NSString *)_newList { return WBPlace(NSApplicationSupportDirectory, @"Advertisements.txt"); }

- (NSString *)_list {
    NSString *path = [self _newList];
    return [[NSFileManager defaultManager] fileExistsAtPath:path] ? path
        : [[NSBundle mainBundle] pathForResource:@"Advertisements" ofType:@"txt"];
}

- (void)_changed { [[NSNotificationCenter defaultCenter] postNotificationName:@"WBFilterChanged" object:self]; }
- (void)_say:(NSString *)what { _what = [what copy]; [self _changed]; }
- (BOOL)isBusy { return _connection || _making; }

- (NSString *)status {
    if (_connection) return @"Receiving the list...";
    if (_making) return @"Preparing the list...";
    if (_what) return _what;
    NSString *path = [self _newList];
    NSDictionary *about = [[NSFileManager defaultManager] fileAttributesAtPath:path traverseLink:YES];
    return about ? [@"EasyList, brought on " stringByAppendingString:[[about fileModificationDate]
                       descriptionWithCalendarFormat:@"%e %B %Y" timeZone:nil locale:nil]]
                 : @"The short list that comes with the browser";
}

// MARK: - The engine

- (void)_use:(NSString *)path {
    if ([path isEqualToString:_used]) return;
    _used = [path copy];
    [[WBEngine sharedEngine] setOption:@"filter" value:path];
}

- (void)apply {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [[WBEngine sharedEngine] setOption:@"allowed"
        value:[[defaults arrayForKey:@"AdvertisementSites"] ?: @[] componentsJoinedByString:@" "]];
    NSString *list = [self _list];
    if (![defaults boolForKey:@"HideAdvertisements"] || !list) { [self _use:@""]; return; }
    NSDictionary *about = [[NSFileManager defaultManager] fileAttributesAtPath:list traverseLink:YES];
    NSString *path = WBPlace(NSCachesDirectory, [NSString stringWithFormat:@"Rules-%d-%.0f-%llu.json", WBRulesVersion,
        [[about fileModificationDate] timeIntervalSince1970], [about fileSize]]);
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) { [self _use:path]; return; }
    if ([_making isEqualToString:path]) return;
    _making = path;
    [self _changed];
    [NSThread detachNewThreadSelector:@selector(_make:) toTarget:self withObject:@[ list, path ]];
}

- (void)_make:(NSArray *)paths {
    @autoreleasepool {
        NSData *data = [NSData dataWithContentsOfFile:paths[0]];
        NSString *list = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
            ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        NSUInteger count = 0;
        NSData *rules = [WBFilter rulesFrom:list count:&count];
        NSString *directory = [paths[1] stringByDeletingLastPathComponent];
        NSFileManager *files = [[NSFileManager alloc] init];
        [files createDirectoryAtPath:directory withIntermediateDirectories:YES
                          attributes:@{ NSFilePosixPermissions : @0700 } error:NULL];
        BOOL made = count && [rules writeToFile:paths[1] atomically:YES];
        if (made) for (NSString *name in [files contentsOfDirectoryAtPath:directory error:NULL])
            if ([name hasPrefix:@"Rules-"] && ![name isEqualToString:[paths[1] lastPathComponent]])
                [files removeItemAtPath:[directory stringByAppendingPathComponent:name] error:NULL];
        [self performSelectorOnMainThread:@selector(_made:) withObject:made ? paths[1] : nil waitUntilDone:NO];
    }
}

- (void)_made:(NSString *)path {
    _making = nil;
    if (!path) [self _say:@"The list could not be prepared."];
    else [self apply];
    [self _changed];
}

- (void)_news:(NSNotification *)notification {
    if (![[notification userInfo][@"what"] isEqualToString:@"filter"]) return;
    NSString *error = [[notification userInfo][@"parts"] firstObject];
    if ([error length]) NSLog(@"The list of advertisements is not used: %@", error);
    [self _say:[error length] ? @"The engine could not use the list." : nil];
}

// MARK: - A new list

- (void)update {
    if ([self isBusy]) return;
    _received = [NSMutableData data];
    _connection = [NSURLConnection connectionWithRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:WBListAddress]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60] delegate:self];
    [self _changed];
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response { [_received setLength:0]; }

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    // It is of some two megabytes.
    if ([_received length] < 50000000) [_received appendData:data];
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    _connection = nil;
    _received = nil;
    [self _say:@"The list could not be received."];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    NSData *data = _received;
    _connection = nil;
    _received = nil;
    // An error of the site, or the page of a network that asks to sign in, is not a list.
    if ([data length] < 10000 || strncmp([data bytes], "[Adblock", 8)) { [self _say:@"What was received is not a list."]; return; }
    NSString *path = [self _newList];
    [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
        withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:NULL];
    if (![data writeToFile:path atomically:YES]) { [self _say:@"The list could not be saved."]; return; }
    _what = nil;
    [self apply];
    [self _changed];
}

// MARK: - The rules

static NSString *WBString(NSString *text) {
    NSMutableString *s = [NSMutableString stringWithString:@"\""];
    for (NSUInteger i = 0; i < [text length]; i++) {
        unichar c = [text characterAtIndex:i];
        if (c == '"' || c == '\\') [s appendFormat:@"\\%C", c];
        else if (c < 32 || c > 126) [s appendFormat:@"\\u%04x", c];
        else [s appendFormat:@"%C", c];
    }
    [s appendString:@"\""];
    return s;
}

static NSString *WBList(NSArray *texts) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *text in texts) [all addObject:WBString(text)];
    return [NSString stringWithFormat:@"[%@]", [all componentsJoinedByString:@","]];
}

static BOOL WBIsPlain(NSString *text) {
    for (NSUInteger i = 0; i < [text length]; i++) if ([text characterAtIndex:i] > 126) return NO;
    return YES;
}

// Those of a list of sites, apart: "a.com" and "~b.com". WebKit takes only one of the two kinds.
static void WBSites(NSArray *names, NSMutableArray *in, NSMutableArray *out) {
    for (NSString *name in names) {
        BOOL not = [name hasPrefix:@"~"];
        NSString *site = [[not ? [name substringFromIndex:1] : name lowercaseString]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (![site length] || !WBIsPlain(site) || [site rangeOfString:@"*"].length || [site hasPrefix:@"/"]) continue;
        [not ? out : in addObject:[@"*" stringByAppendingString:site]];
    }
}

// The pattern of an address as the regular expressions of WebKit, that have neither | nor \w.
static NSString *WBExpression(NSString *pattern) {
    NSMutableString *s = [NSMutableString string];
    if ([pattern hasPrefix:@"||"]) {
        [s appendString:@"^[a-z]+://([^/]+\\.)?"];
        pattern = [pattern substringFromIndex:2];
    } else if ([pattern hasPrefix:@"|"]) {
        [s appendString:@"^"];
        pattern = [pattern substringFromIndex:1];
    }
    BOOL end = [pattern hasSuffix:@"|"];
    if (end) pattern = [pattern substringToIndex:[pattern length] - 1];
    while (!end && [pattern hasSuffix:@"*"]) pattern = [pattern substringToIndex:[pattern length] - 1];
    while (![s length] && [pattern hasPrefix:@"*"]) pattern = [pattern substringFromIndex:1];
    if (![pattern length]) return nil;
    BOOL host = [s hasPrefix:@"^["] && [pattern rangeOfString:@"/"].location == NSNotFound;
    for (NSUInteger i = 0; i < [pattern length]; i++) {
        unichar c = [pattern characterAtIndex:i];
        if (c > 126 || c == ' ') return nil;
        if (c == '*') [s appendString:@".*"];
        // What separates the parts of an address, or its end.
        else if (c == '^') [s appendString:i + 1 < [pattern length] ? @"[/:?&=]" : host ? @"[/:]" : @"([/:?&=].*)?$"];
        else if (strchr(".+?$()[]{}|\\", c)) [s appendFormat:@"\\%C", c];
        else [s appendFormat:@"%C", c];
    }
    if (end) [s appendString:@"$"];
    return s;
}

// A line about what is loaded; nil if it asks for something that WebKit does not do.
static NSString *WBAddressRule(NSString *line, BOOL allow) {
    static NSDictionary *types;
    static NSSet *ignored;
    if (!types) types = @{ @"script" : @"script", @"image" : @"image", @"stylesheet" : @"style-sheet", @"font" : @"font",
        @"media" : @"media", @"xmlhttprequest" : @"fetch", @"websocket" : @"websocket", @"ping" : @"ping",
        @"other" : @"other", @"popup" : @"popup", @"subdocument" : @"document" };
    if (!ignored) ignored = [NSSet setWithObjects:@"all", @"important", @"object", @"_", nil];
    NSMutableArray *kinds = [NSMutableArray array], *others = [NSMutableArray array];
    NSMutableArray *in = [NSMutableArray array], *out = [NSMutableArray array];
    NSString *party = nil;
    BOOL cased = NO, inside = NO;
    NSRange options = [line rangeOfString:@"$" options:NSBackwardsSearch];
    NSString *pattern = line;
    if (options.length && NSMaxRange(options) < [line length]) {
        pattern = [line substringToIndex:options.location];
        for (NSString *option in [[line substringFromIndex:NSMaxRange(options)] componentsSeparatedByString:@","]) {
            BOOL not = [option hasPrefix:@"~"];
            NSString *name = not ? [option substringFromIndex:1] : option;
            if ([name isEqualToString:@"third-party"] || [name isEqualToString:@"3p"]) party = not ? @"first-party" : @"third-party";
            else if ([name isEqualToString:@"match-case"]) cased = YES;
            else if ([name hasPrefix:@"domain="]) {
                NSArray *names = [[name substringFromIndex:7] componentsSeparatedByString:@"|"];
                WBSites(names, in, out);
                // It was only for sites that cannot be said: without them it would be for all.
                if (![in count] && ![out count]) return nil;
                if (![in count]) for (NSString *one in names) if (![one hasPrefix:@"~"]) return nil;
            } else if (types[name]) {
                if (not) [others addObject:types[name]];
                else [kinds addObject:types[name]];
                if ([name isEqualToString:@"subdocument"]) inside = !not;
            } else if (![ignored containsObject:name]) return nil;
        }
    }
    // A regular expression: WebKit takes only some.
    if ([pattern hasPrefix:@"/"] && [pattern hasSuffix:@"/"] && [pattern length] > 1) return nil;
    NSString *expression = WBExpression(pattern);
    // One or two letters would be in every address.
    if (!expression || ([pattern length] < 4 && ![in count])) return nil;
    if ([in count] && [out count]) [out removeAllObjects];
    NSMutableString *s = [NSMutableString stringWithFormat:@"{\"trigger\":{\"url-filter\":%@", WBString(expression)];
    if (cased) [s appendString:@",\"url-filter-is-case-sensitive\":true"];
    if ([in count]) [s appendFormat:@",\"if-domain\":%@", WBList(in)];
    else if ([out count]) [s appendFormat:@",\"unless-domain\":%@", WBList(out)];
    if (party) [s appendFormat:@",\"load-type\":[\"%@\"]", party];
    // Not the page itself, that would be left blank: only what is in it.
    if (![kinds count])
        for (NSString *kind in @[ @"script", @"image", @"style-sheet", @"font", @"media", @"fetch", @"websocket", @"ping", @"other" ])
            if (![others containsObject:kind]) [kinds addObject:kind];
    if (inside && [kinds count] > 1) [kinds removeObject:@"document"];
    [s appendFormat:@",\"resource-type\":%@", WBList(kinds)];
    if (inside && [kinds count] == 1) [s appendString:@",\"load-context\":[\"child-frame\"]"];
    [s appendFormat:@"},\"action\":{\"type\":\"%@\"}}", allow ? @"ignore-previous-rules" : @"block"];
    return s;
}

static NSString *WBHidingRule(NSString *selector, NSArray *in, NSArray *out) {
    NSMutableString *s = [NSMutableString stringWithString:@"{\"trigger\":{\"url-filter\":\".*\""];
    if ([in count]) [s appendFormat:@",\"if-domain\":%@", WBList(in)];
    else if ([out count]) [s appendFormat:@",\"unless-domain\":%@", WBList(out)];
    [s appendFormat:@"},\"action\":{\"type\":\"css-display-none\",\"selector\":%@}}", WBString(selector)];
    return s;
}

+ (NSData *)rulesFrom:(NSString *)list count:(NSUInteger *)count {
    NSMutableArray *hidden = [NSMutableArray array], *hiding = [NSMutableArray array];
    NSMutableArray *blocking = [NSMutableArray array], *allowing = [NSMutableArray array];
    NSMutableDictionary *shown = [NSMutableDictionary dictionary];
    for (NSString *whole in [list componentsSeparatedByString:@"\n"]) @autoreleasepool {
        NSString *line = [whole stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![line length] || [line hasPrefix:@"!"] || [line hasPrefix:@"["]) continue;
        NSRange mark = [line rangeOfString:@"##"], not = [line rangeOfString:@"#@#"];
        if (not.length) {
            NSString *selector = [line substringFromIndex:NSMaxRange(not)];
            NSMutableArray *in = [NSMutableArray array], *out = [NSMutableArray array];
            WBSites([[line substringToIndex:not.location] componentsSeparatedByString:@","], in, out);
            if (!shown[selector]) shown[selector] = [NSMutableArray array];
            [shown[selector] addObjectsFromArray:in];
        } else if (mark.length) [hidden addObject:@[ [line substringToIndex:mark.location], [line substringFromIndex:NSMaxRange(mark)] ]];
        // The rest of the kinds with # are not for WebKit.
        else if ([line rangeOfString:@"#?#"].length || [line rangeOfString:@"#$#"].length) continue;
        else {
            BOOL allow = [line hasPrefix:@"@@"];
            NSString *rule = WBAddressRule(allow ? [line substringFromIndex:2] : line, allow);
            if (rule) [allow ? allowing : blocking addObject:rule];
        }
    }
    for (NSArray *pair in hidden) @autoreleasepool {
        NSMutableArray *in = [NSMutableArray array], *out = [NSMutableArray array];
        WBSites([pair[0] componentsSeparatedByString:@","], in, out);
        // The same as above: it was only for sites that cannot be said.
        if ([pair[0] length] && ![in count] && ![out count]) continue;
        // A + before an advertisement is a piece of a program, not of a style.
        if (!WBIsPlain(pair[1]) || [pair[1] hasPrefix:@"+"] || [pair[1] rangeOfString:@":-abp-"].length) continue;
        if (![in count]) [out addObjectsFromArray:shown[pair[1]]];
        else [in removeObjectsInArray:shown[pair[1]]];
        if ([pair[0] length] && ![in count] && ![out count]) continue;
        [hiding addObject:WBHidingRule(pair[1], in, out)];
    }
    // What is allowed goes after what is not. If there are too many, those that hide are the ones to leave.
    NSUInteger room = WBMostRules - MIN(WBMostRules, [blocking count] + [allowing count]);
    if ([hiding count] > room) [hiding removeObjectsInRange:NSMakeRange(room, [hiding count] - room)];
    NSMutableArray *all = [NSMutableArray arrayWithArray:blocking];
    [all addObjectsFromArray:allowing];
    [all addObjectsFromArray:hiding];
    if (count) *count = [all count];
    return [[NSString stringWithFormat:@"[%@]", [all componentsJoinedByString:@",\n"]] dataUsingEncoding:NSUTF8StringEncoding];
}

@end
