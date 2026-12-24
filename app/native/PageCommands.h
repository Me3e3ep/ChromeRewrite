// Page zoom, Print, Save Page As, View Source and Developer Tools for the
// selected tab, and the page context-menu items for them. Imported once in
// Browser.m before Links.h. The menu bar and the ⋮ menu send these commands
// with a nil target (MainMenu.h, ShellMenus.h); BrowserHost forwards them here.
//
// Zoom follows Chrome (checked 2026-12-22): Blink's preset factors
// (third_party/blink/common/page/page_zoom.cc) from 25 % to 500 %, remembered
// per host and applied to every tab on that host (Chrome Help 96810).
// Pinch and smart zoom are WebKit's own magnification, separate from that
// level. Like Chrome on macOS (blink web_preferences.h, checked 2026-12-23)
// they stay within 100–300 %, and Actual Size resets both (components/zoom/
// page_zoom.cc). A new page starts at 100 %; Back returns to the old pinch.
#import <objc/runtime.h>

#pragma mark Zoom levels

static const double PageZoomLevels[] = {0.25, 1/3.0, 0.5, 2/3.0, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25,
                                        1.5, 1.75, 2.0, 2.5, 3.0, 4.0, 5.0};
static const NSUInteger PageZoomLevelCount = sizeof(PageZoomLevels) / sizeof(PageZoomLevels[0]);
static const double PageZoomEpsilon = 0.001;

// The next preset above (+1) or below (−1) the current factor, which need
// not be a preset itself. Returns the current factor at either end.
static double PageZoomStep(double current, int direction) {
    if (direction > 0) {
        for (NSUInteger i = 0; i < PageZoomLevelCount; i++)
            if (PageZoomLevels[i] > current + PageZoomEpsilon) return PageZoomLevels[i];
    } else if (direction < 0) {
        for (NSUInteger i = PageZoomLevelCount; i > 0; i--)
            if (PageZoomLevels[i-1] < current - PageZoomEpsilon) return PageZoomLevels[i-1];
    }
    return current;
}

#pragma mark Per-host store

// Bounded, most recent first. Only levels other than 100 % are kept.
static const NSUInteger PageZoomMaxHosts = 200;
static NSMutableArray<NSArray *> *pageZoomEntries;   // @[host, factor]
static NSString *pageZoomDirectory;                  // Tests point this at a temporary directory.
static BOOL pageZoomLoaded;

