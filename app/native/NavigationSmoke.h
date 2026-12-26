// Offline smoke stage for in-place address navigation. A loopback HTTP server
// supplies synthetic pages, a redirect and a refused port. No real sites load.
#include <netinet/in.h>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>

static int navTest;
static uint64_t navTab, navLoad;
static WKWebView *navWeb;
static NSString *unloadedSelection;
static NSString *fixtureBase, *deadBase, *closedBase;
static uint16_t deadPort;

static int fixtureListen(uint16_t port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0), on = 1;
    struct sockaddr_in addr = {.sin_family = AF_INET, .sin_port = htons(port),
                               .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);
    if (fd < 0 || bind(fd, (struct sockaddr *)&addr, sizeof addr) || listen(fd, 8)) { close(fd); return -1; }
    return fd;
}

static uint16_t fixturePort(int fd) {
    struct sockaddr_in addr;
    socklen_t length = sizeof addr;
    return getsockname(fd, (struct sockaddr *)&addr, &length) ? 0 : ntohs(addr.sin_port);
}

static NSData *fixtureIcon(void) {
    NSBitmapImageRep *image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:16 pixelsHigh:16
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    memset(image.bitmapData, 0xff, image.bytesPerRow * 16);
    return [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}
// One request per connection. /old redirects to /new, /icon.png is every
// page's icon and every other path is a page.
static void fixtureServe(int fd) {
    NSData *icon = fixtureIcon();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        for (;;) {
            int client = accept(fd, NULL, NULL);
            if (client < 0) return;
            char request[2048] = {0};
            ssize_t n = read(client, request, sizeof request - 1);
            char path[256] = "/";
            if (n > 0) sscanf(request, "GET %255s", path);
            NSString *reply;
            if (!strcmp(path, "/old")) {
                reply = @"HTTP/1.1 302 Found\r\nLocation: /new\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
            } else if (!strcmp(path, "/icon.png")) {
                reply = [NSString stringWithFormat:@"HTTP/1.1 200 OK\r\nContent-Type: image/png\r\n"
                    "Content-Length: %lu\r\nConnection: close\r\n\r\n", (unsigned long)icon.length];
            } else {
                NSString *name = [@(path) stringByReplacingOccurrencesOfString:@"<" withString:@""];
                NSString *body = [NSString stringWithFormat:@"<!doctype html><title>%@</title><link rel=icon href=/icon.png>"
                    "<a id=next href=\"/b\">Next</a><p style=\"height:3000px\">%@</p>", name, name];
                reply = [NSString stringWithFormat:@"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n"
                    "Content-Length: %lu\r\nConnection: close\r\n\r\n%@",
                    (unsigned long)[body lengthOfBytesUsingEncoding:NSUTF8StringEncoding], body];
            }
            const char *bytes = reply.UTF8String;
            write(client, bytes, strlen(bytes));
            if (!strcmp(path, "/icon.png")) write(client, icon.bytes, icon.length);
            close(client);
        }
    });
}

static NSString *historyPaths(NSArray<WKBackForwardListItem *> *items) {
    NSMutableArray *paths = [NSMutableArray array];
    for (WKBackForwardListItem *item in items)
        [paths addObject:[item.URL.host isEqual:@"127.0.0.1"] ? item.URL.path : item.URL.absoluteString];
    return [paths componentsJoinedByString:@","];
}

static BOOL listIs(WKWebView *web, NSString *back, NSString *current, NSString *forward) {
    WKBackForwardList *list = web.backForwardList;
    NSURL *now = list.currentItem.URL;
    NSString *cur = [now.host isEqual:@"127.0.0.1"] ? now.path : now.absoluteString;
    BOOL ok = [historyPaths(list.backList) isEqual:back] && [cur isEqual:current] &&
        [historyPaths(list.forwardList) isEqual:forward];
    if (!ok) fprintf(stderr, "History back=%s current=%s forward=%s\n",
                     historyPaths(list.backList).UTF8String, cur.UTF8String, historyPaths(list.forwardList).UTF8String);
    return ok;
}

