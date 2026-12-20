// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/layout.m -o /tmp/shell-layout
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        assert(siteIcon([NSURL URLWithString:@"https://github.com"]) != nil);
        assert(siteIcon([NSURL URLWithString:@"https://www.youtube.com/watch?v=sample"]) != nil);
        assert(siteIcon([NSURL URLWithString:@"https://github.com.example.org"]) == nil);
        assert(siteIcon([NSURL URLWithString:@"http://github.com"]) == nil);
        TabButton *tab=[[TabButton alloc] initWithFrame:NSMakeRect(0,0,30,34)];
        tab.hovered=YES;
        assert(NSIsEmptyRect(tab.closeRect));
        [tab setFrameSize:NSMakeSize(232,34)];
        assert(NSPointInRect(NSMakePoint(210,17),tab.closeRect));
        tab.hovered=NO;
        assert(NSIsEmptyRect(tab.closeRect));

        // Supply one shortcut in memory without changing the user's defaults.
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{
            @"ShellNewTabShortcuts":@[@{@"name":@"Sample",@"url":@"https://example.org"}]
        } forName:NSArgumentDomain];
        NewTabView *page=[[NewTabView alloc] initWithFrame:NSMakeRect(0,0,640,300)];
        for (NSNumber *height in @[@160,@300,@359,@360,@480,@730]) {
            [page setFrameSize:NSMakeSize(640,height.doubleValue)];
            [page layout];
            assert(NSContainsRect(page.bounds,page.searchRect));
            NSView *field=[page viewWithTag:1];
            assert(field && !field.hidden && NSContainsRect(page.searchRect,field.frame));
            for (NSView *v in page.subviews) {
                if (!v.hidden) assert(NSContainsRect(page.bounds,v.frame));
            }
            NSView *add=[page viewWithTag:2], *shortcut=[page viewWithTag:10];
            assert(add && shortcut && add.hidden == (height.doubleValue<480));
            assert(shortcut.hidden == add.hidden);
            assert(!NSIsEmptyRect(shortcut.frame) && !NSIntersectsRect(add.frame,shortcut.frame));
        }
    }
    return 0;
}
