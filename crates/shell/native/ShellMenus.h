// The ⋮ menu, bookmarks bar visibility, window titles and window placement.
// Imported once at the end of Shell.m, after ShellKeyboard.h.
//
// The ⋮ menu follows Chrome's order on macOS (checked 2026-12-22 against
// Chrome Help "Change text, image & video sizes" and the keyboard shortcuts
// page), with the actions this browser has. Page commands (print, save,
// zoom, source) travel the responder chain with a nil target and reach the
// application delegate, as the menu bar's items do (MainMenu.h).
#import <objc/runtime.h>

#pragma mark Preferences

static NSUserDefaults *shellDefaults;
static NSMutableDictionary *shellMemoryPreferences;
void ShellUsePreferences(NSUserDefaults *defaults) { shellDefaults=defaults; }
static id ShellPreference(NSString *key) {
    return shellDefaults ? [shellDefaults objectForKey:key] : shellMemoryPreferences[key];
}
static void ShellSetPreference(NSString *key, id value) {
    if (shellDefaults) { [shellDefaults setObject:value forKey:key]; return; }
    if (!shellMemoryPreferences) shellMemoryPreferences=[NSMutableDictionary dictionary];
    shellMemoryPreferences[key]=value;
}
static NSString *const ShellBookmarksBarKey=@"ShowBookmarksBar";
static NSString *const ShellWindowFrameKey=@"BrowserWindowFrame";

BOOL ShellShowsBookmarksBar(void) {
    id value=ShellPreference(ShellBookmarksBarKey);
    // Shown by default, as on main before this preference existed.
    return [value isKindOfClass:NSNumber.class] ? [value boolValue] : YES;
}
void ShellSetShowsBookmarksBar(BOOL show) {
    ShellSetPreference(ShellBookmarksBarKey,@(show));
    for (NSWindow *w in NSApp.windows) {
        if (![w.contentView isKindOfClass:ShellView.class]) continue;
        ShellView *shell=(ShellView *)w.contentView;
        shell.needsLayout=YES; shell.needsDisplay=YES;
        [shell layoutSubtreeIfNeeded];
    }
}

#pragma mark Window placement

static const CGFloat ShellCascadeOffset=22;
static NSRect ShellClampFrame(NSRect frame, NSRect visible) {
    frame.size.width=MIN(NSWidth(frame),NSWidth(visible));
    frame.size.height=MIN(NSHeight(frame),NSHeight(visible));
    frame.origin.x=MAX(NSMinX(visible),MIN(NSMinX(frame),NSMaxX(visible)-NSWidth(frame)));
    frame.origin.y=MAX(NSMinY(visible),MIN(NSMinY(frame),NSMaxY(visible)-NSHeight(frame)));
    return frame;
}
static void ShellSaveWindowFrame(NSWindow *w) {
    if (!w.visible || (w.styleMask & NSWindowStyleMaskFullScreen) || w.miniaturized) return;
    ShellSetPreference(ShellWindowFrameKey,NSStringFromRect(w.frame));
}
static char ShellFrameObserversKey;

