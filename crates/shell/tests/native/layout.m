// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/layout.m -o /tmp/shell-layout
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>

// Render the full hierarchy together. Clipping each child separately masks
// a page painting over its siblings during a full-window redraw.
static void checkToolbar(void) {
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760)
       styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
       backing:NSBackingStoreBuffered defer:NO];
    ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds];
    window.contentView=shell;
    [shell apply:@[@"S",@"1",@"1",@"1|4e657720546162|61626f75743a626c616e6b||"]];
    [shell layoutSubtreeIfNeeded];
    NSView *page=ShellCreateNewTabView();
    page.frame=shell.content.bounds;
    page.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    [shell.content addSubview:page];
    [window makeFirstResponder:shell.address];
    [shell layoutSubtreeIfNeeded];
    NSBitmapImageRep *image=[shell bitmapImageRepForCachingDisplayInRect:shell.bounds];
    [shell cacheDisplayInRect:shell.bounds toBitmapImageRep:image];
    CGFloat scale=image.pixelsWide/NSWidth(shell.bounds);
    // Sample empty strip space, the address pill and the page below it.
    CGFloat strip=[[image colorAtX:400*scale y:20*scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent;
    CGFloat bar=[[image colorAtX:400*scale y:60*scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent;
    CGFloat background=[[image colorAtX:400*scale y:130*scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent;
    assert(strip < bar && bar < background);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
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
        checkToolbar();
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
