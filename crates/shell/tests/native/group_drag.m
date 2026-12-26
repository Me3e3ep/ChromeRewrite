// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/group_drag.m -o /tmp/group_drag
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>

// Supply the tracking loop with local drag events without moving the user's pointer.
@interface DragWindow : NSWindow
@property(nonatomic,strong) NSMutableArray<NSEvent *> *events;
@end
@implementation DragWindow
-(NSEvent *)nextEventMatchingMask:(NSEventMask)mask {
    if (!self.events.count) return [super nextEventMatchingMask:mask];
    NSEvent *event=self.events.firstObject;
    [self.events removeObjectAtIndex:0];
    return event;
}
@end
static NSString *command;
static void receive(const char *line) { command=@(line); }
static NSEvent *mouse(NSWindow *window,NSEventType kind,NSPoint point) {
    return [NSEvent mouseEventWithType:kind location:point modifierFlags:0 timestamp:0
        windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
}
static void drag(ShellView *shell,NSUInteger index,CGFloat x,CGFloat y,NSString *expected) {
    DragWindow *window=(DragWindow *)shell.window;
    NSView *source=shell.strip.subviews[index];
    NSPoint start=[source convertPoint:NSMakePoint(NSMidX(source.bounds),16) toView:nil];
    NSPoint end=[shell.strip convertPoint:NSMakePoint(x,y) toView:nil];
    NSView *parent=shell.superview;
    assert([shell hitTest:[parent convertPoint:start fromView:nil]]==source);
    command=nil;
    window.events=[NSMutableArray arrayWithObject:mouse(window,NSEventTypeLeftMouseDragged,end)];
    // Hold the pointer at the edge for roughly 60 ms.
    for (int i=1;i<=4;i++) [window.events addObject:[NSEvent otherEventWithType:NSEventTypePeriodic
        location:NSZeroPoint modifierFlags:0 timestamp:i*.015 windowNumber:window.windowNumber
        context:nil subtype:0 data1:0 data2:0]];
    [window.events addObject:mouse(window,NSEventTypeLeftMouseUp,end)];
    [source mouseDown:mouse(window,NSEventTypeLeftMouseDown,start)];
    NSLog(@"Drag %lu -> %.0f: %@ (expected %@)",(unsigned long)index,x,command,expected);
    assert(expected ? [command isEqual:expected] : !command);
}
int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]; [NSApp finishLaunching];
    ShellSetCommandSink(receive);
    DragWindow *window=[[DragWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,400)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;
    ShellView *shell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,1100,400)];
    shell.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    window.contentView=shell;
    [window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    [window setContentSize:NSMakeSize(1100,400)];
    [shell setFrame:NSMakeRect(0,0,1100,400)];
    [shell layout];
    NSArray *snapshot=@[@"S",@"1",@"1",@"1|41||41|626c7565|10|0",@"2|42||42|726564|11|1",
        @"3|43||42|726564|11|1",@"4|44|||||0"];
    [shell apply:snapshot]; [shell layoutSubtreeIfNeeded];
    NSArray *items=shell.strip.subviews;
    assert(items.count==4);
    CGFloat end=NSMaxX([items[3] frame])+15;
    drag(shell,0,end,16,@"groupmove\t1\t10\t3");
    drag(shell,1,end,16,@"drop\t1\t1\t3\t-");
    drag(shell,3,NSMidX([items[1] frame]),16,@"drop\t1\t4\t0\t10");
    // A tab passes a collapsed group as Chrome does; overlapping the end of
    // group 10 by more than a quarter of its width joins that group instead.
    drag(shell,3,NSMinX([items[2] frame])+5,16,@"drop\t1\t4\t1\t10");
    drag(shell,3,NSMaxX([items[2] frame])+60,16,@"drop\t1\t4\t1\t-");
    drag(shell,2,15,16,@"groupmove\t1\t11\t0");
    drag(shell,0,end,-90,nil);
    drag(shell,1,end,-90,nil);
    NSMutableArray *crowded=[@[@"S",@"1",@"12"] mutableCopy];
    for (int i=1;i<=12;i++) [crowded addObject:[NSString stringWithFormat:@"%d|41||%@|6379616e|%d|0",i,encode(@"Long study group name"),(i-1)/4+1]];
    [shell apply:crowded];
    for (NSNumber *width in @[@440,@640,@440,@1100,@440]) {
        [window setContentSize:NSMakeSize(width.doubleValue,340)];
        [shell layout]; [shell layoutSubtreeIfNeeded];
        NSView *last=shell.strip.subviews.lastObject;
        NSLog(@"width %@ visible %@ selected %@",width,NSStringFromRect(shell.strip.visibleRect),NSStringFromRect(last.frame));
        assert(NSContainsRect(shell.strip.visibleRect,last.frame));
        assert(NSMaxX(shell.plus.frame)<=NSWidth(shell.bounds));
        assert(NSMinX(shell.viewport.frame)>=NSMaxX(shell.tabSearch.frame));
        assert(NSMinX(shell.plus.frame)>=NSMaxX([shell convertRect:last.bounds fromView:last]));
    }
    // Sweep both edges over each chip. The model and drag coordinates stay
    // intact while partial chips are suppressed and full chips become live.
    for (NSView *chip in shell.strip.subviews) {
        if (![chip isKindOfClass:GroupButton.class]) continue;
        [shell.strip scrollRectToVisible:chip.frame];
        assert(!chip.hidden);
        // The last chip can be too near the end to scroll half out of sight.
        CGFloat furthest=NSWidth(shell.strip.frame)-NSWidth(shell.viewport.bounds);
        [shell.strip scrollPoint:NSMakePoint(MIN(NSMidX(chip.frame),furthest),0)];
        assert(chip.hidden==(NSMidX(chip.frame)<=furthest || furthest>NSMinX(chip.frame)));
        [shell.strip scrollRectToVisible:chip.frame];
        assert(!chip.hidden);
        if (NSMidX(chip.frame)>NSWidth(shell.viewport.bounds)) {
            [shell.strip scrollPoint:NSMakePoint(NSMidX(chip.frame)-NSWidth(shell.viewport.bounds),0)];
            assert(chip.hidden);
            [shell.strip scrollRectToVisible:chip.frame];
            assert(!chip.hidden);
        }
    }
    [shell.strip scrollPoint:NSZeroPoint];
    assert(NSMinX(shell.strip.visibleRect)==0);
    drag(shell,1,NSMaxX(shell.strip.visibleRect)-4,16,@"drop\t1\t1\t5\t2");
    assert(NSMinX(shell.strip.visibleRect)>0);
    [window close];
 }
}
