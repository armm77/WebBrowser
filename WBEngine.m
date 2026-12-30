/*
   Project: WebBrowser
   Module:  WBEngine

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBEngine.h"
#include <errno.h>
#include <unistd.h>

static NSString *WBEscaped(NSString *part) {
    NSMutableString *s = [part mutableCopy];
    [s replaceOccurrencesOfString:@"\\" withString:@"\\\\" options:0 range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"\n" withString:@"\\n" options:0 range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"\t" withString:@"\\t" options:0 range:NSMakeRange(0, [s length])];
    return s;
}

static NSString *WBPlain(NSString *part) {
    if ([part rangeOfString:@"\\"].location == NSNotFound) return part;
    NSMutableString *s = [NSMutableString string];
    for (NSUInteger i = 0; i < [part length]; i++) {
        unichar c = [part characterAtIndex:i];
        if (c == '\\' && i + 1 < [part length]) {
            c = [part characterAtIndex:++i];
            if (c == 'n') c = '\n';
            if (c == 't') c = '\t';
        }
        [s appendString:[NSString stringWithCharacters:&c length:1]];
    }
    return s;
}

@implementation WBEngine {
    NSTask *_task;
    NSFileHandle *_orders, *_news;
    NSMutableData *_pending;
    NSMutableDictionary *_clients, *_options;
    int _last;
}

+ (WBEngine *)sharedEngine {
    static WBEngine *engine;
    if (!engine) engine = [[WBEngine alloc] init];
    return engine;
}

- (instancetype)init {
    if ((self = [super init])) {
        _clients = [NSMutableDictionary dictionary];
        _options = [NSMutableDictionary dictionary];
    }
    return self;
}

static NSString *WBDirectory(NSSearchPathDirectory place) {
    NSString *path = [[NSSearchPathForDirectoriesInDomains(place, NSUserDomainMask, YES) firstObject]
        stringByAppendingPathComponent:@"WebBrowser"];
    // What was visited is only for the person.
    [[NSFileManager defaultManager] createDirectoryAtPath:path withIntermediateDirectories:YES
                                               attributes:@{ NSFilePosixPermissions : @0700 } error:NULL];
    return path;
}

- (void)_start {
    if (_task) return;
    NSString *path = [[NSBundle mainBundle] pathForResource:@"WebBrowserEngine" ofType:nil];
    if (!path) return;
    NSPipe *orders = [NSPipe pipe], *news = [NSPipe pipe];
    _pending = [NSMutableData data];
    _task = [[NSTask alloc] init];
    [_task setLaunchPath:path];
    [_task setArguments:@[ WBDirectory(NSApplicationSupportDirectory), WBDirectory(NSCachesDirectory), @"1" ]];
    [_task setStandardInput:orders];
    [_task setStandardOutput:news];
    _orders = [orders fileHandleForWriting];
    _news = [news fileHandleForReading];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_received:)
                                                 name:NSFileHandleReadCompletionNotification object:_news];
    [self _wait];
    @try {
        [_task launch];
    } @catch (NSException *exception) {
        NSLog(@"The engine did not start: %@", exception);
        [self _ended];
        return;
    }
    // Only the engine may hold its end, or its death would not be known.
    [[orders fileHandleForReading] closeFile];
    [[news fileHandleForWriting] closeFile];
    for (NSString *name in _options) [self _write:@[ @"option", @"0", name, _options[name] ]];
}

- (void)_wait {
    [_news readInBackgroundAndNotifyForModes:@[ NSDefaultRunLoopMode, NSModalPanelRunLoopMode,
                                                NSEventTrackingRunLoopMode ]];
}

- (void)_write:(NSArray *)parts {
    NSMutableArray *line = [NSMutableArray array];
    for (NSString *part in parts) [line addObject:WBEscaped(part)];
    NSData *data = [[[line componentsJoinedByString:@"\t"] stringByAppendingString:@"\n"]
        dataUsingEncoding:NSUTF8StringEncoding];
    const char *bytes = [data bytes];
    for (NSUInteger done = 0; _orders && done < [data length];) {
        ssize_t n = write([_orders fileDescriptor], bytes + done, [data length] - done);
        if (n < 0 && errno == EINTR) continue;
        // It ended: the reading will tell.
        if (n <= 0) return;
        done += n;
    }
}

- (void)_received:(NSNotification *)notification {
    if ([notification object] != _news) return;
    NSData *data = [[notification userInfo] objectForKey:NSFileHandleNotificationDataItem];
    if (![data length]) { [self _ended]; return; }
    [_pending appendData:data];
    NSMutableArray *lines = [NSMutableArray array];
    const char *bytes = [_pending bytes];
    NSUInteger from = 0;
    for (NSUInteger i = 0; i < [_pending length]; i++) {
        if (bytes[i] != '\n') continue;
        NSString *line = [[NSString alloc] initWithBytes:bytes + from length:i - from encoding:NSUTF8StringEncoding];
        if (line) [lines addObject:line];
        from = i + 1;
    }
    [_pending replaceBytesInRange:NSMakeRange(0, from) withBytes:NULL length:0];
    // Before the lines: one may show a panel, and the rest of the pages go on.
    [self _wait];
    for (NSString *line in lines) {
        NSMutableArray *parts = [NSMutableArray array];
        for (NSString *part in [line componentsSeparatedByString:@"\t"]) [parts addObject:WBPlain(part)];
        if ([parts count] < 2) continue;
        NSNumber *number = @([parts[1] intValue]);
        NSArray *rest = [parts subarrayWithRange:NSMakeRange(2, [parts count] - 2)];
        id<WBEngineClient> client = _clients[number];
        if (client) [client engine:self says:parts[0] with:rest];
        else [[NSNotificationCenter defaultCenter] postNotificationName:@"WBEngineNews" object:self
            userInfo:@{ @"what" : parts[0], @"number" : number, @"parts" : rest }];
    }
}

- (void)_ended {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NSFileHandleReadCompletionNotification object:_news];
    [_orders closeFile];
    [_news closeFile];
    _orders = _news = nil;
    _task = nil;
    NSArray *clients = [_clients allValues];
    [_clients removeAllObjects];
    for (id<WBEngineClient> client in clients) [client engineEnded:self];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"WBEngineEnded" object:self];
}

- (int)addClient:(id<WBEngineClient>)client private:(BOOL)private {
    [self _start];
    [self addClient:client number:++_last];
    [self _write:@[ @"new", [NSString stringWithFormat:@"%d", _last], private ? @"private" : @"" ]];
    return _last;
}

- (void)addClient:(id<WBEngineClient>)client number:(int)number { _clients[@(number)] = client; }

- (void)removeClient:(int)number {
    if (!_clients[@(number)]) return;
    [_clients removeObjectForKey:@(number)];
    [self order:@"close" page:number with:nil];
}

- (void)order:(NSString *)order page:(int)number with:(NSArray *)parts {
    // What is not of a page can be asked before there is any.
    if (!number) [self _start];
    [self _write:[@[ order, [NSString stringWithFormat:@"%d", number] ] arrayByAddingObjectsFromArray:parts ?: @[]]];
}

- (void)setOption:(NSString *)name value:(NSString *)value {
    _options[name] = value;
    if (_task) [self _write:@[ @"option", @"0", name, value ]];
}

- (void)stop {
    [_clients removeAllObjects];
    [_orders closeFile];
    _orders = nil;
}

@end
