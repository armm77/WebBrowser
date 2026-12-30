/*
   Project: WebBrowser
   Module:  WBLoginPanel

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBLoginPanel.h"

@implementation WBLoginPanel

+ (NSArray *)askFor:(NSString *)host zone:(NSString *)zone again:(BOOL)again secure:(BOOL)secure {
    static WBLoginPanel *login;
    if (!login) {
        login = [[WBLoginPanel alloc] init];
        if (![NSBundle loadNibNamed:@"LoginPanel" owner:login]) return nil;
    }
    return [login _askFor:host zone:zone again:again secure:secure];
}

- (NSArray *)_askFor:(NSString *)host zone:(NSString *)zone again:(BOOL)again secure:(BOOL)secure {
    NSWindow *panel = [passwordField window];
    // Tab only goes to the next one.
    [[passwordField cell] setSendsActionOnEndEditing:NO];
    [titleField setStringValue:host];
    NSString *what = again ? @"The name or the password is not correct." : @"This server asks for a name and a password.";
    if ([zone length]) what = [what stringByAppendingFormat:@" It says: \"%@\".", zone];
    if (!secure) what = [what stringByAppendingString:@" The connection is not secure: they could be read on the way."];
    [promptField setStringValue:what];
    if (!again) [loginField setStringValue:@""];
    [passwordField setStringValue:@""];
    [panel center];
    [again ? passwordField : loginField selectText:nil];
    NSInteger answer = [NSApp runModalForWindow:panel];
    NSArray *both = answer == NSOKButton ? @[ [loginField stringValue], [passwordField stringValue] ] : nil;
    [passwordField setStringValue:@""];
    [panel orderOut:nil];
    return both;
}

- (void)ok:(id)sender { [NSApp stopModalWithCode:NSOKButton]; }
- (void)cancel:(id)sender { [NSApp stopModalWithCode:NSCancelButton]; }

@end
