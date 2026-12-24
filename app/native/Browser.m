#import "Shell.h"
#import "LossyUTF8.h"
#import <WebKit/WebKit.h>
#import <PDFKit/PDFKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Network/Network.h>

#include <sys/stat.h>
#import "SiteInfo.h"
#import "TabMove.h"
#import "ErrorPage.h"
#import "Library.h"
#import "MainMenu.h"
#import "QuitGuard.h"
#import "TypedInput.h"
#import "UserAgent.h"

// Mirror recovery::ReadingPosition.
typedef struct {
    uint64_t page;
    double x, y, zoom;
    uint64_t device, inode, size;
    int64_t modified, nanos;
} ReadingPosition;

static bool fingerprint(NSURL *file, ReadingPosition *p) {
    struct stat info;
    if (stat(file.fileSystemRepresentation, &info) || !S_ISREG(info.st_mode)) return false;
    p->device = info.st_dev;
    p->inode = info.st_ino;
    p->size = info.st_size;
    p->modified = info.st_mtimespec.tv_sec;
    p->nanos = info.st_mtimespec.tv_nsec;
    return p->size > 0;
}

typedef void (*DraftReply)(void *, const char *);
// account, conversation, save, text (NULL on review), review buffer, reply.
typedef bool (*DraftAction)(const char *, const char *, bool, const char *, void *, DraftReply);
static DraftAction draftAction;
// A newer menu action (including delete in a second tab) cancels a pending read.
static uint64_t promptRequest;
typedef void (*PageReport)(uint64_t, uint64_t, const char *, const char *, bool, bool);
static PageReport report;
// Tab strip indicators read loading and playback through page_activity.
// Changes ask the coordinator for one render per run-loop turn, which the
// shell applies in place and skips for unchanged windows.
static bool (*refreshTabs)(void);
static BOOL refreshQueued;
static NSUInteger refreshCount, loadingObservers;
static void queueRefresh(dispatch_time_t when) {
    if (refreshQueued || !refreshTabs) return;
    refreshQueued = YES;
    dispatch_after(when, dispatch_get_main_queue(), ^{
        refreshQueued = NO;
        refreshCount++;
        // The coordinator is busy, for example inside a modal panel. Retry
        // shortly without spinning.
        if (!refreshTabs()) queueRefresh(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC));
    });
}
static void scheduleRefresh(void) { queueRefresh(DISPATCH_TIME_NOW); }
static void *PageLoadingContext = &PageLoadingContext;
static ShellCommandSink sendCommand;
static bool smoke;
static int webTest;
static int result;
static WKContentRuleList *activeRules;
static WKUserScript *youtubeScript, *passiveScript;
static NSArray *bookmarkTree;
static NSArray *recentPages;
static NSMenu *historyMenu;
static NSInteger historyFixed;

static NSString *lastNotice;
void user_notice(const char *message) {
    NSString *text = @(message);
    if (smoke) { lastNotice = text; fprintf(stderr,"%s\n",message); return; }
    dispatch_async(dispatch_get_main_queue(), ^{
        NSAlert *alert = [NSAlert new];
        alert.messageText = text;
        [alert runModal];
    });
}


// A released tab's sessionStorage on its way back into the reopened tab.
@interface TabDataSeeder : NSObject <WKNavigationDelegate>
- (void)dropped API_AVAILABLE(macos(12.0));
@property BOOL failed;
- (void)restart;
- (void)cancel;
@end
@interface BrowserPage : NSObject <WKNavigationDelegate, NSPopoverDelegate>
@property uint64_t tab, load, generation;
@property BOOL historyCleared;
@property ReadingPosition stamp, parkedPosition;
@property(nonatomic, strong) PDFDocument *parkedDocument;
@property(nonatomic, strong) PDFSelection *parkedSelection;
@property BOOL parkedAutoScales;
@property(nonatomic, strong) NSNumber *passiveDocument;
@property(nonatomic, copy) NSString *backupChat, *backupAccount, *lastBackup;
@property BOOL saving, finished, unsafeNavigation, pendingUnsafe, committed, approved;
@property(nonatomic, strong) ErrorPage *errorPage;
@property uint64_t probe, approvedGeneration;
- (void)stopBackup;
@property(nonatomic,strong) NSPopover *sitePopup;
@property BOOL playbackSuspended;
@property BOOL checkedPosition, playing, streaming, checkingMedia, checkingResponse;
@property BOOL observingLoading, recheckMedia, observingFullscreen;
// WebKit's stand-in for a full screen view. See Fullscreen.h.
@property(nonatomic, strong) NSView *fullscreenPlaceholder;
@property(nonatomic, strong) NSView *view;
@property(nonatomic, copy) NSString *address;
// The back/forward list an unloaded tab was reopened with, until a document
// commits. Retry after a failed load applies it again.
@property(nonatomic, strong) NSArray *restoredHistory;
// Navigation delegate while the tab's data goes back in before the real load.
@property(nonatomic, strong) TabDataSeeder *tabDataSeeder;
// The address whose saved list replaced a restored tab's seed document, until
// a document commits. See decidePolicyForNavigationAction.
@property(nonatomic, strong) NSURL *seedListURL;
// HTTPS-Upgrades (TypedInput.h): the http address a typed https upgrade
// falls back to, held only for the navigation loadRequest: returned for it.
// Any other navigation, a redirect, a commit or a failure consumes it.
@property(nonatomic, copy) NSURL *httpFallback;
@property(nonatomic, strong) WKNavigation *fallbackNavigation;
// After a fallback, the upgraded and http addresses and the http load, so
// that reloading the error page of that load tries https again. WebKit may
// rewrite the address, so the load, not its URL, identifies the page.
@property(nonatomic, copy) NSURL *upgradedURL, *downgradedURL;
@property(nonatomic, strong) WKNavigation *downgradeNavigation;
@property(nonatomic, weak) ErrorPage *downgradeError;
// The error page is for a certificate failure: the red "Not secure" chip.
@property BOOL certificateError;
- (WKNavigation *)loadTyped:(NSURL *)url fallback:(NSURL *)fallback;
@end

static NSUInteger httpFallbackCount;  // For the smoke test, with the last
static NSInteger httpFallbackCode;    // error that caused a fallback.

// Load IDs are unique across all windows. Closing a page removes the only
// owning entry and makes any queued callbacks for that generation harmless.
static NSMutableDictionary<NSNumber *, BrowserPage *> *pages;
static NSMutableDictionary<NSString *, NSWindow *> *windows;
static void checkSmoke(BrowserPage *page, NSString *title);
static BOOL ignoredFailure(NSError *error);
#import "Fullscreen.h"
#import "Transfers.h"
#import "PageCommands.h"
#import "Links.h"
#import "SignInPolicy.h"
#import "Unload.h"

