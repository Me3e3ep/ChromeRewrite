// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/tab_search.m -o /tmp/tab-search-test
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
static NSString *command;
static void record(const char *line) { command=@(line); }
static NSString *tab(NSString *id_,NSString *title,NSString *url,NSString *group,NSString *collapsed) {
    return [NSString stringWithFormat:@"%@|%@|%@|%@||%@|%@",id_,encode(title),encode(url),encode(group),group.length ? @"g" : @"",collapsed];
}
static void pump(void) {
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:0.15];
    while ([until timeIntervalSinceNow]>0) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
}
int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(100,100,1000,680)
      styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds];
    window.contentView=shell;
    NSArray *tabs=@[tab(@"1",@"Research",@"https://example.org/private?token=secret",@"Study",@"1"),
      tab(@"2",@"Design notes",@"https://example.com/",@"",@"0"),
      tab(@"3",@"Report",@"file:///Users/private/file.pdf",@"",@"0")];
    [shell apply:[@[@"S",@"1",@"2"] arrayByAddingObjectsFromArray:tabs]];
    [window makeKeyAndOrderFront:nil]; [shell layoutSubtreeIfNeeded]; pump();
    ShellSetCommandSink(record);
    [shell searchTabs:shell.tabSearch]; pump();
    TabSearchController *search=shell.tabSearchController;
    assert(search.popover.shown && search.rows.count==3);
    assert([search.rows[0].hostLabel.stringValue containsString:@"Study"]);
    assert(![search.rows[0].hostLabel.stringValue containsString:@"private"]);
    assert([search.rows[2].caption.stringValue isEqual:@"file.pdf"]);
    assert(search.rows[1].check);
    if (getenv("SHELL_PREVIEW_DIR")) {
        // Cache both native hierarchies. The field editor lives in a separate
        // window, so end editing for the bitmap and restore it afterwards.
        [search.popover.contentViewController.view.window makeFirstResponder:nil];
        NSView *v=search.popover.contentViewController.view;
        [v layoutSubtreeIfNeeded];
        NSBitmapImageRep *bitmap=[v bitmapImageRepForCachingDisplayInRect:v.bounds];
        [v cacheDisplayInRect:v.bounds toBitmapImageRep:bitmap];
        [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
           writeToFile:[@(getenv("SHELL_PREVIEW_DIR")) stringByAppendingPathComponent:@"tab-search-popover.png"] atomically:YES];
        [shell layoutSubtreeIfNeeded];
        NSBitmapImageRep *base=[shell bitmapImageRepForCachingDisplayInRect:shell.bounds];
        [shell cacheDisplayInRect:shell.bounds toBitmapImageRep:base];
        NSImage *baseImage=[[NSImage alloc] initWithSize:shell.bounds.size];
        [baseImage addRepresentation:base];
        NSImage *panelImage=[[NSImage alloc] initWithSize:v.bounds.size];
        [panelImage addRepresentation:bitmap];
        NSBitmapImageRep *combined=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:2000 pixelsHigh:1360 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
            isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        combined.size=shell.bounds.size;
        NSGraphicsContext *context=[NSGraphicsContext graphicsContextWithBitmapImageRep:combined];
        [NSGraphicsContext saveGraphicsState]; NSGraphicsContext.currentContext=context;
        [baseImage drawInRect:shell.bounds];
        // Place the separately cached popover under its toolbar anchor.
        NSRect dest=NSMakeRect(NSMinX(shell.tabSearch.frame),NSMinY(shell.tabSearch.frame)-NSHeight(v.bounds),
                               NSWidth(v.bounds),NSHeight(v.bounds));
        [panelImage drawInRect:dest];
        [context flushGraphics]; [NSGraphicsContext restoreGraphicsState];
        [[combined representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
           writeToFile:[@(getenv("SHELL_PREVIEW_DIR")) stringByAppendingPathComponent:@"tab-search-browser.png"] atomically:YES];
        [v.window makeFirstResponder:search.field];
    }
    search.field.stringValue=@"example.org"; [search controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search.field]];
    assert(search.rows.count==1 && [search.rows[0].tabID isEqual:@"1"]);
    search.field.stringValue=@"missing"; [search controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search.field]];
    assert(search.rows.count==0 && !search.empty.hidden);
    search.field.stringValue=@""; [search controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search.field]];
    assert([search control:search.field textView:(NSTextView *)[NSTextView new] doCommandBySelector:@selector(moveDown:)]);
    assert(search.index==1);
    SearchRow *stale=search.rows[0];
    [shell apply:[@[@"S",@"1",@"2"] arrayByAddingObjectsFromArray:[tabs subarrayWithRange:NSMakeRange(1,2)]]];
    assert(search.rows.count==2);
    [search pick:stale]; assert(!command && search.popover.shown);
    assert([search control:search.field textView:(NSTextView *)[NSTextView new] doCommandBySelector:@selector(insertNewline:)]);
    pump();
    assert([command hasPrefix:@"select\t1\t"] && !search.popover.shown);
    NSEvent *shortcut=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagCommand|NSEventModifierFlagShift timestamp:0
        windowNumber:window.windowNumber context:nil characters:@"A" charactersIgnoringModifiers:@"a"
        isARepeat:NO keyCode:0];
    assert([shell key:shortcut]); pump();
    search=shell.tabSearchController;
    assert(search && search.popover.shown && search.field.currentEditor);
    search.field.stringValue=@"private query";
    NSPopover *oldPopover=search.popover;
    [oldPopover close]; pump();
    // Some AppKit configurations defer the close notification until the next turn.
    [search popoverDidClose:[NSNotification notificationWithName:NSPopoverDidCloseNotification object:oldPopover]];
    assert(!shell.tabSearchController && !search.field && !search.rows);
    assert([shell key:shortcut]); pump();
    TabSearchController *reopened=shell.tabSearchController;
    assert(reopened && reopened!=search && !reopened.field.stringValue.length);
    [search popoverDidClose:[NSNotification notificationWithName:NSPopoverDidCloseNotification object:oldPopover]];
    assert(shell.tabSearchController==reopened);
    assert([reopened control:reopened.field textView:(NSTextView *)[NSTextView new] doCommandBySelector:@selector(cancelOperation:)]);
    pump(); assert(!shell.tabSearchController);
    ShellSetCommandSink(NULL); [window orderOut:nil];
 }
 return 0;
}
