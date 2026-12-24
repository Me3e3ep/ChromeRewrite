// Links that open new tabs and windows, as Chrome does on macOS. Included once
// by Browser.m right after Transfers.h. Browser.m hooks:
//   decidePolicyForNavigationAction → LinkDecideAction
//   page_open → linkPending (WebKit's configuration for a window.open child), BrowserWebView, LinkAdopt
//   canProbe → LinkRelated
//   finishSmoke → LinkSmokeOnce
// ⌘-click and middle-click open a background tab, ⇧⌘-click and target=_blank a
// foreground tab, ⇧-click a new window. Option-click downloads (Transfers.h).
// Only a window.open child keeps WebKit's configuration and its opener. Every
// other new tab is a fresh page with no opener, like rel=noopener.

static void command(NSString *line);
static void finishSmoke(int code);

static BOOL LinkWebURL(NSURL *url) {
    return [@[@"http", @"https"] containsObject:url.scheme.lowercaseString];
}

// open <opener tab> <hex url> <bg|fg|win>, parsed by shell::parse_command.
static NSString *LinkLine(uint64_t tab, NSString *url, NSString *disposition) {
    NSData *data = LossyUTF8Data(url);
    NSMutableString *line = [NSMutableString stringWithFormat:@"open\t%llu\t", tab];
    const unsigned char *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) [line appendFormat:@"%02x", bytes[i]];
    [line appendFormat:@"\t%@", disposition];
    return line;
}
// Policy callbacks may arrive while AppKit is mid-event. Queue the command.
static void LinkOpen(uint64_t tab, NSURL *url, NSString *disposition) {
    NSString *line = LinkLine(tab, url.absoluteString, disposition);
    dispatch_async(dispatch_get_main_queue(), ^{ command(line); });
}

// A menu entry chosen with ⌘ or ⇧ (History menu) opens like a link from the
// key window's selected tab. Returns NO to let the caller open it as usual.
// Differs from Chrome: Chromium opens bookmarks and History menu entries with
// PAGE_TRANSITION_AUTO_BOOKMARK, which TabStripModel::AddTab places at the end
// of the strip with no opener (chrome/browser/ui/tabs/tab_strip_model.cc
// AddTab and DetermineInsertionIndex; ui/bookmarks/bookmark_utils_desktop.cc;
// ui/cocoa/history_menu_cocoa_controller.mm; Chromium main, checked
// 2026-12-22). Here they follow link opener rules from the selected tab until
// the contract can say "not a link" (proposed Command::OpenUrl).
static BOOL LinkOpenFromMenu(NSString *url) {
    ShellView *shell = (ShellView *)NSApp.keyWindow.contentView;
    NSString *disposition = ShellLinkDisposition(NSApp.currentEvent.modifierFlags, NO);
    if (!disposition || !url.length || ![shell isKindOfClass:ShellView.class] || !shell.selected.length) return NO;
    command(LinkLine(shell.selected.longLongValue, url, disposition));
    return YES;
}

// WKNavigationAction reports the middle button as 4 (1 << 2).
static NSString *LinkDisposition(WKNavigationAction *action) {
    return ShellLinkDisposition(action.modifierFlags, action.buttonNumber == 4);
}

// A link clicked with ⌘, ⇧ or the middle button, or one targeting a new
// window (target=_blank), opens a fresh tab or window instead.
static BOOL LinkDecideAction(BrowserPage *page, WKNavigationAction *action,
                             void (^decide)(WKNavigationActionPolicy)) {
    if (action.navigationType != WKNavigationTypeLinkActivated) return NO;
    NSString *disposition = LinkDisposition(action);
    if (!disposition && !action.targetFrame) disposition = @"fg";
    if (!disposition) return NO;
    decide(WKNavigationActionPolicyCancel);
    if (LinkWebURL(action.request.URL)) LinkOpen(page.tab, action.request.URL, disposition);
    return YES;
}

// ---- Context menu -------------------------------------------------------
// WebKit's "Open Link in New Window" reaches createWebView just like
// window.open. Our items record where the next one should go, then forward
// WebKit's own hidden item so WebKit still supplies the URL.
static __weak WKWebView *linkMenuWeb;
static NSString *linkMenuDisposition;
static uint64_t linkMenuToken;
static id linkMenuMonitor;

