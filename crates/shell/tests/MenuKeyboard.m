// Keyboard and accessibility checks for the custom tab group and browser menus.
//
// Build and run from the repository root (see research/menu-keyboard.md):
//   xcrun clang -fobjc-arc -fblocks -framework AppKit \
//     crates/shell/tests/MenuKeyboard.m -o "$TMPDIR/menu-keyboard" && "$TMPDIR/menu-keyboard"
//
// Synthetic window, groups and tabs only. Shell commands are recorded through
// ShellSetCommandSink. No web engine, user profile or defaults are opened.
// Key presses go through the AppKit event queue, so the shell's local key
// monitor, the responder chain and main-menu key equivalents all see them.
//
// Result lines:
//   PASS / FAIL  regression checks. Any FAIL exits 1.
//   GAP          a documented defect: the check states the desired behavior and
//                currently fails. Exits 0 unless MENU_KEYBOARD_STRICT=1.
//   GAP-FIXED    a documented defect now behaves as desired. Promote it to CHECK.
//   INFO         observed behavior worth knowing, not asserted.
// Optional: set SHELL_PREVIEW_DIR to an existing directory for PNG previews.
// Toolbar buttons take keyboard focus only when Keyboard navigation (Full
// Keyboard Access) is on. When it is off, or MENU_KEYBOARD_SIMULATE_FKA=1, the
// test lets DropdownAnchor accept focus in this process only and says so.
#define SHELL_EMBEDDED
#import "../native/Shell.m"
#include <unistd.h>
#include <objc/runtime.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static ShellView *S;
static NSWindow *W;
static NSMutableArray<NSString *> *commands;
static int passed, failed, gaps, gapsFixed;

static BOOL yes(id self, SEL _cmd) { return YES; }
static void simulateKeyboardNavigation(void) {
    class_addMethod(DropdownAnchor.class,@selector(acceptsFirstResponder),(IMP)yes,"B@:");
    class_addMethod(DropdownAnchor.class,@selector(canBecomeKeyView),(IMP)yes,"B@:");
}
static void sink(const char *line) { [commands addObject:@(line)]; }

static void check(BOOL ok, NSString *name) {
    if (ok) passed++; else failed++;
    printf("%s %s\n", ok ? "PASS" : "FAIL", name.UTF8String);
}
static void gap(BOOL desired, NSString *name) {
    if (desired) gapsFixed++; else gaps++;
    printf("%s %s\n", desired ? "GAP-FIXED" : "GAP", name.UTF8String);
}
static void info(NSString *text) { printf("INFO %s\n", text.UTF8String); }

static NSUInteger count(NSString *prefix) {
    NSUInteger n=0;
    for (NSString *c in commands) if ([c hasPrefix:prefix]) n++;
    return n;
}

// Synthetic data -------------------------------------------------------------

static NSString *tab(NSString *tid, NSString *title, NSString *group, NSString *color, NSString *gid) {
    return [NSString stringWithFormat:@"%@|%@|%@|%@|%@|%@|0",tid,encode(title),encode(@"https://example.org/"),
            encode(group),encode(color),gid];
}
// Two groups share the name "Study" and two are unnamed, so only color tells
// them apart visually. Tab 2 is selected.
static NSArray *fixture(NSString *studyName, NSString *secondColor, BOOL withDraft, NSString *inboxTitle) {
    NSMutableArray *tabs=[NSMutableArray arrayWithObjects:
        tab(@"1",inboxTitle,@"",@"",@""),
        tab(@"2",@"Lecture notes",studyName,@"blue",@"10"),
        tab(@"3",@"Problem set",studyName,@"blue",@"10"),nil];
    if (withDraft) [tabs addObject:tab(@"4",@"Draft",@"Study",secondColor,@"11")];
    [tabs addObject:tab(@"5",@"Example",@"",@"green",@"12")];
    [tabs addObject:tab(@"6",@"Example",@"",@"orange",@"13")];
    return tabs;
}
static NSArray *standard(void) { return fixture(@"Study",@"red",YES,@"Inbox"); }
static void load(NSArray *tabs) {
    [S apply:[@[@"S",@"1",@"2"] arrayByAddingObjectsFromArray:tabs]];
    [S layoutSubtreeIfNeeded];
}

// Event plumbing -------------------------------------------------------------

