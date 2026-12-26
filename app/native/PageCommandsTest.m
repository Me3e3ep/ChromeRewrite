// Page zoom, Print, Save Page As, View Source, Developer Tools and the page
// context menu (PageCommands.h) against real WebKit and PDFKit views. Pages
// are simulated https responses in a non-persistent data store; zoom levels
// go to a temporary 0700 directory. View Source reads a loopback HTTP server
// through a throwaway persistent data store (the only kind with an HTTP
// cache), removed at exit. Built and run by app/tests/page_commands.rs.
// The last part needs a key window (an unlocked desktop session): real ⌘=,
// ⇧⌘=, ⌘− and ⌘0 key events from page focus through the menu bar.
#import "Browser.m"
#include <assert.h>
#include <dlfcn.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>

// A loopback HTTP/1.1 server: one response per connection, every request logged.
@interface LoopServer : NSObject
@property(readonly) uint16_t port;
// path → @[headers string (without status line), NSData body]
@property(strong) NSMutableDictionary<NSString *, NSArray *> *routes;
@property(strong) NSMutableArray<NSString *> *requests;   // "METHOD /path"
- (NSString *)url:(NSString *)path;
- (NSArray<NSString *> *)requestLog;
@end

@implementation LoopServer {
    int _listen;
    dispatch_source_t _source;
}
- (instancetype)init {
    self = [super init];
    _routes = [NSMutableDictionary dictionary];
    _requests = [NSMutableArray array];
    _listen = socket(AF_INET, SOCK_STREAM, 0);
    int one = 1;
    setsockopt(_listen, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in addr = {.sin_len = sizeof addr, .sin_family = AF_INET, .sin_port = 0,
                               .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    if (bind(_listen, (struct sockaddr *)&addr, sizeof addr) || listen(_listen, 16)) return nil;
    socklen_t len = sizeof addr;
    getsockname(_listen, (struct sockaddr *)&addr, &len);
    _port = ntohs(addr.sin_port);
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, _listen, 0, dispatch_get_global_queue(0, 0));
    __weak LoopServer *weakSelf = self;
    int fd = _listen;
    dispatch_source_set_event_handler(_source, ^{
        int client = accept(fd, NULL, NULL);
        if (client >= 0) [weakSelf serve:client];
    });
    dispatch_resume(_source);
    return self;
}
- (NSString *)url:(NSString *)path { return [NSString stringWithFormat:@"http://127.0.0.1:%u%@", _port, path]; }
- (void)serve:(int)client {
    NSMutableData *data = [NSMutableData data];
    char buffer[65536];
    NSUInteger headerEnd = NSNotFound, need = 0;
    while (1) {
        ssize_t n = read(client, buffer, sizeof buffer);
        if (n <= 0) break;
        [data appendBytes:buffer length:n];
        if (headerEnd == NSNotFound) {
            NSRange r = [data rangeOfData:[@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:NSMakeRange(0, data.length)];
            if (r.location == NSNotFound) continue;
            headerEnd = r.location + 4;
            NSString *head = [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, headerEnd)] encoding:NSISOLatin1StringEncoding];
            for (NSString *line in [head componentsSeparatedByString:@"\r\n"])
                if ([line.lowercaseString hasPrefix:@"content-length:"]) need = [[line substringFromIndex:15] integerValue];
        }
        if (data.length >= headerEnd + need) break;
    }
    NSString *head = headerEnd == NSNotFound ? @"" :
        [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, headerEnd)] encoding:NSISOLatin1StringEncoding];
    NSArray *first = [[head componentsSeparatedByString:@"\r\n"].firstObject componentsSeparatedByString:@" "];
    NSString *method = first.count > 1 ? first[0] : @"?", *path = first.count > 1 ? first[1] : @"/";
    NSArray *route;
    @synchronized (self) {
        [_requests addObject:[NSString stringWithFormat:@"%@ %@", method, path]];
        route = _routes[[path componentsSeparatedByString:@"?"].firstObject];
    }
    NSData *body = route ? route[1] : [@"missing" dataUsingEncoding:NSUTF8StringEncoding];
    NSString *response = [NSString stringWithFormat:@"HTTP/1.1 %@\r\n%@Content-Length: %lu\r\nConnection: close\r\n\r\n",
                          route ? @"200 OK" : @"404 Not Found", route ? route[0] : @"Content-Type: text/plain\r\n",
                          (unsigned long)body.length];
    NSMutableData *out = [[response dataUsingEncoding:NSISOLatin1StringEncoding] mutableCopy];
    [out appendData:body];
    const char *bytes = out.bytes;
    for (NSUInteger sent = 0; sent < out.length;) {
        ssize_t n = write(client, bytes + sent, out.length - sent);
        if (n <= 0) break;
        sent += n;
    }
    close(client);
}
- (NSArray<NSString *> *)requestLog { @synchronized (self) { return [_requests copy]; } }
@end

static void ignoreReport(uint64_t tab, uint64_t load, const char *url, const char *title, bool failed, bool visit) {}
static void waitUntil(NSString *what, BOOL (^ready)(void)) {
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:10];
    while (!ready() && end.timeIntervalSinceNow>0) CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.02,true);
    if (!ready()) { fprintf(stderr,"Timed out: %s\n",what.UTF8String); exit(1); }
}
static NSString *const FixtureHTML=@"<!doctype html><title>Fixture page</title><!-- original source -->"
    "<p id=p>Zoom fixture text</p><script>document.body.appendChild(document.createElement('aside')).id='added'</script>";