// Save sanitized previews when BROWSER_PREVIEW_DIR is set. Only loopback addresses appear.
static void savePreview(ShellView *shell, NSString *name) {
    NSString *dir = NSProcessInfo.processInfo.environment[@"BROWSER_PREVIEW_DIR"];
    if (!dir.length) return;
    [shell layoutSubtreeIfNeeded];
    NSBitmapImageRep *image = [shell bitmapImageRepForCachingDisplayInRect:shell.bounds];
    [shell cacheDisplayInRect:shell.bounds toBitmapImageRep:image];
    [[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES];
}

// A synthetic trackpad scroll that begins a gesture, and a tracker standing in
// for -[NSEvent trackSwipeEventWithOptions:…] that completes it.
static NSEvent *swipeScroll(int32_t dx, int32_t dy) {
    CGEventRef ref = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, dy, dx);
    CGEventSetIntegerValueField(ref, kCGScrollWheelEventIsContinuous, 1);
    CGEventSetIntegerValueField(ref, kCGScrollWheelEventScrollPhase, kCGScrollPhaseBegan);
    NSEvent *event = [NSEvent eventWithCGEvent:ref];
    CFRelease(ref);
    return event;
}
static NSUInteger swipesTracked;
// Stands in for the WebKit view under the error overlay to see what reaches it.
@interface ScrollRecorder : NSResponder
@property NSUInteger scrolls;
@end
@implementation ScrollRecorder
- (void)scrollWheel:(NSEvent *)event { self.scrolls++; }
@end
static void completedSwipe(NSEvent *event, CGFloat min, CGFloat max, ShellSwipeHandler handler) {
    CGFloat sign = event.scrollingDeltaX > 0 ? 1 : -1;
    swipesTracked++;
    handler(0.4 * sign, NSEventPhaseChanged, NO);
    if (!refreshTabs || !refreshTabs()) { finishSmoke(105); return; }
    handler(0.8 * sign, NSEventPhaseEnded, NO);
    handler(sign, NSEventPhaseNone, YES);
}

static void startNavigation(ShellView *shell) {
    int server = fixtureListen(0), dead = fixtureListen(0);
    deadPort = fixturePort(dead);
    close(dead);
    if (server < 0 || !deadPort) { finishSmoke(30); return; }
    fixtureServe(server);
    fixtureBase = [NSString stringWithFormat:@"http://127.0.0.1:%u", fixturePort(server)];
    deadBase = [NSString stringWithFormat:@"http://127.0.0.1:%u", deadPort];
    navTest = 1;
    command([@"new\t" stringByAppendingString:shell.wid]);
    navigate(shell, [fixtureBase stringByAppendingString:@"/a"]);
}

// This tab came from another origin, so the idle check must not even ask it.
// Step 13 is about restoring the list, so the rule is then lifted for the page.
static BOOL idleKeepsMixedOrigins(BrowserPage *page) {
    command(@"simulate-idle");
    BOOL kept = page.visitedOthers && page.probe != page.generation;
    page.visitedOthers = NO;
    return kept;
}

static BOOL startNavigationOnce(void) {
    static BOOL started;
    ShellView *shell = (ShellView *)windows.allValues.firstObject.contentView;
    if (started || ![shell isKindOfClass:ShellView.class]) return NO;
    started = YES;
    webTest = 0;
    dispatch_async(dispatch_get_main_queue(), ^{ startNavigation(shell); });
    return YES;
}

static void killWebProcess(BrowserPage *page, WKWebView *web) {
    pid_t pid = 0;
    if ([web respondsToSelector:NSSelectorFromString(@"_webProcessIdentifier")])
        pid = [[web valueForKey:@"_webProcessIdentifier"] intValue];
    if (pid > 0 && pid != getpid() && !kill(pid, SIGKILL)) return;
    puts("WebKit process identifier unavailable. Simulating termination.");
    [page webViewWebContentProcessDidTerminate:web];
}

