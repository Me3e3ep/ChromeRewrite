// cargo test -p shell --test native native_main_menu
// Walks the real menu bar and the ⋮ menu: titles, shortcuts, targets and
// validation. Checks the bookmarks bar preference, window titles, window
// cascading and that AppKit's automatic window tabbing is off.
// Optional: set SHELL_PREVIEW_DIR to save sanitized previews (synthetic data).
// Needs no key window, so it also runs while the screen is locked. Preferences
// go to a throwaway suite that is deleted at exit; no profile is touched.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#import "../../native/MainMenu.h"
#include <assert.h>
#include <unistd.h>

static NSMutableArray<NSString *> *commands;
static void record(const char *line) { [commands addObject:@(line)]; }
static void downloads(ShellView *s, NSView *anchor) { [commands addObject:@"downloads"]; }

@interface FakeHost : NSObject <NSApplicationDelegate,NSMenuItemValidation,ShellMenuHost,ShellPageCommands>
@property(nonatomic,strong) NSMutableArray<NSString *> *calls;
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic) BOOL pageCommands, inspecting;
@end
@implementation FakeHost
-(void)note:(SEL)sel { [self.calls addObject:NSStringFromSelector(sel)]; }
-(void)diagnostics:(id)s { [self note:_cmd]; }
-(void)toggleQuitWarning:(id)s { [self note:_cmd]; }
-(void)newTabFromMenu:(id)s { [self note:_cmd]; }
-(void)newWindow:(id)s { [self note:_cmd]; }
-(void)reopenClosedTab:(id)s { [self note:_cmd]; }
-(void)openPDF:(id)s { [self note:_cmd]; }
-(void)openLocation:(id)s { [self note:_cmd]; }
-(void)closeTabOrWindow:(id)s { [self note:_cmd]; }
-(void)importBookmarks:(id)s { [self note:_cmd]; }
-(void)prompt:(NSMenuItem *)s { [self note:_cmd]; }
-(void)saveSession:(id)s { [self note:_cmd]; }
-(void)restoreSession:(id)s { [self note:_cmd]; }
-(void)showHistory:(id)s { [self note:_cmd]; }
-(void)clearBrowsingData:(id)s { [self note:_cmd]; }
-(void)bookmark:(id)s { [self note:_cmd]; }
-(void)bookmarkManager:(id)s { [self note:_cmd]; }
-(void)printPage:(id)s { [self note:_cmd]; }
-(void)savePageAs:(id)s { [self note:_cmd]; }
-(void)viewSource:(id)s { [self note:_cmd]; }
-(void)developerTools:(id)s { [self note:_cmd]; }
-(void)zoomIn:(id)s { [self note:_cmd]; self.shell.zoomPercent=self.shell.zoomPercent==100 ? 110 : 125; }
-(void)zoomOut:(id)s { [self note:_cmd]; self.shell.zoomPercent=90; }
-(void)zoomReset:(id)s { [self note:_cmd]; self.shell.zoomPercent=100; }
-(BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL a=item.action;
    if (a==@selector(developerTools:)) item.state=self.inspecting ? NSControlStateValueOn : NSControlStateValueOff;
    if (a==@selector(printPage:) || a==@selector(savePageAs:) || a==@selector(viewSource:) ||
        a==@selector(developerTools:) || a==@selector(zoomIn:) || a==@selector(zoomOut:) || a==@selector(zoomReset:))
        return self.pageCommands;
    return YES;
}
@end