static BrowserPage *webPage(uint64_t load, NSString *url, NSString *html) {
    WKWebViewConfiguration *config=[WKWebViewConfiguration new];
    config.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
    BrowserWebView *web=[[BrowserWebView alloc] initWithFrame:NSMakeRect(0,0,800,560) configuration:config];
    BrowserPage *page=[BrowserPage new];
    page.tab=load; page.load=load; page.view=web; page.address=url;
    web.navigationDelegate=page;
    // As page_open does, so page_close can detach the view.
    [web addObserver:page forKeyPath:@"URL" options:0 context:nil];
    [web addObserver:page forKeyPath:@"title" options:0 context:nil];
    pages[@(load)]=page;
    [web loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:url]] responseHTMLString:html];
    waitUntil(url,^BOOL{ return page.finished; });
    return page;
}
static NSArray *menuTitles(NSMenu *menu) {
    NSMutableArray *list=[NSMutableArray array];
    for (NSMenuItem *item in menu.itemArray) if (!item.hidden) [list addObject:item.separatorItem ? @"-" : item.title];
    return list;
}
static void key(NSWindow *w, unsigned short code, NSString *chars, NSString *ignoring, NSEventModifierFlags flags) {
    for (NSNumber *type in @[@(NSEventTypeKeyDown),@(NSEventTypeKeyUp)])
        [NSApp sendEvent:[NSEvent keyEventWithType:type.unsignedIntegerValue location:NSZeroPoint modifierFlags:flags
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil
            characters:chars charactersIgnoringModifiers:ignoring isARepeat:NO keyCode:code]];
}

static void checkSteps(void) {
    assert(PageZoomLevelCount==17 && PageZoomLevels[0]==0.25 && PageZoomLevels[16]==5.0);
    assert(PageZoomStep(1.0,1)==1.1 && PageZoomStep(1.0,-1)==0.9);
    assert(PageZoomStep(5.0,1)==5.0 && PageZoomStep(0.25,-1)==0.25);
    // A factor between presets moves to the neighbouring preset.
    assert(PageZoomStep(1.05,1)==1.1 && PageZoomStep(1.05,-1)==1.0);
    double factor=0.25; int steps=0;
    while (PageZoomStep(factor,1)!=factor) { factor=PageZoomStep(factor,1); steps++; }
    assert(steps==16 && factor==5.0);
    assert(lround(PageZoomStep(0.25,1)*100)==33 && lround(PageZoomStep(0.5,1)*100)==67);
}

static void checkStore(NSString *dir) {
    NSString *file=[dir stringByAppendingPathComponent:@"site-zoom.plist"];
    // Too many hosts: the oldest are dropped, most recent first.
    for (int i=0;i<210;i++) PageZoomRemember([NSString stringWithFormat:@"h%d.example",i],1.25);
    assert(pageZoomEntries.count==200 && [pageZoomEntries[0][0] isEqual:@"h209.example"]);
    assert(PageZoomForHost(@"h9.example")==1.0 && PageZoomForHost(@"h10.example")==1.25);
    pageZoomLoaded=NO; pageZoomEntries=nil;
    assert(PageZoomForHost(@"h209.example")==1.25 && pageZoomEntries.count==200);
    for (int i=0;i<210;i++) PageZoomRemember([NSString stringWithFormat:@"h%d.example",i],1.0);
    assert(pageZoomEntries.count==0);
    // A corrupt file reads as empty.
    [@"not a plist" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
    pageZoomLoaded=NO; pageZoomEntries=nil;
    assert(PageZoomForHost(@"a.example")==1.0 && pageZoomEntries.count==0);
    // A directory others can read is not the private profile: nothing is written.
    NSString *open=[dir stringByAppendingPathComponent:@"shared"];
    [NSFileManager.defaultManager createDirectoryAtPath:open withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0755} error:nil];
    NSString *saved=pageZoomDirectory;
    pageZoomDirectory=open;
    PageZoomRemember(@"c.example",2.0);
    assert(![NSFileManager.defaultManager fileExistsAtPath:[open stringByAppendingPathComponent:@"site-zoom.plist"]]);
    PageZoomRemember(@"c.example",1.0);
    pageZoomDirectory=saved;
    pageZoomLoaded=NO; pageZoomEntries=nil;
    // Local files and PDFs keep no zoom record.
    assert(!PageZoomHost([NSURL fileURLWithPath:@"/tmp/a.pdf"]) && [PageZoomHost([NSURL URLWithString:@"https://A.Example/x"]) isEqual:@"a.example"]);
}