@implementation BrowserPage
- (void)popoverDidClose:(NSNotification *)note {
    if (note.object==self.sitePopup) self.sitePopup=nil;
}
- (void)stopBackup {
    self.backupChat = nil;
    self.backupAccount = nil;
    self.lastBackup = nil;
}
- (void)detachWebView {
    [self.sitePopup close];
    [self stopBackup];
    [self.tabDataSeeder cancel];
    if (![self.view isKindOfClass:WKWebView.class]) return;
    WKWebView *web = (WKWebView *)self.view;
    FullscreenDetach(self, web);
    [self hideError];
    [web removeObserver:self forKeyPath:@"title"];
    [web removeObserver:self forKeyPath:@"URL"];
    if (self.observingLoading) {
        [web removeObserver:self forKeyPath:@"loading" context:PageLoadingContext];
        self.observingLoading = NO;
        loadingObservers--;
    }
    web.navigationDelegate = nil;
    [web stopLoading];
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
    change:(NSDictionary *)change context:(void *)context {
    WKWebView *web = object;
    if (context == PageLoadingContext) {
        if (web == self.view) scheduleRefresh();
        return;
    }
    if (context == FullscreenContext) { FullscreenChanged(self, web); return; }
    if ([keyPath isEqual:@"URL"]) {
        SignInNoticeUpdate(web);
        [self.sitePopup close];
        self.generation++;
        [self stopBackup];
        self.streaming = NO;
        return;
    }
    if (web == self.view && web.title.length && web.URL) {
        self.address = web.URL.absoluteString;
        [self publish:web.title failed:NO];
    }
}
- (void)publish:(NSString *)title failed:(BOOL)failed {
    [self publish:title failed:failed visit:NO];
}
- (void)publish:(NSString *)title failed:(BOOL)failed visit:(BOOL)visit {
    NSString *address = self.address;
    // A typed navigation re-keys the page. Drop reports queued for the old key.
    uint64_t load = self.load;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (pages[@(load)] != self) return;
        report(self.tab, load, LossyUTF8(address), LossyUTF8(title), failed, visit);
        if (smoke && visit) checkSmoke(self, title);
    });
}
// A typed address. A fallback is kept only for the navigation started here,
// so a same-document load, a link or a rewritten URL cannot claim another's.
- (WKNavigation *)loadTyped:(NSURL *)url fallback:(NSURL *)fallback {
    if (![self.view isKindOfClass:WKWebView.class]) return nil;
    WKNavigation *navigation = [(WKWebView *)self.view loadRequest:[NSURLRequest requestWithURL:url]];
    self.httpFallback = navigation ? fallback : nil;
    self.fallbackNavigation = self.httpFallback ? navigation : nil;
    [self forgetDowngrade];
    return navigation;
}
- (void)forgetDowngrade {
    self.upgradedURL = self.downgradedURL = nil;
    self.downgradeNavigation = nil;
    self.downgradeError = nil;
}
- (void)dropFallback {
    self.httpFallback = nil;
    self.fallbackNavigation = nil;
}
// https answered, so it worked: a redirect target that then fails is not
// retried over http (HttpsUpgradesInterceptor falls back only on network errors).
- (void)webView:(WKWebView *)web didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)navigation {
    if (navigation == self.fallbackNavigation) [self dropFallback];
}
- (void)webView:(WKWebView *)web didCommitNavigation:(WKNavigation *)navigation {
    [self dropFallback];
    [self forgetDowngrade];
    [self.sitePopup close];
    if (self.playbackSuspended) {
        [web setAllMediaPlaybackSuspended:NO completionHandler:nil];
        self.playbackSuspended=NO;
    }
    self.generation++;
    self.finished = NO;
    self.restoredHistory = nil;
    self.seedListURL = nil;
    // Safety is per main-frame document, so history no longer blocks unloading.
    // Until a navigation commits, the current document stays marked unsafe.
    self.unsafeNavigation = self.pendingUnsafe;
    self.pendingUnsafe = NO;
    UnloadReset(self);
    self.committed = YES;
    [self hideError];
    [self stopBackup];
    self.playing = self.streaming = NO;
    self.address = web.URL.absoluteString ?: self.address;
    PageCommandsDidCommit(self, web);
    [self publish:web.URL.host ?: @"Loading…" failed:NO];
}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
    self.finished = YES;
    self.address = web.URL.absoluteString ?: self.address;
    [self publish:web.title.length ? web.title : (web.URL.host ?: @"New Tab") failed:NO visit:YES];
}
// Cancellation, a policy decision and a plug-in taking over are not load errors.
static BOOL ignoredFailure(NSError *error) {
    if ([error.domain isEqual:NSURLErrorDomain]) return error.code == NSURLErrorCancelled;
    return [error.domain isEqual:@"WebKitErrorDomain"] && (error.code == 102 || error.code == 204);
}
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    self.seedListURL = nil;
    if (TransferInterrupted(self, error) || ignoredFailure(error)) return;
    // HTTPS-Upgrades: a connection or TLS failure of the typed upgrade retries
    // it over http. HTTP responses of any status never reach this callback.
    NSURL *fallback = navigation && navigation == self.fallbackNavigation ? self.httpFallback : nil;
    if (navigation == self.fallbackNavigation) [self dropFallback];
    // A certificate error never falls back: it shows the privacy error page.
    if (fallback && ShellHTTPSFallbackError(error)) {
        httpFallbackCount++;
        httpFallbackCode = error.code;
        NSURL *upgraded = error.userInfo[NSURLErrorFailingURLErrorKey];
        WKNavigation *downgrade = [self loadTyped:fallback fallback:nil];
        if ([upgraded isKindOfClass:NSURL.class] && downgrade) {
            self.upgradedURL = upgraded;
            self.downgradedURL = fallback;
            self.downgradeNavigation = downgrade;
        }
        return;
    }
    BOOL downgradeFailed = navigation && navigation == self.downgradeNavigation && self.upgradedURL;
    self.downgradeNavigation = nil;
    BOOL certificate = ShellCertificateError(error);
    NSURL *url = error.userInfo[NSURLErrorFailingURLErrorKey];
    if (![url isKindOfClass:NSURL.class]) url = [NSURL URLWithString:error.userInfo[NSURLErrorFailingURLStringErrorKey] ?: self.address];
    ErrorPage *overlay = ErrorPageForFailure(error, url ?: web.URL);
    overlay.beforeCommit = YES;
    [self showError:overlay];
    self.certificateError = certificate;  // showError: resets it.
    self.downgradeError = downgradeFailed ? overlay : nil;
}
- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (ignoredFailure(error)) return;
    [self showError:ErrorPageForFailure(error, web.URL)];
    self.certificateError = ShellCertificateError(error);  // showError: resets it.
}
// Keep the view. WebKit keeps the back/forward list and relaunches on reload.
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)web {
    if (self.playing) scheduleRefresh();
    self.playing = self.streaming = NO;
    [self showError:ErrorPageForCrash(web.URL ?: [NSURL URLWithString:self.address])];
}
- (void)showError:(ErrorPage *)overlay {
    if (![self.view isKindOfClass:WKWebView.class]) return;
    WKWebView *web = (WKWebView *)self.view;
    FullscreenLeave(self);
    [self hideError];
    [self.sitePopup close];
    [self stopBackup];
    self.generation++;
    self.errorPage = overlay;
    __weak BrowserPage *weak = self;
    overlay.retry = ^{ [weak retryError]; };
    overlay.frame = web.bounds;
    [web addSubview:overlay positioned:NSWindowAbove relativeTo:nil];
    if (overlay.failedURL.absoluteString.length) self.address = overlay.failedURL.absoluteString;
    [self publish:overlay.failedURL.host ?: @"Page error" failed:YES];
    if (smoke) dispatch_async(dispatch_get_main_queue(), ^{ checkSmoke(self, nil); });
}
- (void)hideError {
    self.certificateError = NO;
    [self.errorPage removeFromSuperview];
    self.errorPage = nil;
}
// Reload retries the address that failed. A provisional failure was never
// committed, so loading it again adds the entry Chrome's error page held.
- (void)retryError {
    // The tab's data could not be put back: try again before the page loads.
    if (self.tabDataSeeder.failed) { [self.tabDataSeeder restart]; return; }
    ErrorPage *overlay = self.errorPage;
    if (!overlay || ![self.view isKindOfClass:WKWebView.class]) return;
    WKWebView *web = (WKWebView *)self.view;
    // The http fallback failed too: start again from the https address.
    if (overlay.beforeCommit && self.upgradedURL && overlay == self.downgradeError) {
        [self loadTyped:self.upgradedURL fallback:self.downgradedURL];
        return;
    }
    // A reopened unloaded tab that failed to load keeps its Back and Forward
    // entries: a plain load would replace the forward list. After Back or
    // Forward failed too, go to that entry of the saved list, wherever
    // WebKit left its current item.
    if (@available(macOS 12.0, *)) {
        NSArray *saved = self.restoredHistory;
        NSString *failed = overlay.failedURL.absoluteString;
        if (overlay.beforeCommit && saved && failed) {
            web.interactionState = saved.lastObject;
            if ([saved.firstObject isEqual:failed]) return;
            for (WKBackForwardListItem *item in web.backForwardList.backList.reverseObjectEnumerator)
                if ([item.URL.absoluteString isEqual:failed]) { [web goToBackForwardListItem:item]; return; }
            for (WKBackForwardListItem *item in web.backForwardList.forwardList)
                if ([item.URL.absoluteString isEqual:failed]) { [web goToBackForwardListItem:item]; return; }
            // A new address typed after the failure: load it after the saved current entry.
        }
    }
    if (overlay.beforeCommit && overlay.failedURL) [web loadRequest:[NSURLRequest requestWithURL:overlay.failedURL]];
    else [web reload];
}
// Back from a provisional failure returns to the document still committed below.
- (BOOL)backFromError {
    ErrorPage *overlay = self.errorPage;
    if (!overlay.beforeCommit || !self.committed || ![self.view isKindOfClass:WKWebView.class]) return NO;
    WKWebView *web = (WKWebView *)self.view;
    if (!web.URL) return NO;
    [web stopLoading];
    [self hideError];
    self.generation++;
    self.address = web.URL.absoluteString;
    [self publish:web.title.length ? web.title : (web.URL.host ?: @"New Tab") failed:NO];
    return YES;
}
- (void)fail:(NSString *)message {
    [self detachWebView];
    self.view = [NSTextField wrappingLabelWithString:message];
    [self publish:message failed:YES];
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action
  decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    // WebKit stalls when a saved list applied over a live document (the seed
    // document) redirects to another site. Follow such a redirect as a plain
    // load instead, which leaves the tab's own address as a Back entry.
    NSURL *listed = self.seedListURL, *next = action.request.URL;
    if (listed && action.targetFrame.mainFrame && action.navigationType == WKNavigationTypeBackForward &&
        (![next.scheme.lowercaseString isEqual:listed.scheme.lowercaseString] || ![next.host.lowercaseString isEqual:listed.host.lowercaseString])) {
        self.seedListURL = nil;
        decide(WKNavigationActionPolicyCancel);
        [web loadRequest:[NSURLRequest requestWithURL:next]];
        return;
    }
    // The document this navigation commits starts with its own safety. See didCommit.
    if (action.targetFrame.mainFrame) self.pendingUnsafe = ![action.request.HTTPMethod isEqual:@"GET"] ||
        action.request.HTTPBody || action.request.HTTPBodyStream || action.shouldPerformDownload;

    self.generation++;
    // A plain GET inside a frame leaves the main document restorable. Frames
    // still keep passive pages (passive.js) and are checked for untouched ones.
    BOOL frame = action.targetFrame && !action.targetFrame.mainFrame;
    if (!action.targetFrame || ![action.request.HTTPMethod isEqual:@"GET"] || action.request.HTTPBody ||
        action.request.HTTPBodyStream || action.shouldPerformDownload || (self.finished && !frame)) self.unsafeNavigation = YES;
    if (TransferDecideAction(self, action, decide)) return;
    if (LinkDecideAction(self, action, decide)) return;
    if (SignInAllowsAction(action)) { decide(WKNavigationActionPolicyAllow); return; }
    NSString *scheme = action.request.URL.scheme.lowercaseString;
    BOOL ok = [@[@"http", @"https", @"about"] containsObject:scheme];
    if (ok && !action.targetFrame) {
        decide(WKNavigationActionPolicyCancel);
        [web loadRequest:action.request];
        return;
    }
    decide(ok ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
@end

// Typed text to an address, as Chrome's omnibox classifies it (TypedInput.h).
// A typed https upgrade also returns its http fallback (see loadTyped:).
static NSURL *webURL(NSString *input, NSURL **fallback) {
    NSURL *url = nil, *http = nil;
    ShellInputKind kind = ShellClassifyInput(input, &url, &http);
    if (fallback) *fallback = http;
    if (kind != ShellInputURL && kind != ShellInputSearch) return nil;
    return url;
}

// The smoke test may load its own loopback server. Nothing else leaves the process.
static BOOL loopbackFixture(NSString *text) {
    if (!smoke) return NO;
    if ([text hasPrefix:@"http://127.0.0.1:"]) return YES;
    // Typed loopback addresses: "127.0.0.1:PORT/…", "localhost:PORT/…" and
    // the same with credentials or an explicit http://.
    NSURL *url = nil;
    if (ShellClassifyInput(text, &url, NULL) != ShellInputURL) return NO;
    return [url.host isEqual:@"127.0.0.1"] || [url.host isEqual:@"localhost"];
}

// Tab data: the top frame's sessionStorage of each released tab, in memory
// only, never in live.enc, session files, logs or diagnostics. It goes back
// once, before page scripts run, into the first load of the same address, and
// only into empty storage. It stays held until the reopened tab confirms every
// entry; a restore that fails twice shows an error page and keeps it for
// Reload. Closing the tab, sending it elsewhere, quitting, and clearing
// session storage (all of it, or the site's) drop it. Strings are kept as
// UTF-16 buffers, zeroed on drop. The NSStrings WebKit hands over and is
// given are immutable and cannot be zeroed, nor can WebKit's own copies.
@interface TabData : NSObject
@property(nonatomic, copy) NSString *address;
// The page's own location.origin, as the probe read it.
@property(nonatomic, copy) NSString *origin;
// For a page with no Back or Forward entries, which the coordinator does not
// save, WebKit's state of its one entry, so the restore can replace the seed
// document. In memory only, like the rest.
@property(nonatomic, strong) NSData *history;
@property(nonatomic, strong) NSArray<NSMutableData *> *items;
@property NSUInteger bytes;
@end
@implementation TabData
@end
// At most 4 MB for all tabs; a tab whose data would pass it stays loaded.
static NSUInteger tabDataLimit = 4 << 20, tabDataBytes;
static NSMutableDictionary<NSNumber *, TabData *> *tabData;
// Captured for the release on the current synchronous call, if it happens.
static TabData *tabDataReleasing;
static uint64_t tabDataLoad;
static void TabDataZero(TabData *data) {
    for (NSMutableData *item in data.items) [item resetBytesInRange:NSMakeRange(0, item.length)];
    data.items = nil;
}
static TabData *TabDataFrom(NSString *address, NSString *origin, NSArray<NSString *> *entries) {
    if (!entries.count) return nil;
    TabData *data = [TabData new];
    data.address = address;
    data.origin = origin;
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:entries.count];
    for (NSString *text in entries) {
        NSMutableData *item = [NSMutableData dataWithLength:text.length * sizeof(unichar)];
        [text getCharacters:item.mutableBytes range:NSMakeRange(0, text.length)];
        data.bytes += item.length;
        [items addObject:item];
    }
    data.items = items;
    return data;
}
static TabData *TabDataTake(uint64_t tab) {
    TabData *data = tabData[@(tab)];
    if (data) {
        [tabData removeObjectForKey:@(tab)];
        tabDataBytes -= data.bytes;
    }
    return data;
}
void web_forget_tab_data(uint64_t tab) { TabDataZero(TabDataTake(tab)); }
static void TabDataHold(uint64_t tab, TabData *data) {
    web_forget_tab_data(tab);
    if (!data) return;
    if (!tabData) tabData = [NSMutableDictionary dictionary];
    tabData[@(tab)] = data;
    tabDataBytes += data.bytes;
}
// Deleted data: a restore still using it stops and removes what it wrote.
static void TabDataDelete(uint64_t tab) {
    for (BrowserPage *page in pages.allValues)
        if (page.tab == tab && page.tabDataSeeder)
            if (@available(macOS 12.0, *)) [page.tabDataSeeder dropped];
    web_forget_tab_data(tab);
}
void web_drop_tab_data(void) {
    for (NSNumber *tab in tabData.allKeys) TabDataDelete(tab.unsignedLongLongValue);
}
// Site Info removed every data type of these WebKit records, which may cover
// subdomains: drop held data of any host they name. A host that cannot be
// read is dropped too, since removal must stay complete.
static void TabDataDropSites(NSArray<NSString *> *names) {
    for (NSNumber *tab in tabData.allKeys) {
        NSString *host = [NSURL URLWithString:tabData[tab].address].host.lowercaseString;
        BOOL match = !host.length || !names.count;
        for (NSString *raw in names) {
            NSString *name = [raw.lowercaseString stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"[]"]];
            if (!name.length || [host isEqual:name] || [host hasSuffix:[@"." stringByAppendingString:name]]) match = YES;
        }
        if (match) TabDataDelete(tab.unsignedLongLongValue);
    }
}
// The coordinator releases the page whose answer is being certified.
void web_keep_tab_data(uint64_t load) {
    BrowserPage *page = pages[@(load)];
    if (!tabDataReleasing || tabDataLoad != load || !page) return;
    TabDataHold(page.tab, tabDataReleasing);
    tabDataReleasing = nil;
}
#define TAB_DATA_BYTES tabDataBytes

// Session history staged by the coordinator for the next open of a tab.
static NSMutableDictionary<NSNumber *, NSArray *> *stagedHistory;
// Existing WebKit views retain their live Back/Forward lists. Never serialize
// them again after a history clear, even after a later navigation.
void web_invalidate_history(void) {
    [stagedHistory removeAllObjects];
    // Held data keeps its storage, but not its saved entry.
    for (TabData *data in tabData.allValues) data.history = nil;
    // A loaded tab keeps its sessionStorage when history is cleared, so held
    // tab data stays too. Clearing site data drops it.
    for (BrowserPage *page in pages.allValues) {
        page.historyCleared = YES;
        page.approved = NO;
        // Retry must not bring the cleared list back.
        page.restoredHistory = nil;
    }
}
void web_stage_history(uint64_t tab, const char *url, const uint8_t *bytes, size_t length) {
    if (!stagedHistory) stagedHistory = [NSMutableDictionary dictionary];
    stagedHistory[@(tab)] = @[@(url), [NSData dataWithBytes:bytes length:length]];
}
// Restore WebKit's back/forward list instead of a plain load. WebKit then
// loads the current entry. Only an exact match for the reopened address applies.
static BOOL restoreHistory(BrowserPage *page, WKWebView *web, NSString *address) {
    NSArray *staged = stagedHistory[@(page.tab)];
    [stagedHistory removeObjectForKey:@(page.tab)];
    if (![staged.firstObject isEqual:address]) return NO;
    if (@available(macOS 12.0, *)) {
        web.interactionState = staged.lastObject;
        if ([web.backForwardList.currentItem.URL.absoluteString isEqual:address]) {
            page.restoredHistory = staged;
            return YES;
        }
        [web stopLoading];
    }
    return NO;
}

static void sampleMedia(BrowserPage *page, dispatch_group_t checks);
// Trusted media events in any frame ask the host to re-sample playback, so a
// background tab's speaker appears when it starts and clears when a media key
// pauses it. The message carries nothing and the page's own scripts cannot
// reach this world. WebKit's playback state is confirmed by UnloadAudible.
// Idle pages cost nothing. Media that never enters the document, such as a
// detached Audio object or Web Audio, is only seen by the visible-tab poll.
@interface MediaHintHandler : NSObject <WKScriptMessageHandler>
@end
@implementation MediaHintHandler
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    for (BrowserPage *page in pages.allValues)
        if (page.view == message.webView) { UnloadMediaSeen(page); sampleMedia(page, nil); return; }
}
@end
static WKContentWorld *mediaHintWorld(void) { return [WKContentWorld worldWithName:@"ChromeRewrite.MediaHint"]; }
static void installMediaHint(WKUserContentController *controller) {
    // A window.open child shares its opener's controller. Adding the handler
    // twice would throw, so install once per controller.
    static NSHashTable<WKUserContentController *> *installed;
    if (!installed) installed = [NSHashTable weakObjectsHashTable];
    if ([installed containsObject:controller]) return;
    [installed addObject:controller];
    UnloadInstall(controller);
    [controller addScriptMessageHandler:[MediaHintHandler new] contentWorld:mediaHintWorld() name:@"mediaHint"];
    NSString *source = @"for (const type of ['playing', 'pause', 'ended', 'emptied'])"
        " addEventListener(type, e => { if (e.isTrusted) window.webkit.messageHandlers.mediaHint.postMessage(0); }, true);";
    [controller addUserScript:[[WKUserScript alloc] initWithSource:source
        injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO inContentWorld:mediaHintWorld()]];
}

