#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
#import <objc/runtime.h>
@interface NSWorkspace (TestMotion)
-(BOOL)testReducedMotion;
@end
@implementation NSWorkspace (TestMotion)
-(BOOL)testReducedMotion { return YES; }
@end
static void preview(ShellView *shell, NSString *path) {
    [shell layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[shell bitmapImageRepForCachingDisplayInRect:shell.bounds];
    [shell cacheDisplayInRect:shell.bounds toBitmapImageRep:rep];
    if ([path hasSuffix:@"groups-expanded.png"]) {
        CGFloat scale=rep.pixelsWide/NSWidth(shell.bounds);
        // The inactive member has a blue baseline, the active member an open base.
        // Blue in both appearances; the strip and toolbar are neutral grays.
        NSColorSpace *srgb=NSColorSpace.sRGBColorSpace;
        NSColor *line=[[rep colorAtX:500*scale y:39*scale] colorUsingColorSpace:srgb];
        NSColor *top=[[rep colorAtX:500*scale y:8*scale] colorUsingColorSpace:srgb];
        NSColor *curve=[[rep colorAtX:300*scale y:7*scale] colorUsingColorSpace:srgb];
        NSColor *base=[[rep colorAtX:300*scale y:39*scale] colorUsingColorSpace:srgb];
        BOOL (^blue)(NSColor *)=^BOOL(NSColor *c) { return c.blueComponent>0.8 && c.blueComponent-c.redComponent>0.3; };
        BOOL (^neutral)(NSColor *)=^BOOL(NSColor *c) { return fabs(c.blueComponent-c.redComponent)<0.06; };
        assert(blue(line) && neutral(top));
        assert(blue(curve) && neutral(base));
    }
    NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert([png writeToFile:path atomically:YES]);
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        ShellView *shell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,1100,760)]; window.contentView=shell;
        [shell layout];
        NSString *title=encode(@"Research"), *blue=encode(@"blue");
        NSString *a=[NSString stringWithFormat:@"1|%@|%@|%@|%@|10|0",encode(@"Reading"),encode(@"https://example.org"),title,blue];
        NSString *b=[NSString stringWithFormat:@"2|%@|%@|%@|%@|10|0",encode(@"Notes"),encode(@"about:blank"),title,blue];
        [shell apply:@[@"S",@"1",@"1",a,b]];
        NSView *page=ShellCreateNewTabView(); page.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable; page.frame=shell.content.bounds; [shell.content addSubview:page];
        NSUInteger headers=0; for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:GroupButton.class]) headers++;
        assert(headers==1);
        NSString *dir=argc>1 ? @(argv[1]) : @"/tmp";
        preview(shell,[dir stringByAppendingPathComponent:@"groups-expanded.png"]);
        [shell apply:@[@"S",@"1",@"3",[a stringByReplacingOccurrencesOfString:@"|10|0" withString:@"|10|1"],[b stringByReplacingOccurrencesOfString:@"|10|0" withString:@"|10|1"],@"3|4e657720546162|61626f75743a626c616e6b||||0"]];
        NSUInteger tabs=0; for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost) tabs++;
        assert(tabs==1);
        preview(shell,[dir stringByAppendingPathComponent:@"groups-collapsed.png"]);
        [shell apply:@[@"S",@"1",@"1",a,b]];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.4]];
        NSUInteger live=0, ghosts=0;
        for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:TabButton.class]) {
            if (((TabButton *)v).animationGhost) ghosts++;
            else { live++; assert(v.alphaValue > 0.99); }
        }
        assert(live==2 && ghosts==0);
        Method original=class_getInstanceMethod(NSWorkspace.class,@selector(accessibilityDisplayShouldReduceMotion));
        Method replacement=class_getInstanceMethod(NSWorkspace.class,@selector(testReducedMotion));
        method_exchangeImplementations(original,replacement);
        [shell apply:@[@"S",@"1",@"3",[a stringByReplacingOccurrencesOfString:@"|10|0" withString:@"|10|1"],[b stringByReplacingOccurrencesOfString:@"|10|0" withString:@"|10|1"],@"3|4e657720546162|61626f75743a626c616e6b||||0"]];
        for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:TabButton.class]) assert(!((TabButton *)v).animationGhost);
        [shell apply:@[@"S",@"1",@"1",a,b]];
        for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:TabButton.class]) assert(v.alphaValue==1);
        method_exchangeImplementations(original,replacement);
        [window setContentSize:NSMakeSize(440,360)];
        [shell apply:@[@"S",@"1",@"1",a,b]];
        preview(shell,[dir stringByAppendingPathComponent:@"groups-narrow.png"]);
    }
}
