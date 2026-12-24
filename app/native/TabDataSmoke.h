// Smoke checks for putting a released tab's sessionStorage back. Tabs here
// are opened straight through page_open with tab and load IDs the
// coordinator does not know, against a loopback server, so restored history
// really loads and every failure path can be forced. Synthetic data only.
#import <objc/message.h>

static int tdPort, tdOther;
// Once set, /td/redirect sends the browser to another origin.
static BOOL tdRedirect;
// Each page's single-entry state, as a release would save it with the data.
static NSMutableDictionary<NSString *, NSData *> *tdSingle;
static uint64_t tdNext = 800000;
typedef void (^TabDataStep)(dispatch_block_t next);

static NSData *tdPage(NSString *path);
// The same pages on ::1: another site than 127.0.0.1.
static int tdServe6(void) {
    int s = socket(AF_INET6, SOCK_STREAM, 0);
    struct sockaddr_in6 a = {0};
    a.sin6_family = AF_INET6;
    a.sin6_addr = in6addr_loopback;
    socklen_t length = sizeof a;
    if (s < 0 || bind(s, (struct sockaddr *)&a, sizeof a) || listen(s, 16) ||
        getsockname(s, (struct sockaddr *)&a, &length)) return 0;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        for (;;) {
            int c = accept(s, NULL, NULL);
            if (c < 0) return;
            int one = 1;
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
            dispatch_async(dispatch_get_global_queue(0, 0), ^{
                char buf[4096], method[16], path[1024];
                ssize_t n = read(c, buf, sizeof buf - 1);
                if (n > 0) {
                    buf[n] = 0;
                    if (sscanf(buf, "%15s %1023s", method, path) == 2) {
                        NSData *d = tdPage(@(path));
                        if (d) write(c, d.bytes, d.length);
                    }
                }
                close(c);
            });
        }
    });
    return ntohs(a.sin6_port);
}
static NSString *tdURL(NSString *path) { return [NSString stringWithFormat:@"http://127.0.0.1:%d%@", tdPort, path]; }
static NSString *tdOrigin(void) { return [NSString stringWithFormat:@"http://127.0.0.1:%d", tdPort]; }
// Strings that are easy to get wrong: quotes, line separators, a lone
// surrogate and a key that names a prototype.
static NSArray<NSString *> *tdEntries(void) {
    unichar lone[] = {0xD800, 'x'};
    return @[@"__proto__", @"proto", @"lines", @"a\u2028b\u2029c\nd",
             @"lone", [NSString stringWithCharacters:lone length:2], @"quote", @"it's \"q\""];
}
static NSData *tdPage(NSString *path) {
    if ([path hasPrefix:@"/td/redirect"] && tdRedirect) {
        NSString *head = [NSString stringWithFormat:@"HTTP/1.0 302 Found\r\nLocation: http://[::1]:%d/td/page\r\nContent-Length: 0\r\n\r\n", tdOther];
        return [head dataUsingEncoding:NSUTF8StringEncoding];
    }
    NSString *body;
    if ([path hasPrefix:@"/td/page"])
        // The first script notes what storage held before it ran.
        body = @"<!doctype html><title>Restored</title><script>const all = [];"
                "for (let i = 0; i < sessionStorage.length; i++) { const k = sessionStorage.key(i); all.push([k, sessionStorage.getItem(k)]); }"
                "window.first = all; if (!all.length) sessionStorage.setItem('fresh', '1');</script><p>Restored</p>";
    else if ([path hasPrefix:@"/td/state"])
        // The first script notes the state object its entry came back with.
        body = @"<!doctype html><title>State</title><script>window.firstState = JSON.stringify(history.state)</script><p>State</p>";
    else if ([path hasPrefix:@"/td/bu-"]) {
        // beforeunload handlers that note any call, and leave a mark in
        // sessionStorage when a real navigation runs them.
        NSString *kind = [path substringFromIndex:@"/td/bu-".length];
        NSString *note = [NSString stringWithFormat:@"window.buCalls = (window.buCalls | 0) + 1; sessionStorage.setItem('bu', '%@')", kind];
        NSDictionary *handlers = @{
            @"trusted": @"<script>addEventListener('beforeunload', e => { window.buCalls = (window.buCalls | 0) + 1; if (e.isTrusted) sessionStorage.setItem('bu', 'trusted') })</script>",
            @"once": [NSString stringWithFormat:@"<script>addEventListener('beforeunload', () => { %@ }, {once: true})</script>", note],
            @"inline": [NSString stringWithFormat:@"<body onbeforeunload=\"%@\">", note],
            @"mutate": [NSString stringWithFormat:@"<script>addEventListener('beforeunload', () => { %@; document.querySelector('p').remove() })</script>", note],
        };
        body = [NSString stringWithFormat:@"<!doctype html><title>Handler</title><p>Handler</p>%@", handlers[kind] ?: @""];
    } else if ([path hasPrefix:@"/td/guard"])
        body = [NSString stringWithFormat:@"<!doctype html><title>Guard</title><meta name=\"chromerewrite-seed\" content=\"N\"><script>%@</script>",
                [path hasSuffix:@"full"] ? @"sessionStorage.setItem('x', '1')" : [path hasSuffix:@"own"] ? @"sessionStorage.setItem('k1', 'part')" : @""];
    else
        body = [NSString stringWithFormat:@"<!doctype html><title>%@</title><p>%@</p>", path.lastPathComponent, path.lastPathComponent];
    return transferResponse(@"Content-Type: text/html\r\nCache-Control: no-store\r\n", body);
}

