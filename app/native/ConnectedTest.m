// Site icons, the Back/Forward menus, PDF titles and clearing as Browser.m
// connects them, on pages opened through page_open against a loopback server.
// The rules of each part have their own tests (SiteIconsTest, HistoryListTest).
// Built and run by app/tests/connected.rs: ConnectedTest PASSIVE_JS PORT
#import "Browser.m"
#include <assert.h>
#include <stdatomic.h>

static void waitUntil(NSString *what, BOOL (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:8];
    while (!ready() && end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    if (!ready()) { fprintf(stderr, "Timed out: %s\n", what.UTF8String); exit(1); }
}
static NSUInteger failures;
static void check(BOOL right, NSString *what) {
    if (right) return;
    failures++;
    fprintf(stderr, "Failed: %s\n", what.UTF8String);
}
static NSString *base;
static NSString *at(NSString *path) { return [base stringByAppendingString:path]; }
static NSArray<NSString *> *requests(void) {
    NSString *log = [NSString stringWithContentsOfURL:[NSURL URLWithString:at(@"/log")] encoding:NSUTF8StringEncoding error:nil];
    return [log componentsSeparatedByString:@"\n"];
}

static NSString *lastTitle;
static void recordReport(uint64_t tab, uint64_t load, const char *url, const char *title, bool failed, bool visit) { lastTitle = @(title); }
static NSString *lastCommand;
static void recordCommand(const char *line) { lastCommand = @(line); }
static atomic_int asked;
static bool blockTracker(const char *url, const char *page) {
    asked++;
    return strstr(url, "/blocked.png") || strstr(url, "/favicon.ico");
}

static BrowserPage *page;
static WKWebView *web(void) { return (WKWebView *)page.view; }
static void arrive(NSString *path) {
    waitUntil(path, ^BOOL {
        return page.finished && !web().loading && !page.errorPage && [web().URL.absoluteString isEqual:at(path)];
    });
}
static void go(NSString *path) {
    page.finished = NO;
    [page loadTyped:[NSURL URLWithString:at(path)] fallback:nil];
    arrive(path);
}
static NSImage *icon(NSString *path) { return SiteIconForAddress(at(path)); }
static NSArray<NSString *> *listed(ShellView *shell, BOOL forward) {
    NSMutableArray *titles = [NSMutableArray array];
    for (NSMenuItem *item in [shell historyMenuForward:forward].itemArray)
        if (item.action == @selector(openHistoryEntry:)) [titles addObject:item.title];
    return titles;
}
// Chooses a menu item and does what the coordinator does with its command.
static void choose(ShellView *shell, BOOL forward, NSUInteger index) {
    NSMenuItem *item = [shell historyMenuForward:forward].itemArray[index];
    page.finished = NO;
    [NSApp sendAction:item.action to:item.target from:item];
    NSArray *parts = [lastCommand componentsSeparatedByString:@"\t"];
    check(parts.count == 4 && [parts[0] isEqual:@"go"] && [parts[1] isEqual:@"7"] && [parts[2] isEqual:@"1"], @"the go command");
    page_jump(page.load, [parts.lastObject longLongValue]);
}

static void icons(void) {
    go(@"/one");
    waitUntil(@"the icon", ^BOOL { return icon(@"/one") != nil; });
    go(@"/one?again");  // Sends the cookie, so the server would notice one.
    NSArray *log = requests();
    check([log containsObject:@"/one?again cookie"], @"pages send cookies");
    check([log containsObject:@"/one.png"] && ![log containsObject:@"/one.png cookie"], @"icons send none");
    for (NSString *line in log)
        check(![line hasPrefix:@"/unvisited"] && ![line hasPrefix:@"/frame.png"], @"only the visited page's icon is fetched");
    check(ShellSiteIcon(at(@"/one")) == icon(@"/one"), @"the shell shows it");
    check(asked > 0, @"the filter was asked");

    SiteIconsForget(nil);
    int before = asked;
    go(@"/blocked");
    waitUntil(@"the filter", ^BOOL { return asked >= before + 1; });
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.3, false);
    for (NSString *line in requests()) check(![line hasPrefix:@"/blocked.png"], @"a blocked icon is not fetched");
    check(!icon(@"/blocked"), @"a blocked icon is not shown");
}