// Forget a menu choice WebKit did not act on. Any later click or key press
// starts something new, such as a click-started window.open.
static void linkMenuClear(void) {
    linkMenuWeb = nil;
    linkMenuDisposition = nil;
    if (linkMenuMonitor) [NSEvent removeMonitor:linkMenuMonitor];
    linkMenuMonitor = nil;
}
static NSString *linkMenuInvoke; // smoke only: our item to choose from the next menu

@interface BrowserWebView : WKWebView
- (NSMenuItem *)linkItem:(NSString *)title id:(NSString *)identifier forward:(NSMenuItem *)original
             disposition:(NSString *)disposition;
@end
@implementation BrowserWebView
- (void)linkMenuItem:(NSMenuItem *)item {
    NSArray *info = item.representedObject;
    NSMenuItem *original = info.firstObject;
    linkMenuClear();
    linkMenuWeb = self;
    linkMenuDisposition = info.lastObject;
    uint64_t token = ++linkMenuToken;
    // A request WebKit drops must not redirect a later window.open: clear it
    // on the next user input, or after 2 s at the latest.
    linkMenuMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown |
        NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown | NSEventMaskKeyDown
        handler:^NSEvent *(NSEvent *event) {
            linkMenuClear();
            return event;
        }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (linkMenuToken == token) linkMenuClear();
    });
    [NSApp sendAction:original.action to:original.target from:original];
}
- (NSMenuItem *)linkItem:(NSString *)title id:(NSString *)identifier forward:(NSMenuItem *)original
             disposition:(NSString *)disposition {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:@selector(linkMenuItem:) keyEquivalent:@""];
    item.target = self;
    item.identifier = identifier;
    item.representedObject = @[original, disposition];
    return item;
}
- (void)willOpenMenu:(NSMenu *)menu withEvent:(NSEvent *)event {
    for (NSMenuItem *original in menu.itemArray.copy) {
        NSInteger at = [menu indexOfItem:original];
        if ([original.identifier isEqual:@"WKMenuItemIdentifierOpenLinkInNewWindow"]) {
            original.hidden = YES;
            [menu insertItem:[self linkItem:@"Open Link in New Window" id:@"ChromeRewriteOpenLinkInNewWindow"
                                    forward:original disposition:@"win"] atIndex:at];
            [menu insertItem:[self linkItem:@"Open Link in New Tab" id:@"ChromeRewriteOpenLinkInNewTab"
                                    forward:original disposition:@"bg"] atIndex:at];
        } else if ([original.identifier isEqual:@"WKMenuItemIdentifierOpenImageInNewWindow"]) {
            original.hidden = YES;
            [menu insertItem:[self linkItem:@"Open Image in New Tab" id:@"ChromeRewriteOpenImageInNewTab"
                                    forward:original disposition:@"bg"] atIndex:at];
        }
    }
    PageCommandsExtendMenu(self, menu);
    if (smoke && linkMenuInvoke) {
        NSMenuItem *chosen = nil;
        for (NSMenuItem *item in menu.itemArray) if ([item.identifier isEqual:linkMenuInvoke]) chosen = item;
        linkMenuInvoke = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [menu cancelTrackingWithoutAnimation];
            if (chosen) [NSApp sendAction:chosen.action to:chosen.target from:chosen];
        });
    }
    [super willOpenMenu:menu withEvent:event];
}
@end

// ---- window.open ---------------------------------------------------------
// WebKit requires the returned view to be built from its configuration.
// createWebView sets linkPending and runs the open command synchronously; the
// coordinator creates the tab and page_open builds the view from it.
static WKWebViewConfiguration *linkPending;
static __weak BrowserPage *linkPendingOpener;
static WKWebView *linkAdopted;
// Child → opener for window.open children. Both stay loaded while both live:
// reloading either side would sever window.opener.
static NSMapTable<BrowserPage *, BrowserPage *> *linkOpeners;

