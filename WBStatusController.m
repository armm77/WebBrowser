/*
   Project: WebBrowser
   Module:  WBStatusController

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBStatusController.h"
#import "WBBrowser.h"
#import "WBDownloads.h"
#import "WBOutlineView.h"

@implementation WBStatusController {
    NSArray *_items;
    NSTimer *_timer;
}

+ (WBStatusController *)sharedController {
    static WBStatusController *controller;
    if (!controller) controller = [[WBStatusController alloc] init];
    return controller;
}

- (BOOL)_load {
    if (activityPanel) return YES;
    if (![NSBundle loadNibNamed:@"Activity" owner:self]) return NO;
    [activityPanel setReleasedWhenClosed:NO];
    [activityPanel setFrameAutosaveName:@"Activity"];
    [activityPanel setMinSize:[activityPanel frame].size];
    [activityPanel setDelegate:self];
    [outlineView setBackgroundColor:[NSColor controlBackgroundColor]];
    [outlineView setDataSource:self];
    [outlineView setDelegate:self];
    [outlineView setAllowsMultipleSelection:NO];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_update:) name:@"WBDownloadsChanged" object:nil];
    return YES;
}

- (void)showPanel:(id)sender {
    if (![self _load]) return;
    [self _update:nil];
    [activityPanel makeKeyAndOrderFront:nil];
    // The pages do not say when they begin nor how much is left: it looks from time to time.
    if (!_timer) _timer = [NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(_update:)
                                                         userInfo:nil repeats:YES];
}

- (void)windowWillClose:(NSNotification *)notification { [_timer invalidate]; _timer = nil; }

- (void)showDownload:(WBDownload *)download {
    NSWindow *key = [NSApp keyWindow];
    [self showPanel:nil];
    // Who writes in a page goes on writing.
    [key makeKeyWindow];
    [outlineView selectItem:download];
    [self _tell];
}

- (void)_update:(id)sender {
    if (!activityPanel) return;
    NSMutableArray *items = [NSMutableArray array];
    for (WBPage *page in [WBBrowser allPages]) if ([page isLoading]) [items addObject:page];
    [items addObjectsFromArray:[[WBDownloads sharedDownloads] downloads]];
    id selected = [outlineView selectedItem];
    if (![items isEqualToArray:_items]) {
        _items = items;
        [outlineView reloadData];
        [outlineView selectItem:[items containsObject:selected] ? selected : [items lastObject]];
    } else [outlineView setNeedsDisplay:YES];
    [self _tell];
}

static NSString *WBSize(double bytes) {
    NSArray *units = @[ @"bytes", @"KB", @"MB", @"GB" ];
    int unit = 0;
    while (bytes >= 1024 && unit < 3) { bytes /= 1024; unit++; }
    return [NSString stringWithFormat:unit && bytes < 100 ? @"%.1f %@" : @"%.0f %@", bytes, units[unit]];
}

static NSString *WBTime(NSTimeInterval seconds) {
    int all = seconds;
    return all < 3600 ? [NSString stringWithFormat:@"%d:%02d", all / 60, all % 60]
                      : [NSString stringWithFormat:@"%d:%02d:%02d", all / 3600, all / 60 % 60, all % 60];
}

- (void)_tell {
    id item = [outlineView selectedItem];
    NSString *progress = @"", *status = @"", *address = [item address] ?: @"";
    BOOL running = YES;
    if ([item isKindOfClass:[WBDownload class]]) {
        WBDownload *download = item;
        NSTimeInterval time = [[download end] ?: [NSDate date] timeIntervalSinceDate:[download start]];
        double received = [download received], total = [download total], speed = time > 1 ? received / time : 0;
        running = [download stage] == WBDownloadRunning;
        progress = WBSize(received);
        if (running && total > received) progress = [progress stringByAppendingFormat:@" of %@", WBSize(total)];
        if (speed) progress = [progress stringByAppendingFormat:@", at %@ per second", WBSize(speed)];
        progress = [progress stringByAppendingFormat:@"\n%@ elapsed", WBTime(time)];
        if (running && speed && total > received)
            progress = [progress stringByAppendingFormat:@", about %@ remaining", WBTime((total - received) / speed)];
        NSString *path = [[download path] stringByAbbreviatingWithTildeInPath];
        if (running) status = [@"Receiving " stringByAppendingString:path];
        else if ([download stage] == WBDownloadDone) status = [@"Saved in " stringByAppendingString:path];
        else if ([download stage] == WBDownloadStopped) status = @"Stopped";
        else status = [@"Failed. " stringByAppendingString:[download error] ?: @""];
    } else if (item) {
        progress = [NSString stringWithFormat:@"%.0f%%", [(WBPage *)item progress] * 100];
        status = [(WBPage *)item progress] > .1 ? @"Loading page" : @"Waiting for response";
    }
    [progressField setStringValue:progress];
    [statusField setStringValue:status];
    [addressField setStringValue:address];
    [stopButton setEnabled:item != nil];
    [stopButton setToolTip:running ? @"Stop" : @"Take it out of the list"];
}

- (void)stopSelected:(id)sender {
    id item = [outlineView selectedItem];
    if (![item isKindOfClass:[WBDownload class]]) [item order:@"stop" with:nil];
    else if ([item stage] == WBDownloadRunning) [[WBDownloads sharedDownloads] stop:item];
    else [[WBDownloads sharedDownloads] forget:item];
}

// It is shown, not opened: what comes from the network could be a program.
- (void)outlineViewOpens:(WBOutlineView *)view {
    WBDownload *download = [outlineView selectedItem];
    if (![download isKindOfClass:[WBDownload class]] || [download stage] != WBDownloadDone) return;
    if (![[NSWorkspace sharedWorkspace] selectFile:[download path] inFileViewerRootedAtPath:@""]) NSBeep();
}

- (void)outlineViewDeletes:(WBOutlineView *)view { [self stopSelected:nil]; }

- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item { return item ? 0 : [_items count]; }
- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item { return _items[index]; }
- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item { return NO; }
- (BOOL)outlineView:(NSOutlineView *)view shouldEditTableColumn:(NSTableColumn *)column item:(id)item { return NO; }
- (void)outlineViewSelectionDidChange:(NSNotification *)notification { [self _tell]; }

- (id)outlineView:(NSOutlineView *)view objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item {
    if (![item isKindOfClass:[WBDownload class]]) return [[item title] length] ? [item title] : [item address] ?: @"";
    NSString *name = [[item path] lastPathComponent];
    if ([item stage] == WBDownloadStopped) return [name stringByAppendingString:@" (stopped)"];
    if ([item stage] == WBDownloadFailed) return [name stringByAppendingString:@" (failed)"];
    if ([item stage] == WBDownloadDone || ![(WBDownload *)item total]) return name;
    return [name stringByAppendingFormat:@" (%.0f%%)", 100.0 * [(WBDownload *)item received] / [(WBDownload *)item total]];
}

@end