static void drain(void) {
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:0.04];
    for (;;) {
        NSEvent *e=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:until inMode:NSDefaultRunLoopMode dequeue:YES];
        if (!e) break;
        [NSApp sendEvent:e];
    }
}
static NSEvent *keyEvent(NSEventType type, NSString *chars, NSString *bare, unsigned short code,
                         NSEventModifierFlags flags, BOOL repeat) {
    return [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:flags
                           timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:W.windowNumber
                             context:nil characters:chars charactersIgnoringModifiers:bare
                           isARepeat:repeat keyCode:code];
}
// One physical press: key down, `repeats` auto-repeat key downs, key up.
static void hold(NSString *chars, NSString *bare, unsigned short code, NSEventModifierFlags flags, int repeats) {
    [NSApp postEvent:keyEvent(NSEventTypeKeyDown,chars,bare,code,flags,NO) atStart:NO];
    for (int i=0;i<repeats;i++) [NSApp postEvent:keyEvent(NSEventTypeKeyDown,chars,bare,code,flags,YES) atStart:NO];
    [NSApp postEvent:keyEvent(NSEventTypeKeyUp,chars,bare,code,flags,NO) atStart:NO];
    drain();
}
static void press(NSString *chars, NSString *bare, unsigned short code, NSEventModifierFlags flags) {
    hold(chars,bare,code,flags,0);
}
static const NSEventModifierFlags arrow=NSEventModifierFlagNumericPad|NSEventModifierFlagFunction;
static void kDown(void) { press(@"\uF701",@"\uF701",125,arrow); }
static void kUp(void) { press(@"\uF700",@"\uF700",126,arrow); }
static void kLeft(void) { press(@"\uF702",@"\uF702",123,arrow); }
static void kRight(void) { press(@"\uF703",@"\uF703",124,arrow); }
static void kReturn(void) { press(@"\r",@"\r",36,0); }
static void kEscape(void) { press(@"\e",@"\e",53,0); }
static void kTab(void) { press(@"\t",@"\t",48,0); }
static void kBackTab(void) { press(@"\x19",@"\x19",48,NSEventModifierFlagShift); }
static void kSpace(void) { press(@" ",@" ",49,0); }
static void kEnd(void) { press(@"\uF72B",@"\uF72B",119,NSEventModifierFlagFunction); }
static void ctrlCmdP(int repeats) {
    hold(@"\x10",@"p",35,NSEventModifierFlagControl|NSEventModifierFlagCommand,repeats);
}

// Accessibility helpers. NSButton is cell-based for accessibility: the cell is
// the element VoiceOver reads.
static id element(NSView *v) { return NSAccessibilityUnignoredDescendant(v); }
static id attr(NSView *v, NSString *name) { return [element(v) accessibilityAttributeValue:name]; }
static NSString *axName(NSView *v) {
    NSString *title=attr(v,NSAccessibilityTitleAttribute), *description=attr(v,NSAccessibilityDescriptionAttribute);
    return title.length ? title : description;
}

