/*
   Project: WebBrowser
   Module:  WBController

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBController.h"
#import "WBBookmarksController.h"
#import "WBBrowser.h"
#import "WBDownloads.h"
#import "WBEngine.h"
#import "WBFindController.h"
#import "WBHistory.h"
#import "WBHistoryController.h"
#import "WBInspector.h"
#import "WBPreferences.h"
#import "WBStatusController.h"
#include <signal.h>

@implementation WBController {
    BOOL _opened;
}

static WBController *WBShared;

+ (void)initialize {
    if (self != [WBController class]) return;
    [WBPreferences registerDefaults];
    // If the engine ends while something is written to it, the answer of write is enough.
    signal(SIGPIPE, SIG_IGN);
}

- (instancetype)init {
    if ((self = [super init])) WBShared = self;
    return self;
}

+ (WBController *)sharedController { return WBShared; }

+ (NSString *)startPage {
    static NSString *address;
    if (!address) {
        NSString *path = [[NSBundle mainBundle] pathForResource:@"StartPage" ofType:@"html"];
        address = path ? [[NSURL fileURLWithPath:path] absoluteString] : @"about:blank";
    }
    return address;
}

+ (NSString *)homePage {
    NSString *home = [[NSUserDefaults standardUserDefaults] stringForKey:@"HomePage"];
    return [home length] ? [self addressFrom:home] : [self startPage];
}

static NSString *WBQuoted(NSString *text) {
    NSMutableString *s = [NSMutableString string];
    for (const unsigned char *c = (const unsigned char *)[text UTF8String]; *c; c++)
        [s appendFormat:isalnum(*c) || strchr("-_.~", *c) ? @"%c" : @"%%%02X", *c];
    return s;
}

// The first word is one of the shortcuts: the rest goes in its address.
static NSString *WBShortcut(NSString *typed) {
    NSRange space = [typed rangeOfString:@" "];
    NSString *name = space.length ? [typed substringToIndex:space.location] : typed;
    NSString *rest = space.length ? [typed substringFromIndex:NSMaxRange(space)] : @"";
    NSString *address = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"Shortcuts"][name];
    if (![address length]) return nil;
    BOOL takes = [address rangeOfString:@"%@"].length > 0;
    // With words that it does not take, they were not for it.
    if (!takes && [rest length]) return nil;
    return [address stringByReplacingOccurrencesOfString:@"%@" withString:WBQuoted(rest)];
}

+ (NSString *)addressFrom:(NSString *)typed {
    NSString *shortcut = WBShortcut(typed);
    if (shortcut) return shortcut;
    NSRange colon = [typed rangeOfString:@":"];
    BOOL spaces = [typed rangeOfString:@" "].length > 0;
    if ([typed hasPrefix:@"/"] || [typed hasPrefix:@"~"])
        return [[NSURL fileURLWithPath:[typed stringByExpandingTildeInPath]] absoluteString];
    if ([typed rangeOfString:@"://"].length && !spaces) return typed;
    if (colon.length && [@[ @"about", @"data", @"file", @"mailto" ]
                            containsObject:[[typed substringToIndex:colon.location] lowercaseString]]) return typed;
    NSString *host = [[typed componentsSeparatedByCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"/?#"]] firstObject];
    NSArray *part = [host componentsSeparatedByString:@":"];
    BOOL local = [part[0] isEqualToString:@"localhost"] || [part[0] rangeOfCharacterFromSet:
        [[NSCharacterSet characterSetWithCharactersInString:@"0123456789."] invertedSet]].length == 0;
    BOOL dotted = [part[0] rangeOfString:@"."].length && ![part[0] hasSuffix:@"."] && ![part[0] hasPrefix:@"."];
    // Those of this computer or of the network at home seldom have a certificate.
    if (!spaces && (dotted || [part[0] isEqualToString:@"localhost"]))
        return [local ? @"http://" : @"https://" stringByAppendingString:typed];
    NSString *search = [[NSUserDefaults standardUserDefaults] stringForKey:@"SearchAddress"];
    return [search stringByReplacingOccurrencesOfString:@"%@" withString:WBQuoted(typed)];
}

// MARK: - Windows

- (WBBrowser *)currentBrowser {
    for (NSWindow *window in [@[ [NSApp mainWindow] ?: [NSNull null] ] arrayByAddingObjectsFromArray:[NSApp orderedWindows]])
        if (window != (id)[NSNull null] && [[window delegate] isKindOfClass:[WBBrowser class]]) return (id)[window delegate];
    return nil;
}

- (WBBrowser *)openAddress:(NSString *)address {
    _opened = YES;
    WBBrowser *browser = [[WBBrowser alloc] initPrivate:NO];
    [browser load:address];
    return browser;
}

// The address that it is opened with comes before the end of the launching.
- (void)applicationWillFinishLaunching:(NSNotification *)notification { [WBPreferences apply]; }

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    WBKeepFocus();
    if (![[NSBundle mainBundle] pathForResource:@"WebBrowserEngine" ofType:nil])
        NSRunAlertPanel(@"WebBrowser", @"The engine that makes the pages is not in the application. Build it again.",
                        @"OK", nil, nil);
    // It hears of the files that come.
    [WBDownloads sharedDownloads];
    [[WBHistory sharedHistory] forgetOld];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults boolForKey:@"ShowBookmarks"]) [self showBookmarks:nil];
    // There is always a window: without the home page, that of the start.
    if (!_opened) [self openAddress:[defaults boolForKey:@"ShowHomePage"] ? [WBController homePage] : [WBController startPage]];
}

- (BOOL)application:(NSApplication *)application openFile:(NSString *)path {
    // From the command line also come addresses.
    BOOL file = [[NSFileManager defaultManager] fileExistsAtPath:path];
    if (!file) {
        // It was taken for a path: /home/me/https:/www.example.com is what is left of it.
        NSRange scheme = [path rangeOfString:@"[A-Za-z]+:/+" options:NSRegularExpressionSearch];
        if (scheme.length) {
            NSString *name = [[path substringWithRange:scheme] componentsSeparatedByString:@":"][0];
            path = [NSString stringWithFormat:@"%@://%@%@", name, [name isEqualToString:@"file"] ? @"/" : @"",
                [path substringFromIndex:NSMaxRange(scheme)]];
        }
    }
    [self openAddress:file ? [[NSURL fileURLWithPath:path] absoluteString] : [WBController addressFrom:path]];
    return YES;
}

- (BOOL)application:(NSApplication *)application openURL:(NSURL *)url {
    [self openAddress:[url absoluteString]];
    return YES;
}

- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)application { return NO; }

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)application {
    NSUInteger running = [[WBDownloads sharedDownloads] running];
    if (running && NSRunAlertPanel(@"Quit", running == 1 ? @"A file is still being received. It will be lost."
            : @"Some files are still being received. They will be lost.", @"Quit", @"Cancel", nil) != NSAlertDefaultReturn)
        return NSTerminateCancel;
    [[WBDownloads sharedDownloads] stopAll];
    return NSTerminateNow;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [[WBBookmarks sharedBookmarks] save];
    [[WBHistory sharedHistory] save];
    [[WBEngine sharedEngine] stop];
}

- (void)openFromList:(NSString *)address {
    WBBrowser *browser = [[NSUserDefaults standardUserDefaults] boolForKey:@"BookmarksOpenWindow"] ? nil : [self currentBrowser];
    if (!browser) { [self openAddress:address]; return; }
    [browser load:address];
    [[browser window] makeKeyAndOrderFront:nil];
}

- (void)newWindow:(id)sender { [self openAddress:[WBController homePage]]; }
- (void)newPrivateWindow:(id)sender { [[[WBBrowser alloc] initPrivate:YES] load:[WBController startPage]]; }

- (void)openURLPanel:(id)sender {
    if (![self currentBrowser]) [self openAddress:[WBController startPage]];
    [[self currentBrowser] selectAddress:nil];
}

- (void)openFilePanel:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    [panel setCanChooseDirectories:NO];
    [panel setAllowsMultipleSelection:NO];
    if ([panel runModalForTypes:nil] != NSOKButton) return;
    NSString *address = [[NSURL fileURLWithPath:[panel filename]] absoluteString];
    if ([self currentBrowser]) [[self currentBrowser] load:address];
    else [self openAddress:address];
}

- (void)openSelectedURL:(id)sender {
    [NSApp sendAction:@selector(copy:) to:nil from:self];
    // The page takes a moment to give what is selected.
    [self performSelector:@selector(_openCopied) withObject:nil afterDelay:.3];
}

- (void)_openCopied {
    NSString *text = [[[NSPasteboard generalPasteboard] stringForType:NSStringPboardType]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([text length] && [text length] < 2000) [self openAddress:[WBController addressFrom:text]];
}

- (void)found:(NSUInteger)count { [[WBFindController sharedController] found:count]; }

// The front page of the place that looks for the words typed.
- (NSString *)_searchPage {
    NSString *address = [[NSUserDefaults standardUserDefaults] stringForKey:@"SearchAddress"];
    NSRange start = [address rangeOfString:@"://"];
    if (!start.length) return address;
    NSRange end = [address rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?"]
        options:0 range:NSMakeRange(NSMaxRange(start), [address length] - NSMaxRange(start))];
    return end.length ? [[address substringToIndex:end.location] stringByAppendingString:@"/"] : address;
}

- (void)newSearchPanel:(id)sender { [self openAddress:[self _searchPage]]; }

- (void)showSearchPanel:(id)sender {
    if ([self currentBrowser]) [[self currentBrowser] load:[self _searchPage]];
    else [self newSearchPanel:sender];
}

// MARK: - Panels

- (void)showBookmarks:(id)sender { [[WBBookmarksController sharedController] showWindow:sender]; }
- (void)showInspectorPanel:(id)sender { [[WBInspector sharedInspector] showPanel:sender]; }
- (void)showPreferencesPanel:(id)sender { [[WBPreferences sharedPreferences] showPanel:sender]; }
- (void)showActivity:(id)sender { [[WBStatusController sharedController] showPanel:sender]; }
- (void)emptyCache:(id)sender { [[WBEngine sharedEngine] order:@"forget" page:0 with:@[ @"cache" ]]; }
- (void)openHelpBrowser:(id)sender {
    NSString *path = [[NSBundle mainBundle] pathForResource:@"Help" ofType:@"html"];
    if (path) [self openAddress:[[NSURL fileURLWithPath:path] absoluteString]];
}
- (void)showHistoryByDay:(id)sender { [WBHistoryController show:WBHistoryByDay]; }
- (void)showHistoryOfWindow:(id)sender { [WBHistoryController show:WBHistoryOfWindow]; }
- (void)showHistoryBySite:(id)sender { [WBHistoryController show:WBHistoryBySite]; }

- (void)importBookmarks:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    [panel setCanChooseDirectories:NO];
    [panel setTitle:@"Import Bookmarks"];
    if ([panel runModalForTypes:@[ @"html", @"htm" ]] != NSOKButton) return;
    NSString *path = [panel filename];
    WBBookmark *group = [[WBBookmarks sharedBookmarks] import:path];
    if (![[group children] count]) {
        NSRunAlertPanel(@"Import", @"There are no bookmarks in %@.", @"OK", nil, nil, [path lastPathComponent]);
        return;
    }
    [group setTitle:[[path lastPathComponent] stringByDeletingPathExtension]];
    [[WBBookmarks sharedBookmarks] insert:group in:nil at:-1];
    // When the panel closes the window that was in front comes back to it.
    [self performSelector:@selector(showBookmarks:) withObject:nil afterDelay:.3];
}

- (void)showInfoPanel:(id)sender {
    if (!infoPanel) {
        [NSBundle loadNibNamed:@"InfoPanel" owner:self];
        NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
        [versionTextField setStringValue:[NSString stringWithFormat:@"Release %@", info[@"ApplicationRelease"]]];
        [copyrightText setStringValue:info[@"Copyright"] ?: @""];
        [infoPanel center];
    }
    [infoPanel makeKeyAndOrderFront:nil];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item { return ![NSApp modalWindow]; }

- (NSString *)textForMessage:(NSString *)message title:(NSString *)title initial:(NSString *)initial {
    if (!thePanel) [NSBundle loadNibNamed:@"PromptPanel" owner:self];
    [titleField setStringValue:title];
    [messageField setStringValue:message];
    [inputField setStringValue:initial];
    [thePanel center];
    [inputField selectText:nil];
    NSInteger answer = [NSApp runModalForWindow:thePanel];
    [thePanel orderOut:nil];
    return answer == NSOKButton ? [inputField stringValue] : nil;
}

- (void)continuePanel:(id)sender { [NSApp stopModalWithCode:NSOKButton]; }
- (void)cancelPanel:(id)sender { [NSApp stopModalWithCode:NSCancelButton]; }

// The page is already drawn in a PDF: it only has to be sent.
- (void)printFile:(NSString *)path title:(NSString *)title {
    NSPrintInfo *info = [[NSPrintInfo sharedPrintInfo] copy];
    NSPrintPanel *panel = [NSPrintPanel printPanel];
    NSInteger answer = [panel runModalWithPrintInfo:info];
    // AppKit leaves this to its print operation.
    [panel orderOut:nil];
    NSString *how = [info jobDisposition];
    if (answer != NSOKButton || [how isEqualToString:NSPrintCancelJob]) {
        [[NSFileManager defaultManager] removeFileAtPath:path handler:nil];
        return;
    }
    if ([how isEqualToString:NSPrintPreviewJob]) {
        if (![[NSWorkspace sharedWorkspace] openFile:path])
            NSRunAlertPanel(@"Print", @"There is no application to show the page.", @"OK", nil, nil);
        return;
    }
    if ([how isEqualToString:NSPrintSaveJob]) {
        NSString *to = [[info dictionary] objectForKey:NSPrintSavePath];
        if (![to length] || ![[NSData dataWithContentsOfFile:path] writeToFile:to atomically:YES])
            NSRunAlertPanel(@"Print", @"The page could not be saved.", @"OK", nil, nil);
    } else if ([how isEqualToString:NSPrintSpoolJob]) {
        NSMutableArray *arguments = [NSMutableArray arrayWithObjects:@"-t", [title length] ? title : @"Page", nil];
        NSString *printer = [[info printer] name];
        if ([printer length]) [arguments addObjectsFromArray:@[ @"-d", printer ]];
        NSInteger copies = [[[info dictionary] objectForKey:NSPrintCopies] integerValue];
        if (copies > 1) [arguments addObjectsFromArray:@[ @"-n", [NSString stringWithFormat:@"%d", (int)copies] ]];
        if (![[[info dictionary] objectForKey:NSPrintAllPages] boolValue])
            [arguments addObjectsFromArray:@[ @"-P", [NSString stringWithFormat:@"%d-%d",
                [[[info dictionary] objectForKey:NSPrintFirstPage] intValue],
                [[[info dictionary] objectForKey:NSPrintLastPage] intValue]] ]];
        [arguments addObject:path];
        NSString *lp = [[NSFileManager defaultManager] isExecutableFileAtPath:@"/usr/local/bin/lp"]
            ? @"/usr/local/bin/lp" : @"/usr/bin/lp";
        int status = -1;
        @try {
            NSTask *task = [NSTask launchedTaskWithLaunchPath:lp arguments:arguments];
            [task waitUntilExit];
            status = [task terminationStatus];
        } @catch (NSException *exception) {}
        if (status) NSRunAlertPanel(@"Print", @"The page could not be sent to the printer.", @"OK", nil, nil);
    }
    [[NSFileManager defaultManager] removeFileAtPath:path handler:nil];
}

@end
