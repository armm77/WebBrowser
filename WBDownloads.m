/*
   Project: WebBrowser
   Module:  WBDownloads

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBDownloads.h"
#import "WBEngine.h"
#import "WBStatusController.h"

@interface WBDownload ()
@property (nonatomic, readwrite) NSString *address, *path, *error;
@property (nonatomic, readwrite) unsigned long long received, total;
@property (nonatomic, readwrite) NSDate *start, *end;
@property (nonatomic, readwrite) WBDownloadState stage;
@property (nonatomic) int number;
@end

@implementation WBDownload
@end

@implementation WBDownloads {
    NSMutableArray *_downloads;
}

+ (WBDownloads *)sharedDownloads {
    static WBDownloads *downloads;
    if (!downloads) downloads = [[WBDownloads alloc] init];
    return downloads;
}

+ (NSString *)directory {
    NSString *path = [[NSUserDefaults standardUserDefaults] stringForKey:@"DownloadDirectory"];
    return [[path length] ? path : @"~/Downloads" stringByExpandingTildeInPath];
}

- (instancetype)init {
    if ((self = [super init])) {
        _downloads = [NSMutableArray array];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(_news:) name:@"WBEngineNews" object:nil];
        [center addObserver:self selector:@selector(_ended:) name:@"WBEngineEnded" object:nil];
    }
    return self;
}

- (NSArray *)downloads { return _downloads; }

- (NSUInteger)running {
    NSUInteger count = 0;
    for (WBDownload *download in _downloads) count += [download stage] == WBDownloadRunning;
    return count;
}

- (void)_changed { [[NSNotificationCenter defaultCenter] postNotificationName:@"WBDownloadsChanged" object:self]; }

// The name comes from the site: it can neither go out of the directory nor be hidden in it.
static NSString *WBSafeName(NSString *name) {
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < [name length]; i++) {
        unichar c = [name characterAtIndex:i];
        [safe appendFormat:@"%C", (unichar)(c == '/' || c < 32 || c == 127 ? '_' : c)];
    }
    while ([safe hasPrefix:@"."]) [safe deleteCharactersInRange:NSMakeRange(0, 1)];
    // The system takes 255 bytes, and there must be room for a number.
    NSString *extension = [safe pathExtension], *stem = [safe stringByDeletingPathExtension];
    if ([extension lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 20) { stem = safe; extension = @""; }
    while ([stem lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 200)
        stem = [stem substringToIndex:[stem rangeOfComposedCharacterSequenceAtIndex:[stem length] - 1].location];
    if (![stem length]) stem = @"Untitled";
    return [extension length] ? [stem stringByAppendingPathExtension:extension] : stem;
}

- (NSString *)_freePath:(NSString *)name in:(NSString *)directory {
    NSString *path = [directory stringByAppendingPathComponent:name];
    for (int n = 2; ; n++) {
        BOOL used = [[NSFileManager defaultManager] fileExistsAtPath:path];
        for (WBDownload *download in _downloads)
            used |= [download stage] == WBDownloadRunning && [[download path] isEqualToString:path];
        if (!used) return path;
        NSString *next = [NSString stringWithFormat:@"%@-%d", [name stringByDeletingPathExtension], n];
        if ([[name pathExtension] length]) next = [next stringByAppendingPathExtension:[name pathExtension]];
        path = [directory stringByAppendingPathComponent:next];
    }
}

- (void)_start:(NSArray *)parts {
    int number = [parts[0] intValue];
    NSString *name = WBSafeName(parts[2]), *directory = [WBDownloads directory], *path;
    BOOL there = [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES
                                                            attributes:nil error:NULL];
    if (!there || [[NSUserDefaults standardUserDefaults] boolForKey:@"AskForDownloads"]) {
        NSSavePanel *panel = [NSSavePanel savePanel];
        [panel setTitle:@"Save File"];
        path = [panel runModalForDirectory:there ? directory : NSHomeDirectory() file:name] == NSOKButton
            ? [panel filename] : nil;
    } else path = [self _freePath:name in:directory];
    if (!path) { [[WBEngine sharedEngine] order:@"cancel" page:number with:nil]; return; }
    WBDownload *download = [[WBDownload alloc] init];
    [download setNumber:number];
    [download setAddress:parts[1]];
    [download setPath:path];
    [download setStart:[NSDate date]];
    [_downloads addObject:download];
    [[WBEngine sharedEngine] order:@"store" page:number with:@[ path ]];
    [self _changed];
    [[WBStatusController sharedController] showDownload:download];
}

- (void)_end:(WBDownload *)download as:(WBDownloadState)stage error:(NSString *)error {
    [download setStage:stage];
    [download setError:error];
    [download setEnd:[NSDate date]];
    // Half a file with the name of a whole one deceives.
    if (stage != WBDownloadDone) [[NSFileManager defaultManager] removeFileAtPath:[download path] handler:nil];
    [self _changed];
}

- (void)_news:(NSNotification *)notification {
    NSString *what = [notification userInfo][@"what"];
    NSArray *parts = [notification userInfo][@"parts"];
    if ([what isEqualToString:@"download"]) { [self _start:parts]; return; }
    if (![@[ @"received", @"done", @"undone" ] containsObject:what]) return;
    for (WBDownload *download in _downloads) {
        if ([download number] != [parts[0] intValue] || [download stage] != WBDownloadRunning) continue;
        if (![what isEqualToString:@"undone"]) [download setReceived:strtoull([parts[1] UTF8String], NULL, 10)];
        if ([what isEqualToString:@"received"]) {
            [download setTotal:strtoull([parts[2] UTF8String], NULL, 10)];
            [self _changed];
        } else if ([what isEqualToString:@"done"]) [self _end:download as:WBDownloadDone error:nil];
        else [self _end:download as:WBDownloadFailed error:parts[1]];
        return;
    }
}

- (void)_ended:(NSNotification *)notification {
    for (WBDownload *download in _downloads)
        if ([download stage] == WBDownloadRunning) [self _end:download as:WBDownloadFailed error:@"The engine ended."];
}

- (void)stop:(WBDownload *)download {
    if ([download stage] != WBDownloadRunning) return;
    [[WBEngine sharedEngine] order:@"cancel" page:[download number] with:nil];
    [self _end:download as:WBDownloadStopped error:nil];
}

- (void)forget:(WBDownload *)download {
    if ([download stage] == WBDownloadRunning) return;
    [_downloads removeObject:download];
    [self _changed];
}

- (void)stopAll { for (WBDownload *download in [_downloads copy]) [self stop:download]; }

@end
