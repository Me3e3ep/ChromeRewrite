// WebKit keyboard checks with the real menu bar: Undo and Redo in a textarea,
// menu shortcuts from page focus, the focused element after a tab switch and
// Space scrolling. Local HTML only, in a non-persistent data store.
// Built and run by app/tests/keyboard.rs.
#import "Shell.h"
#import "MainMenu.h"
#import "LossyUTF8.h"
#import <WebKit/WebKit.h>
#include <assert.h>
#include <unistd.h>

static NSMutableArray<NSString *> *commands;
static void record(const char *line) { [commands addObject:@(line)]; }
static void waitUntil(NSString *what, BOOL (^ready)(void)) {
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:8];
    while (!ready() && end.timeIntervalSinceNow>0) CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.02,true);
    if (!ready()) { fprintf(stderr,"Timed out: %s\n",LossyUTF8(what)); exit(1); }
}
static id js(WKWebView *web, NSString *source) {
    __block BOOL done=NO;
    __block id result;
    [web evaluateJavaScript:source completionHandler:^(id value, NSError *error){
        if (error) NSLog(@"%@",error);
        assert(!error); result=value; done=YES;
    }];
    waitUntil(source,^BOOL{return done;});
    return result;
}
static void key(NSWindow *w, unsigned short code, NSString *chars, NSEventModifierFlags flags) {
    NSEvent *(^make)(NSEventType)=^NSEvent *(NSEventType type) {
        return [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:flags
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil
            characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:code];
    };
    [NSApp sendEvent:make(NSEventTypeKeyDown)];
    [NSApp sendEvent:make(NSEventTypeKeyUp)];
}
// WebKit answers key events asynchronously; unhandled shortcuts come back to the menu.
static void shortcut(NSWindow *w, unsigned short code, NSString *chars, NSEventModifierFlags flags, NSString *expected) {
    [commands removeAllObjects];
    key(w,code,chars,flags);
    waitUntil(expected,^BOOL{return [commands containsObject:expected];});
    assert(commands.count==1);
}
static BOOL value(WKWebView *web, NSString *expected) {
    return [js(web,@"t.value") isEqual:expected];
}

@interface MenuHost : NSObject <ShellMenuHost>
@end
@implementation MenuHost
-(void)diagnostics:(id)s {} -(void)toggleQuitWarning:(id)s {} -(void)newTabFromMenu:(id)s {}
-(void)newWindow:(id)s {} -(void)reopenClosedTab:(id)s {} -(void)openPDF:(id)s {}
-(void)openLocation:(id)s {} -(void)closeTabOrWindow:(id)s {} -(void)importBookmarks:(id)s {}
-(void)prompt:(NSMenuItem *)s {} -(void)saveSession:(id)s {} -(void)restoreSession:(id)s {}
-(void)showHistory:(id)s {} -(void)clearBrowsingData:(id)s {} -(void)bookmark:(id)s {}
-(void)bookmarkManager:(id)s {}
@end

