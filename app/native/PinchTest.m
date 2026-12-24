// Pinch and smart zoom on pages opened through page_open, against real WebKit
// and PDFKit views: the pointer anchor, the 100–300 % range, Actual Size,
// navigation, history swipes, Find, clicks, tab switches, unloading, error
// pages and PDFs. Gestures are synthetic events handed straight to the view;
// nothing is posted to the system. Simulated pages in a non-persistent data
// store, zoom levels in memory. Built and run by app/tests/pinch.rs.
#import "Browser.m"
#include <assert.h>

// AppKit has no public constructor for magnify events. WebKit and PDFKit read
// only these properties.
@interface PinchEvent : NSEvent
@property NSEventType kind;
@property NSEventPhase step;
@property CGFloat amount;
@property NSPoint at;
@property(weak) NSWindow *target;
@property NSTimeInterval when;
@end
@implementation PinchEvent
- (NSEventType)type { return self.kind; }
- (NSEventPhase)phase { return self.step; }
- (NSEventPhase)momentumPhase { return NSEventPhaseNone; }
- (CGFloat)magnification { return self.amount; }
- (NSPoint)locationInWindow { return self.at; }
- (NSWindow *)window { return self.target; }
- (NSInteger)windowNumber { return self.target.windowNumber; }
- (NSTimeInterval)timestamp { return self.when; }
- (NSEventModifierFlags)modifierFlags { return 0; }
@end

static NSWindow *window;
static ShellView *shell;

static void spin(NSTimeInterval seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) {
        NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]
                                           inMode:NSDefaultRunLoopMode dequeue:YES];
        if (e) [NSApp sendEvent:e];
    }
}
static void waitUntil(NSString *what, BOOL (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:8];
    while (!ready() && end.timeIntervalSinceNow > 0) spin(0.02);
    if (!ready()) { fprintf(stderr, "Timed out: %s\n", what.UTF8String); exit(1); }
}
static id js(WKWebView *web, NSString *source) {
    __block id result = nil;
    __block BOOL done = NO;
    [web evaluateJavaScript:source completionHandler:^(id value, NSError *error) {
        if (error) NSLog(@"%@", error);
        assert(!error); result = value; done = YES;
    }];
    waitUntil(source, ^BOOL { return done; });
    return result;
}
static double number(WKWebView *web, NSString *source) { return [js(web, source) doubleValue]; }

// at is in the view's coordinates, from the top left.
static PinchEvent *gesture(NSView *view, NSEventType type, NSEventPhase phase, CGFloat amount, NSPoint at) {
    PinchEvent *e = [PinchEvent new];
    e.kind = type; e.step = phase; e.amount = amount; e.target = view.window;
    e.at = [view convertPoint:view.flipped ? at : NSMakePoint(at.x, NSHeight(view.bounds) - at.y) toView:nil];
    e.when = NSProcessInfo.processInfo.systemUptime;
    return e;
}
static void pinch(NSView *view, CGFloat step, int count, NSPoint at) {
    [view magnifyWithEvent:gesture(view, NSEventTypeMagnify, NSEventPhaseBegan, 0, at)];
    spin(0.1);
    for (int i = 0; i < count; i++) {
        [view magnifyWithEvent:gesture(view, NSEventTypeMagnify, NSEventPhaseChanged, step, at)];
        spin(0.01);
    }
    [view magnifyWithEvent:gesture(view, NSEventTypeMagnify, NSEventPhaseEnded, 0, at)];
    spin(0.4);
}
static BOOL near(double a, double b, double within) { return fabs(a - b) <= within; }

static void ignoreReport(uint64_t tab, uint64_t load, const char *url, const char *title, bool failed, bool visit) {}

static void load(BrowserPage *page, NSString *url, NSString *html) {
    page.finished = NO;
    [(WKWebView *)page.view loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:url]] responseHTMLString:html];
    waitUntil(url, ^BOOL { return page.finished && !((WKWebView *)page.view).loading; });
}
// Through the app's own page_open. smoke picks the non-persistent data store.
static BrowserPage *openPage(uint64_t load) {
    smoke = true;
    page_open(load, load, "https://reader.invalid/read");
    smoke = false;
    BrowserPage *page = pages[@(load)];
    waitUntil(@"page_open", ^BOOL { return page.finished; });
    return page;
}
static void show(BrowserPage *page) {
    for (NSView *view in shell.content.subviews.copy) [view removeFromSuperview];
    page.view.frame = shell.content.bounds;
    [shell.content addSubview:page.view];
    page.generation++;
    PageZoomRefresh(page);
    spin(0.1);
}
// A long page of result blocks, like a search results page.
static NSString *results(void) {
    NSMutableString *html = [@"<!doctype html><title>Results</title><style>body{margin:0;font:14px sans-serif}"
        "a{display:block;width:300px;height:36px;margin:40px}</style><script>var hits=[],resizes=0;"
        "addEventListener('resize',()=>resizes++);"
        "addEventListener('click',e=>{hits.push(e.target.id);e.preventDefault()});"
        "addEventListener('contextmenu',e=>{hits.push('menu '+e.target.id);e.preventDefault()})</script>" mutableCopy];
    for (int i = 0; i < 80; i++) [html appendFormat:@"<a id=r%d href='https://a.example/r%d'>Synthetic result%dx</a>", i, i, i];
    return html;
}

