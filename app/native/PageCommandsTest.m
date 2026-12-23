// Page zoom, Print, Save Page As, View Source, Developer Tools and the page
// context menu (PageCommands.h) against real WebKit and PDFKit views. Pages
// are simulated https responses in a non-persistent data store; zoom levels
// go to a temporary 0700 directory. Built and run by app/tests/page_commands.rs.
// The last part needs a key window (an unlocked desktop session): real ⌘=,
// ⇧⌘=, ⌘− and ⌘0 key events from page focus through the menu bar.
#import "Browser.m"
#include <assert.h>
#include <dlfcn.h>
#include <unistd.h>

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
    PageCommandRun(@selector(zoomIn:),a);
    // Every tab on the host follows; other hosts keep their level.
    assert(fabs(wa.pageZoom-1.1)<.001 && fabs(wb.pageZoom-1.1)<.001 && fabs(wc.pageZoom-1.0)<.001);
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
    assert(pdf.autoScales);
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

static void checkSave(BrowserPage *web, BrowserPage *pdf) {
    __block NSData *data=nil; __block NSString *name=nil; __block BOOL done=NO;
    PageSaveData(web,^(NSData *d, NSString *n){ data=d; name=n; done=YES; });
    waitUntil(@"web archive",^BOOL{ return done; });
    NSDictionary *archive=[NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    NSString *html=[[NSString alloc] initWithData:archive[@"WebMainResource"][@"WebResourceData"] encoding:NSUTF8StringEncoding];
    assert([name isEqual:@"Fixture page.webarchive"] && [html containsString:@"<!-- original source -->"]);
    done=NO;
    PageSaveData(pdf,^(NSData *d, NSString *n){ data=d; name=n; done=YES; });
    assert(done && [name isEqual:@"Document.pdf"] && [[[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0,4)] encoding:NSASCIIStringEncoding] isEqual:@"%PDF"]);
    assert([PageFileName(@" a/b:c ",@"host",@"pdf") isEqual:@"a-b-c.pdf"] && [PageFileName(@"..",@"host",@"webarchive") isEqual:@"host.webarchive"]);
    puts("Save Page As data passed");
}

// Serves the fixture for the navigation. A second request (View Source
// reading the address again) is served or failed, to cover both paths.
@interface SourceScheme : NSObject <WKURLSchemeHandler>
@property NSInteger requests;
@property BOOL failRepeats;
@end
@implementation SourceScheme
-(void)webView:(WKWebView *)web startURLSchemeTask:(id<WKURLSchemeTask>)task {
    if (self.requests++ && self.failRepeats) {
        [task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
        return;
    }
    [task didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:task.request.URL statusCode:200
        HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type":@"text/html; charset=utf-8"}]];
    [task didReceiveData:[FixtureHTML dataUsingEncoding:NSUTF8StringEncoding]];
    [task didFinish];
}
-(void)webView:(WKWebView *)web stopURLSchemeTask:(id<WKURLSchemeTask>)task {}
@end

static NSString *sourceOf(WKWebView *view) {
    __block NSString *text=nil; __block BOOL done=NO;
    PageSourceText(view,^(NSString *t){ text=t; done=YES; });
    waitUntil(@"page source",^BOOL{ return done; });
    return text;
}
static void checkSource(void) {
    SourceScheme *scheme=[SourceScheme new];
    WKWebViewConfiguration *config=[WKWebViewConfiguration new];
    config.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
    [config setURLSchemeHandler:scheme forURLScheme:@"fixture"];
    WKWebView *view=[[WKWebView alloc] initWithFrame:NSMakeRect(0,0,600,400) configuration:config];
    [view loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"fixture://pages/source.html"]]];
    waitUntil(@"source fixture",^BOOL{ return [view.title isEqual:@"Fixture page"] && !view.loading; });
    // The bytes the server sent, not the live DOM with the added element.
    NSString *text=sourceOf(view);
    if (![text isEqual:FixtureHTML]) NSLog(@"Source: %@",text);
    assert([text isEqual:FixtureHTML]);
    NSWindow *window=PageShowSource(view.URL.absoluteString,text,nil);
    assert([window.title isEqual:@"view-source:fixture://pages/source.html"] && [pageSourceWindows containsObject:window]);
    NSTextView *textView=((NSScrollView *)window.contentView).documentView;
    assert([textView.string isEqual:FixtureHTML] && !textView.editable);
    [window close];
    assert(![pageSourceWindows containsObject:window]);
    // If the address can't be read again, the serialized page stands in, marked.
    scheme.failRepeats=YES;
    text=sourceOf(view);
    assert([text hasPrefix:@"<!-- The original source could not be read again."] && [text containsString:@"id=\"added\""]);
    puts("View Source passed");
}

static void checkDeveloperTools(BrowserPage *web) {
    if (@available(macOS 13.3, *)) {
        WKWebView *view=(WKWebView *)web.view;
        assert(!view.inspectable && PageCommandEnabled(@selector(developerTools:),web));
        smoke=YES;   // user_notice records instead of showing an alert.
        PageCommandRun(@selector(developerTools:),web);
        smoke=NO;
        assert(view.inspectable && [lastNotice containsString:@"Web Inspector"]);
        puts("Developer Tools passed");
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
    PageCommandsExtendMenu(view,menu);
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
    puts("Page context menu passed");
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
    checkSave(a,pdf);
    checkSource();
    checkDeveloperTools(a);
    checkContextMenu(a);
    checkKeys(w,shell,a);
    puts("Page command checks passed");
 }
    return 0;
}