// The private profile directory the coordinator created with mode 0700.
// Smoke runs and an unexpected directory keep zoom levels in memory only.
static NSString *PageZoomFile(void) {
    NSString *dir = pageZoomDirectory;
    if (!dir) {
        if (smoke) return nil;
        dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/ChromeRewrite"];
    }
    struct stat info;
    if (lstat(dir.fileSystemRepresentation, &info) != 0 || !S_ISDIR(info.st_mode) ||
        (info.st_mode & 077) || info.st_uid != getuid()) return nil;
    return [dir stringByAppendingPathComponent:@"site-zoom.plist"];
}
static void PageZoomLoad(void) {
    if (pageZoomLoaded) return;
    pageZoomLoaded = YES;
    pageZoomEntries = [NSMutableArray array];
    NSString *file = PageZoomFile();
    NSData *data = file ? [NSData dataWithContentsOfFile:file] : nil;
    if (!data || data.length > 1024 * 1024) return;
    id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    NSArray *hosts = [plist isKindOfClass:NSDictionary.class] ? plist[@"hosts"] : nil;
    if (![hosts isKindOfClass:NSArray.class]) return;
    NSMutableSet *seen = [NSMutableSet set];
    for (NSArray *entry in hosts) {
        if (pageZoomEntries.count >= PageZoomMaxHosts) break;
        if (![entry isKindOfClass:NSArray.class] || entry.count != 2 || ![entry[0] isKindOfClass:NSString.class] ||
            ![entry[1] isKindOfClass:NSNumber.class] || [seen containsObject:entry[0]]) continue;
        double factor = [entry[1] doubleValue];
        if (!(factor >= PageZoomLevels[0] - PageZoomEpsilon && factor <= PageZoomLevels[PageZoomLevelCount-1] + PageZoomEpsilon))
            continue;
        [seen addObject:entry[0]];
        [pageZoomEntries addObject:@[entry[0], @(factor)]];
    }
}
static void PageZoomSave(void) {
    NSString *file = PageZoomFile();
    if (!file) return;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:@{@"version":@1, @"hosts":pageZoomEntries}
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!data) return;
    // Write a private temporary file, then rename it over the old one.
    NSString *temp = [file stringByAppendingFormat:@".%@", NSUUID.UUID.UUIDString];
    int fd = open(temp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (fd < 0) return;
    BOOL ok = write(fd, data.bytes, data.length) == (ssize_t)data.length;
    ok = close(fd) == 0 && ok;
    if (!ok || rename(temp.fileSystemRepresentation, file.fileSystemRepresentation) != 0)
        unlink(temp.fileSystemRepresentation);
}
// Web pages only: local files and PDFs keep no zoom record.
static NSString *PageZoomHost(NSURL *url) {
    NSString *scheme = url.scheme.lowercaseString;
    if (!([scheme isEqual:@"http"] || [scheme isEqual:@"https"]) || !url.host.length) return nil;
    return url.host.lowercaseString;
}
static double PageZoomForHost(NSString *host) {
    if (!host) return 1.0;
    PageZoomLoad();
    for (NSArray *entry in pageZoomEntries) if ([entry[0] isEqual:host]) return [entry[1] doubleValue];
    return 1.0;
}
static void PageZoomRemember(NSString *host, double factor) {
    if (!host) return;
    PageZoomLoad();
    NSUInteger index = [pageZoomEntries indexOfObjectPassingTest:^BOOL(NSArray *entry, NSUInteger i, BOOL *stop) {
        return [entry[0] isEqual:host];
    }];
    if (index != NSNotFound) [pageZoomEntries removeObjectAtIndex:index];
    if (fabs(factor - 1.0) > PageZoomEpsilon) [pageZoomEntries insertObject:@[host, @(factor)] atIndex:0];
    while (pageZoomEntries.count > PageZoomMaxHosts) [pageZoomEntries removeLastObject];
    PageZoomSave();
}
// Clearing history forgets every level whatever the range, since entries carry
// no time (site nil). Delete Site forgets the site and its subdomains, as its
// history delete does. Open tabs keep their level until they reload; the next
// save writes only levels set after this.
static void PageZoomForget(NSString *site) {
    PageZoomLoad();
    NSString *host = site.lowercaseString, *suffix = [@"." stringByAppendingString:host ?: @""];
    NSIndexSet *gone = [pageZoomEntries indexesOfObjectsPassingTest:^BOOL(NSArray *entry, NSUInteger i, BOOL *stop) {
        return !host || [entry[0] isEqual:host] || [entry[0] hasSuffix:suffix];
    }];
    [pageZoomEntries removeObjectsAtIndexes:gone];
    PageZoomSave();
}

#pragma mark Selected page

static ShellView *PageShellOf(NSView *view) {
    NSView *root = view.window.contentView;
    return [root isKindOfClass:ShellView.class] && view.superview == ((ShellView *)root).content ? (ShellView *)root : nil;
}
static BrowserPage *PageSelectedIn(ShellView *shell) {
    NSView *view = shell.content.subviews.firstObject;
    if (!view) return nil;
    for (BrowserPage *page in pages.allValues) if (FullscreenStandIn(page) == view) return page;
    return nil;
}
static BrowserPage *PageForWebView(WKWebView *web) {
    for (BrowserPage *page in pages.allValues) if (page.view == web) return page;
    return nil;
}
// Commands from the menu bar and the ⋮ menu act on the key browser window.
static ShellView *PageCommandShell(void) {
    NSView *root = FullscreenShell(NSApp.keyWindow) ?: NSApp.keyWindow.contentView;
    return [root isKindOfClass:ShellView.class] ? (ShellView *)root : nil;
}
static WKWebView *PageWeb(BrowserPage *page) {
    return [page.view isKindOfClass:WKWebView.class] && !page.errorPage ? (WKWebView *)page.view : nil;
}
static PDFView *PagePDF(BrowserPage *page) {
    return [page.view isKindOfClass:PDFView.class] && ((PDFView *)page.view).document ? (PDFView *)page.view : nil;
}
// Any WebKit view, including one behind an error page.
static WKWebView *PageWebView(BrowserPage *page) {
    return [page.view isKindOfClass:WKWebView.class] ? (WKWebView *)page.view : nil;
}
static BOOL PagePinched(BrowserPage *page) {
    WKWebView *web = PageWebView(page);
    return web && fabs(web.magnification - 1.0) > PageZoomEpsilon;
}
// A PDF shown by WebKit has one scale, which it reports as both pageZoom and
// magnification. It opens fitted to the window, so it is never a site's level.
static char PageWebPDFKey;
static BOOL PageIsWebPDF(BrowserPage *page) { return page && objc_getAssociatedObject(page, &PageWebPDFKey) == (id)kCFBooleanTrue; }
static void PageZoomRefresh(BrowserPage *page);
// A PDF that fits its width changes scale when the window resizes.
static void PageZoomObserve(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:PDFViewScaleChangedNotification object:nil queue:nil
            usingBlock:^(NSNotification *note) {
                for (BrowserPage *page in pages.allValues) if (page.view == note.object) PageZoomRefresh(page);
            }];
    });
}
static NSInteger PageZoomPercent(BrowserPage *page) {
    PageZoomObserve();
    if (PageWeb(page)) return lround(PageWeb(page).pageZoom * 100);
    if (PagePDF(page)) return lround(PagePDF(page).scaleFactor * 100);
    return 0;
}
static void PageZoomRefresh(BrowserPage *page) {
    ShellView *shell = PageShellOf(page.view);
    if (shell && PageSelectedIn(shell) == page) shell.zoomPercent = PageZoomPercent(page);
}