static void checkPinch(BrowserPage *page, BrowserPage *other) {
    WKWebView *web = (WKWebView *)page.view, *peer = (WKWebView *)other.view;
    NSPoint at = NSMakePoint(200, 150);
    js(web, @"scrollTo(0,500)");
    double width = number(web, @"document.documentElement.clientWidth"), resizes = number(web, @"resizes");
    double wantX = number(web, @"scrollX") + at.x, wantY = number(web, @"scrollY") + at.y;
    pinch(web, 0.1, 6, at);
    double scale = web.magnification;
    assert(scale > 1.5 && scale < 2);
    // The page point under the pointer stays there, and nothing reflows.
    assert(near(number(web, @"visualViewport.pageLeft") + at.x / scale, wantX, 2));
    assert(near(number(web, @"visualViewport.pageTop") + at.y / scale, wantY, 2));
    assert(number(web, @"document.documentElement.clientWidth") == width && number(web, @"resizes") == resizes);
    // Separate from the site's level, which the menu shows.
    assert(web.pageZoom == 1.0 && PageZoomForHost(@"a.example") == 1.0 && shell.zoomPercent == 100 && peer.magnification == 1.0);
    PageCommandRun(@selector(zoomIn:), page);
    spin(0.2);
    assert(near(web.pageZoom, 1.1, .001) && near(web.magnification, scale, .001) && peer.magnification == 1.0);
    // Actual Size resets both, for this tab's pinch only.
    pinch(peer, 0.1, 3, at);
    double peerScale = peer.magnification;
    assert(peerScale > 1.1);
    PageCommandRun(@selector(zoomReset:), page);
    spin(0.2);
    assert(web.magnification == 1.0 && web.pageZoom == 1.0 && peer.pageZoom == 1.0 && peer.magnification == peerScale);
    assert(!PageCommandEnabled(@selector(zoomReset:), page));
    // A pinch alone also enables it.
    pinch(web, 0.1, 6, at);
    assert(web.pageZoom == 1.0 && PageCommandEnabled(@selector(zoomReset:), page));
    pinch(web, 0.3, 12, at);
    assert(near(web.magnification, 3, .001));
    pinch(web, -0.3, 20, at);
    assert(near(web.magnification, 1, .001) && !PageCommandEnabled(@selector(zoomReset:), page));
    puts("Pinch passed: pointer anchor, 100-300 %, Actual Size, separate from the site's level");
}

static void checkSmartZoom(BrowserPage *page) {
    WKWebView *web = (WKWebView *)page.view;
    js(web, @"scrollTo(0,0)");
    NSPoint at = NSMakePoint(150, 60);
    [web smartMagnifyWithEvent:gesture(web, NSEventTypeSmartMagnify, NSEventPhaseNone, 0, at)];
    waitUntil(@"smart zoom in", ^BOOL { return web.magnification > 1.5; });
    spin(0.5);
    [web smartMagnifyWithEvent:gesture(web, NSEventTypeSmartMagnify, NSEventPhaseNone, 0, at)];
    waitUntil(@"smart zoom out", ^BOOL { return near(web.magnification, 1, .001); });
    spin(0.5);
    puts("Smart zoom passed: in to the block and back out");
}

