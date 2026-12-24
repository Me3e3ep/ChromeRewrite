// The real menu bar with synthetic AppKit key events: shortcuts, Undo,
// focus after tab changes and the ⌘Q guard. No WebKit, profile or network.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#import "../../native/MainMenu.h"
#import "../../native/QuitGuard.h"
#include <assert.h>
#include <unistd.h>

static NSMutableArray<NSString *> *commands;
static void record(const char *line) { [commands addObject:@(line)]; }

@interface FakePage : NSView
@end
@implementation FakePage
-(BOOL)acceptsFirstResponder { return YES; }
@end

@interface StubHost : NSObject <ShellMenuHost>
@property(nonatomic,strong) NSMutableArray<NSString *> *calls;
@end
@implementation StubHost
-(void)note:(SEL)sel { [self.calls addObject:NSStringFromSelector(sel)]; }
-(void)diagnostics:(id)s { [self note:_cmd]; }
-(void)toggleQuitWarning:(id)s { [self note:_cmd]; }
-(void)newTabFromMenu:(id)s { [self note:_cmd]; }
-(void)newWindow:(id)s { [self note:_cmd]; }
-(void)reopenClosedTab:(id)s { [self note:_cmd]; }
-(void)openPDF:(id)s { [self note:_cmd]; }
-(void)openLocation:(id)s { [self note:_cmd]; }
-(void)closeTabOrWindow:(id)s { [self note:_cmd]; [NSApp.keyWindow performClose:s]; }
-(void)importBookmarks:(id)s { [self note:_cmd]; }
-(void)prompt:(NSMenuItem *)s { [self note:_cmd]; }
-(void)saveSession:(id)s { [self note:_cmd]; }
-(void)restoreSession:(id)s { [self note:_cmd]; }
-(void)showHistory:(id)s { [self note:_cmd]; }
-(void)clearBrowsingData:(id)s { [self note:_cmd]; }
-(void)bookmark:(id)s { [self note:_cmd]; }
-(void)bookmarkManager:(id)s { [self note:_cmd]; }
@end