#pragma mark Zoom

// After a main-frame commit: the host's remembered level, or 100 %. Restored
// tabs load on selection, so they pick up their level the same way.
static void PageZoomApply(BrowserPage *page, WKWebView *web) {
    double factor = PageZoomForHost(PageZoomHost(web.URL));
    if (fabs(web.pageZoom - factor) > PageZoomEpsilon) web.pageZoom = factor;
    PageZoomRefresh(page);
}
// A tab that unloaded returns at its host's current level, not the one it was
// unloaded at (Browser.m web_scroll), so a change made meanwhile in another tab
// wins. A page with no host, or whose entry left the list, returns at 100 %.
static double PageRestoredZoom(BrowserPage *page) {
    return PageZoomForHost(PageZoomHost(PageWeb(page).URL));
}
static double PageZoomCurrent(BrowserPage *page) {
    if (PageWeb(page)) return PageWeb(page).pageZoom;
    PDFView *pdf = PagePDF(page);
    return pdf ? pdf.scaleFactor : 1.0;
}
static BOOL PageZoomCan(BrowserPage *page, int direction) {
    if (!PageWeb(page) && !PagePDF(page)) return NO;
    if (!direction) return PagePDF(page) ? !PagePDF(page).autoScales : PagePinched(page) || fabs(PageWeb(page).pageZoom - 1.0) > PageZoomEpsilon;
    double current = PageZoomCurrent(page);
    return fabs(PageZoomStep(current, direction) - current) > PageZoomEpsilon;
}
// +1 zooms in, −1 out, 0 returns to 100 % (fit width for a PDF, as it opened).
static void PageZoomBy(BrowserPage *page, int direction) {
    if (!PageZoomCan(page, direction)) return;
    if (PagePDF(page)) {
        PDFView *pdf = PagePDF(page);
        if (direction) { double next = PageZoomStep(pdf.scaleFactor, direction); pdf.autoScales = NO; pdf.scaleFactor = next; }
        else pdf.autoScales = YES;
        PageZoomRefresh(page);
        return;
    }
    WKWebView *web = PageWeb(page);
    double next = direction ? PageZoomStep(web.pageZoom, direction) : 1.0;
    if (!direction && PagePinched(page)) web.magnification = 1.0;
    NSString *host = PageIsWebPDF(page) ? nil : PageZoomHost(web.URL);
    if (!host) { web.pageZoom = next; PageZoomRefresh(page); return; }
    PageZoomRemember(host, next);
    // Tabs showing an error page keep the level for when they load again.
    for (BrowserPage *other in pages.allValues) {
        WKWebView *view = PageWebView(other);
        if (view && !PageIsWebPDF(other) && [PageZoomHost(view.URL) isEqual:host]) { view.pageZoom = next; PageZoomRefresh(other); }
    }
}

#pragma mark Print

static NSPrintOperation *PagePrintOperation(BrowserPage *page, NSPrintInfo *info) {
    // PDFKit lays out its own pages. Fit pagination there clips them.
    if (PagePDF(page))
        return [PagePDF(page).document printOperationForPrintInfo:info scalingMode:kPDFPrintPageScaleToFit autoRotate:YES];
    WKWebView *web = PageWeb(page);
    if (!web) return nil;
    // Web pages fit the paper's width and flow down from the top.
    info.horizontalPagination = NSPrintingPaginationModeFit;
    info.verticallyCentered = NO;
    NSPrintOperation *operation = [web printOperationWithPrintInfo:info];
    // WebKit prints blank pages from a print view with no frame.
    operation.view.frame = web.bounds;
    return operation;
}
static void PagePrint(BrowserPage *page) {
    FullscreenLeave(page);
    NSPrintOperation *operation = PagePrintOperation(page, [NSPrintInfo.sharedPrintInfo copy]);
    NSWindow *window = page.view.window;
    if (!operation || !window) return;
    [operation runOperationModalForWindow:window delegate:nil didRunSelector:nil contextInfo:nil];
}

#pragma mark Save Page As and View Source