static void seedTabData(BrowserPage *page, WKWebView *web, NSString *text, TabData *data) API_AVAILABLE(macos(12.0));
static void pageLoad(BrowserPage *page, WKWebView *web, NSString *text);
void page_open(uint64_t tab, uint64_t load, const char *raw) {
    BrowserPage *page = [BrowserPage new];
    pages[@(load)] = page;
    page.tab = tab;
    page.load = load;
    NSString *text = [@(raw) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    page.address = text;
    if ([text hasPrefix:@"/"] || [text hasPrefix:@"file:"]) {
        NSURL *file = [text hasPrefix:@"/"] ? [NSURL fileURLWithPath:text] : [NSURL URLWithString:text];
        if (!file.isFileURL || file.host.length || ![file.pathExtension.lowercaseString isEqual:@"pdf"]) {
            [page fail:@"Choose a local PDF using Command-O."];
            return;
        }
        ReadingPosition stamp = {0};
        if (fingerprint(file, &stamp)) page.stamp = stamp;
        PDFDocument *doc = [[PDFDocument alloc] initWithURL:file];
        if (!doc) { [page fail:@"Could not open this PDF."]; return; }
        PDFView *pdf = [PDFView new];
        pdf.document = doc;
        pdf.autoScales = YES;
        page.view = pdf;
        page.address = file.absoluteString;
        [page publish:file.lastPathComponent failed:NO visit:YES];
        return;
    }
    if (([text isEqual:@"about:blank"] || !text.length) && !linkPending) {
        page.view = ShellCreateNewTabView();
        [page publish:@"New Tab" failed:NO];
        return;
    }
    // A window.open child must use WebKit's configuration. It already carries
    // the opener's scripts, rules and data store.
    WKWebViewConfiguration *config = linkPending;
    if (!config) {
        config = [WKWebViewConfiguration new];
        config.applicationNameForUserAgent = BrowserUserAgentName();
        if (smoke) config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        [config.userContentController addUserScript:passiveScript];
        installTabMove(config.userContentController);
        [config.userContentController addUserScript:youtubeScript];
        if (activeRules) [config.userContentController addContentRuleList:activeRules];
        // Pop-ups need a user gesture. The macOS default allows any script.
        config.preferences.javaScriptCanOpenWindowsAutomatically = NO;
    }
    // Adopted children share the opener's controller, which normally has the
    // hint already. installMediaHint skips a controller it has seen.
    installMediaHint(config.userContentController);
    FullscreenAllow(config);
    WKWebView *web = [[BrowserWebView alloc] initWithFrame:NSMakeRect(0,0,800,600) configuration:config];
    // Two-finger swipes go Back and Forward with WebKit's sliding preview. WebKit
    // follows Swipe between pages and natural scrolling, begins only once the
    // page cannot scroll further sideways, and navigates through the same
    // back/forward list and delegate callbacks as goBack and goForward.
    web.allowsBackForwardNavigationGestures = YES;
    // Pinch and two-finger double-tap zoom (PageCommands.h).
    web.allowsMagnification = YES;
    web.navigationDelegate = page;
    TransferAttach(page, web);
    page.view = web;
    [web addObserver:page forKeyPath:@"URL" options:0 context:nil];
    [web addObserver:page forKeyPath:@"title" options:0 context:nil];
    // Observe loading before any early return, so adopted window.open
    // children show the throbber too. detachWebView removes it.
    [web addObserver:page forKeyPath:@"loading" options:0 context:PageLoadingContext];
    page.observingLoading = YES;
    loadingObservers++;
    FullscreenAttach(page, web);
    // WebKit loads the window.open request into the view it receives.
    if (LinkAdopt(page, web)) return;
    // A released tab coming back at its own address gets its data first.
    // It stays held until the page confirms it.
    TabData *data = tabData[@(tab)];
    if (data && [data.address isEqual:text]) {
        if (@available(macOS 12.0, *)) { seedTabData(page, web, text, data); return; }
    }
    // Sent to another address.
    if (data) web_forget_tab_data(tab);
    pageLoad(page, web, text);
}

// Put a released tab's sessionStorage back before its page loads: an empty
// seed document at the same address, which runs no page script, takes the
// data as values (never as script text) into its still empty storage, and
// reads every entry back. Only then is the data dropped, and the page's saved
// Back and Forward list replaces the seed document. A tab without one gets
// the page by location.replace from the seed document, so its single entry
// is the page's and redirects are followed as for any load. Storage stays
// with the tab across that load.
//
// Each attempt loads a fresh seed document with a new nonce. The script runs
// only in the document carrying that nonce and is never sent before its seed
// finished loading, and the page loads only after the script answered, so a
// late script cannot write into the page. A load that does not finish in five
// seconds, a crash, a script error, a refusal or an entry that does not read
// back fails the attempt; the second attempt first removes what the first
// may have written. After two failures the tab shows an error page, keeps the
// data, and Reload tries again. Navigating away cancels the restore and goes
// to the new address after the saved Back list, like a tab without data.
static NSString *const TabDataSeedScript =
    @"if (document.querySelector('meta[name=\"chromerewrite-seed\"]')?.content !== nonce) return 'elsewhere';"
     "if (location.origin !== origin) return 'origin';"
     "const keys = [];"
     "for (let i = 0; i + 1 < items.length; i += 2) keys.push(items[i]);"
     "const undo = () => { for (const k of keys) sessionStorage.removeItem(k); };"
     "if (again) undo();"
     "if (sessionStorage.length) return 'occupied';"
    // For TabDataSeedClear, should the data be deleted while this runs.
     "globalThis.seededKeys = keys;"
     "try { for (let i = 0; i + 1 < items.length; i += 2) sessionStorage.setItem(items[i], items[i + 1]); }"
     "catch (e) { undo(); return 'quota'; }"
     "let same = sessionStorage.length === keys.length;"
     "for (let i = 0; i + 1 < items.length; i += 2) if (sessionStorage.getItem(items[i]) !== items[i + 1]) same = false;"
     "if (!same) { undo(); return 'mismatch'; }"
     "return 'ok';";
// Data deleted during a restore: remove what the seed wrote in its own
// document, never anything else.
static NSString *const TabDataSeedClear =
    @"if (document.querySelector('meta[name=\"chromerewrite-seed\"]')?.content !== nonce) return false;"
     "for (const k of globalThis.seededKeys ?? []) sessionStorage.removeItem(k);"
     "return true;";
// Smoke hooks: a fault for an attempt ("stall", "throw", "busy", "quick" or "crash"),
// and the outcome of every attempt.
static NSString *(^smokeSeedFault)(WKWebView *web, NSUInteger attempt);
static NSMutableArray<NSString *> *smokeSeedLog;
static ErrorPage *ErrorPageForTabData(NSURL *url) {
    ErrorPage *page = [[ErrorPage alloc] initWithTitle:@"This tab’s data could not be restored."
        detail:@"The page was not loaded, so the site’s tab data is kept. Reload to try again." code:@"TAB_DATA_NOT_RESTORED"
        symbol:@"exclamationmark.triangle"];
    page.failedURL = url;
    return page;
}
static BOOL applySavedHistory(BrowserPage *page, WKWebView *web, NSString *text, TabData *data) API_AVAILABLE(macos(12.0));
@interface TabDataSeeder ()
@property(nonatomic, weak) BrowserPage *page;
@property(nonatomic, weak) WKWebView *web;
@property(nonatomic, strong) TabData *data;
@property(nonatomic, copy) NSString *text, *nonce;
@property(nonatomic, strong) WKNavigation *navigation;
@property uint64_t tab, load;
@property NSUInteger attempt, token;
@property BOOL writing, over, pausing;
// Back or Forward pressed during the restore, done once history is back.
@property int pendingAction;
@end
@implementation TabDataSeeder
- (BOOL)current {
    BrowserPage *page = self.page;
    WKWebView *web = self.web;
    return !self.over && page && web && page.view == web && page.tabDataSeeder == self && pages[@(self.load)] == page &&
           tabData[@(self.tab)] == self.data && self.data.items;
}
- (void)start API_AVAILABLE(macos(12.0)) {
    WKWebView *web = self.web;
    if (![self current]) return;
    self.attempt++;
    NSUInteger token = ++self.token;
    self.writing = NO;
    self.nonce = NSUUID.UUID.UUIDString;
    web.navigationDelegate = self;
    self.navigation = [web loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:self.text]]
        responseHTMLString:[NSString stringWithFormat:@"<!doctype html><meta name=\"chromerewrite-seed\" content=\"%@\">", self.nonce]];
    __weak TabDataSeeder *weak = self;
    // The smoke test waits one second instead.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (smoke ? 1 : 5) * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        TabDataSeeder *seeder = weak;
        // Once the script is sent, only its answer or a crash ends the attempt.
        if (seeder && seeder.token == token && !seeder.writing) [seeder fail:@"timeout"];
    });
}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
    if (navigation != self.navigation || self.writing || ![self current]) return;
    NSString *fault = smoke && smokeSeedFault ? smokeSeedFault(web, self.attempt) : nil;
    if ([fault isEqual:@"stall"]) return;
    NSMutableArray<NSString *> *items = [NSMutableArray arrayWithCapacity:self.data.items.count];
    for (NSData *item in self.data.items)
        [items addObject:[[NSString alloc] initWithCharacters:item.bytes length:item.length / sizeof(unichar)]];
    NSString *script = [fault isEqual:@"throw"] ? @"throw new Error('seed')"
                     : [fault isEqual:@"busy"] ? [@"const end = Date.now() + 1200; while (Date.now() < end);" stringByAppendingString:TabDataSeedScript]
                     : [fault isEqual:@"quick"] ? [@"const end = Date.now() + 300; while (Date.now() < end);" stringByAppendingString:TabDataSeedScript]
                     : TabDataSeedScript;
    self.writing = YES;
    NSUInteger token = self.token;
    __weak TabDataSeeder *weak = self;
    [web callAsyncJavaScript:script
        arguments:@{@"nonce": self.nonce, @"origin": self.data.origin ?: @"", @"items": items, @"again": @(self.attempt > 1)}
        inFrame:nil inContentWorld:UnloadWorld() completionHandler:^(id value, NSError *error) {
            TabDataSeeder *seeder = weak;
            if (!seeder || seeder.token != token) return;
            seeder.writing = NO;
            NSString *answer = [value isKindOfClass:NSString.class] ? value : @"error";
            if ([answer isEqual:@"ok"]) [seeder succeed];
            else [seeder fail:answer];
        }];
}
- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (navigation == self.navigation && !self.writing) [self fail:@"load"];
}
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (navigation == self.navigation && !self.writing) [self fail:@"load"];
}
// The script's answer may never come. WebKit relaunches the process on the next load.
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)web {
    [self fail:@"crash"];
}
- (void)fail:(NSString *)reason API_AVAILABLE(macos(12.0)) {
    // One crash reports twice, as a script error and a terminated process:
    // the pause before the retry absorbs the second report.
    if (self.over || self.failed || self.pausing) return;
    if (smoke) { if (!smokeSeedLog) smokeSeedLog = [NSMutableArray array]; [smokeSeedLog addObject:reason]; }
    self.token++;
    self.writing = NO;
    self.navigation = nil;
    if (![self current]) return;
    if (self.attempt < 2) {
        self.pausing = YES;
        __weak TabDataSeeder *weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            TabDataSeeder *seeder = weak;
            seeder.pausing = NO;
            [seeder start];
        });
        return;
    }
    self.failed = YES;
    BrowserPage *page = self.page;
    WKWebView *web = self.web;
    [web stopLoading];
    web.navigationDelegate = page;
    [page showError:ErrorPageForTabData([NSURL URLWithString:self.text])];
}
- (void)succeed API_AVAILABLE(macos(12.0)) {
    if (![self current]) return;
    if (smoke) { if (!smokeSeedLog) smokeSeedLog = [NSMutableArray array]; [smokeSeedLog addObject:@"ok"]; }
    self.over = YES;
    self.token++;
    BrowserPage *page = self.page;
    WKWebView *web = self.web;
    page.tabDataSeeder = nil;
    web.navigationDelegate = page;
    // Confirmed in the tab's storage.
    web_forget_tab_data(self.tab);
    NSString *text = self.text;
    int action = self.pendingAction;
    if (restoreHistory(page, web, text)) {
        page.seedListURL = [NSURL URLWithString:text];
        if (action < 0 && web.canGoBack) [web goBack];
        else if (action > 0 && web.canGoForward) [web goForward];
        return;
    }
    // A single entry: the seed document replaces itself with the page, an
    // ordinary load that follows redirects and leaves no entry behind.
    [web callAsyncJavaScript:@"if (document.querySelector('meta[name=\"chromerewrite-seed\"]')?.content !== nonce) return false; location.replace(url); return true;"
        arguments:@{@"nonce": self.nonce, @"url": text} inFrame:nil inContentWorld:UnloadWorld() completionHandler:^(id value, NSError *error) {
            if (page.view == web && !page.tabDataSeeder && ![value isEqual:@YES]) pageLoad(page, web, text);
        }];
}
- (void)restart {
    if (!self.failed || self.over) return;
    if (@available(macOS 12.0, *)) {
        self.failed = NO;
        self.attempt = 0;
        [self.page hideError];
        [self start];
    }
}
// The data was deleted (site data cleared): whatever this restore wrote is
// removed, after any script still running, and the page loads without it.
- (void)dropped API_AVAILABLE(macos(12.0)) {
    if (self.over) return;
    self.over = YES;
    self.token++;
    BrowserPage *page = self.page;
    WKWebView *web = self.web;
    if (page.tabDataSeeder == self) page.tabDataSeeder = nil;
    if (!page || !web || page.view != web || pages[@(self.load)] != page) return;
    if (web.navigationDelegate == self) web.navigationDelegate = page;
    [page hideError];
    NSString *text = self.text;
    int action = self.pendingAction;
    if (smoke) { if (!smokeSeedLog) smokeSeedLog = [NSMutableArray array]; [smokeSeedLog addObject:@"dropped"]; }
    [web callAsyncJavaScript:TabDataSeedClear arguments:@{@"nonce": self.nonce ?: @""} inFrame:nil inContentWorld:UnloadWorld()
        completionHandler:^(id value, NSError *error) {
            if (page.view != web || page.tabDataSeeder || pages[@(page.load)] != page) return;
            pageLoad(page, web, text);
            if (action < 0 && web.canGoBack) [web goBack];
            else if (action > 0 && web.canGoForward) [web goForward];
        }];
}
// The data itself is the caller's to keep or drop.
- (void)cancel {
    self.over = YES;
    self.token++;
    BrowserPage *page = self.page;
    WKWebView *web = self.web;
    if (page.tabDataSeeder == self) page.tabDataSeeder = nil;
    if (web.navigationDelegate == self) web.navigationDelegate = page;
}
@end
static void seedTabData(BrowserPage *page, WKWebView *web, NSString *text, TabData *data) API_AVAILABLE(macos(12.0)) {
    TabDataSeeder *seeder = [TabDataSeeder new];
    seeder.page = page;
    seeder.web = web;
    seeder.data = data;
    seeder.text = text;
    seeder.tab = page.tab;
    seeder.load = page.load;
    page.tabDataSeeder = seeder;
    [seeder start];
}
// When the user navigates away during a restore: the staged Back and Forward
// list, or else the page's own single entry saved with its data, replaces
// the seed document, so Back reaches the page and never the seed document.
static BOOL applySavedHistory(BrowserPage *page, WKWebView *web, NSString *text, TabData *data) {
    if (restoreHistory(page, web, text)) return YES;
    if (!data.history) return NO;
    web.interactionState = data.history;
    if ([web.backForwardList.currentItem.URL.absoluteString isEqual:text] && !web.backForwardList.backList.count) {
        page.restoredHistory = @[text, data.history];
        return YES;
    }
    [web stopLoading];
    return NO;
}

static void pageLoad(BrowserPage *page, WKWebView *web, NSString *text) {
    if (restoreHistory(page, web, text)) return;
    if (smoke && [text hasPrefix:@"https://reader.invalid/"]) {
        NSString *body = [text hasSuffix:@"edit"] ? @"<textarea>unfinished</textarea>" : @"<article style='height:5000px'>Study</article>";
        [web loadHTMLString:UnloadSmokeHTML(text) ?: [@"<!doctype html><title>Reading</title>" stringByAppendingString:body]
            baseURL:[NSURL URLWithString:text]];
        return;
    }
    if (smoke && !loopbackFixture(text)) {
        [web loadHTMLString:@"<title>Offline test</title><div contenteditable=true id=prompt-textarea>Offline draft</div>" baseURL:[NSURL URLWithString:@"https://chatgpt.com/c/offline-test"]];
        return;
    }
    NSURL *fallback = nil, *url = webURL(text, &fallback);
    if (!url) { [page fail:@"Enter an HTTP or HTTPS address, or open a local PDF."]; return; }
    [page loadTyped:url fallback:fallback];
}

static BOOL sameFile(ReadingPosition a, ReadingPosition b) {
    return a.size && a.device == b.device && a.inode == b.inode && a.size == b.size &&
        a.modified == b.modified && a.nanos == b.nanos;
}

static PDFView *attachedPDF(BrowserPage *page) {
    if (![page.view isKindOfClass:PDFView.class] || !page.view.superview) return nil;
    PDFView *pdf = (PDFView *)page.view;
    ReadingPosition current = {0};
    if (pdf.document.isLocked || !fingerprint(pdf.document.documentURL, &current) ||
        !sameFile(page.stamp, current)) return nil;
    return pdf;
}

// Reject interactive and encrypted documents even if PDFKit currently shows no
// focused field. The host provides no annotation editor. Only links are passive.
static bool passivePDF(PDFDocument *doc);
static bool passivePage(BrowserPage *page) {
    if (![page.view isKindOfClass:PDFView.class]) return false;
    PDFDocument *doc = page.parkedDocument ?: ((PDFView *)page.view).document;
    ReadingPosition current = {0};
    if (!doc || doc.isLocked || doc.isEncrypted || doc.isFinding || !doc.pageCount ||
        !fingerprint(doc.documentURL, &current) || !sameFile(page.stamp, current) ||
        ![[NSFileManager defaultManager] isReadableFileAtPath:doc.documentURL.path]) return false;
    // The source catalog is immutable. Recheck the live file and view above
    // on every attempt, but walk a large page tree only once per load.
    if (!page.passiveDocument) page.passiveDocument = @(passivePDF(doc));
    return page.passiveDocument.boolValue;
}

// A text selection lives only in memory, so a PDF with one stays loaded.
bool pdf_eligible(uint64_t load) {
    BrowserPage *page = pages[@(load)];
    return !page.view.superview && passivePage(page) && !page.parkedSelection &&
        !((PDFView *)page.view).currentSelection;
}

