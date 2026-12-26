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
// A stand-in for the browser: closing a tab sends back a snapshot without it.
static ShellView *host;
static NSMutableArray<NSString *> *openTabs;
static NSString *chosen;
static NSMutableArray<NSString *> *closed;
static BOOL refuse;
static void browser(const char *line) {
    NSArray *parts=[@(line) componentsSeparatedByString:@"\t"];
    assert([parts[0] isEqual:@"close"] && [parts[1] isEqual:@"1"]);
    [closed addObject:parts[2]];
    if (refuse) return;
    for (NSString *t in openTabs.copy) if ([t hasPrefix:[parts[2] stringByAppendingString:@"|"]]) {
        NSUInteger i=[openTabs indexOfObject:t];
        [openTabs removeObjectAtIndex:i];
        if ([chosen isEqual:parts[2]] && openTabs.count) chosen=[openTabs[MIN(i,openTabs.count-1)] componentsSeparatedByString:@"|"][0];
    }
    if (openTabs.count) [host apply:[@[@"S",@"1",chosen] arrayByAddingObjectsFromArray:openTabs]];
}
static NSEvent *keyDown(NSString *key, unsigned short code, NSWindow *w) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
        windowNumber:w.windowNumber context:nil characters:key charactersIgnoringModifiers:key isARepeat:NO keyCode:code];
}
static void preview(NSView *v, NSString *name) {
    if (!getenv("SHELL_PREVIEW_DIR")) return;
    [v layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    assert([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[@(getenv("SHELL_PREVIEW_DIR")) stringByAppendingPathComponent:name] atomically:YES]);
}
static NSString *picked(TabSearchController *s) { return s.index<0 ? nil : s.rows[s.index].tabID; }
static void checkClose(ShellView *shell, BOOL dark) {
    NSWindow *window=shell.window;
    window.appearance=[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    host=shell; chosen=@"2"; closed=[NSMutableArray array]; refuse=NO;
    openTabs=[@[tab(@"1",@"Research",@"https://example.org/",@"Study",@"0"),
        tab(@"2",@"Design notes with a title long enough to need the whole row",@"https://example.com/",@"",@"0"),
        tab(@"3",@"Reading list",@"https://example.net/",@"",@"0"),
        tab(@"4",@"Course page",@"https://course.example.test/",@"",@"0"),
        tab(@"5",@"Course mail",@"https://mail.example.test/",@"",@"0")] mutableCopy];
    [shell apply:[@[@"S",@"1",@"2"] arrayByAddingObjectsFromArray:openTabs]];
    ShellSetCommandSink(browser);
    [shell searchTabs:shell.tabSearch]; pump();
    TabSearchController *search=shell.tabSearchController;
    NSPopover *popover=search.popover;
    NSView *body=popover.contentViewController.view;
    assert(ThemeIsDark(body.effectiveAppearance)==dark);
    SearchClose *button=search.close;

    // One button, on the highlighted row only: under the arrow keys and the pointer.
    assert(button.superview==search.rows[0] && [button.accessibilityLabel isEqual:@"Close Tab Research"]);
    CGFloat wide=NSWidth(search.rows[1].caption.frame);
    assert([search control:search.field textView:[NSTextView new] doCommandBySelector:@selector(moveDown:)]);
    assert(button.superview==search.rows[1] && NSWidth(search.rows[1].caption.frame)==wide-30);
    // Neither the title nor the active tab's check mark runs under it.
    assert(NSMaxX(search.rows[1].caption.frame)<=NSMinX(search.rows[1].check.frame));
    assert(NSMaxX(search.rows[1].check.frame)<=NSMinX(button.frame));
    // The field editor draws outside the cached view, so end editing for the picture.
    [body.window makeFirstResponder:nil];
    preview(body,dark ? @"tab-search-close-dark.png" : @"tab-search-close.png");
    [body.window makeFirstResponder:search.field];
    [search.rows[2] mouseEntered:keyDown(@"",0,window)];
    assert(button.superview==search.rows[2] && search.index==2 && NSWidth(search.rows[1].caption.frame)==wide);
    // The button takes its own clicks. The rest of the row still selects the tab.
    SearchRow *row=search.rows[2];
    NSPoint middle=[row convertPoint:NSMakePoint(NSMidX(button.frame),NSMidY(button.frame)) toView:row.superview];
    assert([row hitTest:middle]==button);
    assert([row hitTest:[row convertPoint:NSMakePoint(60,20) toView:row.superview]]==row);

    // Closing keeps the popover open and the next tab takes the place.
    [button performClick:nil];
    assert([closed isEqual:@[@"3"]] && popover.shown && search.rows.count==4);
    assert([picked(search) isEqual:@"4"] && button.superview==search.rows[2]);
    // The active tab can go too. The selection stays on its own tab.
    search.index=0; [search updateSelection];
    [search closeTabID:@"2"];
    assert(popover.shown && [picked(search) isEqual:@"1"] && [shell.selected isEqual:@"4"]);
    // Closing the last row selects the new last one.
    search.index=2; [search updateSelection];
    [button performClick:nil];
    assert([closed isEqual:(@[@"3",@"2",@"5"])] && popover.shown && [picked(search) isEqual:@"4"]);
    // A tab the browser keeps stays listed.
    refuse=YES; [button performClick:nil]; refuse=NO;
    assert(search.rows.count==2 && [picked(search) isEqual:@"4"]);

    // Keyboard: Tab to the button, Space or Return closes, the focus stays.
    [openTabs addObjectsFromArray:@[tab(@"6",@"Slides",@"https://slides.example.test/",@"",@"0"),tab(@"7",@"Course slides",@"https://course.example.test/7",@"",@"0")]];
    [shell apply:[@[@"S",@"1",@"4"] arrayByAddingObjectsFromArray:openTabs]];
    NSWindow *panel=body.window;
    assert([search control:search.field textView:[NSTextView new] doCommandBySelector:@selector(insertTab:)]);
    assert(panel.firstResponder==button);
    preview(body,dark ? @"tab-search-close-focus-dark.png" : @"tab-search-close-focus.png");
    [closed removeAllObjects];
    [button keyDown:keyDown(@" ",49,panel)];
    assert([closed isEqual:@[@"4"]] && [picked(search) isEqual:@"6"] && panel.firstResponder==button);
    [button keyDown:keyDown(@"\uF701",125,panel)];
    assert([picked(search) isEqual:@"7"] && button.superview==search.rows[2] && panel.firstResponder==button);
    [button keyDown:keyDown(@"\r",36,panel)];
    assert([closed isEqual:(@[@"4",@"7"])] && [picked(search) isEqual:@"6"] && panel.firstResponder==button && popover.shown);
    [button keyDown:keyDown(@"\t",48,panel)];
    assert(search.field.currentEditor && panel.firstResponder==search.field.currentEditor);

    // Closing the only match of a search leaves the search and an empty list.
    search.field.stringValue=@"slides"; [search controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search.field]];
    assert(search.rows.count==1);
    [button performClick:nil];
    assert(popover.shown && search.rows.count==0 && search.index==-1 && !button.superview && !search.empty.hidden);
    assert([search.field.stringValue isEqual:@"slides"]);
    // Assistive apps get the same action from the row.
    search.field.stringValue=@""; [search controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search.field]];
    NSAccessibilityCustomAction *action=search.rows[0].accessibilityCustomActions.firstObject;
    assert([action.name isEqual:@"Close Tab"]);
    // The only tab takes the window with it, so the popover goes first.
    [closed removeAllObjects];
    assert(action.handler());
    assert([closed isEqual:@[@"1"]] && !shell.tabSearchController && !search.close);
    for (int i=0;i<10 && popover.shown;i++) pump();   // It fades out.
    assert(!popover.shown);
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
    for (NSNumber *dark in @[@NO,@YES]) checkClose(shell,dark.boolValue);
    ShellSetCommandSink(NULL); [window orderOut:nil];
 }
 return 0;
}