static BrowserPage *tdOpen(uint64_t tab, NSString *path, NSArray *entries, NSData *history) {
    uint64_t load = ++tdNext;
    NSString *url = tdURL(path);
    if (entries) {
        TabData *data = TabDataFrom(url, tdOrigin(), entries);
        if (!history) data.history = tdSingle[path];
        TabDataHold(tab, data);
    }
    if (history) web_stage_history(tab, url.UTF8String, history.bytes, history.length);
    page_open(tab, load, url.UTF8String);
    return pages[@(load)];
}
static BOOL tdLoaded(BrowserPage *page) {
    WKWebView *web = (WKWebView *)page.view;
    return page && !page.tabDataSeeder && page.finished && [web isKindOfClass:WKWebView.class] && !web.loading;
}
// Each handler page reports its handler to the probe, which runs none of
// them: they stay registered and unused, so the test's own event reaches each
// once, and the one-shot one only once. (WebKit dispatches no beforeunload on
// navigation here, as the app shows no leave-page panel.)
static void tdHandlers(NSArray<NSString *> *kinds, dispatch_block_t next) {
    if (!kinds.count) { next(); return; }
    NSString *kind = kinds.firstObject;
    NSArray *rest = [kinds subarrayWithRange:NSMakeRange(1, kinds.count - 1)];
    BrowserPage *p = tdOpen(++tdNext, [@"/td/bu-" stringByAppendingString:kind], nil, nil);
    WKWebView *w = (WKWebView *)p.view;
    unloadWait(^BOOL { return tdLoaded(p); }, 5, 221, @"handler page", ^{
        UnloadProbe(p, w, ^BOOL { return YES; }, ^(uint32_t bits, double x, double y, NSArray *e, NSString *o) {
            if (!(bits & UnloadBeforeUnload)) { unloadFail(221, [kind stringByAppendingString:@" handler not reported"]); return; }
            [w evaluateJavaScript:@"[window.buCalls === undefined, sessionStorage.getItem('bu')]" completionHandler:^(id v, NSError *err) {
                if (![v isEqual:@[@YES, NSNull.null]]) { unloadFail(221, [NSString stringWithFormat:@"%@ handler ran during the probe: %@", kind, v]); return; }
                [w evaluateJavaScript:@"for (let n = 0; n < 2; n++) dispatchEvent(new Event('beforeunload', {cancelable: true})); window.buCalls"
                    completionHandler:^(id calls, NSError *err2) {
                        NSNumber *want = [kind isEqual:@"once"] ? @1 : @2;
                        if (![calls isEqual:want]) { unloadFail(221, [NSString stringWithFormat:@"%@ handler not intact after the probe: %@", kind, calls]); return; }
                        page_close(p.load);
                        tdHandlers(rest, next);
                    }];
            }];
        });
    });
}
static NSString *tdList(NSArray<WKBackForwardListItem *> *items) {
    NSMutableArray *paths = [NSMutableArray array];
    for (WKBackForwardListItem *item in items) [paths addObject:item.URL.path ?: @""];
    return [paths componentsJoinedByString:@" "];
}
// Whether the page's first script saw exactly these entries.
static void tdSaw(BrowserPage *page, NSArray *want, int code, dispatch_block_t then) {
    [(WKWebView *)page.view callAsyncJavaScript:
        @"const got = (window.first || []).map(([k, v]) => JSON.stringify([k, v])).sort();"
         "const w = []; for (let i = 0; i + 1 < want.length; i += 2) w.push(JSON.stringify([want[i], want[i + 1]]));"
         "return JSON.stringify(got) === JSON.stringify(w.sort())"
        arguments:@{@"want": want} inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id v, NSError *e) {
            if (![v isEqual:@YES]) { unloadFail(code, [NSString stringWithFormat:@"first script did not see the tab data (%@)", e ?: v]); return; }
            then();
        }];
}
static BOOL tdZeroed(NSArray<NSData *> *buffers) {
    for (NSData *b in buffers) for (NSUInteger i = 0; i < b.length; i++) if (((const uint8_t *)b.bytes)[i]) return NO;
    return YES;
}
static BOOL tdLog(NSArray *want) { return [smokeSeedLog isEqualToArray:want]; }
static void tdRun(NSArray<TabDataStep> *steps, NSUInteger i, dispatch_block_t done) {
    if (i >= steps.count) { done(); return; }
    [smokeSeedLog removeAllObjects];
    smokeSeedFault = nil;
    steps[i](^{ dispatch_async(dispatch_get_main_queue(), ^{ tdRun(steps, i + 1, done); }); });
}
// Run the seed script by itself in a loaded page.
static void tdScript(BrowserPage *page, NSString *origin, NSArray *items, BOOL again, NSString *want, int code, dispatch_block_t then) {
    [(WKWebView *)page.view callAsyncJavaScript:TabDataSeedScript
        arguments:@{@"nonce": @"N", @"origin": origin, @"items": items, @"again": @(again)} inFrame:nil inContentWorld:UnloadWorld()
        completionHandler:^(id v, NSError *e) {
            if (![v isEqual:want]) { unloadFail(code, [NSString stringWithFormat:@"seed script answered %@, expected %@", v ?: e, want]); return; }
            then();
        }];
}
static void tdStorage(BrowserPage *page, NSString *want, int code, dispatch_block_t then) {
    [(WKWebView *)page.view evaluateJavaScript:
        @"JSON.stringify(Object.keys(sessionStorage).sort().map(k => [k, sessionStorage.getItem(k).length]))"
        completionHandler:^(id v, NSError *e) {
            if (![v isEqual:want]) { unloadFail(code, [NSString stringWithFormat:@"storage %@, expected %@", v, want]); return; }
            then();
        }];
}

