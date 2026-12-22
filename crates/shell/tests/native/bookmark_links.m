// Bookmark bar clicks with ⌘, ⇧ and the middle button open like links.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
#include <unistd.h>

static NSString *command;
static void recordCommand(const char *line) { command=@(line); }

static BookmarkButton *findBookmark(NSView *view) {
    if ([view isKindOfClass:BookmarkButton.class] && [((BookmarkButton *)view).payload[@"url"] length]) return (BookmarkButton *)view;
    for (NSView *sub in view.subviews) { BookmarkButton *b=findBookmark(sub); if (b) return b; }
    return nil;
}
static NSEvent *mouse(NSWindow *w, NSPoint p, NSEventType type, NSEventModifierFlags flags, BOOL middle) {
    NSEvent *e=[NSEvent mouseEventWithType:type location:p modifierFlags:flags
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber
        context:nil eventNumber:1 clickCount:1 pressure:1];
    if (!middle) return e;
    CGEventRef c=CGEventCreateCopy(e.CGEvent);
    CGEventSetIntegerValueField(c,kCGMouseEventButtonNumber,kCGMouseButtonCenter);
    e=[NSEvent eventWithCGEvent:c];
    CFRelease(c);
    return e;
}
static void click(NSButton *b, NSEventModifierFlags flags, BOOL middle, NSString *expected) {
    NSWindow *w=b.window;
    NSPoint p=[b convertPoint:NSMakePoint(NSMidX(b.bounds),NSMidY(b.bounds)) toView:nil];
    command=nil;
    if (middle) {
        [NSApp sendEvent:mouse(w,p,NSEventTypeOtherMouseDown,flags,YES)];
        [NSApp sendEvent:mouse(w,p,NSEventTypeOtherMouseUp,flags,YES)];
    } else {
        [NSApp postEvent:mouse(w,p,NSEventTypeLeftMouseUp,flags,NO) atStart:YES];
        [NSApp sendEvent:mouse(w,p,NSEventTypeLeftMouseDown,flags,NO)];
        NSEvent *up=[NSApp nextEventMatchingMask:NSEventMaskLeftMouseUp untilDate:nil inMode:NSDefaultRunLoopMode dequeue:YES];
        if (up) [NSApp sendEvent:up];
    }
    if (![command isEqual:expected]) NSLog(@"Expected %@, got %@",expected,command);
    assert([command isEqual:expected]);
}

int main(void) {
 @autoreleasepool {
    alarm(20);
    NSEventModifierFlags cmd=NSEventModifierFlagCommand, shift=NSEventModifierFlagShift;
    assert(!ShellLinkDisposition(0,NO));
    assert([ShellLinkDisposition(cmd,NO) isEqual:@"bg"]);
    assert([ShellLinkDisposition(cmd|shift,NO) isEqual:@"fg"]);
    assert([ShellLinkDisposition(shift,NO) isEqual:@"win"]);
    assert([ShellLinkDisposition(0,YES) isEqual:@"bg"]);
    assert([ShellLinkDisposition(shift,YES) isEqual:@"fg"]);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    ShellSetCommandSink(recordCommand);
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,900,550)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    ShellView *s=[[ShellView alloc] initWithFrame:w.contentView.bounds];
    w.contentView=s;
    [w makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
        if (!w.keyWindow) return;
        [timer invalidate];
        [s apply:@[@"S",@"1",@"1",@"1|41|||||0"]];
        s.bookmarkNodes=@[@{@"title":@"Study",@"url":@"https://a.test/"}];
        [s layoutSubtreeIfNeeded];
        BookmarkButton *b=findBookmark(s);
        assert(b);
        NSString *hex=@"68747470733a2f2f612e746573742f";
        click(b,0,NO,[@"nav\t1\t1\t" stringByAppendingString:hex]);
        click(b,cmd,NO,[NSString stringWithFormat:@"open\t1\t%@\tbg",hex]);
        click(b,cmd|shift,NO,[NSString stringWithFormat:@"open\t1\t%@\tfg",hex]);
        click(b,shift,NO,[NSString stringWithFormat:@"open\t1\t%@\twin",hex]);
        click(b,0,YES,[NSString stringWithFormat:@"open\t1\t%@\tbg",hex]);
        puts("Bookmark link clicks passed");
        exit(0);
    }];
    [NSApp run];
 }
}
