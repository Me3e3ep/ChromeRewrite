// The browser's menu bar in Chrome's order: App, File, Edit, View, History,
// Bookmarks, Tab, Window and Help. Native tests install the same menu.
// Items and shortcuts follow Chromium's chrome/browser/ui/cocoa/
// main_menu_builder.mm and Chrome Help's Mac keyboard shortcuts (both checked
// 2026-12-22), limited to what this browser can do.
//
// View → Appearance offers System, Light and Dark (Appearance.h). The host
// restores the stored choice at launch; the items only change it.
//
// Items with a nil target travel the responder chain. Text editing reaches
// the field editor or WebKit, and browser actions reach the key ShellView
// (ShellKeyboard.h), which disables them in other windows. ⌘T, ⌘W, ⌘L, ⌘F,
// ⇧⌘T, ⇧⌘A and ⌃⌘P are handled first by the ShellView key monitor in browser
// windows, so their menu items fire only from a click or another window.
#import <AppKit/AppKit.h>
#import "Shell.h"

// Implemented by the application delegate.
@protocol ShellMenuHost <NSObject>
-(void)diagnostics:(id)sender;
-(void)toggleQuitWarning:(id)sender;
-(void)newTabFromMenu:(id)sender;
-(void)newWindow:(id)sender;
-(void)reopenClosedTab:(id)sender;
-(void)openPDF:(id)sender;
-(void)openLocation:(id)sender;
// Closes the selected tab in a browser window, otherwise the key window.
-(void)closeTabOrWindow:(id)sender;
-(void)importBookmarks:(id)sender;
// Tags 0–4: save, review and delete a draft, start and stop automatic backup.
-(void)prompt:(NSMenuItem *)item;
-(void)saveSession:(id)sender;
-(void)restoreSession:(id)sender;
-(void)showHistory:(id)sender;
-(void)clearBrowsingData:(id)sender;
-(void)bookmark:(id)sender;
-(void)bookmarkManager:(id)sender;
@end

// Page commands that need WebKit or PDFKit. Menu items send them with a nil
// target, so the application delegate receives them at the end of the
// responder chain and validates them for the key browser window.
@protocol ShellPageCommands <NSObject>
-(void)printPage:(id)sender;
-(void)savePageAs:(id)sender;
-(void)viewSource:(id)sender;
-(void)developerTools:(id)sender;
-(void)zoomIn:(id)sender;
-(void)zoomOut:(id)sender;
-(void)zoomReset:(id)sender;
@end

static NSMenuItem *ShellMenuAdd(NSMenu *menu, NSString *title, SEL action, NSString *key,
                                NSEventModifierFlags mask, id target) {
    // A Shift key event reports an uppercase letter, which a lowercase
    // equivalent does not match.
    if (mask & NSEventModifierFlagShift) key=key.uppercaseString;
    NSMenuItem *item=[menu addItemWithTitle:title action:action keyEquivalent:key ?: @""];
    if (key.length) item.keyEquivalentModifierMask=mask;
    item.target=target;
    return item;
}
static NSMenu *ShellSubmenu(NSMenu *bar, NSString *title) {
    NSMenuItem *root=[bar addItemWithTitle:title action:nil keyEquivalent:@""];
    root.submenu=[[NSMenu alloc] initWithTitle:title];
    return root.submenu;
}
static NSString *ShellKey(unichar c) { return [NSString stringWithCharacters:&c length:1]; }

// The bundle name, as the release app is ChromeRewrite.app.
static NSString *ShellAppName(void) {
    NSString *name=NSBundle.mainBundle.infoDictionary[@"CFBundleName"];
    return [name isKindOfClass:NSString.class] && name.length ? name : @"ChromeRewrite";
}

