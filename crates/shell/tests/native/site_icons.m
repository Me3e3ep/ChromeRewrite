// Site icons in the shell and the menus of the Back and Forward buttons.
// Icons are drawn here and every site is made up. Set SHELL_PREVIEW_DIR to an
// existing folder to write site-icons*.png and history-menu*.png previews.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
#include <unistd.h>

static NSMutableArray<NSString *> *commands;
static void receive(const char *line) { [commands addObject:@(line)]; }

static NSMutableDictionary<NSString *, NSImage *> *known;  // host → icon
static NSImage *source(NSString *address) { return known[[NSURL URLWithString:address].host ?: @""]; }
static NSImage *drawn(NSColor *color, NSString *letter) {
    return [NSImage imageWithSize:NSMakeSize(16,16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [color setFill];
        [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:4 yRadius:4] fill];
        NSDictionary *style=@{NSFontAttributeName:[NSFont boldSystemFontOfSize:11],NSForegroundColorAttributeName:NSColor.whiteColor};
        NSSize size=[letter sizeWithAttributes:style];
        [letter drawAtPoint:NSMakePoint(8-size.width/2,8-size.height/2) withAttributes:style];
        return YES;
    }];
}

static NSWindow *window;
static ShellView *shell;
static NSString *hex(NSString *text) { return encode(text); }
static NSBitmapImageRep *render(NSView *view) {
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep *image=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:image];
    return image;
}
static void save(NSView *view, NSString *name) {
    NSString *directory=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
    if (directory.length) [[render(view) representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[directory stringByAppendingPathComponent:name] atomically:YES];
}
// Pixels close to pure red, the color of the icon under test.
static NSUInteger redPixels(NSView *view) {
    NSBitmapImageRep *image=render(view);
    NSUInteger count=0;
    for (NSInteger y=0;y<image.pixelsHigh;y++) for (NSInteger x=0;x<image.pixelsWide;x++) {
        NSColor *c=[[image colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (c.alphaComponent>0.9 && c.redComponent>0.8 && c.greenComponent<0.3 && c.blueComponent<0.3) count++;
    }
    return count;
}
static TabButton *tab(NSString *identifier) {
    for (NSView *view in shell.stripViews)
        if ([view isKindOfClass:TabButton.class] && [((TabButton *)view).tid isEqual:identifier]) return (TabButton *)view;
    return nil;
}
static BookmarkButton *bookmark(NSString *title) {
    for (BookmarkButton *view in shell.subviews) if ([view isKindOfClass:BookmarkButton.class] && [view.title isEqual:title]) return view;
    return nil;
}

// The tabs asked to redraw. AppKit does not report it for a window off screen.
static NSMutableSet<NSString *> *redrawn;
@implementation TabButton (Redraws)
-(void)setNeedsDisplay:(BOOL)flag { if (flag) [redrawn addObject:self.tid ?: @""]; [super setNeedsDisplay:flag]; }
@end

static void checkIcons(void) {
    redrawn=[NSMutableSet set];
    NSImage *red=drawn(NSColor.redColor,@"");
    [known removeAllObjects];
    ShellSiteIconsChanged(nil);
    assert(tab(@"2") && !redPixels(tab(@"2")));
    assert(ShellSiteIcon(@"https://garden.example/").template && ShellSiteIcon(nil).template);
    assert(!ShellSiteIcon(@"https://www.wikipedia.org/").template);  // Bundled.
    CGFloat width=NSWidth(bookmark(@"Garden").frame);
    assert(bookmark(@"Garden").image.template && bookmark(@"Notes").image);

    known[@"garden.example"]=red;
    [redrawn removeAllObjects];
    ShellSiteIconsChanged(@"garden.example");
    assert([redrawn isEqual:[NSMutableSet setWithObject:@"2"]]);  // Only its own tab.
    assert(redPixels(tab(@"2"))>100 && !redPixels(tab(@"1")));
    assert(bookmark(@"Garden").image==red && NSWidth(bookmark(@"Garden").frame)==width);
    assert(redPixels(bookmark(@"Garden"))>100);
    assert([shell bookmarkMenu:shell.bookmarkNodes].itemArray[1].image==red);
    // The site's own icon comes before the bundled one, except GitHub's.
    known[@"www.wikipedia.org"]=known[@"github.com"]=red;
    assert(ShellSiteIcon(@"https://www.wikipedia.org/")==red && ShellSiteIcon(@"https://github.com/")!=red);
    // Suggestions: the icon for pages and bookmarks, never for a search.
    SuggestionRow *row=[[SuggestionRow alloc] initWithFrame:NSMakeRect(0,0,600,36)];
    for (NSString *kind in @[@"history",@"bookmark",@"search"]) {
        [row showItem:@{@"url":@"https://garden.example/",@"title":@"Garden",@"kind":kind} typed:@"gar" font:[NSFont systemFontOfSize:14]];
        assert((row.image==red)==![kind isEqual:@"search"]);
    }
    // Forgotten icons go at once.
    [known removeAllObjects];
    ShellSiteIconsChanged(nil);
    assert(!redPixels(tab(@"2")) && bookmark(@"Garden").image.template);
}

// A real menu is drawn by the system, outside the window, so its preview is
// this model drawn with the same titles, icons and font.
@interface MenuPreview : NSView
@property(nonatomic,strong) NSMenu *shownMenu;
@end
@implementation MenuPreview
-(BOOL)isFlipped { return YES; }
-(void)drawRect:(NSRect)dirty {
    [NSColor.windowBackgroundColor setFill]; NSRectFill(self.bounds);
    CGFloat y=6;
    for (NSMenuItem *item in self.shownMenu.itemArray) {
        if (item.separatorItem) { [NSColor.separatorColor setFill]; NSRectFill(NSMakeRect(10,y+5,NSWidth(self.bounds)-20,1)); y+=11; continue; }
        if (item.image) {
            NSImage *icon=item.image;
            if (icon.template) icon=[icon imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[NSColor.labelColor]]];
            [icon drawInRect:NSMakeRect(14,y+3,16,16) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        }
        [item.title drawAtPoint:NSMakePoint(item.image ? 37 : 14,y+3) withAttributes:@{NSFontAttributeName:[NSFont menuFontOfSize:0],NSForegroundColorAttributeName:NSColor.labelColor}];
        y+=22;
    }
}
@end

// Icons made here: gray artwork, or none if negative, on clear pixels, a disc
// or a full square.
static NSImage *made(void (^draw)(void)) {
    NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:32 pixelsHigh:32 bitsPerSample:8
        samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep=[rep bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
    rep.size=NSMakeSize(16,16);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    draw();
    [NSGraphicsContext restoreGraphicsState];
    NSImage *image=[[NSImage alloc] initWithSize:NSMakeSize(16,16)];
    [image addRepresentation:rep];
    return image;
}
static NSColor *gray(CGFloat level) { return [NSColor colorWithSRGBRed:level green:level blue:level alpha:1]; }
static void ring(NSColor *color, CGFloat inset, CGFloat line) {
    [color setStroke];
    NSBezierPath *path=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(inset,inset,16-2*inset,16-2*inset)];
    path.lineWidth=line; [path stroke];
}
static void disc(NSColor *color) { [color setFill]; [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(0,0,16,16)] fill]; }
static NSImage *blackArt(void) { return made(^{ ring(gray(0),3,3); }); }
static NSImage *whiteArt(void) { return made(^{ ring(gray(1),3,3); }); }

static void checkRule(void) {
    IconBacking (^rule)(void (^)(void))=^IconBacking(void (^draw)(void)) { return IconBackingForImage(made(draw)); };
    NSColor *blue=[NSColor colorWithSRGBRed:0.1 green:0.2 blue:0.8 alpha:1], *yellow=[NSColor colorWithSRGBRed:1 green:0.85 blue:0.1 alpha:1];
    NSColor *deepRed=[NSColor colorWithSRGBRed:0.69 green:0.02 blue:0.06 alpha:1];
    assert(IconBackingForImage(blackArt())==IconBackingInDark && IconBackingForImage(whiteArt())==IconBackingInLight);
    assert(rule(^{ ring(gray(0.2),3,3); })==IconBackingInDark && rule(^{ ring(gray(0.93),3,3); })==IconBackingInLight);
    assert(rule(^{ ring(gray(0.5),3,3); })==IconBackingNone);
    for (NSColor *color in @[blue,yellow,deepRed]) assert(rule(^{ ring(color,3,3); })==IconBackingNone);
    // A background of its own, with or without rounded corners, or a disc.
    for (NSNumber *level in @[@0,@0.12,@1]) {
        assert(rule(^{ [gray(level.doubleValue) setFill]; NSRectFill(NSMakeRect(0,0,16,16)); })==IconBackingNone);
        assert(rule(^{ [gray(level.doubleValue) setFill]; [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0,0,16,16) xRadius:3.5 yRadius:3.5] fill]; })==IconBackingNone);
    }
    assert(rule(^{ disc(gray(0)); ring(gray(1),4,2); })==IconBackingNone);
    // A disc whose symbol is cut out, like GitHub's, has no background.
    assert(rule(^{ disc(gray(0)); [NSGraphicsContext.currentContext setCompositingOperation:NSCompositingOperationClear]; NSRectFill(NSMakeRect(6,3,4,8)); })==IconBackingInDark);
    // Mostly transparent: a small dot counts. Empty or faint all over does not.
    assert(rule(^{ [gray(0) setFill]; NSRectFill(NSMakeRect(6,6,3,3)); })==IconBackingInDark);
    assert(rule(^{})==IconBackingNone && rule(^{ ring([gray(0) colorWithAlphaComponent:0.2],3,3); })==IconBackingNone);
    NSImage *plain=made(^{ ring(blue,3,3); });
    assert(IconWithBacking(plain,IconBackingNone)==plain);
}