static void click(WKWebView *web, NSEventType down, NSEventType up, NSPoint at) {
    for (NSNumber *type in @[@(down), @(up)])
        [web.window sendEvent:[NSEvent mouseEventWithType:type.unsignedIntegerValue location:[web convertPoint:at toView:nil]
            modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:web.window.windowNumber
            context:nil eventNumber:0 clickCount:1 pressure:1]];
}
static void checkPageUse(BrowserPage *page, BrowserPage *other) {
    WKWebView *web = (WKWebView *)page.view;
    js(web, @"scrollTo(0,0)");
    pinch(web, 0.1, 8, NSMakePoint(200, 150));
    double scale = web.magnification;
    // r1 as drawn: its box in the page, seen through the magnified viewport.
    NSPoint r1 = NSMakePoint((150 - number(web, @"visualViewport.pageLeft")) * scale,
                             (134 - number(web, @"visualViewport.pageTop")) * scale);
    click(web, NSEventTypeLeftMouseDown, NSEventTypeLeftMouseUp, r1);
    click(web, NSEventTypeRightMouseDown, NSEventTypeRightMouseUp, r1);
    waitUntil(@"clicks", ^BOOL { return number(web, @"hits.length") >= 2; });
    assert([js(web, @"hits.join()") isEqual:@"r1,menu r1"]);

    // Find through the shell's handler, from a view panned past the matches on
    // both axes: the match is counted and scrolled into the magnified view,
    // which keeps its scale. (WebKit leaves a match alone once 32 px of it show.)
    js(web, @"scrollTo(400,0)");
    assert(number(web, @"visualViewport.pageLeft") > 340);
    bindFind(shell, web);
    __block NSInteger count = -1;
    shell.findHandler(@"result40x", 1, ^(NSInteger current, NSInteger total) { count = total; });
    waitUntil(@"find", ^BOOL { return count == 1; });
    waitUntil(@"find scrolled", ^BOOL { return number(web, @"scrollY") > 1000; });
    spin(0.3);
    assert(web.magnification == scale);
    // The selected match's rectangle in page coordinates, against the magnified viewport.
    NSArray *seen = js(web, @"(()=>{const r=getSelection().getRangeAt(0).getBoundingClientRect(),v=visualViewport;"
        "return [r.left+scrollX-v.pageLeft,r.top+scrollY-v.pageTop,v.width-(r.right+scrollX-v.pageLeft),v.height-(r.bottom+scrollY-v.pageTop)]})()");
    for (NSNumber *margin in seen) if (margin.doubleValue < -1.5) { NSLog(@"Find match outside the viewport: %@", seen); assert(0); }
    [shell closeFind];

    // Switching tabs keeps the pinch and the position in both directions.
    double x = number(web, @"scrollX"), y = number(web, @"scrollY");
    show(other);
    spin(0.3);
    show(page);
    assert(web.magnification == scale && near(number(web, @"scrollX"), x, 1) && near(number(web, @"scrollY"), y, 1));
    puts("Links, the page menu, Find and tab switches passed on a pinched page");
}

static void checkUnload(BrowserPage *page, BrowserPage *other) {
    WKWebView *web = (WKWebView *)page.view;
    show(other);
    page.unsafeNavigation = NO;
    page.address = web.URL.absoluteString;
    // canProbe also needs the network, which only the app's monitor reports.
    networkDown = NO;
    assert(web.magnification > 1 && !canProbe(page, page.generation));
    web.magnification = 1;
    spin(0.2);
    assert(canProbe(page, page.generation));
    show(page);
    puts("A pinched background page stays loaded");
}

static void checkPinchNavigation(BrowserPage *page) {
    WKWebView *web = (WKWebView *)page.view;
    load(page, @"https://a.example/first", results());
    js(web, @"scrollTo(0,700)");
    pinch(web, 0.1, 6, NSMakePoint(400, 300));
    double scale = web.magnification, y = number(web, @"scrollY");
    assert(scale > 1.5);
    js(web, @"history.replaceState(null,'','/first#part')");   // The same document.
    spin(0.2);
    assert(web.magnification == scale);
    load(page, @"https://a.example/second", results());
    assert(web.magnification == 1.0 && number(web, @"scrollY") == 0);
    [web goBack];
    waitUntil(@"back", ^BOOL { return [web.URL.path isEqual:@"/first"] && near(web.magnification, scale, .001); });
    waitUntil(@"position after back", ^BOOL { return near(number(web, @"scrollY"), y, 2); });
    // Another site, in another web process.
    load(page, @"https://b.example/", results());
    assert(web.magnification == 1.0);
    puts("Navigation passed: a new page starts at 100 %, Back restores the pinch");
}

