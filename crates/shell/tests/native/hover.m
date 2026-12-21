// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/hover.m -o /tmp/hover-test
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
// Deterministic key state independent of desktop activation policy.
@interface FixtureWindow : NSWindow
@end
@implementation FixtureWindow
-(BOOL)isKeyWindow { return YES; }
@end
static void spin(double seconds) {
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]; [NSApp finishLaunching];
    NSWindow *window=[[FixtureWindow alloc] initWithContentRect:NSMakeRect(100,100,640,400)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    ShellView *shell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,640,400)];
    window.releasedWhenClosed=NO;
    window.contentView=shell; [window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    [window setContentSize:NSMakeSize(640,400)]; [shell setFrame:NSMakeRect(0,0,640,400)]; [shell layout];
    [shell apply:@[@"S",@"1",@"1",@"1|52656164696e67|68747470733a2f2f6578616d706c652e746573742f70726976617465|576f726b|626c7565|10|0",
        @"2|4e6f746573|68747470733a2f2f6e6f7465732e746573742f||"]];
    TabButton *first=nil,*second=nil;
    for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:TabButton.class]) {
        if ([((TabButton *)v).tid isEqual:@"1"]) first=(TabButton *)v; else second=(TabButton *)v;
    }
    assert(first && second);
    spin(0.3);
    first.hovered=YES; [shell queueHover:first]; spin(0.8);
    assert(shell.hoverPanel && window.isKeyWindow);
    NSString *preview=NSProcessInfo.processInfo.environment[@"HOVER_PREVIEW"];
    if (preview) {
        NSView *card=shell.hoverPanel.contentView;
        NSBitmapImageRep *rep=[card bitmapImageRepForCachingDisplayInRect:card.bounds];
        [card cacheDisplayInRect:card.bounds toBitmapImageRep:rep];
        [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:preview atomically:YES];
    }
    NSRect visible=window.screen.visibleFrame;
    assert(NSContainsRect(visible,shell.hoverPanel.frame));
    first.hovered=NO; [shell dismissHover];
    second.hovered=YES; [shell queueHover:second]; spin(0.25);
    assert(shell.hoverPanel && shell.hoverTab==second);
    [shell rebuild]; assert(!shell.hoverPanel);
    spin(0.8); assert(!shell.hoverPanel);
    [window close];
 }
 return 0;
}