static BOOL launcherRole(NSView *v) {
    NSString *role=attr(v,NSAccessibilityRoleAttribute);
    return [@[NSAccessibilityButtonRole,NSAccessibilityMenuButtonRole,NSAccessibilityPopUpButtonRole] containsObject:role];
}
static BOOL rowRole(NSView *v) {
    NSString *role=attr(v,NSAccessibilityRoleAttribute);
    return [role isEqual:NSAccessibilityButtonRole] || [role isEqual:NSAccessibilityMenuItemRole];
}
static DropdownAnchor *groupsButton(void) { return (DropdownAnchor *)[S viewWithTag:35]; }
static DropdownAnchor *menuButton(void) { return (DropdownAnchor *)[S viewWithTag:30]; }
static NSInteger highlighted(void) {
    ToolbarDropdown *d=S.dropdown;
    return d.highlight ? (NSInteger)[d.rows indexOfObject:d.highlight] : -1;
}
static NSArray<NSString *> *titles(void) {
    NSMutableArray *out=[NSMutableArray array];
    for (DropdownRow *row in S.dropdown.rows) [out addObject:row.title];
    return out;
}
static NSUInteger dropdownViews(void) {
    NSUInteger n=0;
    for (NSView *v in S.subviews) if ([v isKindOfClass:ToolbarDropdown.class]) n++;
    return n;
}
static BOOL focused(NSView *v) { return W.firstResponder==v; }
static BOOL addressFocused(void) {
    return S.address.currentEditor && W.firstResponder==S.address.currentEditor;
}
static NSString *addressText(void) {
    return S.address.currentEditor ? ((NSText *)S.address.currentEditor).string : S.address.stringValue;
}
static void focusAddress(NSString *draft) {
    [W makeFirstResponder:S.address];
    ((NSText *)S.address.currentEditor).string=draft;
}
static void focusStrip(void) {
    // What a click on a tab does (TabButton mouse handling).
    S.stripFocus=YES; S.focusedGroup=nil;
    [W makeFirstResponder:S];
}
static void closeMenus(void) { [S.dropdown removeFromSuperview]; drain(); }
static void preview(NSString *name) {
    NSString *dir=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
    if (!dir.length) return;
    [S layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[S bitmapImageRepForCachingDisplayInRect:S.bounds];
    [S cacheDisplayInRect:S.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES];
}

// A recorder for synthetic menus and the mirrored main menu.
@interface Spy : NSObject
@end
@implementation Spy
-(void)fire:(NSMenuItem *)item { [commands addObject:[@"fire\t" stringByAppendingString:item.title]]; }
-(void)mainMenu:(NSMenuItem *)item { [commands addObject:[@"mainmenu\t" stringByAppendingString:item.title]]; }
@end
static Spy *spy;

// Mirror of the key equivalents in app/native/Browser.m (main menu), so the
// test sees the same performKeyEquivalent competition as the real app. Update
// this list when that menu changes.
static void installMainMenu(void) {
    NSMenu *bar=[NSMenu new], *items=[[NSMenu alloc] initWithTitle:@"Mirror"];
    NSMenuItem *root=[NSMenuItem new]; root.submenu=items; [bar addItem:root];
    NSArray *spec=@[@[@"Quit Browser",@"q",@0],@[@"New Window",@"n",@0],@[@"Open PDF…",@"o",@0],
                    @[@"Cut",@"x",@0],@[@"Copy",@"c",@0],@[@"Paste",@"v",@0],@[@"Select All",@"a",@0],
                    @[@"Show All History",@"y",@0],
                    @[@"Clear Browsing Data…",[NSString stringWithFormat:@"%C",(unichar)NSBackspaceCharacter],@(NSEventModifierFlagShift)],
                    @[@"Bookmark This Tab…",@"d",@0],@[@"Bookmark Manager",@"b",@(NSEventModifierFlagOption)]];
    for (NSArray *s in spec) {
        NSMenuItem *item=[items addItemWithTitle:s[0] action:@selector(mainMenu:) keyEquivalent:s[1]];
        item.target=spy;
        item.keyEquivalentModifierMask=NSEventModifierFlagCommand|[s[2] unsignedIntegerValue];
    }
    NSApp.mainMenu=bar;
}

// Sections -------------------------------------------------------------------

static void launcherAccessibility(void) {
    DropdownAnchor *groups=groupsButton(), *menu=menuButton();
    check(launcherRole(groups),@"groups launcher role is a button (AXButton, AXMenuButton or AXPopUpButton)");
    check([axName(groups) isEqual:@"Tab groups"],@"groups launcher is named \"Tab groups\"");
    check([attr(groups,NSAccessibilityEnabledAttribute) boolValue],@"groups launcher is enabled");
    check(launcherRole(menu),@"browser menu launcher role is a button (AXButton, AXMenuButton or AXPopUpButton)");
    check([attr(menu,NSAccessibilityEnabledAttribute) boolValue],@"browser menu launcher is enabled");
    NSString *title=attr(menu,NSAccessibilityTitleAttribute), *description=attr(menu,NSAccessibilityDescriptionAttribute);
    info([NSString stringWithFormat:@"browser menu launcher AXTitle=\"%@\" AXDescription=\"%@\" AXHelp=\"%@\"",
          title ?: @"",description ?: @"",attr(menu,NSAccessibilityHelpAttribute) ?: @""]);
    gap([axName(menu) isEqual:@"Browser menu"],
        @"browser menu launcher's spoken name is \"Browser menu\", not the glyph \"⋮\" (Shell.m:971-973)");
    NSString *role=attr(groups,NSAccessibilityRoleAttribute), *menuRole=attr(menu,NSAccessibilityRoleAttribute);
    NSSet *popups=[NSSet setWithObjects:NSAccessibilityMenuButtonRole,NSAccessibilityPopUpButtonRole,nil];
    gap([popups containsObject:role] && [popups containsObject:menuRole],
        @"launchers announce that they open a menu (AXMenuButton or AXPopUpButton)");
}

static void keyViewLoop(void) {
    NSMutableArray *order=[NSMutableArray array];
    NSView *v=S.address;
    BOOL groups=NO, menu=NO;
    for (int i=0;i<40 && v;i++) {
        if (v==groupsButton()) groups=YES;
        if (v==menuButton()) menu=YES;
        [order addObject:v.toolTip.length ? v.toolTip : NSStringFromClass(v.class)];
        v=v.nextValidKeyView;
        if (v==S.address) break;
    }
    check(groups && menu,@"Tab from the address field reaches both launchers");
    info([@"key view order from the address field: " stringByAppendingString:[order componentsJoinedByString:@" → "]]);
    [W makeFirstResponder:groupsButton()];
    kBackTab();
    check(focused(menuButton()),@"Shift-Tab from the groups launcher focuses the browser menu launcher");
    kTab();
    check(focused(groupsButton()),@"Tab from the browser menu launcher focuses the groups launcher");
    check([attr(groupsButton(),NSAccessibilityFocusedAttribute) boolValue],@"focused groups launcher reports AXFocused");
}

static void groupsKeyboard(void) {
    [commands removeAllObjects];
    [W makeFirstResponder:groupsButton()];
    kSpace();
    ToolbarDropdown *d=S.dropdown;
    check(d && d.anchor==groupsButton(),@"Space on the focused groups launcher opens the groups menu");
    check(d.rows.count==5,[NSString stringWithFormat:@"groups menu lists Create plus four groups (rows=%lu)",(unsigned long)d.rows.count]);
    check(focused(groupsButton()),@"keyboard focus stays on the launcher while the menu is open");
    check(groupsButton().menuOpen,@"launcher shows its open state");
    check(commands.count==0,@"opening the menu emits no command");
    info([NSString stringWithFormat:@"highlight after keyboard open: %ld (-1 means none; native menus opened from the keyboard select the first item)",(long)highlighted()]);
    kReturn();
    check(S.dropdown==d && d.page==d.root && commands.count==0,@"Return with no highlight keeps the menu open and emits nothing");

    kDown(); check(highlighted()==0,@"Down highlights the first row");
    for (int i=0;i<4;i++) kDown();
    check(highlighted()==4,@"Down moves through every row");
    kDown(); check(highlighted()==0,@"Down wraps from the last row to the first");
    kUp(); check(highlighted()==4,@"Up wraps from the first row to the last");
    kTab(); check(highlighted()==0,@"Tab moves the highlight forward");
    kBackTab(); check(highlighted()==4,@"Shift-Tab moves the highlight back");
    check(S.dropdown==d,@"Tab and Shift-Tab keep the menu open");

    DropdownRow *row=d.highlight;
    BOOL axFocus=[attr(row,NSAccessibilityFocusedAttribute) boolValue] || [attr(row,NSAccessibilitySelectedAttribute) boolValue];
    gap(axFocus,@"keyboard highlight is exposed to accessibility (row AXFocused or AXSelected), so VoiceOver follows arrow keys");

    kUp(); kUp(); kUp();  // row 1, the blue "Study" group
    check(highlighted()==1,@"Up moves the highlight back to the first group");
    preview(@"menu-keyboard-groups.png");
    kRight();
    check(S.dropdown==d && d.page!=d.root && d.rows.count==3,@"Right opens the highlighted group's page (back row plus two tabs)");
    info([NSString stringWithFormat:@"highlight after Right: %ld",(long)highlighted()]);
    kLeft();
    check(d.page==d.root && d.rows.count==5,@"Left returns to the group list");
    gap(highlighted()==1,@"Left restores the highlight to the group that was opened");
    while (highlighted()!=1) kDown();
    kReturn();
    check(d.page!=d.root,@"Return on a group row opens its page");
    kDown(); check(highlighted()==0,@"Down on a group page highlights the back row first");
    kReturn();
    check(d.page==d.root,@"Return on the back row returns to the group list");
    while (highlighted()!=1) kDown();
    kRight(); kDown(); kDown();
    check([d.highlight.title isEqual:@"Lecture notes"],@"Down reaches the first tab in the group");
    preview(@"menu-keyboard-group-page.png");
    [commands removeAllObjects];
    kReturn();
    check(count(@"select\t1\t2")==1 && commands.count==1,@"Return on a tab row emits exactly one select command");
    check(!S.dropdown,@"activating a tab row closes the menu");
    info([NSString stringWithFormat:@"focus after choosing a tab: %@ (stripFocus=%d); Shell.m:1326 moves focus to the tab strip",
          NSStringFromClass([W.firstResponder class]),S.stripFocus]);

    [W makeFirstResponder:groupsButton()];
    kSpace(); kDown(); kDown(); kRight();
    check(S.dropdown.page!=S.dropdown.root,@"group page open before Escape");
    [commands removeAllObjects];
    kEscape();
    check(!S.dropdown,@"Escape on a group page closes the whole menu (matches native NSMenu)");
    check(focused(groupsButton()),@"Escape returns focus to the groups launcher");
    check(!groupsButton().menuOpen,@"launcher clears its open state after Escape");
    check(count(@"select")==0,@"Escape emits no command");

    [commands removeAllObjects];
    kSpace(); kDown(); kReturn();
    check(count(@"groupnew\t1\t2\t")==1 && commands.count==1,@"Return on Create new tab group emits exactly one groupnew for the selected tab");
    check(focused(groupsButton()),@"focus stays on the launcher after a command row");
    kReturn();
    check(count(@"groupnew")==1,@"a second Return after the menu closed does not activate the row again");
}

static void accessibilityOfItems(void) {
    closeMenus();
    [groupsButton() performClick:nil];
    ToolbarDropdown *d=S.dropdown;
    BOOL roles=YES, enabled=YES, named=YES;
    for (DropdownRow *row in d.rows) {
        roles&=rowRole(row);
        enabled&=[attr(row,NSAccessibilityEnabledAttribute) boolValue];
        named&=[axName(row) hasPrefix:row.item.title];
    }
    check(roles,@"every groups-menu row is an actionable accessibility element (AXButton or AXMenuItem)");
    check(enabled,@"every groups-menu row reports enabled");
    check(named,@"every groups-menu row's accessibility name starts with its visible title");
    check([((DropdownRow *)d.rows[0]).shortcut isEqual:@"⌃⌘P"],@"Create row shows the ⌃⌘P hint");
    NSMutableArray *names=[NSMutableArray array];
    for (DropdownRow *row in d.rows) [names addObject:axName(row) ?: @""];
    info([@"groups-menu names: " stringByAppendingString:[names componentsJoinedByString:@" | "]]);
    gap([NSSet setWithArray:names].count==names.count,
        @"groups are told apart by name, not color alone (two \"Study\" groups and two \"Unnamed group\" rows have identical names)");
    NSString *hint=[NSString stringWithFormat:@"%@ %@",axName(d.rows[0]) ?: @"",attr(d.rows[0],NSAccessibilityHelpAttribute) ?: @""];
    gap([hint containsString:@"⌃⌘P"] || [hint containsString:@"Control"],@"Create row exposes its ⌃⌘P shortcut to accessibility");
    BOOL menuRoles=[[element(d) accessibilityRole] isEqual:NSAccessibilityMenuRole];
    for (DropdownRow *row in d.rows) menuRoles&=[attr(row,NSAccessibilityRoleAttribute) isEqual:NSAccessibilityMenuItemRole];
    info([NSString stringWithFormat:@"menu container role: %@",[element(d) accessibilityRole]]);
    gap(menuRoles,@"menu is exposed as AXMenu with AXMenuItem rows (VoiceOver announces a menu and its item count)");

    [d activate:d.rows[1]];
    NSString *back=axName(d.rows[0]);
    info([NSString stringWithFormat:@"back row name: \"%@\"",back]);
    gap(![back hasPrefix:@"‹"],@"back row's name has no decorative \"‹\" glyph (e.g. \"Back to Tab groups\")");
    DropdownRow *current=nil;
    for (DropdownRow *row in d.rows) if (row.item.state==NSControlStateValueOn) current=row;
    check(current && [current.title isEqual:@"Lecture notes"],@"selected tab is marked in its group page");
    id value=attr(current,NSAccessibilityValueAttribute);
    NSString *spoken=[NSString stringWithFormat:@"%@ %@",axName(current) ?: @"",attr(current,NSAccessibilityHelpAttribute) ?: @""];
    NSString *mark=attr(current,@"AXMenuItemMarkChar");
    gap([value boolValue] || mark.length || [spoken.lowercaseString containsString:@"current"] || [spoken.lowercaseString containsString:@"selected"],
        @"the selected tab's checkmark is exposed to accessibility, not drawn only");
    closeMenus();

    [menuButton() performClick:nil];
    d=S.dropdown;
    NSArray *expected=@[@"New Tab",@"New Window",@"Reopen Closed Tab",@"Downloads",@"Search Tabs"];
    check([titles() isEqual:expected],@"browser menu lists its five commands in order");
    roles=YES; enabled=YES; named=YES;
    for (DropdownRow *row in d.rows) {
        roles&=rowRole(row);
        enabled&=[attr(row,NSAccessibilityEnabledAttribute) boolValue];
        named&=[axName(row) isEqual:row.item.title];
    }
    check(roles && enabled && named,@"every browser-menu row is an actionable element (AXButton or AXMenuItem), enabled and named by its title");
    hint=[NSString stringWithFormat:@"%@ %@",axName(d.rows[0]) ?: @"",attr(d.rows[0],NSAccessibilityHelpAttribute) ?: @""];
    gap([hint containsString:@"⌘T"] || [hint containsString:@"Command"],@"New Tab row exposes its ⌘T shortcut to accessibility");
    closeMenus();

    // Disabled items: the dropdown should honor NSMenuItem.enabled. The
    // production menus do not disable items today; this guards future ones.
    NSWindow *other=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,400,400) styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered defer:NO];
    NSView *host=other.contentView;
    DropdownAnchor *anchor=[[DropdownAnchor alloc] initWithFrame:NSMakeRect(300,350,28,28)];
    anchor.tag=30; [host addSubview:anchor];
    NSMenu *model=[NSMenu new]; model.autoenablesItems=NO;
    [model addItemWithTitle:@"Available" action:@selector(fire:) keyEquivalent:@""].target=spy;
    NSMenuItem *off=[model addItemWithTitle:@"Unavailable" action:@selector(fire:) keyEquivalent:@""];
    off.target=spy; off.enabled=NO;
    ToolbarDropdown *synthetic=[ToolbarDropdown new];
    synthetic.root=model; synthetic.anchor=anchor;
    [host addSubview:synthetic]; [synthetic show:model];
    [commands removeAllObjects];
    NSEvent *down=keyEvent(NSEventTypeKeyDown,@"\uF701",@"\uF701",125,arrow,NO);
    NSEvent *ret=keyEvent(NSEventTypeKeyDown,@"\r",@"\r",36,0,NO);
    [synthetic handleKey:down]; [synthetic handleKey:down]; [synthetic handleKey:ret];
    BOOL disabledShown=![attr(synthetic.rows[1],NSAccessibilityEnabledAttribute) boolValue];
    gap(disabledShown && count(@"fire\tUnavailable")==0,
        @"a disabled NSMenuItem is exposed as disabled and cannot be activated from the keyboard (Dropdown.h:127-133,143-149)");
    [synthetic removeFromSuperview];
}

