// Page full screen (Fullscreen.h) through the real page_open, present_window
// and page_close with real web views. Local HTML, non-persistent data store.
// Built and run by app/tests/fullscreen.rs.
//
// The default run never takes over the screen: it replaces WebKit's own window
// work with the same view swap, as observed on macOS 14, in windows that are
// never shown. With --real the same scenarios use real WebKit full screen,
// plus a video, a page crash, Escape, menu shortcuts and a browser window that
// is already full screen. That run covers the screen and ends by itself.
#import "Browser.m"
#include <assert.h>
#include <signal.h>
#include <unistd.h>
#import <objc/runtime.h>

#define CHECK(ok) do { if (!(ok)) { fprintf(stderr, "Line %d: %s (%s)\n", __LINE__, #ok, stage); exit(1); } } while (0)
static BOOL real;
static const char *stage = "start";

static void spin(double seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    do { @autoreleasepool {
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:.01]
            inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
    } } while (end.timeIntervalSinceNow > 0);
}
static void waitFor(const char *what, BOOL (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:6];
    while (!ready() && end.timeIntervalSinceNow > 0) spin(.01);
    if (!ready()) { fprintf(stderr, "Timed out: %s (%s)\n", what, stage); exit(1); }
}
static id js(WKWebView *web, NSString *source) {
    __block BOOL done = NO;
    __block id result;
    [web evaluateJavaScript:source completionHandler:^(id value, NSError *error) { result = value; done = YES; }];
    waitFor(source.UTF8String, ^BOOL { return done; });
    return result;
}

#pragma mark A small coordinator

static NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *model; // window → tabs; tab ID == load ID
static NSMutableDictionary<NSString *, NSNumber *> *chosen;
static NSMutableArray<NSString *> *sent;
static void presentAll(void) {
    for (NSString *wid in [model.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSMutableString *line = [NSMutableString stringWithFormat:@"S\t%@\t%@", wid, chosen[wid]];
        for (NSNumber *tab in model[wid]) [line appendFormat:@"\t%@|41|687474703a2f2f61||||0|r", tab];
        present_window(line.UTF8String, chosen[wid].unsignedLongLongValue);
    }
}
static bool refreshAll(void) { presentAll(); return true; }
static void ignoreReport(uint64_t tab, uint64_t load, const char *url, const char *title, bool failed, bool visit) {}
static void run(const char *raw) {
    [sent addObject:@(raw)];
    NSArray *f = [@(raw) componentsSeparatedByString:@"\t"];
    if ([f[0] isEqual:@"select"]) chosen[f[1]] = @([f[2] integerValue]);
    else if ([f[0] isEqual:@"close"]) {
        NSNumber *tab = @([f[2] integerValue]);
        [model[f[1]] removeObject:tab];
        if ([chosen[f[1]] isEqual:tab]) chosen[f[1]] = model[f[1]].lastObject;
        page_close(tab.unsignedLongLongValue);
        // As the coordinator does for an empty window.
        if (!model[f[1]].count) { [model removeObjectForKey:f[1]]; dismiss_window([f[1] integerValue]); }
    } else if ([f[0] isEqual:@"closewindow"]) {
        for (NSNumber *tab in model[f[1]]) page_close(tab.unsignedLongLongValue);
        [model removeObjectForKey:f[1]];
    } else return;
    presentAll();
}
static void moveTab(NSNumber *tab, NSString *from, NSString *to) {
    [model[from] removeObject:tab];
    if (!model[to]) model[to] = [NSMutableArray array];
    [model[to] addObject:tab];
    chosen[to] = tab;
    if (model[from].count) chosen[from] = model[from].lastObject;
    else { [model removeObjectForKey:from]; dismiss_window(from.integerValue); }
    presentAll();
}
static ShellView *shellOf(NSString *wid) { return (ShellView *)windows[wid].contentView; }
static BrowserPage *pageOf(NSNumber *tab) { return pages[tab]; }
static WKWebView *webOf(NSNumber *tab) { return (WKWebView *)pageOf(tab).view; }
static uint64_t nextTab = 100;
static NSNumber *openTab(NSString *wid) {
    NSNumber *tab = @(++nextTab);
    if (!model[wid]) model[wid] = [NSMutableArray array];
    [model[wid] addObject:tab];
    chosen[wid] = tab;
    page_open(tab.unsignedLongLongValue, tab.unsignedLongLongValue, "https://full.invalid/");
    presentAll();
    if (real) { [windows[wid] makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; }
    waitFor("page load", ^BOOL { return pageOf(tab).finished; });
    js(webOf(tab), @"document.body.innerHTML = '<canvas id=c width=64 height=36></canvas><input id=box>';"
        "document.body.style.background = '#246'; box.focus(); 0");
    return tab;
}

#pragma mark Stand-in for WebKit's window work

static NSMapTable<WKWebView *, NSMutableDictionary *> *fakes; // state, placeholder, window
static WKFullscreenState fakeState(WKWebView *web, SEL _cmd) { return [[fakes objectForKey:web][@"state"] integerValue]; }
static void setFake(WKWebView *web, WKFullscreenState state) {
    [web willChangeValueForKey:@"fullscreenState"];
    [fakes objectForKey:web][@"state"] = @(state);
    [web didChangeValueForKey:@"fullscreenState"];
}
static void fakeEnter(WKWebView *web) {
    NSView *placeholder = [[NSView alloc] initWithFrame:web.frame];
    placeholder.autoresizingMask = web.autoresizingMask;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1400, 900) styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    [fakes setObject:[@{@"placeholder": placeholder, @"window": window} mutableCopy] forKey:web];
    [web.superview addSubview:placeholder positioned:NSWindowAbove relativeTo:web];
    [web removeFromSuperview];
    web.frame = window.contentView.bounds;
    [window.contentView addSubview:web];
    setFake(web, WKFullscreenStateEnteringFullscreen);
    setFake(web, WKFullscreenStateInFullscreen);
}
static void fakeFinish(WKWebView *web) {
    NSView *placeholder = [fakes objectForKey:web][@"placeholder"];
    // Pulled out early: WebKit loses the view, which is what must not happen.
    CHECK(web.window == [fakes objectForKey:web][@"window"]);
    [web removeFromSuperview];
    web.frame = placeholder.frame;
    web.autoresizingMask = placeholder.autoresizingMask;
    [placeholder.superview addSubview:web positioned:NSWindowBelow relativeTo:placeholder];
    // WebKit orders this window to the front, so it must not be a closed one.
    CHECK(!web.window || [windows.allValues containsObject:web.window]);
    [web.window makeFirstResponder:web];
    setFake(web, WKFullscreenStateNotInFullscreen);
    [placeholder removeFromSuperview];
}
static void fakeClose(WKWebView *web, SEL _cmd, void (^done)(void)) {
    CHECK(done != nil); // WebKit crashes on nil.
    if (fakeState(web, _cmd) == WKFullscreenStateInFullscreen) {
        setFake(web, WKFullscreenStateExitingFullscreen);
        fakeFinish(web);
    }
    done();
}

static WKFullscreenState stateOf(WKWebView *web) { return web.fullscreenState; }
static void enter(NSNumber *tab) {
    WKWebView *web = webOf(tab);
    if (real) {
        // macOS refuses a new full screen window while the last one's Space is
        // still closing. WebKit then puts the page back, and the next try works.
        for (int tries = 0; tries < 4 && stateOf(web) != WKFullscreenStateInFullscreen; tries++) {
            if (tries) { spin(.4); CHECK(!fullscreenPages && web.superview); }
            js(web, @"c.requestFullscreen(); 0");
            NSDate *end = [NSDate dateWithTimeIntervalSinceNow:3];
            BOOL started = NO;
            while (stateOf(web) != WKFullscreenStateInFullscreen && end.timeIntervalSinceNow > 0) {
                spin(.01);
                if (stateOf(web) != WKFullscreenStateNotInFullscreen) started = YES;
                else if (started) break;
            }
        }
    } else fakeEnter(web);
    CHECK(stateOf(web) == WKFullscreenStateInFullscreen);
    if (real) spin(.1);
}
// The page asks to leave; WebKit's exit animation is now running.
static void beginExit(NSNumber *tab) {
    WKWebView *web = webOf(tab);
    if (real) js(web, @"document.exitFullscreen(); 0"); else setFake(web, WKFullscreenStateExitingFullscreen);
    waitFor("exit start", ^BOOL { return stateOf(web) == WKFullscreenStateExitingFullscreen; });
}
static void finishExit(WKWebView *web) {
    if (!real) fakeFinish(web);
    waitFor("exit", ^BOOL { return stateOf(web) == WKFullscreenStateNotInFullscreen; });
    spin(real ? .4 : .05);
}
static void checkIdle(void) {
    CHECK(!fullscreenPages && !fullscreenKeys && !fullscreenMenu && !fullscreenRetirees);
    if (real) for (NSWindow *w in NSApp.windows)
        CHECK(!(w.visible && [w.className isEqual:@"WebCoreFullScreenWindow"]));
}
// The tab shows its page, at the size of the content area and with focus.
static void checkShown(NSString *wid, NSNumber *tab) {
    ShellView *shell = shellOf(wid);
    WKWebView *web = webOf(tab);
    CHECK([shell.selected isEqual:tab.stringValue]);
    CHECK(shell.content.subviews.firstObject == web && shell.content.subviews.count == 1);
    CHECK(NSEqualRects(web.frame, shell.content.bounds));
    CHECK(PageSelectedIn(shell) == pageOf(tab) && !pageOf(tab).fullscreenPlaceholder);
    NSResponder *focus = shell.window.firstResponder;
    CHECK([focus isKindOfClass:NSView.class] && [(NSView *)focus isDescendantOf:web]);
}

#pragma mark Scenarios

static NSEvent *keyDown(NSWindow *w, unsigned short code, NSString *c, NSEventModifierFlags flags) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil
        characters:c charactersIgnoringModifiers:c isARepeat:NO keyCode:code];
}
static NSMenuItem *menuItem(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqual:title]) return item;
        NSMenuItem *found = item.submenu ? menuItem(item.submenu, title) : nil;
        if (found) return found;
    }
    return nil;
}