// A noopener window.open, a page that cleared window.opener, or one whose
// opener was severed by navigation (COOP) no longer pins either page. An
// unanswered check keeps both loaded.
static void linkRecheck(BrowserPage *child) {
    WKWebView *web = (WKWebView *)child.view;
    if (![web isKindOfClass:WKWebView.class]) return;
    __weak BrowserPage *weak = child;
    [web evaluateJavaScript:@"window.opener === null" inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
          completionHandler:^(id severed, NSError *error) {
        if (weak && [severed isEqual:@YES]) [linkOpeners removeObjectForKey:weak];
    }];
}

static BOOL LinkAdopt(BrowserPage *page, WKWebView *web) {
    if (!linkPending) return NO;
    linkPending = nil;
    linkAdopted = web;
    if (!linkOpeners) linkOpeners = [NSMapTable weakToWeakObjectsMapTable];
    if (linkPendingOpener) [linkOpeners setObject:linkPendingOpener forKey:page];
    // Ask once WebKit holds the view. Idle checks ask again (LinkRelated).
    dispatch_async(dispatch_get_main_queue(), ^{ linkRecheck(page); });
    return YES;
}

// Idle checks call this for each candidate. A related pair is rechecked so a
// severed opener stops pinning its pages by the next check.
static BOOL LinkRelated(BrowserPage *page) {
    if (!page || !linkOpeners) return NO;
    BrowserPage *opener = [linkOpeners objectForKey:page];
    if (opener && pages[@(opener.load)] == opener && pages[@(page.load)] == page) {
        linkRecheck(page);
        return YES;
    }
    for (BrowserPage *child in linkOpeners.keyEnumerator)
        if ([linkOpeners objectForKey:child] == page && pages[@(child.load)] == child) {
            linkRecheck(child);
            return YES;
        }
    return NO;
}

@implementation BrowserPage (Links)
- (WKWebView *)webView:(WKWebView *)web createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
   forNavigationAction:(WKNavigationAction *)action windowFeatures:(WKWindowFeatures *)features {
    NSURL *url = action.request.URL;
    NSString *menu = linkMenuWeb == web ? linkMenuDisposition : nil;
    if (menu) {
        linkMenuClear();
        if (LinkWebURL(url)) LinkOpen(self.tab, url, menu);
        return nil;
    }
    // WebKit calls this only for window.open with a user gesture, because
    // page_open turns off javaScriptCanOpenWindowsAutomatically.
    if (pages[@(self.load)] != self || self.view != web || linkPending) return nil;
    NSString *address = url.absoluteString ?: @"";
    BOOL blank = !address.length || [address isEqual:@"about:blank"];
    if (!blank && !LinkWebURL(url)) return nil;
    NSString *disposition = LinkDisposition(action);
    if (!disposition) disposition = (features.width || features.height) ? @"win" : @"fg";
    linkPending = configuration;
    linkPendingOpener = self;
    linkAdopted = nil;
    command(LinkLine(self.tab, blank ? @"about:blank" : address, disposition));
    WKWebView *child = linkAdopted;
    linkPending = nil;
    linkPendingOpener = nil;
    linkAdopted = nil;
    return child;
}
// Resolve ownership at dispatch time. A move may change the window, while
// a typed navigation can reuse the same view and tab with a new load ID.
- (void)closeLinkedView:(WKWebView *)web forLoad:(uint64_t)load {
    if (pages[@(load)] != self || self.load != load || self.view != web) return;
    NSString *tab = @(self.tab).stringValue;
    for (NSWindow *w in windows.allValues) {
        ShellView *shell = (ShellView *)w.contentView;
        if (![shell isKindOfClass:ShellView.class]) continue;
        for (NSArray *t in shell.tabs) {
            if (![t.firstObject isEqual:tab]) continue;
            command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid, tab]);
            return;
        }
    }
}
- (void)webViewDidClose:(WKWebView *)web {
    uint64_t load = self.load;
    dispatch_async(dispatch_get_main_queue(), ^{ [self closeLinkedView:web forLoad:load]; });
}
@end

// ---- Offline smoke test ----------------------------------------------------
// Real AppKit events on a loopback page in the isolated smoke profile.
static NSMutableArray<NSString *> *linkRequests;
static BOOL linkTest; // checkSmoke ignores visits while this stage runs