// Installs the menu bar. `history` receives the History menu, and
// `historyFixed` the number of items to keep above the recent visits.
static void ShellInstallMainMenu(id<ShellMenuHost> host, NSMenu *__strong *history, NSInteger *historyFixed) {
    const NSEventModifierFlags cmd=NSEventModifierFlagCommand, shift=NSEventModifierFlagShift,
        opt=NSEventModifierFlagOption, ctrl=NSEventModifierFlagControl;
    NSMenu *bar=[NSMenu new];

    // AppKit's own Window menu items (Show Tab Bar, Merge All Windows) and
    // native tabs from "Prefer tabs" would sit beside the Chrome tab strip.
    NSWindow.allowsAutomaticWindowTabbing=NO;
    NSString *name=ShellAppName();

    NSMenu *app=ShellSubmenu(bar, name);
    ShellMenuAdd(app, [@"About " stringByAppendingString:name], @selector(orderFrontStandardAboutPanel:), nil, 0, nil);
    [app addItem:NSMenuItem.separatorItem];
    NSMenu *services=[[NSMenu alloc] initWithTitle:@"Services"];
    [app addItemWithTitle:@"Services" action:nil keyEquivalent:@""].submenu=services;
    [app addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(app, [@"Hide " stringByAppendingString:name], @selector(hide:), @"h", cmd, nil);
    ShellMenuAdd(app, @"Hide Others", @selector(hideOtherApplications:), @"h", cmd|opt, nil);
    ShellMenuAdd(app, @"Show All", @selector(unhideAllApplications:), nil, 0, nil);
    [app addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(app, @"Warn Before Quitting (⌘Q)", @selector(toggleQuitWarning:), nil, 0, host);
    [app addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(app, [@"Quit " stringByAppendingString:name], @selector(terminate:), @"q", cmd, nil);

    NSMenu *file=ShellSubmenu(bar, @"File");
    ShellMenuAdd(file, @"New Tab", @selector(newTabFromMenu:), @"t", cmd, host);
    ShellMenuAdd(file, @"New Window", @selector(newWindow:), @"n", cmd, host);
    ShellMenuAdd(file, @"Reopen Closed Tab", @selector(reopenClosedTab:), @"t", cmd|shift, host);
    ShellMenuAdd(file, @"Open File…", @selector(openPDF:), @"o", cmd, host);
    ShellMenuAdd(file, @"Open Location…", @selector(openLocation:), @"l", cmd, host);
    [file addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(file, @"Close Window", @selector(performClose:), @"w", cmd|shift, nil);
    ShellMenuAdd(file, @"Close Tab", @selector(closeTabOrWindow:), @"w", cmd, host);
    ShellMenuAdd(file, @"Save Page As…", @selector(savePageAs:), @"s", cmd, nil);
    [file addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(file, @"Print…", @selector(printPage:), @"p", cmd, nil);
    [file addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(file, @"Import Bookmarks…", @selector(importBookmarks:), nil, 0, host);
    ShellMenuAdd(file, @"Save Tab Session…", @selector(saveSession:), nil, 0, host);
    ShellMenuAdd(file, @"Restore Saved Tabs", @selector(restoreSession:), nil, 0, host);
    [file addItem:NSMenuItem.separatorItem];
    NSMenu *drafts=[[NSMenu alloc] initWithTitle:@"ChatGPT Drafts"];
    [file addItemWithTitle:drafts.title action:nil keyEquivalent:@""].submenu=drafts;
    NSArray *draftTitles=@[@"Save ChatGPT Draft…", @"Review ChatGPT Draft…", @"Delete ChatGPT Draft…",
                           @"Start Automatic ChatGPT Backup…", @"Stop Automatic ChatGPT Backup"];
    for (NSInteger i=0; i<(NSInteger)draftTitles.count; i++)
        ShellMenuAdd(drafts, draftTitles[i], @selector(prompt:), nil, 0, host).tag=i;

    NSMenu *edit=ShellSubmenu(bar, @"Edit");
    ShellMenuAdd(edit, @"Undo", @selector(undo:), @"z", cmd, nil);
    ShellMenuAdd(edit, @"Redo", @selector(redo:), @"z", cmd|shift, nil);
    [edit addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(edit, @"Cut", @selector(cut:), @"x", cmd, nil);
    ShellMenuAdd(edit, @"Copy", @selector(copy:), @"c", cmd, nil);
    ShellMenuAdd(edit, @"Paste", @selector(paste:), @"v", cmd, nil);
    ShellMenuAdd(edit, @"Paste and Match Style", @selector(pasteAsPlainText:), @"v", cmd|opt|shift, nil);
    ShellMenuAdd(edit, @"Delete", @selector(delete:), nil, 0, nil);
    ShellMenuAdd(edit, @"Select All", @selector(selectAll:), @"a", cmd, nil);
    [edit addItem:NSMenuItem.separatorItem];
    NSMenu *find=[[NSMenu alloc] initWithTitle:@"Find"];
    [edit addItemWithTitle:@"Find" action:nil keyEquivalent:@""].submenu=find;
    ShellMenuAdd(find, @"Find…", @selector(showFindBar:), @"f", cmd, nil);
    ShellMenuAdd(find, @"Find Next", @selector(findNextMatch:), @"g", cmd, nil);
    ShellMenuAdd(find, @"Find Previous", @selector(findPreviousMatch:), @"g", cmd|shift, nil);
    ShellMenuAdd(find, @"Use Selection for Find", @selector(useSelectionForFind:), @"e", cmd, nil);

    NSMenu *view=ShellSubmenu(bar, @"View");
    ShellMenuAdd(view, @"Always Show Bookmarks Bar", @selector(toggleBookmarksBar:), @"b", cmd|shift, nil);
    [view addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(view, @"Stop", @selector(browserStop:), @".", cmd, nil);
    ShellMenuAdd(view, @"Reload This Page", @selector(browserReload:), @"r", cmd, nil);
    ShellMenuAdd(view, @"Reload Ignoring Cache", @selector(browserReloadIgnoringCache:), @"r", cmd|shift, nil);
    [view addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(view, @"Enter Full Screen", @selector(toggleFullScreen:), @"f", cmd|ctrl, nil);
    // Zoom follows Full Screen as in Chrome. ⌘= is the unshifted Zoom In key.
    ShellMenuAdd(view, @"Actual Size", @selector(zoomReset:), @"0", cmd, nil);
    ShellMenuAdd(view, @"Zoom In", @selector(zoomIn:), @"+", cmd, nil);
    NSMenuItem *zoomEquals=ShellMenuAdd(view, @"Zoom In", @selector(zoomIn:), @"=", cmd, nil);
    zoomEquals.hidden=YES; zoomEquals.allowsKeyEquivalentWhenHidden=YES;
    ShellMenuAdd(view, @"Zoom Out", @selector(zoomOut:), @"-", cmd, nil);
    [view addItem:NSMenuItem.separatorItem];
    NSMenu *developer=[[NSMenu alloc] initWithTitle:@"Developer"];
    [view addItemWithTitle:developer.title action:nil keyEquivalent:@""].submenu=developer;
    ShellMenuAdd(developer, @"View Source", @selector(viewSource:), @"u", cmd|opt, nil);
    ShellMenuAdd(developer, @"Developer Tools", @selector(developerTools:), @"i", cmd|opt, nil);
    [view addItem:NSMenuItem.separatorItem];
    NSMenu *looks=[[NSMenu alloc] initWithTitle:@"Appearance"];
    [view addItemWithTitle:@"Appearance" action:nil keyEquivalent:@""].submenu=looks;
    NSArray *modes=@[@"System", @"Light", @"Dark"];
    for (NSInteger i=0; i<(NSInteger)modes.count; i++)
        ShellMenuAdd(looks, modes[i], @selector(chooseAppearance:), nil, 0, ShellAppearanceMenu.shared).tag=i;

    NSMenu *hist=ShellSubmenu(bar, @"History");
    ShellMenuAdd(hist, @"Back", @selector(browserBack:), @"[", cmd, nil);
    ShellMenuAdd(hist, @"Forward", @selector(browserForward:), @"]", cmd, nil);
    [hist addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(hist, @"Show All History", @selector(showHistory:), @"y", cmd, host);
    ShellMenuAdd(hist, @"Clear Browsing Data…", @selector(clearBrowsingData:),
                 ShellKey(NSBackspaceCharacter), cmd|shift, host);
    // A hardware Delete key may report 0x7F, which does not match 0x08.
    NSMenuItem *clear=ShellMenuAdd(hist, @"Clear Browsing Data…", @selector(clearBrowsingData:),
                                   ShellKey(NSDeleteCharacter), cmd|shift, host);
    clear.hidden=YES; clear.allowsKeyEquivalentWhenHidden=YES;
    [hist addItem:NSMenuItem.separatorItem];
    if (history) *history=hist;
    if (historyFixed) *historyFixed=hist.numberOfItems;

    NSMenu *marks=ShellSubmenu(bar, @"Bookmarks");
    ShellMenuAdd(marks, @"Bookmark This Tab…", @selector(bookmark:), @"d", cmd, host);
    ShellMenuAdd(marks, @"Bookmark Manager", @selector(bookmarkManager:), @"b", cmd|opt, host);

    NSMenu *tab=ShellSubmenu(bar, @"Tab");
    ShellMenuAdd(tab, @"Select Next Tab", @selector(selectNextTab:), ShellKey(NSRightArrowFunctionKey), cmd|opt, nil);
    ShellMenuAdd(tab, @"Select Previous Tab", @selector(selectPreviousTab:), ShellKey(NSLeftArrowFunctionKey), cmd|opt, nil);
    [tab addItem:NSMenuItem.separatorItem];
    for (NSInteger i=1; i<=9; i++) {
        NSString *title=i==9 ? @"Select Last Tab" : [NSString stringWithFormat:@"Select Tab %ld",(long)i];
        ShellMenuAdd(tab, title, @selector(selectTabFromMenu:), [NSString stringWithFormat:@"%ld",(long)i], cmd, nil).tag=i;
    }
    [tab addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(tab, @"Search Tabs…", @selector(searchTabs:), @"a", cmd|shift, nil);
    ShellMenuAdd(tab, @"Add Tab to New Group", @selector(groupCurrentTab:), @"p", cmd|ctrl, nil);

    NSMenu *window=ShellSubmenu(bar, @"Window");
    ShellMenuAdd(window, @"Minimize", @selector(performMiniaturize:), @"m", cmd, nil);
    ShellMenuAdd(window, @"Zoom", @selector(performZoom:), nil, 0, nil);
    [window addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(window, @"Downloads", @selector(showDownloads:), @"j", cmd|shift, nil);
    ShellMenuAdd(window, @"Tab Diagnostics", @selector(diagnostics:), nil, 0, host);
    [window addItem:NSMenuItem.separatorItem];
    ShellMenuAdd(window, @"Bring All to Front", @selector(arrangeInFront:), nil, 0, nil);

    // AppKit adds its menu search field to the Help menu. There is no help
    // page to open yet.
    NSMenu *help=ShellSubmenu(bar, @"Help");

    NSApp.mainMenu=bar;
    NSApp.servicesMenu=services;
    NSApp.windowsMenu=window;
    NSApp.helpMenu=help;
}