static void enabledEverywhere(void) {
    stage = "setting";
    NSNumber *tab = openTab(@"1");
    CHECK([js(webOf(tab), @"document.fullscreenEnabled") boolValue]);
    checkIdle();
    // A window.open child is built from WebKit's configuration.
    linkPending = [WKWebViewConfiguration new];
    page_open(90, 90, "https://child.invalid/");
    CHECK(webOf(@90).configuration.preferences.elementFullscreenEnabled && pageOf(@90).observingFullscreen);
    CHECK(FullscreenEverywhere());
    page_close(90);
}
static void enterAndLeave(void) {
    stage = "enter and leave";
    NSNumber *tab = chosen[@"1"];
    BrowserPage *page = pageOf(tab);
    WKWebView *web = webOf(tab);
    ShellView *shell = shellOf(@"1");
    NSRect frame = shell.window.frame, content = shell.content.frame;
    CGFloat toolbar = shell.toolbarHeight;
    CHECK(!FullscreenProtects(page));
    enter(tab);
    NSWindow *cover = web.window;
    CHECK(cover != shell.window && fullscreenKeys && fullscreenMenu && FullscreenProtects(page));
    CHECK(FullscreenShell(cover) == shell && !FullscreenShell(shell.window));
    // Every title, loading or playback change presents the window again.
    presentAll(); presentAll();
    CHECK(web.window == cover && stateOf(web) == WKFullscreenStateInFullscreen);
    CHECK(shell.content.subviews.count == 1 && shell.content.subviews.firstObject == page.fullscreenPlaceholder);
    CHECK(PageSelectedIn(shell) == page && shell.findHandler);
    // Resizing the hidden window resizes the page when it returns.
    NSRect larger = NSInsetRect(frame, -20, -10);
    if (!(shell.window.styleMask & NSWindowStyleMaskFullScreen)) [shell.window setFrame:larger display:NO];
    beginExit(tab);
    CHECK(FullscreenProtects(page));
    finishExit(web);
    if (!(shell.window.styleMask & NSWindowStyleMaskFullScreen)) {
        CHECK(NSEqualRects(shell.window.frame, larger));
        [shell.window setFrame:frame display:NO];
    }
    [shell layoutSubtreeIfNeeded];
    CHECK(NSEqualRects(shell.window.frame, frame) && NSEqualRects(shell.content.frame, content) && shell.toolbarHeight == toolbar);
    checkShown(@"1", tab);
    checkIdle();
}
static void switchTabs(void) {
    stage = "switch tabs";
    NSNumber *tab = chosen[@"1"], *other = openTab(@"1");
    ShellView *shell = shellOf(@"1");
    run([NSString stringWithFormat:@"select\t1\t%@", tab].UTF8String);
    enter(tab);
    run([NSString stringWithFormat:@"select\t1\t%@", other].UTF8String);
    CHECK(stateOf(webOf(tab)) == WKFullscreenStateNotInFullscreen && !webOf(tab).superview);
    checkShown(@"1", other);
    spin(real ? .4 : .05);
    checkIdle();
    CHECK(!webOf(tab).superview);
    run([NSString stringWithFormat:@"select\t1\t%@", tab].UTF8String);
    checkShown(@"1", tab);

    // Full screen alone keeps an otherwise unloadable page.
    if (!real) {
        run([NSString stringWithFormat:@"select\t1\t%@", other].UTF8String);
        BrowserPage *page = pageOf(tab);
        page.unsafeNavigation = NO;
        CHECK(canProbe(page, page.generation));
        setFake(webOf(tab), WKFullscreenStateInFullscreen);
        CHECK(!canProbe(page, page.generation));
        setFake(webOf(tab), WKFullscreenStateNotInFullscreen);
        run([NSString stringWithFormat:@"select\t1\t%@", tab].UTF8String);
        spin(.05);
        checkShown(@"1", tab);
    }

    stage = "switch tabs while leaving";
    enter(tab);
    beginExit(tab);
    run([NSString stringWithFormat:@"select\t1\t%@", other].UTF8String);
    checkShown(@"1", other);
    finishExit(webOf(tab));
    CHECK(!webOf(tab).superview);
    checkShown(@"1", other);
    checkIdle();

    stage = "switch away and back while leaving";
    run([NSString stringWithFormat:@"select\t1\t%@", tab].UTF8String);
    enter(tab);
    beginExit(tab);
    run([NSString stringWithFormat:@"select\t1\t%@", other].UTF8String);
    run([NSString stringWithFormat:@"select\t1\t%@", tab].UTF8String);
    CHECK(shell.content.subviews.firstObject == pageOf(tab).fullscreenPlaceholder);
    finishExit(webOf(tab));
    checkShown(@"1", tab);
    CHECK([js(webOf(tab), @"document.getElementById('c') !== null") boolValue]);
    checkIdle();
}
static void closeTabs(void) {
    stage = "close the tab";
    NSNumber *left = chosen[@"1"], *tab = openTab(@"1");
    __weak WKWebView *gone;
    @autoreleasepool {
        gone = webOf(tab);
        enter(tab);
        run([NSString stringWithFormat:@"close\t1\t%@", tab].UTF8String);
        CHECK(!pageOf(tab) && !gone.superview && !FullscreenActive(gone));
    }
    CHECK(model[@"1"].lastObject == chosen[@"1"]);
    checkShown(@"1", chosen[@"1"]);
    spin(real ? .4 : .05);
    checkIdle();

    stage = "close the tab while leaving";
    tab = openTab(@"1");
    @autoreleasepool {
        WKWebView *web = webOf(tab);
        gone = web;
        enter(tab);
        beginExit(tab);
        run([NSString stringWithFormat:@"close\t1\t%@", tab].UTF8String);
        CHECK(!pageOf(tab) && fullscreenRetirees.count == 1 && web.superview);
        checkShown(@"1", chosen[@"1"]);
        finishExit(web);
        CHECK(!web.superview);
    }
    checkIdle();

    stage = "window.close";
    tab = openTab(@"1");
    enter(tab);
    [pageOf(tab) webViewDidClose:webOf(tab)];
    waitFor("window.close", ^BOOL { return !pageOf(tab); });
    checkShown(@"1", chosen[@"1"]);
    spin(real ? .4 : .05);
    checkIdle();
    run([NSString stringWithFormat:@"select\t1\t%@", left].UTF8String);
}
static void moveTabs(void) {
    stage = "move the tab to another window";
    NSNumber *tab = openTab(@"1");
    enter(tab);
    moveTab(tab, @"1", @"2");
    CHECK(stateOf(webOf(tab)) == WKFullscreenStateNotInFullscreen);
    CHECK(webOf(tab).superview == shellOf(@"2").content);
    checkShown(@"1", chosen[@"1"]);
    spin(real ? .4 : .05);
    checkShown(@"2", tab);
    checkIdle();

    NSWindow *closing;
    for (int leaving = 0; leaving < 2; leaving++) {
        stage = leaving ? "move the only tab while leaving" : "move the only tab";
        if (leaving) moveTab(tab, @"1", @"2");
        closing = windows[@"2"];
        if (real) [closing makeKeyAndOrderFront:nil];
        enter(tab);
        if (leaving) beginExit(tab);
        moveTab(tab, @"2", @"1");
        CHECK(!windows[@"2"] && !closing.visible);
        if (leaving) finishExit(webOf(tab)); else spin(real ? .4 : .05);
        checkShown(@"1", tab);
        CHECK(!closing.visible);
        checkIdle();
    }

    stage = "close the window";
    NSNumber *last = openTab(@"3");
    closing = windows[@"3"];
    closing.delegate = (id<NSWindowDelegate>)NSApp.delegate;
    enter(last);
    [closing close];
    CHECK(!pageOf(last) && !windows[@"3"]);
    spin(real ? .4 : .05);
    CHECK(!closing.visible);
    checkIdle();

    stage = "a new window opens";
    enter(tab);
    NSNumber *fresh = openTab(@"4");
    CHECK(stateOf(webOf(tab)) == WKFullscreenStateNotInFullscreen);
    spin(real ? .4 : .05);
    checkShown(@"1", tab);
    checkShown(@"4", fresh);
    run([NSString stringWithFormat:@"close\t4\t%@", fresh].UTF8String);
    checkIdle();
}
static void navigateAndCrash(void) {
    stage = "typed address";
    NSNumber *tab = openTab(@"1");
    WKWebView *web = webOf(tab);
    enter(tab);
    NSNumber *load = @(++nextTab);
    [model[@"1"] replaceObjectAtIndex:[model[@"1"] indexOfObject:tab] withObject:load];
    chosen[@"1"] = load;
    page_navigate(load.unsignedLongLongValue - 1, tab.unsignedLongLongValue, load.unsignedLongLongValue, "https://reader.invalid/read");
    CHECK(pageOf(load) && webOf(load) == web && !FullscreenActive(web));
    pageOf(load).tab = load.unsignedLongLongValue; // This model keeps tab and load IDs equal.
    presentAll();
    waitFor("navigation", ^BOOL { return pageOf(load).finished; });
    spin(real ? .4 : .05);
    checkShown(@"1", load);
    checkIdle();
    run([NSString stringWithFormat:@"close\t1\t%@", load].UTF8String);

    stage = "page error";
    tab = openTab(@"1");
    enter(tab);
    if (real) kill([[webOf(tab) valueForKey:@"_webProcessIdentifier"] intValue], SIGKILL);
    else [pageOf(tab) webViewWebContentProcessDidTerminate:webOf(tab)];
    waitFor("error page", ^BOOL { return pageOf(tab).errorPage != nil; });
    spin(real ? .4 : .05);
    ShellView *shell = shellOf(@"1");
    CHECK(!FullscreenActive(webOf(tab)) && shell.content.subviews.firstObject == webOf(tab));
    CHECK(NSEqualRects(pageOf(tab).errorPage.frame, webOf(tab).bounds) && NSEqualRects(webOf(tab).frame, shell.content.bounds));
    checkIdle();
    run([NSString stringWithFormat:@"close\t1\t%@", tab].UTF8String);
}
static void commands(void) {
    NSNumber *tab = model[@"1"].firstObject, *second = model[@"1"][1];
    NSEventModifierFlags cmd = NSEventModifierFlagCommand, ctrl = NSEventModifierFlagControl;
    void (^again)(void) = ^{
        run([NSString stringWithFormat:@"select\t1\t%@", tab].UTF8String);
        if (real) [windows[@"1"] makeKeyAndOrderFront:nil];
        enter(tab);
        [sent removeAllObjects];
    };
    stage = "page keys";
    again();
    NSWindow *cover = webOf(tab).window;
    for (NSEvent *e in @[keyDown(cover, 53, @"\e", 0), keyDown(cover, 49, @" ", 0), keyDown(cover, 3, @"f", 0),
                         keyDown(cover, 8, @"c", cmd), keyDown(cover, 24, @"=", cmd), keyDown(cover, 12, @"q", cmd)])
        CHECK(e.window == cover && FullscreenKey(e) == e);
    CHECK(FullscreenKey(keyDown(windows[@"1"], 13, @"w", cmd)) != nil && FullscreenActive(webOf(tab)));

    stage = "Control-Tab";
    CHECK(!FullscreenKey(keyDown(cover, 48, @"\t", ctrl)));
    CHECK(sent.count == 1 && [sent[0] isEqual:([NSString stringWithFormat:@"select\t1\t%@", second])]);
    checkShown(@"1", second);
    spin(real ? .4 : 0);

    stage = "Globe-F";
    again();
    CHECK(!FullscreenKey(keyDown(webOf(tab).window, 3, @"f", NSEventModifierFlagFunction)));
    CHECK(!sent.count && !FullscreenActive(webOf(tab)));
    spin(real ? .4 : .05);
    checkShown(@"1", tab);

    stage = "menu commands";
    again();
    NSMenuItem *zoom = menuItem(NSApp.mainMenu, @"Zoom In"), *copy = menuItem(NSApp.mainMenu, @"Copy"),
        *next = menuItem(NSApp.mainMenu, @"Select Next Tab"), *history = menuItem(NSApp.mainMenu, @"Show All History");
    CHECK(zoom && copy && next && history);
    CHECK(windows[@"1"].firstResponder == shellOf(@"1"));
    if (real) {
        CHECK(PageCommandShell() == shellOf(@"1"));
        FullscreenMenuWillSend(zoom); FullscreenMenuWillSend(copy);
        CHECK(FullscreenActive(webOf(tab)));
        // Through the real menu bar and WebKit's window.
        [NSApp sendEvent:keyDown(webOf(tab).window, 19, @"2", cmd)];
        waitFor("⌘2", ^BOOL { return sent.count > 0; });
        CHECK([sent isEqual:(@[[NSString stringWithFormat:@"select\t1\t%@", second]])]);
        CHECK(!FullscreenActive(webOf(tab)));
        checkShown(@"1", second);
        spin(.4);
        checkIdle();
    }

    stage = "Command-W";
    tab = openTab(@"1");
    enter(tab);
    [sent removeAllObjects];
    [NSApp sendEvent:keyDown(webOf(tab).window, 13, @"w", cmd)];
    CHECK([sent isEqual:(@[[NSString stringWithFormat:@"close\t1\t%@", tab]])] && !pageOf(tab));
    checkShown(@"1", chosen[@"1"]);
    spin(real ? .4 : .05);
    checkIdle();

    stage = "quit";
    tab = chosen[@"1"];
    enter(tab);
    [(BrowserHost *)NSApp.delegate applicationWillTerminate:[NSNotification notificationWithName:@"" object:nil]];
    CHECK(!FullscreenActive(webOf(tab)));
    checkShown(@"1", tab);
    spin(real ? .4 : .05);
    checkIdle();
}
static void realOnly(void) {
    stage = "Escape";
    NSNumber *tab = chosen[@"1"];
    WKWebView *web = webOf(tab);
    enter(tab);
    [NSApp sendEvent:keyDown(web.window, 53, @"\e", 0)];
    finishExit(web);
    checkShown(@"1", tab);
    checkIdle();

    stage = "tab switched before WebKit enters";
    js(web, @"c.requestFullscreen(); 0");
    run([NSString stringWithFormat:@"select\t1\t%@", model[@"1"].firstObject].UTF8String);
    spin(1);
    CHECK(!FullscreenActive(web) && !web.superview);
    checkShown(@"1", model[@"1"].firstObject);
    checkIdle();
    run([NSString stringWithFormat:@"select\t1\t%@", tab].UTF8String);

    stage = "video";
    js(web, @"c.getContext('2d').fillRect(0, 0, 64, 36); window.v = document.createElement('video'); v.muted = true;"
        "v.srcObject = c.captureStream(10); document.body.append(v); v.play();"
        "setInterval(() => c.getContext('2d').fillRect(0, 0, 64, 36), 100); 0");
    waitFor("video", ^BOOL { return [js(web, @"v.videoWidth > 0 && v.webkitSupportsFullscreen") boolValue]; });
    js(web, @"v.webkitEnterFullscreen(); 0");
    waitFor("video full screen", ^BOOL { return stateOf(web) == WKFullscreenStateInFullscreen; });
    presentAll();
    CHECK(FullscreenProtects(pageOf(tab)) && !canProbe(pageOf(tab), pageOf(tab).generation));
    js(web, @"v.webkitExitFullscreen(); 0");
    finishExit(web);
    checkShown(@"1", tab);
    CHECK([js(web, @"!v.paused") boolValue]);
    checkIdle();

    stage = "browser window already full screen";
    NSWindow *w = windows[@"1"];
    [w toggleFullScreen:nil];
    waitFor("window full screen", ^BOOL { return (w.styleMask & NSWindowStyleMaskFullScreen) != 0; });
    spin(1.2);
    enterAndLeave();
    CHECK(w.styleMask & NSWindowStyleMaskFullScreen);
    enter(tab);
    run([NSString stringWithFormat:@"select\t1\t%@", model[@"1"].firstObject].UTF8String);
    spin(.4);
    CHECK((w.styleMask & NSWindowStyleMaskFullScreen) && !web.superview);
    checkShown(@"1", model[@"1"].firstObject);
    checkIdle();
    [w toggleFullScreen:nil];
    waitFor("window normal", ^BOOL { return !(w.styleMask & NSWindowStyleMaskFullScreen); });
    spin(1);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        real = argc > 1 && !strcmp(argv[1], "--real");
        alarm(real ? 90 : 50);
        smoke = linkTest = YES; // No windows, alerts or stored data; no smoke stages.
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:real ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        spin(.1);
        BrowserHost *host = [BrowserHost new];
        // Set after launching, so the app's own launch code never runs here.
        NSApp.delegate = host;
        CHECK(!historyMenu);
        ShellInstallMainMenu(host, NULL, NULL);
        ShellUsePreferences(PagePreferencesStore(YES));
        passiveScript = [[WKUserScript alloc] initWithSource:@"" injectionTime:0 forMainFrameOnly:YES];
        youtubeScript = passiveScript;
        pages = [NSMutableDictionary dictionary];
        windows = [NSMutableDictionary dictionary];
        model = [NSMutableDictionary dictionary];
        chosen = [NSMutableDictionary dictionary];
        sent = [NSMutableArray array];
        sendCommand = run;
        ShellSetCommandSink(run);
        report = ignoreReport;
        refreshTabs = refreshAll;
        if (!real) {
            fakes = [NSMapTable weakToStrongObjectsMapTable];
            class_addMethod(BrowserWebView.class, @selector(fullscreenState), (IMP)fakeState, "q@:");
            class_addMethod(BrowserWebView.class, @selector(closeAllMediaPresentationsWithCompletionHandler:), (IMP)fakeClose, "v@:@?");
        }
        // An optional second argument runs one group on its own.
        const char *only = argc > 2 ? argv[2] : "";
        enabledEverywhere();
        openTab(@"1");
        BOOL all = !*only;
        if (all || !strcmp(only, "tabs")) { enterAndLeave(); switchTabs(); closeTabs(); }
        if (all || !strcmp(only, "windows")) { moveTabs(); navigateAndCrash(); }
        if (all || !strcmp(only, "commands")) commands();
        if (real && (all || !strcmp(only, "system"))) realOnly();
        for (NSNumber *load in pages.allKeys) page_close(load.unsignedLongLongValue);
        spin(.05);
        checkIdle();
        puts(real ? "Real page full screen checks passed" : "Page full screen checks passed");
        NSApp.delegate = nil;
        exit(0);
    }
}