static void linkFail(int code, NSString *why) {
    linkTest = NO;
    fprintf(stderr, "Link check %d failed: %s\n", code, LossyUTF8(why));
    finishSmoke(code);
}
static void linkWait(BOOL (^ready)(void), double seconds, int code, NSString *what, dispatch_block_t then) {
    if (ready()) { then(); return; }
    if (seconds <= 0) { linkFail(code, what); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        linkWait(ready, seconds - 0.05, code, what, then);
    });
}
// Paths of the strip's loopback tabs, in order; "*" marks the selected tab.
static NSString *linkStrip(ShellView *shell) {
    NSMutableArray *paths = [NSMutableArray array];
    for (NSArray *t in shell.tabs) {
        NSURL *url = [NSURL URLWithString:t[2]];
        NSString *p = [url.host isEqual:@"127.0.0.1"] ? url.path : @"_";
        [paths addObject:[t[0] isEqual:shell.selected] ? [@"*" stringByAppendingString:p] : p];
    }
    return [paths componentsJoinedByString:@" "];
}
static NSString *linkTab(ShellView *shell, NSString *path) {
    for (NSArray *t in shell.tabs) if ([[NSURL URLWithString:t[2]].path isEqual:path]) return t[0];
    return nil;
}
static BrowserPage *linkPage(NSString *tab) {
    for (BrowserPage *p in pages.allValues) if ([@(p.tab).stringValue isEqual:tab]) return p;
    return nil;
}
// Element centre in window coordinates, from the page's layout.
static void linkPoint(WKWebView *web, NSString *element, void (^then)(NSPoint)) {
    NSString *js = [NSString stringWithFormat:@"(()=>{const b=document.getElementById('%@').getBoundingClientRect();return [b.left+b.width/2,b.top+b.height/2]})()", element];
    [web evaluateJavaScript:js completionHandler:^(NSArray *xy, NSError *error) {
        if (xy.count != 2) { linkFail(70, [@"no element " stringByAppendingString:element]); return; }
        CGFloat y = [xy[1] doubleValue];
        NSPoint local = NSMakePoint([xy[0] doubleValue], web.isFlipped ? y : NSHeight(web.bounds) - y);
        then([web convertPoint:local toView:nil]);
    }];
}
typedef NS_ENUM(NSInteger, LinkButton) { LinkLeft, LinkMiddle, LinkRight };
static void linkClick(WKWebView *web, NSString *element, NSEventModifierFlags flags, LinkButton button, dispatch_block_t then) {
    linkPoint(web, element, ^(NSPoint p) {
        NSWindow *w = web.window;
        NSEventType down = button == LinkLeft ? NSEventTypeLeftMouseDown : button == LinkRight ? NSEventTypeRightMouseDown : NSEventTypeOtherMouseDown;
        NSEventType up = button == LinkLeft ? NSEventTypeLeftMouseUp : button == LinkRight ? NSEventTypeRightMouseUp : NSEventTypeOtherMouseUp;
        NSEvent *events[2];
        NSEventType types[2] = {down, up};
        for (int i = 0; i < 2; i++) {
            NSEvent *e = [NSEvent mouseEventWithType:types[i] location:p modifierFlags:flags
                timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil
                eventNumber:0 clickCount:1 pressure:i ? 0 : 1];
            if (button == LinkMiddle) {
                // NSEvent cannot set buttonNumber. Copy through CGEvent as the centre button.
                CGEventRef c = CGEventCreateCopy(e.CGEvent);
                CGEventSetIntegerValueField(c, kCGMouseEventButtonNumber, kCGMouseButtonCenter);
                e = [NSEvent eventWithCGEvent:c];
                CFRelease(c);
            }
            events[i] = e;
        }
        if (button == LinkRight) [web rightMouseDown:events[0]];
        else if (button == LinkMiddle) { [web otherMouseDown:events[0]]; [web otherMouseUp:events[1]]; }
        else { [web mouseDown:events[0]]; [web mouseUp:events[1]]; }
        then();
    });
}
static NSData *linkFixture(NSString *path) {
    @synchronized (linkRequests) { [linkRequests addObject:path]; }
    if ([path isEqual:@"/dl"]) return transferResponse(@"Content-Type: text/plain\r\n", @"download body");
    if (![path isEqual:@"/"])
        return transferResponse(@"Content-Type: text/html\r\n",
            [NSString stringWithFormat:@"<!doctype html><title>%@</title>%@", path, path]);
    return transferResponse(@"Content-Type: text/html\r\n",
        @"<!doctype html><title>Links</title><body style='margin:0;font:16px sans-serif'>"
         "<a id=a href=/a style='position:absolute;left:10px;top:10px'>a</a>"
         "<a id=b href=/b style='position:absolute;left:60px;top:10px'>b</a>"
         "<a id=c href=/c style='position:absolute;left:110px;top:10px'>c</a>"
         "<a id=d href=/d style='position:absolute;left:160px;top:10px'>d</a>"
         "<a id=e href=/e style='position:absolute;left:210px;top:10px'>e</a>"
         "<a id=w href=/w style='position:absolute;left:260px;top:10px'>w</a>"
         "<a id=blank href=/blank target=_blank style='position:absolute;left:310px;top:10px'>blank</a>"
         "<button id=pop onclick=\"window.child=window.open('/pop')\" style='position:absolute;left:400px;top:10px'>pop</button>"
         "<a id=dl href=/dl download=dl.txt style='position:absolute;left:460px;top:10px'>dl</a>"
         "<button id=np onclick=\"window.np=window.open('/np','_blank','noopener')\" style='position:absolute;left:510px;top:10px'>np</button>"
         "<script>setTimeout(()=>{window.auto=window.open('/auto')},50)</script>");
}

