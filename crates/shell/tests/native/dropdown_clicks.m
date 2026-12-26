// cargo test -p shell --test native native_dropdown_clicks
// Optional: set SHELL_PREVIEW_DIR to an existing output directory before running.
// Shell commands are intercepted. No web engine, files, or user profile are opened.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <unistd.h>
#include <assert.h>
static NSString *result;
@interface QAHome : NewTabView
@end
@implementation QAHome
-(NSModalResponse)runShortcutAlert:(NSAlert *)alert {result=alert.messageText; return NSAlertSecondButtonReturn;}
@end
static void sink(const char *cmd) { result=@(cmd); }
static void download(ShellView *s,NSView *a){result=@"downloads";}
static void hover(DropdownRow *row) {
    NSPoint point=[row convertPoint:NSMakePoint(40,NSMidY(row.bounds)) toView:nil];
    NSEvent *move=[NSEvent mouseEventWithType:NSEventTypeMouseMoved location:point
        modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:row.window.windowNumber context:nil eventNumber:1 clickCount:0 pressure:0];
    [row.dropdown mouseMoved:move];
}
static void draw(NSView *v,NSString *name) {
    NSString *directory=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
    if(!directory.length) return;
    [v layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[directory stringByAppendingPathComponent:name] atomically:YES];
}
static void press(NSView *v,NSRect r,NSString *prefix) {
    assert(v && !v.hiddenOrHasHiddenAncestor);
    NSWindow *window=v.window;
    [window.contentView layoutSubtreeIfNeeded];
    NSPoint pt=[v convertPoint:NSMakePoint(NSMidX(r), NSMidY(r)) toView:nil];
    NSView *hit=[window.contentView hitTest:[window.contentView.superview convertPoint:pt fromView:nil]];
    NSLog(@"Click %@ %@ at %@",v.className,prefix,NSStringFromPoint(pt));
    assert(hit==v || [hit isDescendantOf:v]);
    result=nil;
    NSEvent *(^mouse)(NSEventType)=^NSEvent *(NSEventType type) {
        return [NSEvent mouseEventWithType:type location:pt modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
    };
    // Feed the tracking loop locally without moving the physical pointer.
    [NSApp postEvent:mouse(NSEventTypeLeftMouseUp) atStart:YES];
    @autoreleasepool { [hit mouseDown:mouse(NSEventTypeLeftMouseDown)]; }
    if(prefix && ![result hasPrefix:prefix]) NSLog(@"unexpected %@", result);
    assert(!prefix || [result hasPrefix:prefix]);
}
static void click(NSView *v,NSString *prefix){press(v,v.bounds,prefix);}
static void check(ShellView *s,NSView *page) {
    [s setNavigationBack:YES forward:YES loading:NO reload:YES];
    click([s viewWithTag:21],@"back");
    click([s viewWithTag:22],@"forward");
    click([s viewWithTag:23],@"reload");
    s.stopNavigation=^{result=@"stop";};
    [s setNavigationBack:YES forward:YES loading:YES reload:YES];
    click([s viewWithTag:23],@"stop");
    [s setNavigationBack:YES forward:YES loading:NO reload:YES];
    // The star shows only for a page that can be bookmarked.
    BOOL blank=!s.committedAddress.length;
    assert([s viewWithTag:31].hidden==blank);
    if(!blank) click([s viewWithTag:31],@"bookmark");
    click([s viewWithTag:33],@"downloads");
    click(s.siteButton,@"info");
    click(((QAHome *)page).shortcutDocument.subviews.lastObject,@"Add shortcut");
    NSTextField *field=(NSTextField *)[page viewWithTag:1];
    field.stringValue=@"Example";
    [(id<NSControlTextEditingDelegate>)page controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
    click([page viewWithTag:5],nil);
    assert(!field.stringValue.length);
    click(s.plus,@"new");
    click(s.tabSearch,nil);
    assert(s.tabSearchController.popover.shown);
    [s.tabSearchController dismiss];
    for(NSView *item in s.strip.subviews) {
        [item scrollRectToVisible:item.bounds];
        if([item isKindOfClass:TabButton.class]) {
            click(item,@"select");
            if(!NSIsEmptyRect(((TabButton *)item).closeRect)) press(item,((TabButton *)item).closeRect,@"close");
        } else click(item,@"collapse");
    }
    for(NSNumber *tag in @[@3,@4,@7,@100,@101,@102,@103]) {
        NSView *v=[page viewWithTag:tag.integerValue];
        if(!v.hiddenOrHasHiddenAncestor) click(v,@"nav");
    }
}
int main(void) {
 @autoreleasepool {
    // Bound any unexpected modal or mouse tracking loop.
    alarm(45);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    ShellSetCommandSink(sink);
    ShellSetDownloadsHandler(download);
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    ShellView *s=[[ShellView alloc]initWithFrame:w.contentView.bounds];
    s.showSiteInfo=^(ShellView *sender){result=@"info";};
    w.contentView=s;
    [w center]; [w makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [s apply:@[@"S",@"1",@"1",@"1|41||41|626c7565|10|0",@"2|42||41|626c7565|10|0",@"3|43|||||0"]];
    s.bookmarkNodes=@[@{@"title":@"Home",@"children":@[@{@"title":@"Example",@"url":@"https://example.org/"}]},@{@"title":@"School",@"children":@[@{@"title":@"Example",@"url":@"https://example.org/"}]},@{@"title":@"Work",@"children":@[@{@"title":@"Example",@"url":@"https://example.org/"}]}];
    NSView *page=[[QAHome alloc] initWithFrame:s.content.bounds shortcutDefaults:[[NSUserDefaults alloc]initWithSuiteName:NSUUID.UUID.UUIDString]];
    page.frame=s.content.bounds;
    page.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    [s.content addSubview:page];
    [s layoutSubtreeIfNeeded];
    check(s,page);
    [NSNotificationCenter.defaultCenter addObserverForName:NSMenuDidBeginTrackingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        NSMenu *menu=note.object;
        result=@"menu";
        [NSRunLoop.currentRunLoop performInModes:@[NSEventTrackingRunLoopMode,NSDefaultRunLoopMode] block:^{[menu cancelTracking];}];
    }];
    click([s viewWithTag:32],@"menu");
    click([page viewWithTag:6],@"menu");
    click([s viewWithTag:10],@"menu");
    for (NSView *v in s.subviews) if([v isKindOfClass:BookmarkButton.class]) click(v,@"menu");
    for(NSNumber *width in @[@1100,@440]){
        [w setContentSize:NSMakeSize(width.doubleValue,760)];
        [s layout]; [s layoutSubtreeIfNeeded];
        if(width.intValue==440) check(s,page);
        NSMutableArray *data=[@[@"S",@"1",@"1",@"1|4e657720546162|||||0"] mutableCopy];
        int idx=2;
        for(NSString *name in @[@"Art",@"Lab",@"Assignments",@"Bio",@"Notes",@"Books"]){
            NSString *color=@[@"orange",@"gray",@"red",@"green",@"green",@"orange"][idx-2];
            [data addObject:[NSString stringWithFormat:@"%d|%@||%@|%@|%d|1",idx,encode(@"Example"),encode(name),encode(color),idx+10]];
            idx++;
        }
        [s apply:data]; [s layoutSubtreeIfNeeded];
        click([s viewWithTag:35],nil);
        assert(s.dropdown.rows.count==7);
        hover(s.dropdown.rows.lastObject);
        assert(s.dropdown.highlight==s.dropdown.rows.lastObject);
        draw(s,[NSString stringWithFormat:@"groups%@.png",width]);
        for(int j=1;j<7;j++){
            click(s.dropdown.rows[j],nil);
            assert(s.dropdown.rows.count==2);
            click(s.dropdown.rows.firstObject,nil);
            click(s.dropdown.rows[j],nil);
            click(s.dropdown.rows.lastObject,[NSString stringWithFormat:@"select\t1\t%d",j+1]);
            assert(!s.dropdown.superview);
            click([s viewWithTag:35],nil);
        }
        click(s.dropdown.rows.firstObject,@"groupnew");
        // New Tab, New Window, History ▸, Downloads, Bookmarks ▸, Clear Browsing
        // Data…, Zoom, Print…, Find and Edit ▸, Save and Share ▸, More Tools ▸.
        NSArray *commands=@[@"new",@"window",@"",@"downloads"];
        for(int j=0;j<4;j++){
            if(j==2) continue;
            click([s viewWithTag:30],nil);
            assert(s.dropdown.rows.count==11);
            if(!j) draw(s,[NSString stringWithFormat:@"menu%@.png",width]);
            click(s.dropdown.rows[j],commands[j]);
            assert(!s.dropdown.superview);
        }
        // History ▸ Reopen Closed Tab.
        click([s viewWithTag:30],nil);
        click(s.dropdown.rows[2],nil);
        assert(s.dropdown.rows.count==3);
        click(s.dropdown.rows[2],@"reopen");
        // Without an application delegate, page commands are disabled and a
        // click leaves the menu open.
        click([s viewWithTag:30],nil);
        assert(!s.dropdown.rows[7].enabled && !s.dropdown.rows[5].enabled);
        hover(s.dropdown.rows[7]);
        assert(!s.dropdown.highlight);
        s.dropdown.highlight=s.dropdown.rows[4];
        NSEvent *down=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil
            characters:@"\uF701" charactersIgnoringModifiers:@"\uF701" isARepeat:NO keyCode:125];
        assert([s.dropdown handleKey:down]);
        assert(s.dropdown.highlight==s.dropdown.rows[8]); // skip disabled, zoom and Print
        click(s.dropdown.rows[7],nil);
        assert(s.dropdown.superview);
        // More Tools ▸ Search Tabs….
        click(s.dropdown.rows[10],nil);
        assert([s.dropdown.rows[1].title isEqual:@"Search Tabs…"]);
        click(s.dropdown.rows[1],nil);
        assert(s.tabSearchController.popover.shown);[s.tabSearchController dismiss];
        [s apply:@[@"S",@"1",@"1",@"1|41||41|626c7565|10|0",@"2|42||41|626c7565|10|0",@"3|43|||||0"]];
    }
    [w setContentSize:NSMakeSize(440,340)];
    [s layout];
    NSMutableArray *overflow=[@[@"S",@"1",@"1",@"1|41|||||0"] mutableCopy];
    for(int i=2;i<=32;i++) [overflow addObject:[NSString stringWithFormat:@"%d|41||%@|626c7565|%d|1",i,encode(@"An unusually long group title that should gracefully truncate"),i+10]];
    [s apply:overflow]; [s layoutSubtreeIfNeeded];
    click([s viewWithTag:35],nil);
    assert(NSContainsRect(s.bounds,s.dropdown.frame));
    DropdownRow *last=s.dropdown.rows.lastObject;
    assert(last.toolTip.length);
    // Scroll one row without moving the pointer. The old highlight must
    // change immediately, then yield to the keyboard until the mouse moves.
    hover(s.dropdown.rows[1]);
    assert(s.dropdown.highlight==s.dropdown.rows[1]);
    [s.dropdown.documentView scrollPoint:NSMakePoint(0,28)];
    assert(s.dropdown.highlight==s.dropdown.rows[2]);
    NSEvent *up=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil
        characters:@"\uF700" charactersIgnoringModifiers:@"\uF700" isARepeat:NO keyCode:126];
    assert([s.dropdown handleKey:up]);
    hover(s.dropdown.rows[2]); // Same coordinates as before the key.
    assert(s.dropdown.highlight==s.dropdown.rows[1]);
    hover(s.dropdown.rows[3]);
    assert(s.dropdown.highlight==s.dropdown.rows[3]);
    [last scrollRectToVisible:last.bounds];
    click(last,nil);
    click(s.dropdown.rows.lastObject,@"select\t1\t32");
    NSLog(@"PASS");
 }
}
