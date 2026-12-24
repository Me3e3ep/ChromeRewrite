// File uploads, downloads and the transfer activity signal.
// Included once by Browser.m after the BrowserPage interface. Browser.m calls
// TransferAttach, TransferDecideAction, TransferInterrupted and TransferActivity.

static void finishSmoke(int code);
static void command(NSString *line);
static void navigate(ShellView *shell, NSString *address);
uint32_t page_activity(uint64_t load);

// page_activity bit for real transfers. Bit 4 remains page loading.
static const uint32_t TransferActivityFlag = 16;
// Smoke tests answer the open panel with these files instead of showing it.
static NSArray<NSURL *> *transferTestFiles;

@interface TransferRecord : DownloadItem
@property(nonatomic, strong) WKDownload *download;
// Weak so a closed tab does not keep its page alive. Keyed by page rather than
// load ID, so state survives if a page is ever re-keyed in place.
@property(nonatomic, weak) BrowserPage *page;
@property(nonatomic, copy) NSURL *origin;
@property BOOL cancelling;
@end
@implementation TransferRecord
@end

@interface TransferCenter : NSObject <WKDownloadDelegate, NSPopoverDelegate>
@property(nonatomic, strong) NSMutableArray<TransferRecord *> *records;
@property(nonatomic, strong) NSMutableSet<NSString *> *reserved;
// Loads whose navigation response was turned into a download. WebKit then
// reports WebKitErrorFrameLoadInterruptedByPolicyChange, which is not a failure.
@property(nonatomic, strong) NSHashTable<BrowserPage *> *converting;
// Page -> origin of the document where the user picked files to upload.
@property(nonatomic, strong) NSMapTable<BrowserPage *, NSString *> *uploads;
// Page -> "origin type" -> decision for camera and microphone requests.
@property(nonatomic, strong) NSMapTable<BrowserPage *, NSMutableDictionary *> *capture;
@property(nonatomic, strong) NSURL *directory;
@property(nonatomic, strong) DownloadList *list;
@property(nonatomic, strong) NSPopover *popover;
@property(nonatomic, strong) NSTimer *timer;
+ (instancetype)shared;
- (void)cancel:(TransferRecord *)record;
@end

static NSString *originOf(NSURL *url) {
    if (!url.scheme.length || !url.host.length) return nil;
    return [NSString stringWithFormat:@"%@://%@:%@", url.scheme.lowercaseString, url.host.lowercaseString,
            url.port ?: ([url.scheme.lowercaseString isEqual:@"https"] ? @443 : @80)];
}