static void checkWebZoom(ShellView *shell, BrowserPage *a, BrowserPage *b, BrowserPage *c, NSString *dir) {
    WKWebView *wa=(WKWebView *)a.view, *wb=(WKWebView *)b.view, *wc=(WKWebView *)c.view;
    NSString *file=[dir stringByAppendingPathComponent:@"site-zoom.plist"];
    assert(PageSelectedIn(shell)==a && shell.zoomPercent==100);
    assert(PageCommandEnabled(@selector(zoomIn:),a) && PageCommandEnabled(@selector(zoomOut:),a) && !PageCommandEnabled(@selector(zoomReset:),a));
    // Every tab on the host follows, one showing an error page too; other
    // hosts keep their level.
    [b showError:ErrorPageForCrash(wb.URL)];
    assert(b.errorPage);
    PageCommandRun(@selector(zoomIn:),a);
    assert(fabs(wa.pageZoom-1.1)<.001 && fabs(wb.pageZoom-1.1)<.001 && fabs(wc.pageZoom-1.0)<.001);
    [b hideError];
    assert(shell.zoomPercent==110 && PageCommandEnabled(@selector(zoomReset:),a));
    struct stat info;
    assert(stat(file.fileSystemRepresentation,&info)==0 && (info.st_mode & 0777)==0600);
    NSDictionary *plist=[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:file] options:0 format:NULL error:nil];
    assert([plist[@"hosts"] isEqual:(@[@[@"a.example",@1.1]])]);
    for (int i=0;i<20;i++) PageCommandRun(@selector(zoomIn:),a);
    assert(fabs(wa.pageZoom-5.0)<.001 && shell.zoomPercent==500 && !PageCommandEnabled(@selector(zoomIn:),a));
    PageCommandRun(@selector(zoomReset:),a);
    assert(fabs(wa.pageZoom-1.0)<.001 && fabs(wb.pageZoom-1.0)<.001 && shell.zoomPercent==100);
    plist=[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:file] options:0 format:NULL error:nil];
    assert([plist[@"hosts"] count]==0);
    for (int i=0;i<3;i++) PageCommandRun(@selector(zoomOut:),a);
    assert(fabs(wa.pageZoom-0.75)<.001 && shell.zoomPercent==75);
    PageCommandRun(@selector(zoomIn:),a);
    PageZoomRemember(@"a.example",1.5);
    // After a restart, a restored or newly loaded tab on the host opens at its level.
    pageZoomLoaded=NO; pageZoomEntries=nil;
    BrowserPage *d=webPage(40,@"https://a.example/three",FixtureHTML);
    assert(fabs(((WKWebView *)d.view).pageZoom-1.5)<.001);
    // Navigating a tab to another host applies that host's level.
    [wa loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://b.example/next"]] responseHTMLString:FixtureHTML];
    waitUntil(@"cross-host navigation",^BOOL{ return [wa.URL.host isEqual:@"b.example"] && !wa.loading; });
    assert(fabs(wa.pageZoom-1.0)<.001 && shell.zoomPercent==100);
    [wa loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://a.example/one"]] responseHTMLString:FixtureHTML];
    waitUntil(@"return navigation",^BOOL{ return [wa.URL.host isEqual:@"a.example"] && !wa.loading; });
    assert(fabs(wa.pageZoom-1.5)<.001 && shell.zoomPercent==150);
    PageCommandRun(@selector(zoomReset:),a);
    page_close(40);
    puts("Web zoom steps, per-host persistence and apply on navigation passed");
}

// An unloaded tab comes back as a new page for its address: the commit applies
// the host's level, and web_scroll (called with the level it had when it
// unloaded) must not put the old level back.
static void checkRestoredZoom(BrowserPage *b) {
    WKWebView *wb=(WKWebView *)b.view;
    BrowserPage *d=webPage(41,@"https://a.example/four",FixtureHTML);
    PageCommandRun(@selector(zoomIn:),d);
    PageCommandRun(@selector(zoomIn:),d);
    double unloaded=((WKWebView *)d.view).pageZoom;
    assert(fabs(unloaded-1.25)<.001);
    page_close(41);
    // Another tab on the host changes the level while it is unloaded.
    PageCommandRun(@selector(zoomIn:),b);
    assert(fabs(wb.pageZoom-1.5)<.001);
    BrowserPage *e=webPage(42,@"https://a.example/four",FixtureHTML);
    web_scroll(42,0,0,unloaded);
    assert(fabs(((WKWebView *)e.view).pageZoom-1.5)<.001);
    // With no entry for the host (dropped from the list, or cleared) and on a
    // page without a host, a restored tab returns at 100 %.
    PageCommandRun(@selector(zoomReset:),b);
    assert(fabs(wb.pageZoom-1.0)<.001 && PageZoomForHost(@"a.example")==1.0);
    ((WKWebView *)e.view).pageZoom=1.5;
    web_scroll(42,0,0,unloaded);
    assert(fabs(((WKWebView *)e.view).pageZoom-1.0)<.001);
    BrowserPage *f=webPage(43,@"https://a.example/hostless",FixtureHTML);
    WKWebView *wf=(WKWebView *)f.view;
    [wf loadHTMLString:FixtureHTML baseURL:nil];
    waitUntil(@"page without a host",^BOOL{ return [wf.URL.absoluteString isEqual:@"about:blank"] && !wf.loading; });
    wf.pageZoom=2.0;
    web_scroll(43,0,0,2.0);
    assert(fabs(wf.pageZoom-1.0)<.001);
    page_close(42); page_close(43);
    puts("Restored tabs return at their host's current zoom, or 100 % without one");
}

// Clearing history (any range) forgets every level; Delete Site forgets the
// site and its subdomains. Open tabs keep their level until they reload, and
// the old list is never written back.
static void checkForgetZoom(BrowserPage *a, NSString *dir) {
    WKWebView *wa=(WKWebView *)a.view;
    NSString *file=[dir stringByAppendingPathComponent:@"site-zoom.plist"];
    NSArray *(^hosts)(void)=^NSArray *{
        NSDictionary *plist=[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:file] options:0 format:NULL error:nil];
        NSMutableArray *names=[NSMutableArray array];
        for (NSArray *entry in plist[@"hosts"]) [names addObject:entry[0]];
        return names;
    };
    PageZoomRemember(@"c.example",2.0);
    PageZoomRemember(@"b.example",1.1);
    PageZoomRemember(@"www.b.example",1.25);
    PageZoomRemember(@"notb.example",0.9);
    PageCommandRun(@selector(zoomIn:),a);
    PageCommandRun(@selector(zoomIn:),a);
    assert(fabs(wa.pageZoom-1.25)<.001 && PageZoomForHost(@"a.example")==1.25);
    // As after a restart: Delete Site reads the list before it drops entries.
    pageZoomLoaded=NO; pageZoomEntries=nil;
    PageZoomForget(@"B.example");
    assert([hosts() isEqual:(@[@"a.example",@"notb.example",@"c.example"])]);
    // A clear before the list was ever read still empties the file.
    pageZoomLoaded=NO; pageZoomEntries=nil;
    PageZoomForget(nil);
    NSData *data=[NSData dataWithContentsOfFile:file];
    assert(hosts().count==0 && [data rangeOfData:[@"example" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0,data.length)].location==NSNotFound);
    pageZoomLoaded=NO; pageZoomEntries=nil;
    assert(PageZoomForHost(@"c.example")==1.0);
    // The open tab keeps 125 % until it reloads; zooming another host saves only that host.
    assert(fabs(wa.pageZoom-1.25)<.001);
    PageZoomRemember(@"d.example",1.25);
    assert([hosts() isEqual:(@[@"d.example"])]);
    [wa loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://a.example/one"]] responseHTMLString:FixtureHTML];
    waitUntil(@"reload after clearing",^BOOL{ return fabs(wa.pageZoom-1.0)<.001 && !wa.loading; });
    PageZoomForget(nil);
    puts("Clearing history and Delete Site forget zoom levels");
}

static PDFDocument *syntheticPDF(void) {
    NSTextField *text=[NSTextField labelWithString:@"Synthetic PDF fixture"];
    text.frame=NSMakeRect(0,0,400,120);
    return [[PDFDocument alloc] initWithData:[text dataWithPDFInsideRect:text.bounds]];
}

static void checkPDFZoom(ShellView *shell, BrowserPage *pdfPage) {
    PDFView *pdf=(PDFView *)pdfPage.view;
    assert(pdf.autoScales && !PageCommandEnabled(@selector(zoomReset:),pdfPage));
    double fit=pdf.scaleFactor;
    PageCommandRun(@selector(zoomIn:),pdfPage);
    assert(!pdf.autoScales && fabs(pdf.scaleFactor-PageZoomStep(fit,1))<.001);
    assert(shell.zoomPercent==lround(pdf.scaleFactor*100));
    PageCommandRun(@selector(zoomReset:),pdfPage);
    assert(pdf.autoScales && shell.zoomPercent==lround(pdf.scaleFactor*100));
    // A fitted PDF rescales with its window, and the ⋮ menu's level follows.
    NSInteger before=shell.zoomPercent;
    [pdf setFrameSize:NSMakeSize(NSWidth(pdf.frame)/2,NSHeight(pdf.frame))];
    [pdf layoutDocumentView];
    waitUntil(@"PDF rescaled",^BOOL{ return shell.zoomPercent!=before; });
    assert(shell.zoomPercent==lround(pdf.scaleFactor*100));
    // PDFs are local: no record in the store.
    assert(pageZoomEntries.count==0);
    puts("PDF zoom passed");
}

@interface PrintWaiter : NSObject
@property BOOL done, success;
@end
@implementation PrintWaiter
-(void)printOperationDidRun:(NSPrintOperation *)op success:(BOOL)success contextInfo:(void *)info {
    self.success=success; self.done=YES;
}
@end
static NSWindow *printWindow;
static NSMutableDictionary *shellTestPreferences;

static void checkPrint(BrowserPage *web, BrowserPage *pdf, NSString *dir) {
    for (BrowserPage *page in @[web,pdf]) {
        NSString *path=[dir stringByAppendingPathComponent:page==web ? @"print-web.pdf" : @"print-pdf.pdf"];
        NSPrintInfo *info=[[NSPrintInfo alloc] initWithDictionary:@{NSPrintJobSavingURL:[NSURL fileURLWithPath:path]}];
        info.jobDisposition=NSPrintSaveJob;
        NSPrintOperation *op=PagePrintOperation(page,info);
        assert(op);
        op.showsPrintPanel=NO; op.showsProgressPanel=NO;
        // As PagePrint runs it. WebKit renders asynchronously, so a blocking
        // runOperation would wait on itself.
        PrintWaiter *waiter=[PrintWaiter new];
        [op runOperationModalForWindow:page.view.window ?: printWindow delegate:waiter
            didRunSelector:@selector(printOperationDidRun:success:contextInfo:) contextInfo:NULL];
        waitUntil(@"print to PDF",^BOOL{ return waiter.done; });
        assert(waiter.success);
        PDFDocument *printed=[[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]];
        NSString *expected=page==web ? @"Zoom fixture text" : @"Synthetic PDF fixture";
        if (![printed.string containsString:expected]) NSLog(@"Printed: %@",printed.string);
        assert(printed.pageCount>=1 && [printed.string containsString:expected]);
    }
    puts("Print to PDF passed for a web page and a PDF");
}

static void checkDownload(NSData *data, NSString *name, NSString *dir) {
    NSURL *file=[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:name]];
    NSURL *source=[NSURL URLWithString:@"https://example.test/private?token=test"];
    assert([@"existing" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    assert(PageWriteDownload(data,file,source));
    assert([[NSData dataWithContentsOfURL:file] isEqual:data]);
    NSDictionary *q=nil;
    assert([file getResourceValue:&q forKey:NSURLQuarantinePropertiesKey error:nil]);
    assert([q[(__bridge NSString *)kLSQuarantineAgentNameKey] isEqual:@"ChromeRewrite"]);
}
static void checkSave(BrowserPage *web, BrowserPage *pdf, NSString *dir) {
    __block NSData *data=nil; __block NSString *name=nil; __block BOOL done=NO;
    PageSaveData(web,^(NSData *d, NSString *n){ data=d; name=n; done=YES; });
    waitUntil(@"web archive",^BOOL{ return done; });
    NSDictionary *archive=[NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    NSString *html=[[NSString alloc] initWithData:archive[@"WebMainResource"][@"WebResourceData"] encoding:NSUTF8StringEncoding];
    assert([name isEqual:@"Fixture page.webarchive"] && [html containsString:@"<!-- original source -->"]);
    checkDownload(data,name,dir);
    done=NO;
    PageSaveData(pdf,^(NSData *d, NSString *n){ data=d; name=n; done=YES; });
    assert(done && [name isEqual:@"Document.pdf"] && [[[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0,4)] encoding:NSASCIIStringEncoding] isEqual:@"%PDF"]);
    assert([PageFileName(@" a/b:c ",@"host",@"pdf") isEqual:@"a-b-c.pdf"] && [PageFileName(@"..",@"host",@"webarchive") isEqual:@"host.webarchive"]);
    checkDownload(data,name,dir);
    puts("Save Page As data and quarantine passed");
}

static NSString *sourceOf(BrowserPage *page) {
    __block NSString *text=nil; __block BOOL done=NO;
    PageSourceText(page,(WKWebView *)page.view,^(NSString *t){ text=t; done=YES; });
    waitUntil(@"page source",^BOOL{ return done; });
    return text;
}
static WKWebViewConfiguration *sourceConfig;
static BrowserPage *httpPage(uint64_t load, NSString *url) {
    BrowserWebView *web=[[BrowserWebView alloc] initWithFrame:NSMakeRect(0,0,600,400) configuration:sourceConfig];
    BrowserPage *page=[BrowserPage new];
    page.tab=load; page.load=load; page.view=web; page.address=url;
    web.navigationDelegate=page;
    [web addObserver:page forKeyPath:@"URL" options:0 context:nil];
    [web addObserver:page forKeyPath:@"title" options:0 context:nil];
    pages[@(load)]=page;
    [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:url]]];
    waitUntil(url,^BOOL{ return page.finished && !web.loading; });
    return page;
}
static NSString *const Cached=@"Content-Type: text/html; charset=utf-8\r\nCache-Control: max-age=600\r\n";
// The page replaces fetch in its own world and changes its DOM.
static NSString *const SourceHTML=@"<!doctype html><title>Source page</title><!-- original source -->"
    "<script>window.fetch=()=>Promise.resolve(new Response('replaced'));"
    "document.documentElement.appendChild(document.createElement('aside')).id='added'</script>";
