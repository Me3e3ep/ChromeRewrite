// Which passive web pages idle release may close, on pages opened through
// page_open with passive.js, against a loopback HTTPS server. Releasing drops
// the whole web view, so a page stays loaded if its view may hold tab storage
// for another origin, or if a form submission led to it. The certificate is
// made for the run and accepted here only; nothing touches the Keychain.
// Built and run by app/tests/release.rs: ReleaseTest PASSIVE_JS PORT PORT
#import "Browser.m"
#include <assert.h>

@interface BrowserPage (LoopbackCertificate)
@end
@implementation BrowserPage (LoopbackCertificate)
- (void)webView:(WKWebView *)web didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
    SecTrustRef trust = challenge.protectionSpace.serverTrust;
    BOOL ours = trust && [@[@"127.0.0.1", @"localhost"] containsObject:challenge.protectionSpace.host];
    done(ours ? NSURLSessionAuthChallengeUseCredential : NSURLSessionAuthChallengePerformDefaultHandling,
         ours ? [NSURLCredential credentialForTrust:trust] : nil);
}
@end

static void waitUntil(NSString *what, BOOL (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:8];
    while (!ready() && end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    if (!ready()) { fprintf(stderr, "Timed out: %s\n", what.UTF8String); exit(1); }
}
static id js(BrowserPage *page, NSString *source) {
    __block id result = nil;
    __block BOOL done = NO;
    [(WKWebView *)page.view evaluateJavaScript:source completionHandler:^(id value, NSError *error) { result = value; done = YES; }];
    waitUntil(source, ^BOOL { return done; });
    return result;
}
static void settle(BrowserPage *page, NSString *address) {
    waitUntil(address, ^BOOL {
        WKWebView *web = (WKWebView *)page.view;
        return page.finished && !web.loading && !page.errorPage && [web.URL.absoluteString isEqual:address];
    });
}
static BrowserPage *openPage(NSString *address) {
    static uint64_t next;
    next++;
    smoke = true;  // Picks a data store in memory.
    page_open(next, next, address.UTF8String);
    smoke = false;
    settle(pages[@(next)], address);
    return pages[@(next)];
}
// By the page itself, as a click on a link or button would.
static void follow(BrowserPage *page, NSString *source, NSString *address) {
    page.finished = NO;
    js(page, source);
    settle(page, address);
}
static void go(BrowserPage *page, NSString *address) {
    follow(page, [NSString stringWithFormat:@"location.href = '%@'; 0", address], address);
}

static BOOL approved;
static void ready(uint64_t tab, uint64_t load, const char *url, double x, double y, double zoom, bool simulate,
                  const uint8_t *state, size_t length, const char *back, const char *forward) {
    approved = web_certified(load);
}
// Whether the idle check would close this page now.
static BOOL releasable(BrowserPage *page) {
    WKWebView *web = (WKWebView *)page.view;
    __block BOOL answered = NO;
    approved = NO;
    page.probe = 0;
    web_probe(page.load, true, ready);
    // These run after the probe's own two questions, so its answer is in.
    [web requestMediaPlaybackStateWithCompletionHandler:^(WKMediaPlaybackState state) {
        [web evaluateJavaScript:@"0" inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
            completionHandler:^(id value, NSError *error) { answered = YES; }];
    }];
    waitUntil(@"probe", ^BOOL { return answered; });
    return approved;
}
static void ignoreReport(uint64_t tab, uint64_t load, const char *url, const char *title, bool failed, bool visit) {}
static NSUInteger failures;
static void check(BOOL right, NSString *what) {
    if (right) return;
    failures++;
    fprintf(stderr, "FAILED: %s\n", what.UTF8String);
}
// A form on origin that posts to server, which redirects to target.
static NSString *posting(NSString *origin, NSString *server, NSString *target) {
    NSString *(^quote)(NSString *) = ^(NSString *text) {
        return [text stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
    };
    return [NSString stringWithFormat:@"%@/form?to=%@", origin, quote([NSString stringWithFormat:@"%@/save?to=%@", server, quote(target)])];
}
static NSString *const submit = @"document.forms[0].submit(); 0";

static void ordinary(NSString *a) {
    BrowserPage *page = openPage([a stringByAppendingString:@"/one"]);
    check(releasable(page), @"a plain page is released");
    go(page, [a stringByAppendingString:@"/two"]);
    check(releasable(page), @"a second plain page on the same site is released");
    page = openPage([a stringByAppendingString:@"/store"]);
    go(page, [a stringByAppendingString:@"/one"]);
    check([js(page, @"sessionStorage.draft") isEqual:@"kept"] && !releasable(page), @"tab storage of the page's own origin keeps it");
}
static void origins(NSString *a, NSString *b) {
    BrowserPage *page = openPage([a stringByAppendingString:@"/store"]);
    go(page, [b stringByAppendingString:@"/one"]);
    check(!releasable(page), @"a page after another origin stays");
    // No Back entry shows the other origin.
    page = openPage([a stringByAppendingString:@"/store"]);
    NSString *next = [b stringByAppendingString:@"/one"];
    follow(page, [NSString stringWithFormat:@"location.replace('%@'); 0", next], next);
    check(!((WKWebView *)page.view).backForwardList.backList.count && !releasable(page), @"a page that replaced another origin stays");
    go(page, [b stringByAppendingString:@"/two"]);
    check(!releasable(page), @"it stays after more pages on the new origin");
    // A redirect commits only its last address.
    page = openPage([a stringByAppendingString:@"/one"]);
    next = [a stringByAppendingString:@"/two"];
    follow(page, [NSString stringWithFormat:@"location.href = '%@/hop?to=%@'; 0", b, next], next);
    check(releasable(page), @"passing through another origin's redirect does not keep a page");
    // A frame stores under its own origin, which the last page cannot see.
    page = openPage([NSString stringWithFormat:@"%@/frame?to=%@/store", a, b]);
    go(page, [a stringByAppendingString:@"/one"]);
    check(!releasable(page), @"a page after a frame from another origin stays");
    page = openPage([NSString stringWithFormat:@"%@/frame?to=/one", a]);
    go(page, [a stringByAppendingString:@"/one"]);
    check(releasable(page), @"a page after a frame from its own origin is released");
}
static void submissions(NSString *a, NSString *local) {
    NSString *result = [a stringByAppendingString:@"/result"];
    BrowserPage *page = openPage(posting(a, a, result));
    follow(page, submit, result);
    check(!releasable(page), @"the result of POST, 303, GET stays");
    go(page, [a stringByAppendingString:@"/one"]);
    check(releasable(page), @"a later ordinary page is released");
    [(WKWebView *)page.view goBack];
    settle(page, result);
    check(!releasable(page), @"going back to the result keeps it");

    page = openPage(posting(a, a, [NSString stringWithFormat:@"%@/hop?to=%@", a, result]));
    follow(page, submit, result);
    check(!releasable(page), @"the result of POST, 303, 302, GET stays");
    page.finished = NO;
    [(WKWebView *)page.view reload];
    settle(page, result);
    check(releasable(page), @"an ordinary reload of the result is released");

    page = openPage(posting(a, local, result));
    follow(page, submit, result);
    check(!releasable(page), @"the result of a POST through another site stays");
}
// A window.open child holds a copy of its opener's storage, also after the
// opener is gone. linkPending is what createWebView sets for page_open.
static void popups(NSString *a, NSString *b) {
    for (NSString *path in @[@"a", @"b", @"aba"]) {
        NSString *origin = [path hasSuffix:@"a"] ? a : b;
        BrowserPage *opener = openPage([a stringByAppendingString:@"/one"]);
        if (path.length > 1) go(opener, [b stringByAppendingString:@"/one"]);
        WKWebViewConfiguration *config = [((WKWebView *)opener.view).configuration copy];
        uint64_t load = opener.load + 1000;
        linkPending = config;
        linkPendingOpener = opener;
        page_open(load, load, "");
        BrowserPage *child = pages[@(load)];
        page_close(opener.load);
        NSString *address = [origin stringByAppendingString:@"/one"];
        [(WKWebView *)child.view loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:address]]];
        settle(child, address);
        check(releasable(child) == [path isEqual:@"a"], [@"a pop-up is released only if its opener saw just that origin: " stringByAppendingString:path]);
    }
}