static void addressFieldFocus(void) {
    closeMenus();
    focusAddress(@"draft text");
    [groupsButton() performClick:nil];   // opened without moving focus
    check(S.dropdown!=nil && addressFocused(),@"opening the groups menu leaves the address field focused");
    kDown(); kDown();
    check(highlighted()==1,@"arrow keys drive the menu while the address field is focused");
    check([addressText() isEqual:@"draft text"],@"arrow keys do not move into or alter the address text");
    kEscape();
    check(!S.dropdown && addressFocused() && [addressText() isEqual:@"draft text"],@"Escape closes the menu and the address field keeps focus and text");
    kEscape();
    info([NSString stringWithFormat:@"a second Escape reaches the address field (text now \"%@\")",addressText()]);

    focusAddress(@"draft text");
    [groupsButton() performClick:nil];
    press(@"a",@"a",0,0);
    check(!S.dropdown,@"a printable key closes the menu");
    info([NSString stringWithFormat:@"the key then reaches the address field: text \"%@\" (native menus type-select instead)",addressText()]);

    focusStrip();
    [groupsButton() performClick:nil];
    [commands removeAllObjects];
    kLeft(); kRight();
    check(S.dropdown && count(@"select")==0,@"with a tab focused, Left/Right drive the open menu and do not switch tabs");
    kEscape();
    check(!S.dropdown && focused(S) && S.stripFocus,@"Escape returns to the focused tab strip");
}