static NSMenu *topMenu(NSString *title) {
    NSMenu *menu=[NSApp.mainMenu itemWithTitle:title].submenu;
    assert(menu);
    return menu;
}
// Checks one visible item: title, key, modifiers, action and whether it targets the host.
static NSMenuItem *expectItem(NSMenu *menu, NSString *title, NSString *key, NSEventModifierFlags mask,
                              SEL action, id target) {
    NSMenuItem *item=nil;
    for (NSMenuItem *candidate in menu.itemArray) if (!candidate.hidden && [candidate.title isEqual:title]) item=candidate;
    if (!item) NSLog(@"Missing %@ in %@",title,menu.title);
    assert(item);
    if (![item.keyEquivalent isEqual:key ?: @""] || (key.length && item.keyEquivalentModifierMask!=mask) ||
        item.action!=action || item.target!=target)
        NSLog(@"%@: key %@ mask %lx action %@ target %@",title,item.keyEquivalent,
              (unsigned long)item.keyEquivalentModifierMask,NSStringFromSelector(item.action),item.target);
    assert([item.keyEquivalent isEqual:key ?: @""]);
    if (key.length) assert(item.keyEquivalentModifierMask==mask);
    assert(item.action==action && item.target==target);
    return item;
}
static NSArray<NSString *> *titles(NSMenu *menu) {
    NSMutableArray *list=[NSMutableArray array];
    for (NSMenuItem *item in menu.itemArray) if (!item.hidden) [list addObject:item.separatorItem ? @"-" : item.title];
    return list;
}
static void spin(NSTimeInterval seconds) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
static NSString *keyLabel(NSMenuItem *item) {
    if (!item.keyEquivalent.length) return @"";
    NSMutableString *label=[NSMutableString string];
    NSEventModifierFlags m=item.keyEquivalentModifierMask;
    if (m & NSEventModifierFlagControl) [label appendString:@"⌃"];
    if (m & NSEventModifierFlagOption) [label appendString:@"⌥"];
    if (m & NSEventModifierFlagShift) [label appendString:@"⇧"];
    if (m & NSEventModifierFlagCommand) [label appendString:@"⌘"];
    unichar c=[item.keyEquivalent characterAtIndex:0];
    NSString *key=c==NSBackspaceCharacter ? @"⌫" : c==NSRightArrowFunctionKey ? @"→" : c==NSLeftArrowFunctionKey ? @"←" : item.keyEquivalent.uppercaseString;
    [label appendString:key];
    return label;
}
static void dumpMenu(NSMenu *menu, NSMutableString *out, NSString *indent) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.hidden) continue;
        if (item.separatorItem) { [out appendFormat:@"%@——\n",indent]; continue; }
        [out appendFormat:@"%@%@%@%@\n",indent,item.title,keyLabel(item).length ? @"\t" : @"",keyLabel(item)];
        if (item.submenu && menu!=NSApp.mainMenu) dumpMenu(item.submenu,out,[indent stringByAppendingString:@"    "]);
    }
}
static void preview(NSView *view, NSString *name) {
    NSString *directory=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
    if (!directory.length) return;
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[directory stringByAppendingPathComponent:name] atomically:YES];
}