// Commit an active form field before its view leaves the window. Refuse to
// park if the editor will not give up focus.
static BOOL endEditing(PDFView *pdf) {
    NSWindow *w = pdf.window;
    NSResponder *focus = w.firstResponder;
    if (![focus isKindOfClass:NSView.class] || focus == pdf || ![(NSView *)focus isDescendantOf:pdf]) return YES;
    return [w makeFirstResponder:pdf];
}

// PDFKit keeps large display surfaces even after removeFromSuperview. Keep
// the document alive until the ordinary idle deadline, dropping only tiles.
// The PDFDocument object stays, so unsaved form values, annotations and the
// selection survive. Only passive documents can later be released.
void pdf_park(uint64_t load, const ReadingPosition *pos) {
    BrowserPage *page = pages[@(load)];
    PDFView *pdf = attachedPDF(page);
    // Parking precedes present_window's tab switch. Retire the old search
    // before capturing the selection, while the PDF is still attached.
    ShellView *shell = (ShellView *)pdf.window.contentView;
    if (pdf && [shell isKindOfClass:ShellView.class] && pdf.superview == shell.content)
        [shell closeFind];
    if (!pdf || pdf.document.isFinding || !sameFile(page.stamp, *pos) ||
        pos->page >= pdf.document.pageCount || !endEditing(pdf)) return;
    page.parkedDocument = pdf.document;
    page.parkedSelection = pdf.currentSelection;
    page.parkedPosition = *pos;
    page.parkedAutoScales = pdf.autoScales;
    pdf.document = nil;
}

static bool passivePDF(PDFDocument *doc) {
    CGPDFDocumentRef source = doc.documentRef;
    CGPDFDictionaryRef catalog = source ? CGPDFDocumentGetCatalog(source) : NULL;
    CGPDFObjectRef value;
    if (!catalog || CGPDFDictionaryGetObject(catalog, "AcroForm", &value)) return false;
    for (NSUInteger i = 1; i <= doc.pageCount; i++) {
        CGPDFPageRef pdfPage = CGPDFDocumentGetPage(source, i);
        CGPDFDictionaryRef dict = pdfPage ? CGPDFPageGetDictionary(pdfPage) : NULL;
        if (!dict) return false;
        if (!CGPDFDictionaryGetObject(dict, "Annots", &value)) continue;
        CGPDFArrayRef annotations;
        if (!CGPDFDictionaryGetArray(dict, "Annots", &annotations)) return false;
        for (size_t j = 0; j < CGPDFArrayGetCount(annotations); j++) {
            CGPDFDictionaryRef annotation;
            const char *type;
            if (!CGPDFArrayGetDictionary(annotations, j, &annotation) ||
                !CGPDFDictionaryGetName(annotation, "Subtype", &type) || strcmp(type,"Link")) return false;
        }
    }
    return true;
}

uint32_t page_activity(uint64_t load) {
    BrowserPage *page = pages[@(load)];
    if (![page.view isKindOfClass:WKWebView.class]) return 0;
    WKWebView *web = (WKWebView *)page.view;
    uint32_t flags = (page.playing ? 1 : 0) | (web.loading ? 4 : 0) | (page.streaming ? 8 : 0);
    flags |= TransferActivity(load);
    if (@available(macOS 12.0, *)) {
        if (web.cameraCaptureState != WKMediaCaptureStateNone ||
            web.microphoneCaptureState != WKMediaCaptureStateNone) flags |= 2;
    }
    return flags;
}

typedef void (*WebReady)(uint64_t, uint64_t, const char *, double, double, double, bool,
                         const uint8_t *, size_t, const char *, const char *, uint32_t);

static NSString *historyList(NSArray<WKBackForwardListItem *> *items) {
    NSMutableArray *urls = [NSMutableArray array];
    for (WKBackForwardListItem *item in items) [urls addObject:item.URL.absoluteString ?: @""];
    return [urls componentsJoinedByString:@"\n"];
}

// Session history must be captured whole or the page stays loaded.
static NSData *sessionHistory(WKWebView *web) API_AVAILABLE(macos(12.0)) {
    WKBackForwardList *list = web.backForwardList;
    if (!list.backList.count && !list.forwardList.count) return NSData.data;
    if (list.backList.count + list.forwardList.count >= 100 || ![list.currentItem.URL isEqual:web.URL]) return nil;
    id state = web.interactionState;
    return [state isKindOfClass:NSData.class] && [state length] ? state : nil;
}

// Whether a released web page could reload. The smoke test cannot depend on
// the machine's network, so it sets its own flag instead.
static BOOL networkDown = YES, smokeOffline;
bool web_online(void) { return smoke ? !smokeOffline : !networkDown; }
static void watchNetwork(void) {
    static nw_path_monitor_t monitor;
    monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        networkDown = nw_path_get_status(path) != nw_path_status_satisfied;
    });
    nw_path_monitor_start(monitor);
}

static BOOL canProbe(BrowserPage *page, uint64_t generation) {
    if (!web_online()) return NO;
    if (!page || page.historyCleared || pages[@(page.load)] != page || page.generation != generation ||
        ![page.view isKindOfClass:WKWebView.class] || page.view.superview || page.errorPage ||
        page.unsafeNavigation || !page.finished || page.saving || page.backupChat ||
        page_activity(page.load) || LinkRelated(page) || FullscreenProtects(page)) return NO;
    // Reloading would lose the pinch and the sideways position.
    if (PagePinched(page)) return NO;
    WKWebView *web = (WKWebView *)page.view;
    return [web.URL.absoluteString isEqual:page.address] && [web.URL.scheme isEqual:@"https"];
}

// Certification exists only on the synchronous callback stack. Loading a new
// document or reattaching the view invalidates both async checks.
bool web_certified(uint64_t load) {
    BrowserPage *page = pages[@(load)];
    return page.approved && canProbe(page, page.approvedGeneration);
}

// The session history a release saves, or nil. A single entry with a state
// object comes back only through WebKit's saved history, so that is kept
// too; if WebKit gives none, the page stays.
static NSData *webReleaseHistory(BrowserPage *page, WKWebView *web, uint32_t *signals) API_AVAILABLE(macos(12.0)) {
    NSData *history = sessionHistory(web);
    if (!history || history.length || !UnloadStateFor(page).stateful) return history;
    id state = web.interactionState;
    if ([state isKindOfClass:NSData.class] && [state length]) return state;
    *signals |= UnloadUnrestorable;
    return history;
}
// The passive check runs once per hidden document. An untouched check, which
// Rust asks for with back-off after ten minutes hidden, runs at most once a minute.
// Hand a complete answer to the coordinator. Certification exists only on
// this synchronous call, which may release the page.
static void webCertify(BrowserPage *page, uint64_t generation, bool simulate, WebReady ready,
                       uint32_t signals, double x, double y, NSArray<NSString *> *entries, NSString *origin) {
    WKWebView *web = (WKWebView *)page.view;
    NSData *history = webReleaseHistory(page, web, &signals);
    if (!history) return;
    // The tab's data, held only if this answer releases the page.
    TabData *data = TabDataFrom(page.address, origin, entries);
    if (data && !history.length) {
        id state = web.interactionState;
        data.history = [state isKindOfClass:NSData.class] && [state length] ? state : nil;
    }
    if (data && tabDataBytes + data.bytes > tabDataLimit) {
        signals |= UnloadUnrestorable;
        TabDataZero(data);
        data = nil;
    }
    tabDataReleasing = data;
    tabDataLoad = page.load;
    page.approvedGeneration = generation;
    page.approved = YES;
    ready(page.tab, page.load, LossyUTF8(page.address), x, y, web.pageZoom, simulate,
          history.length ? history.bytes : NULL, history.length,
          LossyUTF8(historyList(web.backForwardList.backList)),
          LossyUTF8(historyList(web.backForwardList.forwardList)), signals);
    page.approved = NO;
    TabDataZero(tabDataReleasing);
    tabDataReleasing = nil;
}

// The smoke test checks which pages an idle tick probed as untouched.
static NSMutableSet<NSNumber *> *smokeProbed;
void web_probe(uint64_t load, bool simulate, bool untouched, WebReady ready) {
    BrowserPage *page = pages[@(load)];
    uint64_t generation = page.generation;
    if (!canProbe(page, generation) || (untouched ? !UnloadMayProbe(page) : page.probe == generation)) return;
    if (smoke && untouched) [smokeProbed ?: (smokeProbed = [NSMutableSet set]) addObject:@(load)];
    // Once per hidden document, including rejection or a hung web process.
    if (!untouched) page.probe = generation;
    WKWebView *web = (WKWebView *)page.view;
    void (^certify)(uint32_t, double, double, NSArray *, NSString *) = ^(uint32_t signals, double x, double y, NSArray *entries, NSString *origin) {
        webCertify(page, generation, simulate, ready, signals, x, y, entries, origin);
    };
    if (@available(macOS 12.0, *)) {
        [web requestMediaPlaybackStateWithCompletionHandler:^(WKMediaPlaybackState state) {
            // Audible media, including Web Audio, keeps every page. Any media
            // element keeps a passive one.
            BOOL quiet = state == WKMediaPlaybackStateNone || (untouched && !UnloadAudible(page, state));
            if (!quiet || !canProbe(page, generation)) return;
            [web evaluateJavaScript:@"globalThis.readOnlyPosition?.()"
                inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
                completionHandler:^(id value, NSError *error) {
                    if (!canProbe(page, generation)) return;
                    if (!error && state == WKMediaPlaybackStateNone && [value isKindOfClass:NSArray.class] &&
                        [value count] == 3 && [value[0] isEqual:page.address] &&
                        [value[1] isKindOfClass:NSNumber.class] && [value[2] isKindOfClass:NSNumber.class]) {
                        certify(UnloadAnswered | UnloadPassive, [value[1] doubleValue], [value[2] doubleValue], nil, nil);
                        return;
                    }
                    if (untouched) UnloadProbe(page, web, ^BOOL { return canProbe(page, generation); }, certify);
                }];
        }];
    }
}

void web_scroll(uint64_t load, double x, double y, double unloadedZoom) {
    double zoom = PageRestoredZoom(pages[@(load)]); // PageCommands.h
    BrowserPage *page = pages[@(load)];
    if (![page.view isKindOfClass:WKWebView.class] || !page.finished || page.unsafeNavigation) return;
    WKWebView *web = (WKWebView *)page.view;
    web.pageZoom = zoom;
    [web callAsyncJavaScript:@"if(location.href!==expected || !globalThis.readOnlyPosition?.()) return false; window.scrollTo(x,y); return true"
        arguments:@{@"expected":page.address, @"x":@(x), @"y":@(y)}
        inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id passive, NSError *error) {
            // A page released as untouched runs scripts, so the passive check fails.
            if (!error && ![passive boolValue]) UnloadRestoreScroll(page, web, x, y);
        }];
}

// Address strings remain owned by the page for the duration of the Rust call.
const char *pdf_capture(uint64_t load, ReadingPosition *pos) {
    BrowserPage *page = pages[@(load)];
    PDFView *pdf = attachedPDF(page);
    PDFDestination *dest = pdf.currentDestination;
    if (!dest.page) return NULL;
    *pos = page.stamp;
    pos->page = [pdf.document indexForPage:dest.page];
    pos->x = dest.point.x;
    pos->y = dest.point.y;
    pos->zoom = pdf.scaleFactor;
    return pos->page < pdf.document.pageCount && page.address ? LossyUTF8(page.address) : NULL;
}

const char *pdf_pending(uint64_t load) {
    BrowserPage *page = pages[@(load)];
    if (page.checkedPosition || !attachedPDF(page)) return NULL;
    page.checkedPosition = YES;
    return page.address ? LossyUTF8(page.address) : NULL;
}

static void applyReadingPosition(PDFView *pdf, const ReadingPosition *pos, BOOL autoScales) {
    pdf.autoScales = autoScales;
    if (!autoScales) pdf.scaleFactor = pos->zoom;
    [pdf layoutDocumentView];
    PDFPage *target = [pdf.document pageAtIndex:pos->page];
    [pdf goToDestination:[[PDFDestination alloc] initWithPage:target atPoint:NSMakePoint(pos->x,pos->y)]];
}

// Write queued PDF positions once, about 2.5 s after the first change.
static BOOL flushScheduled;
static void command(NSString *line);
void schedule_flush(void) {
    if (flushScheduled) return;
    flushScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        flushScheduled = NO;
        command(@"flush-positions");
    });
}

void pdf_restore(uint64_t load, const ReadingPosition *pos) {
    BrowserPage *page = pages[@(load)];
    PDFView *pdf = attachedPDF(page);
    if (!pdf || !sameFile(page.stamp, *pos) || pos->page >= pdf.document.pageCount) return;
    applyReadingPosition(pdf, pos, NO);
}

void page_close(uint64_t load) {
    NSView *view = pages[@(load)].view;
    [pages[@(load)] detachWebView];
    if (!FullscreenOwnsView(view)) [view removeFromSuperview];
    [pages removeObjectForKey:@(load)];
}

// A typed address keeps the live WebKit view and its back/forward list. The
// coordinator's fresh load ID retires callbacks for the previous address.
void page_navigate(uint64_t tab, uint64_t from, uint64_t to, const char *raw) {
    BrowserPage *page = pages[@(from)];
    NSString *text = [@(raw) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    BOOL local = [text hasPrefix:@"/"] || [text hasPrefix:@"file:"] || [text isEqual:@"about:blank"] || !text.length;
    NSURL *fallback = nil, *url = local ? nil : webURL(text, &fallback);
    BOOL offline = smoke && !loopbackFixture(text) && ![text hasPrefix:@"https://reader.invalid/"];
    if (!url || offline || page.tab != tab || ![page.view isKindOfClass:WKWebView.class]) {
        page_close(from);
        page_open(tab, to, raw);
        return;
    }
    WKWebView *web = (WKWebView *)page.view;
    // Navigating away during a restore: the tab is sent elsewhere and its data
    // dropped, but its saved Back list comes first, as without data.
    if (page.tabDataSeeder) {
        TabDataSeeder *seeder = page.tabDataSeeder;
        [seeder cancel];
        [page hideError];
        if (@available(macOS 12.0, *)) applySavedHistory(page, web, [seeder valueForKey:@"text"], [seeder valueForKey:@"data"]);
        web_forget_tab_data(tab);
    }
    [pages removeObjectForKey:@(from)];
    page.load = to;
    pages[@(to)] = page;
    page.generation++;
    page.finished = page.approved = NO;
    [page.sitePopup close];
    FullscreenLeave(page);
    [page stopBackup];
    [page hideError];
    page.address = url.absoluteString;
    if (smoke && [text hasPrefix:@"https://reader.invalid/"]) {
        // Simulated responses create real history entries without a network.
        if (@available(macOS 12.0, *))
            [web loadSimulatedRequest:[NSURLRequest requestWithURL:url]
                responseHTMLString:UnloadSmokeHTML(text) ?: @"<!doctype html><title>Reading</title><article style='height:5000px'>Study</article>"];
        return;
    }
    [page loadTyped:url fallback:fallback];
}

void page_control(uint64_t load, int action) {
    BrowserPage *page = pages[@(load)];
    NSView *view = page.view;
    if (![view isKindOfClass:WKWebView.class]) return;
    WKWebView *web = (WKWebView *)view;
    // During a restore the page is about to load anyway; Back and Forward
    // wait until its history is back.
    if (page.tabDataSeeder && !page.tabDataSeeder.failed) {
        if (action == -1 || action == 1) [page.tabDataSeeder setValue:@(action) forKey:@"pendingAction"];
        return;
    }
    page.seedListURL = nil;
    if (page.errorPage) {
        if (action == 0 || action == 2) { [page retryError]; return; }
        if (action < 0 && [page backFromError]) return;
    }
    if (action == 2) [web reloadFromOrigin];
    else if (action == 0) [web reload];
    else if (action < 0 && web.canGoBack) [web goBack];
    else if (action > 0 && web.canGoForward) [web goForward];
}

// Observe only the selected view. Replacing this object retires all observations
// before another tab can update the toolbar.
@interface NavigationObserver : NSObject
@property(nonatomic,strong) WKWebView *web;
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,weak) BrowserPage *page;
-(void)refresh;
@end
@implementation NavigationObserver
-(void)refresh {
    ShellView *shell=self.shell;
    if (!shell || shell.navigationObserver!=self || self.page.view!=self.web) return;
    // Back from an error page needs a committed page under a provisional failure. See backFromError.
    [shell setNavigationBack:self.web.canGoBack || (self.page.errorPage.beforeCommit && self.page.committed && self.web.URL)
                     forward:self.web.canGoForward loading:self.web.loading
                      reload:self.web.URL!=nil || self.page.errorPage];
}
-(void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context==(__bridge void *)self) { [self refresh]; return; }
    [super observeValueForKeyPath:key ofObject:object change:change context:context];
}
-(void)dealloc {
    for (NSString *key in @[@"canGoBack",@"canGoForward",@"loading",@"URL"])
        [_web removeObserver:self forKeyPath:key context:(__bridge void *)self];
}
@end

