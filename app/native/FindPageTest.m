// Standalone synthetic PDFKit / WebKit integration fixture.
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
    [finder search:@"needle" direction:0 result:^(BOOL f){found=f; done=YES;}];
    assert(waitFor(^BOOL{return done;} ) && found);
    PDFSelection *first=pdf.currentSelection;
    [finder search:@"needle" direction:1 result:^(BOOL f){found=f;}]; assert(found);
    PDFSelection *second=pdf.currentSelection;
    assert(!NSEqualRects([first boundsForPage:[doc pageAtIndex:0]],[second boundsForPage:[doc pageAtIndex:0]]));
    [finder search:@"needle" direction:-1 result:^(BOOL f){found=f;}]; assert(found);
    [finder clear];
    assert(!pdf.currentSelection && !doc.isFinding);
    // A manual selection made after the match must survive Find retirement
    // and be available to park with the document.
    done=NO;
    [finder search:@"needle" direction:0 result:^(BOOL f){done=f;}];
    assert(waitFor(^BOOL{return done;}));
    PDFSelection *manual=[[doc pageAtIndex:0] selectionForRange:NSMakeRange(0,9)];
    [pdf setCurrentSelection:manual animate:NO];
    [finder clear];
    assert([pdf.currentSelection.string isEqual:@"Synthetic"]);
    done=NO;
    [finder search:@"needle" direction:0 result:^(BOOL f){done=f;}];
    assert(waitFor(^BOOL{return done;}));
    [pdf.currentSelection extendSelectionAtStart:1];
    [finder clear];
    assert([pdf.currentSelection.string isEqual:@" needle"]);
    [finder search:@"needle" direction:0 result:^(BOOL f){}];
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
 }
 return 0;
}
