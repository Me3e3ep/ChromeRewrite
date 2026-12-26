// Full screen requested by a page (requestFullscreen, a video's full screen
// button), as on Netflix and YouTube. Included once by Browser.m after the page
// registry. Browser.m hooks:
//   page_open → FullscreenAttach           observeValueForKeyPath → FullscreenChanged
//   detachWebView → FullscreenDetach       page_close → FullscreenOwnsView
//   showError, page_navigate → FullscreenLeave
//   present_window → FullscreenWillPresent, FullscreenStandIn
//   dismiss_window, windowWillClose → FullscreenLeaveShell
//   applicationWillTerminate → FullscreenLeaveAll
//   canProbe → FullscreenProtects
// PageCommands.h and Transfers.h use FullscreenShell, FullscreenStandIn and
// FullscreenLeave.
//
// How WebKit does it (macOS 13 and later): it puts a placeholder where the web
// view was, moves the web view into a window of its own and gives that window
// its own Space. On exit it swaps the web view back in for the placeholder,
// wherever the placeholder is by then. If the placeholder has no superview, the
// web view ends up without one, like any background tab.
//
// So the placeholder stands in for the page until WebKit is done. Pulling the
// web view back early leaves an empty full screen window, and WebKit then takes
// the view out of the tab for good. The browser therefore leaves full screen
// before it switches, moves or closes the tab. WebKit does that synchronously
// unless its exit animation (about 0.5 s) is already running. In that case the
// placeholder is moved or removed instead, and the web view follows it.
//
// WebKit itself handles Escape, a page that navigates or crashes, and the exit
// commands of its window. Nothing here runs while no page is full screen: the
// event monitor and the menu observer exist only in between.

static void *FullscreenContext = &FullscreenContext;
static NSMutableArray<BrowserPage *> *fullscreenPages; // nil when none
static id fullscreenKeys, fullscreenMenu;

static BOOL FullscreenActive(NSView *view) {
    if (@available(macOS 13.0, *))
        return [view isKindOfClass:WKWebView.class] &&
            ((WKWebView *)view).fullscreenState != WKFullscreenStateNotInFullscreen;
    return NO;
}
// For the unloader: a page entering, in or leaving full screen must stay loaded.
static BOOL FullscreenProtects(BrowserPage *page) { return FullscreenActive(page.view); }
// WebKit still holds this view, so removing it from its superview would strand
// the full screen window.
static BOOL FullscreenOwnsView(NSView *view) { return FullscreenActive(view); }

// The view that marks the page's place in a browser window.
static NSView *FullscreenStandIn(BrowserPage *page) {
    return FullscreenActive(page.view) && page.fullscreenPlaceholder ? page.fullscreenPlaceholder : page.view;
}
// The browser window behind a WebKit full screen window, or nil.
static ShellView *FullscreenShell(NSWindow *window) {
    if (!window) return nil;
    for (BrowserPage *page in fullscreenPages) {
        if (page.view.window != window) continue;
        NSView *root = page.fullscreenPlaceholder.window.contentView;
        if ([root isKindOfClass:ShellView.class]) return (ShellView *)root;
    }
    return nil;
}

// Returns YES once the page is back in its tab. NO means that WebKit is
// already animating the exit and finishes shortly.
static BOOL FullscreenLeave(BrowserPage *page) {
    if (!FullscreenActive(page.view)) return YES;
    WKWebView *web = (WKWebView *)page.view;
    // Also closes a picture-in-picture window of the same page, so it is used
    // only for a page that is full screen. WebKit crashes on a nil handler.
    if (@available(macOS 13.0, *))
        if (web.fullscreenState != WKFullscreenStateExitingFullscreen)
            [web closeAllMediaPresentationsWithCompletionHandler:^{}];
    return !FullscreenActive(web);
}
static void FullscreenLeaveAll(void) {
    for (BrowserPage *page in fullscreenPages.copy) FullscreenLeave(page);
}
// Before a browser window goes away. WebKit orders the window that holds the
// placeholder to the front, which would bring a closed window back.
static void FullscreenLeaveShell(ShellView *shell) {
    for (BrowserPage *page in fullscreenPages.copy)
        if (page.fullscreenPlaceholder.superview == shell.content && !FullscreenLeave(page))
            [page.fullscreenPlaceholder removeFromSuperview];
}
// Before a window shows a tab. A refresh of the full screen tab itself changes
// nothing. A new window would open behind the full screen page.
static void FullscreenWillPresent(ShellView *shell, BrowserPage *selected, BOOL created) {
    for (BrowserPage *page in fullscreenPages.copy) {
        BOOL here = page.fullscreenPlaceholder.superview == shell.content;
        if (created || here != (page == selected)) FullscreenLeave(page);
    }
}