// WebKit hands a swipe to AppKit's tracker, which reads the event queue. This
// stands in for a finished swipe and counts them.
static NSUInteger swipes;
static void finishSwipe(NSEvent *event, SEL cmd, NSEventSwipeTrackingOptions options, CGFloat min, CGFloat max,
                        void (^handler)(CGFloat, NSEventPhase, BOOL, BOOL *)) {
    CGFloat sign = event.scrollingDeltaX > 0 ? 1 : -1;
    swipes++;
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL stop = NO;
        handler(0.4 * sign, NSEventPhaseChanged, NO, &stop);
        handler(sign, NSEventPhaseEnded, NO, &stop);
        handler(sign, NSEventPhaseNone, YES, &stop);
    });
}
static BOOL swipesOn(id self, SEL cmd) { return YES; }
static void wheel(WKWebView *web, int dx, CGScrollPhase phase) {
    CGEventRef ref = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, 0, dx);
    CGEventSetIntegerValueField(ref, kCGScrollWheelEventIsContinuous, 1);
    CGEventSetIntegerValueField(ref, kCGScrollWheelEventScrollPhase, phase);
    CGEventSetTimestamp(ref, clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
    // Without a window AppKit reports the screen location as the window's.
    CGEventSetLocation(ref, CGPointMake(400, NSMaxY(NSScreen.screens.firstObject.frame) - 300));
    [web scrollWheel:[NSEvent eventWithCGEvent:ref]];
    CFRelease(ref);
    spin(0.016);
}
static void swipe(WKWebView *web, int dx) {
    wheel(web, 0, kCGScrollPhaseMayBegin);
    wheel(web, dx, kCGScrollPhaseBegan);
    spin(0.1);
    for (int i = 0; i < 12; i++) wheel(web, dx, kCGScrollPhaseChanged);
    wheel(web, 0, kCGScrollPhaseEnded);
    spin(0.6);
}
static void checkSwipes(BrowserPage *page) {
    WKWebView *web = (WKWebView *)page.view;
    method_setImplementation(class_getInstanceMethod(NSEvent.class,
        @selector(trackSwipeEventWithOptions:dampenAmountThresholdMin:max:usingHandler:)), (IMP)finishSwipe);
    method_setImplementation(class_getClassMethod(NSEvent.class, @selector(isSwipeTrackingFromScrollEventsEnabled)), (IMP)swipesOn);
    load(page, @"https://a.example/one", results());
    load(page, @"https://a.example/two", results());
    // At 100 % the page cannot scroll sideways: a swipe goes Back, then Forward.
    swipe(web, 20);
    waitUntil(@"swipe back", ^BOOL { return [web.URL.path isEqual:@"/one"]; });
    swipe(web, -20);
    waitUntil(@"swipe forward", ^BOOL { return [web.URL.path isEqual:@"/two"]; });
    assert(swipes == 2);
    // Pinched, the same swipe scrolls sideways until the page is at its edge.
    pinch(web, 0.1, 8, NSMakePoint(400, 300));
    double x = number(web, @"scrollX");
    assert(x > 150);
    swipe(web, 20);
    assert(swipes == 2 && number(web, @"scrollX") < x - 50 && [web.URL.path isEqual:@"/two"]);
    for (int i = 0; i < 5 && number(web, @"scrollX") > 0; i++) swipe(web, 20);
    assert(swipes == 2 && number(web, @"scrollX") == 0 && [web.URL.path isEqual:@"/two"] && web.magnification > 1.5);
    swipe(web, 20);
    waitUntil(@"swipe back at the edge", ^BOOL { return [web.URL.path isEqual:@"/one"]; });
    assert(swipes == 3);
    puts("Swipes passed: a pinched page scrolls sideways first and goes Back at its edge");
}

static void checkErrorPage(BrowserPage *page) {
    WKWebView *web = (WKWebView *)page.view;
    double before = web.magnification;
    [page showError:ErrorPageForCrash(web.URL)];
    pinch(page.errorPage, 0.1, 6, NSMakePoint(200, 150));
    [page.errorPage smartMagnifyWithEvent:gesture(page.errorPage, NSEventTypeSmartMagnify, NSEventPhaseNone, 0, NSMakePoint(200, 150))];
    spin(0.5);
    assert(web.magnification == before && !PageCommandEnabled(@selector(zoomReset:), page));
    [page hideError];
    puts("A pinch on an error page leaves the page underneath alone");
}