// A single WKWebView can serve many loads, including reloads of the same URL.
// Check the page registry as well, since an async completion can outlive Close.
typedef BOOL (^PageStillCurrent)(void);
static PageStillCurrent PageCaptureDocument(BrowserPage *page, WKWebView *web) {
    uint64_t load = page.load, generation = page.generation;
    NSURL *url = web.URL;
    return ^BOOL {
        return pages[@(load)] == page && page.load == load && page.generation == generation &&
               PageWeb(page) == web && [web.URL isEqual:url];
    };
}

// The page's main resource as WebKit received it: no new request.
static void PageMainResource(WKWebView *web, void (^done)(NSDictionary *resource, NSData *archive)) {
    [web createWebArchiveDataWithCompletionHandler:^(NSData *archive, NSError *error) {
        id plist = archive ? [NSPropertyListSerialization propertyListWithData:archive options:0 format:NULL error:nil] : nil;
        NSDictionary *main = [plist isKindOfClass:NSDictionary.class] ? plist[@"WebMainResource"] : nil;
        if (![main isKindOfClass:NSDictionary.class] || ![main[@"WebResourceData"] isKindOfClass:NSData.class]) main = nil;
        dispatch_async(dispatch_get_main_queue(), ^{ done(main, main ? archive : nil); });
    }];
}
static NSString *PageFileName(NSString *title, NSString *fallback, NSString *extension) {
    NSMutableString *name = [[title ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] mutableCopy];
    [name replaceOccurrencesOfString:@"/" withString:@"-" options:0 range:NSMakeRange(0, name.length)];
    [name replaceOccurrencesOfString:@":" withString:@"-" options:0 range:NSMakeRange(0, name.length)];
    while ([name hasPrefix:@"."]) [name deleteCharactersInRange:NSMakeRange(0, 1)];
    if (!name.length) [name setString:fallback.length ? fallback : @"Untitled"];
    if (name.length > 200) [name setString:[name substringToIndex:200]];
    return [name stringByAppendingPathExtension:extension];
}
// A web archive for pages, the PDF's own bytes for PDFs.
static void PageSaveData(BrowserPage *page, void (^done)(NSData *data, NSString *name)) {
    PDFView *pdf = PagePDF(page);
    if (pdf) {
        NSURL *url = pdf.document.documentURL;
        NSString *base = url.lastPathComponent.stringByDeletingPathExtension;
        done(pdf.document.dataRepresentation, PageFileName(base, @"Document", @"pdf"));
        return;
    }
    WKWebView *web = PageWeb(page);
    if (!web) { done(nil, nil); return; }
    PageStillCurrent current = PageCaptureDocument(page, web);
    NSString *title = web.title, *host = web.URL.host;
    PageMainResource(web, ^(NSDictionary *main, NSData *archive) {
        if (!main || !current()) { done(nil, nil); return; }
        if ([main[@"WebResourceMIMEType"] isEqual:@"application/pdf"]) {
            NSString *base = web.URL.lastPathComponent.stringByDeletingPathExtension;
            done(main[@"WebResourceData"], PageFileName(base.length ? base : title, host, @"pdf"));
        } else done(archive, PageFileName(title, host, @"webarchive"));
    });
}
// Publish a web download only after quarantine succeeds. A failed write or
// quarantine leaves the user's existing destination untouched.
static BOOL PageWriteDownload(NSData *data, NSURL *destination, NSURL *source) {
    if (!destination.isFileURL || !data) return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *directory = [fm URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask
                        appropriateForURL:destination create:YES error:nil];
    if (!directory) return NO;
    NSURL *file = [directory URLByAppendingPathComponent:@"download"];
    NSMutableDictionary *properties = [@{
        (__bridge NSString *)kLSQuarantineAgentNameKey: @"ChromeRewrite",
        (__bridge NSString *)kLSQuarantineTypeKey: (__bridge NSString *)kLSQuarantineTypeWebDownload,
    } mutableCopy];
    // Include only the origin. Never store credentials, path or query.
    if (source.host.length && [@[@"http", @"https"] containsObject:source.scheme.lowercaseString]) {
        NSURLComponents *origin = [NSURLComponents new];
        origin.scheme = source.scheme; origin.host = source.host; origin.port = source.port; origin.path = @"/";
        if (origin.URL) properties[(__bridge NSString *)kLSQuarantineOriginURLKey] = origin.URL;
    }
    BOOL ok = [data writeToURL:file options:NSDataWritingWithoutOverwriting error:nil] &&
              [file setResourceValue:properties forKey:NSURLQuarantinePropertiesKey error:nil] &&
              rename(file.fileSystemRepresentation, destination.fileSystemRepresentation) == 0;
    [fm removeItemAtURL:directory error:nil];
    return ok;
}
static void PageSaveAs(BrowserPage *page) {
    NSWindow *window = page.view.window;
    if (!window) return;
    WKWebView *web = PageWeb(page);
    NSURL *source = web.URL;
    BOOL remote = web != nil;
    PageSaveData(page, ^(NSData *data, NSString *name) {
        if (page.view.window != window) return;
        if (!data) { user_notice("This page can’t be saved."); return; }
        NSSavePanel *panel = [NSSavePanel savePanel];
        panel.nameFieldStringValue = name;
        panel.allowedContentTypes = @[[name.pathExtension isEqual:@"pdf"] ? UTTypePDF : UTTypeWebArchive];
        [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
            if (response != NSModalResponseOK) return;
            BOOL saved = remote ? PageWriteDownload(data, panel.URL, source)
                                : [data writeToURL:panel.URL options:NSDataWritingAtomic error:nil];
            if (!saved) user_notice("Could not save the page.");
        }];
    });
}