static void switching(void) {
    closeMenus();
    [W makeFirstResponder:groupsButton()];
    kSpace();
    check(S.dropdown.anchor==groupsButton(),@"groups menu open");
    [menuButton() performClick:nil];
    check(S.dropdown.anchor==menuButton() && dropdownViews()==1,@"opening the browser menu replaces the groups menu (one menu at a time)");
    check(!groupsButton().menuOpen && menuButton().menuOpen,@"only the browser menu launcher shows the open state");
    [menuButton() performClick:nil];
    check(!S.dropdown,@"activating the same launcher again closes its menu");

    kSpace();
    kTab();
    check(S.dropdown.anchor==groupsButton(),@"Tab inside an open menu stays in the menu");
    kEscape(); kBackTab();
    check(focused(menuButton()),@"Escape then Shift-Tab moves focus to the browser menu launcher");
    kSpace();
    check(S.dropdown.anchor==menuButton() && S.dropdown.rows.count==5,@"Space opens the browser menu from the keyboard");
    [commands removeAllObjects];
    kDown(); kReturn();
    check(count(@"new\t1")==1 && commands.count==1 && !S.dropdown,@"Return on New Tab emits exactly one new command and closes the menu");
    check(focused(menuButton()),@"focus stays on the browser menu launcher after a command");
    kSpace(); kDown(); kDown(); kDown(); kReturn();
    check(count(@"reopen\t")==0 && count(@"reopen")==1,@"Return on Reopen Closed Tab emits exactly one reopen command");
    kSpace(); kEscape();
    check(!S.dropdown && focused(menuButton()),@"Escape returns focus to the browser menu launcher");
    kTab();
    check(focused(groupsButton()),@"Tab moves back to the groups launcher");
}

