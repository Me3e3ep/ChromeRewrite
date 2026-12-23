// Synthetic PDFKit / WebKit Find fixture: matching, "n/m" counts and cleanup.
// app/tests/find.rs builds it with Shell.m; local HTML and PDF data only.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import <PDFKit/PDFKit.h>
#import "../../crates/shell/native/Shell.h"
#import "FindPage.h"
#include <assert.h>
static BOOL waitFor(BOOL (^condition)(void)) {
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:10];
    while (!condition() && end.timeIntervalSinceNow>0) CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.02,true);
    return condition();
}
@interface TextPage : NSView
@end
@implementation TextPage
-(void)drawRect:(NSRect)r { [@"Synthetic find needle needle" drawAtPoint:NSMakePoint(10,30) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:16]}]; }
@end
int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    TextPage *text=[[TextPage alloc] initWithFrame:NSMakeRect(0,0,400,100)];
    PDFDocument *doc=[[PDFDocument alloc] initWithData:[text dataWithPDFInsideRect:text.bounds]];
    PDFView *pdf=[PDFView new]; pdf.document=doc;
    PDFPageFind *finder=[PDFPageFind new]; finder.view=pdf;
    __block BOOL done=NO, found=NO;
    __block NSInteger ordinal=-9, total=-9;
    [finder search:@"needle" direction:0 result:^(NSInteger o, NSInteger t){ordinal=o; total=t; found=t>0; done=!doc.isFinding;}];
    assert(waitFor(^BOOL{return done;} ) && found && ordinal==1 && total==2);
    PDFSelection *first=pdf.currentSelection;
    [finder search:@"needle" direction:1 result:^(NSInteger o, NSInteger t){ordinal=o; total=t;}];
    assert(ordinal==2 && total==2);
    PDFSelection *second=pdf.currentSelection;
    assert(!NSEqualRects([first boundsForPage:[doc pageAtIndex:0]],[second boundsForPage:[doc pageAtIndex:0]]));
    [finder search:@"needle" direction:1 result:^(NSInteger o, NSInteger t){ordinal=o; total=t;}];
    assert(ordinal==1 && total==2);  // Wraps.
    [finder search:@"needle" direction:-1 result:^(NSInteger o, NSInteger t){ordinal=o; total=t;}];
    assert(ordinal==2 && total==2);
    done=NO;
    [finder search:@"absent" direction:0 result:^(NSInteger o, NSInteger t){ordinal=o; total=t; done=YES;}];
    assert(waitFor(^BOOL{return done;}) && ordinal==0 && total==0);
    [finder clear];
    assert(!pdf.currentSelection && !doc.isFinding);
    // A manual selection made after the match must survive Find retirement
    // and be available to park with the document.
    done=NO;
    [finder search:@"needle" direction:0 result:^(NSInteger o, NSInteger t){done=t>0;}];
    assert(waitFor(^BOOL{return done;}));
    PDFSelection *manual=[[doc pageAtIndex:0] selectionForRange:NSMakeRange(0,9)];
    [pdf setCurrentSelection:manual animate:NO];
    [finder clear];
    assert([pdf.currentSelection.string isEqual:@"Synthetic"]);
    done=NO;
    [finder search:@"needle" direction:0 result:^(NSInteger o, NSInteger t){done=t>0;}];
    assert(waitFor(^BOOL{return done;}));
    [pdf.currentSelection extendSelectionAtStart:1];
    [finder clear];
    assert([pdf.currentSelection.string isEqual:@" needle"]);
    [finder search:@"needle" direction:0 result:^(NSInteger o, NSInteger t){}];
    [finder clear]; // Retiring a view during an in-flight search must cancel it.
    pdf.document=nil;
    assert(!doc.isFinding);
    WKWebView *web=[[WKWebView alloc] initWithFrame:NSMakeRect(0,0,400,300) configuration:[WKWebViewConfiguration new]];
    [web loadHTMLString:@"<html><body>Synthetic needle needle</body></html>" baseURL:nil];
    assert(waitFor(^BOOL{return !web.loading;}));
    done=NO; found=NO;
    [web findString:@"needle" withConfiguration:[WKFindConfiguration new] completionHandler:^(WKFindResult *r){found=r.matchFound; done=YES;}];
    assert(waitFor(^BOOL{return done;}) && found);
    done=NO;
    [web findString:@"absent" withConfiguration:[WKFindConfiguration new] completionHandler:^(WKFindResult *r){found=r.matchFound; done=YES;}];
    assert(waitFor(^BOOL{return done;}) && !found);

    // Counts through the shell's handler: visible text only, matches across
    // inline elements, collapsed whitespace, and the active ordinal.
    ShellView *shell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,800,600)];
    WKWebView *page=[[WKWebView alloc] initWithFrame:NSMakeRect(0,0,400,300) configuration:[WKWebViewConfiguration new]];
    [page loadHTMLString:@"<html><body><p>The fox one</p><p>Fo<b>x</b> two</p><p style=display:none>fox hidden</p>"
        "<script>var fox=1</script><p>fox three\n   FOX</p><p>quick   brown</p></body></html>" baseURL:nil];
    assert(waitFor(^BOOL{return !page.loading;}));
    bindFind(shell,page);
    NSInteger (^find)(NSString *, NSInteger, NSInteger *)=^NSInteger(NSString *q, NSInteger d, NSInteger *count) {
        __block BOOL finished=NO; __block NSInteger o=-9, t=-9;
        shell.findHandler(q,d,^(NSInteger a, NSInteger b){o=a; t=b; finished=YES;});
        assert(waitFor(^BOOL{return finished;}));
        *count=t; return o;
    };
    NSInteger count=0;
    assert(find(@"fox",0,&count)==1 && count==4);
    assert(find(@"fox",1,&count)==2 && count==4);
    assert(find(@"fox",1,&count)==3 && count==4);
    assert(find(@"fox",1,&count)==4 && count==4);
    assert(find(@"fox",1,&count)==1 && count==4);
    assert(find(@"fox",-1,&count)==4 && count==4);
    assert(find(@"FOX",0,&count)>=1 && count==4);
    assert(find(@"quick brown",0,&count)==1 && count==1);
    assert(find(@"wolf",0,&count)==0 && count==0);
    // Repeating a query (typing, or restoring a tab's Find bar) keeps the
    // active match instead of moving past it.
    NSInteger was=find(@"fox",0,&count), moved=find(@"fox",1,&count);
    assert(was>=1 && moved==was%4+1 && count==4);
    assert(find(@"fox",0,&count)==moved && count==4);
    assert(find(@"fox",0,&count)==moved && count==4);

    // WebKit's own matching decides the expected counts (checked 2026-12-23):
    // accents, quotes and compatibility forms, text fields, a same-origin
    // frame searched after the page, and no closed <details>.
    void (^load)(NSString *)=^(NSString *html) {
        [page loadHTMLString:html baseURL:nil];
        assert(waitFor(^BOOL{return !page.loading;}));
        CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.3,false);
    };
    void (^unselect)(void)=^{
        __block BOOL d=NO;
        [page evaluateJavaScript:@"for (const f of document.querySelectorAll('iframe')) f.contentDocument.getSelection().removeAllRanges(); if (document.activeElement) document.activeElement.blur(); window.focus(); getSelection().removeAllRanges()"
               completionHandler:^(id v, NSError *e){d=YES;}];
        assert(waitFor(^BOOL{return d;}));
    };
    NSInteger (^webkitCount)(NSString *)=^NSInteger(NSString *q) {
        WKFindConfiguration *c=[WKFindConfiguration new]; c.caseSensitive=NO; c.wraps=NO;
        unselect();
        NSInteger n=0;
        for (;n<50;n++) {
            __block BOOL done=NO, hit=NO;
            [page findString:q withConfiguration:c completionHandler:^(WKFindResult *r){hit=r.matchFound; done=YES;}];
            assert(waitFor(^BOOL{return done;}));
            if (!hit) break;
        }
        unselect();
        return n;
    };
    load(@"<html><body><p>A café cafe CAFÉ</p><p>it\u2019s it's</p><p>\uFB01ne fine</p>"
        "<input value='needle in input'><textarea>needle area</textarea><input type=password value=needle>"
        "<iframe srcdoc='<p>needle frame</p>'></iframe><details><summary>sum</summary>needle closed</details>"
        "<p>needle main</p><p>sø so</p><p>łl l</p><p>straße strasse STRASSE</p><p>æther aether</p><p>Œuvre oeuvre</p>"
        "<p>co\u00ADop coop</p><p>a\u200Bb ab</p></body></html>");
    NSMutableDictionary *counted=[NSMutableDictionary dictionary];
    for (NSString *q in @[@"cafe",@"café",@"it's",@"it\u2019s",@"fine",@"needle",@"so",@"sø",@"l",@"ł",@"strasse",@"straße",
                          @"ss",@"aether",@"æther",@"oeuvre",@"œuvre",@"coop",@"ab"]) {
        NSInteger expected=webkitCount(q);
        counted[q]=@(expected);
        // Next visits every match once, in order, with the right total. WebKit
        // may start in the frame it last matched in, so the cycle is checked
        // from wherever the first search lands.
        NSInteger start=find(q,0,&count);
        for (NSInteger i=1;i<=expected;i++) {
            NSInteger want=(start-1+i)%expected+1, o=find(q,1,&count);
            if (start<1 || o!=want || count!=expected) {
                fprintf(stderr,"%s: %ld/%ld, want %ld/%ld\n",q.UTF8String,(long)o,(long)count,(long)want,(long)expected); assert(0);
            }
        }
    }
    // WebKit itself: an unaccented query finds accented text, not the reverse;
    // two fields, the page and the frame, but no password field or closed <details>.
    assert([counted[@"cafe"] isEqual:@3] && [counted[@"café"] isEqual:@2] && [counted[@"it's"] isEqual:@2] &&
           [counted[@"fine"] isEqual:@2] && [counted[@"needle"] isEqual:@4]);
    assert([counted[@"so"] isEqual:@2] && [counted[@"sø"] isEqual:@1] && [counted[@"strasse"] isEqual:@3] &&
           [counted[@"straße"] isEqual:@1] && [counted[@"coop"] isEqual:@2] && [counted[@"ab"] isEqual:@2]);

    // The cached text follows the page: DOM changes, a scripted field value,
    // a style rule added from script and a frame navigating itself.
    void (^run)(NSString *)=^(NSString *js) {
        __block BOOL d=NO;
        [page evaluateJavaScript:js completionHandler:^(id v, NSError *e){ if (e) fprintf(stderr,"%s\n",e.description.UTF8String); d=YES;}];
        assert(waitFor(^BOOL{return d;}));
        CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.2,false);
    };
    load(@"<html><body><p>otter one</p><p id=gone>otter two</p><textarea id=t>none</textarea>"
        "<iframe id=f srcdoc='<p>nothing</p>'></iframe></body></html>");
    assert(find(@"otter",0,&count)>=1 && count==2);
    run(@"document.body.insertAdjacentHTML('beforeend','<p>otter three</p>')");
    assert(find(@"otter",1,&count)>=1 && count==3);
    run(@"document.getElementById('t').value='otter four'");
    assert(find(@"otter",1,&count)>=1 && count==4);
    run(@"document.styleSheets.length ? 0 : document.head.appendChild(document.createElement('style'));"
        "document.styleSheets[0].insertRule('#gone { display: none }')");
    assert(find(@"otter",1,&count)>=1 && count==3);
    __block BOOL framed=NO;
    run(@"const f=document.getElementById('f'); f.onload=()=>{ f.contentDocument.body.innerHTML='<p>otter five</p>'; window.framed=1; };"
        "f.contentWindow.location.replace('about:blank')");
    assert(waitFor(^BOOL{
        __block id v=nil; __block BOOL d=NO;
        [page evaluateJavaScript:@"window.framed === 1" completionHandler:^(id x, NSError *e){v=x; d=YES;}];
        waitFor(^BOOL{return d;});
        return framed=[v isEqual:@YES];
    }));
    assert(find(@"otter",1,&count)>=1 && count==4);
    // The cache is dropped 2 s after it was built, and when Find ends.
    WKContentWorld *world=[WKContentWorld worldWithName:@"ChromeRewriteFind"];
    NSString *(^cache)(void)=^NSString *{
        __block id v=nil; __block BOOL d=NO;
        [page callAsyncJavaScript:@"const S = globalThis.__chromeRewriteFind; return S ? String(S.built.filter(Boolean).length) : 'none';"
                        arguments:@{} inFrame:nil inContentWorld:world completionHandler:^(id x, NSError *e){v=x ?: @"error"; d=YES;}];
        assert(waitFor(^BOOL{return d;}));
        return v;
    };
    assert([cache() isEqual:@"1"]);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode,2.3,false);
    assert([cache() isEqual:@"0"]);
    assert(find(@"otter",1,&count)>=1 && count==4 && [cache() isEqual:@"1"]);
    shell.findHandler(@"",2,^(NSInteger a, NSInteger b){});
    CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.2,false);
    assert([cache() isEqual:@"none"]);
    // A search still in flight when Find ends never rebuilds the cache.
    __block BOOL late=NO;
    shell.findHandler(@"otter",1,^(NSInteger a, NSInteger b){late=YES;});
    shell.findHandler(@"",2,^(NSInteger a, NSInteger b){});
    assert(waitFor(^BOOL{return late;}));
    CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.3,false);
    assert([cache() isEqual:@"none"]);

    // Linear in the page: a 2.8 MB page with long whitespace runs. The limit is
    // generous; the old script took about 22 s here.
    NSMutableString *big=[NSMutableString stringWithString:@"<html><body>"];
    while (big.length<2800000) [big appendString:@"<p>lorem   ipsum \n dolor sit amet fox consectetur      adipiscing elit</p>"];
    [big appendString:@"</body></html>"];
    load(big);
    NSDate *t0=[NSDate date];
    NSInteger opened=find(@"fox",0,&count);
    NSTimeInterval typed=-t0.timeIntervalSinceNow;
    assert(opened==1 && count>30000);
    NSInteger bigTotal=count;
    t0=[NSDate date];
    for (int i=0;i<10;i++) assert(find(@"fox",1,&count)==i+2 && count==bigTotal);
    NSTimeInterval next=-t0.timeIntervalSinceNow;
    fprintf(stderr,"2.8 MB page: count %.2f s, 10 x Next %.2f s\n",typed,next);
    assert(typed<8 && next<8);

    // The page cannot observe the counting world.
    __block id leaked=@"unset";
    [page evaluateJavaScript:@"typeof query + typeof __chromeRewriteFind" completionHandler:^(id v, NSError *e){leaked=v ?: @"error";}];
    assert(waitFor(^BOOL{return ![leaked isEqual:@"unset"];}) && [leaked isEqual:@"undefinedundefined"]);
    shell.findHandler(@"",2,^(NSInteger a, NSInteger b){});
    puts("WebKit and PDFKit Find counts passed");
 }
 return 0;
}