// Long sources are cut, so the window opens quickly (2 MB on one line lays
// out in about 0.2 s).
static const NSUInteger PageSourceLimit = 2 * 1024 * 1024;
static NSString *const PageSourceCut = @"\n\n[Source truncated at 2 MB]";
static NSString *const PageSourceStandIn = @"<!-- The original source could not be read again. This is the page as it is now. -->\n";
static BOOL PageSourceIsText(NSString *mime) {
    mime = mime.lowercaseString;
    return [mime hasPrefix:@"text/"] || [mime hasSuffix:@"+xml"] || [mime hasSuffix:@"/xml"] ||
           [mime hasSuffix:@"json"] || [mime hasSuffix:@"javascript"];
}
static NSString *PageSourceDecode(NSData *bytes, NSString *charset) {
    NSString *text = nil;
    if ([charset isKindOfClass:NSString.class] && charset.length) {
        CFStringEncoding cf = CFStringConvertIANACharSetNameToEncoding((__bridge CFStringRef)charset);
        if (cf != kCFStringEncodingInvalidId)
            text = [[NSString alloc] initWithData:bytes encoding:CFStringConvertEncodingToNSStringEncoding(cf)];
    }
    if (!text) text = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
    return text ?: [[NSString alloc] initWithData:bytes encoding:NSISOLatin1StringEncoding];
}