// A key press dispatched through NSApp, so local event monitors see it. F19
// has no binding in the browser or the fixture page.
static void linkAppKey(NSWindow *w) {
    [NSApp sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil
        characters:@"\uF716" charactersIgnoringModifiers:@"\uF716" isARepeat:NO keyCode:80]];
}

static void linkSmokeTail(ShellView *shell, WKWebView *web, NSString *opener) {
    BrowserPage *page = linkPage(opener);
    // ⌘-click on a download link still downloads, in this tab.
    NSString *before = linkStrip(shell);
    linkClick(web, @"dl", NSEventModifierFlagCommand, LinkLeft, ^{
      linkWait(^BOOL { return transferNamed(@"dl.txt").state == DownloadDone; }, 3, 91, @"⌘-click download", ^{
        if (![linkStrip(shell) isEqual:before]) { linkFail(92, @"⌘-click download opened a tab"); return; }
        transferCleanup();
        // A menu choice WebKit never acts on must not turn the next
        // click-started window.open into a menu open without an opener.
        NSObject *dud = [NSObject new];
        NSMenuItem *dropped = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(self) keyEquivalent:@""];
        dropped.target = dud;
        NSMenuItem *ours = [(BrowserWebView *)web linkItem:@"" id:@"" forward:dropped disposition:@"bg"];
        [NSApp sendAction:ours.action to:ours.target from:ours];
        if (linkMenuWeb != web) { linkFail(93, @"menu choice not recorded"); return; }
        // The smoke window never becomes key, so AppKit would not pass a
        // click on to the page. Any user input clears the choice; then click.
        linkAppKey(web.window);
        if (linkMenuWeb) { linkFail(98, @"user input did not clear the menu choice"); return; }
        linkClick(web, @"pop", 0, LinkLeft, ^{
          linkWait(^BOOL { return [linkStrip(shell) containsString:@" / */pop "]; }, 3, 94, @"window.open after a dropped menu choice", ^{
            BrowserPage *child = linkPage(linkTab(shell, @"/pop"));
            if (linkMenuWeb || [linkOpeners objectForKey:child] != page) { linkFail(95, @"popup lost its opener after a menu choice"); return; }
            if (!((WKWebView *)child.view).allowsBackForwardNavigationGestures || !((WKWebView *)child.view).allowsMagnification) { linkFail(101, @"window.open child without history swipes or pinch"); return; }
            if (!FullscreenEverywhere()) { linkFail(102, @"window.open child without page full screen"); return; }
            command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid, linkTab(shell, @"/pop")]);
            command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, opener]);
            // A noopener window.open opens a tab that pins neither page.
            linkClick(web, @"np", 0, LinkLeft, ^{
              linkWait(^BOOL { return linkTab(shell, @"/np") != nil; }, 3, 96, @"noopener window.open", ^{
                BrowserPage *np = linkPage(linkTab(shell, @"/np"));
                linkWait(^BOOL { return !LinkRelated(np) && !LinkRelated(page); }, 3, 97, @"noopener popup still pinned", ^{
                  // window.open from a timer never opened a tab or reached the server.
                  BOOL automatic;
                  @synchronized (linkRequests) { automatic = [linkRequests containsObject:@"/auto"]; }
                  if (automatic || linkTab(shell, @"/auto")) { linkFail(90, @"popup without a gesture opened"); return; }
                  for (NSString *path in @[@"/np", @"/e", @"/blank", @"/a", @"/b", @"/c", @"/"])
                    command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid, linkTab(shell, path)]);
                  linkTest = NO;
                  puts("Link checks passed: ⌘, ⇧⌘, ⇧ and middle clicks, opener order, target=_blank, gesture, noopener and blocked window.open, window.close, both context menu items, a dropped menu choice and ⌘-click downloads");
                  finishSmoke(0);
                });
              });
            });
          });
        });
      });
    });
}