static NSString *const JapaneseHTML=@"<!doctype html><meta charset=shift_jis><title>t</title><p>日本語のテキスト</p>";
static NSString *const LatinHTML=@"<!doctype html><title>t</title><p>café crème brûlée</p>";

static void checkSource(void) {
    if (@available(macOS 14.0, *)) {} else { puts("View Source skipped: needs macOS 14 for a throwaway persistent store"); return; }
    LoopServer *server=[LoopServer new];
    assert(server);
    server.routes[@"/page"]=@[Cached,[SourceHTML dataUsingEncoding:NSUTF8StringEncoding]];
    server.routes[@"/japanese"]=@[@"Content-Type: text/html\r\nCache-Control: max-age=600\r\n",[JapaneseHTML dataUsingEncoding:NSShiftJISStringEncoding]];
    server.routes[@"/latin"]=@[@"Content-Type: text/html; charset=iso-8859-1\r\nCache-Control: max-age=600\r\n",[LatinHTML dataUsingEncoding:NSISOLatin1StringEncoding]];
    server.routes[@"/nostore"]=@[@"Content-Type: text/html\r\nCache-Control: no-store\r\n",[SourceHTML dataUsingEncoding:NSUTF8StringEncoding]];
    server.routes[@"/restored"]=@[Cached,[@"<!doctype html><title>Restored</title><script>window.fromRestored=1</script>" dataUsingEncoding:NSUTF8StringEncoding]];
    server.routes[@"/next"]=@[Cached,[@"<!doctype html><title>Next</title>next" dataUsingEncoding:NSUTF8StringEncoding]];
    server.routes[@"/form"]=@[Cached,[@"<!doctype html><title>Form</title><form method=post action=/form><input name=q value=1></form>" dataUsingEncoding:NSUTF8StringEncoding]];
    NSMutableString *line=[NSMutableString stringWithString:@"<!doctype html><title>Long</title>"];
    while (line.length<PageSourceLimit+100000) [line appendString:@"<span class=a>x</span>"];
    server.routes[@"/long"]=@[Cached,[line dataUsingEncoding:NSUTF8StringEncoding]];

    NSUUID *storeID=NSUUID.UUID;
    @autoreleasepool {
        sourceConfig=[WKWebViewConfiguration new];
        if (@available(macOS 14.0, *)) sourceConfig.websiteDataStore=[WKWebsiteDataStore dataStoreForIdentifier:storeID];
        // The bytes the server sent, from the cache: no new request, and the
        // page's own fetch is not the one used.
        BrowserPage *page=httpPage(81,[server url:@"/page"]);
        NSUInteger requests=server.requestLog.count;
        NSString *text=sourceOf(page);
        if (![text isEqual:SourceHTML]) NSLog(@"Source: %@",text);
        assert([text isEqual:SourceHTML] && server.requestLog.count==requests);
        // A same-address reload changes generation even if the URL is identical.
        __block BOOL staleDone=NO;
        PageSourceText(page,(WKWebView *)page.view,^(NSString *source){assert(!source); staleDone=YES;});
        page.generation++;
        waitUntil(@"discard stale source",^BOOL{return staleDone;});
        // Decoded as the page was: a meta charset, and a header charset.
        BrowserPage *japanese=httpPage(82,[server url:@"/japanese"]);
        assert([sourceOf(japanese) isEqual:JapaneseHTML]);
        BrowserPage *latin=httpPage(83,[server url:@"/latin"]);
        assert([sourceOf(latin) isEqual:LatinHTML]);
        // Not in the cache: the marked page as it is now, and no request.
        BrowserPage *nostore=httpPage(84,[server url:@"/nostore"]);
        requests=server.requestLog.count;
        text=sourceOf(nostore);
        assert([text hasPrefix:PageSourceStandIn] && [text containsString:@"id=\"added\""] && server.requestLog.count==requests);
        // After pushState the address is not the document's, even when that
        // address is cached as another page: the marked page.
        WKWebView *web=(WKWebView *)page.view;
        [web evaluateJavaScript:@"history.pushState(null,'','/latin')" completionHandler:nil];
        waitUntil(@"pushState",^BOOL{ return [web.URL.path isEqual:@"/latin"]; });
        assert(!PageSourceRereadable(page,web));
        text=sourceOf(page);
        assert([text hasPrefix:PageSourceStandIn] && [text containsString:@"original source"] && server.requestLog.count==requests);
        // A fragment is the same document.
        [web evaluateJavaScript:@"history.replaceState(null,'','/page#part')" completionHandler:nil];
        waitUntil(@"fragment",^BOOL{ return [web.URL.fragment isEqual:@"part"]; });
        assert([sourceOf(page) isEqual:SourceHTML] && server.requestLog.count==requests);
        // Back restores a live document that pushState moved to an address
        // cached as another page: it keeps the address it loaded from.
        BrowserPage *restored=httpPage(87,[server url:@"/restored"]);
        WKWebView *restoredWeb=(WKWebView *)restored.view;
        [restoredWeb evaluateJavaScript:@"history.pushState(null,'','/latin')" completionHandler:nil];
        waitUntil(@"pushState before leaving",^BOOL{ return [restoredWeb.URL.path isEqual:@"/latin"]; });
        restored.finished=NO;
        [restoredWeb loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[server url:@"/next"]]]];
        waitUntil(@"next page",^BOOL{ return restored.finished && [restoredWeb.URL.path isEqual:@"/next"] && !restoredWeb.loading; });
        restored.finished=NO;
        [restoredWeb goBack];
        waitUntil(@"back",^BOOL{ return restored.finished && [restoredWeb.URL.path isEqual:@"/latin"] && !restoredWeb.loading; });
        __block id live=nil;
        [restoredWeb evaluateJavaScript:@"window.fromRestored===1" completionHandler:^(id value, NSError *e){ live=value ?: @NO; }];
        waitUntil(@"restored document",^BOOL{ return live!=nil; });
        // The commit hook alone sees a GET at /latin, so only the document's
        // own record tells them apart.
        assert([live boolValue] && PageSourceRereadable(restored,restoredWeb));
        requests=server.requestLog.count;
        text=sourceOf(restored);
        assert([text hasPrefix:PageSourceStandIn] && [text containsString:@"fromRestored"] && server.requestLog.count==requests);
        // A POST result is never read again with a GET.
        BrowserPage *form=httpPage(85,[server url:@"/form"]);
        WKWebView *formWeb=(WKWebView *)form.view;
        form.finished=NO;
        [formWeb evaluateJavaScript:@"document.forms[0].submit()" completionHandler:nil];
        waitUntil(@"form post",^BOOL{ return form.finished && [server.requestLog.lastObject isEqual:@"POST /form"]; });
        assert(form.unsafeNavigation && !PageSourceRereadable(form,formWeb));
        requests=server.requestLog.count;
        text=sourceOf(form);
        assert([text hasPrefix:PageSourceStandIn] && server.requestLog.count==requests);
        // A long source is cut, and its single line opens in a wrapped view quickly.
        BrowserPage *longPage=httpPage(86,[server url:@"/long"]);
        text=sourceOf(longPage);
        assert(text.length==PageSourceLimit+PageSourceCut.length && [text hasSuffix:PageSourceCut]);
        NSWindow *parent=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,800,600) styleMask:NSWindowStyleMaskTitled
            backing:NSBackingStoreBuffered defer:NO];
        parent.releasedWhenClosed=NO;
        NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;
        NSWindow *window=PageShowSource(((WKWebView *)longPage.view).URL.absoluteString,text,parent);
        [window display];
        NSTextView *textView=((NSScrollView *)window.contentView).documentView;
        [textView scrollRangeToVisible:NSMakeRange(text.length,0)];
        [window display];
        NSTimeInterval elapsed=NSProcessInfo.processInfo.systemUptime-start;
        printf("Source window with a 2 MB line: %.2f s\n",elapsed);
        assert(elapsed<1.5);
        assert([window.title hasPrefix:@"view-source:http://127.0.0.1:"] && [pageSourceWindows containsObject:window]);
        assert([textView.string isEqual:text] && !textView.editable && textView.textContainer.widthTracksTextView);
        // Placed near the browser window, but its size is not saved as the
        // next browser window's.
        id saved=[shellTestPreferences[@"BrowserWindowFrame"] copy];
        [window setFrame:NSMakeRect(40,40,450,300) display:NO];
        assert((!saved && !shellTestPreferences[@"BrowserWindowFrame"]) || [shellTestPreferences[@"BrowserWindowFrame"] isEqual:saved]);
        [window close];
        assert(![pageSourceWindows containsObject:window]);
        for (NSNumber *load in @[@81,@82,@83,@84,@85,@86,@87]) page_close(load.unsignedLongLongValue);
        page=japanese=latin=nostore=form=longPage=restored=nil; web=formWeb=restoredWeb=nil;
        sourceConfig=nil;
    }
    __block BOOL removed=NO;
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:10];
    while (!removed && end.timeIntervalSinceNow>0) {
        __block BOOL answered=NO;
        if (@available(macOS 14.0, *)) [WKWebsiteDataStore removeDataStoreForIdentifier:storeID completionHandler:^(NSError *error) {
            removed=!error; answered=YES;
        }];
        waitUntil(@"data store removal",^BOOL{ return answered; });
        if (!removed) CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.5,false);
    }
    if (!removed) fprintf(stderr,"Could not remove the test's data store %s\n",storeID.UUIDString.UTF8String);
    assert(removed);
    // WebKit leaves the folders it made for this program's stores; empty, they go too.
    NSString *stores=[NSHomeDirectory() stringByAppendingPathComponent:
        [@"Library/WebKit" stringByAppendingPathComponent:NSProcessInfo.processInfo.processName]];
    rmdir([stores stringByAppendingPathComponent:@"WebsiteDataStore"].fileSystemRepresentation);
    rmdir(stores.fileSystemRepresentation);
    puts("View Source passed: cached bytes, charsets, no-store, pushState, POST and a long line");
}