// The address a page's document was committed at, if a GET loaded it.
// Recorded at each main-frame commit, after Browser.m marks the document's
// own safety: a POST, a request body or a download leaves no address.
static char PageCommittedKey;
static NSURL *PageWithoutFragment(NSURL *url) {
    NSURLComponents *parts = url ? [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO] : nil;
    parts.fragment = nil;
    return parts.URL;
}
// Page scripts cannot reach this world, and the app's other scripts do not use it.
static WKContentWorld *PageSourceWorld(void) {
    static WKContentWorld *world;
    if (!world) world = [WKContentWorld worldWithName:@"ChromeRewritePageSource"];
    return world;
}
// Each document keeps the address it was committed at, and whether a GET
// loaded it, in that world. Back and Forward can restore a live document
// whose address pushState changed; it keeps its first record, not the
// address it is restored at.
// The answer also tells a PDF from a page, for zoom.
static void PageSourceMarkDocument(BrowserPage *page, WKWebView *web, NSURL *committed) {
    // Holds this commit's token until the answer; a later commit replaces it.
    NSObject *token = [NSObject new];
    objc_setAssociatedObject(page, &PageWebPDFKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak BrowserPage *weak = page;
    [web callAsyncJavaScript:@"if (!window.chromeRewriteDocument) window.chromeRewriteDocument = {address, get};"
         "return document.contentType === 'application/pdf';"
        arguments:@{@"address":PageWithoutFragment(committed).absoluteString ?: @"", @"get":@(committed != nil)}
        inFrame:nil inContentWorld:PageSourceWorld() completionHandler:^(id pdf, NSError *error) {
            BrowserPage *current = weak;
            if (!current || objc_getAssociatedObject(current, &PageWebPDFKey) != token) return;
            id answer = !error && [pdf boolValue] ? (__bridge id)kCFBooleanTrue : nil;
            objc_setAssociatedObject(current, &PageWebPDFKey, answer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }];
}
// The server's bytes can be read again only for a GET document still at the
// address it loaded from: not after a POST, and not after pushState.
static BOOL PageSourceRereadable(BrowserPage *page, WKWebView *web) {
    NSURL *committed = objc_getAssociatedObject(page, &PageCommittedKey);
    return committed && [PageWithoutFragment(committed) isEqual:PageWithoutFragment(web.URL)];
}
// The serialized page, marked as such.
static void PageSourceStandInText(WKWebView *web, void (^done)(NSString *text)) {
    PageMainResource(web, ^(NSDictionary *main, NSData *archive) {
        if (!main || !PageSourceIsText(main[@"WebResourceMIMEType"])) { done(nil); return; }
        NSData *bytes = main[@"WebResourceData"];
        BOOL cut = bytes.length > PageSourceLimit;
        if (cut) bytes = [bytes subdataWithRange:NSMakeRange(0, PageSourceLimit)];
        NSString *text = PageSourceDecode(bytes, main[@"WebResourceTextEncodingName"]) ?: @"";
        if (cut) text = [text stringByAppendingString:PageSourceCut];
        done([PageSourceStandIn stringByAppendingString:text]);
    });
}
// The page's source as the server sent it, read again from the HTTP cache
// only: an uncached or no-store page makes no new request and gets the
// stand-in. The bytes are decoded with the encoding the page was decoded
// with (header, meta or byte order mark), which document.characterSet names.
static void PageSourceText(BrowserPage *page, WKWebView *web, void (^done)(NSString *text)) {
    PageStillCurrent current = PageCaptureDocument(page, web);
    void (^finish)(NSString *) = ^(NSString *text) { done(current() ? text : nil); };
    if (!PageSourceRereadable(page, web)) { PageSourceStandInText(web, finish); return; }
    NSString *script =
        // A document restored by Back or Forward may have moved with pushState.
        @"const doc = window.chromeRewriteDocument;"
         "if (!doc || !doc.get || doc.address !== location.href.split('#')[0]) return 'stand-in';"
         "const r = await fetch(location.href, {cache: 'only-if-cached', mode: 'same-origin', credentials: 'include'});"
         "const type = r.headers.get('content-type') || '';"
         "if (type && !/^text\\/|[/+](xml|json|javascript)\\b/i.test(type)) return null;"
         "const bytes = await r.arrayBuffer();"
         "const cut = bytes.byteLength > limit;"
         "let decoder;"
         "try { decoder = new TextDecoder(document.characterSet); } catch (e) { decoder = new TextDecoder(); }"
         "return [decoder.decode(cut ? bytes.slice(0, limit) : bytes), cut];";
    // An isolated world keeps page scripts from replacing fetch.
    [web callAsyncJavaScript:script arguments:@{@"limit":@(PageSourceLimit)} inFrame:nil
        inContentWorld:PageSourceWorld() completionHandler:^(id value, NSError *error) {
        if (!current()) { done(nil); return; }
        if ([value isKindOfClass:NSArray.class] && [value count] == 2 && [value[0] isKindOfClass:NSString.class]) {
            done([value[1] boolValue] ? [value[0] stringByAppendingString:PageSourceCut] : value[0]);
            return;
        }
        if (!error && ![value isEqual:@"stand-in"]) { done(nil); return; }
        PageSourceStandInText(web, finish);
    }];
}
static NSMutableSet<NSWindow *> *pageSourceWindows;
// A read-only window, as WebKit offers no view-source: tab.
static NSWindow *PageShowSource(NSString *address, NSString *text, NSWindow *parent) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,820,640)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.title = [@"view-source:" stringByAppendingString:address ?: @""];
    // Lines wrap, as with Chrome's Line wrap option. TextKit 2 lays out a
    // wrapped line in pieces; one unwrapped line of 1 MB took 2 s.
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = window.contentView.bounds;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NSTextView *view = scroll.documentView;
    view.editable = NO; view.selectable = YES; view.richText = NO;
    view.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    view.textContainerInset = NSMakeSize(8, 8);
    view.string = text ?: @"";
    window.contentView = scroll;
    if (!pageSourceWindows) pageSourceWindows = [NSMutableSet set];
    [pageSourceWindows addObject:window];
    __block id token = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowWillCloseNotification object:window
        queue:nil usingBlock:^(NSNotification *note) {
            [pageSourceWindows removeObject:note.object];
            [NSNotificationCenter.defaultCenter removeObserver:token];
        }];
    if (parent) ShellPlaceNewWindow(window); else [window center];
    if (!smoke) [window makeKeyAndOrderFront:nil];
    return window;
}
static void PageViewSource(BrowserPage *page) {
    WKWebView *web = PageWeb(page);
    if (!web) return;
    NSString *address = web.URL.absoluteString;
    NSWindow *parent = web.window;
    PageStillCurrent current = PageCaptureDocument(page, web);
    PageSourceText(page, web, ^(NSString *text) {
        if (!current() || web.window != parent) return;
        if (!text) { user_notice("Source isn’t available for this page."); return; }
        PageShowSource(address, text, parent);
    });
}

#pragma mark Developer Tools