#pragma mark Commands while full screen

// The page's window is key, so AppKit would not find the browser window's own
// shortcuts. These are the ones ShellView handles before the page sees them.
static BOOL FullscreenShellKey(NSEvent *event) {
    NSEventModifierFlags cmd = NSEventModifierFlagCommand, shift = NSEventModifierFlagShift, ctrl = NSEventModifierFlagControl;
    NSEventModifierFlags f = event.modifierFlags & (cmd | shift | ctrl | NSEventModifierFlagOption);
    NSString *c = event.charactersIgnoringModifiers.lowercaseString;
    if (event.keyCode == 48) return f == ctrl || f == (ctrl | shift);
    if (f == cmd) return [@[@"f", @"t", @"w", @"n", @"l"] containsObject:c];
    if (f == (cmd | shift)) return [@[@"a", @"t", @"w"] containsObject:c];
    return f == (cmd | ctrl) && [c isEqual:@"p"];
}
static NSEvent *FullscreenKey(NSEvent *event) {
    ShellView *shell = FullscreenShell(event.window);
    if (!shell) return event;
    NSEventModifierFlags f = event.modifierFlags;
    // Globe-F toggles full screen, as in the browser window.
    BOOL globe = (f & NSEventModifierFlagFunction) && !(f & (NSEventModifierFlagCommand | NSEventModifierFlagShift |
        NSEventModifierFlagOption | NSEventModifierFlagControl)) &&
        [event.charactersIgnoringModifiers.lowercaseString isEqual:@"f"];
    if (!globe && !FullscreenShellKey(event)) return event;
    if (event.isARepeat) return nil;
    for (BrowserPage *page in fullscreenPages.copy)
        if (page.view.window == event.window) FullscreenLeave(page);
    // ⇧⌘W is a menu command that WebKit's window would take as its own.
    if (!globe && ![shell key:event]) [shell.window performClose:nil];
    return nil;
}
// Menu commands for the browser window, such as ⌘1 or Show All History, run
// after leaving full screen. Editing and app commands leave the page alone.
static BOOL FullscreenKeeps(SEL action) {
    for (NSString *name in @[@"zoomIn:", @"zoomOut:", @"zoomReset:", @"toggleBookmarksBar:", @"toggleQuitWarning:"])
        if (action == NSSelectorFromString(name)) return YES;
    return NO;
}
static void FullscreenMenuWillSend(NSMenuItem *item) {
    if (!item.action || FullscreenKeeps(item.action)) return;
    for (BrowserPage *page in fullscreenPages.copy) {
        if (page.view.window != NSApp.keyWindow || [page.view respondsToSelector:item.action]) continue;
        if ([ShellView instancesRespondToSelector:item.action] || [NSApp.delegate respondsToSelector:item.action])
            FullscreenLeave(page);
    }
}
static void FullscreenListen(BOOL on) {
    if (on == (fullscreenKeys != nil)) return;
    if (on) {
        fullscreenKeys = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
            handler:^NSEvent *(NSEvent *event) { return FullscreenKey(event); }];
        fullscreenMenu = [NSNotificationCenter.defaultCenter addObserverForName:NSMenuWillSendActionNotification
            object:nil queue:nil usingBlock:^(NSNotification *note) { FullscreenMenuWillSend(note.userInfo[@"MenuItem"]); }];
    } else {
        [NSEvent removeMonitor:fullscreenKeys];
        [NSNotificationCenter.defaultCenter removeObserver:fullscreenMenu];
        fullscreenKeys = fullscreenMenu = nil;
    }
}

#pragma mark State