static NSString *tdURL6(NSString *path) { return [NSString stringWithFormat:@"http://[::1]:%d%@", tdOther, path]; }
// One kind of deletion, as the browser does it.
static void tdDelete(NSString *kind) {
    if ([kind isEqual:@"site"])
        [NSNotificationCenter.defaultCenter postNotificationName:SiteInfoDataRemoved object:nil userInfo:@{@"names": @[@"127.0.0.1"]}];
    else if ([kind isEqual:@"cache"])
        ClearSiteData(WKWebsiteDataStore.nonPersistentDataStore, [NSSet setWithObject:WKWebsiteDataTypeDiskCache], NSDate.distantPast, ^{});
    else if ([kind isEqual:@"all"])
        ClearSiteData(WKWebsiteDataStore.nonPersistentDataStore, siteDataTypes(YES, YES), NSDate.distantPast, ^{});
    else {
        // History only. Other tabs' flags are put back for the rest of the run.
        NSMutableDictionary *flags = [NSMutableDictionary dictionary];
        for (BrowserPage *p in pages.allValues) flags[@(p.load)] = @[@(p.historyCleared), @(p.approved)];
        web_invalidate_history();
        for (BrowserPage *p in pages.allValues) { p.historyCleared = [flags[@(p.load)][0] boolValue]; p.approved = [flags[@(p.load)][1] boolValue]; }
    }
}
// Two released sites, one deletion, then both reopened: each sees its own
// data only if the deletion left it.
static void tdTwoSites(NSArray<NSString *> *kinds, NSArray *entries, dispatch_block_t next) {
    if (!kinds.count) { next(); return; }
    NSString *kind = kinds.firstObject;
    NSArray *rest = [kinds subarrayWithRange:NSMakeRange(1, kinds.count - 1)];
    uint64_t a = ++tdNext, b = ++tdNext, la = ++tdNext, lb = ++tdNext;
    TabDataHold(a, TabDataFrom(tdURL(@"/td/page"), tdOrigin(), entries));
    tabData[@(a)].history = tdSingle[@"/td/page"];
    TabDataHold(b, TabDataFrom(tdURL6(@"/td/page"), [NSString stringWithFormat:@"http://[::1]:%d", tdOther], @[@"other", @"site"]));
    tdDelete(kind);
    if ([kind isEqual:@"history"] && tabData[@(a)].history) { unloadFail(222, @"history clear kept the entry saved with tab data"); return; }
    BOOL keepA = [kind isEqual:@"cache"] || [kind isEqual:@"history"], keepB = ![kind isEqual:@"all"];
    if (!!tabData[@(a)] != keepA || !!tabData[@(b)] != keepB) { unloadFail(222, [kind stringByAppendingString:@" deletion held the wrong tab data"]); return; }
    page_open(a, la, tdURL(@"/td/page").UTF8String);
    page_open(b, lb, tdURL6(@"/td/page").UTF8String);
    BrowserPage *pa = pages[@(la)], *pb = pages[@(lb)];
    unloadWait(^BOOL { return tdLoaded(pa) && tdLoaded(pb); }, 8, 222, [kind stringByAppendingString:@": reopened sites did not load"], ^{
        tdSaw(pa, keepA ? entries : @[], 222, ^{
            tdSaw(pb, keepB ? @[@"other", @"site"] : @[], 222, ^{
                if (tabData[@(a)] || tabData[@(b)]) { unloadFail(222, [kind stringByAppendingString:@": tab data held after reopening"]); return; }
                page_close(la);
                page_close(lb);
                tdTwoSites(rest, entries, next);
            });
        });
    });
}
// A deletion while the restore's script is running: deleted values never
// reach the page, and a deletion that does not cover them changes nothing.
static void tdDeleteDuring(NSArray<NSString *> *kinds, NSArray *entries, dispatch_block_t next) {
    if (!kinds.count) { smokeSeedFault = nil; next(); return; }
    NSString *kind = kinds.firstObject;
    NSArray *rest = [kinds subarrayWithRange:NSMakeRange(1, kinds.count - 1)];
    BOOL deleted = [kind isEqual:@"site"] || [kind isEqual:@"all"];
    [smokeSeedLog removeAllObjects];
    smokeSeedFault = ^NSString *(WKWebView *web, NSUInteger attempt) { return attempt == 1 ? @"quick" : nil; };
    uint64_t tab = ++tdNext;
    BrowserPage *p = tdOpen(tab, @"/td/page", entries, nil);
    unloadWait(^BOOL { return [[p.tabDataSeeder valueForKey:@"writing"] boolValue]; }, 5, 223, @"restore script not running", ^{
        tdDelete(kind);
        unloadWait(^BOOL { return tdLoaded(p); }, 8, 223, [kind stringByAppendingString:@": page did not load after a deletion during its restore"], ^{
            NSArray *log = deleted ? @[@"dropped"] : @[@"ok"];
            if (!tdLog(log) || tabData[@(tab)]) { unloadFail(223, [NSString stringWithFormat:@"%@ during a restore: %@", kind, smokeSeedLog]); return; }
            tdSaw(p, deleted ? @[] : entries, 223, ^{
                page_close(p.load);
                tdDeleteDuring(rest, entries, next);
            });
        });
    });
}
// The restore's answer and its timeout arrive after the user navigated
// away or closed the tab, in either order: the new page stays as it is.
// "quick" answers before the timeout, "busy" after it, "stall" never. The
// cases run side by side, each with its own fault.
static void tdLate(NSArray<NSString *> *cases, dispatch_block_t next) {
    [smokeSeedLog removeAllObjects];
    NSMapTable<WKWebView *, NSString *> *faults = [NSMapTable weakToStrongObjectsMapTable];
    smokeSeedFault = ^NSString *(WKWebView *web, NSUInteger attempt) { return [faults objectForKey:web]; };
    __block NSUInteger left = cases.count;
    void (^finished)(void) = ^{
        if (--left) return;
        if (smokeSeedLog.count) { unloadFail(225, [NSString stringWithFormat:@"late restore events acted: %@", smokeSeedLog]); return; }
        smokeSeedFault = nil;
        next();
    };
    for (NSString *name in cases) {
        NSArray *parts = [name componentsSeparatedByString:@"-"];
        NSString *fault = parts[0];
        BOOL closing = [parts[1] isEqual:@"close"];
        uint64_t tab = ++tdNext, load = ++tdNext;
        TabDataHold(tab, TabDataFrom(tdURL(@"/td/page"), tdOrigin(), @[@"k", @"v"]));
        // The fault is looked up only once the seed document has loaded.
        page_open(tab, load, tdURL(@"/td/page").UTF8String);
        BrowserPage *p = pages[@(load)];
        WKWebView *w = (WKWebView *)p.view;
        [faults setObject:fault forKey:w];
        BOOL (^started)(void) = ^BOOL {
            return [fault isEqual:@"stall"] ? w.URL && !w.loading : [[p.tabDataSeeder valueForKey:@"writing"] boolValue];
        };
        unloadWait(started, 5, 225, [name stringByAppendingString:@": restore did not start"], ^{
            uint64_t to = ++tdNext;
            if (closing) {
                page_close(p.load);
                // Past the busy answer (1.2 s) and the timeout (1 s).
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                    if (p.tabDataSeeder) { unloadFail(225, [name stringByAppendingString:@": closed tab still restoring"]); return; }
                    web_forget_tab_data(tab);
                    finished();
                });
                return;
            }
            page_navigate(tab, p.load, to, tdURL(@"/td/c").UTF8String);
            unloadWait(^BOOL { return tdLoaded(p) && [w.URL.path isEqual:@"/td/c"]; }, 5, 225, [name stringByAppendingString:@": did not navigate"], ^{
                [w evaluateJavaScript:@"window.mark = 1; 0" completionHandler:^(id v, NSError *e) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                        [w evaluateJavaScript:@"window.mark === 1 && location.pathname" completionHandler:^(id same, NSError *e2) {
                            if (![same isEqual:@"/td/c"] || tabData[@(tab)] || w.loading) {
                                unloadFail(225, [NSString stringWithFormat:@"%@: late restore events changed the new page: %@", name, same]); return;
                            }
                            page_close(to);
                            finished();
                        }];
                    });
                }];
            });
        });
    }
}
// A single entry's state object comes back with WebKit's saved history; a
// page without one saves none; clearing history drops it.
static void tdState(dispatch_block_t next) {
    BrowserPage *p = tdOpen(++tdNext, @"/td/state", nil, nil), *q = tdOpen(++tdNext, @"/td/state-none", nil, nil);
    WKWebView *w = (WKWebView *)p.view;
    unloadWait(^BOOL { return tdLoaded(p) && tdLoaded(q); }, 5, 224, @"state pages", ^{
        [w evaluateJavaScript:@"history.replaceState({deep: {list: [1, 'two']}, text: 'x'}, ''); JSON.stringify(history.state)" completionHandler:^(id want, NSError *e) {
            UnloadProbe(p, w, ^BOOL { return YES; }, ^(uint32_t bits, double x, double y, NSArray *en, NSString *o) {
                UnloadProbe(q, (WKWebView *)q.view, ^BOOL { return YES; }, ^(uint32_t bits2, double x2, double y2, NSArray *en2, NSString *o2) {
                    uint32_t signals = 0, none = 0;
                    NSData *saved = webReleaseHistory(p, w, &signals);
                    NSData *empty = webReleaseHistory(q, (WKWebView *)q.view, &none);
                    if (!UnloadStateFor(p).stateful || !saved.length || signals) { unloadFail(224, @"single entry with a state object saved no history"); return; }
                    if (UnloadStateFor(q).stateful || empty.length || none) { unloadFail(224, @"single entry without state saved history"); return; }
                    page_close(p.load);
                    page_close(q.load);
                    BrowserPage *r = tdOpen(++tdNext, @"/td/state", nil, saved);
                    unloadWait(^BOOL { return tdLoaded(r); }, 5, 224, @"state page reopened", ^{
                        [(WKWebView *)r.view evaluateJavaScript:@"[window.firstState, location.pathname]" completionHandler:^(id got, NSError *e2) {
                            if (![got isEqual:@[want, @"/td/state"]]) { unloadFail(224, [NSString stringWithFormat:@"state after reopening: %@, expected %@", got, want]); return; }
                            page_close(r.load);
                            // Clearing history between release and reopening: the entry never returns.
                            uint64_t tab = ++tdNext;
                            web_stage_history(tab, tdURL(@"/td/state").UTF8String, saved.bytes, saved.length);
                            tdDelete(@"history");
                            uint64_t load = ++tdNext;
                            page_open(tab, load, tdURL(@"/td/state").UTF8String);
                            BrowserPage *c = pages[@(load)];
                            unloadWait(^BOOL { return tdLoaded(c); }, 5, 224, @"state page after clearing history", ^{
                                [(WKWebView *)c.view evaluateJavaScript:@"window.firstState" completionHandler:^(id cleared, NSError *e3) {
                                    if (![cleared isEqual:@"null"]) { unloadFail(224, [NSString stringWithFormat:@"state returned after clearing history: %@", cleared]); return; }
                                    page_close(load);
                                    next();
                                }];
                            });
                        }];
                    });
                });
            });
        }];
    });
}
static void TabDataSmoke(ShellView *shell, dispatch_block_t done) {
    tdPort = transferServe(^NSData *(NSString *path, int fd) { return tdPage(path); });
    // [::1] is another site, for the redirect.
    tdOther = tdServe6();
    if (!tdPort || !tdOther) { unloadFail(200, @"loopback server"); return; }
    if (!smokeSeedLog) smokeSeedLog = [NSMutableArray array];
    NSArray *entries = tdEntries();
    __block NSData *history, *middle, *redirectList;
    __block NSString *noDataList;
    tdSingle = [NSMutableDictionary dictionary];
    NSArray<TabDataStep> *steps = @[
        ^(dispatch_block_t next) {
            NSArray *paths = @[@"/td/page", @"/td/redirect"];
            NSMutableArray<BrowserPage *> *open = [NSMutableArray array];
            for (NSString *path in paths) [open addObject:tdOpen(++tdNext, path, nil, nil)];
            unloadWait(^BOOL { for (BrowserPage *p in open) if (!tdLoaded(p)) return NO; return YES; }, 5, 200, @"single pages", ^{
                for (NSUInteger i = 0; i < paths.count; i++) {
                    id state = ((WKWebView *)open[i].view).interactionState;
                    if (![state isKindOfClass:NSData.class]) { unloadFail(200, @"no single-entry state"); return; }
                    tdSingle[paths[i]] = state;
                    page_close(open[i].load);
                }
                tdRedirect = YES;
                next();
            });
        },
        // A saved list a → redirect, captured before the redirect is turned on.
        ^(dispatch_block_t next) {
            tdRedirect = NO;
            BrowserPage *h = tdOpen(++tdNext, @"/td/a", nil, nil);
            unloadWait(^BOOL { return tdLoaded(h); }, 5, 200, @"list page a", ^{
                uint64_t l2 = ++tdNext;
                page_navigate(h.tab, h.load, l2, tdURL(@"/td/redirect").UTF8String);
                unloadWait(^BOOL { return tdLoaded(h) && [((WKWebView *)h.view).URL.path isEqual:@"/td/redirect"]; }, 5, 200, @"list page redirect", ^{
                    redirectList = sessionHistory((WKWebView *)h.view);
                    page_close(l2);
                    tdRedirect = YES;
                    if (redirectList.length < 10) { unloadFail(200, @"no saved list"); return; }
                    next();
                });
            });
        },
        // A saved Back list a → b → page, and one whose current entry is b.
        ^(dispatch_block_t next) {
            BrowserPage *h = tdOpen(++tdNext, @"/td/a", nil, nil);
            unloadWait(^BOOL { return tdLoaded(h); }, 5, 200, @"history page a", ^{
                uint64_t l1 = h.load, l2 = ++tdNext, l3 = ++tdNext;
                page_navigate(h.tab, l1, l2, tdURL(@"/td/b").UTF8String);
                unloadWait(^BOOL { return tdLoaded(h) && [((WKWebView *)h.view).URL.path isEqual:@"/td/b"]; }, 5, 200, @"history page b", ^{
                    page_navigate(h.tab, l2, l3, tdURL(@"/td/page").UTF8String);
                    unloadWait(^BOOL { return tdLoaded(h) && [((WKWebView *)h.view).URL.path isEqual:@"/td/page"]; }, 5, 200, @"history page", ^{
                        history = sessionHistory((WKWebView *)h.view);
                        page_control(l3, -1);
                        unloadWait(^BOOL { return tdLoaded(h) && [((WKWebView *)h.view).URL.path isEqual:@"/td/b"]; }, 5, 200, @"history Back", ^{
                            middle = sessionHistory((WKWebView *)h.view);
                            page_close(l3);
                            if (history.length < 10 || middle.length < 10) { unloadFail(200, @"no saved history"); return; }
                            next();
                        });
                    });
                });
            });
        },
        // The first script sees the data; only then is it zeroed and dropped,
        // and the seed document is gone from the list.
        ^(dispatch_block_t next) {
            uint64_t tab = ++tdNext;
            BrowserPage *p = tdOpen(tab, @"/td/page", entries, nil);
            NSArray *buffers = tabData[@(tab)].items;
            if (!p.tabDataSeeder) { unloadFail(201, @"no restore started"); return; }
            unloadWait(^BOOL { return tdLoaded(p); }, 8, 201, @"restored page did not load", ^{
                if (!tdLog(@[@"ok"]) || tabData[@(tab)] || !tdZeroed(buffers)) { unloadFail(201, [NSString stringWithFormat:@"tab data after use: %@", smokeSeedLog]); return; }
                WKBackForwardList *list = ((WKWebView *)p.view).backForwardList;
                if (list.backList.count || list.forwardList.count) { unloadFail(201, @"seed document left in the history"); return; }
                tdSaw(p, entries, 201, ^{ page_close(p.load); next(); });
            });
        },
        // With a saved Back list, the page still sees its data and keeps the list.
        ^(dispatch_block_t next) {
            BrowserPage *p = tdOpen(++tdNext, @"/td/page", entries, history);
            unloadWait(^BOOL { return tdLoaded(p); }, 8, 202, @"restored page with history did not load", ^{
                WKBackForwardList *list = ((WKWebView *)p.view).backForwardList;
                if (![tdList(list.backList) isEqual:@"/td/a /td/b"] || list.forwardList.count) {
                    unloadFail(202, [@"Back list after restore: " stringByAppendingString:tdList(list.backList)]); return;
                }
                tdSaw(p, entries, 202, ^{ page_close(p.load); next(); });
            });
        },
        // A saved list whose page now redirects to another site still loads;
        // that plain load leaves the tab's own address as a Back entry.
        ^(dispatch_block_t next) {
            uint64_t tab = ++tdNext;
            BrowserPage *p = tdOpen(tab, @"/td/redirect", entries, redirectList);
            unloadWait(^BOOL { return tdLoaded(p) && [((WKWebView *)p.view).URL.port isEqual:@(tdOther)]; }, 8, 220,
                       @"list restore that redirects to another site did not load", ^{
                WKBackForwardList *list = ((WKWebView *)p.view).backForwardList;
                if (!tdLog(@[@"ok"]) || tabData[@(tab)] || ![tdList(list.backList) isEqual:@"/td/a /td/redirect"] || list.forwardList.count) {
                    unloadFail(220, [NSString stringWithFormat:@"after a list restore that redirects: %@ back %@", smokeSeedLog, tdList(list.backList)]); return;
                }
                page_close(p.load);
                next();
            });
        },
        // The idle probe runs no beforeunload handler: each page reports its
        // handler, which stays registered and unused. (WebKit dispatches no
        // beforeunload on navigation here, as the app shows no leave-page panel.)
        ^(dispatch_block_t next) { tdHandlers(@[@"trusted", @"once", @"inline", @"mutate"], next); },
        // A redirect to another site leaves no extra Back entry.
        ^(dispatch_block_t next) {
            uint64_t tab = ++tdNext;
            BrowserPage *p = tdOpen(tab, @"/td/redirect", entries, nil);
            unloadWait(^BOOL { return tdLoaded(p) && [((WKWebView *)p.view).URL.port isEqual:@(tdOther)]; }, 8, 203,
                       @"redirected page did not load", ^{
                WKBackForwardList *list = ((WKWebView *)p.view).backForwardList;
                if (list.backList.count || list.forwardList.count) { unloadFail(203, [@"redirect left Back entries: " stringByAppendingString:tdList(list.backList)]); return; }
                if (!tdLog(@[@"ok"]) || tabData[@(tab)]) { unloadFail(203, @"redirected restore not confirmed"); return; }
                page_close(p.load);
                next();
            });
        },
        // Navigating during a restore ends at the new address after the saved
        // Back list, as for a tab without data, and drops the data.
        ^(dispatch_block_t next) {
            BrowserPage *p = tdOpen(++tdNext, @"/td/page", nil, history);
            uint64_t to = ++tdNext;
            page_navigate(p.tab, p.load, to, tdURL(@"/td/c").UTF8String);
            unloadWait(^BOOL { return tdLoaded(p) && [((WKWebView *)p.view).URL.path isEqual:@"/td/c"]; }, 8, 204, @"tab without data did not navigate", ^{
                noDataList = tdList(((WKWebView *)p.view).backForwardList.backList);
                page_close(to);
                uint64_t tab = ++tdNext;
                BrowserPage *q = tdOpen(tab, @"/td/page", entries, history);
                uint64_t to2 = ++tdNext;
                page_navigate(tab, q.load, to2, tdURL(@"/td/c").UTF8String);
                if (tabData[@(tab)]) { unloadFail(204, @"tab data held after navigating away"); return; }
                unloadWait(^BOOL { return tdLoaded(q) && [((WKWebView *)q.view).URL.path isEqual:@"/td/c"]; }, 8, 204, @"navigating during a restore did not reach the new address", ^{
                    NSString *list = tdList(((WKWebView *)q.view).backForwardList.backList);
                    if (![list isEqual:noDataList] || ![list isEqual:@"/td/a /td/b /td/page"]) {
                        unloadFail(204, [NSString stringWithFormat:@"Back list %@, without data %@", list, noDataList]); return;
                    }
                    page_close(to2);
                    next();
                });
            });
        },
        // Without a saved list, Back after navigating away during a restore
        // returns to the page itself, never to the empty seed document.
        ^(dispatch_block_t next) {
            BrowserPage *p = tdOpen(++tdNext, @"/td/page", entries, nil);
            uint64_t to = ++tdNext;
            page_navigate(p.tab, p.load, to, tdURL(@"/td/c").UTF8String);
            unloadWait(^BOOL { return tdLoaded(p) && [((WKWebView *)p.view).URL.path isEqual:@"/td/c"]; }, 8, 218, @"single-entry tab did not navigate", ^{
                page_control(to, -1);
                unloadWait(^BOOL { return tdLoaded(p) && [((WKWebView *)p.view).URL.path isEqual:@"/td/page"]; }, 8, 218, @"Back after navigating during a restore", ^{
                    [(WKWebView *)p.view evaluateJavaScript:@"document.title" completionHandler:^(id v, NSError *e) {
                        if (![v isEqual:@"Restored"]) { unloadFail(218, [NSString stringWithFormat:@"Back showed %@, not the page", v]); return; }
                        page_close(to);
                        next();
                    }];
                });
            });
        },
        // Reload and Stop during a restore leave it to finish.
        ^(dispatch_block_t next) {
            BrowserPage *p = tdOpen(++tdNext, @"/td/page", entries, nil);
            page_control(p.load, 0);
            page_control(p.load, 2);
            BrowserPage *q = tdOpen(++tdNext, @"/td/page", entries, nil);
            pageStop(q, (WKWebView *)q.view);
            unloadWait(^BOOL { return tdLoaded(p) && tdLoaded(q); }, 8, 205, @"restore after Reload or Stop did not load", ^{
                if (!tdLog(@[@"ok", @"ok"])) { unloadFail(205, [NSString stringWithFormat:@"attempts %@", smokeSeedLog]); return; }
                tdSaw(p, entries, 205, ^{ tdSaw(q, entries, 205, ^{ page_close(p.load); page_close(q.load); next(); }); });
            });
        },
        // Back and Forward during a restore apply once the saved list is back.
        ^(dispatch_block_t next) {
            uint64_t tab = ++tdNext;
            BrowserPage *p = tdOpen(tab, @"/td/page", entries, history);
            page_control(p.load, -1);
            BrowserPage *q = tdOpen(++tdNext, @"/td/b", entries, middle);
            page_control(q.load, 1);
            unloadWait(^BOOL { return tdLoaded(p) && [((WKWebView *)p.view).URL.path isEqual:@"/td/b"]; }, 8, 206, @"Back during a restore", ^{
                if (![tdList(((WKWebView *)p.view).backForwardList.forwardList) isEqual:@"/td/page"] || tabData[@(tab)]) {
                    unloadFail(206, @"Back during a restore lost the list or the data"); return;
                }
                unloadWait(^BOOL { return tdLoaded(q) && [((WKWebView *)q.view).URL.path isEqual:@"/td/page"]; }, 8, 206, @"Forward during a restore", ^{
                    tdSaw(q, entries, 206, ^{ page_close(p.load); page_close(q.load); next(); });
                });
            });
        },
        // Closing during a restore stops it; the coordinator then drops the data.
        ^(dispatch_block_t next) {
            uint64_t tab = ++tdNext;
            BrowserPage *p = tdOpen(tab, @"/td/page", entries, nil);
            page_close(p.load);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (smokeSeedLog.count || !tabData[@(tab)].items) { unloadFail(207, @"restore went on after its tab closed"); return; }
                web_forget_tab_data(tab);
                next();
            });
        },
        // One failed attempt of each kind is retried from a clean state. A
        // script slower than the load timeout is waited for, not cut off.
        ^(dispatch_block_t next) {
            smokeSeedFault = ^NSString *(WKWebView *web, NSUInteger attempt) { return attempt == 1 ? @"throw" : nil; };
            BrowserPage *p = tdOpen(++tdNext, @"/td/page", entries, nil);
            unloadWait(^BOOL { return tdLoaded(p); }, 8, 208, @"restore after a script error", ^{
                if (!tdLog(@[@"error", @"ok"])) { unloadFail(208, [NSString stringWithFormat:@"attempts %@", smokeSeedLog]); return; }
                tdSaw(p, entries, 208, ^{ page_close(p.load); next(); });
            });
        },
        ^(dispatch_block_t next) {
            smokeSeedFault = ^NSString *(WKWebView *web, NSUInteger attempt) { return attempt == 1 ? @"stall" : nil; };
            BrowserPage *p = tdOpen(++tdNext, @"/td/page", entries, nil);
            unloadWait(^BOOL { return tdLoaded(p); }, 12, 209, @"restore after a stalled seed", ^{
                if (!tdLog(@[@"timeout", @"ok"])) { unloadFail(209, [NSString stringWithFormat:@"attempts %@", smokeSeedLog]); return; }
                tdSaw(p, entries, 209, ^{ page_close(p.load); next(); });
            });
        },
        ^(dispatch_block_t next) {
            smokeSeedFault = ^NSString *(WKWebView *web, NSUInteger attempt) {
                pid_t pid = ((pid_t (*)(id, SEL))objc_msgSend)(web, @selector(_webProcessIdentifier));
                if (attempt == 1 && pid > 0) kill(pid, SIGKILL);
                return nil;
            };
            BrowserPage *p = tdOpen(++tdNext, @"/td/page", entries, nil);
            unloadWait(^BOOL { return tdLoaded(p); }, 12, 210, @"restore after a crash", ^{
                if (smokeSeedLog.count != 2 || ![smokeSeedLog.lastObject isEqual:@"ok"] ||
                    !([smokeSeedLog[0] isEqual:@"crash"] || [smokeSeedLog[0] isEqual:@"error"])) {
                    unloadFail(210, [NSString stringWithFormat:@"attempts %@", smokeSeedLog]); return;
                }
                tdSaw(p, entries, 210, ^{ page_close(p.load); next(); });
            });
        },
        // A crash reports twice, as a script error and a terminated process:
        // both end the same attempt.
        ^(dispatch_block_t next) {
            smokeSeedFault = ^NSString *(WKWebView *web, NSUInteger attempt) {
                if (attempt != 1) return nil;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                    [(id<WKNavigationDelegate>)web.navigationDelegate webViewWebContentProcessDidTerminate:web];
                });
                return @"throw";
            };
            BrowserPage *p = tdOpen(++tdNext, @"/td/page", entries, nil);
            unloadWait(^BOOL { return tdLoaded(p) || p.errorPage; }, 8, 219, @"restore after a double report", ^{
                if (!tdLog(@[@"error", @"ok"]) || p.errorPage) { unloadFail(219, [NSString stringWithFormat:@"double report used two attempts: %@", smokeSeedLog]); return; }
                tdSaw(p, entries, 219, ^{ page_close(p.load); next(); });
            });
        },
        // A crash before the script is sent is noticed at once, not after the timeout.
        ^(dispatch_block_t next) {
            smokeSeedFault = ^NSString *(WKWebView *web, NSUInteger attempt) {
                pid_t pid = ((pid_t (*)(id, SEL))objc_msgSend)(web, @selector(_webProcessIdentifier));
                if (attempt != 1 || pid <= 0) return nil;
                kill(pid, SIGKILL);
                return @"stall";
            };
            BrowserPage *p = tdOpen(++tdNext, @"/td/page", entries, nil);
            unloadWait(^BOOL { return tdLoaded(p); }, 12, 217, @"restore after an early crash", ^{
                if (!tdLog(@[@"crash", @"ok"])) { unloadFail(217, [NSString stringWithFormat:@"attempts %@", smokeSeedLog]); return; }
                tdSaw(p, entries, 217, ^{ page_close(p.load); next(); });
            });
        },
        ^(dispatch_block_t next) {
            smokeSeedFault = ^NSString *(WKWebView *web, NSUInteger attempt) { return attempt == 1 ? @"busy" : nil; };
            BrowserPage *p = tdOpen(++tdNext, @"/td/page", entries, nil);
            unloadWait(^BOOL { return tdLoaded(p); }, 12, 211, @"restore after a slow script", ^{
                if (!tdLog(@[@"ok"])) { unloadFail(211, [NSString stringWithFormat:@"slow script cut off: %@", smokeSeedLog]); return; }
                tdSaw(p, entries, 211, ^{ page_close(p.load); next(); });
            });
        },
        // Two failures: an error page, the data kept whole, and no page load.
        // Reload then restores it.
        ^(dispatch_block_t next) {
            smokeSeedFault = ^NSString *(WKWebView *web, NSUInteger attempt) { return @"throw"; };
            uint64_t tab = ++tdNext;
            BrowserPage *p = tdOpen(tab, @"/td/page", entries, nil);
            unloadWait(^BOOL { return p.errorPage != nil; }, 8, 212, @"no error page after two failed restores", ^{
                if (![p.errorPage.code isEqual:@"TAB_DATA_NOT_RESTORED"] || !tdLog(@[@"error", @"error"]) ||
                    tabData[@(tab)].items.count != entries.count || tdZeroed(tabData[@(tab)].items)) {
                    unloadFail(212, @"failed restore lost the tab data"); return;
                }
                [(WKWebView *)p.view evaluateJavaScript:@"window.first === undefined && !!document.querySelector('meta[name=\"chromerewrite-seed\"]')"
                    completionHandler:^(id v, NSError *e) {
                        if (![v isEqual:@YES]) { unloadFail(212, @"page loaded without its tab data"); return; }
                        smokeSeedFault = nil;
                        page_control(p.load, 0);
                        unloadWait(^BOOL { return tdLoaded(p) && !p.errorPage; }, 8, 212, @"Reload did not restore the tab", ^{
                            if (tabData[@(tab)]) { unloadFail(212, @"tab data held after Reload restored it"); return; }
                            tdSaw(p, entries, 212, ^{ page_close(p.load); next(); });
                        });
                    }];
            });
        },
        // The script's own guards: its document, the origin, empty storage,
        // a retry that removes only its own leftovers, and a partial write.
        ^(dispatch_block_t next) {
            BrowserPage *plain = tdOpen(++tdNext, @"/td/a", nil, nil);
            BrowserPage *guard = tdOpen(++tdNext, @"/td/guard", nil, nil);
            BrowserPage *full = tdOpen(++tdNext, @"/td/guard-full", nil, nil);
            BrowserPage *own = tdOpen(++tdNext, @"/td/guard-own", nil, nil);
            NSString *big = [@"" stringByPaddingToLength:2600000 withString:@"z" startingAtIndex:0];
            unloadWait(^BOOL { return tdLoaded(plain) && tdLoaded(guard) && tdLoaded(full) && tdLoaded(own); }, 8, 213, @"guard pages", ^{
                tdScript(plain, tdOrigin(), @[@"k", @"v"], NO, @"elsewhere", 213, ^{
                tdStorage(plain, @"[]", 213, ^{
                tdScript(guard, @"http://127.0.0.1:1", @[@"k", @"v"], NO, @"origin", 213, ^{
                tdStorage(guard, @"[]", 213, ^{
                tdScript(full, tdOrigin(), @[@"k", @"v"], NO, @"occupied", 213, ^{
                tdScript(full, tdOrigin(), @[@"k", @"v"], YES, @"occupied", 213, ^{
                tdStorage(full, @"[[\"x\",1]]", 213, ^{
                tdScript(own, tdOrigin(), @[@"k1", @"v1", @"k2", @"v2"], YES, @"ok", 213, ^{
                tdStorage(own, @"[[\"k1\",2],[\"k2\",2]]", 213, ^{
                tdScript(guard, tdOrigin(), @[@"a", big, @"b", big, @"c", big], NO, @"quota", 213, ^{
                tdStorage(guard, @"[]", 213, ^{
                    for (BrowserPage *p in @[plain, guard, full, own]) page_close(p.load);
                    next();
                });});});});});});});});});});});
            });
        },
        // The recorded origin is compared as the page gave it, also for IPv6.
        ^(dispatch_block_t next) {
            uint64_t tab = ++tdNext;
            TabDataHold(tab, TabDataFrom(@"http://[::1]:9/td-v6", @"http://[::1]:9", @[@"k", @"v"]));
            uint64_t load = ++tdNext;
            page_open(tab, load, "http://[::1]:9/td-v6");
            unloadWait(^BOOL { return smokeSeedLog.count > 0; }, 8, 214, @"IPv6 restore gave no answer", ^{
                if (!tdLog(@[@"ok"]) || tabData[@(tab)]) { unloadFail(214, [NSString stringWithFormat:@"IPv6 attempts %@", smokeSeedLog]); return; }
                page_close(load);
                next();
            });
        },
        // Site Info removal drops the matching site's held data only.
        ^(dispatch_block_t next) {
            uint64_t a = ++tdNext, b = ++tdNext, c = ++tdNext;
            TabDataHold(a, TabDataFrom(tdURL(@"/td/page"), tdOrigin(), @[@"k", @"v"]));
            TabDataHold(b, TabDataFrom([NSString stringWithFormat:@"http://localhost:%d/td/page", tdPort], @"http://localhost", @[@"k", @"v"]));
            TabDataHold(c, TabDataFrom(@"https://www.example.invalid/x", @"https://www.example.invalid", @[@"k", @"v"]));
            [NSNotificationCenter.defaultCenter postNotificationName:SiteInfoDataRemoved object:nil userInfo:@{@"names": @[@"127.0.0.1"]}];
            if (tabData[@(a)] || !tabData[@(b)] || !tabData[@(c)]) { unloadFail(215, @"Site Info removal of 127.0.0.1 dropped the wrong tab data"); return; }
            [NSNotificationCenter.defaultCenter postNotificationName:SiteInfoDataRemoved object:nil userInfo:@{@"names": @[@"example.invalid"]}];
            if (tabData[@(c)] || !tabData[@(b)]) { unloadFail(215, @"Site Info removal of a subdomain's site"); return; }
            web_forget_tab_data(b);
            next();
        },
        ^(dispatch_block_t next) { tdTwoSites(@[@"site", @"cache", @"history", @"all"], entries, next); },
        ^(dispatch_block_t next) { tdDeleteDuring(@[@"site", @"all", @"cache", @"history"], entries, next); },
        ^(dispatch_block_t next) { tdState(next); },
        ^(dispatch_block_t next) { tdLate(@[@"quick-nav", @"busy-nav", @"stall-nav", @"busy-close"], next); },
    ];
    tdRun(steps, 0, ^{
        if (tabData.count || tabDataBytes) { unloadFail(216, @"tab data left after the stage"); return; }
        puts("Tab data checks passed: seen by the first script, confirmed before it is dropped, kept with a Back list, no beforeunload handler run or used up by the probe, no entry left by a redirect, "
             "navigation (Back then reaching the page), Reload, Stop, Back, Forward and close during a restore, a retry after a script error, stall, crash or crash before the script, a crash reported twice, a slow script waited for, "
             "an error page that keeps the data until Reload, the script's document, origin, empty-storage, retry and quota guards, an IPv6 origin, "
             "Site Info removal for one site; two sites through Site Info, cache-only, history-only and all-data deletion, each also during a restore; "
             "a single entry's state object back after reopening and gone after clearing history; "
             "a restore's late answer or timeout, in either order, after navigating away or closing changes nothing");
        done();
    });
}