// WebKit has no public in-window inspector. Allowing Safari's Web Inspector
// to attach is the supported route, and only for the tab that asked, and
// only while it stays on the host it was on. The menu item toggles it.
static char PageInspectedHostKey;
static BOOL PageInspectable(WKWebView *web) {
    if (@available(macOS 13.3, *)) return web.inspectable;
    return NO;
}
static void PageDeveloperTools(BrowserPage *page) {
    WKWebView *web = PageWeb(page);
    if (!web) return;
    if (@available(macOS 13.3, *)) {
        web.inspectable = !web.inspectable;
        objc_setAssociatedObject(page, &PageInspectedHostKey, web.inspectable ? (web.URL.host.lowercaseString ?: @"") : nil,
                                 OBJC_ASSOCIATION_COPY_NONATOMIC);
        if (web.inspectable)
            user_notice("Web Inspector can now attach to this tab. In Safari, turn on Settings → Advanced → "
                        "Show features for web developers, then choose Develop → this Mac → the page.");
    }
}
static void PageInspectableCommit(BrowserPage *page, WKWebView *web) {
    NSString *host = objc_getAssociatedObject(page, &PageInspectedHostKey);
    if (!host || [host isEqual:web.URL.host.lowercaseString ?: @""]) return;
    objc_setAssociatedObject(page, &PageInspectedHostKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (@available(macOS 13.3, *)) web.inspectable = NO;
}

#pragma mark Commit

// At each main-frame commit (Browser.m didCommitNavigation).
static void PageCommandsDidCommit(BrowserPage *page, WKWebView *web) {
    NSURL *committed = page.unsafeNavigation ? nil : web.URL;
    objc_setAssociatedObject(page, &PageCommittedKey, committed, OBJC_ASSOCIATION_COPY_NONATOMIC);
    PageSourceMarkDocument(page, web, committed);
    PageInspectableCommit(page, web);
    PageZoomApply(page, web);
}

#pragma mark Commands

static BOOL PageCommandHandles(SEL action) {
    return action == @selector(printPage:) || action == @selector(savePageAs:) || action == @selector(viewSource:) ||
           action == @selector(developerTools:) || action == @selector(zoomIn:) || action == @selector(zoomOut:) ||
           action == @selector(zoomReset:);
}
static BOOL PageCommandEnabled(SEL action, BrowserPage *page) {
    if (!page) return NO;
    if (action == @selector(zoomIn:)) return PageZoomCan(page, 1);
    if (action == @selector(zoomOut:)) return PageZoomCan(page, -1);
    if (action == @selector(zoomReset:)) return PageZoomCan(page, 0);
    if (action == @selector(printPage:) || action == @selector(savePageAs:)) return PageWeb(page) || PagePDF(page);
    if (action == @selector(viewSource:)) return PageWeb(page) != nil;
    if (action == @selector(developerTools:)) {
        if (@available(macOS 13.3, *)) return PageWeb(page) != nil;
        return NO;
    }
    return NO;
}
// For the menu bar and the ⋮ menu: Developer Tools shows a check while on.
static BOOL PageCommandValidate(NSMenuItem *item, BrowserPage *page) {
    if (item.action == @selector(developerTools:))
        item.state = PageInspectable(PageWeb(page)) ? NSControlStateValueOn : NSControlStateValueOff;
    // WebKit does not report when it fits or pinches a PDF, so the ⋮ menu
    // reads the level again as it checks its zoom buttons.
    if (item.action == @selector(zoomIn:) && PageIsWebPDF(page) && PageShellOf(page.view).zoomPercent != PageZoomPercent(page))
        PageZoomRefresh(page);
    return PageCommandEnabled(item.action, page);
}
static void PageCommandRun(SEL action, BrowserPage *page) {
    if (!PageCommandEnabled(action, page)) { NSBeep(); return; }
    if (action == @selector(zoomIn:)) PageZoomBy(page, 1);
    else if (action == @selector(zoomOut:)) PageZoomBy(page, -1);
    else if (action == @selector(zoomReset:)) PageZoomBy(page, 0);
    else if (action == @selector(printPage:)) PagePrint(page);
    else if (action == @selector(savePageAs:)) PageSaveAs(page);
    else if (action == @selector(viewSource:)) PageViewSource(page);
    else if (action == @selector(developerTools:)) PageDeveloperTools(page);
}

#pragma mark Page context menu

// Items in WebKit's page menu act on the page that was right-clicked, which
// may be in a window that is not key.
// WebKit keeps the last context menu alive, so its items hold the page's
// view weakly: a closed or unloaded tab's view is freed.
@interface PageMenuSubject : NSObject
@property(nonatomic, weak) WKWebView *web;
@end
@implementation PageMenuSubject
@end
static WKWebView *PageMenuWeb(NSMenuItem *item) {
    return [item.representedObject isKindOfClass:PageMenuSubject.class] ? ((PageMenuSubject *)item.representedObject).web : nil;
}
@interface PageMenuTarget : NSObject
@end
@implementation PageMenuTarget
static SEL PageMenuAction(NSMenuItem *item) {
    NSString *name = @{@"ChromeRewriteSaveAs":@"savePageAs:", @"ChromeRewritePrint":@"printPage:",
                       @"ChromeRewriteViewSource":@"viewSource:"}[item.identifier ?: @""];
    return name ? NSSelectorFromString(name) : NULL;
}
- (void)run:(NSMenuItem *)item {
    SEL action = PageMenuAction(item);
    WKWebView *web = PageMenuWeb(item);
    if (action && web) PageCommandRun(action, PageForWebView(web));
}
// The context menu enables its items automatically.
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL action = PageMenuAction(item);
    WKWebView *web = PageMenuWeb(item);
    return action && web && PageCommandEnabled(action, PageForWebView(web));
}
@end
static PageMenuTarget *pageMenuTarget;