void ShellPlaceNewWindow(NSWindow *w) {
    NSWindow *front=nil;
    for (NSWindow *other in NSApp.orderedWindows) {
        if (other==w || !other.visible || other.miniaturized || (other.styleMask & NSWindowStyleMaskFullScreen)) continue;
        if ([other.contentView isKindOfClass:ShellView.class]) { front=other; break; }
    }
    NSRect frame;
    if (front) {
        // Down and to the right of the frontmost window, at its size. Past the
        // bottom or right edge, start again at the screen's top left.
        NSRect visible=(front.screen ?: NSScreen.mainScreen).visibleFrame;
        frame=NSOffsetRect(front.frame,ShellCascadeOffset,-ShellCascadeOffset);
        if (NSMaxX(frame)>NSMaxX(visible) || NSMinY(frame)<NSMinY(visible))
            frame.origin=NSMakePoint(NSMinX(visible),NSMaxY(visible)-NSHeight(frame));
        frame=ShellClampFrame(frame,visible);
    } else {
        NSScreen *screen=NSScreen.mainScreen ?: NSScreen.screens.firstObject;
        id saved=ShellPreference(ShellWindowFrameKey);
        frame=[saved isKindOfClass:NSString.class] ? NSRectFromString(saved) : NSZeroRect;
        BOOL onScreen=NO;
        if (NSWidth(frame)>=w.minSize.width && NSHeight(frame)>=w.minSize.height) {
            for (NSScreen *s in NSScreen.screens)
                if (NSIntersectsRect(s.visibleFrame,frame)) { screen=s; onScreen=YES; break; }
        }
        NSRect visible=screen.visibleFrame;
        if (onScreen) frame=ShellClampFrame(frame,visible);
        else {
            NSSize size=NSMakeSize(MIN(1100,NSWidth(visible)),MIN(760,NSHeight(visible)));
            frame=NSMakeRect(NSMidX(visible)-size.width/2,NSMidY(visible)-size.height/2,size.width,size.height);
        }
    }
    frame.size.width=MAX(frame.size.width,w.minSize.width);
    frame.size.height=MAX(frame.size.height,w.minSize.height);
    [w setFrame:frame display:NO];

    if (objc_getAssociatedObject(w,&ShellFrameObserversKey)) return;
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    NSMutableArray *tokens=[NSMutableArray array];
    __weak NSWindow *weakWindow=w;
    void (^save)(NSNotification *)=^(NSNotification *note) {
        NSWindow *window=weakWindow;
        // Live resizing saves once, when it ends.
        if (window && !window.inLiveResize) ShellSaveWindowFrame(window);
    };
    for (NSNotificationName name in @[NSWindowDidMoveNotification,NSWindowDidResizeNotification,NSWindowDidEndLiveResizeNotification])
        [tokens addObject:[center addObserverForName:name object:w queue:nil usingBlock:save]];
    [tokens addObject:[center addObserverForName:NSWindowWillCloseNotification object:w queue:nil usingBlock:^(NSNotification *note) {
        NSWindow *window=weakWindow;
        if (!window) return;
        ShellSaveWindowFrame(window);
        for (id token in objc_getAssociatedObject(window,&ShellFrameObserversKey))
            [NSNotificationCenter.defaultCenter removeObserver:token];
        objc_setAssociatedObject(window,&ShellFrameObserversKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }]];
    objc_setAssociatedObject(w,&ShellFrameObserversKey,tokens,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark ShellView

// Tags inside the ⋮ menu's zoom row.
enum { ShellZoomOutTag=3601, ShellZoomLabelTag, ShellZoomInTag, ShellZoomFullScreenTag };
static char ShellZoomPercentKey;

@implementation ShellView (Menus)
-(NSInteger)zoomPercent { return [objc_getAssociatedObject(self,&ShellZoomPercentKey) integerValue]; }
-(void)setZoomPercent:(NSInteger)percent {
    objc_setAssociatedObject(self,&ShellZoomPercentKey,@(percent),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self updateZoomRow];
}
-(BOOL)bookmarksBarVisible {
    if (ShellShowsBookmarksBar()) return YES;
    // Chrome keeps the bar on the New Tab page when it is otherwise hidden.
    NSString *url=[self selectedURL];
    return !url.length || [url isEqual:@"about:blank"];
}
-(CGFloat)toolbarHeight { return self.bookmarksBarVisible ? 120 : 84; }

// Called at the end of apply:. The window is named after its selected tab, so
// the Window menu, Mission Control and ⌘` tell windows apart.
-(void)menusDidApply {
    NSString *title=@"", *url=@"";
    for (NSArray *tab in self.tabs) if ([tab[0] isEqual:self.selected]) { title=tab[1]; url=tab[2]; }
    BOOL blank=!url.length || [url isEqual:@"about:blank"];
    if (!title.length) title=blank ? @"New Tab" : url;
    if (self.window && ![self.window.title isEqual:title]) self.window.title=title;
    // Switching between a new tab and a page can show or hide the bar.
    CGFloat height=MAX(0,NSHeight(self.bounds)-self.toolbarHeight);
    if (self.content && NSHeight(self.content.frame)!=height) { self.needsLayout=YES; self.needsDisplay=YES; }
}
-(void)toggleBookmarksBar:(id)sender { ShellSetShowsBookmarksBar(!ShellShowsBookmarksBar()); }
-(void)showDownloads:(id)sender { [self openDownloadsFolder:[self viewWithTag:33]]; }

#pragma mark ⋮ menu

-(NSMenuItem *)browserItem:(NSString *)title icon:(NSString *)icon shortcut:(NSString *)shortcut
                    action:(SEL)action target:(id)target in:(NSMenu *)menu {
    NSMenuItem *item=[menu addItemWithTitle:title action:action keyEquivalent:@""];
    if (icon.length) item.image=dropdownIcon(icon);
    item.target=target; item.toolTip=shortcut;
    // Nil-target items are enabled only when a responder handles them now.
    if (action && !target) {
        id handler=[NSApp targetForAction:action to:nil from:item];
        item.enabled=handler && (![handler respondsToSelector:@selector(validateMenuItem:)] ||
                                 [handler validateMenuItem:item]);
    }
    return item;
}
-(NSMenu *)browserSubmenu:(NSString *)title icon:(NSString *)icon in:(NSMenu *)menu {
    NSMenu *submenu=[[NSMenu alloc] initWithTitle:title];
    submenu.autoenablesItems=NO;
    NSMenuItem *item=[menu addItemWithTitle:title action:nil keyEquivalent:@""];
    item.image=dropdownIcon(icon); item.submenu=submenu;
    return submenu;
}
-(NSMenu *)browserMenuModel {
    NSMenu *menu=[[NSMenu alloc] initWithTitle:@"Browser menu"];
    menu.autoenablesItems=NO;
    [self browserItem:@"New Tab" icon:@"plus.square" shortcut:@"⌘T" action:@selector(newTab:) target:self in:menu];
    [self browserItem:@"New Window" icon:@"macwindow" shortcut:@"⌘N" action:@selector(newWindowFromMenu:) target:self in:menu];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenu *history=[self browserSubmenu:@"History" icon:@"clock.arrow.circlepath" in:menu];
    [self browserItem:@"History" icon:@"clock.arrow.circlepath" shortcut:@"⌘Y" action:@selector(showHistory:) target:nil in:history];
    [self browserItem:@"Reopen Closed Tab" icon:@"arrow.uturn.backward" shortcut:@"⇧⌘T" action:@selector(reopenFromMenu:) target:self in:history];
    [self browserItem:@"Downloads" icon:@"arrow.down.to.line" shortcut:@"⇧⌘J" action:@selector(showDownloads:) target:self in:menu];
    NSMenu *marks=[self browserSubmenu:@"Bookmarks" icon:@"star" in:menu];
    [self browserItem:@"Bookmark This Tab…" icon:@"star" shortcut:@"⌘D" action:@selector(bookmarkCurrent:) target:self in:marks];
    NSMenuItem *bar=[self browserItem:@"Always Show Bookmarks Bar" icon:nil shortcut:@"⇧⌘B"
                               action:@selector(toggleBookmarksBar:) target:self in:marks];
    bar.state=ShellShowsBookmarksBar() ? NSControlStateValueOn : NSControlStateValueOff;
    [self browserItem:@"Bookmark Manager" icon:@"book" shortcut:@"⌥⌘B" action:@selector(bookmarkManager:) target:nil in:marks];
    [self browserItem:@"Import Bookmarks…" icon:@"square.and.arrow.down" shortcut:@"" action:@selector(importBookmarks:) target:nil in:marks];
    [self browserItem:@"Clear Browsing Data…" icon:@"trash" shortcut:@"⇧⌘⌫" action:@selector(clearBrowsingData:) target:nil in:menu];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *zoom=[menu addItemWithTitle:@"Zoom" action:nil keyEquivalent:@""];
    zoom.image=dropdownIcon(@"plus.magnifyingglass");
    zoom.view=[self zoomRow];
    [menu addItem:NSMenuItem.separatorItem];
    [self browserItem:@"Print…" icon:@"printer" shortcut:@"⌘P" action:@selector(printPage:) target:nil in:menu];
    NSMenu *edit=[self browserSubmenu:@"Find and Edit" icon:@"doc.text.magnifyingglass" in:menu];
    [self browserItem:@"Find…" icon:@"magnifyingglass" shortcut:@"⌘F" action:@selector(showFindBar:) target:self in:edit].enabled=
        self.selected.length && self.content.subviews.firstObject;
    [self browserItem:@"Cut" icon:@"scissors" shortcut:@"⌘X" action:@selector(cut:) target:nil in:edit];
    [self browserItem:@"Copy" icon:@"doc.on.doc" shortcut:@"⌘C" action:@selector(copy:) target:nil in:edit];
    [self browserItem:@"Paste" icon:@"doc.on.clipboard" shortcut:@"⌘V" action:@selector(paste:) target:nil in:edit];
    NSMenu *save=[self browserSubmenu:@"Save and Share" icon:@"square.and.arrow.up" in:menu];
    [self browserItem:@"Save Page As…" icon:@"square.and.arrow.down" shortcut:@"⌘S" action:@selector(savePageAs:) target:nil in:save];
    NSMenu *tools=[self browserSubmenu:@"More Tools" icon:@"wrench.and.screwdriver" in:menu];
    [self browserItem:@"Search Tabs…" icon:@"magnifyingglass" shortcut:@"⇧⌘A" action:@selector(searchTabs:) target:self in:tools];
    [self browserItem:@"Tab Diagnostics" icon:@"gauge.with.dots.needle.33percent" shortcut:@"" action:@selector(diagnostics:) target:nil in:tools];
    [tools addItem:NSMenuItem.separatorItem];
    [self browserItem:@"Developer Tools" icon:@"chevron.left.forwardslash.chevron.right" shortcut:@"⌥⌘I" action:@selector(developerTools:) target:nil in:tools];
    [self browserItem:@"View Source" icon:@"doc.plaintext" shortcut:@"⌥⌘U" action:@selector(viewSource:) target:nil in:tools];
    return menu;
}
-(void)browserMenu:(DropdownAnchor *)sender {
    [self displayDropdown:[self browserMenuModel] anchor:sender];
    [self updateZoomRow];
}
-(void)newWindowFromMenu:(id)sender { emit(@[@"window"]); }
-(void)reopenFromMenu:(id)sender { emit(@[@"reopen"]); }

// Zoom: − 100 % + ⛶, as in Chrome's menu. The menu stays open while zooming.
-(NSView *)zoomRow {
    NSView *row=[[NSView alloc] initWithFrame:NSMakeRect(0,0,265,28)];
    NSButton *(^button)(NSString *, NSString *, SEL, NSInteger, CGFloat)=^NSButton *(NSString *symbol, NSString *label, SEL action, NSInteger tag, CGFloat right) {
        // Template symbols keep their own aspect ratio; dropdownIcon squares them.
        NSImage *image=[[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label]
            imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium]];
        NSButton *b=[NSButton buttonWithImage:image target:self action:action];
        b.bordered=NO; b.tag=tag; b.toolTip=label; b.accessibilityLabel=label;
        b.contentTintColor=ThemeColor(ThemeMenuIcon);
        b.frame=NSMakeRect(265-right,2,24,24); b.autoresizingMask=NSViewMinXMargin;
        [row addSubview:b];
        return b;
    };
    button(@"arrow.up.left.and.arrow.down.right",@"Full screen",@selector(zoomRowFullScreen:),ShellZoomFullScreenTag,40);
    button(@"plus",@"Zoom in",@selector(zoomRowStep:),ShellZoomInTag,78);
    NSTextField *label=[NSTextField labelWithString:@"100%"];
    label.alignment=NSTextAlignmentCenter; label.tag=ShellZoomLabelTag;
    label.font=[NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
    label.textColor=ThemeColor(ThemeMenuText);
    label.frame=NSMakeRect(265-128,6,48,17); label.autoresizingMask=NSViewMinXMargin;
    [row addSubview:label];
    button(@"minus",@"Zoom out",@selector(zoomRowStep:),ShellZoomOutTag,154);
    return row;
}
-(void)updateZoomRow {
    NSView *dropdown=self.dropdown;
    NSTextField *label=[dropdown viewWithTag:ShellZoomLabelTag];
    if (![label isKindOfClass:NSTextField.class]) return;
    NSInteger percent=self.zoomPercent;
    label.stringValue=[NSString stringWithFormat:@"%ld%%",(long)(percent>0 ? percent : 100)];
    label.textColor=ThemeColor(percent>0 ? ThemeMenuText : ThemeIconDisabled);
    for (NSInteger tag=ShellZoomOutTag; tag<=ShellZoomInTag; tag+=2) {
        NSButton *b=[dropdown viewWithTag:tag];
        SEL action=tag==ShellZoomInTag ? @selector(zoomIn:) : @selector(zoomOut:);
        id handler=[NSApp targetForAction:action to:nil from:b];
        b.enabled=percent>0 && handler && (![handler respondsToSelector:@selector(validateMenuItem:)] ||
            [handler validateMenuItem:[[NSMenuItem alloc] initWithTitle:@"" action:action keyEquivalent:@""]]);
    }
}
-(void)zoomRowStep:(NSButton *)sender {
    [NSApp sendAction:sender.tag==ShellZoomInTag ? @selector(zoomIn:) : @selector(zoomOut:) to:nil from:sender];
    [self updateZoomRow];
}
-(void)zoomRowFullScreen:(id)sender {
    [self.dropdown removeFromSuperview];
    [self.window toggleFullScreen:sender];
}
@end