static NSData *syntheticPDF(void) {
    NSView *paper = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 900)];
    return [paper dataWithPDFInsideRect:paper.bounds];
}
static void checkLocalPDF(void) {
    PDFView *pdf = [[PDFView alloc] initWithFrame:shell.content.bounds];
    pdf.document = [[PDFDocument alloc] initWithData:syntheticPDF()];
    pdf.autoScales = YES;
    BrowserPage *page = [BrowserPage new];
    page.view = pdf; page.load = 50; pages[@50] = page;
    show(page);
    [pdf layoutDocumentView];
    PageZoomRefresh(page);
    double fit = pdf.scaleFactor;
    NSView *hit = [pdf hitTest:NSMakePoint(NSMidX(pdf.frame), NSMidY(pdf.frame))];
    pinch(hit, 0.1, 5, NSMakePoint(NSMidX(hit.bounds), NSMidY(hit.bounds)));
    assert(pdf.scaleFactor > fit * 1.3 && !pdf.autoScales && shell.zoomPercent == lround(pdf.scaleFactor * 100));
    double pinched = pdf.scaleFactor;
    PageCommandRun(@selector(zoomIn:), page);
    assert(near(pdf.scaleFactor, PageZoomStep(pinched, 1), .001) && shell.zoomPercent == lround(pdf.scaleFactor * 100));
    PageCommandRun(@selector(zoomReset:), page);
    assert(pdf.autoScales && near(pdf.scaleFactor, fit, .01) && shell.zoomPercent == lround(fit * 100));
    [pages removeObjectForKey:@50];
    puts("Local PDF pinch passed, menu level included");
}
// A PDF that WebKit shows keeps its fitted or pinched scale to itself.
static void checkWebPDF(BrowserPage *page, BrowserPage *other) {
    WKWebView *web = (WKWebView *)page.view, *peer = (WKWebView *)other.view;
    show(page);
    load(other, @"https://a.example/page", results());
    PageCommandRun(@selector(zoomReset:), other);
    page.finished = NO;
    [web loadData:syntheticPDF() MIMEType:@"application/pdf" characterEncodingName:@"" baseURL:[NSURL URLWithString:@"https://a.example/x.pdf"]];
    waitUntil(@"web PDF", ^BOOL { return page.finished && PageIsWebPDF(page) && web.pageZoom > 1.2; });
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(zoomIn:) keyEquivalent:@""];
    PageCommandValidate(item, page);
    assert(shell.zoomPercent == lround(web.pageZoom * 100));
    double fit = web.pageZoom;
    PageCommandRun(@selector(zoomIn:), page);
    spin(0.3);
    assert(near(web.pageZoom, PageZoomStep(fit, 1), .001) && peer.pageZoom == 1.0 && PageZoomForHost(@"a.example") == 1.0);
    pinch(web, 0.1, 3, NSMakePoint(200, 150));
    PageCommandValidate(item, page);
    assert(web.pageZoom > fit && shell.zoomPercent == lround(web.pageZoom * 100));
    // Zooming a page on the site leaves the open PDF alone.
    double scale = web.pageZoom;
    PageCommandRun(@selector(zoomIn:), other);
    spin(0.2);
    assert(near(peer.pageZoom, 1.1, .001) && near(web.pageZoom, scale, .001));
    load(page, @"https://a.example/after", results());
    waitUntil(@"page after a PDF", ^BOOL { return !PageIsWebPDF(page); });
    assert(near(web.pageZoom, 1.1, .001) && web.magnification == 1.0);
    PageCommandRun(@selector(zoomReset:), page);
    puts("Web PDF zoom passed: not saved as the site's level");
}

int main(void) {
 @autoreleasepool {
    alarm(60);
    setlinebuf(stdout);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [NSApp finishLaunching];
    report = ignoreReport;
    pages = [NSMutableDictionary dictionary];
    windows = [NSMutableDictionary dictionary];
    pageZoomDirectory = @"/nonexistent";   // Levels stay in memory.
    ShellUsePreferences([NSMutableDictionary dictionary]);
    passiveScript = youtubeScript = [[WKUserScript alloc] initWithSource:@"" injectionTime:WKUserScriptInjectionTimeAtDocumentStart
        forMainFrameOnly:YES inContentWorld:WKContentWorld.defaultClientWorld];
    window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 700)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    shell = [[ShellView alloc] initWithFrame:window.contentView.bounds];
    window.contentView = shell;
    [shell apply:@[@"S", @"1", @"10", @"10|52|687474703a2f2f61||||0"]];
    [shell layoutSubtreeIfNeeded];
    [window orderFrontRegardless];
    BrowserPage *page = openPage(10), *other = openPage(20);
    assert(everyWebViewSwipes());
    load(page, @"https://a.example/results", results());
    load(other, @"https://a.example/other", results());
    show(other);
    show(page);

    checkPinch(page, other);
    checkSmartZoom(page);
    checkPageUse(page, other);
    checkUnload(page, other);
    checkPinchNavigation(page);
    checkSwipes(page);
    checkErrorPage(page);
    checkLocalPDF();
    checkWebPDF(page, other);
    puts("Pinch checks passed");
 }
    return 0;
}
