// clang -fobjc-arc -fblocks -framework AppKit -framework WebKit -framework PDFKit crates/shell/tests/native/dark_mode.m -o /tmp/shell-dark-mode
// The View → Appearance choice: System, Light and Dark. Switches through the
// real menu items while the window, its panels, Tab Search, the Library,
// an alert, the new-tab and error pages, WebKit and PDFKit are open, and
// checks the choice persists and is restored. The store is an in-memory
// dictionary, so no preferences file is written, even on failure. Uses
// synthetic data only. The system appearance is never changed: the switches
// start from the mode opposite it, and native.rs also runs this with
// -NSRequiresAquaSystemAppearance YES so System resolves to Light.
// Set SHELL_PREVIEW_DIR to also write dark-mode-*.png previews.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#import "../../native/MainMenu.h"
#import <WebKit/WebKit.h>
#import "../../../../app/native/ErrorPage.h"
#import "../../../../app/native/SiteInfo.h"
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>
#include <assert.h>

@interface FixtureWindow : NSWindow
@end
@implementation FixtureWindow
-(BOOL)isKeyWindow { return YES; }
@end
@interface StubHost : NSObject <ShellMenuHost>
@end
@implementation StubHost
-(void)diagnostics:(id)s {}
-(void)toggleQuitWarning:(id)s {}
-(void)newTabFromMenu:(id)s {}
-(void)newWindow:(id)s {}
-(void)reopenClosedTab:(id)s {}
-(void)openPDF:(id)s {}
-(void)openLocation:(id)s {}
-(void)closeTabOrWindow:(id)s {}
-(void)importBookmarks:(id)s {}
-(void)prompt:(NSMenuItem *)s {}
-(void)saveSession:(id)s {}
-(void)restoreSession:(id)s {}
-(void)showHistory:(id)s {}
-(void)clearBrowsingData:(id)s {}
-(void)bookmark:(id)s {}
-(void)bookmarkManager:(id)s {}
@end

