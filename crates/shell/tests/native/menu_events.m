// AppKit local monitors see these events before the window dispatches them.
// A synthetic content button stands in for WebKit without touching a profile.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
#include <unistd.h>

static NSString *command;
static void recordCommand(const char *line) { command=@(line); }

static void click(NSView *view) {
    assert(view && view.window.keyWindow);
    NSWindow *w=view.window;
    [w.contentView layoutSubtreeIfNeeded];
    NSPoint p=[view convertPoint:NSMakePoint(NSMidX(view.bounds),NSMidY(view.bounds)) toView:nil];
    NSEvent *(^event)(NSEventType)=^NSEvent *(NSEventType type){
        return [NSEvent mouseEventWithType:type location:p modifierFlags:0
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber
            context:nil eventNumber:1 clickCount:1 pressure:1];
    };
    command=nil;
    [NSApp postEvent:event(NSEventTypeLeftMouseUp) atStart:YES];
    [NSApp sendEvent:event(NSEventTypeLeftMouseDown)];
    // If the monitor swallowed the down event, drain its unconsumed up event.
    NSEvent *up=[NSApp nextEventMatchingMask:NSEventMaskLeftMouseUp untilDate:nil
        inMode:NSDefaultRunLoopMode dequeue:YES];
    if (up) [NSApp sendEvent:up];
}

static void key(ShellView *s, unsigned short code, NSString *chars, NSEventModifierFlags flags,
                BOOL repeat, NSString *expected) {
    command=nil;
    [NSApp sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:s.window.windowNumber context:nil characters:chars
        charactersIgnoringModifiers:chars isARepeat:repeat keyCode:code]];
    if (expected && ![command isEqual:expected]) NSLog(@"Expected %@, got %@",expected,command);
    assert(expected ? [command isEqual:expected] : !command);
}

static void exercise(ShellView *s, int tag, NSButton *content, NSWindow *other) {
    NSView *button=[s viewWithTag:tag];
    assert([s.window makeFirstResponder:button] && s.window.firstResponder==button);
    key(s,36,@"\r",0,NO,nil);
    assert(s.dropdown.anchor==button);
    key(s,53,@"\033",0,NO,nil);
    assert(!s.dropdown);
    click(button);
    assert(s.dropdown.anchor==button);
    click(button);
    assert(!s.dropdown);
    click(button);
    click(content);
    assert(!s.dropdown && [command isEqual:@"new\t1"]);
    click(button);
    click(s.plus);
    assert(!s.dropdown && [command isEqual:@"new\t1"]);
    click(button);
    NSView *second=[s viewWithTag:tag==35 ? 30 : 35];
    click(second);
    assert(s.dropdown.anchor==second);
    [other makeKeyAndOrderFront:nil];
    assert(!s.dropdown);
    [s.window makeKeyAndOrderFront:nil];
    click(button);
    key(s,53,@"\033",0,NO,nil);
    assert(!s.dropdown);
    click(button);
    key(s,125,@"\uF701",NSEventModifierFlagFunction,NO,nil);
    assert(s.dropdown.highlight==s.dropdown.rows.firstObject);
    key(s,36,@"\r",0,NO,tag==35 ? @"groupnew\t1\t1\t\t626c7565" : @"new\t1");
    assert(!s.dropdown);
    NSEventModifierFlags cmd=NSEventModifierFlagCommand, ctrl=NSEventModifierFlagControl,
        shift=NSEventModifierFlagShift;
    click(button); key(s,17,@"t",cmd,NO,@"new\t1");
    assert(!s.dropdown);
    click(button); key(s,13,@"w",cmd,NO,@"close\t1\t1");
    click(button); key(s,17,@"T",cmd|shift,NO,@"reopen");
    click(button); key(s,45,@"n",cmd,NO,@"window");
    click(button); key(s,48,@"\t",ctrl,NO,@"select\t1\t2");
    click(button); key(s,48,@"\t",ctrl|shift,NO,@"select\t1\t3");
    click(button); key(s,35,@"p",ctrl|cmd,NO,@"groupnew\t1\t1\t\t626c7565");
    key(s,35,@"p",ctrl|cmd,YES,nil);
    click(button); key(s,37,@"l",cmd,NO,nil);
    assert(!s.dropdown && s.address.currentEditor);
    key(s,123,@"\uF702",cmd|shift|NSEventModifierFlagFunction,NO,nil);
    key(s,124,@"\uF703",cmd|shift|NSEventModifierFlagFunction,NO,nil);
    click(button); key(s,3,@"f",cmd,NO,nil);
    assert(!s.dropdown && s.findField.currentEditor);
    [s closeFind];
}