// Pixels of the tile: pure white in Dark, one gray in Light. Text is neither.
static BOOL tiled(NSView *view, BOOL dark) {
    NSBitmapImageRep *image=render(view);
    NSUInteger count=0;
    for (NSInteger y=0;y<image.pixelsHigh;y++) for (NSInteger x=0;x<image.pixelsWide;x++) {
        NSColor *c=[[image colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        CGFloat low=MIN(c.redComponent,MIN(c.greenComponent,c.blueComponent)), high=MAX(c.redComponent,MAX(c.greenComponent,c.blueComponent));
        if (c.alphaComponent>0.9 && (dark ? low>0.97 : low>0.2 && high<0.36)) count++;
    }
    // More than the white artwork itself covers.
    CGFloat scale=image.pixelsWide/NSWidth(view.bounds);
    return count>0.6*16*16*scale*scale;
}
static bool answer(const char *request, void *context, LibraryReply reply) {
    NSDictionary *asked=[NSJSONSerialization JSONObjectWithData:[@(request) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    NSArray *sites=@[@"ink.example",@"chalk.example"];
    NSMutableArray *list=[NSMutableArray array];
    long long now=(long long)(NSDate.date.timeIntervalSince1970*1e6);
    for (NSString *site in sites) [list addObject:@{@"id":@(list.count+1),@"title":site,@"host":site,@"time_us":@(now-(long long)list.count*1000),
        @"url":[NSString stringWithFormat:@"https://%@/",site]}];
    NSDictionary *answer=[asked[@"op"] isEqual:@"history"] ? @{@"entries":list} : @{@"tree":list,@"folders":@[],@"can_undo":@NO};
    reply(context,[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:answer options:0 error:nil] encoding:NSUTF8StringEncoding].UTF8String);
    return true;
}
// Every place that shows icons, on the same views through three switches.
static void checkSurfaces(void) {
    known[@"garden.example"]=IconWithBacking(blackArt(),IconBackingInDark);
    known[@"harbour.example"]=IconWithBacking(whiteArt(),IconBackingInLight);
    known[@"ink.example"]=known[@"garden.example"]; known[@"chalk.example"]=known[@"harbour.example"];
    ShellSiteIconsChanged(nil);
    SuggestionRow *ink=[[SuggestionRow alloc] initWithFrame:NSMakeRect(0,0,300,36)], *chalk=[[SuggestionRow alloc] initWithFrame:NSMakeRect(0,40,300,36)];
    [ink showItem:@{@"url":@"https://ink.example/",@"kind":@"history"} typed:@"" font:[NSFont systemFontOfSize:14]];
    [chalk showItem:@{@"url":@"https://chalk.example/",@"kind":@"history"} typed:@"" font:[NSFont systemFontOfSize:14]];
    ink.iconCenter=chalk.iconCenter=20; ink.textLeft=chalk.textLeft=40;
    [shell.content addSubview:ink]; [shell.content addSubview:chalk];
    [shell searchTabs:nil];
    NSArray<SearchRow *> *search=shell.tabSearchController.rows;
    assert(search.count==4);
    library_set_bridge(answer);
    NSArray<NSWindow *> *windows=@[LibraryShowHistory(),LibraryShowManager()];
    NSTableView *visits=history.table, *saved=manager.outline;
    // Rows of the history list may include a day heading.
    NSMutableArray<NSView *> *blacks=[NSMutableArray arrayWithObjects:tab(@"2"),bookmark(@"Garden"),search[1].icon,ink,nil];
    NSMutableArray<NSView *> *whites=[NSMutableArray arrayWithObjects:tab(@"3"),bookmark(@"Harbour"),search[2].icon,chalk,nil];
    for (NSTableView *table in @[visits,saved]) {
        NSUInteger before=blacks.count;
        for (NSInteger row=0;row<table.numberOfRows;row++) {
            NSInteger column=[table columnWithIdentifier:table==visits ? @"title" : @"name"];
            NSTableCellView *cell=[table viewAtColumn:column row:row makeIfNecessary:YES];
            if (![cell isKindOfClass:NSTableCellView.class]) continue;
            if ([cell.textField.stringValue isEqual:@"ink.example"]) [blacks addObject:cell.imageView];
            if ([cell.textField.stringValue isEqual:@"chalk.example"]) [whites addObject:cell.imageView];
        }
        assert(blacks.count==before+1 && whites.count==before+1);
    }
    // Menus take their icons from the same lookup.
    MenuPreview *menu=[[MenuPreview alloc] initWithFrame:NSMakeRect(0,0,200,60)];
    NSMenu *inks=[shell bookmarkMenu:@[@{@"title":@"i",@"url":@"https://ink.example/"}]];
    menu.shownMenu=inks; [blacks addObject:menu];
    for (int step=0;step<3;step++) {
        BOOL dark=step%2==0;
        NSAppearance *look=[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        window.appearance=menu.appearance=shell.tabSearchController.popover.appearance=look;
        for (NSWindow *other in windows) other.appearance=look;
        // Nothing but the appearance changes between the checks.
        for (NSView *view in blacks) assert(tiled(view,dark)==dark);
        for (NSView *view in whites) assert(tiled(view,dark)==!dark);
    }
    for (NSWindow *other in windows) [other close];
    [shell.tabSearchController.popover close];
    [ink removeFromSuperview]; [chalk removeFromSuperview];
    [known removeAllObjects];
    ShellSiteIconsChanged(nil);
}

static NSMenu *shown;
static void recordMenu(NSMenu *menu, NSView *button) { shown=menu; }
static NSEvent *mouse(NSButton *button, NSEventType type, CGFloat down, NSEventModifierFlags flags) {
    NSPoint p=[button convertPoint:NSMakePoint(NSMidX(button.bounds),NSMidY(button.bounds)) toView:nil];
    p.y-=down;
    return [NSEvent mouseEventWithType:type location:p modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
}
static NSArray *entries(NSUInteger count) {
    NSArray *made=@[@[@"Spring planting – Garden",@"https://garden.example/spring"],@[@"Tide tables",@"https://harbour.example/tides"],
        @[@"lecture notes.pdf",@"https://course.example/notes.pdf"],@[@"Garden",@"https://garden.example/"]];
    NSMutableArray *list=[NSMutableArray array];
    for (NSUInteger i=0;i<count;i++) [list addObject:@{@"identifier":@(90+i),@"title":made[i%4][0],@"address":made[i%4][1]}];
    return list;
}
static void checkMenus(void) {
    HistoryButton *back=[shell viewWithTag:21], *forward=[shell viewWithTag:22];
    assert([back isKindOfClass:HistoryButton.class] && [forward isKindOfClass:HistoryButton.class]);
    historyMenuPresenter=recordMenu;
    __block NSUInteger asked=0;
    shell.historyEntries=^NSArray *(BOOL ahead) { asked++; return entries(ahead ? 1 : 3); };
    [shell setNavigationBack:YES forward:NO loading:NO reload:YES];

    // Right-click. A disabled button has no menu.
    shown=nil; [forward rightMouseDown:mouse(forward,NSEventTypeRightMouseDown,0,0)];
    assert(!shown && !asked);
    [back rightMouseDown:mouse(back,NSEventTypeRightMouseDown,0,0)];
    assert(shown.numberOfItems==5 && [shown.itemArray[0].title isEqual:@"Spring planting – Garden"]);
    assert(shown.itemArray[3].separatorItem && shown.itemArray[4].action==@selector(showHistory:));
    for (NSUInteger i=0;i<3;i++) assert(shown.itemArray[i].image);
    [commands removeAllObjects];
    [NSApp sendAction:shown.itemArray[1].action to:shown.itemArray[1].target from:shown.itemArray[1]];
    assert([commands isEqual:@[@"go\t1\t1\t91"]]);

    // A click goes back. Holding, dragging down and ⌃-click open the menu.
    shown=nil; [commands removeAllObjects];
    [NSApp postEvent:mouse(back,NSEventTypeLeftMouseUp,0,0) atStart:YES];
    [back mouseDown:mouse(back,NSEventTypeLeftMouseDown,0,0)];
    assert(!shown && [commands isEqual:@[@"back\t1\t1"]]);
    [commands removeAllObjects];
    [NSApp postEvent:mouse(back,NSEventTypeLeftMouseUp,200,0) atStart:YES];
    [back mouseDown:mouse(back,NSEventTypeLeftMouseDown,0,0)];
    assert(!shown && !commands.count);  // Released elsewhere.
    NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;
    [NSApp postEvent:mouse(back,NSEventTypeLeftMouseDragged,10,0) atStart:YES];
    [back mouseDown:mouse(back,NSEventTypeLeftMouseDown,0,0)];
    assert(shown && NSProcessInfo.processInfo.systemUptime-start<0.4);
    shown=nil; start=NSProcessInfo.processInfo.systemUptime;
    [back mouseDown:mouse(back,NSEventTypeLeftMouseDown,0,0)];
    assert(shown && NSProcessInfo.processInfo.systemUptime-start>=0.45);
    [NSApp postEvent:mouse(back,NSEventTypeLeftMouseUp,0,NSEventModifierFlagControl) atStart:YES];
    shown=nil; [back mouseDown:mouse(back,NSEventTypeLeftMouseDown,0,NSEventModifierFlagControl)];
    assert(shown && !commands.count);
    shown=nil; assert([back accessibilityPerformShowMenu] && shown);

    // Titles are cut by width and never inside a character.
    assert([historyMenuTitle(@"Short") isEqual:@"Short"]);
    NSString *family=@"👨‍👩‍👧‍👦", *cut=historyMenuTitle([@"" stringByPaddingToLength:family.length*200 withString:family startingAtIndex:0]);
    assert([cut hasSuffix:@"…"] && (cut.length-1)%family.length==0);
    assert([cut sizeWithAttributes:@{NSFontAttributeName:[NSFont menuFontOfSize:0]}].width<=HistoryMenuWidth);
    shell.historyEntries=nil;
    assert([shell historyMenuForward:NO].numberOfItems==1);
}

static void previews(BOOL dark) {
    NSAppearance *look=[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    NSString *suffix=dark ? @"-dark.png" : @".png";
    window.appearance=look;
    known[@"garden.example"]=drawn([NSColor colorWithSRGBRed:0.18 green:0.55 blue:0.28 alpha:1],@"G");
    known[@"harbour.example"]=drawn([NSColor colorWithSRGBRed:0.10 green:0.42 blue:0.72 alpha:1],@"H");
    known[@"course.example"]=drawn([NSColor colorWithSRGBRed:0.62 green:0.25 blue:0.55 alpha:1],@"C");
    ShellSiteIconsChanged(nil);
    save(shell,[@"site-icons" stringByAppendingString:suffix]);
    shell.recentPages=@[@{@"url":@"https://garden.example/spring",@"title":@"Spring planting – Garden"},
        @{@"url":@"https://garage.example/",@"title":@"Garage opening hours"}];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:shell.address];
    [shell.addressField.editor replaceText:@"gar"];
    [shell updateSuggestions];
    save(shell,[@"site-icons-suggestions" stringByAppendingString:suffix]);
    [shell hideSuggestions];
    [shell.addressField.editor replaceText:@""];
    [window makeFirstResponder:nil];
    [shell.addressDrafts removeAllObjects];
    shell.historyEntries=^NSArray *(BOOL ahead) {
        return [entries(4) arrayByAddingObject:@{@"identifier":@99,@"title":@"plain.example",@"address":@"https://plain.example/"}];
    };
    NSMenu *menu=[shell historyMenuForward:NO];
    MenuPreview *view=[[MenuPreview alloc] initWithFrame:NSMakeRect(0,0,260,22*(menu.numberOfItems-1)+23)];
    view.shownMenu=menu; view.appearance=look;
    save(view,[@"history-menu" stringByAppendingString:suffix]);

    // Black, white and colorful artwork, and black with its own background.
    NSImage *art[]={blackArt(),whiteArt(),made(^{ ring([NSColor colorWithSRGBRed:0.90 green:0.25 blue:0.20 alpha:1],3,3); }),
        made(^{ [gray(0.08) setFill]; NSRectFill(NSMakeRect(0,0,16,16)); ring(gray(1),4,2); })};
    NSArray *hosts=@[@"garden.example",@"harbour.example",@"course.example",@"plain.example"];
    for (int i=0;i<4;i++) known[hosts[i]]=IconWithBacking(art[i],IconBackingForImage(art[i]));
    ShellSiteIconsChanged(nil);
    save(shell,[@"site-icons-backing" stringByAppendingString:suffix]);
    [known removeObjectForKey:@"plain.example"];
}

int main(void) {
 @autoreleasepool {
    alarm(30);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    commands=[NSMutableArray array]; known=[NSMutableDictionary dictionary];
    ShellSetCommandSink(receive);
    ShellSetSiteIconSource(source);
    window=[[NSWindow alloc] initWithContentRect:NSMakeRect(80,80,900,420)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;
    shell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,900,420)]; window.contentView=shell;
    [window orderFront:nil];
    NSString *(^row)(int,NSString *,NSString *)=^(int n, NSString *title, NSString *url) {
        return [NSString stringWithFormat:@"%d|%@|%@||||0",n,hex(title),hex(url)];
    };
    [shell apply:@[@"S",@"1",@"1",row(1,@"Course",@"https://course.example/"),row(2,@"Garden",@"https://garden.example/"),
        row(3,@"Tide tables",@"https://harbour.example/tides"),row(4,@"No icon",@"https://plain.example/")]];
    shell.bookmarkNodes=@[@{@"title":@"Notes",@"children":@[]},@{@"title":@"Garden",@"url":@"https://garden.example/"},
        @{@"title":@"Harbour",@"url":@"https://harbour.example/"},@{@"title":@"No icon",@"url":@"https://plain.example/"}];
    [shell layoutSubtreeIfNeeded];
    checkIcons();
    checkMenus();
    checkRule();
    checkSurfaces();
    previews(NO); previews(YES);
    puts("Site icon and history menu checks passed");
 }
    return 0;
}
