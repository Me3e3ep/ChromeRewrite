// The path a website sign-in takes: the user agent in normal, window.open and
// restored views, redirects across sites with cookies, a pop-up that reports to
// its opener, forms, frames, passkey requests, and a session kept across a
// restart. Everything is synthetic and stays on loopback servers. Built and run
// by app/tests/sign_in.rs:
//   sign-in flow <app/native>
//   sign-in save|check|remove <app/native> <data store UUID> <port>
#import "Browser.m"
#include <assert.h>
#include <unistd.h>
#include <objc/runtime.h>

static NSMutableArray<NSDictionary *> *requests;  // method, path, host, agent, cookie, body
static int port;
static WKWebsiteDataStore *store;
static uint64_t nextLoad = 100;
static NSMutableArray<NSString *> *opened;

static NSString *header(NSString *head, NSString *name) {
    for (NSString *line in [head componentsSeparatedByString:@"\r\n"])
        if ([line.lowercaseString hasPrefix:[name stringByAppendingString:@": "]]) return [line substringFromIndex:name.length + 2];
    return @"";
}
static NSData *reply(NSString *status, NSString *headers, NSString *body) {
    NSData *data = [body dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *out = [[[NSString stringWithFormat:@"HTTP/1.1 %@\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n"
        "Connection: close\r\n%@Content-Length: %lu\r\n\r\n", status, headers, (unsigned long)data.length]
        dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [out appendData:data];
    return out;
}
static NSString *site(NSString *host, NSString *path) { return [NSString stringWithFormat:@"http://%@:%d%@", host, port, path]; }

// 127.0.0.1 is the document site and localhost the account site.
static NSData *route(NSString *path, NSString *cookie) {
    NSString *name = [path componentsSeparatedByString:@"?"].firstObject;
    if ([name isEqual:@"/doc"]) {
        if ([cookie containsString:@"SID=synthetic"]) return reply(@"200 OK", @"", @"<title>Signed in</title>document");
        return reply(@"302 Found", [NSString stringWithFormat:@"Location: %@\r\n", site(@"localhost", @"/signin")], @"");
    }
    if ([name isEqual:@"/signin"]) return reply(@"200 OK", @"Set-Cookie: STEP=1; Path=/; HttpOnly; SameSite=Lax\r\n",
        @"<title>Account</title><form id=f method=post action=/submit><input name=x value=synthetic></form>");
    if ([name isEqual:@"/submit"]) return [cookie containsString:@"STEP=1"]
        ? reply(@"302 Found", [NSString stringWithFormat:@"Set-Cookie: ACCOUNT=1; Path=/; Max-Age=86400; HttpOnly\r\nLocation: %@\r\n", site(@"127.0.0.1", @"/setsid")], @"")
        : reply(@"400 Bad Request", @"", @"<title>Cookies are off</title>");
    if ([name isEqual:@"/setsid"]) return reply(@"302 Found",
        @"Set-Cookie: SID=synthetic; Path=/; Max-Age=86400; HttpOnly\r\nSet-Cookie: TEMP=1; Path=/\r\nLocation: /doc\r\n", @"");
    if ([name isEqual:@"/popup"]) return reply(@"302 Found", [NSString stringWithFormat:@"Location: %@\r\n", site(@"localhost", @"/account")], @"");
    if ([name isEqual:@"/account"]) return reply(@"200 OK", @"", [NSString stringWithFormat:
        @"<title>Pop-up</title><script>opener.postMessage('token','%@')</script>", site(@"127.0.0.1", @"")]);
    if ([name isEqual:@"/app"]) return reply(@"200 OK", @"",
        @"<title>App</title><script>addEventListener('message',e=>{window.token=e.origin+' '+e.data});"
         "window.frames_=[];addEventListener('message',e=>{if(String(e.data).startsWith('frame'))frames_.push(e.data)})</script>"
         "<form id=blank method=post action=/posted target=_blank><input name=assertion value=synthetic></form>");
    if ([name isEqual:@"/auto"]) return reply(@"200 OK", @"",
        @"<title>Auto</title><form id=f method=post action=/unasked target=_blank></form><script>setTimeout(()=>f.submit(),50)</script>");
    if ([name isEqual:@"/me"]) return reply(@"200 OK", @"", [NSString stringWithFormat:@"<title>Cookies: %@</title>", cookie]);
    if ([name isEqual:@"/set"]) return reply(@"200 OK",
        @"Set-Cookie: SID=synthetic; Path=/; Max-Age=86400; HttpOnly; SameSite=Lax\r\nSet-Cookie: TEMP=1; Path=/\r\n", @"<title>Stored</title>");
    if ([name isEqual:@"/device"]) return reply(@"200 OK", @"", @"<title>Device</title><script>localStorage.setItem('device','synthetic')</script>");
    return reply(@"200 OK", @"", [NSString stringWithFormat:@"<title>%@</title>", name]);
}
static void serve(int fixed) {
    int s = socket(AF_INET, SOCK_STREAM, 0), one = 1;
    setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons(fixed), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t length = sizeof a;
    if (s < 0 || bind(s, (struct sockaddr *)&a, sizeof a) || listen(s, 16) || getsockname(s, (struct sockaddr *)&a, &length)) { perror("server"); exit(1); }
    port = ntohs(a.sin_port);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        for (;;) {
            int c = accept(s, NULL, NULL), on = 1;
            if (c < 0) return;
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
            dispatch_async(dispatch_get_global_queue(0, 0), ^{
                NSMutableData *in = [NSMutableData data];
                char buf[8192];
                NSString *text = nil, *head = nil, *body = nil;
                for (;;) {
                    ssize_t n = read(c, buf, sizeof buf);
                    if (n <= 0) break;
                    [in appendBytes:buf length:n];
                    text = [[NSString alloc] initWithData:in encoding:NSISOLatin1StringEncoding];
                    NSRange end = [text rangeOfString:@"\r\n\r\n"];
                    if (end.location == NSNotFound) continue;
                    head = [text substringToIndex:end.location];
                    body = [text substringFromIndex:NSMaxRange(end)];
                    if ((NSInteger)body.length >= header(head, @"content-length").integerValue) break;
                }
                NSArray *first = [[head componentsSeparatedByString:@"\r\n"].firstObject componentsSeparatedByString:@" "];
                if (first.count > 1) {
                    @synchronized (requests) {
                        [requests addObject:@{@"method":first[0], @"path":first[1], @"host":header(head, @"host"), @"body":body,
                            @"agent":header(head, @"user-agent"), @"cookie":header(head, @"cookie")}];
                    }
                    NSData *out = route(first[1], header(head, @"cookie"));
                    write(c, out.bytes, out.length);
                }
                close(c);
            });
        }
    });
}
static NSDictionary *lastRequest(NSString *path) {
    @synchronized (requests) {
        for (NSDictionary *r in requests.reverseObjectEnumerator) if ([r[@"path"] isEqual:path]) return r;
    }
    return nil;
}

static BOOL poll(double seconds, BOOL (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!ready() && end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    return ready();
}
static void waitUntil(NSString *what, BOOL (^ready)(void)) {
    if (!poll(10, ready)) { fprintf(stderr, "Timed out: %s\n%s\n", what.UTF8String, requests.description.UTF8String); exit(1); }
}
static id js(WKWebView *web, NSString *source) {
    __block id value = nil;
    __block BOOL done = NO;
    [web evaluateJavaScript:source completionHandler:^(id v, NSError *e) { value = v ?: e.localizedDescription; done = YES; }];
    waitUntil(source, ^BOOL{ return done; });
    return value;
}
static void ignoreReport(uint64_t tab, uint64_t load, const char *url, const char *title, bool failed, bool visit) {}
// Stands in for the coordinator: opens a page for every "open" command.
static void sink(const char *line) {
    NSArray *part = [@(line) componentsSeparatedByString:@"\t"];
    if (![part.firstObject isEqual:@"open"]) return;
    NSMutableString *url = [NSMutableString string];
    for (NSUInteger i = 0; i + 1 < [part[2] length]; i += 2)
        [url appendFormat:@"%c", (char)strtol([part[2] substringWithRange:NSMakeRange(i, 2)].UTF8String, NULL, 16)];
    [opened addObject:url];
    nextLoad++;
    page_open(nextLoad, nextLoad, url.UTF8String);
}
// page_open gives a smoke page its own temporary store. All test pages share one.
@interface WKWebsiteDataStore (SignInTest)
+ (WKWebsiteDataStore *)signInTestStore;
@end
@implementation WKWebsiteDataStore (SignInTest)
+ (WKWebsiteDataStore *)signInTestStore { return store; }
@end
static BrowserPage *openPage(NSString *url) {
    nextLoad++;
    page_open(nextLoad, nextLoad, url.UTF8String);
    return pages[@(nextLoad)];
}
static WKWebView *webOf(BrowserPage *page) { return (WKWebView *)page.view; }
static void waitTitle(BrowserPage *page, NSString *title) {
    waitUntil(title, ^BOOL{ return page.finished && [webOf(page).title isEqual:title]; });
}

static void checkVersions(void) {
    struct { NSInteger major, minor; const char *safari; } rows[] = {
        {13,7,"16.6"}, {14,0,"17.0"}, {14,6,"17.6"}, {14,8,"17.6"}, {15,5,"18.5"}, {15,7,"18.6"},
        {16,1,"26.1"}, {26,0,"26.0"}, {26,5,"26.5"}, {27,0,"27.0"}};
    for (size_t i = 0; i < sizeof rows / sizeof *rows; i++) {
        NSString *got = BrowserSafariVersion((NSOperatingSystemVersion){rows[i].major, rows[i].minor, 0});
        if (![got isEqual:@(rows[i].safari)]) { fprintf(stderr, "macOS %ld.%ld: %s\n", rows[i].major, rows[i].minor, got.UTF8String); exit(1); }
    }
    // Where the installed Safari uses the same WebKit as this process, its
    // version must agree. Otherwise ours must be the older one.
    NSDictionary *safari = [NSDictionary dictionaryWithContentsOfFile:@"/Applications/Safari.app/Contents/Info.plist"];
    NSString *build = [NSBundle bundleForClass:WKWebView.class].infoDictionary[@"CFBundleVersion"];
    NSString *ours = BrowserSafariVersion(NSProcessInfo.processInfo.operatingSystemVersion), *theirs = safari[@"CFBundleShortVersionString"];
    if (theirs && build) {
        NSArray *a = [build componentsSeparatedByString:@"."], *b = [safari[@"CFBundleVersion"] componentsSeparatedByString:@"."];
        BOOL same = a.count > 1 && b.count > 1 && [a[0] isEqual:b[0]] && [a[1] isEqual:b[1]];
        printf("WebKit %s is Safari %s; installed Safari is %s\n", build.UTF8String, ours.UTF8String, theirs.UTF8String);
        assert(same ? [theirs hasPrefix:ours] : [ours compare:theirs options:NSNumericSearch] == NSOrderedAscending);
    }
    assert(![BrowserUserAgent() containsString:@"Chrome/"] && [BrowserUserAgent() containsString:@" ChromeRewrite/"]);
}

static void checkAgents(void) {
    BrowserPage *page = openPage(site(@"127.0.0.1", @"/app"));
    waitTitle(page, @"App");
    assert([lastRequest(@"/app")[@"agent"] isEqual:BrowserUserAgent()]);
    assert([js(webOf(page), @"navigator.userAgent") isEqual:BrowserUserAgent()]);

    // A sign-in pop-up: crosses sites, keeps its opener and reports back.
    js(webOf(page), @"window.child=window.open('/popup','signin','width=500,height=600');1");
    BrowserPage *child = pages[@(nextLoad)];
    assert(child != page);
    waitTitle(child, @"Pop-up");
    assert([lastRequest(@"/popup")[@"agent"] isEqual:BrowserUserAgent()] && [lastRequest(@"/account")[@"agent"] isEqual:BrowserUserAgent()]);
    assert([js(webOf(child), @"navigator.userAgent") isEqual:BrowserUserAgent()]);
    NSString *expected = [site(@"localhost", @"") stringByAppendingString:@" token"];
    waitUntil(@"pop-up message", ^BOOL{ return [js(webOf(page), @"window.token||''") isEqual:expected]; });

    // A pop-up opened blank and sent to its address later, as sign-in
    // libraries do while they prepare the request.
    js(webOf(page), @"window.token='';window.later=window.open('','later','width=500,height=600');setTimeout(()=>{later.location='/popup?later'},100);1");
    BrowserPage *later = pages[@(nextLoad)];
    assert(later != child);
    waitTitle(later, @"Pop-up");
    assert([lastRequest(@"/popup?later")[@"agent"] isEqual:BrowserUserAgent()]);
    waitUntil(@"second pop-up message", ^BOOL{ return [js(webOf(page), @"window.token||''") isEqual:expected]; });

    if (@available(macOS 12.0, *)) {
        NSString *address = webOf(page).URL.absoluteString;
        NSData *history = webOf(page).interactionState;
        nextLoad++;
        web_stage_history(nextLoad, address.UTF8String, history.bytes, history.length);
        @synchronized (requests) { [requests removeAllObjects]; }
        page_open(nextLoad, nextLoad, address.UTF8String);
        BrowserPage *restored = pages[@(nextLoad)];
        waitTitle(restored, @"App");
        assert([lastRequest(@"/app")[@"agent"] isEqual:BrowserUserAgent()]);
        assert([js(webOf(restored), @"navigator.userAgent") isEqual:BrowserUserAgent()]);
    }
    puts("User agent passed in normal, pop-up, late pop-up and restored views");
}

static void checkRedirects(void) {
    BrowserPage *page = openPage(site(@"127.0.0.1", @"/doc"));
    waitTitle(page, @"Account");
    js(webOf(page), @"f.submit();1");
    waitTitle(page, @"Signed in");
    assert([webOf(page).URL.absoluteString isEqual:site(@"127.0.0.1", @"/doc")] && !page.errorPage);
    assert([lastRequest(@"/submit")[@"body"] isEqual:@"x=synthetic"]);
    puts("Redirects and cookies across sites passed");
}

// Some sign-ins post their answer to a new window. The data must arrive, and
// the page that sent it must stay.
static void checkForms(void) {
    BrowserPage *page = openPage(site(@"127.0.0.1", @"/app"));
    waitTitle(page, @"App");
    js(webOf(page), @"blank.submit();1");
    waitUntil(@"form post", ^BOOL{ return lastRequest(@"/posted") != nil; });
    BrowserPage *answer = pages[@(nextLoad)];
    assert(answer != page);
    waitTitle(answer, @"/posted");
    NSDictionary *post = lastRequest(@"/posted");
    assert([post[@"method"] isEqual:@"POST"] && [post[@"body"] isEqual:@"assertion=synthetic"]);
    assert([post[@"agent"] isEqual:BrowserUserAgent()] && [webOf(page).URL.path isEqual:@"/app"]);
    // A form sent by a script without a user gesture opens nothing.
    NSUInteger count = opened.count;
    page = openPage(site(@"127.0.0.1", @"/auto"));
    waitTitle(page, @"Auto");
    poll(0.5, ^BOOL{ return NO; });
    assert(opened.count == count && !lastRequest(@"/unasked") && [webOf(page).URL.path isEqual:@"/auto"]);
    puts("Forms that target a new window passed");
}

static void checkFrames(void) {
    BrowserPage *page = openPage(site(@"127.0.0.1", @"/app"));
    waitTitle(page, @"App");
    js(webOf(page), @"(()=>{const say=n=>`<script>parent.postMessage('frame ${n}','*')<\\/script>`;"
        "const add=(k,v)=>{const f=document.createElement('iframe');f[k]=v;document.body.append(f)};"
        "add('srcdoc',say('srcdoc'));add('src',URL.createObjectURL(new Blob([say('blob')],{type:'text/html'})));"
        "add('src','data:text/html,'+encodeURIComponent(say('data')));})();1");
    waitUntil(@"three frames", ^BOOL{ return [js(webOf(page), @"frames_.length") integerValue] == 3; });
    // A page cannot send the whole tab to a data: address.
    js(webOf(page), @"location='data:text/html,<title>data</title>';1");
    poll(0.5, ^BOOL{ return NO; });
    assert([webOf(page).URL.path isEqual:@"/app"] && [webOf(page).title isEqual:@"App"]);
    puts("srcdoc, blob: and data: frames passed");
}

// Passkeys for any site need an entitlement from Apple, which this app does
// not have. The page must learn that at once, so it can offer another way to sign in. The
// view has no focus here, so this does not show the answer in a key window.
static void checkPasskeys(void) {
    BrowserPage *page = openPage(site(@"localhost", @"/app"));
    waitTitle(page, @"App");
    js(webOf(page), @"window.passkey='';(async()=>{const out=[];out.push(typeof PublicKeyCredential);"
        "out.push('platform='+await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable());"
        "out.push('conditional='+await PublicKeyCredential.isConditionalMediationAvailable?.());"
        "const stop=new AbortController();setTimeout(()=>stop.abort(),3000);const start=performance.now();"
        "try{await navigator.credentials.get({signal:stop.signal,publicKey:{challenge:new Uint8Array(32),timeout:3000,rpId:'localhost',"
        "allowCredentials:[{type:'public-key',id:new Uint8Array(16)}]}});out.push('credential')}"
        "catch(e){out.push(e.name+': '+e.message)}out.push(Math.round(performance.now()-start)+' ms');window.passkey=out.join('; ')})();1");
    waitUntil(@"passkey answer", ^BOOL{ return [js(webOf(page), @"passkey") length] > 0; });
    NSString *answer = js(webOf(page), @"passkey");
    printf("Passkeys: %s\n", answer.UTF8String);
    assert([answer containsString:@"NotAllowedError"]);
}

static void snapshot(NSView *view, NSString *name) {
    const char *folder = getenv("SIGN_IN_PREVIEW_DIR");
    if (!folder) return;
    NSBitmapImageRep *image = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:image];
    [[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[@(folder) stringByAppendingPathComponent:name] atomically:YES];
}
// A simulated page at Google's address. Nothing is requested from Google.
static void checkNotice(void) {
    assert(SignInRefused([NSURL URLWithString:@"https://accounts.google.com/v3/signin/rejected?flowName=GlifWebSignIn"]));
    for (NSString *other in @[@"https://accounts.google.com/v3/signin/identifier", @"http://accounts.google.com/signin/rejected",
            @"https://accounts.google.com.example/signin/rejected", @"https://example.com/?u=accounts.google.com/signin/rejected"])
        assert(!SignInRefused([NSURL URLWithString:other]));
    BrowserPage *page = openPage(site(@"127.0.0.1", @"/app"));
    waitTitle(page, @"App");
    WKWebView *web = webOf(page);
    page.finished = NO;
    [web loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://accounts.google.com/v3/signin/identifier"]]
        responseHTMLString:@"<title>Synthetic step</title>"];
    waitTitle(page, @"Synthetic step");
    assert(!SignInNoticeIn(web));
    js(web, @"history.pushState(null,'','/v3/signin/rejected');1");
    waitUntil(@"notice", ^BOOL{ return SignInNoticeIn(web) != nil; });
    SignInNotice *notice = SignInNoticeIn(web);
    for (NSNumber *width in @[@1100, @440]) {
        web.frame = NSMakeRect(0, 0, width.doubleValue, width.doubleValue / 2 + 100);
        for (NSAppearanceName look in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            notice.appearance = [NSAppearance appearanceNamed:look];
            assert(NSWidth(notice.frame) == width.doubleValue && NSMaxY(notice.frame) == NSMaxY(web.bounds));
            assert(NSContainsRect(notice.bounds, notice.label.frame) && !NSIntersectsRect(notice.label.frame, notice.close.frame));
            snapshot(notice, [NSString stringWithFormat:@"refused-%@-%@.png", width, [look isEqual:NSAppearanceNameAqua] ? @"light" : @"dark"]);
        }
    }
    js(web, @"history.pushState(null,'','/v3/signin/identifier');1");
    waitUntil(@"notice leaves", ^BOOL{ return !SignInNoticeIn(web); });
    js(web, @"history.pushState(null,'','/v3/signin/rejected');1");
    waitUntil(@"notice returns", ^BOOL{ return SignInNoticeIn(web) != nil; });
    [SignInNoticeIn(web).close performClick:nil];
    assert(!SignInNoticeIn(web));
    puts("Refused sign-in notice passed");
}

// One run stores the session and quits as soon as the page has loaded. The next
// run, a new process, must still send it.
static void checkSession(NSString *mode, NSString *name, int fixed) API_AVAILABLE(macos(14.0)) {
    NSUUID *identifier = [[NSUUID alloc] initWithUUIDString:name];
    assert(identifier);
    if ([mode isEqual:@"remove"]) {
        __block BOOL removed = NO;
        for (int i = 0; i < 20 && !removed; i++) {
            __block BOOL answered = NO;
            [WKWebsiteDataStore removeDataStoreForIdentifier:identifier completionHandler:^(NSError *error) { removed = !error; answered = YES; }];
            waitUntil(@"data store removal", ^BOOL{ return answered; });
            if (!removed) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.25, false);
        }
        assert(removed);
        // WebKit leaves the folders it made for this program's stores; empty, they go too.
        NSString *stores = [NSHomeDirectory() stringByAppendingPathComponent:
            [@"Library/WebKit" stringByAppendingPathComponent:NSProcessInfo.processInfo.processName]];
        rmdir([stores stringByAppendingPathComponent:@"WebsiteDataStore"].fileSystemRepresentation);
        rmdir(stores.fileSystemRepresentation);
        return;
    }
    store = [WKWebsiteDataStore dataStoreForIdentifier:identifier];
    serve(fixed);
    if ([mode isEqual:@"save"]) {
        printf("port %d\n", port);
        // WebKit writes localStorage in batches, about every half second.
        waitTitle(openPage(site(@"127.0.0.1", @"/device")), @"Device");
        poll(1.5, ^BOOL{ return NO; });
        // Cookies must survive quitting right after they arrive.
        waitTitle(openPage(site(@"127.0.0.1", @"/set")), @"Stored");
        return;
    }
    BrowserPage *page = openPage(site(@"127.0.0.1", @"/me"));
    waitUntil(@"cookie page", ^BOOL{ return page.finished && [webOf(page).title hasPrefix:@"Cookies"]; });
    // The session-only cookie ends with the browser, as in Chrome's default.
    printf("after restart: %s; localStorage %s\n", webOf(page).title.UTF8String, [js(webOf(page), @"localStorage.device||'lost'") UTF8String]);
    assert([webOf(page).title isEqual:@"Cookies: SID=synthetic"]);
    assert([js(webOf(page), @"localStorage.device||''") isEqual:@"synthetic"]);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);
        assert(argc > 2);
        NSString *mode = @(argv[1]), *native = @(argv[2]);
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyProhibited;
        smoke = YES;
        report = ignoreReport;
        sendCommand = sink;
        pages = [NSMutableDictionary dictionary];
        windows = [NSMutableDictionary dictionary];
        requests = [NSMutableArray array];
        opened = [NSMutableArray array];
        WKUserScript *(^script)(NSString *) = ^(NSString *name) {
            NSString *source = [NSString stringWithContentsOfFile:[native stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:nil];
            assert(source);
            return [[WKUserScript alloc] initWithSource:source injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                forMainFrameOnly:YES inContentWorld:[WKContentWorld worldWithName:@"ChromeRewrite.Test"]];
        };
        youtubeScript = script(@"youtube.js");
        passiveScript = script(@"passive.js");
        store = WKWebsiteDataStore.nonPersistentDataStore;
        method_exchangeImplementations(class_getClassMethod(WKWebsiteDataStore.class, @selector(nonPersistentDataStore)),
            class_getClassMethod(WKWebsiteDataStore.class, @selector(signInTestStore)));
        if ([mode isEqual:@"flow"]) {
            serve(0);
            checkVersions();
            checkAgents();
            checkRedirects();
            checkForms();
            checkFrames();
            checkPasskeys();
            checkNotice();
        } else if (@available(macOS 14.0, *)) {
            checkSession(mode, @(argv[3]), argc > 4 ? atoi(argv[4]) : 0);
        }
        puts("Sign-in checks passed");
    }
    return 0;
}