static void shortcuts(void) {
    closeMenus();
    [commands removeAllObjects];
    focusAddress(@"query");
    ctrlCmdP(0);
    check(count(@"groupnew\t1\t2\t")==1 && commands.count==1,@"⌃⌘P with the address field focused emits one groupnew");
    check(addressFocused() && [addressText() isEqual:@"query"],@"⌃⌘P leaves the address field focused and its text unchanged");
    [commands removeAllObjects];
    ctrlCmdP(5);
    check(count(@"groupnew")==1 && commands.count==1,@"holding ⌃⌘P (5 auto-repeats) emits exactly one groupnew");
    [commands removeAllObjects];
    ctrlCmdP(0); ctrlCmdP(0);
    check(count(@"groupnew")==2,@"two separate ⌃⌘P presses emit two groupnew commands");

    focusStrip();
    [commands removeAllObjects];
    ctrlCmdP(3);
    check(count(@"groupnew\t1\t2\t")==1 && commands.count==1,@"⌃⌘P with a tab focused emits exactly one groupnew for that tab");
    check(focused(S) && S.stripFocus,@"⌃⌘P leaves the tab strip focused");
    S.focusedGroup=@"10";
    [commands removeAllObjects];
    ctrlCmdP(0);
    check(count(@"groupnew\t1\t2\t")==1 && commands.count==1,@"⌃⌘P with a group chip focused groups the selected tab once");
    S.focusedGroup=nil;

    [groupsButton() performClick:nil];
    [commands removeAllObjects];
    ctrlCmdP(0);
    check(!S.dropdown && count(@"groupnew")==1 && commands.count==1,@"⌃⌘P with the groups menu open closes it and emits one groupnew");
    [menuButton() performClick:nil];
    [commands removeAllObjects];
    ctrlCmdP(0);
    check(!S.dropdown && count(@"groupnew")==1 && commands.count==1,@"⌃⌘P with the browser menu open closes it and emits one groupnew");

    struct { NSString *name; NSEventModifierFlags flags; NSString *chars; } variants[]={
        {@"⌘P",NSEventModifierFlagCommand,@"p"},
        {@"⌃P",NSEventModifierFlagControl,@"\x10"},
        {@"⇧⌃⌘P",NSEventModifierFlagShift|NSEventModifierFlagControl|NSEventModifierFlagCommand,@"\x10"},
        {@"⌥⌃⌘P",NSEventModifierFlagOption|NSEventModifierFlagControl|NSEventModifierFlagCommand,@"\x10"},
    };
    focusStrip();
    for (size_t i=0;i<sizeof variants/sizeof *variants;i++) {
        [commands removeAllObjects];
        press(variants[i].chars,(variants[i].flags & NSEventModifierFlagShift) ? @"P" : @"p",35,variants[i].flags);
        check(count(@"groupnew")==0,[NSString stringWithFormat:@"%@ does not trigger Create new tab group",variants[i].name]);
    }
    [commands removeAllObjects];
    ctrlCmdP(0);
    check(count(@"mainmenu")==0,@"⌃⌘P matches no main-menu key equivalent (mirror of Browser.m)");

    // The hints drawn in the menus must match the shortcuts the shell handles.
    focusStrip();
    struct { NSString *hint, *chars; unsigned short code; NSEventModifierFlags flags; NSString *command; } hints[]={
        {@"⌘T",@"t",17,NSEventModifierFlagCommand,@"new\t1"},
        {@"⌘N",@"n",45,NSEventModifierFlagCommand,@"window"},
        {@"⇧⌘T",@"t",17,NSEventModifierFlagCommand|NSEventModifierFlagShift,@"reopen"},
    };
    for (size_t i=0;i<sizeof hints/sizeof *hints;i++) {
        [commands removeAllObjects];
        press([hints[i].chars uppercaseString],hints[i].chars,hints[i].code,hints[i].flags);
        check(count(hints[i].command)==1 && count(@"mainmenu")==0 && commands.count==1,
              [NSString stringWithFormat:@"%@ (shown in the browser menu) emits exactly one %@ command, with no main-menu duplicate",
               hints[i].hint,[hints[i].command componentsSeparatedByString:@"\t"][0]]);
    }
    press(@"A",@"a",0,NSEventModifierFlagCommand|NSEventModifierFlagShift);
    check(S.tabSearchController.popover.shown,@"⇧⌘A (shown in the browser menu) opens Search Tabs");
    [S.tabSearchController dismiss]; drain();
}