static void checkDeveloperTools(BrowserPage *web) {
    if (@available(macOS 13.3, *)) {
        WKWebView *view=(WKWebView *)web.view;
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:@"Developer Tools" action:@selector(developerTools:) keyEquivalent:@""];
        assert(!view.inspectable && PageCommandValidate(item,web) && item.state==NSControlStateValueOff);
        smoke=YES;   // user_notice records instead of showing an alert.
        lastNotice=nil;
        PageCommandRun(@selector(developerTools:),web);
        assert(view.inspectable && [lastNotice containsString:@"Web Inspector"]);
        assert(PageCommandValidate(item,web) && item.state==NSControlStateValueOn);
        // The same item turns it off again.
        lastNotice=nil;
        PageCommandRun(@selector(developerTools:),web);
        assert(!view.inspectable && !lastNotice);
        PageCommandValidate(item,web);
        assert(item.state==NSControlStateValueOff);
        // It stays on within the host and goes off when the tab leaves it.
        PageCommandRun(@selector(developerTools:),web);
        smoke=NO;
        NSString *home=view.URL.absoluteString;
        [view loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://a.example/other"]] responseHTMLString:FixtureHTML];
        waitUntil(@"same host",^BOOL{ return [view.URL.path isEqual:@"/other"] && !view.loading; });
        assert(view.inspectable);
        [view loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://c.example/"]] responseHTMLString:FixtureHTML];
        waitUntil(@"other host",^BOOL{ return [view.URL.host isEqual:@"c.example"] && !view.loading; });
        assert(!view.inspectable);
        [view loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:home]] responseHTMLString:FixtureHTML];
        waitUntil(@"home",^BOOL{ return [view.URL.absoluteString isEqual:home] && !view.loading; });
        assert(!view.inspectable);
        puts("Developer Tools passed: toggle, check mark and reset on a host change");
    }
}

