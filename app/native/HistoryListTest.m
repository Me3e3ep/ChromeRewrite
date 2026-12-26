// The Back/Forward list (HistoryList.h) against WebKit's own list, and titles
// for pages without one (PageTitle.h). Pages come from a scheme served in this
// process, so Back loads them again without a network. Built and run by
// app/tests/history_list.rs.
#import <AppKit/AppKit.h>
#import "HistoryList.h"
#include <assert.h>

static void waitUntil(const char *what, BOOL (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!ready() && end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    if (!ready()) { fprintf(stderr, "Timed out: %s\n", what); abort(); }
}
@interface Finish : NSObject <WKNavigationDelegate>
@property NSUInteger count;
@end
@implementation Finish
- (void)webView:(WKWebView *)web didCommitNavigation:(WKNavigation *)navigation { HistoryListVisited(web); }
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation { HistoryListVisited(web); self.count++; }
@end
static NSMutableDictionary<NSString *, NSString *> *names;  // address → title
@interface Pages : NSObject <WKURLSchemeHandler>
@end
@implementation Pages
- (void)webView:(WKWebView *)web startURLSchemeTask:(id<WKURLSchemeTask>)task {
    NSString *html = [NSString stringWithFormat:@"<!doctype html><title>%@</title>x", names[task.request.URL.absoluteString] ?: @""];
    NSData *data = [html dataUsingEncoding:NSUTF8StringEncoding];
    [task didReceiveResponse:[[NSURLResponse alloc] initWithURL:task.request.URL MIMEType:@"text/html" expectedContentLength:data.length textEncodingName:@"utf-8"]];
    [task didReceiveData:data];
    [task didFinish];
}
- (void)webView:(WKWebView *)web stopURLSchemeTask:(id<WKURLSchemeTask>)task {}
@end
static Finish *finish;
static WKWebView *newView(void) {
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    [config setURLSchemeHandler:[Pages new] forURLScheme:@"fixture"];
    WKWebView *web = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300) configuration:config];
    web.navigationDelegate = finish;
    return web;
}
static void settle(WKWebView *web, void (^act)(void)) {
    NSUInteger before = finish.count;
    act();
    waitUntil("page", ^BOOL{ return finish.count > before && !web.loading; });
}
static void visit(WKWebView *web, NSString *address, NSString *title) {
    if (!names) names = [NSMutableDictionary dictionary];
    names[[address componentsSeparatedByString:@"#"].firstObject] = names[address] = title;
    settle(web, ^{ [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:address]]]; });
}
static NSArray<NSString *> *titles(WKWebView *web, BOOL forward) { return [HistoryListEntries(web, forward, NO) valueForKey:@"title"]; }

static void naming(void) {
    struct { NSString *url, *disposition, *want; } table[] = {
        {@"https://a.example/x/Lecture%201%20%E2%80%93%20Notes.pdf?v=2#page=3", nil, @"Lecture 1 – Notes.pdf"},
        {@"https://a.example/x/file.pdf", @"Week 3.pdf", @"Week 3.pdf"},
        {@"https://a.example/x/file.pdf", @" \u200B ", @"file.pdf"},
        {@"https://a.example/get?file=a.pdf", nil, @"get"},
        {@"https://a.example/a%2Fb.pdf", nil, @"a/b.pdf"},          // Split first, then decoded, as in Chrome.
        {@"https://a.example/bad%E0%A4.pdf", nil, @"bad%E0%A4.pdf"},  // Not UTF-8: left encoded, as in Chrome.
        {@"https://a.example/%E2%80%AEfdp.exe", nil, @"fdp.exe"},     // Right-to-left override.
        {@"https://a.example/a%00b%0Ac%09%0Dd.pdf", nil, @"a b c d.pdf"},
        {@"https://a.example/%E2%81%A6a%E2%81%A9%EF%BB%BF%E2%80%8B.pdf", nil, @"a.pdf"},
        {@"https://a.example/%D9%85%DB%8C%E2%80%8C%D8%AE.pdf", nil, @"می‌خ.pdf"},  // The joiner stays.
        {@"https://a.example/", nil, nil}, {@"https://a.example", nil, nil}, {@"https://a.example/x/%20%0A", nil, nil},
    };
    for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
        NSString *got = PageTitleForPDF([NSURL URLWithString:table[i].url], table[i].disposition);
        if (got != table[i].want && ![got isEqual:table[i].want]) { fprintf(stderr, "title %zu: %s\n", i, got.UTF8String); exit(1); }
    }
    // Long names keep their extension, and no character is cut in half.
    NSString *family = @"👨‍👩‍👧‍👦", *many = [@"" stringByPaddingToLength:family.length * 400 withString:family startingAtIndex:0];
    for (NSString *body in @[[@"" stringByPaddingToLength:100000 withString:@"long name " startingAtIndex:0], many]) {
        NSString *name = PageTitleForPDF([NSURL URLWithString:@"https://a.example/x"], [body stringByAppendingString:@"END.pdf"]);
        assert(name.length <= PageTitleMaxLength && name.length > 150 && [name containsString:@"…"] && name.UTF8String);
    }
    assert([PageTitleShorten([many stringByAppendingString:@"END.pdf"], 200) hasSuffix:@"END.pdf"]);
    unichar lone[] = {'a', 0xD800, 'b', 0xDC00};
    assert([PageTitleClean([NSString stringWithCharacters:lone length:4], YES) isEqual:@"a\uFFFDb\uFFFD"]);
    assert([PageTitleForAddress([NSURL URLWithString:@"http://user:secret@a.example/"]) isEqual:@"a.example"]);
    assert([PageTitleForAddress([NSURL URLWithString:@"https://a.example/p?q=1"]) isEqual:@"https://a.example/p?q=1"]);
}