int main(int argc, char **argv) {
 @autoreleasepool {
    alarm(60);
    setlinebuf(stdout);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    report = ignoreReport;
    pages = [NSMutableDictionary dictionary];
    windows = [NSMutableDictionary dictionary];
    pageZoomDirectory = @"/nonexistent";  // Levels stay in memory.
    ShellUsePreferences([NSMutableDictionary dictionary]);
    NSString *passive = [NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:nil];
    assert(argc == 4 && passive.length);
    passiveScript = [[WKUserScript alloc] initWithSource:passive injectionTime:WKUserScriptInjectionTimeAtDocumentStart
        forMainFrameOnly:YES inContentWorld:WKContentWorld.defaultClientWorld];
    youtubeScript = [[WKUserScript alloc] initWithSource:@"" injectionTime:WKUserScriptInjectionTimeAtDocumentStart
        forMainFrameOnly:YES inContentWorld:WKContentWorld.defaultClientWorld];
    NSString *a = [NSString stringWithFormat:@"https://127.0.0.1:%s", argv[2]];
    NSString *b = [NSString stringWithFormat:@"https://127.0.0.1:%s", argv[3]];
    NSString *local = [NSString stringWithFormat:@"https://localhost:%s", argv[3]];
    ordinary(a);
    origins(a, b);
    origins(a, local);  // Another site, so WebKit changes process.
    submissions(a, local);
    popups(a, b);
    if (failures) return 1;
    puts("Release checks passed");
 }
    return 0;
}
