// The menu for one tab. Included by Shell.m.
//
// Order, wording and enabling follow Chromium adc13e779c62, read 2026-12-23:
// chrome/browser/ui/tabs/tab_menu_model.cc Build, tab_strip_model.cc
// GetTabsClosedByCommand and the Mac strings in generated_resources.grd.
//
// Left out, because no command does it yet:
// - Move Tab to New Window. Command::MoveTo needs a window that exists.
// - Reload for a tab that is not selected. The host reloads only the selected
//   tab, so the item is there but disabled for the others.
// - Mute Site. WebKit has no public call for it.
// Duplicate opens the tab's address again. It has no copy of the tab's
// Back/Forward list, and the copy of a pinned tab is not pinned.

@implementation ShellView (TabMenu)
-(NSArray *)tabRow:(NSString *)tid {
    for (NSArray *t in self.tabs) if ([t[0] isEqual:tid]) return t;
    return nil;
}
// Neither command closes pinned tabs or the tab it was chosen on.
-(NSArray<NSString *> *)tabsClosedFor:(NSString *)tid onlyRight:(BOOL)right {
    NSMutableArray *ids=[NSMutableArray array];
    BOOL past=NO;
    for (NSArray *t in self.tabs) {
        if ([t[0] isEqual:tid]) { past=YES; continue; }
        if (!tabIsPinned(t) && (past || !right)) [ids addObject:t[0]];
    }
    return ids;
}
-(NSMenu *)menuForTab:(NSString *)tid {
    NSArray *tab=[self tabRow:tid];
    if (!tab) return nil;
    NSMenu *menu=[NSMenu new];
    menu.autoenablesItems=NO;
    // Every item carries the IDs it acts on. The strip can change while the
    // menu is open.
    NSMenuItem *(^add)(NSMenu *,NSString *,NSDictionary *,BOOL)=^NSMenuItem *(NSMenu *to, NSString *title, NSDictionary *what, BOOL enabled) {
        NSMenuItem *item=[to addItemWithTitle:title action:@selector(tabMenuAction:) keyEquivalent:@""];
        NSMutableDictionary *info=[what mutableCopy]; info[@"tab"]=tid;
        item.target=self; item.representedObject=info; item.enabled=enabled;
        return item;
    };
    NSURL *url=[NSURL URLWithString:tab[2]];
    NSString *scheme=url.scheme.lowercaseString;
    BOOL pinned=tabIsPinned(tab), selected=[tid isEqual:self.selected];
    BOOL copies=[@[@"https",@"http",@"file"] containsObject:scheme ?: @""] || [tab[2] isEqual:@"about:blank"];
    add(menu,@"New Tab to the Right",@{@"do":@"new"},YES);

    NSMutableArray<NSArray *> *others=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet setWithObject:tab[5]];
    for (NSArray *t in self.tabs) {
        if (![t[5] length] || [seen containsObject:t[5]]) continue;
        [seen addObject:t[5]]; [others addObject:t];
    }
    if (others.count) {
        NSMenuItem *join=[menu addItemWithTitle:@"Add Tab to Group" action:nil keyEquivalent:@""];
        join.submenu=[NSMenu new]; join.submenu.autoenablesItems=NO;
        add(join.submenu,@"New Group",@{@"do":@"group"},YES);
        [join.submenu addItem:NSMenuItem.separatorItem];
        for (NSArray *t in others)
            add(join.submenu,[t[3] length] ? t[3] : @"Unnamed group",@{@"do":@"join",@"gid":t[5]},YES).image=groupDot(t[4]);
    } else add(menu,@"Add Tab to New Group",@{@"do":@"group"},YES);
    if ([tab[5] length]) add(menu,@"Remove From Group",@{@"do":@"ungroup"},YES);

    [menu addItem:NSMenuItem.separatorItem];
    add(menu,@"Reload",@{@"do":@"reload"},selected && [(NSButton *)[self viewWithTag:23] isEnabled]);
    add(menu,@"Duplicate",@{@"do":@"duplicate"},copies);
    add(menu,pinned ? @"Unpin" : @"Pin",@{@"do":pinned ? @"unpin" : @"pin"},YES);

    [menu addItem:NSMenuItem.separatorItem];
    NSArray *all=[self tabsClosedFor:tid onlyRight:NO], *right=[self tabsClosedFor:tid onlyRight:YES];
    add(menu,@"Close",@{@"do":@"close"},YES);
    add(menu,@"Close Other Tabs",@{@"do":@"closeall",@"ids":all},all.count>0);
    add(menu,@"Close Tabs to the Right",@{@"do":@"closeall",@"ids":right},right.count>0);
    return menu;
}
-(void)tabMenuAction:(NSMenuItem *)item {
    NSDictionary *info=item.representedObject;
    NSString *tid=info[@"tab"], *what=info[@"do"];
    NSArray *tab=[self tabRow:tid];
    // The tab closed or moved to another window while its menu was open.
    if (!tab) return;
    if ([what isEqual:@"new"]) emit(@[@"open",tid,encode(@"about:blank"),@"fg"]);
    else if ([what isEqual:@"duplicate"]) emit(@[@"open",tid,encode(tab[2]),@"fg"]);
    else if ([what isEqual:@"group"]) emit(@[@"groupnew",self.wid,tid,@"",encode(@"blue")]);
    else if ([what isEqual:@"join"]) emit(@[@"groupjoin",self.wid,tid,info[@"gid"]]);
    else if ([what isEqual:@"ungroup"]) emit(@[@"ungrouptab",self.wid,tid]);
    else if ([what isEqual:@"closeall"]) [self closeTabs:info[@"ids"]];
    else emit(@[what,self.wid,tid]); // reload, pin, unpin and close
}
// Each tab closes with the command a single close sends, so each can be
// reopened. A tab pinned since the menu opened stays. The selected tab goes
// last: closing it earlier would select, and load, a tab about to close.
-(void)closeTabs:(NSArray<NSString *> *)ids {
    NSMutableArray *close=[NSMutableArray array];
    BOOL selected=NO;
    for (NSString *tid in ids) {
        NSArray *t=[self tabRow:tid];
        if (!t || tabIsPinned(t)) continue;
        if ([tid isEqual:self.selected]) selected=YES; else [close addObject:tid];
    }
    if (selected) [close addObject:self.selected];
    NSString *wid=self.wid;
    for (NSString *tid in close) emit(@[@"close",wid,tid]);
}
@end
