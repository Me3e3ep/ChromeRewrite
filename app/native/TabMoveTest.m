// Run from the project root with the command in README.md.
#import "Shell.h"
#import <WebKit/WebKit.h>
#import "TabMove.h"
#include <assert.h>
#include <unistd.h>
static NSMutableArray *commands;
static void record(const char *line) { [commands addObject:@(line)]; }
static void waitUntil(BOOL (^ready)(void)) {
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:8];
    while (!ready() && end.timeIntervalSinceNow>0) CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.02,true);
    assert(ready());
}
static id js(WKWebView *web, NSString *source) {
    __block BOOL done=NO;
    __block id result;
    [web evaluateJavaScript:source completionHandler:^(id value, NSError *error){
        if (error) NSLog(@"%@",error);
        assert(!error); result=value; done=YES;
    }];
    waitUntil(^BOOL{return done;});
    return result;
}
static void arrow(NSWindow *w, BOOL right) {
    NSString *chars=right?@"\uF703":@"\uF702";
    [NSApp sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagFunction
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil
        characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:right?124:123]];
}
int main(void) {
 @autoreleasepool {
    alarm(35);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    commands=[NSMutableArray array];
    ShellSetCommandSink(record);
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,800,500)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    ShellView *s=[[ShellView alloc] initWithFrame:w.contentView.bounds];
    w.contentView=s;
    [s apply:@[@"S",@"1",@"2",@"1|41|||||0",@"2|42|||||0",@"3|43|||||0"]];
    WKWebViewConfiguration *config=[WKWebViewConfiguration new];
    config.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
    installTabMove(config.userContentController);
    WKWebView *web=[[WKWebView alloc] initWithFrame:s.content.bounds configuration:config];
    [s.content addSubview:web];
    [web loadHTMLString:@"<button id=b>Test</button><textarea id=t>abcdef</textarea>"
        "<div contenteditable id=d>text</div><iframe id=f srcdoc='<input value=abcdef><button>go</button>'></iframe>" baseURL:nil];
    [w makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:NO block:^(NSTimer *timer){
        waitUntil(^BOOL{return w.keyWindow && !web.loading;});
        [w makeFirstResponder:web];
        js(web,@"b.focus(); b.dispatchEvent(new KeyboardEvent('keydown',{metaKey:true,shiftKey:true,key:'ArrowRight',bubbles:true}))");
        assert([js(web,@"!window.webkit?.messageHandlers?.moveTab") boolValue]);
        arrow(w,YES);
        waitUntil(^BOOL{return commands.count>0;});
        assert([commands[0] isEqual:@"move\t1\t2\t2"]);
        js(web,@"t.focus(); t.setSelectionRange(3,3)");
        arrow(w,NO);
        waitUntil(^BOOL{return [js(web,@"t.selectionStart===0 && t.selectionEnd===3") boolValue];});
        js(web,@"d.focus()");
        arrow(w,YES);
        js(web,@"const input=f.contentDocument.querySelector('input');input.focus();input.setSelectionRange(3,3)");
        arrow(w,YES);
        waitUntil(^BOOL{return [js(web,@"input.selectionStart===3 && input.selectionEnd===6") boolValue];});
        js(web,@"f.contentDocument.querySelector('button').focus()");
        arrow(w,NO);
        waitUntil(^BOOL{return commands.count>=2;});
        assert(commands.count==2 && [commands[1] isEqual:@"move\t1\t2\t0"]);
        puts("WebKit tab movement and editor selection passed");
        exit(0);
    }];
    [NSApp run];
 }
}