static void checkMenuBar(FakeHost *host) {
    const NSEventModifierFlags cmd=NSEventModifierFlagCommand, shift=NSEventModifierFlagShift,
        opt=NSEventModifierFlagOption;
    assert(!NSWindow.allowsAutomaticWindowTabbing);
    NSArray *bar=[NSApp.mainMenu.itemArray valueForKey:@"title"];
    assert([bar isEqual:(@[@"ChromeRewrite",@"File",@"Edit",@"View",@"History",@"Bookmarks",@"Tab",@"Window",@"Help"])]);

    NSMenu *app=topMenu(@"ChromeRewrite");
    assert([titles(app) isEqual:(@[@"About ChromeRewrite",@"-",@"Services",@"-",@"Hide ChromeRewrite",@"Hide Others",
        @"Show All",@"-",@"Warn Before Quitting (⌘Q)",@"-",@"Quit ChromeRewrite"])]);
    expectItem(app,@"About ChromeRewrite",nil,0,@selector(orderFrontStandardAboutPanel:),nil);
    expectItem(app,@"Hide ChromeRewrite",@"h",cmd,@selector(hide:),nil);
    expectItem(app,@"Hide Others",@"h",cmd|opt,@selector(hideOtherApplications:),nil);
    expectItem(app,@"Show All",nil,0,@selector(unhideAllApplications:),nil);
    expectItem(app,@"Quit ChromeRewrite",@"q",cmd,@selector(terminate:),nil);
    assert(NSApp.servicesMenu==[app itemWithTitle:@"Services"].submenu);

    NSMenu *file=topMenu(@"File");
    assert([titles(file) isEqual:(@[@"New Tab",@"New Window",@"Reopen Closed Tab",@"Open File…",@"Open Location…",@"-",
        @"Close Window",@"Close Tab",@"Save Page As…",@"-",@"Print…",@"-",@"Import Bookmarks…",@"Save Tab Session…",
        @"Restore Saved Tabs",@"-",@"ChatGPT Drafts"])]);
    expectItem(file,@"Open File…",@"o",cmd,@selector(openPDF:),host);
    expectItem(file,@"Save Page As…",@"s",cmd,@selector(savePageAs:),nil);
    expectItem(file,@"Print…",@"p",cmd,@selector(printPage:),nil);
    NSMenu *drafts=[file itemWithTitle:@"ChatGPT Drafts"].submenu;
    assert(drafts.numberOfItems==5);
    for (NSInteger i=0;i<5;i++) {
        NSMenuItem *item=[drafts itemAtIndex:i];
        assert(item.tag==i && item.action==@selector(prompt:) && item.target==host && [item.title containsString:@"ChatGPT"]);
    }

    NSMenu *view=topMenu(@"View");
    assert([titles(view) isEqual:(@[@"Always Show Bookmarks Bar",@"-",@"Stop",@"Reload This Page",@"Reload Ignoring Cache",
        @"-",@"Enter Full Screen",@"Actual Size",@"Zoom In",@"Zoom Out",@"-",@"Developer",@"-",@"Appearance"])]);
    assert([titles([view itemWithTitle:@"Appearance"].submenu) isEqual:(@[@"System",@"Light",@"Dark"])]);
    expectItem(view,@"Always Show Bookmarks Bar",@"B",cmd|shift,@selector(toggleBookmarksBar:),nil);
    expectItem(view,@"Actual Size",@"0",cmd,@selector(zoomReset:),nil);
    expectItem(view,@"Zoom In",@"+",cmd,@selector(zoomIn:),nil);
    expectItem(view,@"Zoom Out",@"-",cmd,@selector(zoomOut:),nil);
    NSMenuItem *equals=nil;
    for (NSMenuItem *item in view.itemArray) if (item.hidden && [item.keyEquivalent isEqual:@"="]) equals=item;
    assert(equals && equals.action==@selector(zoomIn:) && equals.allowsKeyEquivalentWhenHidden &&
           equals.keyEquivalentModifierMask==cmd);
    NSMenu *developer=[view itemWithTitle:@"Developer"].submenu;
    assert([titles(developer) isEqual:(@[@"View Source",@"Developer Tools"])]);
    expectItem(developer,@"View Source",@"u",cmd|opt,@selector(viewSource:),nil);
    expectItem(developer,@"Developer Tools",@"i",cmd|opt,@selector(developerTools:),nil);

    NSMenu *window=topMenu(@"Window");
    assert([titles(window) isEqual:(@[@"Minimize",@"Zoom",@"-",@"Downloads",@"Tab Diagnostics",@"-",@"Bring All to Front"])]);
    expectItem(window,@"Downloads",@"J",cmd|shift,@selector(showDownloads:),nil);
    expectItem(window,@"Tab Diagnostics",nil,0,@selector(diagnostics:),host);
    assert(NSApp.windowsMenu==window && NSApp.helpMenu==topMenu(@"Help"));

    NSString *directory=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
    if (directory.length) {
        NSMutableString *out=[NSMutableString string];
        for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
            [out appendFormat:@"%@\n",top.title];
            dumpMenu(top.submenu,out,@"    ");
            [out appendString:@"\n"];
        }
        [out writeToFile:[directory stringByAppendingPathComponent:@"menu-bar.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

static void checkValidation(ShellView *s, FakeHost *host) {
    NSMenu *view=topMenu(@"View");
    NSMenuItem *bar=[view itemWithTitle:@"Always Show Bookmarks Bar"];
    assert([(id<NSMenuItemValidation>)s validateMenuItem:bar] && bar.state==NSControlStateValueOn);
    // Page commands reach the delegate at the end of the responder chain.
    host.pageCommands=NO;
    NSMenuItem *print=[topMenu(@"File") itemWithTitle:@"Print…"];
    id target=[NSApp targetForAction:print.action to:nil from:print];
    assert(target==host && ![host validateMenuItem:print]);
    host.pageCommands=YES;
    assert([host validateMenuItem:print]);
    [host.calls removeAllObjects];
    for (NSString *t in @[@"Zoom In",@"Zoom Out",@"Actual Size"])
        [NSApp sendAction:[view itemWithTitle:t].action to:nil from:nil];
    assert([host.calls isEqual:(@[@"zoomIn:",@"zoomOut:",@"zoomReset:"])]);
    // ⇧⌘J reaches the Downloads list of the browser window.
    [commands removeAllObjects];
    [NSApp sendAction:@selector(showDownloads:) to:s from:nil];
    assert([commands isEqual:@[@"downloads"]]);
}

static void checkBookmarksBar(ShellView *s, NSUserDefaults *suite) {
    NSArray *page=@[@"S",@"1",@"1",@"1|50616765206f6e65|68747470733a2f2f612e6578616d706c652f||||0",@"2||61626f75743a626c616e6b||||0"];
    [s apply:page]; [s layoutSubtreeIfNeeded];
    CGFloat h=NSHeight(s.bounds);
    assert(ShellShowsBookmarksBar() && s.bookmarksBarVisible && NSHeight(s.content.frame)==h-120);
    assert(![s viewWithTag:35].hidden && ![s viewWithTag:10].hidden);
    [s toggleBookmarksBar:nil];
    // The choice is saved through the preferences the app passed.
    assert(!ShellShowsBookmarksBar() && [suite objectForKey:@"ShowBookmarksBar"] && ![suite boolForKey:@"ShowBookmarksBar"]);
    assert(!s.bookmarksBarVisible && NSHeight(s.content.frame)==h-84);
    assert([s viewWithTag:35].hidden && [s viewWithTag:10].hidden);
    for (NSView *v in s.subviews) assert(!(v.tag>=1000 && v.tag<2000) && v.tag!=34);
    NSMenuItem *bar=[topMenu(@"View") itemWithTitle:@"Always Show Bookmarks Bar"];
    [(id<NSMenuItemValidation>)s validateMenuItem:bar];
    assert(bar.state==NSControlStateValueOff);
    preview(s,@"bookmarks-bar-hidden.png");
    // A new tab keeps the bar, as in Chrome.
    [s apply:@[@"S",@"1",@"2",page[3],page[4]]]; [s layoutSubtreeIfNeeded];
    assert(s.bookmarksBarVisible && NSHeight(s.content.frame)==h-120 && ![s viewWithTag:35].hidden);
    [s apply:page]; [s layoutSubtreeIfNeeded];
    assert(NSHeight(s.content.frame)==h-84);
    // An open find bar stays just below the toolbar as the bar comes and goes.
    [s showFindBar:nil];
    NSView *find=s.findBar;
    assert(find && NSMaxY(find.frame)==NSMaxY(s.content.frame)-4);
    [NSApp sendAction:@selector(toggleBookmarksBar:) to:s from:nil];
    [s layoutSubtreeIfNeeded];
    assert(ShellShowsBookmarksBar() && NSHeight(s.content.frame)==h-120);
    assert(NSMaxY(find.frame)==NSMaxY(s.content.frame)-4);
    [s toggleBookmarksBar:nil]; [s layoutSubtreeIfNeeded];
    assert(NSMaxY(find.frame)==NSMaxY(s.content.frame)-4 && NSHeight(s.content.frame)==h-84);
    [s toggleBookmarksBar:nil]; [s layoutSubtreeIfNeeded];
    [s closeFind];
}

static void checkWindowTitle(ShellView *s) {
    [s apply:@[@"S",@"1",@"1",@"1|5374756479206e6f746573|68747470733a2f2f612e6578616d706c652f||||0",@"2||61626f75743a626c616e6b||||0"]];
    assert([s.window.title isEqual:@"Study notes"]);
    [s apply:@[@"S",@"1",@"2",@"1|5374756479206e6f746573|68747470733a2f2f612e6578616d706c652f||||0",@"2||61626f75743a626c616e6b||||0"]];
    assert([s.window.title isEqual:@"New Tab"]);
    // A page with no title yet is named by its address.
    [s apply:@[@"S",@"1",@"1",@"1||68747470733a2f2f612e6578616d706c652f||||0"]];
    assert([s.window.title isEqual:@"https://a.example/"]);
}

static NSWindow *browserWindow(void) {
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,500,400)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed=NO; w.minSize=NSMakeSize(440,280);
    w.contentView=[[ShellView alloc] initWithFrame:w.contentView.bounds];
    return w;
}

static void checkPlacement(NSUserDefaults *suite) {
    NSRect visible=NSScreen.mainScreen.visibleFrame;
    // The first window opens at the last saved frame.
    NSRect saved=NSMakeRect(NSMinX(visible)+40,NSMaxY(visible)-40-600,900,600);
    [suite setObject:NSStringFromRect(saved) forKey:@"BrowserWindowFrame"];
    NSWindow *first=browserWindow();
    ShellPlaceNewWindow(first);
    assert(NSEqualRects(first.frame,saved));
    [first orderFrontRegardless];
    spin(0.05);
    assert(first.visible);
    // orderFrontRegardless, because the test process may not be the active app.
    // The next one cascades from it, at its size.
    NSWindow *second=browserWindow();
    ShellPlaceNewWindow(second);
    assert(NSEqualSizes(second.frame.size,saved.size));
    assert(NSMinX(second.frame)==NSMinX(saved)+22 && NSMaxY(second.frame)==NSMaxY(saved)-22);
    [second orderFrontRegardless];
    spin(0.05);
    NSWindow *third=browserWindow();
    ShellPlaceNewWindow(third);
    assert(NSMinX(third.frame)==NSMinX(second.frame)+22 && NSMaxY(third.frame)==NSMaxY(second.frame)-22);
    // Resizing a window saves its frame for the next launch.
    NSRect resized=NSMakeRect(NSMinX(visible)+60,NSMinY(visible)+60,700,500);
    [second setFrame:resized display:NO];
    assert(NSEqualRects(NSRectFromString([suite stringForKey:@"BrowserWindowFrame"]),resized));
    // A window that is not a browser window is placed but saves nothing.
    NSWindow *other=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,600,400)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    other.releasedWhenClosed=NO;
    ShellPlaceNewWindow(other);
    [other orderFrontRegardless];
    [other setFrame:NSMakeRect(NSMinX(visible)+10,NSMinY(visible)+10,450,300) display:NO];
    assert(NSEqualRects(NSRectFromString([suite stringForKey:@"BrowserWindowFrame"]),resized));
    [other close];
    [first close]; [second close]; [third close];
    // With no browser window open, a saved frame off every screen is ignored.
    [suite setObject:NSStringFromRect(NSMakeRect(-90000,-90000,800,600)) forKey:@"BrowserWindowFrame"];
    NSWindow *fourth=browserWindow();
    ShellPlaceNewWindow(fourth);
    assert(NSContainsRect(visible,fourth.frame) && NSWidth(fourth.frame)==MIN(1100,NSWidth(visible)));
    [fourth close];
    // A saved frame partly off the screen comes back inside it, at its size.
    NSRect partly=NSMakeRect(NSMaxX(visible)-300,NSMinY(visible)-200,800,500);
    [suite setObject:NSStringFromRect(partly) forKey:@"BrowserWindowFrame"];
    NSWindow *fifth=browserWindow();
    ShellPlaceNewWindow(fifth);
    assert(NSContainsRect(visible,fifth.frame) && NSEqualSizes(fifth.frame.size,partly.size));
    assert(NSMaxX(fifth.frame)==NSMaxX(visible) && NSMinY(fifth.frame)==NSMinY(visible));
    [fifth close];
}

static void checkBrowserMenu(ShellView *s, FakeHost *host) {
    NSArray *page=@[@"S",@"1",@"1",@"1|5374756479206e6f746573|68747470733a2f2f612e6578616d706c652f||||0"];
    [s apply:page]; [s layoutSubtreeIfNeeded];
    host.pageCommands=YES;
    host.inspecting=YES;
    s.zoomPercent=100;
    DropdownAnchor *anchor=[s viewWithTag:30];
    [s browserMenu:anchor];
    ToolbarDropdown *menu=s.dropdown;
    assert(menu);
    NSArray *rows=[menu.rows valueForKey:@"title"];
    assert([rows isEqual:(@[@"New Tab",@"New Window",@"History",@"Downloads",@"Bookmarks",@"Clear Browsing Data…",
        @"Zoom",@"Print…",@"Find and Edit",@"Save and Share",@"More Tools"])]);
    NSArray *shortcuts=[menu.rows valueForKey:@"shortcut"];
    assert([shortcuts[0] isEqual:@"⌘T"] && [shortcuts[3] isEqual:@"⇧⌘J"] && [shortcuts[7] isEqual:@"⌘P"]);
    for (DropdownRow *row in menu.rows) assert(row.enabled);
    NSTextField *label=[menu viewWithTag:3602];
    assert([label.stringValue isEqual:@"100%"]);
    preview(s,@"browser-menu.png");
    // The zoom row's buttons zoom without closing the menu.
    [host.calls removeAllObjects];
    [(NSButton *)[menu viewWithTag:3603] performClick:nil];
    assert([host.calls isEqual:@[@"zoomIn:"]] && [label.stringValue isEqual:@"110%"] && s.dropdown==menu);
    [(NSButton *)[menu viewWithTag:3601] performClick:nil];
    assert([label.stringValue isEqual:@"90%"] && s.dropdown==menu);
    s.zoomPercent=125;
    assert([label.stringValue isEqual:@"125%"]);
    preview(s,@"browser-menu-zoom.png");
    // Submenus.
    NSDictionary *expected=@{
        @"History":@[@"History",@"Reopen Closed Tab"],
        @"Bookmarks":@[@"Bookmark This Tab…",@"Always Show Bookmarks Bar",@"Bookmark Manager",@"Import Bookmarks…"],
        @"Find and Edit":@[@"Find…",@"Cut",@"Copy",@"Paste"],
        @"Save and Share":@[@"Save Page As…"],
        @"More Tools":@[@"Search Tabs…",@"Tab Diagnostics",@"Developer Tools",@"View Source"],
    };
    for (NSString *title in expected) {
        DropdownRow *row=nil;
        for (DropdownRow *r in menu.rows) if ([r.title isEqual:title]) row=r;
        [menu activate:row];
        NSArray *sub=[[menu.rows subarrayWithRange:NSMakeRange(1,menu.rows.count-1)] valueForKey:@"title"];
        if (![sub isEqual:expected[title]]) NSLog(@"%@: %@",title,sub);
        assert([sub isEqual:expected[title]]);
        if ([title isEqual:@"More Tools"]) {
            // Developer Tools is on: its ✓ sits before the shortcut, clear of the icon.
            DropdownRow *tools=nil;
            for (DropdownRow *r in menu.rows) if ([r.title isEqual:@"Developer Tools"]) tools=r;
            NSRect check=tools.checkRect;
            assert(tools.item.image && tools.item.state==NSControlStateValueOn && !NSIsEmptyRect(check));
            assert(NSMinX(check)>48 && NSMaxX(check)<NSWidth(tools.bounds)-20);
            for (DropdownRow *r in menu.rows) if (r!=tools) assert(NSIsEmptyRect(r.checkRect));
            preview(s,@"browser-menu-more-tools.png");
        }
        if ([title isEqual:@"Bookmarks"]) {
            DropdownRow *bar=nil;
            for (DropdownRow *r in menu.rows) if ([r.title isEqual:@"Always Show Bookmarks Bar"]) bar=r;
            assert(!NSIsEmptyRect(bar.checkRect));
        }
        [menu show:menu.root];
    }
    // Print sends the page command to the delegate and closes the menu.
    [host.calls removeAllObjects];
    [menu activate:menu.rows[7]];
    assert([host.calls isEqual:@[@"printPage:"]] && !s.dropdown);
    // Without a page to act on, page commands are disabled.
    host.pageCommands=NO;
    s.zoomPercent=0;
    [s browserMenu:anchor];
    menu=s.dropdown;
    assert(!menu.rows[7].enabled && menu.rows[0].enabled);
    assert(![(NSButton *)[menu viewWithTag:3603] isEnabled] && [[(NSTextField *)[menu viewWithTag:3602] stringValue] isEqual:@"100%"]);
    [host.calls removeAllObjects];
    [menu activate:menu.rows[7]];
    assert(!host.calls.count && s.dropdown==menu);
    [menu removeFromSuperview];
}

int main(void) {
 @autoreleasepool {
    alarm(30);
    commands=[NSMutableArray array];
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NSString *suiteName=[NSString stringWithFormat:@"shell-main-menu-test-%d",getpid()];
    NSUserDefaults *suite=[[NSUserDefaults alloc] initWithSuiteName:suiteName];
    atexit_b(^{ [suite removePersistentDomainForName:suiteName]; });
    // In memory until the app passes its defaults.
    assert(ShellShowsBookmarksBar());
    ShellSetShowsBookmarksBar(NO);
    assert(!ShellShowsBookmarksBar() && ![suite objectForKey:@"ShowBookmarksBar"]);
    ShellUsePreferences(suite);
    assert(ShellShowsBookmarksBar());
    ShellSetCommandSink(record);
    ShellSetDownloadsHandler(downloads);
    FakeHost *host=[FakeHost new];
    host.calls=[NSMutableArray array];
    NSApp.delegate=host;
    ShellInstallMainMenu(host,NULL,NULL);
    NSWindow *w=browserWindow();
    [w setContentSize:NSMakeSize(1100,700)];
    ShellView *s=(ShellView *)w.contentView;
    host.shell=s;
    checkMenuBar(host);
    checkValidation(s,host);
    checkWindowTitle(s);
    checkBookmarksBar(s,suite);
    checkBrowserMenu(s,host);
    checkPlacement(suite);
    // Any store with objectForKey: and setObject:forKey: will do.
    NSMutableDictionary *store=[NSMutableDictionary dictionary];
    ShellUsePreferences(store);
    ShellSetShowsBookmarksBar(NO);
    assert([store[@"ShowBookmarksBar"] isEqual:@NO] && !ShellShowsBookmarksBar());
    puts("Menu bar, browser menu, bookmarks bar, window title and placement checks passed");
 }
    return 0;
}
