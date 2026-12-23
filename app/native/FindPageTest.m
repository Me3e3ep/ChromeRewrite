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
    // The page cannot observe the counting world.
    __block id leaked=@"unset";
    [page evaluateJavaScript:@"typeof query" completionHandler:^(id v, NSError *e){leaked=v ?: @"error";}];
    assert(waitFor(^BOOL{return ![leaked isEqual:@"unset"];}) && [leaked isEqual:@"undefined"]);
    shell.findHandler(@"",2,^(NSInteger a, NSInteger b){});
    puts("WebKit and PDFKit Find counts passed");
 }
 return 0;
}