static void titles(void) {
    go(@"/pdf/named");
    check([lastTitle isEqual:@"Lecture notes.pdf"], [@"the name the server sent, not " stringByAppendingString:lastTitle]);
    go(@"/pdf/week%201.pdf");
    check([lastTitle isEqual:@"week 1.pdf"], [@"the name in the address, not " stringByAppendingString:lastTitle]);
    go(@"/untitled.pdf");
    check([lastTitle isEqual:@"127.0.0.1"], [@"a page that is not a PDF, not " stringByAppendingString:lastTitle]);
    go(@"/one");
    check([lastTitle isEqual:@"one"], @"a page's own title");
    page.finished = NO;
    page_control(page.load, -1);
    arrive(@"/untitled.pdf");
    page.finished = NO;
    page_control(page.load, -1);
    arrive(@"/pdf/week%201.pdf");
    check([lastTitle isEqual:@"week 1.pdf"], [@"a PDF reached with Back, not " stringByAppendingString:lastTitle]);
}

static void menus(ShellView *shell) {
    go(@"/one"); go(@"/two"); go(@"/three");
    NSArray *back = listed(shell, NO);
    check(back.count > 2 && [back[0] isEqual:@"two"] && [back[1] isEqual:@"one"], [@"Back lists " stringByAppendingString:back.description]);
    check(!listed(shell, YES).count, @"nothing ahead");
    choose(shell, NO, 1);
    arrive(@"/one");
    check([listed(shell, YES) isEqual:(@[@"two", @"three"])], @"Forward lists the nearest first");
    choose(shell, YES, 1);
    arrive(@"/three");
    waitUntil(@"the icon of a page reached with Forward", ^BOOL { return icon(@"/three") != nil; });

    // An error page covers the last page, which Back returns to.
    int closed = fixtureListen(0);
    NSString *refused = [NSString stringWithFormat:@"http://127.0.0.1:%u/", fixturePort(closed)];
    close(closed);
    [page loadTyped:[NSURL URLWithString:refused] fallback:nil];
    waitUntil(@"the error page", ^BOOL { return page.errorPage != nil; });
    check([listed(shell, NO).firstObject isEqual:@"three"], @"the covered page is first");
    choose(shell, NO, 0);
    check(!page.errorPage && [web().URL.absoluteString isEqual:at(@"/three")], @"back to the covered page");
}

static void clearing(ShellView *shell) {
    web_invalidate_history(0, NULL, at(@"/two").UTF8String);
    check([listed(shell, NO).firstObject isEqual:@"one"], @"a deleted visit is not listed");
    double now = NSDate.date.timeIntervalSince1970;
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    go(@"/four"); go(@"/five");
    web_invalidate_history(now, NULL, NULL);
    check([listed(shell, NO).firstObject isEqual:@"three"], @"only the cleared time is hidden");
    web_invalidate_history(0, "other.example", NULL);
    check(listed(shell, NO).count > 1, @"another site keeps its entries");
    web_invalidate_history(0, "127.0.0.1", NULL);
    check(!listed(shell, NO).count && web().canGoBack, @"a deleted site is not listed, and Back still works");
    go(@"/six"); go(@"/seven");
    check(listed(shell, NO).count == 1, @"new visits are listed again");
    web_invalidate_history(-INFINITY, NULL, NULL);
    check(!listed(shell, NO).count, @"clearing everything hides everything");

    waitUntil(@"the last icon", ^BOOL { return icon(@"/seven") != nil; });
    forgetSite(@"other.example");
    check(icon(@"/seven") != nil, @"another site keeps its icon");
    forgetSite(@"127.0.0.1");
    check(!icon(@"/seven") && ShellSiteIcon(at(@"/seven")).template, @"a deleted site shows the globe");
}

