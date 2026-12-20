#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
static void preview(ShellView *shell, NSString *path) {
    [shell layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[shell bitmapImageRepForCachingDisplayInRect:shell.bounds];
    [shell cacheDisplayInRect:shell.bounds toBitmapImageRep:rep];
    NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert([png writeToFile:path atomically:YES]);
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds]; window.contentView=shell;
        NSString *title=encode(@"Research"), *blue=encode(@"blue");
        NSString *a=[NSString stringWithFormat:@"1|%@|%@|%@|%@|10|0",encode(@"Reading"),encode(@"https://example.org"),title,blue];
        NSString *b=[NSString stringWithFormat:@"2|%@|%@|%@|%@|10|0",encode(@"Notes"),encode(@"about:blank"),title,blue];
        [shell apply:@[@"S",@"1",@"1",a,b]];
        NSView *page=ShellCreateNewTabView(); page.frame=shell.content.bounds; [shell.content addSubview:page];
        NSUInteger headers=0; for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:GroupButton.class]) headers++;
        assert(headers==1);
        NSString *dir=argc>1 ? @(argv[1]) : @"/tmp";
        preview(shell,[dir stringByAppendingPathComponent:@"groups-expanded.png"]);
        [shell apply:@[@"S",@"1",@"3",[a stringByReplacingOccurrencesOfString:@"|10|0" withString:@"|10|1"],[b stringByReplacingOccurrencesOfString:@"|10|0" withString:@"|10|1"],@"3|4e657720546162|61626f75743a626c616e6b||||0"]];
        NSUInteger tabs=0; for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:TabButton.class]) tabs++;
        assert(tabs==1);
        preview(shell,[dir stringByAppendingPathComponent:@"groups-collapsed.png"]);
    }
}