// Stop leaves a restore alone: the seed is brief, and stopping it would leave
// the tab with neither its page nor its data.
static void pageStop(BrowserPage *page, WKWebView *web) {
    if (page.tabDataSeeder && !page.tabDataSeeder.failed) return;
    [web stopLoading];
}
static void bindNavigation(ShellView *shell, BrowserPage *page) {
    NSView *view=page.view;
    if ([view isKindOfClass:WKWebView.class] && ((NavigationObserver *)shell.navigationObserver).web==view) {
        [(NavigationObserver *)shell.navigationObserver refresh]; return;
    }
    shell.navigationObserver=nil; shell.stopNavigation=nil;
    if (![view isKindOfClass:WKWebView.class]) {
        [shell setNavigationBack:NO forward:NO loading:NO reload:NO]; return;
    }
    WKWebView *web=(WKWebView *)view;
    NavigationObserver *observer=[NavigationObserver new];
    observer.web=web; observer.shell=shell; observer.page=page;
    shell.navigationObserver=observer;
    __weak WKWebView *weakWeb=web;
    __weak ShellView *weakShell=shell;
    __weak NavigationObserver *weakObserver=observer;
    __weak BrowserPage *weakPage=page;
    shell.stopNavigation=^{
        if (weakShell.navigationObserver==weakObserver) pageStop(weakPage, weakWeb);
    };
    for (NSString *key in @[@"canGoBack",@"canGoForward",@"loading",@"URL"])
        [web addObserver:observer forKeyPath:key options:0 context:(__bridge void *)observer];
    [observer refresh];
}

#import "FindPage.h"
static void showSiteCard(ShellView *shell, BrowserPage *page) {
    if (!page || page.view.superview!=shell.content) return;
    if (page.sitePopup.shown) { [page.sitePopup close]; return; }
    SiteInfo *card=[SiteInfo new];
    if ([page.view isKindOfClass:WKWebView.class]) {
        WKWebView *web=(WKWebView *)page.view;
        card.web=web;
        card.heading=web.URL.host ?: @"Page information";
        card.pageTitle=web.title ?: card.heading;
        card.paused=page.playbackSuspended;
        __weak BrowserPage *weakPage=page;
        __weak WKWebView *weakWeb=web;
        card.setPlayback=^(BOOL paused) {
            BrowserPage *current=weakPage;
            if (!current || current.view!=weakWeb || current.playbackSuspended==paused) return;
            current.playbackSuspended=paused;
            [weakWeb setAllMediaPlaybackSuspended:paused completionHandler:nil];
        };
    } else {
        BOOL pdf=[page.view isKindOfClass:PDFView.class];
        card.heading=pdf ? @"Local PDF" : @"Page information";
        card.pageTitle=pdf ? [NSURL URLWithString:page.address].lastPathComponent :
            ([page.address isEqual:@"about:blank"] ? @"New Tab" : @"No active website");
    }
    NSPopover *popup=[NSPopover new];
    popup.delegate=page;
    popup.behavior=NSPopoverBehaviorTransient;
    popup.contentViewController=card;
    card.popup=popup;
    [card summary:nil];
    if (!card.web.URL.host.length) popup.contentSize=NSMakeSize(320,108);
    page.sitePopup=popup;
    NSRect anchor=NSMakeRect(120,NSHeight(shell.bounds)-81,MIN(320,NSWidth(shell.bounds)-120),36);
    [popup showRelativeToRect:anchor ofView:shell preferredEdge:NSMinYEdge];
}

void present_window(const char *snapshot, uint64_t load) {
    NSArray *parts = [@(snapshot) componentsSeparatedByString:@"\t"];
    NSString *wid = parts[1];
    NSWindow *w = windows[wid];
    BOOL created = !w;
    if (!w) {
        w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                      NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
            backing:NSBackingStoreBuffered defer:NO];
        w.releasedWhenClosed = NO;
        w.minSize = NSMakeSize(440,280);
        w.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
        w.delegate = (id<NSWindowDelegate>)NSApp.delegate;
        w.contentView = [[ShellView alloc] initWithFrame:w.contentView.bounds];
        ShellPlaceNewWindow(w);
        windows[wid] = w;
    }
    ShellView *shell = (ShellView *)w.contentView;
    shell.bookmarkNodes = bookmarkTree ?: @[];
    shell.recentPages = recentPages ?: @[];
    FullscreenWillPresent(shell, pages[@(load)], created);
    if (![shell.selected isEqual:parts[2]]) {
        for (BrowserPage *old in pages.allValues)
            if (old.view.superview==shell.content) [old.sitePopup close];
    }
    shell.showSiteInfo=^(ShellView *current) { showSiteCard(current,pages[@(load)]); };
    bindNavigation(shell,pages[@(load)]);
    // apply: stashes the previous tab's Find bar while its view is still bound.
    BrowserPage *selectedPage = pages[@(load)];
    shell.errorURL = selectedPage.errorPage.failedURL.absoluteString;
    shell.certificateError = selectedPage.errorPage && selectedPage.certificateError;
    [shell apply:parts];
    [shell layoutSubtreeIfNeeded];
    BrowserPage *page = pages[@(load)];
    NSView *view = FullscreenStandIn(page);
    // Retain the search binding only for the selected view.
    if (shell.content.subviews.firstObject!=view) {
        [shell closeFind];
        bindFind(shell,page.view);
        // A same-page refresh must keep the in-progress swipe overlay.
        for (NSView *old in shell.content.subviews.copy)
            if (old != view) [old removeFromSuperview];
    }
    if (view && view.superview != shell.content) {
        // A brief return to this tab invalidates any outstanding idle probe.
        page.generation++;
        view.frame = shell.content.bounds;
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [shell.content addSubview:view];
        if (page.parkedDocument) {
            PDFView *pdf = (PDFView *)view;
            pdf.document = page.parkedDocument;
            page.parkedDocument = nil;
            if (page.parkedSelection) [pdf setCurrentSelection:page.parkedSelection animate:NO];
            page.parkedSelection = nil;
            ReadingPosition pos = page.parkedPosition;
            applyReadingPosition(pdf, &pos, page.parkedAutoScales);
        }
        if ([page.address isEqual:@"about:blank"]) shell.address.stringValue = @"";
        // The address field for blank tabs and tabs left while editing it,
        // otherwise the page and its last focused element.
        [shell restoreFocusForSelectedTab];
    }
    // ShellView names the window after the selected tab.
    shell.zoomPercent = PageZoomPercent(page);
    if (created && !smoke) [w makeKeyAndOrderFront:nil];
    if ([page.address isEqual:@"about:blank"] && !shell.address.currentEditor)
        shell.address.stringValue = @"";
}

void dismiss_window(uint64_t wid) {
    NSString *key = @(wid).stringValue;
    NSWindow *w = windows[key];
    FullscreenLeaveShell((ShellView *)w.contentView);
    w.delegate = nil;
    [windows removeObjectForKey:key];
    [w close];
}

// Commands are copied before handing control back to the AppKit event loop.
static void command(NSString *line) { sendCommand(LossyUTF8(line)); }
static void enqueue(const char *raw) {
    NSString *line = @(raw);
    dispatch_async(dispatch_get_main_queue(), ^{ command(line); });
}
static void navigate(ShellView *shell, NSString *address) {
    NSData *data = LossyUTF8Data(address);
    NSMutableString *line = [NSMutableString stringWithFormat:@"nav\t%@\t%@\t",shell.wid,shell.selected];
    const unsigned char *bytes = data.bytes;
    for (NSUInteger i=0; i<data.length; i++) [line appendFormat:@"%02x",bytes[i]];
    command(line);
}

void update_menus(const char *json) {
    NSData *data = [@(json) dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *menus = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    bookmarkTree = menus[@"bookmarks"] ?: @[];
    recentPages = menus[@"recent"] ?: @[];
    for (NSWindow *w in windows.allValues)
        { ((ShellView *)w.contentView).bookmarkNodes = bookmarkTree; ((ShellView *)w.contentView).recentPages = recentPages; }
    LibraryRefresh();
}

// Clear Browsing Data → cookies and site data or caches modified since a date.
// Isolated so the engine owner can take it over. Calls done after WebKit finishes.
static void ClearSiteData(WKWebsiteDataStore *store, NSSet<NSString *> *types, NSDate *since, void (^done)(void)) {
    if (!types.count) { done(); return; }
    // Held data counts as session storage of any age: when in doubt, drop it.
    if ([types containsObject:WKWebsiteDataTypeSessionStorage]) web_drop_tab_data();
    [store removeDataOfTypes:types modifiedSince:since completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), done);
    }];
}
static NSSet<NSString *> *siteDataTypes(BOOL cookies, BOOL cache) {
    NSMutableSet *types = [NSMutableSet set];
    if (cookies) [types addObjectsFromArray:@[WKWebsiteDataTypeCookies, WKWebsiteDataTypeLocalStorage,
        WKWebsiteDataTypeSessionStorage, WKWebsiteDataTypeIndexedDBDatabases, WKWebsiteDataTypeWebSQLDatabases,
        WKWebsiteDataTypeServiceWorkerRegistrations]];
    if (cache) [types addObjectsFromArray:@[WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache,
        WKWebsiteDataTypeOfflineWebApplicationCache, WKWebsiteDataTypeFetchCache]];
    return types;
}

static ShellView *frontShell(void) {
    for (NSWindow *w in NSApp.orderedWindows)
        if (w.visible && [w.contentView isKindOfClass:ShellView.class]) return (ShellView *)w.contentView;
    for (NSWindow *w in windows.allValues) return (ShellView *)w.contentView;
    return nil;
}

// The previous quit saved these windows. Ask after the Rust call returns.
void offer_restore(uint32_t windowCount, uint32_t tabCount) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Restore your windows from last time?";
        alert.informativeText = [NSString stringWithFormat:
            @"%u %@ with %u %@ were open when you quit. Each tab loads when you select it.",
            windowCount, windowCount == 1 ? @"window" : @"windows", tabCount, tabCount == 1 ? @"tab" : @"tabs"];
        [alert addButtonWithTitle:@"Restore"];
        [alert addButtonWithTitle:@"Don’t Restore"];
        if (!windowCount) {
            alert.messageText = @"Your previous session couldn’t be read.";
            alert.informativeText = @"Keep it to try again at the next launch. This session won’t replace it. Check Keychain access before restarting.";
            alert.buttons[0].title = @"Keep Saved Session";
            alert.buttons[1].title = @"Delete Saved Session";
        }
        [NSApp activateIgnoringOtherApps:YES];
        NSModalResponse answer = [alert runModal];
        if (windowCount && answer == NSAlertFirstButtonReturn) command(@"session-restore-last");
        else {
            if (answer == NSAlertSecondButtonReturn) command(@"session-forget-last");
            command(@"window");
        }
    });
}

// Open a library entry in a new tab of the frontmost browser window.
static void openFromLibrary(NSString *url) {
    ShellView *shell = nil;
    for (NSWindow *w in NSApp.orderedWindows)
        if ([w.contentView isKindOfClass:ShellView.class]) { shell = (ShellView *)w.contentView; break; }
    if (shell) {
        [shell.window makeKeyAndOrderFront:nil];
        command([@"new\t" stringByAppendingString:shell.wid]);
    } else command(@"window");
    shell = (ShellView *)NSApp.keyWindow.contentView;
    if ([shell isKindOfClass:ShellView.class]) navigate(shell, url);
}

// Prompt access requires explicit opt-in for this document. The local account label is
// user-provided, so recovered text stays in native UI for manual review.
static NSString *conversation(BrowserPage *page) {
    if (![page.view isKindOfClass:WKWebView.class] ||
        pages[@(page.load)] != page) return nil;
    WKWebView *web = (WKWebView *)page.view;
    NSString *url = web.URL.absoluteString;
    NSString *prefix = @"https://chatgpt.com/c/";
    if (web.loading || ![url hasPrefix:prefix]) return nil;
    NSString *chat = [url substringFromIndex:prefix.length];
    if (![chat length] || [chat rangeOfString:@"[^a-zA-Z0-9-]" options:NSRegularExpressionSearch].location != NSNotFound)
        return nil;
    return chat;
}

// Ask WebKit whether the page plays media. A change redraws the speaker.
// A hint that arrives mid-request asks again once the reply lands.
static void sampleMedia(BrowserPage *page, dispatch_group_t checks) {
    if (![page.view isKindOfClass:WKWebView.class]) return;
    WKWebView *web = (WKWebView *)page.view;
    uint64_t generation = page.generation;
    if (@available(macOS 12.0, *)) {
        if (page.checkingMedia) { page.recheckMedia = YES; return; }
        page.checkingMedia = YES;
        page.recheckMedia = NO;
        if (checks) dispatch_group_enter(checks);
        [web requestMediaPlaybackStateWithCompletionHandler:^(WKMediaPlaybackState state) {
            page.checkingMedia = NO;
            if (checks) dispatch_group_leave(checks);
            if (generation != page.generation || pages[@(page.load)] != page) return;
            BOOL playing = UnloadAudible(page, state);
            if (playing != page.playing) { page.playing = playing; scheduleRefresh(); }
            if (page.recheckMedia) sampleMedia(page, nil);
        }];
    }
}

static void sampleActivity(BrowserPage *page, dispatch_group_t checks);
// Visible pages get the full activity check. Background pages are sampled
// only while they show a speaker, so pausing them clears it; the media hint
// script catches background starts without waking idle pages.
static void pollActivity(void) {
    for (BrowserPage *page in pages.allValues) {
        if (page.view.superview) sampleActivity(page, nil);
        else if (page.playing) sampleMedia(page, nil);
    }
}

