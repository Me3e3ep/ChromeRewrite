// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/appearance.m -o /tmp/shell-appearance
// Renders the window and its panels offscreen in the light and dark
// appearances, set on NSApp and on the window only. Synthetic data only.
// Set SHELL_PREVIEW_DIR to also write appearance-*.png previews.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>

@interface FixtureWindow : NSWindow
@end
@implementation FixtureWindow
-(BOOL)isKeyWindow { return YES; }
@end
static void spin(double seconds) {
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
static NSBitmapImageRep *render(NSView *view) {
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return rep;
}
// Sample in view points from the top-left, as screenshots read.
// AppKit writes sRGB component values but tags the bitmap with the display's
// profile, so read the stored components rather than converting them.
static NSColor *sample(NSBitmapImageRep *rep, NSView *view, CGFloat x, CGFloat y) {
    CGFloat scale=rep.pixelsWide/NSWidth(view.bounds);
    NSUInteger px[5]={0,0,0,255,0};
    [rep getPixel:px atX:(NSInteger)(x*scale) y:(NSInteger)(y*scale)];
    CGFloat max=(1<<rep.bitsPerSample)-1;
    CGFloat alpha=rep.hasAlpha ? px[3]/max : 1;
    // Unpremultiply is unnecessary for opaque samples; transparent ones read as black.
    return [NSColor colorWithSRGBRed:px[0]/max green:px[1]/max blue:px[2]/max alpha:alpha];
}
static CGFloat luma(NSColor *c) {
    c=[c colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return 0.2126*c.redComponent+0.7152*c.greenComponent+0.0722*c.blueComponent;
}
static BOOL near(NSColor *a, NSColor *b) {
    a=[a colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; b=[b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return fabs(a.redComponent-b.redComponent)<0.025 && fabs(a.greenComponent-b.greenComponent)<0.025 &&
        fabs(a.blueComponent-b.blueComponent)<0.025;
}
static void expectColor(NSColor *got, ThemeColorName name, BOOL dark, const char *what) {
    NSColor *want=ThemeResolved(name,[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]);
    if (!near(got,want)) {
        fprintf(stderr,"%s (%s): got %.3f %.3f %.3f want %.3f %.3f %.3f\n",what,dark ? "dark" : "light",
            got.redComponent,got.greenComponent,got.blueComponent,want.redComponent,want.greenComponent,want.blueComponent);
        assert(0);
    }
}
// A panel matches its window when its background sits on the same side of mid-gray.
static void expectSide(NSColor *got, BOOL dark, const char *what) {
    CGFloat l=luma(got);
    if (dark ? l>0.3 : l<0.8) { fprintf(stderr,"%s (%s): luma %.3f\n",what,dark ? "dark" : "light",l); assert(0); }
}
static NSString *previewDir;
static void save(NSBitmapImageRep *rep, NSString *name, BOOL dark) {
    if (!previewDir) return;
    NSString *file=[NSString stringWithFormat:@"appearance-%@-%@.png",name,dark ? @"dark" : @"light"];
    assert([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[previewDir stringByAppendingPathComponent:file] atomically:YES]);
}
static CGColorRef layerColor(NSView *view) { return view.layer.backgroundColor; }
// Draws one image instance in an appearance and returns its center color,
// unpremultiplied. Drawing the same instance twice catches cached renders.
static NSColor *imageCenter(NSImage *image, NSAppearance *look) {
    NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:24 pixelsHigh:24
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [look performAsCurrentDrawingAppearance:^{
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [image drawInRect:NSMakeRect(0,0,24,24)];
        [NSGraphicsContext restoreGraphicsState];
    }];
    NSUInteger px[4]={0};
    [rep getPixel:px atX:12 y:12];
    CGFloat a=px[3]/255.0;
    if (a<=0) return [NSColor colorWithSRGBRed:0 green:0 blue:0 alpha:0];
    return [NSColor colorWithSRGBRed:px[0]/255.0/a green:px[1]/255.0/a blue:px[2]/255.0/a alpha:a];
}
static BOOL cgNear(CGColorRef c, ThemeColorName name, BOOL dark) {
    NSColor *got=[NSColor colorWithCGColor:c];
    return near(got,ThemeResolved(name,[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]));
}

static void checkWindow(BOOL dark, BOOL viaWindow) {
    NSAppearance *look=[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    NSAppearance *other=[NSAppearance appearanceNamed:dark ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    // Either the app follows the system (NSApp), or only this window differs.
    NSApp.appearance=viaWindow ? other : look;
    NSWindow *window=[[FixtureWindow alloc] initWithContentRect:NSMakeRect(80,80,800,640)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;
    if (viaWindow) window.appearance=look;
    ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds];
    window.contentView=shell;
    [window orderFront:nil];
    assert(ThemeIsDark(shell.effectiveAppearance)==dark);
    [shell apply:@[@"S",@"1",@"2",
        [NSString stringWithFormat:@"1|%@|%@|%@|%@|g1|0",encode(@"Reading"),encode(@"https://example.test/notes"),encode(@"Study"),encode(@"blue")],
        [NSString stringWithFormat:@"2|%@|%@||",encode(@"Syllabus"),encode(@"https://course.example.test/")],
        [NSString stringWithFormat:@"3|%@|%@||",encode(@"Slides"),encode(@"https://slides.example.test/")]]];
    shell.bookmarkNodes=@[@{@"title":@"Course notes",@"url":@"https://notes.example.test/"},@{@"title":@"Week 1",@"children":@[]}];
    NSView *page=[[NSView alloc] initWithFrame:shell.content.bounds];
    [shell.content addSubview:page];
    [window makeFirstResponder:shell];
    [shell layoutSubtreeIfNeeded];

    // Toolbar and strip resolve from the theme. Sampled away from tabs and controls.
    NSBitmapImageRep *rep=render(shell);
    CGFloat w=NSWidth(shell.bounds);
    expectColor(sample(rep,shell,60,4),ThemeFrame,dark,"tab strip");
    expectColor(sample(rep,shell,w/2,104),ThemeToolbar,dark,"toolbar");
    expectColor(sample(rep,shell,NSMidX(shell.addressPill)+40,40+NSHeight(shell.addressPill)-6),ThemeOmnibox,dark,"address pill");
    if (dark) {
        // Not the old near-black strip.
        NSColor *strip=sample(rep,shell,60,4);
        assert(strip.redComponent>0.08);
    }
    // Inactive titles are dimmer than the active title, in both appearances.
    NSColor *activeTitle=ThemeResolved(ThemeTitleActive,look), *inactiveTitle=ThemeResolved(ThemeTitleInactive,look);
    NSColor *frame=ThemeResolved(ThemeFrame,look);
    assert(fabs(luma(activeTitle)-luma(frame))>fabs(luma(inactiveTitle)-luma(frame)));
    for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:TabButton.class]) assert(ThemeIsDark(v.effectiveAppearance)==dark);
    save(rep,@"window",dark);

    // New-tab page: background and search box match the window.
    NSView *ntp=ShellCreateNewTabView();
    ntp.frame=shell.content.bounds; [page addSubview:ntp];
    rep=render(shell);
    expectColor(sample(rep,shell,20,200),ThemeToolbar,dark,"new tab page");
    NSRect search=[(NewTabView *)ntp searchRect];
    NSRect inShell=[ntp convertRect:search toView:nil];
    expectColor(sample(rep,shell,NSMidX(inShell),NSHeight(shell.bounds)-NSMidY(inShell)),ThemeNewTabSearch,dark,"new tab search box");
    NSTextField *ntpField=[ntp viewWithTag:1];
    // The box is white in Dark too, so its caret must stay dark.
    assert(!ThemeIsDark(ntpField.effectiveAppearance));
    save(rep,@"newtab",dark);
    [ntp removeFromSuperview];

    // Find bar.
    [shell showFind];
    assert(cgNear(layerColor(shell.findBar),ThemePopup,dark));
    assert(ThemeIsDark(shell.findField.effectiveAppearance)==dark);
    rep=render(shell.findBar);
    expectSide(sample(rep,shell.findBar,NSWidth(shell.findBar.bounds)-110,4),dark,"find bar");
    save(render(shell),@"find",dark);
    [shell closeFind];

    // Address suggestions.
    shell.suggestions=@[@{@"url":@"example",@"kind":@"search",@"label":@"example – Google Search"},
                        @{@"url":@"https://example.test/notes",@"kind":@"history",@"label":@"Reading — https://example.test/notes"}];
    shell.suggestionIndex=0;
    [shell drawSuggestions];
    assert(cgNear(layerColor(shell.suggestionPanel),ThemePopup,dark));
    expectSide(sample(render(shell.suggestionPanel),shell.suggestionPanel,NSWidth(shell.suggestionPanel.bounds)/2,2),dark,"suggestions");
    save(render(shell),@"suggestions",dark);

    // Live switch: the suggestion panel's layer color follows the new appearance.
    window.appearance=other;
    spin(0.05);
    assert(cgNear(layerColor(shell.suggestionPanel),ThemePopup,!dark));
    rep=render(shell);
    expectColor(sample(rep,shell,60,4),ThemeFrame,!dark,"tab strip after switch");
    window.appearance=look;
    spin(0.05);
    assert(cgNear(layerColor(shell.suggestionPanel),ThemePopup,dark));
    [shell hideSuggestions];

    // Dropdown menu (tab groups).
    DropdownAnchor *groups=[shell viewWithTag:35];
    [shell displayDropdown:shell.tabGroupsMenu anchor:groups];
    ToolbarDropdown *menu=shell.dropdown;
    assert(menu && ThemeIsDark(menu.effectiveAppearance)==dark);
    assert(menu.layer.borderWidth==1 && cgNear(menu.layer.borderColor,ThemePopupEdge,dark));
    rep=render(menu);
    expectColor(sample(rep,menu,NSWidth(menu.bounds)/2,3),ThemeMenu,dark,"dropdown");
    save(render(shell),@"dropdown",dark);
    [menu removeFromSuperview];

    // Hover card: a separate panel that must follow this window, not the app.
    TabButton *second=nil;
    for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:TabButton.class] && [((TabButton *)v).tid isEqual:@"2"]) second=(TabButton *)v;
    assert(second);
    second.hovered=YES; [shell queueHover:second]; spin(0.8);
    assert(shell.hoverPanel);
    NSView *card=shell.hoverPanel.contentView;
    assert(ThemeIsDark(card.effectiveAppearance)==dark);
    assert(cgNear(layerColor(card),ThemePopup,dark));
    save(render(card),@"hovercard",dark);
    second.hovered=NO; [shell dismissHover];

    // Tab Search popover.
    [shell searchTabs:shell.tabSearch];
    spin(0.1);
    TabSearchController *tabs=shell.tabSearchController;
    assert(tabs.popover.shown);
    NSView *body=tabs.popover.contentViewController.view;
    assert(ThemeIsDark(body.effectiveAppearance)==dark);
    // The open popover follows a live switch of its window.
    window.appearance=other; spin(0.05);
    assert(ThemeIsDark(body.effectiveAppearance)==!dark);
    window.appearance=look; spin(0.05);
    assert(ThemeIsDark(body.effectiveAppearance)==dark);
    rep=render(body);
    expectColor(sample(rep,body,4,NSHeight(body.bounds)-4),ThemePopup,dark,"tab search");
    save(rep,@"tabsearch",dark);
    [tabs dismiss];

    // Downloads list inside a popover anchored on the toolbar button.
    DownloadList *list=[DownloadList new];
    list.items=@[];
    NSPopover *popover=[NSPopover new];
    popover.contentViewController=list;
    popover.contentSize=list.preferredContentSize.width ? list.preferredContentSize : list.view.frame.size;
    NSButton *downloads=[shell viewWithTag:33];
    [popover showRelativeToRect:downloads.bounds ofView:downloads preferredEdge:NSRectEdgeMinY];
    spin(0.1);
    assert(ThemeIsDark(list.view.effectiveAppearance)==dark);
    rep=render(list.view);
    expectColor(sample(rep,list.view,6,6),ThemePopup,dark,"downloads");
    save(rep,@"downloads",dark);
    [popover close];

    [window close];
}

static void checkLibrary(BOOL dark) {
    NSApp.appearance=[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    // Library windows use standard controls and no fixed appearance.
    NSWindow *clear=LibraryShowClearData();
    assert(clear);
    assert(clear.appearance==nil);
    assert(ThemeIsDark(clear.effectiveAppearance)==dark);
    NSView *content=clear.contentView;
    for (NSView *v in content.subviews) assert(v.appearance==nil);
    [clear close];
}

int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    previewDir=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
    // Every name resolves differently per appearance, except in the new-tab
    // search box, which is white in both.
    NSAppearance *aqua=[NSAppearance appearanceNamed:NSAppearanceNameAqua], *darkAqua=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    for (NSInteger i=0;i<ThemeColorCount;i++) {
        ThemeColorName n=(ThemeColorName)i;
        BOOL box=n==ThemeNewTabSearch || n==ThemeNewTabText || n==ThemeNewTabHint;
        assert((ThemeTable[n].light==ThemeTable[n].dark)==box);
        // The dynamic color resolves to the table entry in each appearance.
        __block NSColor *resolved;
        [darkAqua performAsCurrentDrawingAppearance:^{ resolved=[ThemeColor(n) colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; }];
        assert(near(resolved,ThemeResolved(n,darkAqua)));
        [aqua performAsCurrentDrawingAppearance:^{ resolved=[ThemeColor(n) colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; }];
        assert(near(resolved,ThemeResolved(n,aqua)));
    }
    // Chrome grayscale values for the main surfaces.
    assert(ThemeTable[ThemeFrame].dark==0x1F2020FF && ThemeTable[ThemeToolbar].dark==0x3C3C3CFF);
    assert(ThemeTable[ThemeFrame].light==0xE3E3E3FF && ThemeTable[ThemeToolbar].light==0xFFFFFFFF);
    // Group labels keep their contrast on both palettes.
    for (NSString *name in @[@"blue",@"red",@"green",@"yellow",@"purple",@"orange",@"pink",@"cyan",@"gray"]) {
        for (NSAppearance *look in @[aqua,darkAqua]) {
            __block CGFloat fill, text;
            [look performAsCurrentDrawingAppearance:^{
                NSColor *bg=ThemeGroupColor(name);
                fill=luma(bg); text=luma(ThemeTextOn(bg));
            }];
            assert(fabs(fill-text)>0.3);
        }
    }
    {
        // Cached images: the full-screen minimize dot and a group swatch in the
        // tab-groups dropdown must redraw in each appearance.
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,800,500) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed=NO;
        ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds];
        window.contentView=shell;
        [shell apply:@[@"S",@"1",@"1",[NSString stringWithFormat:@"1|%@|%@|%@|%@|g1|0",encode(@"Reading"),encode(@"https://example.test/"),encode(@"Study"),encode(@"blue")]]];
        NSImage *dot=shell.fullscreenButtons[1].image;
        // A fresh bitmap per draw bypasses NSImage caching, so guard the cache mode too.
        assert(dot.cacheMode==NSImageCacheNever);
        NSColor *dotLight=imageCenter(dot,aqua), *dotDark=imageCenter(dot,darkAqua), *dotAgain=imageCenter(dot,aqua);
        assert(luma(dotLight)<0.3 && luma(dotDark)>0.7 && near(dotLight,dotAgain));
        assert(dotLight.alphaComponent<0.6);
        NSImage *swatch=nil;
        for (NSMenuItem *item in shell.tabGroupsMenu.itemArray) if (item.submenu) swatch=item.image;
        assert(swatch && swatch.cacheMode==NSImageCacheNever);
        NSColor *blueLight=imageCenter(swatch,aqua), *blueDark=imageCenter(swatch,darkAqua);
        assert(near(blueLight,ThemeHex(0x1A73E8FF)) && near(blueDark,ThemeHex(0x8AB4F8FF)));
        assert(near(imageCenter(swatch,aqua),blueLight));
        [window close];
    }
    for (NSNumber *dark in @[@NO,@YES]) {
        checkWindow(dark.boolValue,NO);
        checkWindow(dark.boolValue,YES);
        checkLibrary(dark.boolValue);
    }
    puts("appearance ok");
 }
 return 0;
}