static void checkNavigation(BrowserPage *page) {
    if (page.tab != navTab && navTest != 1 && navTest != 14 && navTest != 18 && navTest != 22) return;
    WKWebView *web = (WKWebView *)page.view;
    ShellView *shell = (ShellView *)web.window.contentView;
    if (![shell isKindOfClass:ShellView.class]) return;
    NSString *(^control)(NSString *) = ^(NSString *action) {
        return [NSString stringWithFormat:@"%@\t%@\t%@", action, shell.wid, shell.selected];
    };
    NSString *path = [web.URL.host isEqual:@"127.0.0.1"] ? web.URL.path : web.URL.absoluteString;
    ErrorPage *error = page.errorPage;
    int step = navTest;
    #define REQUIRE(condition, code) if (!(condition)) { fprintf(stderr, "Navigation step %d failed\n", step); finishSmoke(code); return; }
    switch (navTest) {
    case 1:
        if (![path isEqual:@"/a"]) return;
        REQUIRE(!error, 31);
        navTab = page.tab; navWeb = web; navTest = 2;
        [web evaluateJavaScript:@"document.getElementById('next').click()" completionHandler:nil];
        break;
    case 2:
        REQUIRE([path isEqual:@"/b"] && web == navWeb, 32);
        navTest = 3;
        navigate(shell, [fixtureBase stringByAppendingString:@"/c"]);
        break;
    case 3: // A typed address joins the existing history in the same view.
        REQUIRE(web == navWeb && listIs(web, @"/a,/b", @"/c", @"") &&
                [shell.address.stringValue isEqual:[fixtureBase stringByAppendingString:@"/c"]], 33);
        navTest = 4; command(control(@"back"));
        break;
    case 4:
        REQUIRE(listIs(web, @"/a", @"/b", @"/c"), 34);
        navTest = 5; command(control(@"back"));
        break;
    case 5:
        REQUIRE(listIs(web, @"", @"/a", @"/b,/c"), 35);
        navTest = 6; command(control(@"forward"));
        break;
    case 6:
        REQUIRE(listIs(web, @"/a", @"/b", @"/c"), 36);
        navTest = 7;
        navigate(shell, [fixtureBase stringByAppendingString:@"/old"]);
        break;
    case 7: { // A server redirect is one entry, and the forward list is pruned.
        REQUIRE(web == navWeb && listIs(web, @"/a,/b", @"/new", @""), 37);
        command(@"menus");
        for (NSDictionary *visit in recentPages) REQUIRE(![visit[@"url"] hasSuffix:@"/old"], 38);
        navTest = 8;
        navigate(shell, [deadBase stringByAppendingString:@"/x"]);
        break;
    }
    case 8: { // A refused connection keeps the view and the previous page.
        REQUIRE(web == navWeb && error.beforeCommit && !error.crashed && error.superview == web &&
                [error.code isEqual:@"ERR_CONNECTION_REFUSED"] &&
                [error.failedURL.absoluteString isEqual:[deadBase stringByAppendingString:@"/x"]] &&
                listIs(web, @"/a,/b", @"/new", @"") &&
                [shell.address.stringValue isEqual:[deadBase stringByAppendingString:@"/x"]], 39);
        savePreview(shell, @"address-error.png");
        // Swiping over the error page goes Back like the toolbar button. Vertical
        // scrolling and a Forward swipe with no forward history do nothing.
        REQUIRE(web.allowsBackForwardNavigationGestures && ((NSButton *)[shell viewWithTag:21]).enabled, 102);
        ShellSetSwipeTestingHooks(1, completedSwipe);
        // The overlay keeps unclaimed scrolls too, so WebKit's own gesture
        // never starts underneath it.
        ScrollRecorder *below = [ScrollRecorder new];
        error.nextResponder = below;
        [error scrollWheel:swipeScroll(2, 24)];
        [error scrollWheel:swipeScroll(-14, 1)];
        error.nextResponder = error.superview;
        REQUIRE(!below.scrolls, 106);
        REQUIRE(page.errorPage == error && !swipesTracked, 103);
        [error scrollWheel:swipeScroll(14, 1)];
        ShellSetSwipeTestingHooks(-1, NULL);
        REQUIRE(swipesTracked == 1, 105);
        // The shell queues its commands for the next run-loop turn.
        dispatch_async(dispatch_get_main_queue(), ^{
            REQUIRE(!page.errorPage && !error.superview && listIs(web, @"/a,/b", @"/new", @""), 40);
            dispatch_async(dispatch_get_main_queue(), ^{
                REQUIRE([shell.address.stringValue isEqual:[fixtureBase stringByAppendingString:@"/new"]], 41);
                navTest = 9;
                navigate(shell, [deadBase stringByAppendingString:@"/x"]);
            });
        });
        break;
    }
    case 9: { // Retry after the server comes up commits the failed address.
        REQUIRE(error.beforeCommit, 42);
        int revived = fixtureListen(deadPort);
        REQUIRE(revived >= 0, 43);
        fixtureServe(revived);
        navTest = 10; command(control(@"reload"));
        break;
    }
    case 10:
        REQUIRE(!error && web == navWeb && listIs(web, @"/a,/b,/new", @"/x", @""), 44);
        navTest = 11; killWebProcess(page, web);
        break;
    case 11: // A stopped web process keeps the view and its history.
        REQUIRE(error.crashed && web == navWeb && listIs(web, @"/a,/b,/new", @"/x", @""), 45);
        savePreview(shell, @"address-crash.png");
        navTest = 12; command(control(@"reload"));
        break;
    case 12:
        REQUIRE(!error && listIs(web, @"/a,/b,/new", @"/x", @""), 46);
        navTest = 13;
        navigate(shell, @"https://reader.invalid/read");
        break;
    case 13: { // Unload a passive page that has history, then restore it.
        REQUIRE(web == navWeb && listIs(web, @"/a,/b,/new,/x", @"https://reader.invalid/read", @""), 47);
        if (@available(macOS 12.0, *))
            printf("Session history checkpoint: %lu bytes for %lu entries\n",
                   (unsigned long)[web.interactionState length], (unsigned long)web.backForwardList.backList.count + 1);
        if (!getenv("CHROME_HISTORY_CLEAR_SMOKE")) {
            NSString *select = control(@"select");
            navLoad = page.load; navTest = 20;
            command([@"new\t" stringByAppendingString:shell.wid]);
            REQUIRE(idleKeepsMixedOrigins(page), 48);
            command(@"simulate-idle");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                REQUIRE(!pages[@(navLoad)], 48);
                command(select);
            });
            break;
        }
        unloadedSelection = control(@"select");
        navLoad = page.load; navTest = 19;
        command([@"new\t" stringByAppendingString:shell.wid]);
        REQUIRE(idleKeepsMixedOrigins(page), 48);
        command(@"simulate-idle");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            REQUIRE(!pages[@(navLoad)], 48);
            navTest = 14;
            navigate(shell, [fixtureBase stringByAppendingString:@"/a"]);
        });
        break;
    }
    case 20:
        REQUIRE(page.load != navLoad && web != navWeb && !page.committed && error.beforeCommit &&
                listIs(web, @"/a,/b,/new,/x", @"https://reader.invalid/read", @""), 49);
        navWeb = web; navTest = 21; command(control(@"back"));
        break;
    case 21:
        REQUIRE(!error && web == navWeb && listIs(web, @"/a,/b,/new", @"/x", @"https://reader.invalid/read"), 50);
        puts("Original navigation and unload restoration checks passed");
        // Typed navigation replaced and unloaded pages without leaking observers.
        REQUIRE(checkLoadingObservers(), 64);
        // Restored views, adopted after unload, accept history swipes too.
        REQUIRE(everyWebViewSwipes(), 104);
        puts("Swipe checks passed: WebKit gestures on every page view and Back from the error page");
        // A new tab whose first load fails has nothing to go back to. Step 9
        // revived deadBase, so use another closed port.
        {
            int closed = fixtureListen(0);
            uint16_t port = fixturePort(closed);
            close(closed);
            REQUIRE(closed >= 0 && port, 112);
            closedBase = [NSString stringWithFormat:@"http://127.0.0.1:%u", port];
        }
        navTest = 22;
        command([@"new\t" stringByAppendingString:shell.wid]);
        navigate(shell, [closedBase stringByAppendingString:@"/first"]);
        break;
    case 22: {
        // Late reports from the previous tab's page arrive here too.
        if (page.tab == navTab || !error) return;
        NSButton *back = (NSButton *)[shell viewWithTag:21];
        REQUIRE(error.beforeCommit && !page.committed && !web.canGoBack && !back.enabled, 107);
        navTab = page.tab; navWeb = web;
        // Neither a swipe nor the Back command does anything.
        swipesTracked = 0;
        ShellSetSwipeTestingHooks(1, completedSwipe);
        [error scrollWheel:swipeScroll(14, 1)];
        ShellSetSwipeTestingHooks(-1, NULL);
        REQUIRE(!swipesTracked, 113);
        command(control(@"back"));
        dispatch_async(dispatch_get_main_queue(), ^{
            REQUIRE(page.errorPage == error && error.superview == web && !web.canGoBack && !web.URL &&
                    [shell.address.stringValue isEqual:[closedBase stringByAppendingString:@"/first"]], 108);
            navTest = 23;
            navigate(shell, [fixtureBase stringByAppendingString:@"/a"]);
        });
        break;
    }
    case 23:
        REQUIRE(!error && web == navWeb && listIs(web, @"", @"/a", @""), 109);
        navTest = 24;
        navigate(shell, [closedBase stringByAppendingString:@"/y"]);
        break;
    case 24: { // Only the error page leads back to /a: Back is enabled and a swipe returns.
        NSButton *back = (NSButton *)[shell viewWithTag:21];
        REQUIRE(error.beforeCommit && page.committed && !web.canGoBack && back.enabled, 110);
        swipesTracked = 0;
        ShellSetSwipeTestingHooks(1, completedSwipe);
        [error scrollWheel:swipeScroll(14, 1)];
        ShellSetSwipeTestingHooks(-1, NULL);
        REQUIRE(swipesTracked == 1, 114);
        dispatch_async(dispatch_get_main_queue(), ^{
            REQUIRE(!page.errorPage && listIs(web, @"", @"/a", @""), 111);
            dispatch_async(dispatch_get_main_queue(), ^{
                REQUIRE([shell.address.stringValue isEqual:[fixtureBase stringByAppendingString:@"/a"]], 115);
                puts("Back availability passed: disabled after a failed first load, enabled when only the error page leads back");
                navTest = 25;
                navigate(shell, [fixtureBase stringByAppendingString:@"/b"]);
            });
        });
        break;
    }
    case 25: { // The Back menu names the earlier page and opens it.
        if (![path isEqual:@"/b"]) return;
        NSMenuItem *item = [shell historyMenuForward:NO].itemArray.firstObject;
        REQUIRE(listIs(web, @"/a", @"/b", @"") && [item.title isEqual:@"/a"] && item.image, 116);
        navTest = 26;
        [NSApp sendAction:item.action to:item.target from:item];
        break;
    }
    case 26: { // Deleting the site removes it from the menus and forgets its icon.
        if (![path isEqual:@"/a"]) return;
        NSString *address = web.URL.absoluteString;
        REQUIRE(listIs(web, @"", @"/a", @"/b") && [shell historyMenuForward:YES].numberOfItems == 3, 117);
        REQUIRE(SiteIconForAddress(address) && ShellSiteIcon(address) == SiteIconForAddress(address), 118);
        REQUIRE(LibraryRequest(@{@"op":@"history-delete-site", @"host":@"127.0.0.1"})[@"deleted"], 119);
        REQUIRE(web.canGoForward && [shell historyMenuForward:YES].numberOfItems == 1, 120);
        forgetSite(@"127.0.0.1");
        REQUIRE(!SiteIconForAddress(address) && ShellSiteIcon(address), 121);
        puts("Site icon and Back menu checks passed, also after deleting the site");
        navTest = 0; finishSmoke(0);
        break;
    }
    case 14:
        REQUIRE([path isEqual:@"/a"], 49);
        navTab = page.tab; navWeb = web; navTest = 15;
        navigate(shell, [fixtureBase stringByAppendingString:@"/b"]);
        break;
    case 15:
        REQUIRE(web == navWeb && listIs(web, @"/a", @"/b", @""), 50);
        command(@"smoke-clear-history");
        REQUIRE(page.historyCleared && !canProbe(page, page.generation), 51);
        navTest = 16; command(control(@"back"));
        break;
    case 16:
        REQUIRE(web == navWeb && listIs(web, @"", @"/a", @"/b"), 52);
        navTest = 17; command(control(@"forward"));
        break;
    case 17:
        REQUIRE(web == navWeb && listIs(web, @"/a", @"/b", @""), 53);
        navTest = 18; command(unloadedSelection);
        break;
    case 18:
        REQUIRE(page.load != navLoad && [web.URL.absoluteString isEqual:@"https://reader.invalid/read"] &&
                !web.canGoBack && !web.canGoForward &&
                !web.backForwardList.backList.count && !web.backForwardList.forwardList.count, 54);
        puts("History clear passed: live Back/Forward retained and unloaded tab has no old history");
        navTest = 0; finishSmoke(0);
        break;
    }
    #undef REQUIRE
}