static void spin(double seconds) {
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
static void waitFor(BOOL (^condition)(void)) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:10];
    while (!condition() && deadline.timeIntervalSinceNow>0) spin(0.05);
    assert(condition());
}
static NSBitmapImageRep *render(NSView *view) {
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return rep;
}
// View points from the top-left. Reads stored sRGB components, as appearance.m does.
static NSColor *sample(NSBitmapImageRep *rep, NSView *view, CGFloat x, CGFloat y) {
    CGFloat scale=rep.pixelsWide/NSWidth(view.bounds);
    NSUInteger px[5]={0,0,0,255,0};
    [rep getPixel:px atX:(NSInteger)(x*scale) y:(NSInteger)(y*scale)];
    CGFloat max=(1<<rep.bitsPerSample)-1;
    return [NSColor colorWithSRGBRed:px[0]/max green:px[1]/max blue:px[2]/max alpha:rep.hasAlpha ? px[3]/max : 1];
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
static NSAppearance *lookFor(BOOL dark) {
    return [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
}
static void expectColor(NSColor *got, ThemeColorName name, BOOL dark, const char *what) {
    NSColor *want=ThemeResolved(name,lookFor(dark));
    if (!near(got,want)) {
        got=[got colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        fprintf(stderr,"%s (%s): got %.3f %.3f %.3f want %.3f %.3f %.3f\n",what,dark ? "dark" : "light",
            got.redComponent,got.greenComponent,got.blueComponent,want.redComponent,want.greenComponent,want.blueComponent);
        assert(0);
    }
}
static BOOL cgNear(CGColorRef c, ThemeColorName name, BOOL dark) {
    return c && near([NSColor colorWithCGColor:c],ThemeResolved(name,lookFor(dark)));
}
// Counts drawRect: calls per class, to prove a switch repaints drawn views
// instead of leaving their last render on screen.
static NSCountedSet<NSString *> *draws;
static void countDraws(Class cls) {
    unsigned n=0; BOOL own=NO;
    Method *list=class_copyMethodList(cls,&n);
    for (unsigned i=0;i<n;i++) if (method_getName(list[i])==@selector(drawRect:)) own=YES;
    free(list);
    assert(own);
    Method m=class_getInstanceMethod(cls,@selector(drawRect:));
    void (*old)(id,SEL,NSRect)=(void (*)(id,SEL,NSRect))method_getImplementation(m);
    NSString *name=NSStringFromClass(cls);
    method_setImplementation(m,imp_implementationWithBlock(^(id view, NSRect dirty) {
        [draws addObject:name];
        old(view,@selector(drawRect:),dirty);
    }));
}
static NSString *previewDir;
static void save(NSBitmapImageRep *rep, NSString *name) {
    if (!previewDir) return;
    NSString *file=[NSString stringWithFormat:@"dark-mode-%@.png",name];
    assert([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[previewDir stringByAppendingPathComponent:file] atomically:YES]);
}

static NSMenu *appearanceMenu(void) {
    NSMenu *view=[NSApp.mainMenu itemWithTitle:@"View"].submenu;
    assert(view);
    NSMenuItem *root=[view itemWithTitle:@"Appearance"];
    assert(root && root.submenu);
    return root.submenu;
}
// Validates every item the way AppKit does before showing the menu.
static void validate(NSMenu *menu) {
    for (NSMenuItem *item in menu.itemArray) {
        id target=item.target ?: [NSApp targetForAction:item.action];
        if ([target respondsToSelector:@selector(validateMenuItem:)]) item.enabled=[target validateMenuItem:item];
    }
}
// Exactly one item is checked: the one for `mode`.
static void expectChecked(ShellAppearanceMode mode) {
    NSMenu *menu=appearanceMenu();
    validate(menu);
    for (NSMenuItem *item in menu.itemArray) {
        assert(item.enabled);
        assert(item.state==(item.tag==mode ? NSControlStateValueOn : NSControlStateValueOff));
    }
}
// Chooses through the menu as a click does.
static void choose(ShellAppearanceMode mode) {
    NSMenu *menu=appearanceMenu();
    NSInteger index=[menu indexOfItemWithTag:mode];
    assert(index>=0);
    [menu performActionForItemAtIndex:index];
    spin(0.05);
}

static BOOL prefersDark(WKWebView *web) {
    __block id result=nil;
    [web evaluateJavaScript:@"matchMedia('(prefers-color-scheme: dark)').matches" completionHandler:^(id value, NSError *error) {
        assert(!error);
        result=value ?: @NO;
    }];
    waitFor(^BOOL{ return result!=nil; });
    return [result boolValue];
}

// Everything that is open while the setting changes.
@interface Surfaces : NSObject
@property NSWindow *window;
@property ShellView *shell;
@property NSView *ntp;
@property ErrorPage *error;
@property TabButton *loadingTab;
@property NSWindow *library;
@property NSWindow *webWindow;
@property WKWebView *web;
@property NSWindow *pdfWindow;
@property PDFView *pdf;
@property NSWindow *siteWindow;
@property SiteInfo *site;
@end
@implementation Surfaces
@end

static Surfaces *openSurfaces(void) {
    Surfaces *s=[Surfaces new];
    s.window=[[FixtureWindow alloc] initWithContentRect:NSMakeRect(80,80,900,640)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    s.window.releasedWhenClosed=NO;
    s.shell=[[ShellView alloc] initWithFrame:s.window.contentView.bounds];
    s.window.contentView=s.shell;
    [s.window orderFront:nil];
    // A grouped tab, a loading tab and an audible tab: the throbber and the
    // speaker glyph live in the strip.
    [s.shell apply:@[@"S",@"1",@"1",
        [NSString stringWithFormat:@"1|%@|%@|%@|%@|g1|0|n",encode(@"Reading"),encode(@"https://example.test/notes"),encode(@"Study"),encode(@"blue")],
        [NSString stringWithFormat:@"2|%@|%@||||0|l",encode(@"Syllabus"),encode(@"https://course.example.test/")],
        [NSString stringWithFormat:@"3|%@|%@||||0|na",encode(@"Lecture"),encode(@"https://video.example.test/")]]];
    s.shell.bookmarkNodes=@[@{@"title":@"Course notes",@"url":@"https://notes.example.test/"}];
    for (NSView *v in s.shell.strip.subviews)
        if ([v isKindOfClass:TabButton.class] && [((TabButton *)v).tid isEqual:@"2"]) s.loadingTab=(TabButton *)v;
    assert(s.loadingTab && s.loadingTab.throbber);
    [s.window makeFirstResponder:s.shell];
    // New-tab page in the content area, and an error page above it.
    s.ntp=ShellCreateNewTabView();
    s.ntp.frame=s.shell.content.bounds;
    [s.shell.content addSubview:s.ntp];
    [s.shell layoutSubtreeIfNeeded];
    // Find bar and the Tab Search popover.
    [s.shell showFind];
    [s.shell searchTabs:s.shell.tabSearch];
    spin(0.1);
    assert(s.shell.tabSearchController.popover.shown);
    // Address suggestions. Opening Tab Search hides them, so draw them after.
    s.shell.suggestions=@[@{@"url":@"example",@"kind":@"search",@"label":@"example – Google Search"}];
    s.shell.suggestionIndex=0;
    [s.shell drawSuggestions];
    assert(s.shell.suggestionPanel.superview);
    // A Library window.
    s.library=LibraryShowClearData();
    assert(s.library);
    // A web page and a PDF in their own windows.
    s.webWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,400,300) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    s.webWindow.releasedWhenClosed=NO;
    WKWebViewConfiguration *config=[WKWebViewConfiguration new];
    config.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
    s.web=[[WKWebView alloc] initWithFrame:s.webWindow.contentView.bounds configuration:config];
    s.webWindow.contentView=s.web;
    [s.webWindow orderFront:nil];
    __block BOOL loaded=NO;
    [s.web loadHTMLString:@"<!doctype html><meta name=color-scheme content='light dark'><p>Example</p>" baseURL:nil];
    waitFor(^BOOL{ if (!s.web.loading) loaded=YES; return loaded; });
    // Site info, whose outline buttons hold resolved layer colors.
    s.site=[SiteInfo new];
    s.site.web=s.web; s.site.heading=@"example.test"; s.site.pageTitle=@"Example";
    s.siteWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,320,444) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    s.siteWindow.releasedWhenClosed=NO;
    s.siteWindow.contentView=s.site.view;
    [s.site settings:nil];
    [s.siteWindow orderFront:nil];
    s.pdfWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,400,500) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    s.pdfWindow.releasedWhenClosed=NO;
    s.pdf=[[PDFView alloc] initWithFrame:s.pdfWindow.contentView.bounds];
    PDFDocument *doc=[PDFDocument new];
    [doc insertPage:[PDFPage new] atIndex:0];
    s.pdf.document=doc;
    s.pdf.autoScales=NO; s.pdf.scaleFactor=0.25;
    s.pdfWindow.contentView=s.pdf;
    [s.pdfWindow orderFront:nil];
    spin(0.1);
    return s;
}

// Site info outline buttons whose border is not the accent for `dark`.
static NSUInteger staleOutlines(NSView *root, BOOL dark, NSUInteger *count) {
    NSUInteger stale=0;
    for (NSView *v in root.subviews) {
        if ([v.identifier isEqual:@"outline"]) { (*count)++; if (!cgNear(v.layer.borderColor,ThemeAccent,dark)) stale++; }
        stale+=staleOutlines(v,dark,count);
    }
    return stale;
}
// Everything open now shows `dark`. `invalidated` also requires the drawn
// views to have been marked for redraw by the switch itself.
static void expectSurfaces(Surfaces *s, BOOL dark, BOOL invalidated) {
    ShellView *shell=s.shell;
    if (invalidated) {
        // Counted since the switch. displayIfNeeded repaints only views
        // that were marked, so a stale view shows up here as zero.
        [s.window displayIfNeeded];
        for (NSString *name in @[@"ShellView",@"TabButton",@"GroupButton",@"TabThrobber",@"NewTabView",@"ErrorPage"]) {
            if ([draws countForObject:name]==0) { fprintf(stderr,"%s did not redraw\n",name.UTF8String); assert(0); }
        }
    }
    assert(ThemeIsDark(shell.effectiveAppearance)==dark);
    NSBitmapImageRep *rep=render(shell);
    CGFloat w=NSWidth(shell.bounds);
    expectColor(sample(rep,shell,w-60,4),ThemeFrame,dark,"tab strip");
    expectColor(sample(rep,shell,4,46),ThemeToolbar,dark,"toolbar");
    expectColor(sample(rep,shell,20,300),ThemeToolbar,dark,"new tab page");
    // Layer colors refreshed in place.
    assert(cgNear(shell.findBar.layer.backgroundColor,ThemePopup,dark));
    assert(cgNear(shell.suggestionPanel.layer.backgroundColor,ThemePopup,dark));
    // Tab Search follows without reopening.
    NSView *body=shell.tabSearchController.popover.contentViewController.view;
    assert(ThemeIsDark(body.effectiveAppearance)==dark);
    expectColor(sample(render(body),body,4,NSHeight(body.bounds)-4),ThemePopup,dark,"tab search");
    // The error page and its layer-backed button.
    assert(ThemeIsDark(s.error.effectiveAppearance)==dark);
    assert(cgNear(s.error.reloadButton.layer.backgroundColor,ThemeAccent,dark));
    expectColor(sample(render(s.error),s.error,10,10),ThemeToolbar,dark,"error page");
    // Separate windows.
    assert(ThemeIsDark(s.library.effectiveAppearance)==dark);
    // Alerts are built when needed, so one built now matches. (An alert built
    // earlier and never shown keeps a stale vibrant appearance until it runs.)
    NSAlert *alert=[NSAlert new];
    alert.messageText=@"Example";
    [alert layout];
    assert(ThemeIsDark(alert.window.effectiveAppearance)==dark);
    assert(ThemeIsDark(s.webWindow.effectiveAppearance)==dark);
    // Pages see the chosen appearance through prefers-color-scheme.
    assert(prefersDark(s.web)==dark);
    assert(ThemeIsDark(s.pdf.effectiveAppearance)==dark);
    // Site info and its outline buttons, which hold resolved layer colors.
    // AppKit still reports the old appearance for descendants while the card
    // is told of the change, so the card resolves them from its own.
    assert(ThemeIsDark(s.site.view.effectiveAppearance)==dark);
    NSUInteger outlines=0;
    assert(staleOutlines(s.site.view,dark,&outlines)==0 && outlines==2);
}

// A drawing of the installed View menu with its Appearance submenu open,
// made from the live menu model and its validated check marks. AppKit cannot
// render a real menu offscreen, so this is a sketch in system menu colors,
// not a screenshot.
@interface MenuSketch : NSView
@end
@implementation MenuSketch
-(BOOL)isFlipped { return YES; }
static void sketchMenu(NSMenu *menu, NSRect frame, NSString *open) {
    NSBezierPath *panel=[NSBezierPath bezierPathWithRoundedRect:frame xRadius:8 yRadius:8];
    [NSColor.windowBackgroundColor setFill]; [panel fill];
    [NSColor.separatorColor setStroke]; [panel stroke];
    CGFloat y=NSMinY(frame)+6;
    NSDictionary *text=@{NSFontAttributeName:[NSFont menuFontOfSize:13],NSForegroundColorAttributeName:NSColor.labelColor};
    NSDictionary *key=@{NSFontAttributeName:[NSFont menuFontOfSize:13],NSForegroundColorAttributeName:NSColor.secondaryLabelColor};
    for (NSMenuItem *item in menu.itemArray) {
        if (item.separatorItem) {
            [NSColor.separatorColor setFill];
            [[NSBezierPath bezierPathWithRect:NSMakeRect(NSMinX(frame)+10,y+5,NSWidth(frame)-20,1)] fill];
            y+=11; continue;
        }
        NSRect row=NSMakeRect(NSMinX(frame)+5,y,NSWidth(frame)-10,22);
        BOOL highlighted=[item.title isEqual:open];
        if (highlighted) {
            [NSColor.selectedContentBackgroundColor setFill];
            [[NSBezierPath bezierPathWithRoundedRect:row xRadius:4 yRadius:4] fill];
        }
        NSMutableDictionary *style=text.mutableCopy;
        if (highlighted) style[NSForegroundColorAttributeName]=NSColor.alternateSelectedControlTextColor;
        if (item.state==NSControlStateValueOn) [@"✓" drawAtPoint:NSMakePoint(NSMinX(row)+6,y+2) withAttributes:style];
        [item.title drawAtPoint:NSMakePoint(NSMinX(row)+22,y+2) withAttributes:style];
        NSString *right=item.submenu ? @"›" : @"";
        if (item.keyEquivalent.length) {
            NSMutableString *k=[NSMutableString string];
            NSEventModifierFlags m=item.keyEquivalentModifierMask;
            if (m & NSEventModifierFlagControl) [k appendString:@"⌃"];
            if (m & NSEventModifierFlagOption) [k appendString:@"⌥"];
            if (m & NSEventModifierFlagShift) [k appendString:@"⇧"];
            if (m & NSEventModifierFlagCommand) [k appendString:@"⌘"];
            [k appendString:item.keyEquivalent.uppercaseString];
            right=k;
        }
        NSSize size=[right sizeWithAttributes:key];
        [right drawAtPoint:NSMakePoint(NSMaxX(row)-10-size.width,y+2) withAttributes:highlighted ? style : key];
        y+=22;
    }
}
-(void)drawRect:(NSRect)dirty {
    [NSColor.windowBackgroundColor setFill]; NSRectFill(self.bounds);
    NSMenu *view=[NSApp.mainMenu itemWithTitle:@"View"].submenu;
    validate(view); validate(appearanceMenu());
    NSDictionary *bar=@{NSFontAttributeName:[NSFont menuBarFontOfSize:13],NSForegroundColorAttributeName:NSColor.labelColor};
    [NSColor.controlBackgroundColor setFill]; NSRectFill(NSMakeRect(0,0,NSWidth(self.bounds),24));
    [NSColor.selectedContentBackgroundColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(12,2,48,20) xRadius:4 yRadius:4] fill];
    [@"View" drawAtPoint:NSMakePoint(20,4) withAttributes:@{NSFontAttributeName:bar[NSFontAttributeName],NSForegroundColorAttributeName:NSColor.alternateSelectedControlTextColor}];
    CGFloat height=12;
    for (NSMenuItem *item in view.itemArray) height+=item.separatorItem ? 11 : 22;
    NSRect left=NSMakeRect(12,26,280,height);
    sketchMenu(view,left,@"Appearance");
    CGFloat rowY=26+6;
    for (NSMenuItem *item in view.itemArray) { if ([item.title isEqual:@"Appearance"]) break; rowY+=item.separatorItem ? 11 : 22; }
    sketchMenu(appearanceMenu(),NSMakeRect(NSMaxX(left)-4,rowY-6,150,12+3*22),nil);
}
@end
static NSBitmapImageRep *menuPreview(void) {
    MenuSketch *sketch=[[MenuSketch alloc] initWithFrame:NSMakeRect(0,0,470,280)];
    sketch.appearance=NSApp.effectiveAppearance;
    return render(sketch);
}