// Keep a name WebKit suggested, but never a path, a hidden file or an empty name.
static NSString *TransferSafeName(NSString *suggested) {
    NSMutableString *name = [NSMutableString string];
    NSString *last = [LossyUnicode(suggested) stringByReplacingOccurrencesOfString:@"\\" withString:@"/"].lastPathComponent ?: @"";
    for (NSUInteger i = 0; i < last.length; i++) {
        unichar c = [last characterAtIndex:i];
        [name appendString:(c < 32 || c == 127 || c == '/' || c == ':') ? @"_" : [NSString stringWithCharacters:&c length:1]];
    }
    NSString *trimmed = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    while ([trimmed hasPrefix:@"."]) trimmed = [trimmed substringFromIndex:1];
    if (!trimmed.length) trimmed = @"download";
    // APFS allows 255 UTF-8 bytes. Leave room for " (999)".
    while ([trimmed lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 240) {
        NSString *ext = trimmed.pathExtension;
        NSString *stem = trimmed.stringByDeletingPathExtension;
        if (stem.length < 2) { trimmed = [trimmed substringToIndex:trimmed.length - 1]; continue; }
        stem = [stem substringToIndex:[stem rangeOfComposedCharacterSequenceAtIndex:stem.length - 1].location];
        trimmed = ext.length && ext.length < 16 ? [stem stringByAppendingPathExtension:ext] : stem;
    }
    return trimmed;
}

// "notes.txt" -> "notes (1).txt", "data.tar.gz" -> "data (1).tar.gz".
static NSString *TransferNumbered(NSString *name, NSUInteger n) {
    if (!n) return name;
    NSString *ext = name.pathExtension;
    NSString *stem = name.stringByDeletingPathExtension;
    if (ext.length && [stem.pathExtension.lowercaseString isEqual:@"tar"]) {
        ext = [@"tar." stringByAppendingString:ext];
        stem = stem.stringByDeletingPathExtension;
    }
    if (!stem.length) { stem = name; ext = @""; }
    NSString *numbered = [NSString stringWithFormat:@"%@ (%lu)", stem, (unsigned long)n];
    return ext.length ? [numbered stringByAppendingFormat:@".%@", ext] : numbered;
}

static NSURL *TransferDestination(NSURL *directory, NSString *suggested, NSSet<NSString *> *reserved) {
    NSString *name = TransferSafeName(suggested);
    for (NSUInteger n = 0; n < 1000; n++) {
        NSString *path = [directory.path stringByAppendingPathComponent:TransferNumbered(name, n)];
        // lstat also catches dangling symbolic links, which fileExistsAtPath follows.
        struct stat info;
        if (![reserved containsObject:path] && lstat(path.fileSystemRepresentation, &info) != 0 && errno == ENOENT)
            return [NSURL fileURLWithPath:path];
    }
    return nil;
}

static BOOL TransferAttachment(NSURLResponse *response) {
    if (![response isKindOfClass:NSHTTPURLResponse.class]) return NO;
    NSString *value = [(NSHTTPURLResponse *)response valueForHTTPHeaderField:@"Content-Disposition"];
    NSString *kind = [[value componentsSeparatedByString:@";"].firstObject
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return [kind.lowercaseString isEqual:@"attachment"];
}

static void TransferShowDownloads(ShellView *shell, NSView *anchor);

@implementation TransferCenter
+ (instancetype)shared {
    static TransferCenter *center;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        center = [TransferCenter new];
        center.records = [NSMutableArray array];
        center.reserved = [NSMutableSet set];
        center.converting = [NSHashTable weakObjectsHashTable];
        center.uploads = [NSMapTable weakToStrongObjectsMapTable];
        center.capture = [NSMapTable weakToStrongObjectsMapTable];
        if (smoke) {
            NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                [@"ChromeRewrite-downloads-" stringByAppendingString:NSUUID.UUID.UUIDString]];
            center.directory = [NSURL fileURLWithPath:dir isDirectory:YES];
        } else {
            center.directory = [NSFileManager.defaultManager URLForDirectory:NSDownloadsDirectory
                inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:nil];
        }
        center.list = [DownloadList new];
        __weak TransferCenter *weak = center;
        center.list.cancel = ^(DownloadItem *item) {
            if ([item isKindOfClass:TransferRecord.class]) [weak cancel:(TransferRecord *)item];
        };
        center.list.clear = ^{
            [weak.records filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(TransferRecord *r, id _) {
                return r.state == DownloadActive;
            }]];
            [weak refresh];
        };
        if (smoke) center.list.openFolder = ^{};
    });
    return center;
}
- (TransferRecord *)recordFor:(WKDownload *)download {
    for (TransferRecord *r in self.records) if (r.download == download) return r;
    return nil;
}
- (NSUInteger)activeForPage:(BrowserPage *)page {
    NSUInteger n = 0;
    for (TransferRecord *r in self.records) if (page && r.state == DownloadActive && r.page == page) n++;
    return n;
}
- (BOOL)anyActive {
    for (TransferRecord *r in self.records) if (r.state == DownloadActive) return YES;
    return NO;
}
- (void)adopt:(WKDownload *)download from:(BrowserPage *)owner page:(NSURL *)page {
    download.delegate = self;
    TransferRecord *r = [TransferRecord new];
    r.download = download;
    r.page = owner;
    r.state = DownloadActive;
    r.expected = -1;
    NSURL *source = download.originalRequest.URL;
    r.name = TransferSafeName(source.lastPathComponent);
    // Quarantine records the site, not the full page or file address.
    NSURL *origin = [@[@"http", @"https"] containsObject:page.scheme.lowercaseString] ? page : source;
    if ([@[@"http", @"https"] containsObject:origin.scheme.lowercaseString] && origin.host.length)
        r.origin = [NSURL URLWithString:[NSString stringWithFormat:@"%@://%@/", origin.scheme.lowercaseString, origin.host]];
    [self.records insertObject:r atIndex:0];
    // Bound the session list. Active transfers are never dropped.
    while (self.records.count > 50) {
        NSUInteger old = [self.records indexOfObjectWithOptions:NSEnumerationReverse
            passingTest:^BOOL(TransferRecord *x, NSUInteger i, BOOL *stop) { return x.state != DownloadActive; }];
        if (old == NSNotFound) break;
        [self.records removeObjectAtIndex:old];
    }
    [self refresh];
    if (!smoke && NSApp.isActive) {
        ShellView *shell = (ShellView *)NSApp.keyWindow.contentView;
        if ([shell isKindOfClass:ShellView.class]) TransferShowDownloads(shell, [shell viewWithTag:33]);
    }
}
- (void)refresh {
    for (TransferRecord *r in self.records) {
        if (r.state != DownloadActive || !r.download) continue;
        NSProgress *p = r.download.progress;
        r.received = p.completedUnitCount;
        if (p.totalUnitCount > 0) r.expected = p.totalUnitCount;
    }
    self.list.items = self.records;
    if (self.popover.shown) self.popover.contentSize = self.list.preferredContentSize;
    BOOL active = self.anyActive;
    for (NSWindow *w in windows.allValues) {
        ShellView *shell = (ShellView *)w.contentView;
        if ([shell isKindOfClass:ShellView.class] && shell.downloadsActive != active) shell.downloadsActive = active;
    }
    if (active && !self.timer) {
        __weak TransferCenter *weak = self;
        self.timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) { [weak refresh]; }];
    } else if (!active) {
        [self.timer invalidate];
        self.timer = nil;
    }
}
- (void)finish:(TransferRecord *)r state:(DownloadState)state {
    if (r.state != DownloadActive) return;
    r.received = r.download.progress.completedUnitCount;
    r.state = state;
    r.download.delegate = nil;
    r.download = nil;
    if (r.file) [self.reserved removeObject:r.file.path];
    if (state == DownloadDone && r.file) {
        NSNumber *size = nil;
        if ([r.file getResourceValue:&size forKey:NSURLFileSizeKey error:nil] && size) r.received = size.longLongValue;
        NSMutableDictionary *q = [@{
            (__bridge NSString *)kLSQuarantineAgentNameKey: @"ChromeRewrite",
            (__bridge NSString *)kLSQuarantineTypeKey: (__bridge NSString *)kLSQuarantineTypeWebDownload,
        } mutableCopy];
        if (r.origin) q[(__bridge NSString *)kLSQuarantineOriginURLKey] = r.origin;
        [r.file setResourceValue:q forKey:NSURLQuarantinePropertiesKey error:nil];
    } else if (r.file) {
        // No resume support yet, so a partial file is only clutter.
        [NSFileManager.defaultManager removeItemAtURL:r.file error:nil];
    }
    [self refresh];
}
- (void)cancel:(TransferRecord *)r {
    if (r.state != DownloadActive || r.cancelling) return;
    r.cancelling = YES;
    WKDownload *download = r.download;
    [download cancel:^(NSData *resume) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self finish:r state:DownloadCancelled]; });
    }];
    if (!download) [self finish:r state:DownloadCancelled];
}
- (void)download:(WKDownload *)download decideDestinationUsingResponse:(NSURLResponse *)response
    suggestedFilename:(NSString *)suggested completionHandler:(void (^)(NSURL *))done {
    TransferRecord *r = [self recordFor:download];
    [NSFileManager.defaultManager createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *file = r && !r.cancelling ? TransferDestination(self.directory, suggested, self.reserved) : nil;
    if (file) {
        [self.reserved addObject:file.path];
        r.file = file;
        r.name = file.lastPathComponent;
        if (response.expectedContentLength > 0) r.expected = response.expectedContentLength;
    }
    [self refresh];
    // A nil destination cancels the download, and WebKit reports the failure.
    done(file);
}
- (void)downloadDidFinish:(WKDownload *)download {
    TransferRecord *r = [self recordFor:download];
    if (r) [self finish:r state:r.cancelling ? DownloadCancelled : DownloadDone];
}
- (void)download:(WKDownload *)download didFailWithError:(NSError *)error resumeData:(NSData *)resume {
    TransferRecord *r = [self recordFor:download];
    if (r) [self finish:r state:r.cancelling ? DownloadCancelled : DownloadFailed];
}
- (void)popoverDidClose:(NSNotification *)note {
    if (note.object == self.popover) self.popover = nil;
}
@end

static void TransferShowDownloads(ShellView *shell, NSView *anchor) {
    TransferCenter *center = TransferCenter.shared;
    if (center.popover.shown) {
        [center.popover close];
        return;
    }
    [center refresh];
    NSPopover *popup = [NSPopover new];
    popup.behavior = NSPopoverBehaviorTransient;
    popup.contentViewController = center.list;
    popup.contentSize = center.list.preferredContentSize;
    popup.delegate = center;
    center.popover = popup;
    if (anchor.window) [popup showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSMinYEdge];
}

__attribute__((constructor)) static void TransferInstall(void) {
    ShellSetDownloadsHandler(TransferShowDownloads);
}

// Uploads leave no WebKit signal after the panel closes. Keep the tab protected
// while its document can still be sending them: until it leaves the origin
// where the user picked files, or closes.
uint32_t TransferActivity(uint64_t load) {
    TransferCenter *center = TransferCenter.shared;
    BrowserPage *page = pages[@(load)];
    if (!page) return 0;
    NSString *upload = [center.uploads objectForKey:page];
    NSURL *current = [page.view isKindOfClass:WKWebView.class] ? ((WKWebView *)page.view).URL : nil;
    if (upload && ![originOf(current) isEqual:upload]) [center.uploads removeObjectForKey:page];
    return ([center.uploads objectForKey:page] || [center activeForPage:page]) ? TransferActivityFlag : 0;
}

static BOOL TransferDecideAction(BrowserPage *page, WKNavigationAction *action,
                                 void (^decide)(WKNavigationActionPolicy)) {
    NSString *scheme = action.request.URL.scheme.lowercaseString;
    BOOL web = [@[@"http", @"https"] containsObject:scheme];
    // <a download> may name blob: or data: content created by the page itself.
    // Option-click downloads a web link, as in Chrome and Safari.
    BOOL wanted = action.shouldPerformDownload && (web || [@[@"blob", @"data"] containsObject:scheme]);
    wanted = wanted || (web && action.navigationType == WKNavigationTypeLinkActivated &&
                        (action.modifierFlags & NSEventModifierFlagOption));
    if (!wanted) return NO;
    decide(WKNavigationActionPolicyDownload);
    return YES;
}

static BOOL TransferInterrupted(BrowserPage *page, NSError *error) {
    // WebKitErrorFrameLoadInterruptedByPolicyChange
    if (![error.domain isEqual:@"WebKitErrorDomain"] || error.code != 102 ||
        ![TransferCenter.shared.converting containsObject:page]) return NO;
    [TransferCenter.shared.converting removeObject:page];
    return YES;
}

// Attachments and types WebKit cannot display become downloads. Returns NO
// without deciding otherwise, so another response policy can run after it.
static BOOL TransferDecideResponse(BrowserPage *page, WKNavigationResponse *response,
                                   void (^decide)(WKNavigationResponsePolicy)) {
    if (response.canShowMIMEType && !TransferAttachment(response.response)) return NO;
    [TransferCenter.shared.converting addObject:page];
    decide(WKNavigationResponsePolicyDownload);
    return YES;
}

@interface BrowserPage (Transfers) <WKUIDelegate>
@end
@implementation BrowserPage (Transfers)
// BrowserPage must not implement this selector itself. Code needing its own
// response policy should replace this method and call TransferDecideResponse first.
- (void)webView:(WKWebView *)web decidePolicyForNavigationResponse:(WKNavigationResponse *)response
  decisionHandler:(void (^)(WKNavigationResponsePolicy))decide {
    // Kept until the document commits. See shownTitle.
    if (response.forMainFrame) self.pendingPDFTitle = PageTitleForResponse(response.response) ?: @"";
    if (!TransferDecideResponse(self, response, decide)) decide(WKNavigationResponsePolicyAllow);
}
- (void)webView:(WKWebView *)web navigationAction:(WKNavigationAction *)action didBecomeDownload:(WKDownload *)download {
    [TransferCenter.shared adopt:download from:self page:web.URL];
}
- (void)webView:(WKWebView *)web navigationResponse:(WKNavigationResponse *)response didBecomeDownload:(WKDownload *)download {
    [TransferCenter.shared adopt:download from:self page:web.URL];
}
// Without this method WebKit disables <input type=file> on macOS.
- (void)webView:(WKWebView *)web runOpenPanelWithParameters:(WKOpenPanelParameters *)parameters
    initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(NSArray<NSURL *> *))done {
    __weak BrowserPage *weak = self;
    NSString *origin = originOf(web.URL);
    void (^picked)(NSArray<NSURL *> *) = ^(NSArray<NSURL *> *files) {
        BrowserPage *page = weak;
        if (files.count && origin && page) [TransferCenter.shared.uploads setObject:origin forKey:page];
        done(files.count ? files : nil);
    };
    if (smoke) { picked(transferTestFiles); return; }
    // A sheet on WebKit's full screen window would outlive that window.
    FullscreenLeave(self);
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = parameters.allowsDirectories;
    panel.allowsMultipleSelection = parameters.allowsMultipleSelection;
    panel.prompt = @"Upload";
    if (web.URL.host.length) panel.message = [NSString stringWithFormat:@"Choose files to upload to %@.", web.URL.host];
    void (^finish)(NSModalResponse) = ^(NSModalResponse result) {
        picked(result == NSModalResponseOK ? panel.URLs : nil);
    };
    if (web.window) [panel beginSheetModalForWindow:web.window completionHandler:finish];
    else finish([panel runModal]);
}
// Ask once per tab, site and device. Decisions are not stored on disk.
- (void)webView:(WKWebView *)web requestMediaCapturePermissionForOrigin:(WKSecurityOrigin *)origin
    initiatedByFrame:(WKFrameInfo *)frame type:(WKMediaCaptureType)type
    decisionHandler:(void (^)(WKPermissionDecision))decide API_AVAILABLE(macos(12.0)) {
    NSString *key = [NSString stringWithFormat:@"%@://%@:%ld %ld", origin.protocol, origin.host, (long)origin.port, (long)type];
    NSMutableDictionary *known = [TransferCenter.shared.capture objectForKey:self];
    if (known[key]) { decide([known[key] integerValue]); return; }
    if (smoke || !web.window || !origin.host.length) { decide(WKPermissionDecisionDeny); return; }
    FullscreenLeave(self);
    NSString *device = type == WKMediaCaptureTypeCamera ? @"camera" :
        type == WKMediaCaptureTypeMicrophone ? @"microphone" : @"camera and microphone";
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Allow %@ to use your %@?", origin.host, device];
    alert.informativeText = frame.isMainFrame ? @"The choice applies to this tab until you close it." :
        [NSString stringWithFormat:@"An embedded frame from %@ is asking. The choice applies to this tab until you close it.", origin.host];
    [alert addButtonWithTitle:@"Allow"];
    [alert addButtonWithTitle:@"Don’t Allow"];
    __weak BrowserPage *weak = self;
    [alert beginSheetModalForWindow:web.window completionHandler:^(NSModalResponse result) {
        WKPermissionDecision decision = result == NSAlertFirstButtonReturn ? WKPermissionDecisionGrant : WKPermissionDecisionDeny;
        BrowserPage *page = weak;
        if (page) {
            NSMutableDictionary *store = [TransferCenter.shared.capture objectForKey:page] ?: [NSMutableDictionary dictionary];
            store[key] = @(decision);
            [TransferCenter.shared.capture setObject:store forKey:page];
        }
        decide(decision);
    }];
}
@end