static void sampleActivity(BrowserPage *page, dispatch_group_t checks) {
    if (![page.view isKindOfClass:WKWebView.class]) return;
    WKWebView *web = (WKWebView *)page.view;
    uint64_t generation = page.generation;
    sampleMedia(page, checks);
    NSString *chat = conversation(page);
    if (!chat) { page.streaming = NO; return; }
    if (page.checkingResponse) return;
    page.checkingResponse = YES;
    if (checks) dispatch_group_enter(checks);
    [web evaluateJavaScript:@"!!document.querySelector('button[data-testid=stop-button]')"
        inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id value, NSError *error) {
            page.checkingResponse = NO;
            if (checks) dispatch_group_leave(checks);
            if (generation == page.generation && [conversation(page) isEqual:chat])
                page.streaming = error || [value boolValue];
        }];
}

static void copyDraft(void *context, const char *text) {
    [(__bridge NSMutableString *)context setString:@(text)];
}

// Save and review are separate requests, so text that cannot cross into Rust
// fails the save instead of turning it into a review. Empty text deletes.
static BOOL saveDraft(NSString *account, NSString *chat, NSString *text) {
    return draftAction(LossyUTF8(account), LossyUTF8(chat), true, text ? LossyUTF8(text) : NULL, NULL, copyDraft);
}
static BOOL reviewDraft(NSString *account, NSString *chat, NSMutableString *review) {
    return draftAction(LossyUTF8(account), LossyUTF8(chat), false, NULL, (__bridge void *)review, copyDraft);
}

static void readPrompt(BrowserPage *page, NSString *account, NSString *chat, BOOL automatic, void (^done)(BOOL)) {
    WKWebView *web = (WKWebView *)page.view;
    uint64_t generation = page.generation;
    uint64_t request = promptRequest;
    NSString *script =
        @"if (location.href !== expected || location.origin !== 'https://chatgpt.com') return null;"
         "const fields = document.querySelectorAll('#prompt-textarea');"
         "if (fields.length !== 1) return null;"
         "const e = fields[0];"
         "if (!e.getClientRects().length || e.closest('[autocomplete]:not([autocomplete=off]),[inert],[aria-hidden=true]') ||"
         "    e.querySelector('input,textarea,select,img,video,audio,[contenteditable=false]')) return null;"
         "const t = e.matches('textarea:enabled:not([readonly])') ? e.value :"
         "    (e.matches('div[contenteditable=true]') && e.isContentEditable ? e.innerText : null);"
         "return t !== null && t.length <= 262144 && !t.includes(String.fromCharCode(0)) ? (t.trim() ? t : '') : null;";
    [web callAsyncJavaScript:script arguments:@{@"expected":[@"https://chatgpt.com/c/" stringByAppendingString:chat]}
        inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id value, NSError *error) {
            if (request != promptRequest || page.generation != generation ||
                ![conversation(page) isEqual:chat] || (automatic && ![page.backupAccount isEqual:account])) {
                done(NO);
                return;
            }
            if (error || ![value isKindOfClass:NSString.class] || (!automatic && ![value length])) {
                if (automatic) [page stopBackup];
                if (!smoke) user_notice("Unable to back up this prompt. Check the editor and keep this tab open.");
                done(NO);
                return;
            }
            // Empty text can also mean a transient editor reset. Only explicit
            // deletion may remove a saved prompt.
            if (automatic && (![value length] || [page.lastBackup isEqual:value])) { done(YES); return; }
            BOOL saved = saveDraft(account, chat, value);
            if (automatic) {
                if (saved) page.lastBackup = value;
                else [page stopBackup];
            }
            done(saved);
        }];
}

static void backupTick(BrowserPage *page, void (^done)(BOOL)) {
    if (!page.backupChat || page.saving) return;
    if (![conversation(page) isEqual:page.backupChat]) { [page stopBackup]; return; }
    page.saving = YES;
    readPrompt(page, page.backupAccount, page.backupChat, YES, ^(BOOL saved) {
        page.saving = NO;
        if (done) done(saved);
    });
}

static void stopMatchingBackups(NSString *account, NSString *chat) {
    promptRequest++;
    for (BrowserPage *other in pages.allValues)
        if ([other.backupChat isEqual:chat] && [other.backupAccount isEqual:account])
            [other stopBackup];
}

static void beginBackup(BrowserPage *page, NSString *account, NSString *chat, void (^done)(BOOL)) {
    stopMatchingBackups(account, chat);
    [page stopBackup];
    page.backupChat = chat;
    page.backupAccount = account;
    backupTick(page, done);
}

static void reviewPrompt(NSString *account, NSString *chat) {
    NSMutableString *text = [NSMutableString string];
    if (!reviewDraft(account, chat, text)) return;
    if (!text.length) { user_notice("No backup found for this label and conversation."); return; }
    NSAlert *panel = [NSAlert new];
    panel.messageText = @"Saved prompt";
    panel.informativeText = @"Select and copy the text you want to recover. Nothing is sent to the page.";
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,440,240)];
    scroll.hasVerticalScroller = YES;
    NSTextView *view = [[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
    view.editable = NO;
    view.selectable = YES;
    view.string = text;
    scroll.documentView = view;
    panel.accessoryView = scroll;
    [panel addButtonWithTitle:@"Done"];
    [panel runModal];
}

static void finishSmoke(int code);
static void checkPDF(ShellView *, NSView *);

// Drive the library bridge with the real Rust library in the isolated profile,
// then clear a synthetic cookie from a throwaway non-persistent store.
static void checkLibrary(ShellView *shell, void (^next)(void)) {
    NSDictionary *star = LibraryRequest(@{@"op":@"star-tab",@"window":@(shell.wid.longLongValue)});
    NSNumber *bookmark = star[@"bookmark"][@"id"];
    if (![star[@"created"] boolValue] || !bookmark || bookmarkTree.count != 1) { finishSmoke(30); return; }
    if (![LibraryRequest(@{@"op":@"star-tab",@"window":@(shell.wid.longLongValue)})[@"bookmark"][@"id"] isEqual:bookmark] ||
        ![LibraryRequest(@{@"op":@"remove",@"id":bookmark})[@"changed"] boolValue] || bookmarkTree.count) { finishSmoke(31); return; }
    if (![LibraryRequest(@{@"op":@"undo"})[@"changed"] boolValue] || bookmarkTree.count != 1) { finishSmoke(32); return; }
    NSArray *entries = LibraryRequest(@{@"op":@"history",@"query":@""})[@"entries"];
    if (![entries isKindOfClass:NSArray.class] || !entries.count ||
        [LibraryRequest(@{@"op":@"history-delete",@"ids":@[@(-1)]})[@"deleted"] integerValue] != 0) { finishSmoke(33); return; }
    WKWebsiteDataStore *store = WKWebsiteDataStore.nonPersistentDataStore;
    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:@{NSHTTPCookieDomain:@"library.invalid",
        NSHTTPCookiePath:@"/", NSHTTPCookieName:@"synthetic", NSHTTPCookieValue:@"1"}];
    if (!cookie) { finishSmoke(34); return; }
    [store.httpCookieStore setCookie:cookie completionHandler:^{
        [store.httpCookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *before) {
            if (before.count != 1) { finishSmoke(34); return; }
            ClearSiteData(store, siteDataTypes(YES, NO), NSDate.distantPast, ^{
                [store.httpCookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *after) {
                    if (after.count) { finishSmoke(35); return; }
                    next();
                }];
            });
        }];
    }];
}
static void checkProtectedField(BrowserPage *page, NSString *chat, ShellView *shell,
                                NSView *original, NSString *updated) {
    [(WKWebView *)original evaluateJavaScript:
        @"document.body.innerHTML = '<input type=password id=prompt-textarea value=secret>'"
        completionHandler:^(id value, NSError *error) {
            if (error) { finishSmoke(12); return; }
            backupTick(page, ^(BOOL accepted) {
                NSMutableString *kept = [NSMutableString string];
                if (accepted || page.backupChat || !reviewDraft(@"test", chat, kept) ||
                    ![kept isEqual:updated] || !saveDraft(@"test", chat, @"")) {
                    finishSmoke(13); return;
                }
                sampleActivity(page, nil);
                checkLibrary(shell, ^{ checkPDF(shell, original); });
            });
        }];
}
// Wait up to three seconds for the first tab's shell title.
static void awaitTabTitle(ShellView *shell, NSString *title, int tries, void (^next)(BOOL)) {
    if ([shell.tabs.firstObject[1] isEqual:title] || tries <= 0) {
        next([shell.tabs.firstObject[1] isEqual:title]);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        awaitTabTitle(shell, title, tries - 1, next);
    });
}
// Any page can produce unpaired UTF-16 surrogates. A draft holding one must
// save as U+FFFD, and a title holding one must not crash the coordinator.
static void checkLoneSurrogate(BrowserPage *page, NSString *chat, ShellView *shell, void (^next)(NSString *)) {
    WKWebView *web = (WKWebView *)page.view;
    [web evaluateJavaScript:@"document.querySelector('#prompt-textarea').innerText='Lone \\uD800 draft'"
        completionHandler:^(id value, NSError *error) {
            if (error) { finishSmoke(17); return; }
            backupTick(page, ^(BOOL saved) {
                NSMutableString *stored = [NSMutableString string];
                if (!saved || !reviewDraft(@"test", chat, stored) || ![stored isEqual:@"Lone \uFFFD draft"]) {
                    finishSmoke(17); return;
                }
                [web evaluateJavaScript:@"document.title='\\uD800 lone surrogate'" completionHandler:^(id v, NSError *e) {
                    if (e) { finishSmoke(18); return; }
                    awaitTabTitle(shell, @"\uFFFD lone surrogate", 60, ^(BOOL shown) {
                        if (!shown) { finishSmoke(18); return; }
                        [web evaluateJavaScript:@"document.title='Offline test'" completionHandler:^(id v2, NSError *e2) {
                            awaitTabTitle(shell, @"Offline test", 60, ^(BOOL restored) {
                                if (e2 || !restored) { finishSmoke(18); return; }
                                puts("Lone surrogate checks passed for page title and draft backup");
                                next(stored);
                            });
                        }];
                    });
                }];
            });
        }];
}
static BOOL startNavigationOnce(void);
static BOOL TypedSmokeOnce(void);
static void finishSmoke(int code) {
    // The address navigation stage runs after every earlier stage has passed.
    if (!code && startNavigationOnce()) return;
    if (!code && LinkSmokeOnce()) return;
    if (!code && TypedSmokeOnce()) return;
    if (!code) code = PageCommandsSmoke();
    result = code;
    [NSApp stop:nil];
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined
        location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil
        subtype:0 data1:0 data2:0] atStart:NO];
}

static BOOL checkLoadingObservers(void);
static BOOL everyWebViewSwipes(void);
#import "NavigationSmoke.h"
#import "TypedSmoke.h"

// The speaker must clear when a page stops playing, visible or not. These
// pages play nothing, so a forced stale flag must be corrected by WebKit.
static void checkMediaHints(BrowserPage *page, void (^next)(void)) {
    WKWebView *web = (WKWebView *)page.view;
    BrowserPage *background = nil;
    for (BrowserPage *candidate in pages.allValues)
        if ([candidate.view isKindOfClass:WKWebView.class] && !candidate.view.superview) background = candidate;
    if (!background) { finishSmoke(65); return; }
    // Smoke mode runs no activity timer, so only the hint can clear this flag.
    page.playing = YES;
    [web evaluateJavaScript:@"typeof window.webkit?.messageHandlers?.mediaHint" inFrame:nil
        inContentWorld:WKContentWorld.pageWorld completionHandler:^(id pageType, NSError *e1) {
        [web evaluateJavaScript:@"window.webkit.messageHandlers.mediaHint.postMessage(0); typeof window.webkit.messageHandlers.mediaHint"
            inFrame:nil inContentWorld:mediaHintWorld() completionHandler:^(id hintType, NSError *e2) {
            // The page's own scripts cannot see the hint bridge.
            if (e1 || e2 || ![pageType isEqual:@"undefined"] || ![hintType isEqual:@"object"]) { finishSmoke(66); return; }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (page.playing) { finishSmoke(67); return; }
                // A background tab that shows a speaker is re-sampled by the poll.
                background.playing = YES;
                pollActivity();
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    if (background.playing) { finishSmoke(68); return; }
                    puts("Media hint and background playback poll checks passed");
                    next();
                });
            });
        }];
    }];
}

// Every live web view has exactly one loading observer and nothing else does.
// Every live WebKit page accepts history swipes, pinches and page full screen.
static BOOL everyWebViewSwipes(void) {
    for (BrowserPage *page in pages.allValues)
        if (PageWebView(page) && !(PageWebView(page).allowsBackForwardNavigationGestures && PageWebView(page).allowsMagnification)) return NO;
    return FullscreenEverywhere();
}
static BOOL checkLoadingObservers(void) {
    NSUInteger web = 0;
    for (BrowserPage *page in pages.allValues) {
        BOOL live = [page.view isKindOfClass:WKWebView.class];
        if (live != page.observingLoading) return NO;
        if (live) web++;
    }
    return web == loadingObservers;
}

#import "UnloadSmoke.h"
#import "TabDataSmoke.h"

static void checkWebIdle(BrowserPage *page) {
    if (![page.address hasPrefix:@"https://reader.invalid/"] || UnloadSmokeHTML(page.address)) return;
    WKWebView *web = (WKWebView *)page.view;
    ShellView *shell = (ShellView *)web.window.contentView;
    NSString *select = [NSString stringWithFormat:@"select\t%@\t%@", shell.wid,shell.selected];
    if (webTest == 1) {
        webTest = 2;
        command([@"new\t" stringByAppendingString:shell.wid]);
        navigate(shell, @"https://reader.invalid/read");
    } else if (webTest == 2) {
        webTest = 3;
        // Zoom through the per-host store (in memory for smoke runs).
        PageCommandRun(@selector(zoomIn:), page);
        PageCommandRun(@selector(zoomIn:), page);
        if (fabs(web.pageZoom-1.25)>.01 || PageZoomForHost(@"reader.invalid") != 1.25) { finishSmoke(29); return; }
        [web evaluateJavaScript:@"window.scrollTo(0,410)" completionHandler:^(id value,NSError *error) {
            if (error) { finishSmoke(20); return; }
            command([@"new\t" stringByAppendingString:shell.wid]);
            NSString *blank = [NSString stringWithFormat:@"select\t%@\t%@", shell.wid,shell.selected];
            command(@"idle");
            if (!pages[@(page.load)] || page.probe) { finishSmoke(21); return; }
            command(@"simulate-idle");
            if (!page.probe) { finishSmoke(22); return; }
            command(select); // Invalidate the in-flight probe before its reply.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                if (!pages[@(page.load)] || web.superview != shell.content) { finishSmoke(23); return; }
                command(blank);
                command(@"simulate-idle");
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{
                    BrowserPage *editor = nil;
                    for (BrowserPage *candidate in pages.allValues)
                        if ([candidate.address isEqual:@"https://reader.invalid/edit"] && candidate.probe) editor = candidate;
                    if (!editor || pages[@(page.load)]) { finishSmoke(24); return; }
                    // While the reader is unloaded at 125 %, another tab on its
                    // host zooms to 150 %; the reader must return at 150 %.
                    PageCommandRun(@selector(zoomIn:), editor);
                    command(select);
                });
            });
        }];
    } else if (webTest == 3) {
        [web evaluateJavaScript:@"window.scrollY" completionHandler:^(id y,NSError *error) {
            if (error || fabs([y doubleValue]-410)>2 || fabs(web.pageZoom-1.5)>.01) {
                finishSmoke(25); return;
            }
            PageCommandRun(@selector(zoomReset:), page);
            // A removed media element must still veto future idle checks.
            [web callAsyncJavaScript:@"const v = document.createElement('video'); document.body.append(v);"
                 "v.remove(); await Promise.resolve(); return globalThis.readOnlyPosition() === null;"
                arguments:@{} inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
                completionHandler:^(id rejected, NSError *err) {
                    if (err || ![rejected boolValue]) { finishSmoke(26); return; }
                    puts("Web idle checks passed including stale probe, editor and media protection, release, scroll and zoom");
                    // Closed, released and replaced pages no longer observe loading.
                    if (!checkLoadingObservers()) { finishSmoke(62); return; }
                    // A burst of activity changes renders once.
                    NSUInteger before = refreshCount;
                    for (int i = 0; i < 3; i++) scheduleRefresh();
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (refreshCount != before + 1) { finishSmoke(63); return; }
                        puts("Tab activity refresh checks passed: one coalesced render, loading observers balanced");
                        checkMediaHints(page, ^{ UnloadSmoke(shell, ^{ TabDataSmoke(shell, ^{ TransferSmoke(shell); }); }); });
                    });
                }];
        }];
    }
}