static void listing(void) {
    WKWebView *web = newView();
    for (int i = 0; i < 16; i++) visit(web, [NSString stringWithFormat:@"fixture://site%d.example/%d", i, i], [NSString stringWithFormat:@"Page %d", i]);
    NSArray *back = titles(web, NO);
    assert(back.count == 12 && [back[0] isEqual:@"Page 14"] && [back[11] isEqual:@"Page 3"] && !titles(web, YES).count);
    // Behind an error page the committed page comes first. WebKit fills in the
    // current entry's title a moment after the load finishes.
    waitUntil("title of the current entry", ^BOOL{ return [HistoryListEntries(web, NO, YES)[0].title isEqual:@"Page 15"]; });
    assert(HistoryListEntries(web, NO, YES).count == 12);

    // A jump goes to that entry, and everything between moves to Forward.
    HistoryEntry *ten = HistoryListEntries(web, NO, NO)[4];
    assert([ten.title isEqual:@"Page 10"] && [ten.address isEqual:@"fixture://site10.example/10"]);
    settle(web, ^{ assert(HistoryListJump(web, ten.identifier)); });
    assert([web.URL.absoluteString isEqual:ten.address]);
    assert([titles(web, YES) isEqual:(@[@"Page 11", @"Page 12", @"Page 13", @"Page 14", @"Page 15"])] && [titles(web, NO)[0] isEqual:@"Page 9"]);

    // Entries keep their identity: a stale menu cannot reach another page.
    assert(!HistoryListJump(web, ten.identifier));  // Already there.
    HistoryEntry *last = HistoryListEntries(web, YES, NO)[4];
    visit(web, @"fixture://new.example/", @"New");    // Drops the Forward entries.
    assert(!titles(web, YES).count && !HistoryListJump(web, last.identifier) && !HistoryListJump(web, 0) && !HistoryListJump(web, UINT64_MAX));
    WKWebView *other = newView();
    visit(other, @"fixture://other.example/a", @"A");
    visit(other, @"fixture://other.example/b", @"B");
    assert(!HistoryListJump(web, HistoryListEntries(other, NO, NO)[0].identifier));

    // Titles for pages without one. Credentials never show.
    visit(other, @"fixture://u:p@other.example/x/My%20Notes.pdf", @"");
    visit(other, @"fixture://u:p@other.example/path", @"");
    visit(other, @"fixture://other.example/c", @"Line\nbreak");
    visit(other, @"fixture://other.example/d", @"D");
    NSArray<HistoryEntry *> *entries = HistoryListEntries(other, NO, NO);
    assert([entries[0].title isEqual:@"Line break"]);
    assert([entries[1].title isEqual:@"fixture://other.example/path"] && [entries[1].address isEqual:@"fixture://other.example/path"]);
    assert([entries[2].title isEqual:@"My Notes.pdf"]);
    assert(!HistoryListEntries(nil, NO, NO).count);
}

static void clearing(void) {
    WKWebView *web = newView();
    visit(web, @"fixture://old.example/1", @"Old");
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    NSDate *since = NSDate.date;
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    visit(web, @"fixture://sub.gone.example/2", @"Gone");
    visit(web, @"fixture://keep.example/3?q=1#f", @"Keep");
    visit(web, @"fixture://notgone.example/4", @"Near");
    visit(web, @"fixture://last.example/5", @"Last");
    uint64_t gone = HistoryListEntries(web, NO, NO)[2].identifier;

    HistoryListClearSite(web, @"Gone.example");
    assert([titles(web, NO) isEqual:(@[@"Near", @"Keep", @"Old"])] && !HistoryListJump(web, gone));
    HistoryListClearAddresses(web, @[@"fixture://keep.example/3"]);
    assert([titles(web, NO) isEqual:(@[@"Near", @"Old"])]);
    HistoryListClearSince(web, since);
    assert([titles(web, NO) isEqual:@[@"Old"]]);
    // The page on screen was cleared too, so it is not listed after leaving.
    visit(web, @"fixture://after.example/6", @"After");
    assert([titles(web, NO) isEqual:@[@"Old"]]);
    visit(web, @"fixture://after.example/7", @"Seven");
    assert([titles(web, NO) isEqual:(@[@"After", @"Old"])]);
    HistoryListClearSince(web, nil);
    assert(!titles(web, NO).count && !titles(web, YES).count);
    // The Back button still works, and going back is a new visit.
    settle(web, ^{ [web goBack]; });
    assert([web.URL.path isEqual:@"/6"] && !titles(web, YES).count);
    visit(web, @"fixture://after.example/8", @"Eight");
    assert([titles(web, NO) isEqual:@[@"After"]]);

    // Entries restored from a saved list have no known time: any range covers them.
    if (@available(macOS 12.0, *)) {
        id state = web.interactionState;
        WKWebView *restored = newView();
        settle(restored, ^{ restored.interactionState = state; });
        assert(titles(restored, NO).count);
        HistoryListClearSince(restored, NSDate.date);
        assert(!titles(restored, NO).count);
    }
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication].activationPolicy = NSApplicationActivationPolicyProhibited;
        finish = [Finish new];
        naming();
        listing();
        clearing();
        puts("History list and title checks passed");
    }
    return 0;
}
