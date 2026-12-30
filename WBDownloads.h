/*
   Project: WebBrowser
   Module:  WBDownloads

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import <Foundation/Foundation.h>

typedef enum { WBDownloadRunning, WBDownloadDone, WBDownloadFailed, WBDownloadStopped } WBDownloadState;

@interface WBDownload : NSObject
@property (nonatomic, readonly) NSString *address, *path, *error;
@property (nonatomic, readonly) unsigned long long received, total;
@property (nonatomic, readonly) NSDate *start, *end;
@property (nonatomic, readonly) WBDownloadState stage;
@end

// The files that are being received, and those of this launch that already were.
@interface WBDownloads : NSObject

+ (WBDownloads *)sharedDownloads;
// Where they are kept.
+ (NSString *)directory;

@property (nonatomic, readonly) NSArray *downloads;
@property (nonatomic, readonly) NSUInteger running;

- (void)stop:(WBDownload *)download;
// Only from the list: the file stays.
- (void)forget:(WBDownload *)download;
- (void)stopAll;

@end