// A missing icon is asked for again only by a reload that ignores the cache.
static void retrying(void) {
    __block NSUInteger tries = 0;
    void (^count)(void) = ^{ for (NSString *line in requests()) if ([line isEqual:@"/late.png"]) tries++; };
    SiteIconsForget(nil);
    requests();
    go(@"/late");
    waitUntil(@"the first try", ^BOOL { count(); return tries == 1; });
    go(@"/late?again");
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.3, false);
    count();
    check(tries == 1 && !icon(@"/late"), @"no second try");
    page.finished = NO;
    page_control(page.load, 2);
    arrive(@"/late?again");
    waitUntil(@"the icon after a reload", ^BOOL { return icon(@"/late") != nil; });
}

static void timing(ShellView *shell) {
    BOOL (^has)(NSString *) = ^BOOL(NSString *title) { return [listed(shell, NO) containsObject:title]; };
    void (^begin)(NSString *) = ^(NSString *path) {
        [page loadTyped:[NSURL URLWithString:at(path)] fallback:nil];
        waitUntil(path, ^BOOL { return page.committed && [web().backForwardList.currentItem.URL.absoluteString isEqual:at(path)]; });
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.2, false);
    };
    // Left before it finished: its visit counts from when it appeared.
    begin(@"/stuck");
    [web() stopLoading];
    double after = NSDate.date.timeIntervalSince1970;
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    go(@"/eight");
    web_invalidate_history(after, NULL, NULL);
    go(@"/nine");
    check([listed(shell, NO).firstObject hasPrefix:@"stuck"] || has(@"stuck"), @"an older unfinished visit stays listed");
    // The library records a visit when the page finishes, so that time counts.
    page.finished = NO;
    begin(@"/pause");
    double during = NSDate.date.timeIntervalSince1970;
    check(!page.finished, @"the page is still loading");
    arrive(@"/pause");
    web_invalidate_history(during, NULL, NULL);
    go(@"/ten");
    check(!has(@"pause") && has(@"nine"), @"a visit that finished in the cleared time is hidden");
}

int main(int argc, char **argv) {
 @autoreleasepool {
    alarm(60);
    setlinebuf(stdout);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    report = recordReport;
    pages = [NSMutableDictionary dictionary];
    windows = [NSMutableDictionary dictionary];
    pageZoomDirectory = @"/nonexistent";  // Levels stay in memory.
    ShellUsePreferences([NSMutableDictionary dictionary]);
    ShellSetCommandSink(recordCommand);
    NSString *passive = [NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:nil];
    assert(argc == 3 && passive.length);
    passiveScript = [[WKUserScript alloc] initWithSource:passive injectionTime:WKUserScriptInjectionTimeAtDocumentStart
        forMainFrameOnly:YES inContentWorld:WKContentWorld.defaultClientWorld];
    youtubeScript = [[WKUserScript alloc] initWithSource:@"" injectionTime:WKUserScriptInjectionTimeAtDocumentStart
        forMainFrameOnly:YES inContentWorld:WKContentWorld.defaultClientWorld];
    base = [NSString stringWithFormat:@"http://127.0.0.1:%s", argv[2]];
    SiteIconsConfigure(nil, blockTracker, mediaHintWorld());
    ShellSetSiteIconSource(iconForShell);
    smoke = true;  // Picks a data store in memory.
    page_open(1, 1, at(@"/start").UTF8String);
    smoke = false;
    page = pages[@1];
    arrive(@"/start");
    ShellView *shell = [[ShellView alloc] initWithFrame:NSMakeRect(0, 0, 900, 600)];
    shell.wid = @"7";
    shell.selected = @"1";
    bindNavigation(shell, page);
    icons();
    titles();
    menus(shell);
    clearing(shell);
    retrying();
    timing(shell);
    if (failures) return 1;
    puts("Connected feature checks passed");
 }
    return 0;
}