static void TransferAttach(BrowserPage *page, WKWebView *web) {
    web.UIDelegate = page;
}

// ---- Offline smoke test --------------------------------------------------
// A loopback HTTP/1.0 server supplies attachments and a slow download. Files
// land in a temporary directory, never in ~/Downloads.
typedef NSData *(^TransferRoute)(NSString *path, int fd);
static int transferServe(TransferRoute route) {
    int s = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a = {0};
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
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
                        NSData *d = route(@(path), c);
                        if (d) write(c, d.bytes, d.length);
                    }
                }
                close(c);
            });
        }
    });
    return ntohs(a.sin_port);
}

static NSData *transferResponse(NSString *headers, NSString *body) {
    NSData *b = [body dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *d = [[[NSString stringWithFormat:@"HTTP/1.0 200 OK\r\n%@Content-Length: %lu\r\n\r\n",
        headers, (unsigned long)b.length] dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [d appendData:b];
    return d;
}

static NSData *transferFixture(NSString *path, int fd) {
    if ([path isEqual:@"/att"])
        return transferResponse(@"Content-Type: text/plain\r\nContent-Disposition: attachment; filename=\"notes.txt\"\r\n", @"attached");
    if ([path isEqual:@"/zip"]) return transferResponse(@"Content-Type: application/zip\r\n", @"PK");
    if ([path hasPrefix:@"/slow"]) {
        const char *head = "HTTP/1.0 200 OK\r\nContent-Type: application/octet-stream\r\n"
            "Content-Disposition: attachment; filename=slow.bin\r\nContent-Length: 400000\r\n\r\n";
        if (write(fd, head, strlen(head)) < 0) return nil;
        char chunk[10000] = {0};
        for (int i = 0; i < 40; i++) {
            if (write(fd, chunk, sizeof chunk) < 0) break;
            usleep(60000);
        }
        return nil;
    }
    return transferResponse(@"Content-Type: text/html\r\n",
        @"<!doctype html><title>Transfers</title><input type=file id=f multiple>"
         "<a id=d download=notes.txt href='data:text/plain,hello'>data</a><a id=b>blob</a><a id=lone href='data:text/plain,lone'>lone</a>"
         "<a id=att href=/att>attachment</a><a id=zip href=/zip>zip</a><a id=slow href=/slow>slow</a>"
         "<script>b.href=URL.createObjectURL(new Blob(['blob body'],{type:'application/octet-stream'}));"
         "b.download='blob.bin';lone.download='x\\uD800y.txt';f.onchange=async()=>{window.picked=f.files.length+':'+f.files[0].name+':'+await f.files[0].text()};"
         "</script>");
}

static NSString *transferUpload;
// Remove the temporary download folder and upload fixture on every exit.
static void transferCleanup(void) {
    [NSFileManager.defaultManager removeItemAtURL:TransferCenter.shared.directory error:nil];
    if (transferUpload) [NSFileManager.defaultManager removeItemAtPath:transferUpload error:nil];
}
static void transferFail(int code) {
    transferCleanup();
    finishSmoke(code);
}

static void transferWait(BOOL (^ready)(void), double seconds, int code, dispatch_block_t then) {
    if (ready()) { then(); return; }
    if (seconds <= 0) {
        fprintf(stderr, "Transfer check %d timed out\n", code);
        for (TransferRecord *r in TransferCenter.shared.records)
            fprintf(stderr, "  %s state %ld, %lld of %lld bytes\n", r.name.UTF8String, (long)r.state, r.received, r.expected);
        transferFail(code);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        transferWait(ready, seconds - 0.05, code, then);
    });
}

static NSString *transferRead(NSString *name) {
    NSURL *file = [TransferCenter.shared.directory URLByAppendingPathComponent:name];
    return [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil];
}

static TransferRecord *transferNamed(NSString *name) {
    for (TransferRecord *r in TransferCenter.shared.records) if ([r.name isEqual:name]) return r;
    return nil;
}

static void transferClick(WKWebView *web, NSString *ids, dispatch_block_t then) {
    [web evaluateJavaScript:[NSString stringWithFormat:@"for (const id of %@) document.getElementById(id).click()", ids]
          completionHandler:^(id value, NSError *error) { then(); }];
}

static void TransferSmoke(ShellView *shell) {
    TransferCenter *center = TransferCenter.shared;
    // Exercise the actual delegate path for a converted download. A subsequent
    // failure must not consume a marker left behind by the previous navigation.
    BrowserPage *probe = [BrowserPage new];
    NSError *interrupted = [NSError errorWithDomain:@"WebKitErrorDomain" code:102 userInfo:nil];
    [center.converting addObject:probe];
    [probe webView:nil didFailProvisionalNavigation:nil withError:interrupted];
    if ([center.converting containsObject:probe] || TransferInterrupted(probe, interrupted) ||
        ignoredFailure([NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotConnectToHost userInfo:nil])) {
        transferFail(39); return;
    }
    // Pure naming rules first.
    if (![TransferSafeName(@"../../.hidden\x01name.pdf") isEqual:@"hidden_name.pdf"] ||
        ![TransferSafeName(@"  ") isEqual:@"download"] ||
        ![TransferSafeName(@"a\\b:c.txt") isEqual:@"b_c.txt"] ||
        ![TransferSafeName([NSString stringWithFormat:@"x%Cy.txt", (unichar)0xD800]) isEqual:@"x\uFFFDy.txt"] ||
        [TransferSafeName([@"" stringByPaddingToLength:400 withString:[NSString stringWithFormat:@"%C", (unichar)0xDC00]
            startingAtIndex:0]) lengthOfBytesUsingEncoding:NSUTF8StringEncoding] != 240 ||
        ![TransferNumbered(@"data.tar.gz", 2) isEqual:@"data (2).tar.gz"] ||
        ![TransferNumbered(@"README", 1) isEqual:@"README (1)"] ||
        [TransferSafeName([@"" stringByPaddingToLength:400 withString:@"é" startingAtIndex:0]) lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 240) {
        transferFail(40); return;
    }
    int port = transferServe(^NSData *(NSString *path, int fd) { return transferFixture(path, fd); });
    int other = transferServe(^NSData *(NSString *path, int fd) { return transferFixture(path, fd); });
    if (!port || !other) { transferFail(41); return; }
    NSString *upload = [NSTemporaryDirectory() stringByAppendingPathComponent:@"upload-fixture.txt"];
    transferUpload = upload;
    [@"synthetic upload" writeToFile:upload atomically:YES encoding:NSUTF8StringEncoding error:nil];
    transferTestFiles = @[[NSURL fileURLWithPath:upload]];

    command([@"new\t" stringByAppendingString:shell.wid]);
    NSString *blankID = shell.selected;
    command([@"new\t" stringByAppendingString:shell.wid]);
    NSString *transferID = shell.selected;
    navigate(shell, @"https://transfer.invalid/");
    BrowserPage *page = nil;
    for (BrowserPage *candidate in pages.allValues) if (candidate.view.superview == shell.content) page = candidate;
    WKWebView *web = (WKWebView *)page.view;
    if (![web isKindOfClass:WKWebView.class] || web.UIDelegate != page) { transferFail(42); return; }
    uint64_t load = page.load;
    NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%d/", port];
    [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:base]]];
    transferWait(^BOOL { return !web.loading && [web.URL.absoluteString isEqual:base] && [web.title isEqual:@"Transfers"]; }, 5, 43, ^{
        // Upload through the open panel delegate.
        if (TransferActivity(load)) { transferFail(44); return; }
        [web evaluateJavaScript:@"f.click()" completionHandler:nil];
        __block id picked = nil;
        transferWait(^BOOL {
            [web evaluateJavaScript:@"window.picked ?? null" completionHandler:^(id v, NSError *e) { picked = v; }];
            return [picked isEqual:@"1:upload-fixture.txt:synthetic upload"];
        }, 3, 45, ^{
            if (!(page_activity(load) & TransferActivityFlag)) { transferFail(46); return; }
            // data:, blob:, attachment and unshowable downloads. The attachment
            // reuses the data: name, so it must not overwrite it.
            transferClick(web, @"['d']", ^{
              transferWait(^BOOL { return transferNamed(@"notes.txt").state == DownloadDone; }, 3, 47, ^{
                transferClick(web, @"['b']", ^{
                  transferWait(^BOOL { return transferNamed(@"blob.bin").state == DownloadDone; }, 3, 62, ^{
                  // A page-supplied name with a lone surrogate saves with U+FFFD instead of crashing.
                  transferClick(web, @"['lone']", ^{ transferWait(^BOOL { return transferNamed(@"x\uFFFDy.txt").state == DownloadDone; }, 3, 63, ^{
                    transferClick(web, @"['att']", ^{
                        transferWait(^BOOL { return transferNamed(@"notes (1).txt").state == DownloadDone; }, 3, 48, ^{
                            [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[base stringByAppendingString:@"zip"]]]];
                            transferWait(^BOOL { return transferNamed(@"zip.zip").state == DownloadDone; }, 3, 49, ^{
                                NSDictionary *quarantine = nil;
                                [transferNamed(@"notes (1).txt").file getResourceValue:&quarantine forKey:NSURLQuarantinePropertiesKey error:nil];
                                if (![transferRead(@"notes.txt") isEqual:@"hello"] || ![transferRead(@"blob.bin") isEqual:@"blob body"] ||
                                    ![transferRead(@"notes (1).txt") isEqual:@"attached"] || ![transferRead(@"x\uFFFDy.txt") isEqual:@"lone"] ||
                                    ![quarantine[(__bridge NSString *)kLSQuarantineAgentNameKey] isEqual:@"ChromeRewrite"] ||
                                    pages[@(load)] != page || page.view != web || center.list.items.count != 5) {
                                    transferFail(50); return;
                                }
                                // Cancel removes the partial file.
                                transferClick(web, @"['slow']", ^{
                                    transferWait(^BOOL { return transferNamed(@"slow.bin").received > 0; }, 3, 51, ^{
                                        TransferRecord *slow = transferNamed(@"slow.bin");
                                        if (!shell.downloadsActive) { transferFail(52); return; }
                                        [center cancel:slow];
                                        transferWait(^BOOL { return slow.state == DownloadCancelled; }, 3, 53, ^{
                                            if ([NSFileManager.defaultManager fileExistsAtPath:slow.file.path] || shell.downloadsActive) {
                                                transferFail(54); return;
                                            }
                                            // Leaving the upload's origin clears the upload signal.
                                            NSString *away = [NSString stringWithFormat:@"http://127.0.0.1:%d/", other];
                                            [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:away]]];
                                            transferWait(^BOOL { return !web.loading && [web.URL.absoluteString isEqual:away]; }, 3, 55, ^{
                                                if (TransferActivity(load)) { transferFail(56); return; }
                                                // An active download protects its background tab from idle release
                                                // and continues after the tab closes.
                                                transferClick(web, @"['slow']", ^{
                                                    transferWait(^BOOL { return [center activeForPage:page] && center.records.firstObject.received > 0; }, 3, 57, ^{
                                                        TransferRecord *running = center.records.firstObject;
                                                        command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, blankID]);
                                                        command(@"simulate-idle");
                                                        command(@"simulate-idle");
                                                        if (!(page_activity(load) & TransferActivityFlag) || pages[@(load)] != page) {
                                                            transferFail(58); return;
                                                        }
                                                        command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid, transferID]);
                                                        if (pages[@(load)]) { transferFail(59); return; }
                                                        transferWait(^BOOL { return running.state != DownloadActive; }, 5, 60, ^{
                                                            NSNumber *size = nil;
                                                            [running.file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
                                                            if (running.state != DownloadDone || size.longLongValue != 400000 ||
                                                                ![running.name isEqual:@"slow.bin"] || TransferActivity(load)) {
                                                                transferFail(61); return;
                                                            }
                                                            transferCleanup();
                                                            puts("Transfer checks passed: upload panel, data, blob, attachment and unshowable downloads, unique and lone-surrogate names, quarantine, cancel, upload origin, idle protection and download after tab close");
                                                            finishSmoke(0);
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
                  }); }); });
                });
              });
            });
        });
    });
}