static void LinksSmoke(ShellView *shell) {
    linkTest = YES;
    linkRequests = [NSMutableArray array];
    int port = transferServe(^NSData *(NSString *path, int fd) { return linkFixture(path); });
    if (!port) { linkFail(71, @"no loopback server"); return; }
    command([@"new\t" stringByAppendingString:shell.wid]);
    NSString *opener = shell.selected;
    navigate(shell, [NSString stringWithFormat:@"http://127.0.0.1:%d/", port]);
    BrowserPage *page = linkPage(opener);
    WKWebView *web = (WKWebView *)page.view;
    if (![web isKindOfClass:BrowserWebView.class]) { linkFail(72, @"page is not a BrowserWebView"); return; }
    NSUInteger windowCount = windows.count;
    __block NSString *expect = nil;
    BOOL (^strip)(void) = ^BOOL { return [linkStrip(shell) hasSuffix:expect]; };
    void (^select)(NSString *) = ^(NSString *tab) {
        command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, tab]);
    };
    linkWait(^BOOL { return !web.loading && [web.title isEqual:@"Links"]; }, 5, 73, @"fixture load", ^{
      // ⌘-click twice: background tabs in opener order.
      linkClick(web, @"a", NSEventModifierFlagCommand, LinkLeft, ^{
        expect = @"*/ /a";
        linkWait(strip, 3, 74, @"⌘-click", ^{
          linkClick(web, @"b", NSEventModifierFlagCommand, LinkLeft, ^{
            expect = @"*/ /a /b";
            linkWait(strip, 3, 75, @"second ⌘-click", ^{
              // Middle click: background, after the earlier links.
              linkClick(web, @"c", 0, LinkMiddle, ^{
                expect = @"*/ /a /b /c";
                linkWait(strip, 3, 76, @"middle click", ^{
                  // ⇧⌘-click: foreground next to the opener; closing it
                  // returns to the next tab from the same opener.
                  linkClick(web, @"d", NSEventModifierFlagCommand | NSEventModifierFlagShift, LinkLeft, ^{
                    expect = @"/ */d /a /b /c";
                    linkWait(strip, 3, 77, @"⇧⌘-click", ^{
                      command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid, linkTab(shell, @"/d")]);
                      expect = @"/ */a /b /c";
                      linkWait(strip, 1, 78, @"close returns to sibling", ^{
                        select(opener);
                        // ⇧-click: a new window.
                        linkClick(web, @"w", NSEventModifierFlagShift, LinkLeft, ^{
                          linkWait(^BOOL { return windows.count == windowCount + 1; }, 3, 79, @"⇧-click window", ^{
                            NSWindow *extra = nil;
                            for (NSWindow *w in windows.allValues)
                              if (w != shell.window && [linkStrip((ShellView *)w.contentView) isEqual:@"*/w"]) extra = w;
                            if (!extra) { linkFail(80, @"new window does not show /w"); return; }
                            [extra close];
                            // target=_blank: foreground tab, no opener.
                            linkClick(web, @"blank", 0, LinkLeft, ^{
                              expect = @"/ */blank /a /b /c";
                              linkWait(strip, 3, 81, @"target=_blank", ^{
                                select(opener);
                                // window.open from a click: foreground tab built from
                                // WebKit's configuration, with window.opener.
                                linkClick(web, @"pop", 0, LinkLeft, ^{
                                  expect = @"/ */pop /blank /a /b /c";
                                  linkWait(strip, 3, 82, @"gesture window.open", ^{
                                    BrowserPage *child = linkPage(linkTab(shell, @"/pop"));
                                    WKWebView *popup = (WKWebView *)child.view;
                                    linkWait(^BOOL { return [popup.title isEqual:@"/pop"]; }, 3, 83, @"popup load", ^{
                                      [popup evaluateJavaScript:@"String(!!window.opener)" completionHandler:^(id hasOpener, NSError *error) {
                                        if (![hasOpener isEqual:@"true"] || !LinkRelated(child) || !LinkRelated(page)) {
                                          linkFail(84, @"popup lost its opener or is unloadable"); return;
                                        }
                                        // A queued close for a previous load must leave this tab intact.
                                        [child closeLinkedView:popup forLoad:child.load - 1];
                                        if (pages[@(child.load)] != child) {
                                            linkFail(84, @"stale popup close affected current load"); return;
                                        }
                                        [popup evaluateJavaScript:@"window.close()" completionHandler:nil];
                                        expect = @"/blank /a /b /c";
                                        linkWait(^BOOL { return strip() && !linkTab(shell, @"/pop"); }, 3, 85, @"window.close", ^{
                                          if (LinkRelated(page)) { linkFail(86, @"opener still pinned after close"); return; }
                                          select(opener);
                                          // Context menu: Open Link in New Tab, then New Window.
                                          linkMenuInvoke = @"ChromeRewriteOpenLinkInNewTab";
                                          linkClick(web, @"e", 0, LinkRight, ^{
                                            // Returning to the opener keeps its links (Chromium), so
                                            // the menu's background tab follows the opener's other tabs.
                                            expect = @"*/ /blank /a /b /c /e";
                                            linkWait(strip, 3, 87, @"Open Link in New Tab", ^{
                                              linkMenuInvoke = @"ChromeRewriteOpenLinkInNewWindow";
                                              linkClick(web, @"e", 0, LinkRight, ^{
                                                linkWait(^BOOL { return windows.count == windowCount + 1; }, 3, 88, @"Open Link in New Window", ^{
                                                  NSWindow *menuWindow = nil;
                                                  for (NSWindow *w in windows.allValues)
                                                    if (w != shell.window && [linkStrip((ShellView *)w.contentView) isEqual:@"*/e"]) menuWindow = w;
                                                  if (!menuWindow) { linkFail(89, @"menu window does not show /e"); return; }
                                                  [menuWindow close];
                                                  linkSmokeTail(shell, web, opener);
                                                });
                                              });
                                            });
                                          });
                                        });
                                      }];
                                    });
                                  });
                                });
                              });
                            });
                          });
                        });
                      });
                    });
                  });
                });
              });
            });
          });
        });
      });
    });
}

static BOOL LinkSmokeOnce(void) {
    static BOOL started;
    if (started) return NO;
    started = YES;
    // Run in a fresh window. Earlier stages leave several windows whose
    // dictionary order and selected tabs vary, and a new tab opens next to
    // the selected one, which would break the expected strip suffixes.
    NSSet *before = [NSSet setWithArray:windows.allKeys];
    command(@"window");
    ShellView *shell = nil;
    for (NSString *wid in windows)
        if (![before containsObject:wid] && [windows[wid].contentView isKindOfClass:ShellView.class])
            shell = (ShellView *)windows[wid].contentView;
    if (!shell) { linkFail(99, @"no fresh window"); return YES; }
    LinksSmoke(shell);
    return YES;
}
