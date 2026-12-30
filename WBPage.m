/*
   Project: WebBrowser
   Module:  WBPage

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

#import "WBPage.h"
#import "WBLoginPanel.h"
#import <GNUstepGUI/GSDisplayServer.h>
#include <X11/Xlib.h>

@implementation WBPage {
    int _number;
    NSWindow *_full;
    __weak NSView *_place;
}

- (BOOL)isMissing { return [_title isEqualToString:@"Page Not Available"]; }

- (instancetype)initPrivate:(BOOL)private { return [self initWithNumber:0 private:private]; }

- (instancetype)initWithNumber:(int)number private:(BOOL)private {
    if ((self = [super init])) {
        _isPrivate = private;
        _address = _title = _link = @"";
        _security = @"none";
        _zoom = 1;
        _number = number;
        _view = [[WBPageView alloc] initWithPage:self];
        if (number) [[WBEngine sharedEngine] addClient:self number:number];
        else _number = [[WBEngine sharedEngine] addClient:self private:private];
    }
    return self;
}

- (void)order:(NSString *)order with:(NSArray *)parts {
    if (!_hasEnded) [[WBEngine sharedEngine] order:order page:_number with:parts];
}

- (void)load:(NSString *)address {
    if (_hasEnded) {
        _hasEnded = NO;
        _number = [[WBEngine sharedEngine] addClient:self private:_isPrivate];
        [_view attach];
        if (_zoom != 1) [self setZoom:_zoom];
    }
    _address = [address copy];
    [self order:@"load" with:@[ address ]];
}

- (void)setZoom:(double)zoom {
    _zoom = zoom;
    [self order:@"zoom" with:@[ [NSString stringWithFormat:@"%.3f", zoom] ]];
}

- (void)close {
    [self _showFull:NO];
    [_view detach];
    [[WBEngine sharedEngine] removeClient:_number];
    _hasEnded = YES;
}

- (void)engineEnded:(WBEngine *)engine {
    [self _showFull:NO];
    [_view detach];
    _hasEnded = YES;
    _isLoading = _canGoBack = _canGoForward = NO;
    [_owner pageChanged:self];
}

// MARK: - The whole screen

- (void)_showFull:(BOOL)show {
    if (show == (_full != nil)) return;
    if (show) {
        _place = [_view superview];
        NSRect screen = [[[_view window] screen] frame];
        _full = [[NSClassFromString(@"WBFullWindow") alloc] initWithContentRect:screen styleMask:NSBorderlessWindowMask
                                                                        backing:NSBackingStoreBuffered defer:NO];
        [_full setReleasedWhenClosed:NO];
        [_full setLevel:NSScreenSaverWindowLevel];
        [_full makeKeyAndOrderFront:nil];
        [_view moveToView:[_full contentView] frame:[[_full contentView] bounds]];
        [_full makeFirstResponder:_view];
    } else {
        NSWindow *full = _full;
        _full = nil;
        [_view moveToView:_place frame:[_place bounds]];
        [full orderOut:nil];
        [[_view window] makeKeyAndOrderFront:nil];
        [[_view window] makeFirstResponder:_view];
        [[_view superview] setNeedsDisplay:YES];
    }
}

// MARK: - What a page asks

- (NSString *)_host { return [[NSURL URLWithString:_address] host] ?: _address; }

- (void)_answer:(NSString *)number kind:(NSString *)kind with:(NSArray *)parts {
    // The number of what waits goes where that of the page would.
    if (!_hasEnded) [[WBEngine sharedEngine] order:@"answer" page:[number intValue]
                                              with:[@[ kind ] arrayByAddingObjectsFromArray:parts]];
}

- (void)_dialog:(NSArray *)parts {
    NSString *type = parts[1], *message = parts[2], *text = @"";
    BOOL yes = YES;
    if ([type isEqualToString:@"alert"]) NSRunAlertPanel([self _host], @"%@", @"OK", nil, nil, message);
    else if ([type isEqualToString:@"confirm"])
        yes = NSRunAlertPanel([self _host], @"%@", @"OK", @"Cancel", nil, message) == NSAlertDefaultReturn;
    else if ([type isEqualToString:@"leave"])
        yes = NSRunAlertPanel(@"Leave Page", @"What you wrote in this page may be lost.", @"Leave", @"Stay", nil)
            == NSAlertDefaultReturn;
    else {
        text = [_owner textForPage:self message:message initial:parts[3]];
        yes = text != nil;
    }
    [self _answer:parts[0] kind:@"dialog" with:@[ yes ? @"1" : @"0", text ?: @"" ]];
}

- (void)_chooseFiles:(NSArray *)parts {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    [panel setAllowsMultipleSelection:[parts[1] boolValue]];
    [panel setCanChooseDirectories:NO];
    [panel setTitle:@"Send File"];
    BOOL chosen = [panel runModalForTypes:nil] == NSOKButton;
    [self _answer:parts[0] kind:@"files" with:chosen ? [panel filenames] : @[]];
}

- (void)_permission:(NSArray *)parts {
    NSDictionary *names = @{ @"place" : @"know where you are", @"camera" : @"use the camera",
                             @"microphone" : @"use the microphone" };
    BOOL yes = NSRunAlertPanel(@"Permission", @"%@ wants to %@.", @"Don't Allow", @"Allow", nil, [self _host],
                               names[parts[1]]) == NSAlertAlternateReturn;
    [self _answer:parts[0] kind:@"permission" with:@[ yes ? @"1" : @"0" ]];
}

- (void)_login:(NSArray *)parts {
    NSArray *both = [WBLoginPanel askFor:parts[1] zone:parts[2] again:[parts[3] boolValue]
                                  secure:[_address hasPrefix:@"https:"]];
    [self _answer:parts[0] kind:@"login" with:both ?: @[]];
}

- (void)_certificate:(NSArray *)parts {
    NSString *host = [[NSURL URLWithString:parts[0]] host] ?: parts[0];
    NSDictionary *reasons = @{
        @"expired" : @"Its certificate has expired.",
        @"identity" : @"Its certificate belongs to another site.",
        @"revoked" : @"Its certificate was revoked.",
        @"unknown" : @"Nobody known vouches for its certificate.",
    };
    if (NSRunAlertPanel(@"Connection Not Secure", @"It is not certain that this is %@. %@\n\nSomebody could read or "
                        @"change what you send and receive.", @"Go Back", @"Continue", nil, host,
                        reasons[parts[1]] ?: @"Its certificate is not valid.") == NSAlertAlternateReturn)
        [self order:@"trust" with:@[ parts[0] ]];
}

// MARK: - News of the engine

- (void)engine:(WBEngine *)engine says:(NSString *)what with:(NSArray *)parts {
    NSString *first = [parts firstObject] ?: @"";
    if ([what isEqualToString:@"plug"]) { [_view plugged:strtoul([first UTF8String], NULL, 10)]; return; }
    if ([what isEqualToString:@"focus"]) { [[_view window] makeFirstResponder:_view]; return; }
    if ([what isEqualToString:@"dialog"]) { [self _dialog:parts]; return; }
    if ([what isEqualToString:@"files"]) { [self _chooseFiles:parts]; return; }
    if ([what isEqualToString:@"login"]) { [self _login:parts]; return; }
    if ([what isEqualToString:@"permission"]) { [self _permission:parts]; return; }
    if ([what isEqualToString:@"certificate"]) {
        _isLoading = NO;
        [_owner pageChanged:self];
        [self _certificate:parts];
        return;
    }
    if ([what isEqualToString:@"full"]) { [self _showFull:[first boolValue]]; return; }
    if ([what isEqualToString:@"open"]) { [_owner page:self opens:first]; return; }
    if ([what isEqualToString:@"made"]) { [_owner page:self made:[first intValue]]; return; }
    if ([what isEqualToString:@"close"]) { [_owner pageWantsToClose:self]; return; }
    if ([what isEqualToString:@"found"]) { [_owner page:self found:[first integerValue]]; return; }
    if ([what isEqualToString:@"source"]) { [_owner page:self showsSource:first]; return; }
    if ([what isEqualToString:@"printed"]) { [_owner page:self printed:first error:parts[1]]; return; }

    if ([what isEqualToString:@"title"]) _title = [first copy];
    else if ([what isEqualToString:@"address"]) { if ([first length]) _address = [first copy]; }
    else if ([what isEqualToString:@"progress"]) _progress = [first doubleValue];
    else if ([what isEqualToString:@"link"]) _link = [first copy];
    else if ([what isEqualToString:@"security"]) _security = [first copy];
    else if ([what isEqualToString:@"history"]) {
        _canGoBack = [first boolValue];
        _canGoForward = [parts[1] boolValue];
    } else if ([what isEqualToString:@"started"]) {
        _isLoading = YES;
        _progress = 0;
        _link = @"";
    } else if ([what isEqualToString:@"finished"]) _isLoading = NO;
    else if ([what isEqualToString:@"error"]) _isLoading = NO;
    else if ([what isEqualToString:@"crashed"]) {
        _isLoading = NO;
        [_owner pageChanged:self];
        if (NSRunAlertPanel(@"Page Ended", @"The page \"%@\" ended because of a problem.", @"Reload", @"Cancel", nil,
                            [_title length] ? _title : _address) == NSAlertDefaultReturn) [self order:@"reload" with:nil];
        return;
    } else return;
    [_owner pageChanged:self];
}

@end

// MARK: -

@interface WBFullWindow : NSWindow
@end

@implementation WBFullWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

// While a panel waits for an answer the pages hear nothing, as the rest of the browser.
static int panels;
static NSString *const WBPanelsDidChange = @"WBPanelsDidChange";

@implementation WBPageView {
    __weak WBPage *_page;
    Window _box, _plug, _cover;
    BOOL _moving;
}

// The orders of XEmbed that a window gives to what it holds.
enum { WBEmbedded = 0, WBActive = 1, WBInactive = 2, WBFocusIn = 4, WBFocusOut = 5 };

- (instancetype)initWithPage:(WBPage *)page {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 100, 100)])) {
        _page = page;
        [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    }
    return self;
}

- (void)_panels:(NSNotification *)notification {
    if (!_box) return;
    Display *display = [self _display];
    if (!_cover) {
        XSetWindowAttributes none = { .do_not_propagate_mask = ButtonPressMask | ButtonReleaseMask | PointerMotionMask };
        _cover = XCreateWindow(display, _box, 0, 0, 16000, 16000, 0, 0, InputOnly, CopyFromParent, CWDontPropagate, &none);
    }
    if (panels > 0) XMapRaised(display, _cover);
    else XUnmapWindow(display, _cover);
    XFlush(display);
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (Display *)_display { return (Display *)[GSCurrentServer() serverDevice]; }

// In the coordinates of X: from the top left corner of the window's contents.
- (XRectangle)_area {
    NSRect r = [self convertRect:[self bounds] toView:nil];
    float left = 0, right = 0, top = 0, bottom = 0;
    [GSCurrentServer() styleoffsets:&left :&right :&top :&bottom :[[self window] styleMask]];
    CGFloat height = NSHeight([[self window] frame]) - top;
    return (XRectangle){ .x = NSMinX(r) - left, .y = height - NSMaxY(r),
                         .width = MAX(1, NSWidth(r)), .height = MAX(1, NSHeight(r)) };
}

- (Window)_parent {
    NSInteger number = [[self window] windowNumber];
    return number > 0 ? (Window)(uintptr_t)[GSCurrentServer() windowDevice:number] : 0;
}

- (void)attach {
    Window parent = _box ? 0 : [self _parent];
    if (!parent) return;
    XRectangle r = [self _area];
    Display *display = [self _display];
    _box = XCreateSimpleWindow(display, parent, r.x, r.y, r.width, r.height, 0, 0,
                               WhitePixel(display, DefaultScreen(display)));
    if (![self isHiddenOrHasHiddenAncestor]) XMapWindow(display, _box);
    // The engine looks for it from its own connection.
    XSync(display, False);
    [_page order:@"attach" with:@[ [NSString stringWithFormat:@"%lu", _box] ]];
}

- (void)detach {
    if (_box) XDestroyWindow([self _display], _box);
    _box = _plug = _cover = 0;
}

- (void)plugged:(unsigned long)plug {
    if (!_box) return;
    _plug = plug;
    [self _place];
    XMapWindow([self _display], _plug);
    [self _panels:nil];
    [self _embed:WBEmbedded];
    if ([[self window] isKeyWindow]) [self _embed:WBActive];
    if ([[self window] firstResponder] == self) [self _embed:WBFocusIn];
}

- (void)_embed:(long)message {
    if (!_plug) return;
    Display *display = [self _display];
    XEvent event = { 0 };
    event.xclient.type = ClientMessage;
    event.xclient.window = _plug;
    event.xclient.message_type = XInternAtom(display, "_XEMBED", False);
    event.xclient.format = 32;
    event.xclient.data.l[0] = CurrentTime;
    event.xclient.data.l[1] = message;
    if (message == WBEmbedded) event.xclient.data.l[3] = _box;
    XSendEvent(display, _plug, False, NoEventMask, &event);
    XFlush(display);
}

- (void)_place {
    if (!_box || _moving) return;
    XRectangle r = [self _area];
    XMoveResizeWindow([self _display], _box, r.x, r.y, r.width, r.height);
    if (_plug) XMoveResizeWindow([self _display], _plug, 0, 0, r.width, r.height);
    XFlush([self _display]);
}

- (void)setFrame:(NSRect)frame { [super setFrame:frame]; [self _place]; }
- (void)setFrameSize:(NSSize)size { [super setFrameSize:size]; [self _place]; }
- (void)setFrameOrigin:(NSPoint)origin { [super setFrameOrigin:origin]; [self _place]; }

- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
    if (!_box) return;
    if (hidden) XUnmapWindow([self _display], _box);
    else XMapWindow([self _display], _box);
    XFlush([self _display]);
}

- (void)moveToView:(NSView *)view frame:(NSRect)frame {
    _moving = YES;
    [super setFrame:frame];
    [view addSubview:self];
    _moving = NO;
    Window parent = [self _parent];
    if (!_box || !parent) return;
    XRectangle r = [self _area];
    XReparentWindow([self _display], _box, parent, r.x, r.y);
    [self _place];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center removeObserver:self];
    if (![self window]) return;
    [center addObserver:self selector:@selector(_panels:) name:WBPanelsDidChange object:nil];
    [center addObserver:self selector:@selector(_active:) name:NSWindowDidBecomeKeyNotification object:[self window]];
    [center addObserver:self selector:@selector(_inactive:) name:NSWindowDidResignKeyNotification object:[self window]];
}

- (void)_active:(NSNotification *)notification { [self _embed:WBActive]; }
- (void)_inactive:(NSNotification *)notification { [self _embed:WBInactive]; }

- (BOOL)isOpaque { return YES; }

- (void)drawRect:(NSRect)rect {
    [[NSColor whiteColor] set];
    NSRectFill(rect);
}

// MARK: - Keyboard

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { [self _embed:WBFocusIn]; return YES; }
- (BOOL)resignFirstResponder { [self _embed:WBFocusOut]; return YES; }

// X gives the keys to the window of the browser: they go on to the page as they came.
- (void)_send:(NSEvent *)event type:(int)type {
    if (!_plug) return;
    Display *display = [self _display];
    Window root, child;
    int a, b, x, y;
    unsigned mask = 0;
    XQueryPointer(display, _box, &root, &child, &a, &b, &x, &y, &mask);
    XEvent key = { 0 };
    key.xkey.type = type;
    key.xkey.display = display;
    key.xkey.window = _plug;
    key.xkey.root = root;
    key.xkey.time = [event timestamp] * 1000;
    key.xkey.keycode = [event keyCode];
    // The buttons of the mouse are not of the keyboard.
    key.xkey.state = mask & ~(Button1Mask | Button2Mask | Button3Mask | Button4Mask | Button5Mask);
    key.xkey.same_screen = True;
    XSendEvent(display, _plug, False, NoEventMask, &key);
    XFlush(display);
}

- (void)keyDown:(NSEvent *)event { [self _send:event type:KeyPress]; }
- (void)keyUp:(NSEvent *)event { [self _send:event type:KeyRelease]; }

- (void)_edit:(NSString *)command { [_page order:@"edit" with:@[ command ]]; }
- (void)cut:(id)sender { [self _edit:@"Cut"]; }
- (void)copy:(id)sender { [self _edit:@"Copy"]; }
- (void)paste:(id)sender { [self _edit:@"Paste"]; }
- (void)delete:(id)sender { [self _edit:@"Delete"]; }
- (void)selectAll:(id)sender { [self _edit:@"SelectAll"]; }
- (void)undo:(id)sender { [self _edit:@"Undo"]; }
- (void)redo:(id)sender { [self _edit:@"Redo"]; }

@end

// MARK: - The keyboard and the windows

@interface WBFocus : NSObject
@end

@implementation WBFocus

- (void)became:(NSNotification *)notification {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self performSelector:@selector(_give:) withObject:[notification object] afterDelay:.05
                  inModes:@[ NSDefaultRunLoopMode, NSModalPanelRunLoopMode ]];
}

// AppKit asks for the focus with the time of the last event it saw, and those of a page it does not
// see: X takes it for an old request, and the keys would go on to the window that had them.
- (void)_give:(NSWindow *)window {
    Display *display = (Display *)[GSCurrentServer() serverDevice];
    if (![window isKeyWindow] || ![window isVisible] || [window windowNumber] <= 0) return;
    Window wanted = (Window)(uintptr_t)[GSCurrentServer() windowDevice:[window windowNumber]], now = 0;
    int revert = 0;
    XWindowAttributes state;
    XGetInputFocus(display, &now, &revert);
    if (now == wanted || !XGetWindowAttributes(display, wanted, &state) || state.map_state != IsViewable) return;
    XSetInputFocus(display, wanted, RevertToParent, CurrentTime);
    XFlush(display);
}

@end

void WBKeepFocus(void) {
    static WBFocus *focus;
    if (focus) return;
    focus = [[WBFocus alloc] init];
    [[NSNotificationCenter defaultCenter] addObserver:focus selector:@selector(became:)
                                                 name:NSWindowDidBecomeKeyNotification object:nil];
}

@implementation WBApplication

// AppKit makes the panel the key window before showing it, when a window cannot be it yet.
- (NSInteger)runModalForWindow:(NSWindow *)window {
    [self performSelector:@selector(_makeKey:) withObject:window afterDelay:0 inModes:@[ NSModalPanelRunLoopMode ]];
    panels++;
    [[NSNotificationCenter defaultCenter] postNotificationName:WBPanelsDidChange object:self];
    NSInteger answer = [super runModalForWindow:window];
    panels--;
    [[NSNotificationCenter defaultCenter] postNotificationName:WBPanelsDidChange object:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_makeKey:) object:window];
    return answer;
}

- (void)_makeKey:(NSWindow *)window {
    if ([self isActive] && [self modalWindow] == window) [window makeKeyWindow];
}

@end