static ShellView *FullscreenShowing(BrowserPage *page) {
    NSString *tab = @(page.tab).stringValue;
    for (NSWindow *w in windows.allValues) {
        ShellView *shell = (ShellView *)w.contentView;
        if ([shell isKindOfClass:ShellView.class] && [shell.selected isEqual:tab]) return shell;
    }
    return nil;
}
static void FullscreenForget(BrowserPage *page) {
    page.fullscreenPlaceholder = nil;
    [fullscreenPages removeObject:page];
    if (fullscreenPages.count) return;
    fullscreenPages = nil;
    FullscreenListen(NO);
}
// Runs after WebKit has finished. The refresh attaches the page again if its
// tab was selected while WebKit was still moving the view.
static void FullscreenSettle(BrowserPage *page) {
    if (pages[@(page.load)] != page || FullscreenActive(page.view)) return;
    ShellView *shell = FullscreenShowing(page);
    NSResponder *focus = shell.window.firstResponder;
    if (page.view.superview == shell.content && (!focus || focus == shell.window || focus == shell))
        [shell restoreFocusForSelectedTab];
    scheduleRefresh();
}
static void FullscreenChanged(BrowserPage *page, WKWebView *web) {
    if (@available(macOS 13.0, *)) {
        if (web != page.view) return;
        if (web.fullscreenState == WKFullscreenStateNotInFullscreen) {
            FullscreenForget(page);
            dispatch_async(dispatch_get_main_queue(), ^{ FullscreenSettle(page); });
            return;
        }
        ShellView *shell = FullscreenShowing(page);
        if (![fullscreenPages containsObject:page]) {
            // WebKit has already swapped the views.
            NSView *placeholder = shell.content.subviews.firstObject;
            if (placeholder != web) page.fullscreenPlaceholder = placeholder;
            if (!fullscreenPages) fullscreenPages = [NSMutableArray array];
            [fullscreenPages addObject:page];
            FullscreenListen(YES);
            [page.sitePopup close];
            // The tab was switched before WebKit acted on the request.
            if (!page.fullscreenPlaceholder)
                dispatch_async(dispatch_get_main_queue(), ^{ FullscreenLeave(page); });
        }
        // The browser window stays the main window. With its ShellView focused,
        // AppKit finds the menu commands that have no target there.
        if (web.fullscreenState == WKFullscreenStateInFullscreen && shell.window.firstResponder == shell.window)
            [shell.window makeFirstResponder:shell];
    }
}

// Before macOS 13 WebKit does not say when a page is full screen, so the
// browser could not protect the view. Page full screen stays off there.
static void FullscreenAttach(BrowserPage *page, WKWebView *web) {
    if (@available(macOS 13.0, *)) {
        [web addObserver:page forKeyPath:@"fullscreenState" options:0 context:FullscreenContext];
        page.observingFullscreen = YES;
    }
}
static void FullscreenAllow(WKWebViewConfiguration *config) {
    if (@available(macOS 13.0, *)) config.preferences.elementFullscreenEnabled = YES;
}
// Smoke test: every live page has it, including pop-ups and restored tabs.
static BOOL FullscreenEverywhere(void) {
    if (@available(macOS 13.0, *))
        for (BrowserPage *page in pages.allValues)
            if ([page.view isKindOfClass:WKWebView.class] && (!page.observingFullscreen ||
                !((WKWebView *)page.view).configuration.preferences.elementFullscreenEnabled)) return NO;
    return YES;
}

// Keeps a closed page's view alive until WebKit's running exit has finished.
@interface FullscreenRetiree : NSObject
@property(nonatomic, strong) WKWebView *web;
@end
static NSMutableSet<FullscreenRetiree *> *fullscreenRetirees;
@implementation FullscreenRetiree
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
    change:(NSDictionary *)change context:(void *)context {
    if (FullscreenActive(self.web)) return;
    [self.web removeObserver:self forKeyPath:@"fullscreenState" context:FullscreenContext];
    // WebKit is still inside the call that finishes the exit.
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.web removeFromSuperview];
        [fullscreenRetirees removeObject:self];
        if (!fullscreenRetirees.count) fullscreenRetirees = nil;
    });
}
@end

// The page is giving up its web view: the tab closes or shows something else.
static void FullscreenDetach(BrowserPage *page, WKWebView *web) {
    if (!page.observingFullscreen) return;
    BOOL left = FullscreenLeave(page);
    [web removeObserver:page forKeyPath:@"fullscreenState" context:FullscreenContext];
    page.observingFullscreen = NO;
    if (!left) {
        [page.fullscreenPlaceholder removeFromSuperview];
        FullscreenRetiree *retiree = [FullscreenRetiree new];
        retiree.web = web;
        if (!fullscreenRetirees) fullscreenRetirees = [NSMutableSet set];
        [fullscreenRetirees addObject:retiree];
        [web addObserver:retiree forKeyPath:@"fullscreenState" options:0 context:FullscreenContext];
    }
    FullscreenForget(page);
}