static void checkContextMenu(BrowserPage *web) {
    WKWebView *view=(WKWebView *)web.view;
    // The identifier this code matches is the value of WebKit's own constant
    // (_WKMenuItemIdentifierReload, which macOS does not declare publicly).
    NSString *__unsafe_unretained *reload=(NSString *__unsafe_unretained *)dlsym(RTLD_DEFAULT,"_WKMenuItemIdentifierReload");
    assert(reload && [*reload isEqual:@"WKMenuItemIdentifierReload"]);
    NSMenu *menu=[NSMenu new];
    for (NSString *id in @[@"GoBack",@"GoForward",@"Reload"]) {
        NSMenuItem *item=[menu addItemWithTitle:id action:nil keyEquivalent:@""];
        item.identifier=[@"WKMenuItemIdentifier" stringByAppendingString:id];
    }
    // Through the page view's own menu hook (Links.h), as WebKit opens it.
    NSEvent *click=[NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:NSMakePoint(20,20) modifierFlags:0
        timestamp:0 windowNumber:view.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    [(BrowserWebView *)view willOpenMenu:menu withEvent:click];
    assert([menuTitles(menu) isEqual:(@[@"GoBack",@"GoForward",@"Reload",@"-",@"Save As…",@"Print…",@"-",@"View Page Source"])]);
    // Running it twice adds nothing.
    PageCommandsExtendMenu(view,menu);
    assert(menu.numberOfItems==8);
    [menu update];
    for (NSInteger i=4;i<8;i++) if (i!=6) assert([menu itemAtIndex:i].enabled && [menu itemAtIndex:i].target==pageMenuTarget);
    // A link menu has no Reload item and stays as WebKit built it.
    NSMenu *link=[NSMenu new];
    [link addItemWithTitle:@"Open Link" action:nil keyEquivalent:@""].identifier=@"WKMenuItemIdentifierOpenLink";
    PageCommandsExtendMenu(view,link);
    assert(link.numberOfItems==1);
    // WebKit keeps the last menu alive; it must not keep a closed tab's view.
    NSMenu *kept=[NSMenu new];
    __weak WKWebView *weakView=nil;
    @autoreleasepool {
        BrowserPage *closing=webPage(60,@"https://a.example/closing",FixtureHTML);
        weakView=(WKWebView *)closing.view;
        [kept addItemWithTitle:@"Reload" action:nil keyEquivalent:@""].identifier=@"WKMenuItemIdentifierReload";
        [(BrowserWebView *)closing.view willOpenMenu:kept withEvent:click];
        assert(kept.numberOfItems==6);
        page_close(60);
        closing=nil;
    }
    waitUntil(@"closed tab's view freed",^BOOL{ @autoreleasepool { return weakView==nil; } });
    [kept update];
    assert(![kept itemWithTitle:@"Print…"].enabled);
    puts("Page context menu passed: page hook, link menus left alone, closed views freed");
}

static NSString *hex(NSString *text) {
    NSData *data=[text dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableString *out=[NSMutableString string];
    for (NSUInteger i=0;i<data.length;i++) [out appendFormat:@"%02x",((const uint8_t *)data.bytes)[i]];
    return out;
}
// The coordinator's window path: placed by the shell beside the front window,
// named after its tab, with the tab's zoom level.
static void checkPresentWindow(NSWindow *front) {
    NSRect visible=NSScreen.mainScreen.visibleFrame;
    [front setFrame:NSMakeRect(NSMinX(visible)+60,NSMaxY(visible)-60-520,720,520) display:NO];
    [front orderFrontRegardless];
    BrowserPage *page=webPage(70,@"https://a.example/placed",FixtureHTML);
    NSString *snapshot=[NSString stringWithFormat:@"S\t7\t70\t70|%@|%@||||0",hex(@"Placed page"),hex(@"https://a.example/placed")];
    present_window(snapshot.UTF8String,70);
    NSWindow *placed=windows[@"7"];
    assert(placed && placed!=front);
    assert(NSEqualRects(placed.frame,NSOffsetRect(front.frame,22,-22)));
    assert([placed.title isEqual:@"Placed page"] && ((ShellView *)placed.contentView).zoomPercent==100);
    dismiss_window(7);
    page_close(70);
    puts("Window placement, title and zoom from present_window passed");
}

static void checkKeys(NSWindow *w, ShellView *shell, BrowserPage *a) {
    WKWebView *web=(WKWebView *)a.view;
    const NSEventModifierFlags cmd=NSEventModifierFlagCommand, shift=NSEventModifierFlagShift;
    [w makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    // Activation arrives as AppKit events, which a bare run loop does not
    // dispatch. The launch event comes with them; BrowserHost's launch handler
    // starts the Rust coordinator, which this fixture does not link.
    __block BOOL launched=NO;
    id token=[NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification
        object:NSApp queue:nil usingBlock:^(NSNotification *note){ launched=YES; }];
    id<NSApplicationDelegate> delegate=NSApp.delegate;
    NSApp.delegate=nil;
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:10];
    while (!(w.keyWindow && launched) && end.timeIntervalSinceNow>0) {
        NSEvent *e=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.02] inMode:NSDefaultRunLoopMode dequeue:YES];
        if (e) [NSApp sendEvent:e];
    }
    NSApp.delegate=delegate;
    [NSNotificationCenter.defaultCenter removeObserver:token];
    waitUntil(@"key window (needs an unlocked desktop session)",^BOOL{ return w.keyWindow; });
    [w makeFirstResponder:web];
    key(w,24,@"=",@"=",cmd);
    waitUntil(@"⌘= zooms in",^BOOL{ return fabs(web.pageZoom-1.1)<.001; });
    key(w,24,@"+",@"+",cmd|shift);
    waitUntil(@"⇧⌘= zooms in",^BOOL{ return fabs(web.pageZoom-1.25)<.001; });
    key(w,27,@"-",@"-",cmd);
    waitUntil(@"⌘− zooms out",^BOOL{ return fabs(web.pageZoom-1.1)<.001; });
    key(w,29,@"0",@"0",cmd);
    waitUntil(@"⌘0 resets",^BOOL{ return fabs(web.pageZoom-1.0)<.001; });
    assert(shell.zoomPercent==100);
    puts("Zoom keys from page focus passed");

    // A long results page, with focus in the page, in its search field and in
    // the address bar: the keys zoom, reflow the page and type nothing.
    NSMutableString *html=[@"<!doctype html><title>Results</title><style>body{margin:0;font:16px sans-serif}</style>"
        "<input id=q value=trees><button id=b>b</button>" mutableCopy];
    for (int i=0;i<200;i++) [html appendFormat:@"<h3>Synthetic result %d</h3><p>A longer line of result text that wraps as the page gets narrower, "
        "so that a new zoom level has to change its layout and height.</p>",i];
    a.finished=NO;
    [web loadSimulatedRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://a.example/search"]] responseHTMLString:html];
    waitUntil(@"results page",^BOOL{ return a.finished && !web.loading; });
    id (^js)(NSString *)=^id(NSString *source) {
        __block id value=nil; __block BOOL done=NO;
        [web evaluateJavaScript:source completionHandler:^(id v, NSError *e){ assert(!e); value=v; done=YES; }];
        waitUntil(source,^BOOL{ return done; });
        return value;
    };
    NSString *address=@"";
    for (NSString *focus in @[@"page",@"field",@"address bar"]) {
        if ([focus isEqual:@"address bar"]) {
            [w makeFirstResponder:shell.address];
            assert(shell.address.currentEditor);
            address=[shell.address.currentEditor.string copy];
        } else {
            [w makeFirstResponder:web];
            js([focus isEqual:@"field"] ? @"q.focus()" : @"b.focus()");
        }
        double width=[js(@"document.documentElement.clientWidth") doubleValue], height=[js(@"document.body.scrollHeight") doubleValue];
        for (NSNumber *level in @[@1.1,@1.25,@1.5]) {
            key(w,24,@"=",@"=",cmd);
            waitUntil([@"⌘= from the " stringByAppendingString:focus],^BOOL{ return fabs(web.pageZoom-level.doubleValue)<.001; });
        }
        waitUntil(@"zoomed layout",^BOOL{ return fabs([js(@"document.documentElement.clientWidth") doubleValue]-width/1.5)<3; });
        assert([js(@"document.body.scrollHeight") doubleValue]>height+100 && shell.zoomPercent==150);
        key(w,27,@"-",@"-",cmd);
        waitUntil([@"⌘− from the " stringByAppendingString:focus],^BOOL{ return fabs(web.pageZoom-1.25)<.001; });
        key(w,29,@"0",@"0",cmd);
        waitUntil([@"⌘0 from the " stringByAppendingString:focus],^BOOL{ return fabs(web.pageZoom-1.0)<.001; });
        assert([js(@"q.value") isEqual:@"trees"]);
        if ([focus isEqual:@"address bar"]) assert([shell.address.currentEditor.string isEqual:address]);
    }
    // The View menu's own items, as a click sends them.
    [w makeFirstResponder:web];
    NSMenu *view=[NSApp.mainMenu itemWithTitle:@"View"].submenu;
    for (NSArray *step in @[@[@"Zoom In",@1.1],@[@"Actual Size",@1.0],@[@"Zoom Out",@0.9],@[@"Actual Size",@1.0]]) {
        [view update];
        [view performActionForItemAtIndex:[view indexOfItemWithTitle:step[0]]];
        waitUntil(step[0],^BOOL{ return fabs(web.pageZoom-[step[1] doubleValue])<.001; });
    }
    // ⌘0 returns a pinched page to its normal size as well.
    web.magnification=2;
    waitUntil(@"pinched",^BOOL{ return fabs(web.magnification-2)<.001; });
    key(w,29,@"0",@"0",cmd);
    waitUntil(@"⌘0 resets the pinch",^BOOL{ return fabs(web.magnification-1)<.001 && web.pageZoom==1; });
    puts("Zoom keys and menu items passed on a results page from page, field and address bar focus");
}

int main(void) {
 @autoreleasepool {
    alarm(90);
    setlinebuf(stdout);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    report=ignoreReport;
    pages=[NSMutableDictionary dictionary];
    windows=[NSMutableDictionary dictionary];
    NSString *dir=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"page-commands-%d",getpid()]];
    assert([NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:nil]);
    atexit_b(^{ [NSFileManager.defaultManager removeItemAtPath:dir error:nil]; });
    pageZoomDirectory=dir;
    // The app keeps its preferences in its defaults, the smoke test in memory.
    // Compared by identity only: nothing is written to the real defaults.
    assert(PagePreferencesStore(NO)==NSUserDefaults.standardUserDefaults && PagePreferencesStore(YES)==PageSmokePreferences());
    shellTestPreferences=[NSMutableDictionary dictionary];
    ShellUsePreferences(shellTestPreferences);
    BrowserHost *host=[BrowserHost new];
    NSApp.delegate=host;
    ShellInstallMainMenu(host,NULL,NULL);

    checkSteps();
    checkStore(dir);
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,900,700)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed=NO;
    ShellView *shell=[[ShellView alloc] initWithFrame:w.contentView.bounds];
    w.contentView=shell;
    [shell apply:@[@"S",@"1",@"10",@"10|46697874757265|68747470733a2f2f612e6578616d706c652f6f6e65||||0"]];
    [shell layoutSubtreeIfNeeded];
    BrowserPage *a=webPage(10,@"https://a.example/one",FixtureHTML);
    a.view.frame=shell.content.bounds;
    [shell.content addSubview:a.view];
    PageZoomRefresh(a);
    BrowserPage *b=webPage(20,@"https://a.example/two",FixtureHTML);
    BrowserPage *c=webPage(30,@"https://b.example/",FixtureHTML);
    checkWebZoom(shell,a,b,c,dir);
    checkRestoredZoom(b);
    checkForgetZoom(a,dir);

    PDFView *pdfView=[[PDFView alloc] initWithFrame:shell.content.bounds];
    pdfView.document=syntheticPDF(); pdfView.autoScales=YES;
    BrowserPage *pdf=[BrowserPage new]; pdf.view=pdfView; pdf.load=50; pages[@50]=pdf;
    [a.view removeFromSuperview];
    [shell.content addSubview:pdfView];
    [pdfView layoutDocumentView];
    checkPDFZoom(shell,pdf);
    [pdfView removeFromSuperview];
    [shell.content addSubview:a.view];
    PageZoomRefresh(a);

    printWindow=w;
    checkPrint(a,pdf,dir);
    checkSave(a,pdf,dir);
    checkSource();
    checkDeveloperTools(a);
    checkContextMenu(a);
    checkPresentWindow(w);
    checkKeys(w,shell,a);
    puts("Page command checks passed");
 }
    return 0;
}