// Exercise a real WebKit process, a PDFKit view and the Rust coordinator
// without external network access, credentials or a visible window. Address
// navigation uses only a loopback server owned by this process.
static void checkSmoke(BrowserPage *page, NSString *title) {
    if (![page.view isKindOfClass:WKWebView.class] || linkTest || typedTest) return;
    if (navTest) { checkNavigation(page); return; }
    if (webTest) { checkWebIdle(page); return; }
    if (!activeRules) { finishSmoke(5); return; }
    if (![title isEqual:@"Offline test"]) {
        WKWebView *web = (WKWebView *)page.view;
        [web evaluateJavaScript:@"document.title" completionHandler:^(id value, NSError *error) {
            if (error || ![value isEqual:@"Offline test"]) { finishSmoke(6); return; }
            [page publish:value failed:NO];
            dispatch_async(dispatch_get_main_queue(), ^{ checkSmoke(page, value); });
        }];
        return;
    }
    ShellView *shell = (ShellView *)windows.allValues.firstObject.contentView;
    NSView *original = page.view;
    if (original.superview != shell.content || ![shell.tabs.firstObject[1] isEqual:title]) {
        finishSmoke(2); return;
    }
    NSString *chat = conversation(page);
    if (!chat) { finishSmoke(10); return; }
    readPrompt(page, @"test", chat, NO, ^(BOOL saved) {
        NSMutableString *review = [NSMutableString string];
        if (!saved || !reviewDraft(@"test", chat, review) || ![review isEqual:@"Offline draft"]) {
            finishSmoke(11); return;
        }
        beginBackup(page, @"test", chat, ^(BOOL enabled) {
            if (!enabled) { finishSmoke(14); return; }
            [(WKWebView *)original evaluateJavaScript:
                @"document.querySelector('#prompt-textarea').innerText='Updated draft';"
                 "document.body.insertAdjacentHTML('beforeend','<button data-testid=stop-button>Stop</button>')"
                completionHandler:^(id value, NSError *error) {
                    if (error) { finishSmoke(15); return; }
                    sampleActivity(page, nil);
                    backupTick(page, ^(BOOL savedEdit) {
                        NSMutableString *updated = [NSMutableString string];
                        if (!savedEdit || !reviewDraft(@"test",chat,updated) ||
                            ![updated isEqual:@"Updated draft"] || !(page_activity(page.load) & 8)) {
                            finishSmoke(16); return;
                        }
                        checkLoneSurrogate(page, chat, shell, ^(NSString *stored) {
                            checkProtectedField(page, chat, shell, original, stored);
                        });
                    });
                }];
        });
    });
}

// Smoke only: stands in for a form editor that will not end editing.
@interface RefusingResponder : NSView
@property BOOL refuse;
@end
@implementation RefusingResponder
- (instancetype)initWithFrame:(NSRect)frame { if ((self = [super initWithFrame:frame])) _refuse = YES; return self; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)resignFirstResponder { return !self.refuse; }
@end

// The selected page keeps keyboard focus, and the windows saved on quit
// come back lazily once. The extra windows are closed again afterwards.
static BOOL checkQuitSession(ShellView *shell, NSView *original) {
    NSResponder *focus = shell.window.firstResponder;
    if (![focus isKindOfClass:NSView.class] || ![(NSView *)focus isDescendantOf:original]) {
        fprintf(stderr, "The selected page did not have keyboard focus\n"); return NO;
    }
    // The History menu keeps its fixed items and lists recent visits below them.
    [(id<NSMenuDelegate>)NSApp.delegate menuNeedsUpdate:historyMenu];
    if (historyMenu.numberOfItems != historyFixed + (NSInteger)MAX(recentPages.count, 1) ||
        [historyMenu itemAtIndex:3].action != @selector(showHistory:) ||
        [historyMenu itemAtIndex:historyFixed].action != (recentPages.count ? @selector(openRecent:) : NULL)) {
        fprintf(stderr, "History menu items changed\n"); return NO;
    }
    NSSet *before = [NSSet setWithArray:windows.allKeys];
    NSUInteger loaded = pages.count;
    command(@"session-quit-save");
    command(@"session-restore-last");
    NSMutableArray *added = [NSMutableArray array];
    for (NSString *wid in windows) if (![before containsObject:wid]) [added addObject:windows[wid]];
    BOOL ok = added.count == before.count && pages.count == loaded + added.count;
    command(@"session-restore-last");  // Offered once: nothing more to restore.
    ok = ok && windows.count == before.count + added.count;
    for (NSWindow *w in added) [w close];
    return ok && windows.count == before.count && pages.count == loaded;
}

static void checkPDF(ShellView *shell, NSView *original) {
    command([@"bookmark\t" stringByAppendingString:shell.wid]);
    if (recentPages.count != 1 || shell.bookmarkNodes.count != 1) { finishSmoke(7); return; }
    command(@"session-save");
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSUUID.UUID.UUIDString stringByAppendingString:@".pdf"]];
    NSTextField *label = [NSTextField labelWithString:@"Test PDF"];
    label.frame = NSMakeRect(0,0,612,920);
    NSData *pdf = [label dataWithPDFInsideRect:label.bounds];
    PDFDocument *doc = [[PDFDocument alloc] initWithData:pdf];
    PDFDocument *second = [[PDFDocument alloc] initWithData:pdf];
    [doc insertPage:[second pageAtIndex:0] atIndex:1];
    if (![doc writeToFile:path]) { finishSmoke(3); return; }
    NSString *webID = shell.selected;
    command([@"new\t" stringByAppendingString:shell.wid]);
    navigate(shell, path);
    // Wait for the normal PDF commit before advancing the policy clock.
    dispatch_async(dispatch_get_main_queue(), ^{
        PDFView *viewer = (PDFView *)shell.content.subviews.firstObject;
        BOOL opened = [viewer isKindOfClass:PDFView.class] && viewer.document.pageCount == 2;
        if (opened) {
            viewer.autoScales = NO;
            viewer.scaleFactor = 1.5;
            [viewer layoutDocumentView];
            [viewer goToDestination:[[PDFDestination alloc] initWithPage:[viewer.document pageAtIndex:1]
                atPoint:NSMakePoint(0,700)]];
            PDFDestination *before = viewer.currentDestination;
            NSString *pdfID = shell.selected;
            {
                // Switching away from a moved PDF only queues its position.
                // Print the cost of the switch and of the one deferred write.
                NSString *toWeb = [NSString stringWithFormat:@"select\t%@\t%@", shell.wid,webID];
                NSString *toPDF = [NSString stringWithFormat:@"select\t%@\t%@", shell.wid,pdfID];
                double total = 0, worst = 0; int n = 20;
                for (int i = 0; i < n; i++) {
                    [viewer goToDestination:[[PDFDestination alloc] initWithPage:[viewer.document pageAtIndex:i%2]
                        atPoint:NSMakePoint(0, 300 + i*10)]];
                    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
                    command(toWeb);
                    double dt = (CFAbsoluteTimeGetCurrent()-t0)*1000;
                    total += dt; worst = MAX(worst, dt);
                    command(toPDF);
                }
                CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
                command(@"flush-positions");
                printf("MEASURE pdf-switch-away mean=%.2f ms max=%.2f ms n=%d; flush-positions=%.2f ms\n",
                       total/n, worst, n, (CFAbsoluteTimeGetCurrent()-t0)*1000);
                // live.enc is written by the flush, not by the switch.
                [viewer goToDestination:[[PDFDestination alloc] initWithPage:[viewer.document pageAtIndex:0]
                    atPoint:NSMakePoint(0, 640)]];
                command(toWeb);
                command(@"smoke-positions");
                BOOL queued = [lastNotice isEqual:@"positions pending=1 saved=0"];
                command(@"flush-positions");
                command(@"smoke-positions");
                BOOL flushed = [lastNotice isEqual:@"positions pending=0 saved=1"];
                // Quitting writes the visible PDF's position before exit.
                command(toPDF);
                [viewer goToDestination:[[PDFDestination alloc] initWithPage:[viewer.document pageAtIndex:1]
                    atPoint:NSMakePoint(0, 520)]];
                [(id<NSApplicationDelegate>)NSApp.delegate applicationWillTerminate:
                    [NSNotification notificationWithName:NSApplicationWillTerminateNotification object:NSApp]];
                command(@"smoke-positions");
                BOOL quit = [lastNotice isEqual:@"positions pending=0 saved=1"];
                if (!queued || !flushed || !quit) {
                    fprintf(stderr, "PDF position batching failed: %d %d %d\n", queued, flushed, quit);
                    finishSmoke(28); return;
                }
                puts("PDF positions are batched in memory, flushed on demand and written on quit");
                [viewer goToDestination:before];
            }
            command(@"simulate-idle");
            BOOL protected = pages.count == 2 && viewer.superview == shell.content;
            command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid,webID]);
            command(@"idle");
            protected = protected && pages.count == 2 && original.superview == shell.content && !viewer.document;
            command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid,pdfID]);
            protected = protected && viewer.superview == shell.content &&
                [viewer.document indexForPage:viewer.currentDestination.page] == 1 &&
                fabs(viewer.scaleFactor - 1.5) < 0.01 &&
                fabs(before.point.y - viewer.currentDestination.point.y) < 2;
            // A selection keeps even a read-only PDF loaded under pressure.
            viewer.currentSelection = [[viewer.document pageAtIndex:0] selectionForRange:NSMakeRange(0, 4)];
            command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid,webID]);
            command(@"smoke-pressure");
            BOOL selectionKept = pages.count == 2;
            command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid,pdfID]);
            selectionKept = selectionKept && viewer.currentSelection.string.length;
            viewer.currentSelection = nil;
            command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid,webID]);
            // Memory pressure releases it 11 simulated seconds later, not 5 minutes.
            command(@"idle");
            BOOL early = selectionKept && pages.count == 2;
            command(@"smoke-pressure");
            BOOL released = early && pages.count == 1 && shell.tabs.count == 2 && original.superview == shell.content;
            command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid,pdfID]);
            PDFView *restored = (PDFView *)shell.content.subviews.firstObject;
            opened = protected && released && [restored isKindOfClass:PDFView.class] && restored != viewer &&
                [restored.document indexForPage:restored.currentDestination.page] == 1 &&
                fabs(restored.scaleFactor - 1.5) < 0.01 &&
                fabs(before.point.y - restored.currentDestination.point.y) < 2;
        }
        command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid,shell.selected]);
        if (opened) {
            PDFAnnotation *field = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,20,100,40)
                forType:PDFAnnotationSubtypeWidget withProperties:nil];
            field.widgetFieldType = PDFAnnotationWidgetSubtypeText;
            [[doc pageAtIndex:0] addAnnotation:field];
            opened = [doc.dataRepresentation writeToFile:path atomically:YES];
            command(@"reopen");
            PDFView *replacement = (PDFView *)shell.content.subviews.firstObject;
            opened = opened && [replacement isKindOfClass:PDFView.class] && replacement.autoScales &&
                [replacement.document indexForPage:replacement.currentDestination.page] == 0;
            NSString *formID = shell.selected;
            PDFDocument *formDoc = replacement.document;
            PDFAnnotation *widget = nil;
            for (PDFAnnotation *candidate in [formDoc pageAtIndex:0].annotations)
                if ([candidate.widgetFieldType isEqual:PDFAnnotationWidgetSubtypeText]) widget = candidate;
            BrowserPage *form = nil;
            for (BrowserPage *candidate in pages.allValues)
                if (candidate.view == replacement) form = candidate;
            NSString *toForm = [NSString stringWithFormat:@"select\t%@\t%@", shell.wid,formID];
            NSString *toWeb = [NSString stringWithFormat:@"select\t%@\t%@", shell.wid,webID];
            // An editor that will not give up focus keeps the PDF unparked.
            RefusingResponder *stubborn = [[RefusingResponder alloc] initWithFrame:NSMakeRect(0,0,10,10)];
            [replacement addSubview:stubborn];
            [replacement.window makeFirstResponder:stubborn];
            command(toWeb);
            opened = opened && form && replacement.document == formDoc && !form.parkedDocument;
            command(toForm);
            stubborn.refuse = NO;
            [stubborn removeFromSuperview];
            // Type into the form field through PDFKit's own editor, as a student would.
            NSPoint fieldPoint = [replacement convertPoint:[replacement convertPoint:NSMakePoint(70,40)
                fromPage:[formDoc pageAtIndex:0]] toView:nil];
            NSEvent *(^click)(NSEventType) = ^(NSEventType type) {
                return [NSEvent mouseEventWithType:type location:fieldPoint modifierFlags:0
                    timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:replacement.window.windowNumber
                    context:nil eventNumber:0 clickCount:1 pressure:1];
            };
            [NSApp postEvent:click(NSEventTypeLeftMouseUp) atStart:NO];
            [replacement mouseDown:click(NSEventTypeLeftMouseDown)];
            NSResponder *editor = replacement.window.firstResponder;
            BOOL editing = [editor isKindOfClass:NSView.class] && editor != replacement &&
                [(NSView *)editor isDescendantOf:replacement];
            if (editing) [(NSView *)editor insertText:@"typed but unsent"];
            command(toWeb);
            opened = opened && editing && widget && !replacement.document && form.parkedDocument == formDoc &&
                ![replacement.window.firstResponder isKindOfClass:NSClassFromString(@"PDFTextWidgetTextView")];
            command(toForm);
            opened = opened && replacement.document == formDoc && [widget.widgetStringValue isEqual:@"typed but unsent"];
            // A text selection, kept through parking.
            PDFSelection *chosen = [[formDoc pageAtIndex:0] selectionForRange:NSMakeRange(0, 4)];
            replacement.currentSelection = chosen;
            command(toWeb);
            // Parked: rendering surfaces dropped, the document and its edits kept.
            opened = opened && widget && chosen.string.length && form && !replacement.document &&
                form.parkedDocument == formDoc && !pdf_eligible(form.load);
            // Never released, by the idle deadline or under memory pressure.
            command(@"simulate-idle");
            command(@"smoke-pressure");
            opened = opened && pages[@(form.load)] == form;
            command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid,formID]);
            opened = opened && replacement.document == formDoc &&
                [widget.widgetStringValue isEqual:@"typed but unsent"] &&
                [replacement.currentSelection.string isEqual:chosen.string];
            if (opened) puts("Form PDF parked and restored with typed text and selection; a refusing editor kept it unparked");
            command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid,formID]);
        }
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
        BOOL resumed = original.superview == shell.content && pages.count == 1 && shell.tabs.count == 1;
        if (opened && resumed) {
            command(@"diagnostics");
            command(@"session-restore");
            if (windows.count != 2 || pages.count != 2 || original.superview != shell.content) {
                finishSmoke(9); return;
            }
            if (!checkQuitSession(shell, original)) { finishSmoke(27); return; }
            puts("WebKit rules, thumbnail deferral, automatic prompt backup, activity detection, history, bookmark, library bridge, site-data clearing, idle PDF unloading and restoration, tab return, page focus, session restore and quit restore passed");
        }
        if (!opened || !resumed) { finishSmoke(4); return; }
        webTest = 1;
        command([@"new\t" stringByAppendingString:shell.wid]);
        navigate(shell, @"https://reader.invalid/edit");
    });
}