// Chrome's page menu: Back, Forward, Reload, then Save As… and Print…, then
// View Page Source. Only WebKit's page menu has a Reload item; link, image
// and selection menus are left alone.
static void PageCommandsExtendMenu(WKWebView *web, NSMenu *menu) {
    NSInteger reload = [menu.itemArray indexOfObjectPassingTest:^BOOL(NSMenuItem *item, NSUInteger i, BOOL *stop) {
        return [item.identifier isEqual:@"WKMenuItemIdentifierReload"];
    }];
    if (reload == NSNotFound || [menu indexOfItemWithTitle:@"View Page Source"] >= 0) return;
    if (!pageMenuTarget) pageMenuTarget = [PageMenuTarget new];
    NSInteger at = reload + 1;
    PageMenuSubject *subject = [PageMenuSubject new];
    subject.web = web;
    NSMenuItem *(^add)(NSString *, NSString *) = ^NSMenuItem *(NSString *title, NSString *identifier) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:@selector(run:) keyEquivalent:@""];
        item.target = pageMenuTarget; item.identifier = identifier; item.representedObject = subject;
        return item;
    };
    [menu insertItem:NSMenuItem.separatorItem atIndex:at++];
    [menu insertItem:add(@"Save As…", @"ChromeRewriteSaveAs") atIndex:at++];
    [menu insertItem:add(@"Print…", @"ChromeRewritePrint") atIndex:at++];
    [menu insertItem:NSMenuItem.separatorItem atIndex:at++];
    [menu insertItem:add(@"View Page Source", @"ChromeRewriteViewSource") atIndex:at];
}

#pragma mark Smoke test

// browser_run gives the shell this store under --smoke-test.
static NSMutableDictionary *PageSmokePreferences(void) {
    static NSMutableDictionary *store;
    if (!store) store = [NSMutableDictionary dictionary];
    return store;
}
// The shell's preferences: the app's defaults, or memory for the smoke test.
static id PagePreferencesStore(BOOL smokeRun) {
    return smokeRun ? PageSmokePreferences() : NSUserDefaults.standardUserDefaults;
}
static NSButton *PageSmokeButton(NSView *root, NSString *title) {
    if ([root isKindOfClass:NSButton.class] && [((NSButton *)root).title isEqual:title]) return (NSButton *)root;
    for (NSView *view in root.subviews) { NSButton *found = PageSmokeButton(view, title); if (found) return found; }
    return nil;
}
// The last smoke stage: the shell's preferences go to the store browser_run
// handed it, and Clear Browsing Data with history forgets zoom levels. The
// smoke profile is isolated and its zoom levels stay in memory.
static int PageCommandsSmoke(void) {
    BOOL shown = ShellShowsBookmarksBar();
    ShellSetShowsBookmarksBar(!shown);
    BOOL stored = [PageSmokePreferences()[@"ShowBookmarksBar"] isEqual:@(!shown)];
    ShellSetShowsBookmarksBar(shown);
    if (!stored) { fprintf(stderr, "The shell does not use the preferences browser_run passed\n"); return 50; }
    PageZoomRemember(@"zoom.invalid", 1.25);
    NSWindow *clear = LibraryShowClearData();
    [PageSmokeButton(clear.contentView, @"Clear Data") performClick:nil];
    if (clear.visible || PageZoomForHost(@"zoom.invalid") != 1.0) {
        fprintf(stderr, "Clear Browsing Data kept the zoom levels\n"); return 51;
    }
    puts("Page command checks passed: shell preferences store, zoom levels cleared with history");
    return 0;
}