static NSEvent *keyEvent(NSWindow *w, NSEventType type, unsigned short code, NSString *chars,
                         NSEventModifierFlags flags, BOOL repeat) {
    return [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:flags
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil
        characters:chars charactersIgnoringModifiers:chars isARepeat:repeat keyCode:code];
}
static void pressKey(NSWindow *w, unsigned short code, NSString *chars, NSEventModifierFlags flags) {
    [NSApp sendEvent:keyEvent(w,NSEventTypeKeyDown,code,chars,flags,NO)];
}
// Sends one key and checks the single command it emits, or none.
static void expectKey(NSWindow *w, unsigned short code, NSString *chars, NSEventModifierFlags flags, NSString *expected) {
    [commands removeAllObjects];
    pressKey(w,code,chars,flags);
    NSString *got=commands.lastObject;
    if (expected ? ![got isEqual:expected] || commands.count!=1 : commands.count!=0)
        NSLog(@"key %@ (%lx): expected %@, got %@",chars,(unsigned long)flags,expected,commands);
    assert(expected ? [got isEqual:expected] && commands.count==1 : commands.count==0);
}
static void typeKeys(NSWindow *w, NSString *text) {
    for (NSUInteger i=0;i<text.length;i++) pressKey(w,0,[text substringWithRange:NSMakeRange(i,1)],0);
}
static TabButton *tabButton(ShellView *s, NSString *tid) {
    for (NSView *v in s.strip.subviews)
        if ([v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost && [((TabButton *)v).tid isEqual:tid]) return (TabButton *)v;
    return nil;
}
static void clickView(NSView *view) {
    NSWindow *w=view.window;
    [w.contentView layoutSubtreeIfNeeded];
    NSPoint p=[view convertPoint:NSMakePoint(NSMidX(view.bounds),NSMidY(view.bounds)) toView:nil];
    NSEvent *(^event)(NSEventType)=^NSEvent *(NSEventType type){
        return [NSEvent mouseEventWithType:type location:p modifierFlags:0
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber
            context:nil eventNumber:1 clickCount:1 pressure:1];
    };
    [NSApp postEvent:event(NSEventTypeLeftMouseUp) atStart:YES];
    [NSApp sendEvent:event(NSEventTypeLeftMouseDown)];
    NSEvent *up=[NSApp nextEventMatchingMask:NSEventMaskLeftMouseUp untilDate:nil
        inMode:NSDefaultRunLoopMode dequeue:YES];
    if (up) [NSApp sendEvent:up];
}
static NSMenuItem *menuItem(NSString *menu, NSString *title) {
    NSMenu *m=[NSApp.mainMenu itemWithTitle:menu].submenu;
    NSMenuItem *item=[m itemWithTitle:title];
    if (!item) for (NSMenuItem *sub in m.itemArray) if (sub.submenu && (item=[sub.submenu itemWithTitle:title])) break;
    assert(item);
    return item;
}
static BOOL itemEnabled(NSMenuItem *item) { [item.menu update]; return item.enabled; }

// Present a tab the way present_window does: swap the content view, then focus.
static void presentTab(ShellView *s, NSArray *snapshot, NSView *page) {
    [s apply:snapshot];
    for (NSView *old in s.content.subviews.copy) if (old!=page) [old removeFromSuperview];
    if (page.superview!=s.content) { page.frame=s.content.bounds; [s.content addSubview:page]; }
    [s restoreFocusForSelectedTab];
}

static void checkMenus(void) {
    NSArray *titles=[NSApp.mainMenu.itemArray valueForKey:@"title"];
    NSArray *expected=@[@"ChromeRewrite",@"File",@"Edit",@"View",@"History",@"Bookmarks",@"Tab",@"Window",@"Help"];
    assert([titles isEqual:expected]);
    NSMenuItem *undo=menuItem(@"Edit",@"Undo"), *redo=menuItem(@"Edit",@"Redo");
    assert(undo.action==@selector(undo:) && !undo.target && [undo.keyEquivalent isEqual:@"z"]);
    assert(redo.action==@selector(redo:) && redo.keyEquivalentModifierMask==(NSEventModifierFlagCommand|NSEventModifierFlagShift));
    for (NSString *t in @[@"Cut",@"Copy",@"Paste",@"Select All",@"Paste and Match Style",@"Delete"])
        assert(!menuItem(@"Edit",t).target);
    assert(NSApp.windowsMenu==[NSApp.mainMenu itemWithTitle:@"Window"].submenu);
    assert(NSApp.helpMenu==[NSApp.mainMenu itemWithTitle:@"Help"].submenu);
    assert(NSApp.servicesMenu);
}

static void checkUndo(ShellView *s, NSWindow *w) {
    NSTextField *field=[[NSTextField alloc] initWithFrame:NSMakeRect(40,40,200,24)];
    [s.content addSubview:field];
    assert([w makeFirstResponder:field]);
    typeKeys(w,@"abc");
    assert([field.currentEditor.string isEqual:@"abc"]);
    pressKey(w,6,@"z",NSEventModifierFlagCommand);
    assert(field.currentEditor.string.length==0);
    pressKey(w,6,@"Z",NSEventModifierFlagCommand|NSEventModifierFlagShift);
    assert([field.currentEditor.string isEqual:@"abc"]);
    // ⌘E finds the field's selection; ⌘G and ⇧⌘G repeat it.
    __block NSMutableArray *finds=[NSMutableArray array];
    s.findHandler=^(NSString *q, NSInteger d, void (^done)(NSInteger, NSInteger)) { if (q.length) [finds addObject:[NSString stringWithFormat:@"%@ %ld",q,(long)d]]; done(1,1); };
    [field.currentEditor setSelectedRange:NSMakeRange(1,2)];
    pressKey(w,14,@"e",NSEventModifierFlagCommand);
    assert([finds.lastObject isEqual:@"bc 0"] && [s.findField.stringValue isEqual:@"bc"]);
    pressKey(w,5,@"g",NSEventModifierFlagCommand);
    assert([finds.lastObject isEqual:@"bc 1"]);
    pressKey(w,5,@"G",NSEventModifierFlagCommand|NSEventModifierFlagShift);
    assert([finds.lastObject isEqual:@"bc -1"]);
    pressKey(w,53,@"\033",0);   // Esc closes Find and focuses the page.
    assert(!s.findBar && w.firstResponder==s.content.subviews.firstObject);
    assert([w makeFirstResponder:field]);
    // ⌘G with Find closed reopens it from the find pasteboard.
    pressKey(w,5,@"g",NSEventModifierFlagCommand);
    assert(s.findBar && [finds.lastObject isEqual:@"bc 0"]);
    [s closeFind];
    s.findHandler=nil;
    [field removeFromSuperview];
}

static void checkShortcuts(ShellView *s, NSWindow *w, NSWindow *plain, StubHost *host, FakePage *page) {
    const NSEventModifierFlags cmd=NSEventModifierFlagCommand, shift=NSEventModifierFlagShift,
        opt=NSEventModifierFlagOption, fn=NSEventModifierFlagFunction|NSEventModifierFlagNumericPad;
    assert([w makeFirstResponder:page]);
    [s setNavigationBack:YES forward:YES loading:NO reload:YES];
    expectKey(w,15,@"r",cmd,@"reload\t1\t1");
    expectKey(w,15,@"R",cmd|shift,@"reload-hard\t1\t1");
    expectKey(w,33,@"[",cmd,@"back\t1\t1");
    expectKey(w,30,@"]",cmd,@"forward\t1\t1");
    expectKey(w,19,@"2",cmd,@"select\t1\t2");
    expectKey(w,25,@"9",cmd,@"select\t1\t3");
    expectKey(w,18,@"1",cmd,@"select\t1\t1");
    expectKey(w,26,@"7",cmd,nil);            // There is no seventh tab.
    expectKey(w,124,@"\uF703",cmd|opt|fn,@"select\t1\t2");
    expectKey(w,123,@"\uF702",cmd|opt|fn,@"select\t1\t3");  // Wraps to the last tab.
    [s setNavigationBack:NO forward:NO loading:NO reload:YES];
    expectKey(w,33,@"[",cmd,nil);
    // ⌘. and Esc stop a load, except while a text field is editing.
    __block int stops=0;
    s.stopNavigation=^{ stops++; };
    [s setNavigationBack:NO forward:NO loading:YES reload:YES];
    expectKey(w,47,@".",cmd,nil); assert(stops==1);
    expectKey(w,53,@"\033",0,nil); assert(stops==2);
    assert([w makeFirstResponder:s.address]);
    expectKey(w,53,@"\033",0,nil); assert(stops==2);
    [s setNavigationBack:NO forward:NO loading:NO reload:YES];
    expectKey(w,53,@"\033",0,nil); assert(stops==2);
    s.stopNavigation=nil;
    assert([w makeFirstResponder:page]);
    // Keys the shell monitor owns fire once in a browser window.
    [host.calls removeAllObjects];
    expectKey(w,17,@"t",cmd,@"new\t1");
    expectKey(w,13,@"w",cmd,@"close\t1\t1");
    assert(!host.calls.count);
    // ⇧⌘⌫ matches both Delete characters.
    pressKey(w,51,@"\x7f",cmd|shift);
    pressKey(w,51,@"\b",cmd|shift);
    assert([host.calls isEqual:(@[@"clearBrowsingData:",@"clearBrowsingData:"])]);
    // Browser actions are disabled outside browser windows, where ⌘T and ⌘W
    // reach the application instead.
    [plain makeKeyAndOrderFront:nil];
    assert(plain.keyWindow);
    assert(!itemEnabled(menuItem(@"View",@"Reload This Page")) && !itemEnabled(menuItem(@"Tab",@"Select Tab 1")));
    [host.calls removeAllObjects];
    [commands removeAllObjects];
    pressKey(plain,17,@"t",cmd);
    pressKey(plain,13,@"w",cmd);
    assert([host.calls isEqual:(@[@"newTabFromMenu:",@"closeTabOrWindow:"])] && !commands.count);
    assert(!plain.visible);
    [w makeKeyAndOrderFront:nil];
    assert(w.keyWindow && itemEnabled(menuItem(@"View",@"Reload This Page")));
    assert(itemEnabled(menuItem(@"Tab",@"Select Tab 3")) && !itemEnabled(menuItem(@"Tab",@"Select Tab 4")));
}

static void checkFocus(ShellView *s, NSWindow *w) {
    NSArray *(^snap)(NSString *)=^NSArray *(NSString *sel) {
        return @[@"S",@"1",sel,@"1|41|687474703a2f2f61||||0",@"2|42|687474703a2f2f62||||0",@"3|43|61626f75743a626c616e6b||||0"];
    };
    FakePage *one=[FakePage new], *two=[FakePage new], *blank=[FakePage new];
    presentTab(s,snap(@"1"),one);
    assert(w.firstResponder==one);
    // A tab click gives focus to the page once it is presented.
    [commands removeAllObjects];
    clickView(tabButton(s,@"2"));
    assert([commands.lastObject isEqual:@"select\t1\t2"] && !s.stripFocus);
    presentTab(s,snap(@"2"),two);
    assert(w.firstResponder==two);
    // Leaving a tab while editing the address returns there to the address.
    pressKey(w,37,@"l",NSEventModifierFlagCommand);
    assert(s.address.currentEditor);
    typeKeys(w,@"draft");
    clickView(tabButton(s,@"1"));
    presentTab(s,snap(@"1"),one);
    assert(w.firstResponder==one);
    clickView(tabButton(s,@"2"));
    presentTab(s,snap(@"2"),two);
    assert(s.address.currentEditor && [s.address.currentEditor.string isEqual:@"draft"]);
    // A blank tab focuses the address field.
    pressKey(w,48,@"\t",NSEventModifierFlagControl);
    presentTab(s,snap(@"3"),blank);
    assert(s.address.currentEditor);
    // Return in the address field moves focus into the page.
    presentTab(s,snap(@"1"),one);
    pressKey(w,37,@"l",NSEventModifierFlagCommand);
    [commands removeAllObjects];
    pressKey(w,36,@"\r",0);
    assert([commands.firstObject hasPrefix:@"nav\t1\t1\t"] && w.firstResponder==one);
    // Clicking the selected tab after strip focus moves focus to its page.
    assert([w makeFirstResponder:s]);
    [commands removeAllObjects];
    clickView(tabButton(s,@"1"));
    assert([commands isEqual:@[@"select\t1\t1"]] && w.firstResponder==one);
}

static void checkQuitGuard(NSWindow *w) {
    QuitGuard *g=[QuitGuard new];
    assert([g pressAt:10]==QuitGuardWait && ![g heldLongEnoughAt:10.5] && [g heldLongEnoughAt:11]);
    [g releaseAt:10.3];
    assert([g pressAt:12]==QuitGuardQuit);          // Second press in time.
    assert([g pressAt:20]==QuitGuardWait);
    [g releaseAt:20.2];
    assert([g pressAt:23]==QuitGuardWait);          // Too late: start over.
    assert(QuitGuardIsQuitKey(keyEvent(w,NSEventTypeKeyDown,12,@"q",NSEventModifierFlagCommand,NO)));
    assert(!QuitGuardIsQuitKey(keyEvent(w,NSEventTypeKeyDown,12,@"q",NSEventModifierFlagCommand|NSEventModifierFlagShift,NO)));
    // A tap shows the reminder and waits; a second tap quits.
    QuitGuard *live=[QuitGuard new];
    live.holdDuration=0.3;
    NSEvent *down=keyEvent(w,NSEventTypeKeyDown,12,@"q",NSEventModifierFlagCommand,NO);
    [NSApp postEvent:keyEvent(w,NSEventTypeKeyUp,12,@"q",NSEventModifierFlagCommand,NO) atStart:NO];
    assert(!QuitGuardTrack(live,down) && QuitGuardReminderVisible());
    assert(QuitGuardTrack(live,keyEvent(w,NSEventTypeKeyDown,12,@"q",NSEventModifierFlagCommand,NO)));
    assert(!QuitGuardReminderVisible());
    // Holding through the delay, with key repeats, quits.
    NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;
    [NSApp postEvent:keyEvent(w,NSEventTypeKeyDown,12,@"q",NSEventModifierFlagCommand,YES) atStart:NO];
    assert(QuitGuardTrack(live,keyEvent(w,NSEventTypeKeyDown,12,@"q",NSEventModifierFlagCommand,NO)));
    assert(NSProcessInfo.processInfo.systemUptime-start>=0.29);
}

int main(void) {
 @autoreleasepool {
    alarm(30);
    commands=[NSMutableArray array];
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    ShellSetCommandSink(record);
    StubHost *host=[StubHost new];
    host.calls=[NSMutableArray array];
    ShellInstallMainMenu(host,NULL,NULL);
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,900,550)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    NSWindow *plain=[[NSWindow alloc] initWithContentRect:NSMakeRect(40,40,300,200)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    plain.releasedWhenClosed=NO; w.releasedWhenClosed=NO;
    ShellView *s=[[ShellView alloc] initWithFrame:w.contentView.bounds];
    w.contentView=s;
    [w makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
        if (!w.keyWindow) return;
        [timer invalidate];
        [s apply:@[@"S",@"1",@"1",@"1|41|687474703a2f2f61||||0",@"2|42|||||0",@"3|43|||||0"]];
        [s layoutSubtreeIfNeeded];
        FakePage *page=[FakePage new];
        page.frame=s.content.bounds;
        [s.content addSubview:page];
        checkMenus();
        checkUndo(s,w);
        checkShortcuts(s,w,plain,host,page);
        checkFocus(s,w);
        checkQuitGuard(w);
        puts("Menu bar, shortcuts, Undo, focus and quit guard checks passed");
        exit(0);
    }];
    [NSApp run];
 }
}