int main(void) {
 @autoreleasepool {
    alarm(20);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    ShellSetCommandSink(recordCommand);
    NSWindow *(^window)(void)=^{
        return [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,900,550)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    };
    NSWindow *w=window(), *other=window();
    ShellView *s=[[ShellView alloc] initWithFrame:w.contentView.bounds];
    w.contentView=s;
    [w makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
        if (!w.keyWindow) return;
        [timer invalidate];
        assert(w.keyWindow);
        [s apply:@[@"S",@"1",@"1",@"1|41|||||0",@"2|42||41|626c7565|10|0",@"3|43|||||0"]];
        [s layoutSubtreeIfNeeded];
        NSButton *content=[NSButton buttonWithTitle:@"Content" target:s action:@selector(newTab:)];
        content.frame=NSMakeRect(500,100,100,40);
        [s.content addSubview:content];
        exercise(s,35,content,other);
        exercise(s,30,content,other);
        // A click on a webpage tab focuses its page, where ⇧⌘→ moves the tab.
        // A blank tab would focus the address field instead.
        [s apply:@[@"S",@"1",@"1",@"1|41|687474703a2f2f61||||0",@"2|42|687474703a2f2f62||||0",@"3|43|687474703a2f2f63||||0"]];
        [s layoutSubtreeIfNeeded];
        click(s.strip.subviews.firstObject);
        assert(!s.stripFocus && s.window.firstResponder==content);
        key(s,124,@"\uF703",NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagFunction,NO,@"move\t1\t1\t1");
        [s apply:@[@"S",@"1",@"2",@"1|41|687474703a2f2f61||||0",@"2|42|687474703a2f2f62||||0",@"3|43|687474703a2f2f63||||0"]];
        [s layoutSubtreeIfNeeded];
        click(s.strip.subviews[1]);
        key(s,123,@"\uF702",NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagFunction,NO,@"move\t1\t2\t0");
        // A native page control should allow movement even after address editing
        // cleared strip focus. Text editors must keep their selection shortcuts.
        key(s,37,@"l",NSEventModifierFlagCommand,NO,nil);
        assert(!s.stripFocus && s.address.currentEditor);
        NSTextField *editor=[[NSTextField alloc] initWithFrame:NSMakeRect(200,30,220,28)];
        editor.stringValue=@"Text selection";
        [s.content addSubview:editor];
        assert([w makeFirstResponder:editor] && editor.currentEditor);
        NSEventModifierFlags move=NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagFunction;
        [editor.currentEditor setSelectedRange:NSMakeRange(4,0)];
        key(s,123,@"\uF702",move,NO,nil);
        assert(NSEqualRanges(editor.currentEditor.selectedRange,NSMakeRange(0,4)));
        [editor.currentEditor setSelectedRange:NSMakeRange(4,0)];
        key(s,124,@"\uF703",move,NO,nil);
        assert(NSEqualRanges(editor.currentEditor.selectedRange,NSMakeRange(4,10)));
        assert([w makeFirstResponder:content] && w.firstResponder==content);
        key(s,123,@"\uF702",move,NO,@"move\t1\t2\t0");
        key(s,124,@"\uF703",move,NO,@"move\t1\t2\t2");
        NSMutableArray *tabs=[@[@"S",@"1",@"1",@"1|41|||||0"] mutableCopy];
        for (int i=2;i<=32;i++) {
            [tabs addObject:[NSString stringWithFormat:@"%d|41||41|626c7565|%d|1",i,i+20]];
        }
        [s apply:tabs];
        click([s viewWithTag:35]);
        key(s,126,@"\uF700",NSEventModifierFlagFunction,NO,nil);
        assert(s.dropdown.highlight==s.dropdown.rows.lastObject);
        assert(NSMinY(s.dropdown.documentVisibleRect)>0);
        key(s,124,@"\uF703",NSEventModifierFlagFunction,NO,nil);
        assert(s.dropdown.rows.count==2);
        key(s,123,@"\uF702",NSEventModifierFlagFunction,NO,nil);
        assert(s.dropdown.rows.count==32);
        assert(s.dropdown.highlight==s.dropdown.rows.lastObject);
        assert(NSContainsRect(s.dropdown.documentVisibleRect,s.dropdown.highlight.frame));
        key(s,53,@"\033",0,NO,nil);
        exit(0);
    }];
    [NSApp run];
 }
}