static void staleTargets(void) {
    closeMenus();
    load(standard());
    [W makeFirstResponder:groupsButton()];

    // Renamed while a group page is open.
    kSpace(); kDown(); kDown(); kRight();
    check(S.dropdown.page!=S.dropdown.root,@"group page open before rename");
    load(fixture(@"Exams",@"red",YES,@"Inbox"));
    check(!S.dropdown,@"renaming a group closes the open groups menu");
    [commands removeAllObjects];
    kDown(); kReturn();
    check(count(@"select")==0,@"keys after the rename do not activate rows of the closed menu");
    check(focused(groupsButton()),@"focus stays on the launcher after the menu closes itself");
    kSpace();
    check([titles()[1] isEqual:@"Exams"],@"reopened menu shows the new group name");
    closeMenus();

    // Recolored while open.
    kSpace(); kDown(); kDown(); kDown();
    load(fixture(@"Exams",@"purple",YES,@"Inbox"));
    check(!S.dropdown,@"recoloring a group closes the open groups menu");

    // Removed while its page is open, with the removed tab highlighted.
    load(standard());
    kSpace(); kDown(); kDown(); kDown(); kRight(); kDown(); kDown();
    ToolbarDropdown *stale=S.dropdown;
    DropdownRow *draft=stale.highlight;
    check([draft.title isEqual:@"Draft"],@"removed group's tab highlighted before removal");
    load(fixture(@"Study",@"red",NO,@"Inbox"));
    check(!S.dropdown,@"removing a group closes the open groups menu");
    [commands removeAllObjects];
    kReturn();
    check(count(@"select\t1\t4")==0,@"Return after removal does not select the removed tab");
    // A row action delivered after dismissal, for example a mouse-up that
    // finishes after the coordinator's update closed the menu.
    [stale activate:draft];
    info([NSString stringWithFormat:@"row action after dismissal emitted: %@",commands.count ? commands.lastObject : @"nothing"]);
    gap(count(@"select\t1\t4")==0,@"a dismissed menu's rows never dispatch (stale target: removed tab 4) (Dropdown.h:143-149)");

    // Unrelated tab update while open. The stale action above moved focus to
    // the tab strip (chooseTab), so focus the launcher again.
    load(standard());
    [W makeFirstResponder:groupsButton()];
    kSpace(); kDown(); kDown();
    load(fixture(@"Study",@"red",YES,@"Inbox (1)"));
    gap(S.dropdown!=nil && highlighted()==1,
        @"a title change on an ungrouped tab (background page load) keeps the groups menu open and its highlight (Shell.m:1173-1174)");
    closeMenus();
    load(standard());
    kSpace(); kDown();
    check(S.dropdown!=nil && highlighted()==0,@"groups menu open before identical resend");
    load(standard());
    check(S.dropdown!=nil && highlighted()==0,@"re-sending identical tab state keeps the groups menu open");
    closeMenus();
    [menuButton() performClick:nil];
    load(fixture(@"Exams",@"purple",YES,@"Inbox"));
    check(S.dropdown.anchor==menuButton(),@"the browser menu (tab-independent commands) stays open across tab updates");
    closeMenus();
    load(standard());

    // Double activation through keyboard auto-repeat.
    [W makeFirstResponder:groupsButton()];
    kSpace(); kDown();
    [commands removeAllObjects];
    hold(@" ",@" ",49,0,3);
    check(count(@"groupnew")==1,@"holding Space on a row activates it exactly once");
    gap(!S.dropdown,@"auto-repeat of the activating Space does not reopen the menu through the focused launcher");
    closeMenus();
    [commands removeAllObjects];
    kSpace(); kDown();
    hold(@"\r",@"\r",36,0,3);
    check(count(@"groupnew")==1 && !S.dropdown,@"holding Return on a row activates it exactly once and leaves the menu closed");
}