int main(void) {
 @autoreleasepool {
    alarm(60);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    commands=[NSMutableArray array];
    ShellSetCommandSink(record);
    MenuHost *host=[MenuHost new];
    ShellInstallMainMenu(host,NULL,NULL);
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,800,500)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    ShellView *s=[[ShellView alloc] initWithFrame:w.contentView.bounds];
    w.contentView=s;
    NSArray *snapshot=@[@"S",@"1",@"1",@"1|41|687474703a2f2f61||||0",@"2|42|687474703a2f2f62||||0",@"3|43|687474703a2f2f63||||0"];
    [s apply:snapshot];
    WKWebViewConfiguration *config=[WKWebViewConfiguration new];
    config.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
    WKWebView *web=[[WKWebView alloc] initWithFrame:s.content.bounds configuration:config];
    web.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    [s.content addSubview:web];
    [web loadHTMLString:@"<textarea id=t></textarea><button id=b>b</button><div style='height:5000px'>long</div>" baseURL:nil];
    [w makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:NO block:^(NSTimer *timer){
        waitUntil(@"key window and page load",^BOOL{return w.keyWindow && !web.loading;});
        const NSEventModifierFlags cmd=NSEventModifierFlagCommand, shift=NSEventModifierFlagShift,
            opt=NSEventModifierFlagOption, fn=NSEventModifierFlagFunction|NSEventModifierFlagNumericPad;
        [w makeFirstResponder:web];
        js(web,@"t.focus()");
        key(w,7,@"x",0); key(w,16,@"y",0);
        waitUntil(@"typing",^BOOL{return value(web,@"xy");});
        key(w,6,@"z",cmd);
        waitUntil(@"undo",^BOOL{return value(web,@"");});
        key(w,6,@"Z",cmd|shift);
        waitUntil(@"redo",^BOOL{return value(web,@"xy");});
        puts("Undo and Redo in a web textarea passed");

        // A tab switch detaches the view. Returning restores the textarea's focus.
        NSView *other=[[NSView alloc] initWithFrame:s.content.bounds];
        [web removeFromSuperview];
        [s.content addSubview:other];
        [s apply:@[@"S",@"1",@"2",snapshot[3],snapshot[4],snapshot[5]]];
        [other removeFromSuperview];
        [s.content addSubview:web];
        [s apply:snapshot];
        [s restoreFocusForSelectedTab];
        assert(w.firstResponder==web || [(NSView *)w.firstResponder isDescendantOf:web]);
        key(w,6,@"z",0);
        waitUntil(@"typing after return",^BOOL{return value(web,@"xyz");});
        puts("Focused element restored after a tab switch");

        // Shortcuts reach the menu while a non-editable page has focus.
        js(web,@"t.blur(); b.focus()");
        [s setNavigationBack:YES forward:YES loading:NO reload:YES];
        shortcut(w,15,@"r",cmd,@"reload\t1\t1");
        shortcut(w,15,@"R",cmd|shift,@"reload-hard\t1\t1");
        shortcut(w,33,@"[",cmd,@"back\t1\t1");
        shortcut(w,30,@"]",cmd,@"forward\t1\t1");
        shortcut(w,124,@"\uF703",cmd|opt|fn,@"select\t1\t2");
        shortcut(w,123,@"\uF702",cmd|opt|fn,@"select\t1\t3");
        shortcut(w,18,@"1",cmd,@"select\t1\t1");
        shortcut(w,25,@"9",cmd,@"select\t1\t3");
        __block NSString *found=nil;
        s.findHandler=^(NSString *q, NSInteger d, void (^done)(NSInteger, NSInteger)) { if (q.length) found=q; done(1,1); };
        js(web,@"getSelection().selectAllChildren(b)");
        key(w,14,@"e",cmd);
        waitUntil(@"use selection for find",^BOOL{return [found isEqual:@"b"];});
        [s closeFind];
        puts("Menu shortcuts from page focus passed");

        // Esc stops a load only when the page leaves it unhandled.
        __block int stops=0;
        s.stopNavigation=^{ stops++; };
        [s setNavigationBack:NO forward:NO loading:YES reload:YES];
        [w makeFirstResponder:web];
        js(web,@"b.focus()");
        key(w,53,@"\033",0);
        waitUntil(@"esc stops loading",^BOOL{return stops==1;});
        js(web,@"window.escapes=0; t.addEventListener('keydown',e=>{if(e.key==='Escape'){e.preventDefault();escapes++;}}); t.focus()");
        key(w,53,@"\033",0);
        waitUntil(@"page handles esc",^BOOL{return [js(web,@"escapes") intValue]==1;});
        key(w,6,@"z",0);   // A later key proves Esc was fully processed.
        waitUntil(@"typing after esc",^BOOL{return value(web,@"xyzz");});
        assert(stops==1);
        [s setNavigationBack:NO forward:NO loading:NO reload:YES];
        s.stopNavigation=nil;
        puts("Esc reaches the page before it stops loading");

        // Space scrolls once the page has focus.
        [w makeFirstResponder:web];
        js(web,@"document.activeElement.blur(); scrollTo(0,0)");
        key(w,49,@" ",0);
        waitUntil(@"space scroll",^BOOL{return [js(web,@"scrollY") doubleValue]>100;});
        puts("Space scrolls the focused page");
        exit(0);
    }];
    [NSApp run];
 }
}
