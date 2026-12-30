/*
   Project: WebBrowser
   Module:  WBHistory

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBHistory.h"

static const NSUInteger WBMostVisits = 5000;

@implementation WBHistory {
    NSMutableArray *_visits;
    BOOL _changed;
}

+ (WBHistory *)sharedHistory {
    static WBHistory *history;
    if (!history) history = [[WBHistory alloc] init];
    return history;
}

- (NSString *)_path {
    return [[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject]
        stringByAppendingPathComponent:@"WebBrowser/History.plist"];
}

- (instancetype)init {
    if ((self = [super init])) _visits = [NSMutableArray arrayWithContentsOfFile:[self _path]] ?: [NSMutableArray array];
    return self;
}

- (NSArray *)visits { return _visits; }

- (void)visit:(NSString *)address title:(NSString *)title {
    if (![address length] || [address hasPrefix:@"about:"] || [address hasPrefix:@"data:"]) return;
    // The same page is there once, with its last date.
    for (NSUInteger i = 0; i < [_visits count]; i++)
        if ([_visits[i][@"address"] isEqualToString:address]) {
            if (![title length]) title = _visits[i][@"title"];
            [_visits removeObjectAtIndex:i];
            break;
        }
    [_visits insertObject:@{ @"address" : address, @"title" : title ?: @"", @"date" : [NSDate date] } atIndex:0];
    if ([_visits count] > WBMostVisits) [_visits removeLastObject];
    [self _change];
}

- (void)remove:(NSArray *)visits { [_visits removeObjectsInArray:visits]; [self _change]; }
- (void)removeAll { [_visits removeAllObjects]; [self _change]; [self save]; }

- (void)forgetOld {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (![defaults boolForKey:@"ForgetHistory"]) return;
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:-86400.0 * MAX(1, [defaults integerForKey:@"HistoryDays"])];
    NSUInteger count = [_visits count];
    while ([_visits count] && [[_visits lastObject][@"date"] compare:limit] == NSOrderedAscending) [_visits removeLastObject];
    if ([_visits count] != count) [self _change];
}

- (void)_change {
    if (!_changed) [self performSelector:@selector(save) withObject:nil afterDelay:5];
    _changed = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:@"WBHistoryChanged" object:self];
}

- (void)save {
    NSString *path = [self _path];
    NSFileManager *files = [NSFileManager defaultManager];
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"SaveHistory"]) { [files removeFileAtPath:path handler:nil]; _changed = NO; return; }
    if (!_changed) return;
    _changed = NO;
    [files createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES
                      attributes:@{ NSFilePosixPermissions : @0700 } error:NULL];
    if (![_visits writeToFile:path atomically:YES]) NSLog(@"The history was not saved in %@", path);
    [files setAttributes:@{ NSFilePosixPermissions : @0600 } ofItemAtPath:path error:NULL];
}

- (NSString *)completionOf:(NSString *)typed {
    if ([typed length] < 2) return nil;
    for (NSDictionary *visit in _visits) {
        NSString *address = visit[@"address"];
        for (NSString *start in @[ @"", @"https://", @"http://", @"https://www.", @"http://www." ]) {
            if (![[address lowercaseString] hasPrefix:[[start stringByAppendingString:typed] lowercaseString]]) continue;
            // Only the site: the address of a page must not become that of another that begins like it.
            NSString *rest = [address substringFromIndex:[start length] + [typed length]];
            NSUInteger from = [typed hasPrefix:@"http"] ? MIN([typed length], 8) : 0;
            if ([[typed substringFromIndex:from] rangeOfString:@"/"].location != NSNotFound) return nil;
            return [typed stringByAppendingString:[rest componentsSeparatedByString:@"/"][0]];
        }
    }
    return nil;
}

@end