static void overflow(void) {
    closeMenus();
    [W setContentSize:NSMakeSize(440,340)];
    [S layoutSubtreeIfNeeded];
    NSMutableArray *tabs=[NSMutableArray arrayWithObject:tab(@"1",@"Inbox",@"",@"",@"")];
    NSArray *colors=@[@"blue",@"red",@"yellow",@"green",@"pink",@"purple",@"cyan",@"orange",@"gray"];
    for (int i=2;i<=41;i++)
        [tabs addObject:tab(@(i).stringValue,@"Example",[NSString stringWithFormat:@"Group %02d",i-1],colors[i%colors.count],@(100+i).stringValue)];
    [S apply:[@[@"S",@"1",@"1"] arrayByAddingObjectsFromArray:tabs]];
    [S layoutSubtreeIfNeeded];
    [W makeFirstResponder:groupsButton()];
    kSpace();
    ToolbarDropdown *d=S.dropdown;
    check(d.rows.count==41,[NSString stringWithFormat:@"40 groups listed (rows=%lu)",(unsigned long)d.rows.count]);
    kUp();
    DropdownRow *last=d.rows.lastObject;
    check(d.highlight==last && NSContainsRect(d.documentVisibleRect,last.frame),@"Up from no highlight wraps to the last group and scrolls it into view");
    kDown();
    check(highlighted()==0 && NSContainsRect(d.documentVisibleRect,((NSView *)d.rows[0]).frame),@"Down wraps to the first row and scrolls it into view");
    for (int i=0;i<25;i++) kDown();
    check(highlighted()==25 && NSContainsRect(d.documentVisibleRect,d.highlight.frame),@"the highlighted row stays visible while arrowing through a long list");
    preview(@"menu-keyboard-overflow.png");
    kEnd();
    gap(S.dropdown!=nil && highlighted()==40,@"End (and Home/Page keys) move the highlight in a long list instead of closing the menu");
    closeMenus();
    [W setContentSize:NSMakeSize(1100,760)];
    load(standard());
}

int main(void) {
 @autoreleasepool {
    alarm(90);
    setvbuf(stdout,NULL,_IOLBF,0);
    commands=[NSMutableArray array];
    spy=[Spy new];
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    installMainMenu();
    ShellSetCommandSink(sink);
    W=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760)
                                  styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable
                                    backing:NSBackingStoreBuffered defer:NO];
    S=[[ShellView alloc] initWithFrame:W.contentView.bounds];
    W.contentView=S;
    [W center]; [W makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    load(standard());
    NSDate *ready=[NSDate dateWithTimeIntervalSinceNow:2];
    while (!W.isKeyWindow && [ready timeIntervalSinceNow]>0) drain();
    BOOL simulate=!NSApp.isFullKeyboardAccessEnabled || [NSProcessInfo.processInfo.environment[@"MENU_KEYBOARD_SIMULATE_FKA"] isEqual:@"1"];
    printf("ENV key-window=%d app-active=%d full-keyboard-access=%d simulated=%d macOS=%s\n",W.isKeyWindow,NSApp.isActive,
           NSApp.isFullKeyboardAccessEnabled,simulate,NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String);
    if (simulate) {
        simulateKeyboardNavigation();
        [W recalculateKeyViewLoop];
        info(@"Keyboard navigation simulated for the two launchers; with it off, macOS gives them no keyboard focus and no shortcut opens either menu");
    }
    if (!W.isKeyWindow) {
        // Posted key events reach only the key window.
        printf("FAIL test window could not become key; run from a logged-in GUI session\n");
        return 1;
    }

    launcherAccessibility();
    accessibilityOfItems();
    addressFieldFocus();
    shortcuts();
    keyViewLoop();
    groupsKeyboard();
    switching();
    staleTargets();
    overflow();

    printf("SUMMARY pass=%d fail=%d gap=%d gap-fixed=%d\n",passed,failed,gaps,gapsFixed);
    BOOL strict=[NSProcessInfo.processInfo.environment[@"MENU_KEYBOARD_STRICT"] isEqual:@"1"];
    return failed || (strict && gaps) ? 1 : 0;
 }
}