int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    previewDir=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
    draws=[NSCountedSet new];
    for (Class cls in @[ShellView.class,TabButton.class,GroupButton.class,TabThrobber.class,NewTabView.class,ErrorPage.class]) countDraws(cls);
    // Stands in for the user defaults; the app passes NSUserDefaults.
    NSMutableDictionary *defaults=[NSMutableDictionary dictionary];
    ShellAppearanceSetStore(defaults);
    StubHost *host=[StubHost new];

    // Default: System, which leaves NSApp following macOS.
    NSApp.appearance=nil;
    ShellAppearanceRestore();
    ShellInstallMainMenu(host,NULL,NULL);
    assert(ShellAppearanceCurrent()==ShellAppearanceSystem && NSApp.appearance==nil);
    NSMenu *menu=appearanceMenu();
    assert(menu.numberOfItems==3);
    NSArray *titles=@[@"System",@"Light",@"Dark"];
    for (NSInteger i=0;i<3;i++) {
        NSMenuItem *item=menu.itemArray[i];
        assert([item.title isEqual:titles[i]] && item.tag==i && item.target==ShellAppearanceMenu.shared);
        assert(item.action==@selector(chooseAppearance:) && item.keyEquivalent.length==0);
    }
    expectChecked(ShellAppearanceSystem);
    BOOL systemDark=ThemeIsDark(NSApp.effectiveAppearance);

    Surfaces *s=openSurfaces();
    s.error=ErrorPageForFailure([NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotFindHost userInfo:nil],
                                [NSURL URLWithString:@"https://missing.example.test/"]);
    s.error.frame=NSMakeRect(0,0,NSWidth(s.shell.content.bounds),200);
    [s.shell.content addSubview:s.error];
    [s.error layoutSubtreeIfNeeded];
    expectSurfaces(s,systemDark,NO);
    // Hover card: a child panel that takes the window's appearance when shown.
    TabButton *hover=s.loadingTab;
    hover.hovered=YES; [s.shell queueHover:hover]; spin(0.8);
    assert(s.shell.hoverPanel);
    hover.hovered=NO;

    // Each mode applies live to everything already open, in both directions.
    // Start from the mode opposite this Mac's own setting, so that every switch
    // below changes the effective appearance and must repaint; choosing the
    // mode the system already shows changes nothing on screen.
    ShellAppearanceMode away=systemDark ? ShellAppearanceLight : ShellAppearanceDark;
    ShellAppearanceMode back=systemDark ? ShellAppearanceDark : ShellAppearanceLight;
    ShellAppearanceMode order[]={away,back,away};
    for (int i=0;i<3;i++) {
        ShellAppearanceMode mode=order[i];
        BOOL dark=mode==ShellAppearanceDark;
        assert(ThemeIsDark(s.shell.effectiveAppearance)!=dark);
        // Nothing is pending before the switch.
        [s.window displayIfNeeded];
        [draws removeAllObjects];
        [s.window displayIfNeeded];
        assert(![draws containsObject:@"NewTabView"] && ![draws containsObject:@"ErrorPage"] && ![draws containsObject:@"GroupButton"]);
        [draws removeAllObjects];
        NSMenu *m=appearanceMenu();
        [m performActionForItemAtIndex:[m indexOfItemWithTag:mode]];
        assert([NSApp.appearance.name isEqualToString:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]);
        assert(ShellAppearanceCurrent()==mode);
        assert([defaults[ShellAppearanceDefaultsKey] isEqual:dark ? @"dark" : @"light"]);
        expectChecked(mode);
        // AppKit delivers the change to views on the next pass of the run loop.
        spin(0.05);
        expectSurfaces(s,dark,YES);
        // The hover card is dismissed rather than left in the old appearance.
        assert(!s.shell.hoverPanel);
        // A dropdown opened now matches, and its edge follows the next switch.
        if (i==1) {
            DropdownAnchor *groups=[s.shell viewWithTag:35];
            [s.shell displayDropdown:s.shell.tabGroupsMenu anchor:groups];
            assert(s.shell.dropdown && cgNear(s.shell.dropdown.layer.borderColor,ThemePopupEdge,dark));
            // Opening the dropdown hid the suggestions; bring them back.
            s.shell.suggestions=@[@{@"url":@"example",@"kind":@"search",@"label":@"example – Google Search"}];
            [s.shell drawSuggestions];
            assert(s.shell.suggestionPanel.superview);
        }
        if (i==2) {
            // The hairline survives the scroll view's own redraw.
            [s.window displayIfNeeded];
            assert(s.shell.dropdown && s.shell.dropdown.layer.borderWidth==1);
            assert(cgNear(s.shell.dropdown.layer.borderColor,ThemePopupEdge,dark));
            [s.shell.dropdown removeFromSuperview];
        }
    }

    // PDFKit: the area around the page follows the appearance; the page itself
    // stays as the document draws it. Recorded for the report.
    {
        choose(ShellAppearanceDark);
        NSBitmapImageRep *rep=render(s.pdf);
        CGFloat darkGutter=luma(sample(rep,s.pdf,4,4));
        CGFloat darkPage=luma(sample(rep,s.pdf,NSMidX(s.pdf.bounds),NSMidY(s.pdf.bounds)));
        choose(ShellAppearanceLight);
        rep=render(s.pdf);
        CGFloat lightGutter=luma(sample(rep,s.pdf,4,4));
        CGFloat lightPage=luma(sample(rep,s.pdf,NSMidX(s.pdf.bounds),NSMidY(s.pdf.bounds)));
        printf("pdfkit gutter luma dark %.2f light %.2f; page luma dark %.2f light %.2f\n",darkGutter,lightGutter,darkPage,lightPage);
        assert(darkPage>0.9 && lightPage>0.9);
    }

    // System returns NSApp to macOS and removes the stored key. Coming from
    // the opposite mode, this switch changes the effective appearance too.
    choose(away);
    [s.window displayIfNeeded];
    [draws removeAllObjects];
    choose(ShellAppearanceSystem);
    assert(NSApp.appearance==nil && ShellAppearanceCurrent()==ShellAppearanceSystem);
    assert([defaults objectForKey:ShellAppearanceDefaultsKey]==nil);
    expectChecked(ShellAppearanceSystem);
    expectSurfaces(s,systemDark,YES);

    // Previews: the window in System (this Mac's own mode) and in Dark, and
    // the View menu with its Appearance submenu.
    if (previewDir) {
        [s.error removeFromSuperview];
        [s.shell closeFind];
        [s.shell hideSuggestions];
        [s.shell.tabSearchController dismiss];
        spin(0.1);
        save(render(s.shell),systemDark ? @"window-system-dark" : @"window-system-light");
        choose(ShellAppearanceDark);
        spin(0.1);
        save(render(s.shell),systemDark ? @"window-dark-system-dark" : @"window-dark-system-light");
        for (NSNumber *dark in @[@NO,@YES]) {
            choose(dark.boolValue ? ShellAppearanceDark : ShellAppearanceLight);
            save(menuPreview(),dark.boolValue ? @"menu-dark" : @"menu-light");
        }
        choose(ShellAppearanceSystem);
    }

    for (NSWindow *w in @[s.window,s.library,s.webWindow,s.pdfWindow,s.siteWindow]) [w close];

    // Restore at launch, as Browser.m does from applicationWillFinishLaunching,
    // before any window exists. Installing the menu leaves NSApp alone.
    choose(ShellAppearanceDark);
    NSApp.appearance=nil;
    // A relaunch: a fresh process state reading the same stored values.
    defaults=[defaults mutableCopy];
    ShellAppearanceSetStore(defaults);
    assert(ShellAppearanceCurrent()==ShellAppearanceDark);
    ShellInstallMainMenu(host,NULL,NULL);
    assert(NSApp.appearance==nil);
    ShellAppearanceRestore();
    assert([NSApp.appearance.name isEqualToString:NSAppearanceNameDarkAqua]);
    expectChecked(ShellAppearanceDark);
    {
        // A window created after launch is dark from its first frame.
        NSWindow *fresh=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,600,300) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        fresh.releasedWhenClosed=NO;
        ShellView *shell=[[ShellView alloc] initWithFrame:fresh.contentView.bounds];
        fresh.contentView=shell;
        assert(ThemeIsDark(shell.effectiveAppearance));
        expectColor(sample(render(shell),shell,60,4),ThemeFrame,YES,"restored strip");
        [fresh close];
    }
    // Unknown stored values fall back to System.
    [defaults setObject:@"sepia" forKey:ShellAppearanceDefaultsKey];
    assert(ShellAppearanceCurrent()==ShellAppearanceSystem);
    [defaults setObject:@3 forKey:ShellAppearanceDefaultsKey];
    assert(ShellAppearanceCurrent()==ShellAppearanceSystem);

    // In memory, as under --smoke-test: nothing reaches the defaults.
    [defaults removeObjectForKey:ShellAppearanceDefaultsKey];
    ShellAppearanceSetStore(nil);
    assert(ShellAppearanceCurrent()==ShellAppearanceSystem);
    choose(ShellAppearanceLight);
    assert([NSApp.appearance.name isEqualToString:NSAppearanceNameAqua] && ShellAppearanceCurrent()==ShellAppearanceLight);
    assert([defaults objectForKey:ShellAppearanceDefaultsKey]==nil);
    expectChecked(ShellAppearanceLight);
    choose(ShellAppearanceSystem);
    assert(NSApp.appearance==nil);

    puts("dark mode ok");
 }
 return 0;
}