@interface BrowserHost : NSObject <NSApplicationDelegate,NSWindowDelegate,NSMenuDelegate,WKNavigationDelegate,ShellMenuHost,ShellPageCommands>
@property(nonatomic, strong) WKWebView *fixture;
@property(nonatomic, strong) QuitGuard *quitGuard;
@property(nonatomic) BOOL smokeQuitWarning;
@end
@implementation BrowserHost
// Runs inside [app run], after browser_run sets `smoke` and before any window.
// The smoke test keeps the appearance choice in memory.
- (void)applicationWillFinishLaunching:(NSNotification *)note {
    ShellAppearanceSetStore(smoke ? nil : NSUserDefaults.standardUserDefaults);
    ShellAppearanceRestore();
}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
    if (!smoke || web != self.fixture) return;
    [web evaluateJavaScript:
        @"document.querySelector('ytd-thumbnail img').loading === 'lazy' && "
         "document.querySelector('#player img').loading !== 'lazy' && "
         "document.querySelector('video').getAttribute('preload') === 'auto' && "
         "document.querySelector('[loading=eager]') !== null"
        completionHandler:^(id value, NSError *error) {
            if (error || ![value boolValue]) { finishSmoke(19); return; }
            self.fixture = nil;
            navigate((ShellView *)windows.allValues.firstObject.contentView, @"https://example.invalid");
        }];
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    ShellInstallMainMenu(self, &historyMenu, &historyFixed);
    historyMenu.delegate = self;
    LibrarySetOpener(^(NSString *url) { openFromLibrary(url); });
    [NSNotificationCenter.defaultCenter addObserverForName:SiteInfoDataRemoved object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) {
            NSArray *names = note.userInfo[@"names"];
            TabDataDropSites([names isKindOfClass:NSArray.class] ? names : @[]);
        }];
    LibrarySetWebsiteDataClearer(^(BOOL cookies, BOOL cache, NSDate *since, void (^done)(void)) {
        // Tests never touch the persistent store.
        ClearSiteData(smoke ? WKWebsiteDataStore.nonPersistentDataStore : WKWebsiteDataStore.defaultDataStore,
                      siteDataTypes(cookies, cache), since, done);
    });
    LibrarySetHistoryCleared(^(NSString *site) { PageZoomForget(site); });
    command(@"menus");
    // Offers to restore the windows saved at the last quit, or opens a window.
    command(smoke ? @"window" : @"launch");
    if (smoke) {
        // A cap on the whole run: about 50 s with the unload and tab data
        // stages, which need about 35 s of it.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
            fprintf(stderr,"Timed out waiting for WebKit\n"); finishSmoke(1);
        });
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        [config.userContentController addUserScript:youtubeScript];
        self.fixture = [[WKWebView alloc] initWithFrame:NSMakeRect(0,0,800,600) configuration:config];
        self.fixture.navigationDelegate = self;
        [self.fixture loadHTMLString:@"<ytd-thumbnail><img><img loading=eager></ytd-thumbnail>"
            "<div id=player><img class=ytCoreImageHost><video preload=auto></video></div>"
            baseURL:[NSURL URLWithString:@"https://www.youtube.com/watch?v=offline"]];
    } else {
        [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *timer) {
            for (BrowserPage *page in pages.allValues) backupTick(page, nil);
        }];
        watchNetwork();
        // Release eligible tabs early under memory pressure: one per event, then
        // one per idle tick while it lasts. Busy and selected tabs never qualify.
        static dispatch_source_t pressure;
        pressure = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
            DISPATCH_MEMORYPRESSURE_NORMAL | DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
            dispatch_get_main_queue());
        dispatch_source_set_event_handler(pressure, ^{
            unsigned long level = dispatch_source_get_data(pressure);
            command(level & DISPATCH_MEMORYPRESSURE_CRITICAL ? @"pressure\tcritical" :
                    level & DISPATCH_MEMORYPRESSURE_WARN ? @"pressure\twarn" : @"pressure\tnormal");
        });
        dispatch_resume(pressure);
        [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *timer) {
            // Let detached WebKit processes idle. Only PDFs are release candidates.
            pollActivity();
            command(@"idle");
        }];
        [NSApp activateIgnoringOtherApps:YES];
    }
}
- (void)bookmark:(id)sender {
    ShellView *shell = (ShellView *)NSApp.keyWindow.contentView;
    if ([shell isKindOfClass:ShellView.class]) LibraryShowEditor(shell);
}
- (void)bookmarkManager:(id)sender { LibraryShowManager(); }
- (void)importBookmarks:(id)sender { LibraryImport(); }
- (void)showHistory:(id)sender { LibraryShowHistory(); }
- (void)clearBrowsingData:(id)sender { LibraryShowClearData(); }
- (void)prompt:(NSMenuItem *)item {
    BrowserPage *page = nil;
    for (BrowserPage *candidate in pages.allValues)
        if (candidate.view.window == NSApp.keyWindow && candidate.view.superview) { page = candidate; break; }
    if (item.tag == 4) {
        promptRequest++;
        [page stopBackup];
        user_notice("Automatic backup is off for this tab.");
        return;
    }
    NSString *chat = conversation(page);
    if (!chat) { user_notice("Open an existing https://chatgpt.com/c/ conversation first."); return; }
    uint64_t generation = page.generation;
    NSAlert *panel = [NSAlert new];
    panel.messageText = item.title;
    panel.informativeText = @"Enter a local account label. Use the same label for recovery. "
        "Saving replaces this conversation’s backup with plain prompt text only. Delete it manually after sending.";
    if (item.tag == 3) panel.informativeText = @"Enter a local account label. Every two seconds, nonempty prompt text will replace the backup for this label and conversation until you stop or navigate. Delete the backup manually after sending.";
    NSTextField *label = [[NSTextField alloc] initWithFrame:NSMakeRect(0,0,320,26)];
    label.placeholderString = @"Account label";
    panel.accessoryView = label;
    panel.window.initialFirstResponder = label;
    [panel addButtonWithTitle:(@[@"Save", @"Review", @"Delete", @"Start"])[item.tag]];
    [panel addButtonWithTitle:@"Cancel"];
    if ([panel runModal] != NSAlertFirstButtonReturn) return;
    NSString *account = [label.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!account.length || page.generation != generation || ![conversation(page) isEqual:chat]) {
        user_notice("Enter a label and stay on the same conversation."); return;
    }
    if (item.tag == 3) {
        if (page.saving) { user_notice("A draft check is still running. Try again in a moment."); return; }
        beginBackup(page, account, chat, ^(BOOL ok) {
            if (ok) user_notice("Automatic prompt backup is on for this conversation.");
        });
        return;
    }
    if (item.tag == 2) stopMatchingBackups(account, chat);
    if (item.tag == 0) promptRequest++;
    if (item.tag == 0) {
        readPrompt(page, account, chat, NO, ^(BOOL saved) { if (saved) user_notice("Prompt text saved locally."); });
    } else if (item.tag == 1) {
        reviewPrompt(account, chat);
    } else if (saveDraft(account, chat, @"")) {
        user_notice("No backup remains for this label and conversation.");
    }
}
// Saves PDF positions, then the windows, tabs and groups for the next launch.
- (void)applicationWillTerminate:(NSNotification *)note {
    web_drop_tab_data();
    command(@"save-positions");
    command(@"session-quit-save");
    FullscreenLeaveAll();
}
- (BOOL)warnBeforeQuitting {
    if (smoke) return self.smokeQuitWarning;
    id value = [NSUserDefaults.standardUserDefaults objectForKey:@"WarnBeforeQuitting"];
    return value ? [value boolValue] : YES;
}
- (void)toggleQuitWarning:(id)sender {
    BOOL warn = !self.warnBeforeQuitting;
    if (smoke) self.smokeQuitWarning = warn;
    else [NSUserDefaults.standardUserDefaults setBool:warn forKey:@"WarnBeforeQuitting"];
}
// Page commands from the menu bar and the ⋮ menu (PageCommands.h).
- (void)printPage:(id)sender { PageCommandRun(_cmd, PageSelectedIn(PageCommandShell())); }
- (void)savePageAs:(id)sender { PageCommandRun(_cmd, PageSelectedIn(PageCommandShell())); }
- (void)viewSource:(id)sender { PageCommandRun(_cmd, PageSelectedIn(PageCommandShell())); }
- (void)developerTools:(id)sender { PageCommandRun(_cmd, PageSelectedIn(PageCommandShell())); }
- (void)zoomIn:(id)sender { PageCommandRun(_cmd, PageSelectedIn(PageCommandShell())); }
- (void)zoomOut:(id)sender { PageCommandRun(_cmd, PageSelectedIn(PageCommandShell())); }
- (void)zoomReset:(id)sender { PageCommandRun(_cmd, PageSelectedIn(PageCommandShell())); }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (PageCommandHandles(item.action)) return PageCommandValidate(item, PageSelectedIn(PageCommandShell()));
    if (item.action == @selector(toggleQuitWarning:))
        item.state = self.warnBeforeQuitting ? NSControlStateValueOn : NSControlStateValueOff;
    return YES;
}
// Only a ⌘Q key press waits for a hold or a second press. Quit from the menu,
// the Dock or a logout proceeds at once, as in Chrome.
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    NSEvent *event = NSApp.currentEvent;
    if (smoke || !windows.count || !self.warnBeforeQuitting || !QuitGuardIsQuitKey(event)) return NSTerminateNow;
    if (!self.quitGuard) self.quitGuard = [QuitGuard new];
    return QuitGuardTrack(self.quitGuard, event) ? NSTerminateNow : NSTerminateCancel;
}
- (void)saveSession:(id)sender { command(@"session-save"); }
- (void)restoreSession:(id)sender { command(@"session-restore"); }
- (void)diagnostics:(id)sender {
    dispatch_group_t checks = dispatch_group_create();
    for (BrowserPage *page in pages.allValues) sampleActivity(page, checks);
    // An unresponsive renderer must not hold up diagnostics indefinitely.
    __block BOOL shown = NO;
    dispatch_block_t show = ^{
        if (!shown) { shown = YES; command(@"diagnostics"); }
    };
    dispatch_group_notify(checks, dispatch_get_main_queue(), show);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), show);
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu != historyMenu) return;
    command(@"menus");
    // Keep Back, Forward, Show All History, Clear Browsing Data and separators.
    while (menu.numberOfItems > historyFixed) [menu removeItemAtIndex:historyFixed];
    if (!recentPages.count) [menu addItemWithTitle:@"No Recent Visits" action:nil keyEquivalent:@""];
    for (NSDictionary *entry in recentPages) {
        NSString *title = [entry[@"title"] length] ? entry[@"title"] : entry[@"url"];
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(openRecent:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = entry[@"url"];
        item.toolTip = entry[@"url"];
    }
}
- (void)openRecent:(NSMenuItem *)item {
    if (LinkOpenFromMenu(item.representedObject)) return;
    ShellView *shell = (ShellView *)NSApp.keyWindow.contentView;
    if (![shell isKindOfClass:ShellView.class]) {
        command(@"window");
        shell = (ShellView *)NSApp.keyWindow.contentView;
    }
    if ([shell isKindOfClass:ShellView.class]) navigate(shell,item.representedObject);
}
- (void)newWindow:(id)sender { command(@"window"); }
// File menu items for keys the ShellView monitor handles in browser windows.
// These run from a click or while another window, such as History, is key.
- (void)newTabFromMenu:(id)sender {
    ShellView *shell = frontShell();
    if (!shell) { command(@"window"); return; }
    [shell.window makeKeyAndOrderFront:nil];
    command([@"new\t" stringByAppendingString:shell.wid]);
}
- (void)reopenClosedTab:(id)sender { command(@"reopen"); }
- (void)openLocation:(id)sender {
    if (!frontShell()) command(@"window");
    ShellView *shell = frontShell();
    if (!shell) return;
    [shell.window makeKeyAndOrderFront:nil];
    shell.stripFocus = NO;
    [shell.window makeFirstResponder:shell.address];
    [shell.address selectText:nil];
}
// ⌘W closes the selected tab, or a History, Bookmarks or Downloads window.
- (void)closeTabOrWindow:(id)sender {
    NSWindow *key = NSApp.keyWindow;
    ShellView *shell = (ShellView *)key.contentView;
    if (![shell isKindOfClass:ShellView.class]) [key performClose:sender];
    else if (shell.selected.length) command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid, shell.selected]);
}
- (void)openPDF:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[UTTypePDF];
    if ([panel runModal] != NSModalResponseOK) return;
    ShellView *shell = (ShellView *)NSApp.keyWindow.contentView;
    if ([shell isKindOfClass:ShellView.class]) command([@"new\t" stringByAppendingString:shell.wid]);
    else { command(@"window"); shell = (ShellView *)NSApp.keyWindow.contentView; }
    if ([shell isKindOfClass:ShellView.class]) navigate(shell, panel.URL.absoluteString);
}
- (void)windowWillClose:(NSNotification *)note {
    ShellView *shell = (ShellView *)[note.object contentView];
    FullscreenLeaveShell(shell);
    [windows removeObjectForKey:shell.wid];
    command([@"closewindow\t" stringByAppendingString:shell.wid]);
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    if (!visible) command(@"window");
    return YES;
}
@end

int browser_run(ShellCommandSink sink, PageReport callback, bool (*refresh)(void), DraftAction draft, bool test, const char *rules, const char *youtube, const char *passive) {
    @autoreleasepool {
        smoke = test;
        passiveScript = [[WKUserScript alloc] initWithSource:@(passive)
            injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES
            inContentWorld:WKContentWorld.defaultClientWorld];
        youtubeScript = [[WKUserScript alloc] initWithSource:@(youtube)
            injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES
            inContentWorld:WKContentWorld.defaultClientWorld];
        sendCommand = sink;
        report = callback;
        refreshTabs = refresh;
        draftAction = draft;
        pages = [NSMutableDictionary dictionary];
        windows = [NSMutableDictionary dictionary];
        // Bookmarks bar and window frame. The smoke test keeps them in memory.
        ShellUsePreferences(PagePreferencesStore(smoke));
        ShellSetQueuedCommandSink(enqueue);
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) BrowserHost *host = [BrowserHost new];
        app.delegate = host;
        [app setActivationPolicy:smoke ? NSApplicationActivationPolicyAccessory : NSApplicationActivationPolicyRegular];
        // Install a single compiled ruleset before any WebKit view is created.
        __block BOOL complete = NO;
        WKContentRuleListStore *store = [WKContentRuleListStore defaultStore];
        NSString *identifier = smoke ? @"ChromeRewrite.offline-test" : @"ChromeRewrite.starter-1";
        [store compileContentRuleListForIdentifier:identifier encodedContentRuleList:@(rules)
            completionHandler:^(WKContentRuleList *list, NSError *error) {
                activeRules = list;
                complete = YES;
            }];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
        while (!complete && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        if (!activeRules) {
            fprintf(stderr,"Could not initialize content filtering.\n");
            return 8;
        }
        [app run];
        return result;
    }
}
