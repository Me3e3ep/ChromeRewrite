#import <AppKit/AppKit.h>
#import "LossyUTF8.h"

static NSString *decode(NSString *s) {
    NSMutableData *d = [NSMutableData data];
    for (NSUInteger i=0; i+1<s.length; i+=2) {
        unsigned n=0;
        [[NSScanner scannerWithString:[s substringWithRange:NSMakeRange(i,2)]] scanHexInt:&n];
        unsigned char c=(unsigned char)n; [d appendBytes:&c length:1];
    }
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
}
static NSString *encode(NSString *s) {
    NSData *d=LossyUTF8Data(s);
    const unsigned char *b=d.bytes;
    NSMutableString *r=[NSMutableString string];
    for (NSUInteger i=0;i<d.length;i++) [r appendFormat:@"%02x",b[i]];
    return r;
}
static void (*commandSink)(const char *);
static BOOL queuedCommands;
void ShellSetCommandSink(void (*sink)(const char *)) { commandSink=sink; queuedCommands=NO; }
void ShellSetQueuedCommandSink(void (*sink)(const char *)) { commandSink=sink; queuedCommands=YES; }
static void emit(NSArray *a) {
    NSString *line=[a componentsJoinedByString:@"\t"];
    if (commandSink) commandSink(LossyUTF8(line));
    else { puts(LossyUTF8(line)); fflush(stdout); }
}
#import "Shell.h"
#import "Library.h"
#import "SiteIcons.h"
#import "Theme.h"
#import "TypedInput.h"
#import "Omnibox.h"
static ShellDownloadsHandler downloadsHandler;
void ShellSetDownloadsHandler(ShellDownloadsHandler handler) { downloadsHandler=handler; }
static NSColor *shade(CGFloat r, CGFloat g, CGFloat b) {
    return [NSColor colorWithSRGBRed:r/255 green:g/255 blue:b/255 alpha:1];
}
static NSColor *surface(void) { return ThemeColor(ThemeToolbar); }
// A layer-backed rectangle whose fill follows the view's appearance.
@interface ThemeFillView : NSView
@property(nonatomic) ThemeColorName fill;
@property(nonatomic) BOOL edge;
@end
@implementation ThemeFillView
-(BOOL)wantsUpdateLayer { return YES; }
-(void)applyFill {
    if (!self.layer) return;
    self.layer.backgroundColor=ThemeCGColor(self.fill,self);
    self.layer.borderWidth=self.edge ? 1 : 0;
    self.layer.borderColor=self.edge ? ThemeCGColor(ThemePopupEdge,self) : NULL;
}
-(void)setEdge:(BOOL)edge { _edge=edge; [self applyFill]; }
-(void)setFill:(ThemeColorName)fill { _fill=fill; [self applyFill]; self.needsDisplay=YES; }
-(void)setWantsLayer:(BOOL)wants { [super setWantsLayer:wants]; [self applyFill]; }
-(void)updateLayer { [self applyFill]; }
-(void)viewDidMoveToWindow { [super viewDidMoveToWindow]; [self applyFill]; }
-(void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self applyFill];
    self.needsDisplay=YES;
}
@end
#import "StripLayout.h"
// Count model tabs, including hidden members represented by one collapsed chip.
static NSUInteger dropIndex(ShellView *shell, CGFloat x, NSString *skipTab, NSString *skipGroup);
static void StripDragTrack(NSView *source, NSEvent *down);
// Scroll the strip while a drag holds the pointer, in strip coordinates, at either edge.
static void scrollDuringDrag(NSView *strip, NSPoint q) {
    NSRect visible=strip.visibleRect;
    if (q.y<0 || q.y>40) return;
    if (q.x<NSMinX(visible)+12) [strip scrollPoint:NSMakePoint(NSMinX(visible)-24,0)];
    else if (q.x>NSMaxX(visible)-12) [strip scrollPoint:NSMakePoint(NSMinX(visible)+24,0)];
}
#import "IconBacking.h"
// The one place that draws a tab's icon in the strip, 16 points at `slot`.
// The site's own icon comes first, then the bundled one, then the globe.
static ShellSiteIconSource siteIconSource;
void ShellSetSiteIconSource(ShellSiteIconSource source) { siteIconSource=source; }
// GitHub's own icon is nearly black, so the bundled mark on a white disc stays.
static NSImage *githubMark;
static NSImage *bestIcon(NSString *address, NSImage *bundled) {
    if (bundled && bundled==githubMark) return bundled;
    return (siteIconSource && address.length ? siteIconSource(address) : nil) ?: bundled;
}
static void drawTabIcon(NSString *address, NSImage *bundled, NSRect slot) {
    NSImage *icon=bestIcon(address,bundled);
    if (icon) {
        [icon drawInRect:slot fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        return;
    }
    CGFloat x=NSMinX(slot), y=NSMinY(slot);
    [ThemeColor(ThemeFavicon) setStroke];
    NSBezierPath *globe=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x+1,y+1,14,14)];
    globe.lineWidth=1; [globe stroke];
    NSBezierPath *meridian=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x+5,y+1,6,14)];
    meridian.lineWidth=1; [meridian stroke];
    [ThemeColor(ThemeFavicon) setFill]; NSRectFill(NSMakeRect(x+1,y+7.5,14,1));
}
// Bundled icons avoid network requests and retain a generic fallback for other hosts.
static NSImage *bundledIcon(NSURL *url) {
    if (![url.scheme.lowercaseString isEqual:@"https"]) return nil;
    NSString *host=url.host.lowercaseString;
    if (!host.length) return nil;
    if ([host hasPrefix:@"www."]) host=[host substringFromIndex:4];
    static NSDictionary<NSString *,NSImage *> *icons;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *loaded=[NSMutableDictionary dictionary];
        NSDictionary *encoded=@{@"google.com":googleIconPNG,@"github.com":githubIconPNG,@"youtube.com":youtubeIconPNG,@"wikipedia.org":wikipediaIconPNG,@"apple.com":appleIconPNG,@"microsoft.com":microsoftIconPNG,@"duckduckgo.com":duckduckgoIconPNG};
        for (NSString *key in encoded) {
            NSData *data=[[NSData alloc] initWithBase64EncodedString:encoded[key] options:0];
            NSImage *image=[[NSImage alloc] initWithData:data];
            if (!image) continue;
            image.size=NSMakeSize(16,16);
            if ([key isEqual:@"github.com"]) {
                // The bundled monochrome mark is nearly black on inactive tabs.
                NSImage *mark=image;
                image=[NSImage imageWithSize:NSMakeSize(16,16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
                    [NSColor.whiteColor setFill];
                    [[NSBezierPath bezierPathWithOvalInRect:rect] fill];
                    [mark drawInRect:NSInsetRect(rect,1,1)];
                    return YES;
                }];
                githubMark=image;
            } else image=IconWithBacking(image,IconBackingForImage(image));
            loaded[key]=image;
        }
        icons=[loaded copy];
    });
    return icons[host];
}
#import "BookmarkCell.h"
static NSImage *siteIcon(NSURL *url) { return bestIcon(url.absoluteString,bundledIcon(url)); }
NSImage *ShellSiteIcon(NSString *address) {
    NSURL *url=[address isKindOfClass:NSString.class] ? [NSURL URLWithString:address] : nil;
    return siteIcon(url) ?: [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:nil];
}
@interface BookmarkButton : NSButton
@property(nonatomic,strong) id payload;
@end
// The middle-button event a bookmark action is handling, if any.
static NSEvent *bookmarkMiddleClick;
@implementation BookmarkButton
// NSButton ignores the middle button. A middle click opens a background tab.
-(void)otherMouseDown:(NSEvent *)e { if (e.buttonNumber!=2) [super otherMouseDown:e]; }
-(void)otherMouseUp:(NSEvent *)e {
    if (e.buttonNumber!=2 || !NSPointInRect([self convertPoint:e.locationInWindow fromView:nil],self.bounds)) {
        [super otherMouseUp:e];
        return;
    }
    bookmarkMiddleClick=e;
    [self sendAction:self.action to:self.target];
    bookmarkMiddleClick=nil;
}
@end
NSString *ShellLinkDisposition(NSEventModifierFlags flags, BOOL middle) {
    BOOL shift=(flags & NSEventModifierFlagShift)!=0;
    if (middle || (flags & NSEventModifierFlagCommand)) return shift ? @"fg" : @"bg";
    return shift ? @"win" : nil;
}
// ⌘-, ⇧- and middle-clicked bookmarks open like links from the selected tab.
static NSString *eventDisposition(void) {
    NSEvent *e=bookmarkMiddleClick ?: NSApp.currentEvent;
    return ShellLinkDisposition(e.modifierFlags, e==bookmarkMiddleClick && e);
}
static NSImage *bookmarkFolderIcon(void) {
    static NSImage *icon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // The 16-point glyph reserves eight more points before the title.
        icon=[NSImage imageWithSize:NSMakeSize(24,14) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            NSBezierPath *p=[NSBezierPath bezierPath];
            [p moveToPoint:NSMakePoint(1,2)];
            [p lineToPoint:NSMakePoint(1,11)];
            [p curveToPoint:NSMakePoint(3,13) controlPoint1:NSMakePoint(1,12) controlPoint2:NSMakePoint(2,13)];
            [p lineToPoint:NSMakePoint(6,13)]; [p lineToPoint:NSMakePoint(8,11)];
            [p lineToPoint:NSMakePoint(14,11)];
            [p curveToPoint:NSMakePoint(15,9) controlPoint1:NSMakePoint(15,11) controlPoint2:NSMakePoint(15,10)];
            [p lineToPoint:NSMakePoint(15,2)]; [p lineToPoint:NSMakePoint(1,2)];
            [p closePath]; p.lineWidth=1.5; p.lineJoinStyle=NSLineJoinStyleRound;
            [NSColor.blackColor setStroke]; [p stroke]; return YES;
        }];
        icon.template=YES;
    });
    return icon;
}
@interface TabStripView : NSView
@end
@implementation TabStripView
-(void)mouseDown:(NSEvent *)event { [self.window performWindowDragWithEvent:event]; }
@end
static NSString *hoverTitle(NSString *title, NSString *site, NSString *localName) {
    if (localName.length) {
        NSString *name=localName.lastPathComponent;
        return [name rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"\\/?#@="]].location==NSNotFound ? name : @"Local document";
    }
    if (!title.length) return @"New Tab";
    // A page title can embed a URL or path anywhere, including after a label.
    NSCharacterSet *sensitive=[NSCharacterSet characterSetWithCharactersInString:@"\\/?#@="];
    if ([title rangeOfCharacterFromSet:sensitive].location!=NSNotFound)
        return site.length ? site : @"New Tab";
    return title;
}
@interface ShellView (HoverCards)
-(void)queueHover:(NSView *)tab;
-(void)dismissHover;
@end
@interface ShellView (TabMenu)
-(NSMenu *)menuForTab:(NSString *)tid;
@end
@interface ShellView (TabStrip)
// The views of both strips, pinned first.
-(NSArray<NSView *> *)stripViews;
// Close a tab from the mouse, keeping widths so the next close button lands
// under the pointer.
-(void)closeTabWithMouse:(NSString *)tid;
-(void)editGroup:(NSString *)gid from:(NSView *)chip;
@end
static NSColor *groupColor(NSString *name);
// Chromium values (main, read 2026-12-22):
// ui/gfx/paint_throbber.cc: 270° maximum arc, 2/3 s per arc phase,
// 1568 ms per revolution, FAST_OUT_SLOW_IN sweep, 5° minimum.
// chrome/browser/ui/views/tabs/tab/tab_icon.cc: 2 dp stroke in the 16 dp
// favicon slot (gfx::kFaviconSize) for every network state but none and error.
static CGFloat easeFastOutSlowIn(CGFloat t) {
    // cubic-bezier(0.4, 0, 0.2, 1), solved for x by bisection.
    CGFloat lo=0, hi=1, s=t;
    for (int i=0;i<16;i++) {
        s=(lo+hi)/2;
        CGFloat x=3*(1-s)*(1-s)*s*0.4+3*(1-s)*s*s*0.2+s*s*s;
        if (x<t) lo=s; else hi=s;
    }
    return 3*(1-s)*s*s+s*s*s;
}
// Start and end angles in degrees, clockwise from three o'clock, for a
// throbber that has spun for `elapsed` seconds.
static void throbberArc(NSTimeInterval elapsed, CGFloat *start, CGFloat *end) {
    const CGFloat arcTime=2.0/3.0, maxArc=270, minArc=5;
    long cycle=(long)floor(elapsed/arcTime);
    CGFloat progress=easeFastOutSlowIn(fmod(elapsed,arcTime)/arcTime);
    // The head grows, then the tail catches up. Each pair advances the arc
    // by the distance the tail travelled, so neither end ever jumps.
    CGFloat travel=maxArc-minArc;
    CGFloat rotation=270+360*elapsed/1.568+travel*(cycle/2);
    if (cycle%2==0) { *start=rotation; *end=rotation+minArc+travel*progress; }
    else { *start=rotation+travel*progress; *end=rotation+maxArc; }
}
// One 30 fps timer repaints the throbbers of visible windows. It stops when
// no visible window has one, including minimized, hidden and covered windows,
// and restarts when a window with a throbber becomes visible again.
@interface TabThrobber : NSView
@property(nonatomic) NSTimeInterval startedAt;
// Seconds of spinning so far, which alone decide the arc that is drawn.
@property(nonatomic,readonly) NSTimeInterval elapsed;
@end
static NSHashTable<TabThrobber *> *liveThrobbers;
static NSTimer *throbberTimer;
static BOOL reduceMotion(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }
@implementation TabThrobber
-(BOOL)isFlipped { return YES; }
-(NSView *)hitTest:(NSPoint)point { return nil; }
-(NSTimeInterval)elapsed { return NSProcessInfo.processInfo.systemUptime-self.startedAt; }
-(BOOL)onScreen {
    return self.window && (self.window.occlusionState & NSWindowOcclusionStateVisible) && !self.hiddenOrHasHiddenAncestor;
}
+(void)updateTimer {
    BOOL visible=NO;
    for (TabThrobber *t in liveThrobbers.allObjects) if (t.onScreen) { visible=YES; break; }
    if (visible && !throbberTimer) {
        throbberTimer=[NSTimer timerWithTimeInterval:1.0/30 target:TabThrobber.class selector:@selector(tick:) userInfo:nil repeats:YES];
        throbberTimer.tolerance=1.0/120;
        [NSRunLoop.mainRunLoop addTimer:throbberTimer forMode:NSRunLoopCommonModes];
    } else if (!visible && throbberTimer) { [throbberTimer invalidate]; throbberTimer=nil; }
}
+(void)tick:(NSTimer *)timer {
    BOOL visible=NO;
    for (TabThrobber *t in liveThrobbers.allObjects) if (t.onScreen) { visible=YES; [t setNeedsDisplay:YES]; }
    if (!visible) [self updateTimer];
}
-(void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    static dispatch_once_t once;
    dispatch_once(&once,^{
        [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidChangeOcclusionStateNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { [TabThrobber updateTimer]; }];
    });
    if (!self.window || reduceMotion()) [liveThrobbers removeObject:self];
    else {
        if (!liveThrobbers) liveThrobbers=[NSHashTable weakObjectsHashTable];
        [liveThrobbers addObject:self];
    }
    [TabThrobber updateTimer];
}
-(void)drawRect:(NSRect)dirty {
    CGFloat start=270, end=540;
    if (!reduceMotion()) throbberArc(self.elapsed,&start,&end);
    NSRect r=NSInsetRect(self.bounds,1,1);
    NSBezierPath *arc=[NSBezierPath bezierPath];
    // A flipped view turns increasing angles clockwise, matching Skia.
    [arc appendBezierPathWithArcWithCenter:NSMakePoint(NSMidX(r),NSMidY(r)) radius:NSWidth(r)/2 startAngle:start endAngle:end clockwise:NO];
    arc.lineWidth=2; arc.lineCapStyle=NSLineCapStyleRound;
    [ThemeColor(ThemeAccent) setStroke]; [arc stroke];
}
@end
static NSImage *tintedSymbol(NSString *name, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSImage *symbol=[[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:weight]];
    if (!symbol) return nil;
    return [NSImage imageWithSize:symbol.size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [symbol drawInRect:rect]; [color set]; NSRectFillUsingOperation(rect,NSCompositingOperationSourceAtop); return YES;
    }];
}
// Tab glyphs take the tab title color. Each is cached per active state and
// appearance, with the color resolved, so a cached image never keeps the
// other appearance's tint.
static NSImage *titleGlyph(NSImage *__strong cache[4], NSString *name, CGFloat size, NSFontWeight weight, BOOL active, NSAppearance *appearance) {
    BOOL dark=ThemeIsDark(appearance);
    NSUInteger slot=(active ? 2 : 0)+(dark ? 1 : 0);
    if (!cache[slot]) cache[slot]=tintedSymbol(name,size,weight,ThemeResolved(active ? ThemeTitleActive : ThemeTitleInactive,appearance));
    return cache[slot];
}
static NSImage *closeGlyph(BOOL active, NSAppearance *appearance) {
    static NSImage *cache[4];
    return titleGlyph(cache,@"xmark",10,NSFontWeightSemibold,active,appearance);
}
static NSImage *audioGlyph(BOOL active, NSAppearance *appearance) {
    static NSImage *cache[4];
    return titleGlyph(cache,@"speaker.wave.2.fill",11,NSFontWeightRegular,active,appearance);
}
static void drawCentered(NSImage *image, NSPoint center) {
    if (!image) return;
    NSSize s=image.size;
    [image drawInRect:NSMakeRect(round(center.x-s.width/2),round(center.y-s.height/2),s.width,s.height) fromRect:NSZeroRect
            operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}
@interface TabButton : NSButton
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,copy) NSString *tid, *gid, *siteLabel, *localName;
@property(nonatomic,strong) NSImage *siteImage;
@property(nonatomic,strong) NSColor *groupColor;
@property(nonatomic) BOOL hovered;
@property(nonatomic) BOOL closeHovered;
@property(nonatomic) BOOL animationGhost;
// Drawn like the selected tab while it follows the pointer, as in Chrome.
@property(nonatomic) BOOL lifted;
@property(nonatomic) BOOL separator;
@property(nonatomic) BOOL active;
// Page state from the snapshot: loading shows the throbber in the favicon
// slot, unloaded shows the discard ring, audible shows the speaker.
@property(nonatomic) BOOL loading, unloaded, audible, pinned;
@property(nonatomic,copy) NSString *url;
@property(nonatomic,strong) TabThrobber *throbber;
@property(nonatomic,strong) NSTrackingArea *tracking;
-(BOOL)configure:(NSArray *)tab active:(BOOL)active separator:(BOOL)separator;
@end
@implementation TabButton
-(NSView *)hitTest:(NSPoint)point { return self.animationGhost ? nil : [super hitTest:point]; }
-(void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.tracking) [self removeTrackingArea:self.tracking];
    self.tracking=[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited|NSTrackingMouseMoved|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:self.tracking];
}
-(void)mouseEntered:(NSEvent *)event { self.hovered=YES; [self.shell queueHover:self]; [self setNeedsDisplay:YES]; }
-(void)mouseExited:(NSEvent *)event { self.hovered=NO; [self.shell dismissHover]; self.closeHovered=NO; [self setNeedsDisplay:YES]; }
-(void)mouseMoved:(NSEvent *)event {
    BOOL inside=[self closeContains:[self convertPoint:event.locationInWindow fromView:nil]];
    if (inside!=self.closeHovered) { self.closeHovered=inside; [self setNeedsDisplay:YES]; }
}
// Chromium (main, read 2026-12-22): layout_constants.cc kTabCloseButtonSize
// is 16; tab/tab_close_button.cc pads the button by 12 to a 28-point target
// and highlights it with a CircleHighlightPathGenerator. TabPartsFor decides
// what a narrow tab shows.
static const CGFloat TabCloseSize=16, TabClosePadding=12;
-(TabParts)parts { return TabPartsFor(NSWidth(self.bounds),self.active || self.lifted,self.pinned,self.audible); }
// The visible circle; hovering it shows the highlight.
-(NSRect)closeCircle {
    CGFloat x=self.parts.close;
    return tabShows(x) ? NSMakeRect(x,17-TabCloseSize/2,TabCloseSize,TabCloseSize) : NSZeroRect;
}
-(NSPoint)closeCenter { NSRect c=self.closeCircle; return NSMakePoint(NSMidX(c),NSMidY(c)); }
// The click target, padded like Chromium's TabCloseButton.
-(NSRect)closeRect {
    NSRect circle=self.closeCircle;
    return NSIsEmptyRect(circle) ? NSZeroRect : NSInsetRect(circle,-TabClosePadding/2,-TabClosePadding/2);
}
-(BOOL)closeContains:(NSPoint)p {
    if (NSIsEmptyRect(self.closeRect)) return NO;
    NSPoint c=self.closeCenter;
    CGFloat radius=NSWidth(self.closeRect)/2;
    return (p.x-c.x)*(p.x-c.x)+(p.y-c.y)*(p.y-c.y)<=radius*radius;
}
-(NSRect)iconRect { return tabSlot(self.parts.icon); }
// Chromium tab.cc places the alert indicator left of the close button,
// separated by kTabAfterTitlePadding (4); kTabAlertIndicatorIconWidth is 16.
-(NSRect)audioRect { return tabSlot(self.parts.audio); }
// The spinner takes the favicon's slot and hides with it.
-(void)placeThrobber {
    if (!self.throbber) return;
    NSRect slot=self.iconRect;
    BOOL hidden=NSIsEmptyRect(slot);
    if (!hidden && !NSEqualRects(self.throbber.frame,slot)) self.throbber.frame=slot;
    if (self.throbber.hidden!=hidden) { self.throbber.hidden=hidden; [TabThrobber updateTimer]; }
}
-(void)updateThrobber {
    if (self.loading && !self.throbber) {
        self.throbber=[[TabThrobber alloc] initWithFrame:NSMakeRect(0,8,16,16)];
        self.throbber.startedAt=NSProcessInfo.processInfo.systemUptime;
        [self placeThrobber];
        [self addSubview:self.throbber];
    } else if (!self.loading && self.throbber) {
        [self.throbber removeFromSuperview]; self.throbber=nil;
    }
    [self placeThrobber];
}
-(void)resizeSubviewsWithOldSize:(NSSize)old { [super resizeSubviewsWithOldSize:old]; [self placeThrobber]; }
-(BOOL)configure:(NSArray *)t active:(BOOL)active separator:(BOOL)separator {
    BOOL dirty=NO;
    // New Tab to the Right opens about:blank, which is its title for a moment.
    NSString *title=[t[1] length] && ![t[1] isEqual:@"about:blank"] ? t[1] : @"New Tab";
    if (![self.title isEqualToString:title]) { self.title=title; dirty=YES; }
    if (![self.url isEqualToString:t[2]]) {
        self.url=t[2];
        NSURL *url=[NSURL URLWithString:t[2]];
        NSString *scheme=url.scheme.lowercaseString;
        self.siteImage=bundledIcon(url);
        self.localName=url.isFileURL ? (url.lastPathComponent.length ? url.lastPathComponent : @"Local document") : nil;
        self.siteLabel=([scheme isEqual:@"https"] || [scheme isEqual:@"http"]) && url.host.length ? url.host :
            [scheme isEqual:@"file"] ? @"Local document" : @"New tab";
        dirty=YES;
    }
    // A drag previews another group's color; a render always restores the model's.
    NSColor *color=[t[5] length] ? groupColor(t[4]) : nil;
    if (![self.gid isEqualToString:t[5]]) { self.gid=t[5]; dirty=YES; }
    if (color!=self.groupColor && ![color isEqual:self.groupColor]) { self.groupColor=color; dirty=YES; }
    if (self.active!=active) { self.active=active; self.state=active ? NSControlStateValueOn : NSControlStateValueOff; dirty=YES; }
    if (self.separator!=separator) { self.separator=separator; dirty=YES; }
    NSString *state=t.count>7 ? t[7] : @"r";
    BOOL loading=[state hasPrefix:@"l"], unloaded=[state hasPrefix:@"u"];
    BOOL audible=state.length>1 && [[state substringFromIndex:1] containsString:@"a"], pinned=tabIsPinned(t);
    if (loading!=self.loading || unloaded!=self.unloaded || audible!=self.audible || pinned!=self.pinned) {
        self.loading=loading; self.unloaded=unloaded; self.audible=audible; self.pinned=pinned; dirty=YES;
    }
    [self updateThrobber];
    if (dirty) [self setNeedsDisplay:YES];
    return dirty;
}
-(NSString *)accessibilityLabel {
    NSString *title=self.pinned ? [self.title stringByAppendingString:@", pinned"] : self.title;
    if (self.loading) return [title stringByAppendingString:@", loading"];
    if (self.audible) return [title stringByAppendingString:@", playing audio"];
    if (self.unloaded) return [title stringByAppendingString:@", unloaded to save memory"];
    return title;
}
-(NSArray<NSAccessibilityCustomAction *> *)accessibilityCustomActions {
    __weak TabButton *weakSelf=self;
    // Every tab can close this way, also one too narrow to show its button.
    return @[[[NSAccessibilityCustomAction alloc] initWithName:@"Close Tab" handler:^BOOL{
        TabButton *tab=weakSelf; if (!tab.shell) return NO;
        emit(@[@"close",tab.shell.wid,tab.tid]); return YES;
    }]];
}
// Chromium tab/tab_icon.cc PaintDiscardRingAndIcon and views/dotted_icon.cc
// PaintRingDottedPath (main, read 2026-12-22), behind the
// kDiscardRingTreatmentEnabled preference: the favicon shrinks inside a ring
// made of one 160° arc and four 25° arcs with 20° gaps, round caps.
static void drawDiscardRing(NSRect icon, BOOL flipped) {
    NSPoint c=NSMakePoint(NSMidX(icon),NSMidY(icon));
    CGFloat radius=NSWidth(icon)/2+0.5, sign=flipped ? 1 : -1;
    NSBezierPath *ring=[NSBezierPath bezierPath];
    ring.lineWidth=1.5; ring.lineCapStyle=NSLineCapStyleRound;
    void (^arc)(CGFloat,CGFloat)=^(CGFloat from,CGFloat sweep) {
        [ring moveToPoint:NSMakePoint(c.x+radius*cos(from*M_PI/180),c.y+sign*radius*sin(from*M_PI/180))];
        [ring appendBezierPathWithArcWithCenter:c radius:radius startAngle:sign*from endAngle:sign*(from+sweep) clockwise:!flipped];
    };
    arc(100,160);
    for (int i=0;i<4;i++) arc(280+45*i,25);
    [[ThemeColor(ThemeFavicon) colorWithAlphaComponent:0.8] setStroke];
    [ring stroke];
}
-(void)drawRect:(NSRect)dirty {
    NSRect r=self.bounds;
    BOOL active=self.active || self.lifted;
    if (active) {
        NSBezierPath *p=[NSBezierPath bezierPath];
        [p moveToPoint:NSMakePoint(0,0)];
        [p curveToPoint:NSMakePoint(8,10) controlPoint1:NSMakePoint(6,0) controlPoint2:NSMakePoint(8,4)];
        [p lineToPoint:NSMakePoint(8,20)];
        [p curveToPoint:NSMakePoint(19,34) controlPoint1:NSMakePoint(8,28) controlPoint2:NSMakePoint(12,34)];
        [p lineToPoint:NSMakePoint(r.size.width-19,34)];
        [p curveToPoint:NSMakePoint(r.size.width-8,20) controlPoint1:NSMakePoint(r.size.width-12,34) controlPoint2:NSMakePoint(r.size.width-8,28)];
        [p lineToPoint:NSMakePoint(r.size.width-8,10)];
        [p curveToPoint:NSMakePoint(r.size.width,0) controlPoint1:NSMakePoint(r.size.width-8,4) controlPoint2:NSMakePoint(r.size.width-6,0)];
        // NSButton uses a flipped coordinate system. Only mirror the silhouette.
        if (self.isFlipped) {
            NSAffineTransform *flip=[NSAffineTransform transform];
            [flip translateXBy:0 yBy:NSHeight(r)];
            [flip scaleXBy:1 yBy:-1];
            [p transformUsingAffineTransform:flip];
        }
        [surface() setFill]; [p fill];
        if (self.groupColor) {
            // Leave the base open where the selected tab meets the toolbar.
            NSAffineTransform *inset=[NSAffineTransform transform];
            [inset translateXBy:0 yBy:1];
            [inset scaleXBy:1 yBy:(NSHeight(r)-2)/NSHeight(r)];
            [p transformUsingAffineTransform:inset];
            [self.groupColor setStroke]; p.lineWidth=2; [p stroke];
        }
    }
    if (!active && self.hovered) {
        [ThemeColor(ThemeTabHover) setFill];
        CGFloat side=NSWidth(r)<StripPinnedWidth ? 0 : 5, radius=MIN(10,NSWidth(r)/2-side);
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r,side,1) xRadius:radius yRadius:radius] fill];
    }
    if (!active && self.separator && !self.hovered) {
        [ThemeColor(ThemeTabDivider) setFill]; NSRectFill(NSMakeRect(r.size.width-1,8,1,18));
    }
    TabParts parts=self.parts;
    // The throbber subview replaces the favicon while the page loads.
    if (tabShows(parts.icon) && !self.loading) {
        NSRect slot=tabSlot(parts.icon);
        [NSGraphicsContext saveGraphicsState];
        // The narrowest tabs clip the favicon's sides and keep the divider.
        if (NSWidth(r)<18) NSRectClip(NSInsetRect(r,1,0));
        if (self.unloaded) {
            // Shrink the favicon inside the discard ring.
            drawDiscardRing(slot,self.isFlipped);
            NSAffineTransform *shrink=[NSAffineTransform transform];
            [shrink translateXBy:NSMidX(slot) yBy:NSMidY(slot)]; [shrink scaleBy:0.6875];
            [shrink translateXBy:-NSMidX(slot) yBy:-NSMidY(slot)]; [shrink concat];
        }
        drawTabIcon(self.url,self.siteImage,slot);
        [NSGraphicsContext restoreGraphicsState];
    }
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont systemFontOfSize:13 weight:active ? NSFontWeightMedium : NSFontWeightRegular],NSForegroundColorAttributeName:ThemeColor(active ? ThemeTitleActive : ThemeTitleInactive)};
    if (parts.titleRight>parts.titleLeft) {
        NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
        style.lineBreakMode=NSLineBreakByTruncatingTail;
        NSMutableDictionary *text=[attrs mutableCopy]; text[NSParagraphStyleAttributeName]=style;
        [self.title drawInRect:NSMakeRect(parts.titleLeft,9,parts.titleRight-parts.titleLeft,18) withAttributes:text];
    }
    NSRect audio=self.audioRect, circle=self.closeCircle;
    if (!active && self.groupColor) { [self.groupColor setFill]; NSRectFill(NSMakeRect(0,self.isFlipped ? NSHeight(r)-2 : 0,NSWidth(r),2)); }
    NSAppearance *appearance=self.effectiveAppearance;
    if (!NSIsEmptyRect(audio)) drawCentered(audioGlyph(active,appearance),NSMakePoint(NSMidX(audio),NSMidY(audio)));
    if (self.closeHovered && !NSIsEmptyRect(circle)) {
        // ThemePressed is translucent, so fill the circle as a path.
        [ThemeColor(ThemePressed) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:circle] fill];
    }
    if (!NSIsEmptyRect(circle)) drawCentered(closeGlyph(active,appearance),self.closeCenter);
}
// Live drag, Esc, moves to other windows and clicks are in TabDrag.h.
-(void)mouseDown:(NSEvent *)e { StripDragTrack(self,e); }
// Like Chrome, a middle click closes when it is released over the tab.
-(void)otherMouseDown:(NSEvent *)e { if (e.buttonNumber!=2) [super otherMouseDown:e]; }
-(void)otherMouseUp:(NSEvent *)e {
    if (e.buttonNumber!=2) { [super otherMouseUp:e]; return; }
    if (NSPointInRect([self convertPoint:e.locationInWindow fromView:nil],self.bounds)) [self.shell closeTabWithMouse:self.tid];
}
-(NSMenu *)menuForEvent:(NSEvent *)e { return [self.shell menuForTab:self.tid]; }
-(void)rightMouseDown:(NSEvent *)e {
    [self.shell dismissHover];
    NSMenu *menu=[self menuForEvent:e];
    if (menu) [NSMenu popUpContextMenu:menu withEvent:e forView:self];
}
-(BOOL)accessibilityPerformShowMenu {
    [self.shell dismissHover];
    return [[self.shell menuForTab:self.tid] popUpMenuPositioningItem:nil atLocation:NSMakePoint(8,NSHeight(self.bounds)) inView:self];
}
@end
// Share the four decoded shortcut images across new tabs.
static NSArray<NSImage *> *serviceIcons(void) {
    static NSArray *icons;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *loaded=[NSMutableArray array];
        for (NSString *encoded in @[gmailShortcutPNG,youtubeShortcutPNG,mapsShortcutPNG,driveShortcutPNG]) {
            NSData *data=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
            NSImage *mark=[[NSImage alloc] initWithData:data];
            if (!mark) { icons=@[]; return; }
            NSImage *badge=[NSImage imageWithSize:NSMakeSize(48,54) flipped:NO drawingHandler:^BOOL(NSRect rect) {
                [ThemeColor(ThemeTile) setFill];
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(0,6,48,48)] fill];
                [mark drawInRect:NSMakeRect(12,18,24,24)];
                return YES;
            }];
            badge.cacheMode=NSImageCacheNever;
            [loaded addObject:badge];
        }
        icons=[loaded copy];
    });
    return icons;
}

#import "ShortcutTile.h"
static NSString *const ShortcutsChanged=@"ShellShortcutsChanged";
@interface NewTabView : NSView
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,strong) NSUserDefaults *shortcutDefaults;
@property(nonatomic,strong) NSScrollView *shortcutScroll;
@property(nonatomic,strong) ShortcutDocument *shortcutDocument;
@property(nonatomic,copy) NSDictionary *removedShortcut;
@property(nonatomic,copy) NSArray *renderedShortcuts, *undoSnapshot;
@property(nonatomic) NSUInteger removedIndex;
@property(nonatomic,strong) NewTabLogo *logo;
@property(nonatomic,strong) NewTabSearchBox *searchBox;
@end
@implementation NewTabView
-(BOOL)isOpaque { return YES; }
-(BOOL)wantsUpdateLayer { return YES; }
-(void)updateLayer { self.layer.backgroundColor=ThemeCGColor(ThemeToolbar,self); }
-(void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; self.needsDisplay=YES; }
-(void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    self.shell=nil;
    for (NSView *v=self.superview;v;v=v.superview) {
        if ([v isKindOfClass:ShellView.class]) { self.shell=(ShellView *)v; break; }
    }
    [self setNeedsLayout:YES];
}
-(NSRect)searchRect {
    CGFloat w=NSWidth(self.bounds), h=NSHeight(self.bounds), width=ShellSearchBoxWidth(w);
    return NSMakeRect(round((w-width)/2),h-newTabRows(h,ShortcutTileSize).boxTop-NewTabBoxHeight,width,NewTabBoxHeight);
}
-(void)layout {
    [super layout];
    NSRect pill=self.searchRect;
    CGFloat w=NSWidth(self.bounds), h=NSHeight(self.bounds);
    NewTabRows rows=newTabRows(h,ShortcutTileSize);
    CGFloat logo=MIN(WordmarkWidth,MAX(1,w-48)), logoHeight=logo*WordmarkHeight/WordmarkWidth;
    self.logo.hidden=!rows.showsLogo;
    self.logo.frame=NSMakeRect(round((w-logo)/2),h-rows.logoTop-WordmarkHeight,logo,logoHeight);
    self.searchBox.frame=pill;
    // Center the capitals, not the line box, on the magnifier.
    NSTextField *field=[self viewWithTag:1];
    CGFloat line=ceil(field.intrinsicContentSize.height);
    field.frame=NSMakeRect(NSMinX(pill)+48,NSMinY(pill),MAX(1,NSWidth(pill)-96),line);
    CGFloat baseline=NSMidY(pill)-field.font.capHeight/2;
    [field setFrameOrigin:NSMakePoint(NSMinX(pill)+48,round(2*(baseline+field.firstBaselineOffsetFromTop-line))/2)];
    // The bar across the top, from the right: account, apps, Images, Gmail.
    CGFloat middle=h-28, x=w-10;
    for (NSNumber *tag in @[@7,@6,@4,@3]) {
        NSButton *button=[self viewWithTag:tag.integerValue];
        BOOL icon=tag.integerValue>=6;
        CGFloat width=icon ? 40 : ceil(button.attributedTitle.size.width)+8, height=icon ? 40 : 24;
        button.frame=NSMakeRect(x-width,middle-height/2,width,height);
        x-=width+(tag.integerValue==7 ? 4 : tag.integerValue==6 ? 11 : 7);
    }
    NSButton *clear=[self viewWithTag:5];
    clear.hidden=!field.stringValue.length;
    clear.frame=NSMakeRect(NSMaxX(pill)-44,NSMidY(pill)-18,36,36);
    [self layoutShortcuts];
}
-(void)controlTextDidChange:(NSNotification *)notification {
    NSTextField *field=notification.object;
    [self viewWithTag:5].hidden=!field.stringValue.length;
}
-(void)clearSearch:(id)sender {
    NSTextField *field=(NSTextField *)[self viewWithTag:1];
    field.stringValue=@"";
    if (field.currentEditor) field.currentEditor.string=@"";
    [self viewWithTag:5].hidden=YES;
    [self.window makeFirstResponder:field];
}
-(void)submit:(NSTextField *)field {
    self.shell.address.stringValue=field.stringValue;
    [self.shell performSelector:@selector(navigate:) withObject:field];
}
-(void)link:(NSButton *)button {
    self.shell.address.stringValue=button.tag==3 ? @"https://mail.google.com" : @"https://images.google.com";
    [self.shell performSelector:@selector(navigate:) withObject:button];
}
-(void)openGoogleURL:(NSString *)url {
    self.shell.address.stringValue=url;
    [self.shell performSelector:@selector(navigate:) withObject:self];
}
-(void)googleAccount:(id)sender {
    [self openGoogleURL:@"https://accounts.google.com/AccountChooser"];
}
-(NSMenu *)googleServicesMenu {
    NSMenu *menu=[NSMenu new];
    for (NSArray *service in @[@[@"Account",@"https://accounts.google.com/AccountChooser"],
        @[@"Search",@"https://www.google.com"],@[@"Maps",@"https://maps.google.com"],
        @[@"YouTube",@"https://www.youtube.com"],@[@"Gmail",@"https://mail.google.com"],
        @[@"Drive",@"https://drive.google.com"],@[@"Calendar",@"https://calendar.google.com"],
        @[@"Photos",@"https://photos.google.com"],@[@"Docs",@"https://docs.google.com"]]) {
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:service[0] action:@selector(googleService:) keyEquivalent:@""];
        item.target=self; item.representedObject=service[1]; [menu addItem:item];
    }
    return menu;
}
-(void)googleApps:(NSButton *)sender {
    NSMenu *menu=[self googleServicesMenu];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,NSMinY(sender.bounds)) inView:sender];
}
-(void)googleService:(NSMenuItem *)item { [self openGoogleURL:item.representedObject]; }
// Accept web URLs only. Existing stored entries remain unchanged until edited.
static NSString *shortcutURL(NSString *input) {
    NSString *value=[input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!value.length || [value rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound) return nil;
    if (![value containsString:@"://"]) value=[@"https://" stringByAppendingString:value];
    NSURLComponents *parts=[NSURLComponents componentsWithString:value];
    if (!([parts.scheme.lowercaseString isEqual:@"https"] || [parts.scheme.lowercaseString isEqual:@"http"]) ||
        !parts.host.length || parts.user.length || parts.password.length) return nil;
    return parts.URL.absoluteString;
}
-(void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
-(void)shortcutsChanged:(NSNotification *)note {
    if (!NSThread.isMainThread) {
        __weak NewTabView *weakSelf=self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf syncShortcuts]; });
    } else [self syncShortcuts];
}
-(void)syncShortcuts {
    NSArray *items=[self shortcutItems];
    BOOL expiredUndo=self.removedShortcut && ![items isEqual:self.undoSnapshot];
    if (expiredUndo) { self.removedShortcut=nil; self.undoSnapshot=nil; }
    if (expiredUndo || ![items isEqual:self.renderedShortcuts]) {
        [self rebuildShortcuts]; [self setNeedsLayout:YES]; [self setNeedsDisplay:YES];
    }
}
-(NSMutableArray *)shortcutItems {
    return [[self.shortcutDefaults arrayForKey:@"ShellNewTabShortcuts"] mutableCopy] ?: [NSMutableArray array];
}
-(void)saveShortcuts:(NSArray *)items {
    [self.shortcutDefaults setObject:items forKey:@"ShellNewTabShortcuts"];
    [NSNotificationCenter.defaultCenter postNotificationName:ShortcutsChanged object:self.shortcutDefaults];
    [self syncShortcuts];
}
-(NSModalResponse)runShortcutAlert:(NSAlert *)alert { return [alert runModal]; }
-(void)shortcutFormAtIndex:(NSInteger)index {
    NSMutableArray *items=[self shortcutItems];
    if (index>=0 && index>=(NSInteger)items.count) return;
    NSDictionary *item=index>=0 ? items[index] : nil;
    NSAlert *alert=[NSAlert new]; alert.messageText=item ? @"Edit shortcut" : @"Add shortcut";
    [alert addButtonWithTitle:@"Save"]; [alert addButtonWithTitle:@"Cancel"];
    NSView *form=[[NSView alloc] initWithFrame:NSMakeRect(0,0,300,80)];
    NSTextField *name=[[NSTextField alloc] initWithFrame:NSMakeRect(0,54,300,26)];
    name.placeholderString=@"Name"; name.stringValue=item[@"name"] ?: @""; [form addSubview:name];
    NSTextField *url=[[NSTextField alloc] initWithFrame:NSMakeRect(0,28,300,26)];
    url.placeholderString=@"Website URL"; url.stringValue=item[@"url"] ?: @""; [form addSubview:url];
    NSTextField *error=[NSTextField labelWithString:@""];
    error.frame=NSMakeRect(0,0,300,24); error.textColor=NSColor.systemRedColor; error.font=[NSFont systemFontOfSize:11]; [form addSubview:error];
    alert.accessoryView=form;
    while ([self runShortcutAlert:alert]==NSAlertFirstButtonReturn) {
        NSString *valid=shortcutURL(url.stringValue);
        if (!valid) { error.stringValue=@"Enter a valid HTTP or HTTPS website URL."; continue; }
        NSString *label=[name.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSDictionary *replacement=@{@"name":label.length ? label : valid,@"url":valid};
        // Re-read after the modal loop so another new-tab window cannot lose changes.
        NSMutableArray *current=[self shortcutItems];
        if (item) {
            if (index>=(NSInteger)current.count || ![current[index] isEqual:item]) return;
            NSUInteger position=(NSUInteger)index;
            current[position]=replacement;
        } else [current addObject:replacement];
        [self saveShortcuts:current]; return;
    }
}
-(void)addShortcut:(id)sender { [self shortcutFormAtIndex:-1]; }
-(NSUInteger)indexForShortcutMenuItem:(NSMenuItem *)item {
    NSArray *items=[self shortcutItems];
    NSDictionary *payload=item.representedObject;
    NSUInteger index=[payload[@"index"] unsignedIntegerValue];
    return index<items.count && [items[index] isEqual:payload[@"shortcut"]] ? index : NSNotFound;
}
-(void)editShortcut:(NSMenuItem *)item {
    NSUInteger index=[self indexForShortcutMenuItem:item];
    if (index!=NSNotFound) [self shortcutFormAtIndex:index];
}
-(void)removeShortcut:(NSMenuItem *)item {
    NSMutableArray *items=[self shortcutItems];
    NSUInteger index=[self indexForShortcutMenuItem:item];
    if (index==NSNotFound) return;
    self.removedShortcut=items[index]; self.removedIndex=index;
    [items removeObjectAtIndex:index]; self.undoSnapshot=items; [self saveShortcuts:items];
}
-(void)undoShortcutRemoval:(id)sender {
    if (!self.removedShortcut) return;
    NSMutableArray *items=[self shortcutItems];
    if (![items isEqual:self.undoSnapshot]) { [self syncShortcuts]; return; }
    [items insertObject:self.removedShortcut atIndex:MIN(self.removedIndex,items.count)];
    self.removedShortcut=nil; self.undoSnapshot=nil; [self saveShortcuts:items];
}
-(NSMenu *)shortcutMenuForIndex:(NSInteger)index {
    NSArray *items=[self shortcutItems];
    if (index<0 || index>=(NSInteger)items.count) return nil;
    NSMenu *menu=[NSMenu new];
    for (NSString *title in @[@"Edit shortcut",@"Remove shortcut"]) {
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:title action:[title hasPrefix:@"Edit"] ? @selector(editShortcut:) : @selector(removeShortcut:) keyEquivalent:@""];
        item.target=self; item.representedObject=@{@"index":@(index),@"shortcut":items[index]}; [menu addItem:item];
    }
    return menu;
}
-(BOOL)currentTile:(ShortcutTile *)tile {
    NSArray *items=[self shortcutItems];
    NSInteger index=tile.tag;
    return index>=0 && index<(NSInteger)items.count && [items[index] isEqual:tile.shortcutItem];
}
-(void)shortcutMenu:(NSButton *)sender {
    ShortcutTile *tile=(ShortcutTile *)sender.superview;
    if (![tile isKindOfClass:ShortcutTile.class] || ![self currentTile:tile]) { [self syncShortcuts]; return; }
    NSMenu *menu=[self shortcutMenuForIndex:sender.tag];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,NSMinY(sender.bounds)) inView:sender];
}
-(void)serviceLink:(NSButton *)sender {
    self.shell.address.stringValue=sender.identifier;
    [self.shell performSelector:@selector(navigate:) withObject:sender];
}
-(void)openShortcut:(NSButton *)sender {
    if (![sender isKindOfClass:ShortcutTile.class] || ![self currentTile:(ShortcutTile *)sender]) {
        [self syncShortcuts]; return;
    }
    self.shell.address.stringValue=((ShortcutTile *)sender).shortcutItem[@"url"];
    [self.shell performSelector:@selector(navigate:) withObject:sender];
}
-(void)rebuildShortcuts {
    for (NSView *v in self.shortcutDocument.subviews.copy) [v removeFromSuperview];
    NSArray *items=[self shortcutItems];
    self.renderedShortcuts=items;
    for (NSUInteger i=0;i<=items.count;i++) {
        BOOL add=i==items.count;
        if (add) [self addServiceTiles];
        ShortcutTile *tile=[[ShortcutTile alloc] initWithFrame:NSZeroRect];
        tile.tag=add ? -1 : (NSInteger)i;
        tile.addTile=add;
        if (!add) tile.shortcutItem=items[i];
        NSString *name=add ? @"Add shortcut" : items[i][@"name"];
        tile.shortcutName=name; tile.accessibilityLabel=name;
        tile.target=self; tile.action=add ? @selector(addShortcut:) : @selector(openShortcut:);
        if (!add) {
            ShortcutMenuButton *menu=[ShortcutMenuButton buttonWithTitle:@"" target:self action:@selector(shortcutMenu:)];
            menu.tag=i; menu.bordered=NO; menu.round=YES; menu.alphaValue=0;
            menu.image=newTabDots(20,1,3,3.4,5); menu.imagePosition=NSImageOnly;
            menu.accessibilityLabel=[NSString stringWithFormat:@"Options for %@",name];
            menu.toolTip=@"Shortcut options"; tile.menuButton=menu; [tile addSubview:menu];
        }
        [self.shortcutDocument addSubview:tile];
    }
    if (self.removedShortcut) {
        NSButton *undo=[NSButton buttonWithTitle:@"Shortcut removed · Undo" target:self action:@selector(undoShortcutRemoval:)];
        undo.bordered=NO; undo.contentTintColor=ThemeColor(ThemeTitleActive); [self.shortcutDocument addSubview:undo];
    }
    [self setNeedsLayout:YES];
}
// Tiles for Google's own services sit between the user's and Add shortcut.
-(void)addServiceTiles {
    NSArray *services=@[@[@"Gmail",@"https://mail.google.com"],@[@"YouTube",@"https://www.youtube.com"],@[@"Maps",@"https://maps.google.com"],@[@"Drive",@"https://drive.google.com"]];
    NSArray *icons=serviceIcons();
    for (NSUInteger i=0;i<MIN(services.count,icons.count);i++) {
        ShortcutTile *tile=[[ShortcutTile alloc] initWithFrame:NSZeroRect];
        tile.tag=100+i; tile.icon=icons[i];
        tile.shortcutName=services[i][0]; tile.accessibilityLabel=services[i][0]; tile.identifier=services[i][1];
        tile.target=self; tile.action=@selector(serviceLink:);
        [self.shortcutDocument addSubview:tile];
    }
}
// One centred row while the tiles fit, as Chrome's single-row layout, wrapping
// into further centred rows when they do not.
-(void)layoutShortcuts {
    CGFloat w=NSWidth(self.bounds), top=NSMinY(self.searchRect)-NewTabTilesGap;
    NSUInteger count=0;
    for (NSView *v in self.shortcutDocument.subviews) if ([v isKindOfClass:ShortcutTile.class]) count++;
    NSUInteger columns=MIN(MIN(10,MAX(3,(NSUInteger)floor(MAX(0,w-24)/ShortcutTileSize))),MAX(1,count));
    CGFloat cell=MIN(ShortcutTileSize,MAX(1,floor((w-12)/columns)));
    NSUInteger rows=(count+columns-1)/columns;
    CGFloat full=rows*ShortcutTileSize+(self.removedShortcut ? 30 : 0);
    // Rows that do not fit scroll. With no room for one, the grid hides.
    CGFloat height=MIN(full,MAX(ShortcutTileSize,top-8));
    self.shortcutScroll.hidden=top<ShortcutTileSize+8;
    self.shortcutScroll.frame=NSMakeRect(round((w-columns*cell)/2),top-height,columns*cell,height);
    self.shortcutDocument.frame=NSMakeRect(0,0,columns*cell,full);
    NSUInteger i=0;
    for (NSView *v in self.shortcutDocument.subviews) {
        if ([v isKindOfClass:ShortcutTile.class]) {
            ShortcutTile *tile=(ShortcutTile *)v;
            NSUInteger row=i/columns, col=i%columns, inRow=MIN(columns,count-row*columns);
            tile.frame=NSMakeRect((columns-inRow)*cell/2+col*cell,row*ShortcutTileSize,cell,ShortcutTileSize);
            tile.menuButton.frame=NSMakeRect(cell-30,4,28,28); i++;
        } else v.frame=NSMakeRect(0,rows*ShortcutTileSize,columns*cell,30);
    }
}
-(instancetype)initWithFrame:(NSRect)frame {
    return [self initWithFrame:frame shortcutDefaults:NSUserDefaults.standardUserDefaults];
}
-(instancetype)initWithFrame:(NSRect)frame shortcutDefaults:(NSUserDefaults *)defaults {
    if ((self=[super initWithFrame:frame])) {
        self.shortcutDefaults=defaults;
        self.wantsLayer=YES;
        self.logo=[NewTabLogo new]; [self addSubview:self.logo];
        self.searchBox=[[NewTabSearchBox alloc] initWithFrame:NSZeroRect]; [self addSubview:self.searchBox];
        NewTabField *field=[NewTabField new]; field.tag=1;
        // The caret and selection must show on a box that is white in Dark too.
        field.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
        field.textColor=ThemeColor(ThemeNewTabText); field.bordered=NO; field.drawsBackground=NO;
        field.focusRingType=NSFocusRingTypeNone;
        field.font=[NSFont systemFontOfSize:16];
        field.hint=[[NSAttributedString alloc] initWithString:@"Search Google or type a URL" attributes:@{NSFontAttributeName:field.font,NSForegroundColorAttributeName:ThemeColor(ThemeNewTabHint)}];
        field.accessibilityLabel=field.hint.string;
        field.usesSingleLineMode=YES; field.lineBreakMode=NSLineBreakByTruncatingTail;
        field.delegate=(id<NSTextFieldDelegate>)self;
        field.target=self; field.action=@selector(submit:); [self addSubview:field];
        self.searchBox.field=field;
        NewTabButton *clear=[NewTabButton buttonWithTitle:@"" target:self action:@selector(clearSearch:)];
        clear.appearance=field.appearance;
        clear.tag=5; clear.bordered=NO; clear.round=YES;
        clear.image=[NSImage imageWithSize:NSMakeSize(20,20) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            [ThemeColor(ThemeNewTabHint) setStroke];
            NSBezierPath *cross=[NSBezierPath bezierPath]; cross.lineWidth=1.8;
            [cross moveToPoint:NSMakePoint(5,5)]; [cross lineToPoint:NSMakePoint(15,15)];
            [cross moveToPoint:NSMakePoint(5,15)]; [cross lineToPoint:NSMakePoint(15,5)];
            [cross stroke]; return YES;
        }];
        clear.image.cacheMode=NSImageCacheNever; clear.imagePosition=NSImageOnly;
        clear.toolTip=@"Clear search"; clear.accessibilityLabel=clear.toolTip;
        clear.hidden=YES; [self addSubview:clear];
        self.shortcutScroll=[[NSScrollView alloc] initWithFrame:NSZeroRect];
        self.shortcutScroll.hasVerticalScroller=YES;
        self.shortcutScroll.scrollerStyle=NSScrollerStyleOverlay;
        self.shortcutScroll.drawsBackground=NO;
        self.shortcutDocument=[[ShortcutDocument alloc] initWithFrame:NSZeroRect];
        self.shortcutScroll.documentView=self.shortcutDocument;
        [self addSubview:self.shortcutScroll];
        for (NSString *name in @[@"Gmail",@"Images"]) {
            NewTabButton *link=[NewTabButton buttonWithTitle:name target:self action:@selector(link:)];
            link.tag=[name isEqual:@"Gmail"] ? 3 : 4;
            link.bordered=NO; [link setLinkTitle:name]; [self addSubview:link];
        }
        for (NSNumber *kind in @[@6,@7]) {
            BOOL account=kind.intValue==7;
            NewTabButton *button=[NewTabButton buttonWithTitle:@"" target:self action:account ? @selector(googleAccount:) : @selector(googleApps:)];
            button.tag=kind.intValue; button.bordered=NO; button.round=YES;
            button.toolTip=account ? @"Google Account" : @"Google apps";
            button.accessibilityLabel=button.toolTip;
            button.image=!account ? newTabDots(24,3,3,4,6) : [NSImage imageWithSize:NSMakeSize(32,32) flipped:NO drawingHandler:^BOOL(NSRect rect) {
                [ThemeColor(ThemeTile) setFill];
                NSBezierPath *circle=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1,1,30,30)];
                [circle fill]; [ThemeColor(ThemeToolbarSeparator) setStroke]; circle.lineWidth=1; [circle stroke];
                [ThemeColor(ThemeNewTabIcon) setFill];
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(12,17,8,8)] fill];
                NSBezierPath *body=[NSBezierPath bezierPath];
                [body moveToPoint:NSMakePoint(7,9)];
                [body curveToPoint:NSMakePoint(25,9) controlPoint1:NSMakePoint(9,19) controlPoint2:NSMakePoint(23,19)];
                [body curveToPoint:NSMakePoint(7,9) controlPoint1:NSMakePoint(20,4) controlPoint2:NSMakePoint(12,4)];
                [body fill];
                return YES;
            }];
            button.image.cacheMode=NSImageCacheNever;
            button.imagePosition=NSImageOnly; [self addSubview:button];
        }
        [self rebuildShortcuts];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(shortcutsChanged:) name:ShortcutsChanged object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(shortcutsChanged:) name:NSUserDefaultsDidChangeNotification object:nil];
    } return self;
}
-(void)openLinks:(NSButton *)sender {
    NSMenu *menu=[NSMenu new];
    for (NSString *title in @[@"Gmail",@"Images"]) {
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:title action:@selector(openLink:) keyEquivalent:@""];
        item.target=self; [menu addItem:item];
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSZeroPoint inView:sender];
}
-(void)openLink:(NSMenuItem *)item {
    self.shell.address.stringValue=[item.title isEqual:@"Gmail"] ? @"https://mail.google.com" : @"https://images.google.com";
    [self.shell performSelector:@selector(navigate:) withObject:item];
}
@end
NSView *ShellCreateNewTabView(void) {
    return [[NewTabView alloc] initWithFrame:NSZeroRect];
}
static NSColor *groupColor(NSString *name) { return ThemeGroupColor(name); }
@interface GroupButton : NSButton
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,copy) NSString *gid, *label, *color;
@property(nonatomic) BOOL collapsed;
@end
@implementation GroupButton
-(void)drawRect:(NSRect)dirty {
    [groupColor(self.color) setFill];
    NSRect pill=NSInsetRect(self.bounds,2,7);
    [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:8 yRadius:8] fill];
    // Chromium tab_group_underline.cc (main, read 2026-12-22) spans the
    // underline from the header, inset by the stroke, through the last tab.
    // It starts under the chip's leading edge with a rounded end and runs on
    // into the first member. A collapsed group shows the chip alone.
    if (!self.collapsed) {
        NSRect line=NSMakeRect(NSMinX(pill),self.isFlipped ? NSHeight(self.bounds)-2 : 0,NSWidth(self.bounds)-NSMinX(pill),2);
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(line),NSMinY(line),4,2) xRadius:1 yRadius:1] fill];
        NSRectFill(NSMakeRect(NSMinX(line)+1,NSMinY(line),NSWidth(line)-1,2));
    }
    NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
    style.lineBreakMode=NSLineBreakByTruncatingTail; style.alignment=NSTextAlignmentCenter;
    if (self.label.length) [self.label drawInRect:NSInsetRect(self.bounds,8,9) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:12],NSForegroundColorAttributeName:ThemeTextOn(groupColor(self.color)),NSParagraphStyleAttributeName:style}];
}
-(void)toggle:(id)sender { self.shell.stripFocus=YES; self.shell.focusedGroup=self.gid; [self.window makeFirstResponder:self.shell]; emit(@[@"collapse",self.shell.wid,self.gid,self.collapsed ? @"false" : @"true"]); }
// Like Chrome, a right click on the chip opens the group's bubble.
-(void)edit:(id)sender { [self.shell editGroup:self.gid from:self]; }
-(void)rightMouseDown:(NSEvent *)event { [self edit:nil]; }
-(BOOL)accessibilityPerformShowMenu { [self edit:nil]; return YES; }
// Dragging moves the chip and its tabs together; a click toggles collapse.
-(void)mouseDown:(NSEvent *)event { StripDragTrack(self,event); }
@end
static NSUInteger dropIndex(ShellView *shell, CGFloat x, NSString *skipTab, NSString *skipGroup) {
    NSMutableDictionary *tabs=[NSMutableDictionary dictionary], *groups=[NSMutableDictionary dictionary];
    for (NSView *v in shell.stripViews) {
        // `x` is in the scrolling strip, also over the pinned tabs left of it.
        NSRect frame=v.superview==shell.strip ? v.frame : [shell.strip convertRect:v.frame fromView:v.superview];
        if ([v isKindOfClass:GroupButton.class]) groups[((GroupButton *)v).gid]=[NSValue valueWithRect:frame];
        if ([v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost) {
            TabButton *tab=(TabButton *)v;
            tabs[tab.tid]=[NSValue valueWithRect:frame];
            if (tab.gid.length) groups[tab.gid]=[NSValue valueWithRect:NSUnionRect([groups[tab.gid] rectValue],frame)];
        }
    }
    NSUInteger index=0;
    for (NSArray *t in shell.tabs) {
        if ([t[0] isEqual:skipTab] || [t[5] isEqual:skipGroup]) continue;
        // Whole groups move past other groups as a unit, never through them.
        NSValue *frame=[t[5] length] && (skipGroup || [t[6] boolValue]) ? groups[t[5]] : tabs[t[0]];
        if (x>NSMidX(frame.rectValue)) index++;
    }
    return index;
}
static CGFloat chipWidth(NSString *name, CGFloat available) {
    return MIN(MIN(110, floor(available/2)),MAX(30,ceil([name sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:12]}].width)+20));
}
#import "TabSearch.h"
#import "Dropdown.h"
#import "AddressField.h"
#import "SuggestionRow.h"
@class StripDrag, GroupEditor;
@interface ShellView ()
@property(nonatomic,weak) ToolbarDropdown *activeDropdown;
@property(nonatomic,strong) TabSearchController *tabSearchController;
@property(nonatomic,strong) NSMutableDictionary *addressDrafts;
@property(nonatomic,strong) NSMutableSet<NSString *> *addressFocusTabs;
// Chromium's user_input_in_progress: any edit sets it, and submitting,
// reverting with Esc or leaving the field clears it. A restored draft that
// differs from the tab's URL counts as input. While it is set, URL updates
// leave the focused field alone.
@property(nonatomic) BOOL addressInputInProgress;
// Text last submitted from the address field. Leaving the field saves no
// draft for it, so a reload or a download doesn't bring it back.
@property(nonatomic,copy) NSString *submittedAddress;
@property(nonatomic,strong) NSView *findBar;
@property(nonatomic,strong) NSTextField *findField, *findStatus;
@property(nonatomic) NSUInteger findGeneration;
@property(nonatomic) BOOL findLimitReached;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSDictionary *> *findStash;
@property(nonatomic) ShellSecurityLevel securityLevel;
@property(nonatomic) BOOL addressTyping;
// Pinned tabs stay put in their own strip, left of the one that scrolls.
@property(nonatomic,strong) StripViewport *viewport, *pinnedViewport;
@property(nonatomic,strong) NSView *pinnedStrip;
@property(nonatomic) BOOL stripNarrow;
// After closing a tab with the mouse, the width its neighbours keep sharing
// until the pointer leaves the strip. 0 when nothing is held.
@property(nonatomic) CGFloat closingSpace;
// The last tab closed, so a scrolled strip follows its new end.
@property(nonatomic) BOOL closedLast;
@property(nonatomic,strong) NSTrackingArea *closingArea;
@property(nonatomic,strong) GroupEditor *groupEditor;
@property(nonatomic,strong) NSView *suggestionPanel;
@property(nonatomic,copy) NSArray *suggestions;
@property(nonatomic,strong) NSMutableArray<NSString *> *sessionSearches;
@property(nonatomic) NSInteger suggestionIndex;
// The rest of the first suggestion, selected inline while that row is chosen.
@property(nonatomic,copy) NSString *suggestionRest;
// What the user typed while an arrow-selected suggestion fills the field, as
// Chrome's temporary text does. nil when the field holds the user's own text.
@property(nonatomic,copy) NSString *replacedInput;
@property(nonatomic,strong) NSButton *plus, *tabSearch;
@property(nonatomic,copy) NSString *lastVisibleSelection;
@property(nonatomic) NSRect previousSelection;
@property(nonatomic) CGFloat previousWidth;
@property(nonatomic,copy) NSArray<NSButton *> *fullscreenButtons;
@property(nonatomic,strong) NSPanel *hoverPanel;
@property(nonatomic,weak) TabButton *hoverTab;
@property(nonatomic) NSTimeInterval hoverShownAt;
@property(nonatomic,copy) NSArray *lastSnapshot;
// A live tab or group drag in this strip, and the render that ends one.
@property(nonatomic,strong) StripDrag *stripDrag;
@property(nonatomic,strong) StripDrag *stripSettling;
@property(nonatomic,readonly) AddressField *addressField;
-(void)rebuild;
-(void)updateChipVisibility:(NSNotification *)note;
-(void)slideFrom:(NSMapTable<NSView *, NSValue *> *)before;
-(NSMapTable<NSView *, NSValue *> *)stripFrames;
@end
#import "TabDrag.h"
#import "GroupEditor.h"
#import "TabMenu.h"
#import "HistoryMenu.h"
@implementation ShellView
-(void)fullscreenChanged:(NSNotification *)notification {
    [self positionWindowButtons];
    [self setNeedsLayout:YES];
}
-(void)fullscreenAction:(NSButton *)button {
    if (!(self.window.styleMask & NSWindowStyleMaskFullScreen)) return;
    if (button==self.fullscreenButtons.firstObject) [self.window performClose:button];
    else [self.window toggleFullScreen:button];
}
-(void)siteInfo:(NSButton *)sender {
    if (self.showSiteInfo) self.showSiteInfo(self);
    else [self.window makeFirstResponder:self.address];
}
-(BOOL)acceptsFirstResponder { return YES; }
// Colors are dynamic, so drawn views pick up a new appearance when they redraw.
// Rebuild what holds resolved layer colors or lives in a separate window.
-(void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self dismissHover];
    if (self.suggestionPanel.superview) [self drawSuggestions];
    for (NSView *view in self.stripViews) view.needsDisplay=YES;
    for (StripViewport *v in @[self.viewport,self.pinnedViewport]) { v.leading.needsDisplay=YES; v.trailing.needsDisplay=YES; }
    self.needsDisplay=YES;
}
-(void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowDidResignKeyNotification object:nil];
    [self.dropdown removeFromSuperview];
    [self dismissHover];
    if (self.window) [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowLostKey:) name:NSWindowDidResignKeyNotification object:self.window];
    if (self.keyMonitor) { [NSEvent removeMonitor:self.keyMonitor]; self.keyMonitor=nil; }
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    for (NSString *event in @[NSWindowDidEnterFullScreenNotification,NSWindowDidExitFullScreenNotification]) {
        [center removeObserver:self name:event object:nil];
        if (self.window) [center addObserver:self selector:@selector(fullscreenChanged:) name:event object:self.window];
    }
    if (!self.window) return;
    if (!(self.window.styleMask & NSWindowStyleMaskFullSizeContentView)) {
        self.window.styleMask |= NSWindowStyleMaskFullSizeContentView;
        self.window.titleVisibility=NSWindowTitleHidden;
        self.window.titlebarAppearsTransparent=YES;
    }
    self.window.titleVisibility=NSWindowTitleHidden;
    self.window.titlebarAppearsTransparent=YES;
    __weak ShellView *positionedView=self;
    dispatch_async(dispatch_get_main_queue(), ^{ [positionedView positionWindowButtons]; });
    __weak ShellView *weakSelf=self;
    self.keyMonitor=[NSEvent addLocalMonitorForEventsMatchingMask:(NSEventMaskKeyDown|NSEventMaskLeftMouseDown|NSEventMaskRightMouseDown|NSEventMaskOtherMouseDown) handler:^NSEvent *(NSEvent *event) {
        ShellView *view=weakSelf;
        if (event.type!=NSEventTypeKeyDown) {
            ToolbarDropdown *menu=view.dropdown;
            if (menu && (event.window!=view.window || !NSPointInRect([menu convertPoint:event.locationInWindow fromView:nil],menu.bounds))) {
                NSButton *anchor=menu.anchor;
                [menu removeFromSuperview];
                if (event.window==view.window && NSPointInRect([anchor convertPoint:event.locationInWindow fromView:nil],anchor.bounds)) return nil;
            }
            return event;
        }
        if (view && event.window==view.window && [view key:event]) return nil;
        return event;
    }];
}
-(void)positionWindowButtons {
    NSWindow *window=self.window;
    BOOL fullscreen=(window.styleMask & NSWindowStyleMaskFullScreen)!=0;
    for (NSButton *button in self.fullscreenButtons) button.hidden=!fullscreen;
    if (!window || fullscreen) return;
    for (NSNumber *kind in @[@(NSWindowCloseButton),@(NSWindowMiniaturizeButton),@(NSWindowZoomButton)]) {
        NSButton *button=[window standardWindowButton:kind.integerValue];
        if (!button.superview) continue;
        CGFloat x=kind.integerValue==NSWindowCloseButton ? 19 : kind.integerValue==NSWindowMiniaturizeButton ? 39 : 59;
        NSPoint center=[button.superview convertPoint:NSMakePoint(x,NSMaxY(self.bounds)-20) fromView:self];
        NSRect frame=button.frame;
        frame.origin.x=center.x-frame.size.width/2;
        frame.origin.y=center.y-frame.size.height/2;
        if (!NSEqualRects(button.frame,frame)) [button setFrame:frame];
    }
}
-(void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self dismissHover];
    if (_keyMonitor) [NSEvent removeMonitor:_keyMonitor];
}
-(instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {

        self.viewport=[StripViewport new]; self.strip=[TabStripView new];
        self.pinnedViewport=[StripViewport new]; self.pinnedStrip=[TabStripView new];
        self.viewport.documentView=self.strip; self.pinnedViewport.documentView=self.pinnedStrip;
        self.pinnedViewport.next=self.viewport; self.pinnedViewport.hidden=YES;
        for (StripViewport *viewport in @[self.pinnedViewport,self.viewport]) {
            viewport.drawsBackground=NO; viewport.postsBoundsChangedNotifications=YES;
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(updateChipVisibility:)
                name:NSViewBoundsDidChangeNotification object:viewport];
            if (@available(macOS 14.0,*)) viewport.clipsToBounds=YES;
            [self addSubview:viewport];
        }
        self.tabSearch=[NSButton buttonWithTitle:@"⌄" target:self action:@selector(searchTabs:)];
        self.plus=[NSButton buttonWithTitle:@"+" target:self action:@selector(newTab:)];
        for (NSButton *button in @[self.tabSearch,self.plus]) {
            button.bordered=NO; button.contentTintColor=ThemeColor(ThemeIcon); [self addSubview:button];
        }
        // AppKit retracts the native title bar in full screen.
        NSMutableArray *controls=[NSMutableArray array];
        NSArray *colors=@[shade(255,95,87),ThemeColor(ThemeIconDisabled),shade(40,200,64)];
        for (NSUInteger i=0;i<3;i++) {
            NSButton *button=[NSButton buttonWithTitle:@"" target:self action:@selector(fullscreenAction:)];
            button.bordered=NO; button.hidden=YES; button.enabled=i!=1;
            button.toolTip=(@[@"Close window",@"Minimize unavailable in full screen",@"Exit full screen"])[i];
            button.accessibilityLabel=button.toolTip;
            NSColor *color=colors[i];
            button.image=[NSImage imageWithSize:NSMakeSize(12,12) flipped:NO drawingHandler:^BOOL(NSRect r) {
                [color setFill]; [[NSBezierPath bezierPathWithOvalInRect:r] fill]; return YES;
            }];
            button.image.cacheMode=NSImageCacheNever;
            button.imagePosition=NSImageOnly;
            [self addSubview:button]; [controls addObject:button];
        }
        self.fullscreenButtons=controls;
        self.siteButton=[NSButton buttonWithTitle:@"G" target:self action:@selector(siteInfo:)];
        self.siteButton.bordered=NO;
        self.siteButton.font=[NSFont boldSystemFontOfSize:17];
        self.siteButton.contentTintColor=ThemeColor(ThemeIcon);
        self.siteButton.toolTip=@"View site information";
        self.siteButton.accessibilityLabel=self.siteButton.toolTip;
        [self addSubview:self.siteButton];
        self.address=[AddressField new]; self.address.placeholderAttributedString=[[NSAttributedString alloc] initWithString:@"Search Google or type a URL" attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:15],NSForegroundColorAttributeName:ThemeColor(ThemePlaceholder)}];
        self.address.bordered=NO; self.address.drawsBackground=NO;
        self.address.usesSingleLineMode=YES;
        self.address.focusRingType=NSFocusRingTypeNone;
        self.address.textColor=ThemeColor(ThemeOmniboxText); self.address.font=[NSFont systemFontOfSize:15];
        self.address.delegate=self; self.address.target=self; self.address.action=@selector(navigate:);
        [self addSubview:self.address];
        NSArray *titles=@[@"arrow.left",@"arrow.right",@"arrow.clockwise"];
        for (NSUInteger i=0;i<titles.count;i++) {
            // Back and Forward also have a menu of pages.
            NSButton *button=[i<2 ? HistoryButton.class : NSButton.class buttonWithTitle:@"" target:self action:@selector(pageControl:)];
            button.image=[NSImage imageWithSystemSymbolName:titles[i] accessibilityDescription:nil];
            button.image=[button.image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:17 weight:NSFontWeightMedium]];
            button.imagePosition=NSImageOnly;
            button.bordered=NO; button.contentTintColor=ThemeColor(ThemeIcon);
            button.font=[NSFont systemFontOfSize:21];
            button.tag=21+i; button.toolTip=(@[@"Back",@"Forward",@"Reload"])[i];
            button.accessibilityLabel=button.toolTip;
            [self addSubview:button];
        }
        NSButton *star=[NSButton buttonWithTitle:@"" target:self action:@selector(bookmarkCurrent:)];
        star.tag=31; star.bordered=NO;
        star.image=[NSImage imageWithSystemSymbolName:@"star" accessibilityDescription:@"Bookmark this tab"];
        star.imagePosition=NSImageOnly; star.contentTintColor=ThemeColor(ThemeIcon);
        star.toolTip=@"Bookmark this tab"; [self addSubview:star];
        NSButton *downloads=[NSButton buttonWithTitle:@"" target:self action:@selector(openDownloadsFolder:)];
        downloads.tag=33; downloads.bordered=NO;
        downloads.image=[NSImage imageWithSystemSymbolName:@"arrow.down.to.line" accessibilityDescription:@"Downloads"];
        downloads.imagePosition=NSImageOnly;
        downloads.contentTintColor=ThemeColor(ThemeIcon); downloads.toolTip=@"Downloads";
        [self addSubview:downloads];
        NSButton *profile=[NSButton buttonWithTitle:@"" target:self action:@selector(localProfile:)];
        profile.tag=32; profile.bordered=NO;
        profile.image=[NSImage imageWithSystemSymbolName:@"person.crop.circle" accessibilityDescription:@"Local profile"];
        profile.imagePosition=NSImageOnly; profile.contentTintColor=ThemeColor(ThemeIcon);
        profile.toolTip=@"Local profile"; [self addSubview:profile];
        DropdownAnchor *groups=[DropdownAnchor new];
        groups.title=@""; groups.target=self; groups.action=@selector(showGroups:);
        groups.tag=35; groups.bordered=NO; groups.contentTintColor=ThemeColor(ThemeIcon);
        groups.image=[NSImage imageWithSystemSymbolName:@"square.grid.2x2" accessibilityDescription:@"Tab groups"];
        groups.imagePosition=NSImageOnly; groups.toolTip=@"Tab groups"; groups.accessibilityLabel=groups.toolTip;
        [self addSubview:groups];
        self.bookmarkNodes=@[];
        NSButton *book=[NSButton buttonWithTitle:@"All Bookmarks" target:self action:@selector(bookmarks:)];
        book.image=bookmarkFolderIcon(); book.imagePosition=NSImageLeft; book.alignment=NSTextAlignmentLeft;
        book.bordered=NO; book.contentTintColor=ThemeColor(ThemeBookmarkText); book.frame=NSMakeRect(16,0,130,20); book.tag=10; [self addSubview:book];
        DropdownAnchor *menu=[DropdownAnchor new];
        menu.title=@"⋮"; menu.target=self; menu.action=@selector(browserMenu:);
        menu.tag=30; menu.bordered=NO; menu.contentTintColor=ThemeColor(ThemeIcon);
        menu.font=[NSFont systemFontOfSize:22]; menu.toolTip=@"Browser menu"; menu.accessibilityLabel=menu.toolTip; [self addSubview:menu];
        self.content=[NSView new];
        // A page can receive a dirty rect extending into the toolbar on macOS 14+.
        if (@available(macOS 14.0, *)) self.content.clipsToBounds=YES;
        [self addSubview:self.content];
        [self setNavigationBack:NO forward:NO loading:NO reload:NO];
        // The chip's label hides while the user types, as Chrome's
        // LocationIconView does once input is in progress.
        for (NSNotificationName name in @[NSControlTextDidBeginEditingNotification,NSControlTextDidEndEditingNotification])
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(addressEditingChanged:) name:name object:nil];
    } return self;
}
// Security chip, after Chrome's location bar (checked 2026-12-22):
// components/security_state/core/security_state.cc GetSecurityLevel returns
// WARNING for an http page that is not an error page and not potentially
// trustworthy (localhost and loopback are), and DANGEROUS for a major
// certificate error. Both show "Not secure"; DANGEROUS is red.
ShellSecurityLevel ShellSecurityLevelFor(NSString *url, NSString *state, BOOL certificateError) {
    NSURL *parsed=[NSURL URLWithString:url ?: @""];
    NSString *scheme=parsed.scheme.lowercaseString;
    if (certificateError && [scheme isEqual:@"https"]) return ShellSecurityDangerous;
    if ([scheme isEqual:@"http"] && ![state hasPrefix:@"f"] && parsed.host.length && !ShellLoopbackHost(parsed.host))
        return ShellSecurityWarning;
    return ShellSecurityNone;
}
// GM3 baseline Error40 / Error80. Chrome's kColorOmniboxSecurityChipDangerous
// resolves to kColorSysError; the grayscale value is unverified.
static NSColor *securityDangerColor(void) {
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *a) {
        BOOL dark=[[a bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
        return dark ? [NSColor colorWithSRGBRed:0xF2/255.0 green:0xB8/255.0 blue:0xB5/255.0 alpha:1] :
                      [NSColor colorWithSRGBRed:0xB3/255.0 green:0x26/255.0 blue:0x1E/255.0 alpha:1];
    }];
}
-(BOOL)siteChipLabeled {
    // Chrome drops the label when the omnibox is narrow or while typing.
    return self.securityLevel!=ShellSecurityNone && !self.addressTyping && NSWidth(self.addressPill)>=300;
}
-(NSRect)siteChipFrame {
    CGFloat h=NSHeight(self.bounds), width=24;
    if (self.siteChipLabeled) {
        CGFloat text=ceil([@"\u2009Not secure" sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium]}].width);
        width=8+16+5+text+10;
    }
    return NSMakeRect(126,h-75,width,24);
}
-(void)setCertificateError:(BOOL)certificateError {
    _certificateError=certificateError;
    [self updateSiteChip];
}
-(void)setErrorURL:(NSString *)errorURL {
    if (errorURL==_errorURL || [errorURL isEqual:_errorURL]) return;
    _errorURL=[errorURL copy];
    [self updateSiteChip];
}
-(void)addressEditingChanged:(NSNotification *)note {
    if (note.object!=self.address) return;
    BOOL typing=[note.name isEqual:NSControlTextDidBeginEditingNotification];
    if (typing==self.addressTyping) return;
    self.addressTyping=typing;
    [self updateSiteChip];
}
-(void)updateSiteChip {
    NSString *url=@"", *state=@"r";
    for (NSArray *t in self.tabs) if ([t[0] isEqual:self.selected]) { url=t[2]; state=t.count>7 ? t[7] : @"r"; }
    if (self.errorURL.length) { url=self.errorURL; state=@"f"; }  // An error page.
    BOOL site=url.length && ![url isEqual:@"about:blank"];
    ShellSecurityLevel level=site ? ShellSecurityLevelFor(url,state,self.certificateError) : ShellSecurityNone;
    self.securityLevel=level;
    NSButton *b=self.siteButton;
    if (level==ShellSecurityNone) {
        b.attributedTitle=[[NSAttributedString alloc] initWithString:site ? @"" : @"G" attributes:@{
            NSFontAttributeName:[NSFont boldSystemFontOfSize:17],NSForegroundColorAttributeName:ThemeColor(ThemeIcon)}];
        b.image=site ? [NSImage imageWithSystemSymbolName:@"slider.horizontal.3" accessibilityDescription:@"Site information"] : nil;
        b.imagePosition=site ? NSImageOnly : NSNoImage;
        b.contentTintColor=ThemeColor(ThemeIcon);
        b.toolTip=@"View site information";
    } else {
        BOOL danger=level==ShellSecurityDangerous;
        NSColor *color=danger ? securityDangerColor() : ThemeColor(ThemeIcon);
        NSImageSymbolConfiguration *config=[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
        b.image=[[NSImage imageWithSystemSymbolName:danger ? @"exclamationmark.triangle.fill" : @"exclamationmark.triangle"
                           accessibilityDescription:@"Not secure"] imageWithSymbolConfiguration:config];
        b.contentTintColor=color;
        BOOL labeled=self.siteChipLabeled;
        // A thin space separates the icon from the label, as in Chrome's chip.
        b.attributedTitle=[[NSAttributedString alloc] initWithString:labeled ? @"\u2009Not secure" : @"" attributes:@{
            NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium],NSForegroundColorAttributeName:color}];
        b.imagePosition=labeled ? NSImageLeading : NSImageOnly;
        b.imageHugsTitle=YES;
        b.toolTip=@"Not secure. View site information";
    }
    b.accessibilityLabel=level==ShellSecurityNone ? @"View site information" : @"Not secure. View site information";
    if (!NSEqualRects(b.frame,self.siteChipFrame)) { [self setNeedsLayout:YES]; [self setNeedsDisplay:YES]; }
}
-(NSRect)downloadsFrame {
    return NSMakeRect(NSWidth(self.bounds)-118,NSHeight(self.bounds)-77,28,28);
}
-(NSRect)addressPill {
    CGFloat right=NSMinX(self.downloadsFrame)-10;
    return NSMakeRect(120,NSHeight(self.bounds)-81,MAX(20,right-120),36);
}
-(void)drawRect:(NSRect)dirty {
    [surface() setFill]; NSRectFill(dirty);
    CGFloat h=self.bounds.size.height,w=self.bounds.size.width;
    [ThemeColor(ThemeFrame) setFill]; NSRectFill(NSMakeRect(0,h-40,w,40));
    [ThemeColor(ThemeOmnibox) setFill];
    NSBezierPath *bar=[NSBezierPath bezierPathWithRoundedRect:self.addressPill xRadius:17 yRadius:17]; [bar fill];
    [ThemeColor(ThemeChip) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.siteChipFrame xRadius:12 yRadius:12] fill];
    if (self.address.currentEditor) {
        [ThemeColor(ThemeFocusRing) setStroke]; bar.lineWidth=2; [bar stroke];
    }
    [ThemeColor(ThemeToolbarSeparator) setFill]; NSRectFill(NSMakeRect(0,h-self.toolbarHeight,w,1));
    if (!self.bookmarksBarVisible) return;
    NSRectFill(NSMakeRect(43,h-110,2,16));
    NSRectFill(NSMakeRect(MAX(0,w-137),h-110,2,16));
}
-(void)layout {
    [super layout];
    CGFloat w=self.bounds.size.width,h=self.bounds.size.height;
    [self positionWindowButtons];
    self.tabSearch.frame=NSMakeRect(90,h-37,32,34);
    for (NSUInteger i=0;i<self.fullscreenButtons.count;i++)
        self.fullscreenButtons[i].frame=NSMakeRect(9+i*20,h-30,20,20);
    // The label depends on the pill width, so it follows window resizes.
    if ((self.securityLevel!=ShellSecurityNone) && (self.siteButton.title.length>0)!=self.siteChipLabeled) [self updateSiteChip];
    self.siteButton.frame=self.siteChipFrame;
    [self layoutAddress];
    for (NSButton *button in self.subviews) if ([button isKindOfClass:NSButton.class] && button.tag >= 21 && button.tag <= 23)
        button.frame=NSMakeRect(7+(button.tag-21)*36,h-77,32,28);
    [self viewWithTag:33].frame=self.downloadsFrame;
    [self viewWithTag:35].frame=NSMakeRect(6,h-117,28,28);
    [self viewWithTag:32].frame=NSMakeRect(w-86,h-77,28,28);
    [self viewWithTag:30].frame=NSMakeRect(w-46,h-79,36,32);
    [self viewWithTag:10].frame=NSMakeRect(MAX(0,w-120),h-115,116,24);
    [self layoutBookmarks];
    self.content.frame=NSMakeRect(0,0,w,MAX(0,h-self.toolbarHeight));
    // The find bar hangs below the toolbar, whose height follows the bookmarks bar.
    if (self.findBar) [self.findBar setFrameOrigin:NSMakePoint(NSMinX(self.findBar.frame),NSMaxY(self.content.frame)-NSHeight(self.findBar.frame)-4)];
    [self rebuild];
    if (self.suggestionPanel) [self drawSuggestions];
}
// The address takes the star's place while the star is hidden.
-(void)layoutAddress {
    CGFloat textHeight=ceil(self.address.intrinsicContentSize.height);
    NSRect pill=self.addressPill;
    NSView *star=[self viewWithTag:31];
    star.frame=NSMakeRect(NSMaxX(pill)-38,NSMidY(pill)-14,28,28);
    CGFloat left=NSMaxX(self.siteChipFrame)+8, right=star.hidden ? NSMaxX(pill)-14 : NSMinX(star.frame)-8;
    NSRect frame=NSMakeRect(left,round(NSMidY(pill)-textHeight/2),MAX(1,right-left),textHeight);
    if (!NSEqualRects(frame,self.address.frame)) self.address.frame=frame;
    NSString *hint=NSWidth(frame)<210 ? @"Search or type" : @"Search Google or type a URL";
    if (![self.address.placeholderAttributedString.string isEqual:hint])
        self.address.placeholderAttributedString=[[NSAttributedString alloc] initWithString:hint attributes:@{
            NSFontAttributeName:[NSFont systemFontOfSize:15],NSForegroundColorAttributeName:ThemeColor(ThemePlaceholder)}];
}
-(void)dismissHover {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showHover:) object:nil];
    if (self.hoverPanel) {
        self.hoverShownAt=NSProcessInfo.processInfo.systemUptime;
        [self.hoverPanel.parentWindow removeChildWindow:self.hoverPanel];
        [self.hoverPanel orderOut:nil]; self.hoverPanel=nil;
    }
    self.hoverTab=nil;
}
-(void)queueHover:(NSView *)view {
    [self dismissHover];
    if (![view isKindOfClass:TabButton.class] || !self.window.isKeyWindow) return;
    self.hoverTab=(TabButton *)view;
    NSTimeInterval elapsed=NSProcessInfo.processInfo.systemUptime-self.hoverShownAt;
    [self performSelector:@selector(showHover:) withObject:view afterDelay:elapsed<0.6 ? 0.10 : 0.65];
}
-(void)showHover:(TabButton *)tab {
    if (self.hoverTab!=tab || !tab.hovered || tab.animationGhost || !self.window.isKeyWindow ||
        ![self.stripViews containsObject:tab] || NSIsEmptyRect(tab.visibleRect)) return;
    NSString *title=hoverTitle(tab.title,tab.siteLabel,tab.localName);
    CGFloat width=260, height=70;
    ThemeFillView *content=[[ThemeFillView alloc] initWithFrame:NSMakeRect(0,0,width,height)];
    content.wantsLayer=YES;
    content.fill=ThemePopup; content.edge=YES;
    content.layer.cornerRadius=10;
    NSTextField *heading=[NSTextField labelWithString:title];
    heading.font=[NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    heading.textColor=ThemeColor(ThemePopupText); heading.lineBreakMode=NSLineBreakByTruncatingTail;
    heading.frame=NSMakeRect(14,39,width-28,20); [content addSubview:heading];
    NSTextField *site=[NSTextField labelWithString:tab.siteLabel ?: @"New tab"];
    site.font=[NSFont systemFontOfSize:12]; site.textColor=ThemeColor(ThemePopupSecondary);
    site.lineBreakMode=NSLineBreakByTruncatingMiddle; site.frame=NSMakeRect(14,13,width-28,20); [content addSubview:site];
    NSPanel *panel=[[NSPanel alloc] initWithContentRect:content.bounds
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    panel.releasedWhenClosed=NO; panel.opaque=NO; panel.backgroundColor=NSColor.clearColor;
    // A separate window: match the browser window, not just the app.
    panel.appearance=self.effectiveAppearance;
    panel.hasShadow=YES; panel.ignoresMouseEvents=YES; panel.contentView=content;
    NSRect anchor=[tab convertRect:tab.bounds toView:nil];
    anchor=[self.window convertRectToScreen:anchor];
    NSScreen *screen=self.window.screen ?: NSScreen.mainScreen;
    NSRect visible=screen.visibleFrame;
    CGFloat x=MIN(NSMaxX(visible)-width,MAX(NSMinX(visible),NSMinX(anchor)+8));
    CGFloat y=MIN(NSMaxY(visible)-height,MAX(NSMinY(visible),NSMinY(anchor)-height-3));
    [panel setFrameOrigin:NSMakePoint(x,y)];
    self.hoverPanel=panel;
    [self.window addChildWindow:panel ordered:NSWindowAbove]; [panel orderFront:nil];
}
-(void)windowLostKey:(NSNotification *)note { [self dismissHover]; [self.dropdown removeFromSuperview]; }
// Keep the entire strip in document coordinates for scrolling, keyboard
// traversal and drops. Do not expose fragments of chips as clickable labels.
-(void)updateChipVisibility:(NSNotification *)note {
    NSRect visible=self.viewport.bounds;
    for (NSView *view in self.strip.subviews) {
        // The chip of a dragged group stays visible while it follows the pointer.
        if ([view isKindOfClass:GroupButton.class])
            view.hidden=![self.stripDrag.block containsObject:view] &&
                (NSMinX(view.frame)<NSMinX(visible) || NSMaxX(view.frame)>NSMaxX(visible));
    }
    [self.pinnedViewport updateEdges];
    [self.viewport updateEdges];
}
-(NSArray<NSView *> *)stripViews {
    NSArray *pinned=self.pinnedStrip.subviews;
    return pinned.count ? [pinned arrayByAddingObjectsFromArray:self.strip.subviews] : self.strip.subviews;
}
// Reuse buttons by tab and group ID so a title change repaints one tab
// instead of recreating the strip. Animation ghosts are dropped, as before.
-(void)rebuild {
    NSMutableDictionary<NSString *, TabButton *> *oldTabs=[NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, GroupButton *> *oldGroups=[NSMutableDictionary dictionary];
    for (NSView *v in self.stripViews) {
        if ([v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost) oldTabs[((TabButton *)v).tid]=(TabButton *)v;
        else if ([v isKindOfClass:GroupButton.class]) oldGroups[((GroupButton *)v).gid]=(GroupButton *)v;
    }
    TabButton *hovered=self.hoverTab;
    NSRect hoveredFrame=hovered.frame;
    NSString *hoveredTitle=hovered.title, *hoveredURL=hovered.url;
    NSUInteger pinned=0, visible=0;
    for (NSArray *t in self.tabs) if (tabIsPinned(t)) pinned++;
    // Pinned tabs take what they need, short of room for the selected tab.
    CGFloat region=MAX(0,NSWidth(self.bounds)-StripMargins), top=NSHeight(self.bounds)-40;
    CGFloat pinnedLength=pinned*StripPinnedWidth;
    CGFloat pinnedWidth=MIN(pinnedLength,pinned<self.tabs.count ? MAX(0,region-StripActiveMinimum) : region);
    CGFloat available=region-pinnedWidth, headers=0;
    BOOL activeHere=NO;
    NSString *previous=@"";
    for (NSArray *t in self.tabs) {
        if ([t[5] length] && ![t[5] isEqual:previous]) headers+=chipWidth(t[3],available);
        previous=t[5];
        if ([t[6] boolValue] || tabIsPinned(t)) continue;
        visible++;
        if ([t[0] isEqual:self.selected]) activeHere=YES;
    }
    CGFloat space=self.closingSpace>0 ? MIN(self.closingSpace,available) : available;
    StripWidths fit=StripFit(space-headers,visible,activeHere);
    self.stripNarrow=fit.narrow;
    BOOL resized=self.previousWidth!=available;
    self.previousWidth=available;
    NSRect pinnedFrame=NSMakeRect(StripLeft,top,pinnedWidth,40), frame=NSMakeRect(StripLeft+pinnedWidth,top,available,40);
    if (!NSEqualRects(self.pinnedViewport.frame,pinnedFrame)) self.pinnedViewport.frame=pinnedFrame;
    if (!NSEqualRects(self.viewport.frame,frame)) self.viewport.frame=frame;
    self.pinnedViewport.hidden=!pinned;
    NSMutableArray<NSView *> *views=[NSMutableArray arrayWithCapacity:self.tabs.count+8], *pinnedViews=[NSMutableArray arrayWithCapacity:pinned];
    NSUInteger i=0, extra=fit.extra;
    CGFloat x=0, pinnedX=0;
    NSView *selected=nil, *header=nil, *selectedHeader=nil;
    previous=@"";
    for (NSArray *t in self.tabs) {
        if ([t[5] length] && ![t[5] isEqual:previous]) {
            CGFloat hw=chipWidth(t[3],available);
            GroupButton *g=oldGroups[t[5]];
            if (g) [oldGroups removeObjectForKey:t[5]];
            else {
                g=[[GroupButton alloc] initWithFrame:NSMakeRect(x,0,hw,34)];
                g.identifier=[@"group:" stringByAppendingString:t[5]];
                g.shell=self; g.gid=t[5]; g.target=g; g.action=@selector(toggle:); g.bordered=NO;
            }
            header=g;
            if (![g.label isEqual:t[3]] || ![g.color isEqual:t[4]] || g.collapsed!=[t[6] boolValue]) {
                g.label=t[3]; g.color=t[4]; g.collapsed=[t[6] boolValue];
                g.toolTip=[t[3] length] ? t[3] : @"Unnamed group";
                [g setNeedsDisplay:YES];
            }
            g.frame=NSMakeRect(x,0,hw,34);
            [views addObject:g]; x+=hw;
        }
        previous=t[5];
        if ([t[6] boolValue]) { i++; continue; }
        BOOL active=[t[0] isEqual:self.selected], pin=i<pinned && tabIsPinned(t);
        CGFloat width=StripPinnedWidth;
        if (!pin) {
            width=active ? fit.active : fit.inactive;
            if (extra && !(active && fit.narrow)) { width++; extra--; }
        }
        NSRect place=NSMakeRect(pin ? pinnedX : x,0,width,34);
        TabButton *b=oldTabs[t[0]];
        if (b) [oldTabs removeObjectForKey:t[0]];
        else {
            b=[[TabButton alloc] initWithFrame:place];
            b.shell=self; b.tid=t[0];
            // Hover cards replace native tooltips for tabs. Group names are on the chip.
            b.bordered=NO; b.lineBreakMode=NSLineBreakByTruncatingTail;
        }
        [b configure:t active:active separator:(i+1<self.tabs.count && ![self.tabs[i+1][0] isEqual:self.selected])];
        b.frame=place;
        if (active) { selected=b; if (b.gid.length) selectedHeader=header; }
        if (pin) { [pinnedViews addObject:b]; pinnedX+=width; }
        else { [views addObject:b]; x+=width; }
        i++;
    }
    // While closing with the mouse, the end of a scrolled strip stays put too.
    CGFloat document=MAX(available,x);
    if (self.closingSpace>0 && !self.closedLast) document=MAX(document,NSMaxX(self.viewport.bounds));
    self.viewport.length=x; self.pinnedViewport.length=pinnedX;
    [self.strip setFrameSize:NSMakeSize(document,40)];
    [self.pinnedStrip setFrameSize:NSMakeSize(MAX(pinnedWidth,pinnedX),40)];
    self.plus.frame=NSMakeRect(StripLeft+pinnedWidth+MIN(x,available),top,36,34);
    if (![self.pinnedStrip.subviews isEqualToArray:pinnedViews]) self.pinnedStrip.subviews=pinnedViews;
    if (![self.strip.subviews isEqualToArray:views]) self.strip.subviews=views;
    // Keep an open hover card unless its tab moved, changed title or site, or went away.
    if (hovered && (!hovered.superview || !NSEqualRects(hovered.frame,hoveredFrame) ||
                    ![hovered.title isEqual:hoveredTitle] || ![hovered.url isEqual:hoveredURL]))
        [self dismissHover];
    BOOL switched=![self.lastVisibleSelection isEqual:self.selected];
    if (selected && !self.stripDrag && (switched || (!(self.closingSpace>0) && (resized || !NSEqualRects(selected.frame,self.previousSelection)))))
    {
        NSRect target=selected.frame;
        // Its group's chip too, if both fit between the marks.
        if (selectedHeader && NSWidth(NSUnionRect(target,selectedHeader.frame))+2*StripEdgeWidth<=available)
            target=NSUnionRect(target,selectedHeader.frame);
        [(StripViewport *)selected.superview.superview reveal:target];
    }
    // Closing tabs or a wider window can leave the strip scrolled past its end.
    for (StripViewport *v in @[self.pinnedViewport,self.viewport]) [v scrollTo:NSMinX(v.bounds) animated:NO];
    [self updateChipVisibility:nil];
    self.previousSelection=selected.frame;
    self.lastVisibleSelection=self.selected;
    // A render mid-drag: lay the live order over the model again.
    [self.stripDrag stripRebuilt];
}
-(NSMapTable<NSView *, NSValue *> *)stripFrames {
    NSMapTable *frames=[NSMapTable strongToStrongObjectsMapTable];
    for (NSView *v in self.stripViews)
        if (isLiveTab(v) || [v isKindOfClass:GroupButton.class]) [frames setObject:[NSValue valueWithRect:v.frame] forKey:v];
    return frames;
}
// Slide the views in sight from where they were to where a rebuild put them.
-(void)slideFrom:(NSMapTable<NSView *, NSValue *> *)before {
    if (reduceMotion()) return;
    for (NSView *v in self.stripViews) {
        NSValue *was=[before objectForKey:v];
        if (!was || NSEqualRects(was.rectValue,v.frame) || !(isLiveTab(v) || [v isKindOfClass:GroupButton.class])) continue;
        NSRect target=v.frame, visible=v.superview.visibleRect;
        if (!NSIntersectsRect(target,visible) && !NSIntersectsRect(was.rectValue,visible)) continue;
        v.frame=was.rectValue;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration=StripSlideDuration;
            v.animator.frame=target;
        } completionHandler:nil];
    }
}
// The Tab groups menu lists grouped tabs' IDs and titles under each group's
// name and color. Loading, audio, address and ungrouped-tab changes leave it open.
static NSArray *groupMenuFields(NSArray *tabs) {
    NSMutableArray *fields=[NSMutableArray arrayWithCapacity:tabs.count];
    for (NSArray *t in tabs) if ([t[5] length]) [fields addObject:@[t[0],t[1],t[3],t[4],t[5]]];
    return fields;
}
-(void)apply:(NSArray *)p {
    // The host re-sends every window after any change. An identical snapshot
    // changes nothing here, so skip the strip, address and bookmark work.
    if ([p isEqualToArray:self.lastSnapshot]) return;
    self.lastSnapshot=p;
    NSArray *oldTabs=self.tabs;
    NSMutableDictionary *oldFrames=[NSMutableDictionary dictionary];
    NSMutableArray<TabButton *> *oldViews=[NSMutableArray array];
    for (NSView *v in self.stripViews) if ([v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost) {
        oldFrames[((TabButton *)v).tid]=[NSValue valueWithRect:v.frame];
        [oldViews addObject:(TabButton *)v];
    }
    NSString *old=self.selected;
    NSString *previousURL=@"";
    for (NSArray *t in self.tabs) if ([t[0] isEqual:old]) previousURL=t[2];
    if (!self.addressDrafts) self.addressDrafts=[NSMutableDictionary dictionary];
    if (old.length && ![old isEqual:p[2]] && self.address.currentEditor)
        [self keepDraft:self.typedAddress forTab:old url:previousURL];
    if (old.length && ![old isEqual:p[2]]) [self noteAddressFocusForTab:old];
    self.wid=p[1]; self.selected=p[2];
    NSMutableArray *tabs=[NSMutableArray array];
    for (NSUInteger i=3;i<p.count;i++) {
        NSArray *f=[p[i] componentsSeparatedByString:@"|"];
        if (f.count==8) [tabs addObject:@[f[0],decode(f[1]),decode(f[2]),decode(f[3]),decode(f[4]),f[5],f[6],f[7]]];
        else if (f.count==7) [tabs addObject:@[f[0],decode(f[1]),decode(f[2]),decode(f[3]),decode(f[4]),f[5],f[6]]];
        else if (f.count==5) [tabs addObject:@[f[0],decode(f[1]),decode(f[2]),decode(f[3]),decode(f[4]),@"",@"0"]];
    }
    if (![old isEqual:self.selected]) { [self stashFindForTab:old]; [self hideSuggestions]; }
    if (self.dropdown.anchor.tag==35 && (![old isEqual:self.selected] || ![groupMenuFields(oldTabs) isEqual:groupMenuFields(tabs)]))
        [self.dropdown removeFromSuperview];
    if (self.closingSpace>0) [self narrowHoldFrom:oldTabs to:tabs selected:old];
    self.tabs=tabs;
    if ([old isEqual:self.selected]) {
        for (NSArray *tab in tabs) if ([tab[0] isEqual:self.selected] && ![tab[2] isEqual:previousURL]) [self closeFind];
    }
    [self pruneFindStash];
    NSMutableSet *live=[NSMutableSet set];
    for (NSArray *t in tabs) {
        [live addObject:t[0]];
        if (self.addressDrafts[t[0]] && ![self.addressDrafts[t[0]][@"url"] isEqual:t[2]])
            [self.addressDrafts removeObjectForKey:t[0]];
    }
    for (NSString *key in self.addressDrafts.allKeys) if (![live containsObject:key]) [self.addressDrafts removeObjectForKey:key];
    [self.addressFocusTabs intersectSet:live];
    if (self.tabSearchController.popover.shown) [self.tabSearchController refresh];
    NSString *url=@"";
    for (NSArray *t in tabs) if ([t[0] isEqual:self.selected]) url=t[2];
    [self updateSiteChip];
    [self updateStar];
    // While the user edits this tab's address, a new URL replaces the text
    // only if no input is in progress, and then selects it all, as in Chrome.
    // A tab switch while the field keeps focus is not a new focus: the text
    // changes and the caret goes to the end.
    NSText *editing=[old isEqual:self.selected] ? self.address.currentEditor : nil;
    if (![old isEqual:self.selected] || !editing || (![previousURL isEqual:url] && !self.addressInputInProgress)) {
        if (![previousURL isEqual:url] && [old isEqual:self.selected])
            [self.addressDrafts removeObjectForKey:self.selected];
        BOOL blank=!url.length || [url isEqual:@"about:blank"];
        NSString *draft=self.addressDrafts[self.selected][@"text"], *committed=blank ? @"" : url;
        self.replacedInput=nil;
        if (!draft && !self.address.currentEditor) [self.addressField showURL:committed];
        else self.address.stringValue=draft ?: committed;
        if (self.address.currentEditor) ((NSText *)self.address.currentEditor).string=self.address.stringValue;
        if (editing) [editing setSelectedRange:NSMakeRange(0,editing.string.length)];
        else if (self.address.currentEditor) self.addressInputInProgress=[self addressDraftIsInput];
        if (!self.address.currentEditor) [self styleAddress];
        [self updateStarVisibility];
        if (blank && ![old isEqual:self.selected] && self.window.isKeyWindow) {
            [self.window makeFirstResponder:self.address];
            [self.address selectText:nil];
        }
    }
    [self rebuild];
    [self.groupEditor refresh];
    if (oldTabs.count && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        NSMutableSet *visibleIDs=[NSMutableSet set];
        for (NSView *v in self.stripViews) if ([v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost)
            [visibleIDs addObject:((TabButton *)v).tid];
        for (TabButton *ghost in oldViews) {
            if ([visibleIDs containsObject:ghost.tid]) continue;
            ghost.animationGhost=YES;
            [ghost.pinned ? self.pinnedStrip : self.strip addSubview:ghost];
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
                context.duration=0.12;
                ghost.animator.alphaValue=0;
            } completionHandler:^{ [ghost removeFromSuperview]; }];
        }
        BOOL reordered=oldTabs.count==tabs.count;
        if (reordered) {
            NSMutableSet *oldIDs=[NSMutableSet set], *newIDs=[NSMutableSet set];
            for (NSArray *t in oldTabs) [oldIDs addObject:t[0]];
            for (NSArray *t in tabs) [newIDs addObject:t[0]];
            reordered=[oldIDs isEqual:newIDs] && ![[oldTabs valueForKey:@"description"] isEqual:[tabs valueForKey:@"description"]];
        }
        // A drag animates its own drop, and slides tabs itself while it lasts.
        if (self.stripDrag || self.stripSettling) reordered=NO;
        if (reordered) for (NSView *v in self.stripViews) {
            if (![v isKindOfClass:TabButton.class] || ((TabButton *)v).animationGhost) continue;
            NSValue *value=oldFrames[((TabButton *)v).tid];
            if (!value) continue;
            // Neighbours can differ in width by a point, and by more when
            // the selection moves too. A tab that was just pinned or
            // unpinned changed strips, so its old place means nothing here.
            NSRect destination=v.frame, start=value.rectValue;
            if (NSMinX(start)==NSMinX(destination) || (NSWidth(start)==StripPinnedWidth)!=(NSWidth(destination)==StripPinnedWidth)) continue;
            start.size=destination.size;
            v.frame=start;
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
                context.duration=0.16;
                v.animator.frame=destination;
            } completionHandler:nil];
        }
        NSSet *previous=[NSSet setWithArray:oldFrames.allKeys];
        for (NSView *view in self.stripViews) {
            if (![view isKindOfClass:TabButton.class] || ((TabButton *)view).animationGhost) continue;
            TabButton *tab=(TabButton *)view;
            if ([previous containsObject:tab.tid]) continue;
            tab.alphaValue=0;
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
                context.duration=0.15;
                tab.animator.alphaValue=1;
            } completionHandler:nil];
        }
    }
    [self menusDidApply];
    [self layoutBookmarks];
}
// Chromium views/tabs/tab_container.cc (adc13e779c62) UpdateClosingModeOnRemovedTab:
// a closed tab takes its width with it, so the rest keep theirs and the next
// one arrives under the pointer. Closing the last tab lets the others share
// its room, which puts the new last close button there instead.
-(void)closeTabWithMouse:(NSString *)tid {
    if (!(self.closingSpace>0) && self.viewport.length>0) {
        self.closingSpace=self.viewport.length;
        // Chrome's kTabStripAnimationVSlop and HSlop: 40 points below the
        // strip, and 60 past its end for the + button.
        NSRect strip=NSUnionRect(self.pinnedViewport.frame,self.viewport.frame);
        strip.origin.y-=40; strip.size.height+=40; strip.size.width+=60;
        self.closingArea=[[NSTrackingArea alloc] initWithRect:strip
            options:NSTrackingMouseEnteredAndExited|NSTrackingActiveAlways|NSTrackingAssumeInside owner:self userInfo:nil];
        [self addTrackingArea:self.closingArea];
    }
    emit(@[@"close",self.wid,tid]);
}
-(void)endHold {
    self.closingSpace=0; self.closedLast=NO;
    if (self.closingArea) [self removeTrackingArea:self.closingArea];
    self.closingArea=nil;
}
-(void)mouseExited:(NSEvent *)event {
    if (!self.closingArea || event.trackingArea!=self.closingArea) { [super mouseExited:event]; return; }
    [self endHold];
    NSMapTable *before=self.stripDrag ? nil : self.stripFrames;
    [self rebuild];
    if (before) [self slideFrom:before];
}
-(void)narrowHoldFrom:(NSArray *)old to:(NSArray *)tabs selected:(NSString *)selected {
    NSMutableSet *live=[NSMutableSet set], *known=[NSMutableSet set];
    CGFloat available=NSWidth(self.viewport.bounds), lost=0;
    NSMutableDictionary<NSString *, NSNumber *> *widths=[NSMutableDictionary dictionary];
    for (NSView *v in self.strip.subviews) if (isLiveTab(v)) widths[((TabButton *)v).tid]=@(NSWidth(v.frame));
    NSUInteger count=0;
    CGFloat headers=0;
    NSString *group=@"", *next=self.lastSnapshot[2];
    for (NSArray *t in old) [known addObject:t[0]];
    for (NSArray *t in tabs) {
        [live addObject:t[0]];
        // A new tab ends the hold, as in Chrome.
        if (![known containsObject:t[0]]) { [self endHold]; return; }
        if ([t[5] length] && ![t[5] isEqual:group]) headers+=chipWidth(t[3],available);
        group=t[5];
        if (![t[6] boolValue] && !tabIsPinned(t)) count++;
    }
    NSString *last=nil;
    for (NSArray *t in old) if (widths[t[0]]) last=t[0];
    BOOL inner=NO;
    for (NSArray *t in old) {
        NSString *tid=t[0];
        if (!widths[tid] || [live containsObject:tid] || [tid isEqual:last]) continue;
        inner=YES;
        // The next selected tab takes over the selected width.
        BOOL handed=self.stripNarrow && [tid isEqual:selected] && widths[next];
        lost+=widths[handed ? next : tid].doubleValue;
    }
    if (inner) {
        group=@"";
        for (NSArray *t in old) {
            if ([t[5] length] && ![t[5] isEqual:group]) lost+=chipWidth(t[3],available);
            group=t[5];
        }
        lost-=headers;
    }
    self.closedLast=last && ![live containsObject:last];
    self.closingSpace-=lost;
    if (count<=1 || self.closingSpace>=headers+count*StripTabWidth) [self endHold];
}
-(void)editGroup:(NSString *)gid from:(NSView *)chip {
    [self dismissHover];
    [self.groupEditor dismiss];
    self.groupEditor=[[GroupEditor alloc] initWithShell:self group:gid];
    [self.groupEditor show:chip];
}
-(void)groupCurrentTab:(id)sender {
    if (self.selected.length) emit(@[@"groupnew",self.wid,self.selected,@"",encode(@"blue")]);
}
-(NSMenu *)tabGroupsMenu {
    NSMenu *menu=[[NSMenu alloc] initWithTitle:@"Tab groups"];
    NSMenuItem *create=[menu addItemWithTitle:@"Create new tab group" action:@selector(groupCurrentTab:) keyEquivalent:@""];
    create.target=self; create.toolTip=@"⌃⌘P";
    create.image=dropdownIcon(@"plus.square.on.square");
    NSMutableDictionary<NSString *,NSMenu *> *groups=[NSMutableDictionary dictionary];
    for (NSArray *tab in self.tabs) {
        NSString *gid=tab[5];
        if (!gid.length) continue;
        NSMenu *list=groups[gid];
        if (!list) {
            if (!groups.count) [menu addItem:NSMenuItem.separatorItem];
            NSString *name=[tab[3] length] ? tab[3] : @"Unnamed group";
            NSMenuItem *item=[menu addItemWithTitle:name action:nil keyEquivalent:@""];
            item.image=groupDot(tab[4]);
            list=[[NSMenu alloc] initWithTitle:name];
            item.submenu=list;
            groups[gid]=list;
        }
        NSMenuItem *member=[list addItemWithTitle:[tab[1] length] ? tab[1] : @"New Tab" action:@selector(chooseTab:) keyEquivalent:@""];
        member.target=self; member.representedObject=tab[0];
        if ([tab[0] isEqual:self.selected]) member.state=NSControlStateValueOn;
    }
    return menu;
}
-(void)showGroups:(DropdownAnchor *)sender {
    [self displayDropdown:self.tabGroupsMenu anchor:sender];
}
// Detached views may survive until the event autorelease pool drains.
-(ToolbarDropdown *)dropdown {
    ToolbarDropdown *menu=self.activeDropdown;
    return menu.superview==self ? menu : nil;
}
-(void)displayDropdown:(NSMenu *)menu anchor:(DropdownAnchor *)sender {
    BOOL toggle=self.dropdown.anchor==sender;
    [self.dropdown removeFromSuperview];
    if (toggle) return;
    [self hideSuggestions];
    [self dismissHover];
    ToolbarDropdown *panel=[ToolbarDropdown new];
    panel.root=menu; panel.anchor=sender;
    panel.hasVerticalScroller=YES;
    panel.scrollerStyle=NSScrollerStyleOverlay;
    panel.autohidesScrollers=YES;
    panel.backgroundColor=ThemeColor(ThemeMenu);
    panel.wantsLayer=YES; panel.layer.cornerRadius=12; panel.layer.masksToBounds=YES;
    panel.layer.borderWidth=1; panel.layer.borderColor=ThemeCGColor(ThemePopupEdge,self);
    [self addSubview:panel];
    self.activeDropdown=panel;
    [panel show:menu];
}
-(void)setFrameSize:(NSSize)size {
    if (size.width!=NSWidth(self.frame)) [self endHold];
    if (!NSEqualSizes(self.frame.size,size)) [self.dropdown removeFromSuperview];
    [super setFrameSize:size];
}
-(void)releaseTabSearch:(TabSearchController *)controller {
    if (self.tabSearchController==controller) self.tabSearchController=nil;
}
-(void)searchTabs:(id)sender {
    [self dismissHover];
    [self hideSuggestions];
    if (!self.tabSearchController) {
        self.tabSearchController=[TabSearchController new];
        self.tabSearchController.shell=self;
    }
    [self.tabSearchController show:self.tabSearch];
}
-(void)chooseTab:(NSMenuItem *)item {
    [self selectTabID:item.representedObject];
}
-(void)setNavigationBack:(BOOL)back forward:(BOOL)forward loading:(BOOL)loading reload:(BOOL)reload {
    NSButton *backButton=(NSButton *)[self viewWithTag:21];
    NSButton *forwardButton=(NSButton *)[self viewWithTag:22];
    NSButton *reloadButton=(NSButton *)[self viewWithTag:23];
    backButton.enabled=back; forwardButton.enabled=forward;
    backButton.contentTintColor=ThemeColor(back ? ThemeIcon : ThemeIconDisabled);
    forwardButton.contentTintColor=ThemeColor(forward ? ThemeIcon : ThemeIconDisabled);
    self.navigationLoading=loading; reloadButton.enabled=loading || reload;
    reloadButton.contentTintColor=ThemeColor(reloadButton.enabled ? ThemeIcon : ThemeIconDisabled);
    NSString *symbol=loading ? @"xmark" : @"arrow.clockwise";
    reloadButton.image=[[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:17 weight:NSFontWeightMedium]];
    reloadButton.toolTip=loading ? @"Stop loading" : @"Reload";
    reloadButton.accessibilityLabel=reloadButton.toolTip;
}
-(void)pageControl:(NSButton *)sender {
    if (!sender.enabled) return;
    if (sender.tag==23 && self.navigationLoading) { if (self.stopNavigation) self.stopNavigation(); return; }
    if (self.selected.length) emit(@[(@[@"back",@"forward",@"reload"])[sender.tag-21],self.wid,self.selected]);
}
-(void)layoutBookmarks {
    for (NSView *v in self.subviews.copy)
        if ((v.tag >= 1000 && v.tag < 2000) || v.tag==34) [v removeFromSuperview];
    BOOL bar=self.bookmarksBarVisible;
    [self viewWithTag:10].hidden=!bar; [self viewWithTag:35].hidden=!bar;
    if (!bar) { if (self.dropdown.anchor.tag==35) [self.dropdown removeFromSuperview]; return; }
    // The first button starts one gap after the divider.
    CGFloat x=45+BookmarkGap, y=self.bounds.size.height-115;
    CGFloat limit=MAX(x,self.bounds.size.width-137-BookmarkGap);
    NSMutableArray<NSDictionary *> *nodes=[NSMutableArray array];
    for (NSDictionary *node in self.bookmarkNodes)
        if ([node isKindOfClass:NSDictionary.class] && [node[@"title"] isKindOfClass:NSString.class]) [nodes addObject:node];
    // Titles past the end of the bar are never measured.
    NSFont *font=[NSFont systemFontOfSize:13];
    NSMutableArray<NSNumber *> *widths=[NSMutableArray array];
    CGFloat end=x;
    for (NSDictionary *node in nodes) {
        CGFloat width=bookmarkWidth(node[@"title"],font);
        [widths addObject:@(width)];
        end+=MIN(BookmarkMaxWidth,width);
        if (end>limit) break;
        end+=BookmarkGap;
    }
    if (end>limit) limit-=32;
    NSUInteger index=0;
    for (;index<nodes.count && index<1000;index++) {
        NSDictionary *node=nodes[index];
        CGFloat full=widths[index].doubleValue, width=MIN(BookmarkMaxWidth,full);
        if (x+width>limit) break;
        BookmarkButton *button=[BookmarkButton new];
        BookmarkCell *cell=[BookmarkCell new];
        cell.lineBreakMode=NSLineBreakByTruncatingTail; cell.usesSingleLineMode=YES;
        button.cell=cell;
        button.title=node[@"title"]; button.target=self; button.action=@selector(bookmarkClicked:);
        button.tag=1000+index; button.payload=node;
        button.bordered=NO; button.contentTintColor=ThemeColor(ThemeBookmarkText);
        button.font=font; button.alignment=NSTextAlignmentLeft;
        if (full>width) button.toolTip=node[@"title"];
        button.image=[node[@"children"] isKindOfClass:NSArray.class] ? bookmarkFolderIcon() : ShellSiteIcon(node[@"url"]);
        button.imagePosition=NSImageLeft;
        button.frame=NSMakeRect(x,y,width,24);
        [self addSubview:button positioned:NSWindowBelow relativeTo:self.dropdown ?: [self viewWithTag:10]];
        x+=width+BookmarkGap;
    }
    if (index<nodes.count) {
        BookmarkButton *more=[BookmarkButton new];
        more.title=@"»"; more.target=self; more.action=@selector(bookmarkOverflow:);
        more.tag=34; more.bordered=NO; more.contentTintColor=ThemeColor(ThemeBookmarkText);
        more.accessibilityLabel=@"More bookmarks"; more.toolTip=@"More bookmarks";
        more.frame=NSMakeRect(MAX(0,limit),y,30,24);
        more.payload=[nodes subarrayWithRange:NSMakeRange(index,nodes.count-index)];
        [self addSubview:more positioned:NSWindowBelow relativeTo:self.dropdown ?: [self viewWithTag:10]];
    }
}
-(void)bookmarkOverflow:(BookmarkButton *)sender {
    NSMenu *menu=[self bookmarkMenu:sender.payload];
    [menu popUpMenuPositioningItem:nil atLocation:NSZeroPoint inView:sender];
}
-(void)bookmarkClicked:(BookmarkButton *)sender {
    NSDictionary *node=sender.payload;
    if (!node) return;
    if ([node[@"children"] isKindOfClass:NSArray.class]) {
        NSMenu *menu=[self bookmarkMenu:node[@"children"]];
        [menu popUpMenuPositioningItem:nil atLocation:NSZeroPoint inView:sender];
    } else if ([node[@"url"] isKindOfClass:NSString.class] && self.selected.length)
        [self openBookmarkURL:node[@"url"]];
}
-(void)setBookmarkNodes:(NSArray *)nodes {
    _bookmarkNodes=[nodes copy];
    if (self.content) [self layoutBookmarks];
    [self updateStar];
}
static NSString *withoutFragment(NSString *url) {
    NSRange hash=[url rangeOfString:@"#"];
    return (hash.location==NSNotFound ? url : [url substringToIndex:hash.location]).lowercaseString;
}
static BOOL containsURL(NSArray *nodes, NSString *url) {
    for (NSDictionary *node in nodes) {
        if (![node isKindOfClass:NSDictionary.class]) continue;
        if ([node[@"url"] isKindOfClass:NSString.class] && [withoutFragment(node[@"url"]) isEqual:url]) return YES;
        if ([node[@"children"] isKindOfClass:NSArray.class] && containsURL(node[@"children"],url)) return YES;
    }
    return NO;
}
// Approximates the library's normalized match; the editor makes the final decision.
-(void)updateStar {
    NSButton *star=[self viewWithTag:31];
    NSString *url=@"";
    for (NSArray *t in self.tabs) if ([t[0] isEqual:self.selected]) url=t[2];
    BOOL saved=url.length && containsURL(self.bookmarkNodes,withoutFragment(url));
    star.image=[NSImage imageWithSystemSymbolName:saved ? @"star.fill" : @"star" accessibilityDescription:saved ? @"Edit bookmark" : @"Bookmark this tab"];
    star.toolTip=saved ? @"Edit bookmark for this tab" : @"Bookmark this tab";
    star.contentTintColor=ThemeColor(saved ? ThemeAccent : ThemeIcon);
    [self updateStarVisibility];
}
// Chrome hides page actions once input is in progress (LocationBarView::
// ShouldHidePageActionIcons), and has no star without a page to bookmark.
-(void)updateStarVisibility {
    NSView *star=[self viewWithTag:31];
    BOOL draft=!self.address.currentEditor && self.addressDrafts[self.selected ?: @""] && !self.addressField.fullURL;
    BOOL hidden=!self.committedAddress.length || self.addressInputInProgress || draft;
    if (star.hidden==hidden) return;
    star.hidden=hidden;
    [self layoutAddress];
}
-(void)setAddressInputInProgress:(BOOL)typing {
    if (typing==_addressInputInProgress) return;
    _addressInputInProgress=typing;
    [self updateStarVisibility];
}
-(AddressField *)addressField { return (AddressField *)self.address; }
// The selected tab's whole address, or empty for a blank tab.
-(NSString *)committedAddress {
    for (NSArray *tab in self.tabs) if ([tab[0] isEqual:self.selected]) return [tab[2] isEqual:@"about:blank"] ? @"" : tab[2];
    return @"";
}
// The user's own text: no inline completion or arrow-selected suggestion.
-(NSString *)typedAddress {
    return self.replacedInput ?: self.addressField.fullURL ?: self.addressField.editor.typedText ?: self.address.stringValue;
}
// An address left as it was is not a draft, so the field can shorten it.
-(void)keepDraft:(NSString *)text forTab:(NSString *)tab url:(NSString *)url {
    if (!self.addressDrafts) self.addressDrafts=[NSMutableDictionary dictionary];
    if ([text isEqual:[url isEqual:@"about:blank"] ? @"" : url]) [self.addressDrafts removeObjectForKey:tab];
    else self.addressDrafts[tab]=@{@"text":text,@"url":url};
}
-(void)forgetSearches {
    [self.sessionSearches removeAllObjects];
    [self hideSuggestions];
}
-(NSMenu *)bookmarkMenu:(NSArray *)nodes {
    NSMenu *menu=[NSMenu new];
    for (NSDictionary *node in nodes) {
        if (![node isKindOfClass:NSDictionary.class] || ![node[@"title"] isKindOfClass:NSString.class]) continue;
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:node[@"title"] action:nil keyEquivalent:@""];
        if ([node[@"children"] isKindOfClass:NSArray.class]) item.submenu=[self bookmarkMenu:node[@"children"]];
        else if ([node[@"url"] isKindOfClass:NSString.class]) {
            item.target=self; item.action=@selector(openBookmark:); item.representedObject=node[@"url"];
            item.image=ShellSiteIcon(node[@"url"]);
        } else continue;
        [menu addItem:item];
    }
    return menu;
}
-(void)bookmarks:(id)sender {
    NSMenu *menu=[self bookmarkMenu:self.bookmarkNodes ?: @[]];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,0) inView:sender];
}
-(void)openBookmark:(NSMenuItem *)item {
    if (self.selected.length) [self openBookmarkURL:item.representedObject];
}
// Differs from Chrome: Chromium opens bookmarks and History menu entries with
// PAGE_TRANSITION_AUTO_BOOKMARK, which TabStripModel::AddTab places at the end
// of the strip with no opener (chrome/browser/ui/tabs/tab_strip_model.cc
// AddTab and DetermineInsertionIndex; ui/bookmarks/bookmark_utils_desktop.cc;
// ui/cocoa/history_menu_cocoa_controller.mm; Chromium main, checked
// 2026-12-22). Here they follow link opener rules from the selected tab until
// the contract can say "not a link" (proposed Command::OpenUrl).
-(void)openBookmarkURL:(NSString *)url {
    NSString *d=eventDisposition();
    if (d) emit(@[@"open",self.selected,encode(url),d]);
    else emit(@[@"nav",self.wid,self.selected,encode(url)]);
}
-(void)setDownloadsActive:(BOOL)active {
    _downloadsActive=active;
    NSButton *button=[self viewWithTag:33];
    button.image=[NSImage imageWithSystemSymbolName:active ? @"arrow.down.circle.fill" : @"arrow.down.to.line"
                           accessibilityDescription:active ? @"Downloads in progress" : @"Downloads"];
    button.contentTintColor=ThemeColor(active ? ThemeAccent : ThemeIcon);
    button.toolTip=active ? @"Downloads in progress" : @"Downloads";
}
-(void)openDownloadsFolder:(id)sender {
    if (downloadsHandler) { downloadsHandler(self,sender); return; }
    NSURL *url=[NSFileManager.defaultManager URLForDirectory:NSDownloadsDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:NO error:nil];
    if (url) [NSWorkspace.sharedWorkspace openURL:url];
}
-(void)localProfile:(NSButton *)sender {
    NSMenu *menu=[NSMenu new];
    NSMenuItem *heading=[[NSMenuItem alloc] initWithTitle:@"Local profile" action:nil keyEquivalent:@""];
    heading.enabled=NO; [menu addItem:heading];
    [menu addItem:NSMenuItem.separatorItem];
    for (NSArray *entry in @[@[@"Save Tab Session",@"session-save"],@[@"Restore Saved Tabs",@"session-restore"],@[@"Tab Diagnostics",@"diagnostics"]]) {
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:entry[0] action:@selector(profileCommand:) keyEquivalent:@""];
        item.target=self; item.representedObject=entry[1]; [menu addItem:item];
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSZeroPoint inView:sender];
}
-(void)profileCommand:(NSMenuItem *)item { emit(@[item.representedObject]); }
-(void)bookmarkCurrent:(id)sender {
    if (!self.wid.length || !self.selected.length) return;
    if (LibraryAvailable()) LibraryShowEditor(self);
    else emit(@[@"bookmark",self.wid]);
}
-(void)newTab:(id)sender { emit(@[@"new",self.wid]); }
// Suggestions live only while editing. The first row is what Return opens: the
// typed value, or the address its inline completion names.
-(void)hideSuggestions {
    [self.addressField.editor dropCompletion];
    [self.suggestionPanel removeFromSuperview];
    self.suggestionPanel=nil;
    self.suggestions=@[];
    self.suggestionIndex=0;
    self.suggestionRest=nil;
}
-(void)drawSuggestions {
    if (!self.suggestions.count) { [self.suggestionPanel removeFromSuperview]; self.suggestionPanel=nil; return; }
    NSRect pill=self.addressPill;
    CGFloat width=NSWidth(pill), height=12+SuggestionRowHeight*self.suggestions.count, top=NSMinY(pill)-4;
    if (top-height<0) height=MIN(height,top);
    ThemeFillView *panel=(ThemeFillView *)self.suggestionPanel;
    if (!panel) {
        panel=[[ThemeFillView alloc] initWithFrame:NSZeroRect];
        panel.wantsLayer=YES;
        panel.fill=ThemePopup; panel.edge=YES;
        panel.layer.cornerRadius=12;
        panel.layer.masksToBounds=YES;
        self.suggestionPanel=panel;
    }
    panel.frame=NSMakeRect(NSMinX(pill),top-height,width,height);
    NSString *typed=[self.typedAddress stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSArray<SuggestionRow *> *rows=(NSArray<SuggestionRow *> *)[panel.subviews copy];
    for (NSUInteger i=self.suggestions.count;i<rows.count;i++) [rows[i] removeFromSuperview];
    for (NSUInteger i=0;i<self.suggestions.count;i++) {
        SuggestionRow *row=i<rows.count ? rows[i] : nil;
        if (!row) {
            row=[SuggestionRow new];
            row.bordered=NO; row.title=@""; row.tag=i; row.refusesFirstResponder=YES;
            row.target=self; row.action=@selector(suggestionClicked:);
            [panel addSubview:row];
        }
        row.frame=NSMakeRect(6,height-6-SuggestionRowHeight*(i+1),MAX(1,width-12),SuggestionRowHeight);
        // Icons sit under the site button's and text under the address. The
        // text field cell insets its text by two points.
        row.iconCenter=NSMinX(self.siteChipFrame)+12-NSMinX(pill)-6;
        row.textLeft=NSMinX(self.address.frame)+2-NSMinX(pill)-6;
        row.current=(NSInteger)i==self.suggestionIndex;
        [row showItem:self.suggestions[i] typed:typed font:self.address.font];
    }
    if (panel.superview!=self || self.subviews.lastObject!=panel) [self addSubview:panel positioned:NSWindowAbove relativeTo:nil];
}
-(void)updateSuggestions { [self updateSuggestionsCompleting:NO]; }
// Calls back for each bookmark, depth first, until it returns NO.
static BOOL eachBookmark(NSArray *nodes, BOOL (^visit)(NSDictionary *)) {
    for (NSDictionary *node in nodes) {
        if ([node[@"children"] isKindOfClass:NSArray.class]) { if (!eachBookmark(node[@"children"],visit)) return NO; }
        else if ([node[@"url"] isKindOfClass:NSString.class] && !visit(node)) return NO;
    }
    return YES;
}
// One pass over the history and bookmarks already in memory. Stored addresses
// are searched in place, and only the few rows shown build new strings.
-(void)updateSuggestionsCompleting:(BOOL)completing {
    NSString *input=self.typedAddress;
    NSString *query=[input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!query.length || !self.address.currentEditor) { [self hideSuggestions]; return; }
    // Only text without surrounding spaces can grow into an address.
    completing=completing && query.length==input.length && ![query hasPrefix:@"?"];
    // Classified as Return would load it (TypedInput.h), so "user:pass@host"
    // is never offered as a search.
    BOOL url=ShellClassifyInput(query,NULL,NULL)!=ShellInputSearch;
    NSMutableArray<NSDictionary *> *rows=[NSMutableArray array];
    NSMutableArray<NSDictionary *> *pages=[NSMutableArray array];
    for (NSString *search in self.sessionSearches) {
        if (rows.count>=5) break;
        if (![search isEqual:query] && [search rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound)
            [rows addObject:@{@"url":search,@"kind":@"search",@"past":@YES}];
    }
    NSUInteger room=6-1-rows.count;
    __block NSString *rest=nil, *destination=nil;
    __block BOOL searching=completing;
    __block NSDictionary *named=nil;
    NSString *typedKey=url ? ShellAddressKey(query) : nil;
    const ShellTypedLead lead=ShellLead(query);
    NSMutableSet *seen=[NSMutableSet set];
    // Returns NO once the rows are full and no completion is wanted.
    BOOL (^visit)(NSString *,NSString *,NSString *)=^BOOL(NSString *address, NSString *title, NSString *kind) {
        const NSStringCompareOptions options=NSCaseInsensitiveSearch|NSLiteralSearch;
        NSUInteger start=ShellMatchStart(address,lead);
        NSUInteger at=[address rangeOfString:query options:options range:NSMakeRange(start,address.length-start)].location;
        if (searching && at==start) {
            NSString *target=nil, *found=ShellInlineCompletion(query,address,&target);
            // An empty rest means the typed text already names a known address.
            if (found) { searching=NO; if (found.length) { rest=found; destination=target; } }
        }
        // One spare, in case the first row turns out to be one of these.
        if (pages.count>room) return searching;
        if (at==NSNotFound && [title rangeOfString:query options:options].location==NSNotFound) return YES;
        NSString *key=ShellAddressKey(address);
        if ([seen containsObject:key]) return YES;
        [seen addObject:key];
        NSDictionary *page=@{@"url":address,@"title":title,@"kind":kind};
        if ([key isEqual:typedKey]) named=page; else [pages addObject:page];
        return YES;
    };
    BOOL more=YES;
    for (NSDictionary *entry in self.recentPages) {
        NSString *address=entry[@"url"] ?: @"";
        if (address.length && !(more=visit(address,entry[@"title"] ?: @"",@"history"))) break;
    }
    if (more) eachBookmark(self.bookmarkNodes,^BOOL(NSDictionary *node) {
        return visit(node[@"url"],[node[@"title"] isKindOfClass:NSString.class] ? node[@"title"] : @"",@"bookmark");
    });
    NSMutableDictionary *first=[@{@"url":query,@"kind":url ? @"history" : @"search"} mutableCopy];
    if (rest) {
        first=[@{@"url":destination,@"kind":@"history"} mutableCopy];
        // The field may leave out a "www." that Return opens, so this row
        // keeps it, and the scheme too once the user types one.
        first[@"address"]=[query containsString:@"://"] ? destination : ShellURLWithoutScheme(destination);
        NSString *key=ShellAddressKey(destination);
        for (NSDictionary *page in pages) if ([ShellAddressKey(page[@"url"]) isEqual:key]) { named=page; [pages removeObject:page]; break; }
    }
    // A known page lends the first row its title and star.
    if (named) { first[@"title"]=named[@"title"]; first[@"kind"]=named[@"kind"]; }
    if (pages.count>room) [pages removeObjectsInRange:NSMakeRange(room,pages.count-room)];
    [rows insertObject:first atIndex:0];
    [rows addObjectsFromArray:pages];
    self.suggestions=rows;
    self.suggestionIndex=0;
    self.suggestionRest=rest;
    [self.addressField.editor showCompletion:rest];
    [self drawSuggestions];
}
// Fills the field with the chosen row, so what Return opens is always in it.
// The first row brings back the typed text and its completion.
-(void)chooseSuggestion:(NSInteger)index {
    AddressEditor *editor=self.addressField.editor;
    NSString *typed=self.typedAddress;
    self.suggestionIndex=index;
    if (index) {
        self.replacedInput=typed;
        [editor replaceText:self.suggestions[index][@"url"]];
    } else {
        self.replacedInput=nil;
        [editor replaceText:typed];
        [editor showCompletion:self.suggestionRest];
    }
    [self drawSuggestions];
}
-(void)acceptSuggestion {
    if (self.suggestionIndex<0 || self.suggestionIndex>=(NSInteger)self.suggestions.count) return;
    NSString *value=self.suggestions[self.suggestionIndex][@"url"];
    [self hideSuggestions];
    [self.window makeFirstResponder:nil];
    self.address.stringValue=value;
    [self navigate:nil];
}
-(void)suggestionClicked:(NSButton *)button {
    self.suggestionIndex=button.tag;
    [self acceptSuggestion];
}
-(void)controlTextDidChange:(NSNotification *)n {
    if (n.object==self.findField) [self runFind:0];
    else if (n.object==self.address) {
        AddressEditor *editor=self.addressField.editor;
        if (editor.replacing) return;
        self.replacedInput=nil;
        self.addressInputInProgress=YES; self.submittedAddress=nil;
        [self updateSuggestionsCompleting:editor.typedAtEnd];
    }
}
-(BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)selector {
    if (control==self.findField) {
        if (selector==@selector(cancelOperation:)) { [self closeFind]; [self.window makeFirstResponder:self.content.subviews.firstObject ?: self]; return YES; }
        if (selector==@selector(insertNewline:)) { [self runFind:(NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift) ? -1 : 1]; return YES; }
    }
    if (control==self.address && selector==@selector(cancelOperation:)) {
        if (self.suggestions.count) {
            // Back to exactly what was typed, so Return acts on that.
            if (self.replacedInput) [self.addressField.editor replaceText:self.replacedInput];
            self.replacedInput=nil;
            [self hideSuggestions];
            return YES;
        }
        [self.addressDrafts removeObjectForKey:self.selected ?: @""];
        NSString *committed=self.committedAddress;
        self.address.stringValue=committed;
        NSText *editor=self.address.currentEditor;
        if (editor) { editor.string=committed; [editor setSelectedRange:NSMakeRange(committed.length,0)]; }
        self.addressInputInProgress=NO;
        return YES;
    }
    if (!self.suggestions.count) return NO;
    if (selector==@selector(moveDown:) || selector==@selector(moveUp:)) {
        NSInteger count=self.suggestions.count;
        [self chooseSuggestion:(self.suggestionIndex+(selector==@selector(moveDown:) ? 1 : count-1))%count];
        return YES;
    }
    if (selector==@selector(insertNewline:)) { [self acceptSuggestion]; return YES; }
    return NO;
}
-(void)navigate:(id)sender {
    [self.addressDrafts removeObjectForKey:self.selected ?: @""];
    NSString *query=[self.address.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (query.length && ShellClassifyInput(query,NULL,NULL)==ShellInputSearch) {
        if (!self.sessionSearches) self.sessionSearches=[NSMutableArray array];
        [self.sessionSearches removeObject:query];
        [self.sessionSearches insertObject:query atIndex:0];
        if (self.sessionSearches.count>20) [self.sessionSearches removeLastObject];
    }
    if (!self.selected.length) return;
    emit(@[@"nav",self.wid,self.selected,encode(self.address.stringValue)]);
    self.submittedAddress=self.address.stringValue;
    self.addressInputInProgress=NO;
    // The page takes keyboard focus after Return, so Space and the arrow keys scroll it.
    [self.addressFocusTabs removeObject:self.selected];
    self.stripFocus=NO;
    NSView *page=self.content.subviews.firstObject;
    if (page) [self.window makeFirstResponder:page];
}
// Styles text set directly. A committed address is styled as it is shown.
-(void)styleAddress {
    if (self.address.currentEditor || self.addressField.fullURL) return;
    NSString *value=self.address.stringValue;
    self.address.attributedStringValue=ShellStyledAddress(value,value,self.address.font);
}
-(void)controlTextDidBeginEditing:(NSNotification *)n {
    if (n.object!=self.address) return;
    self.stripFocus=NO;
    NSTextView *editor=(NSTextView *)self.address.currentEditor;
    if ([editor isKindOfClass:NSTextView.class]) {
        // Focus restores the draft first (addressFieldDidFocus:).
        NSString *draft=self.addressDrafts[self.selected][@"text"];
        if (draft && ![editor.string isEqual:draft]) { self.address.stringValue=draft; editor.string=draft; }
        editor.typingAttributes=@{NSFontAttributeName:self.address.font ?: [NSFont systemFontOfSize:15],
                                  NSForegroundColorAttributeName:ThemeColor(ThemeOmniboxText)};
        [editor.textStorage setAttributes:@{NSFontAttributeName:self.address.font ?: [NSFont systemFontOfSize:15],
                                             NSForegroundColorAttributeName:ThemeColor(ThemeOmniboxText)}
                                   range:NSMakeRange(0,editor.textStorage.length)];
    }
    [self setNeedsDisplay:YES];
}
// Focus selects the whole address by every route that finds the field
// unfocused: a click (AddressField selects again after mouse-up), ⌘L, Tab and
// a restored tab. An unsubmitted edit for this tab returns first.
-(void)addressFieldDidFocus:(AddressField *)field {
    if (field!=self.address) return;
    NSText *editor=field.currentEditor;
    NSString *draft=self.addressDrafts[self.selected][@"text"];
    if (editor && draft && ![editor.string isEqual:draft]) { field.stringValue=draft; editor.string=draft; }
    [editor setSelectedRange:NSMakeRange(0,editor.string.length)];
    self.addressInputInProgress=[self addressDraftIsInput];
    self.submittedAddress=nil;
    self.replacedInput=nil;
    [self updateStarVisibility];
}
// YES when the selected tab has a draft that differs from its address.
-(BOOL)addressDraftIsInput {
    NSString *draft=self.addressDrafts[self.selected][@"text"];
    return draft && ![draft isEqual:self.committedAddress];
}
-(void)restoreCommittedAddressIfUnfocused {
    if (self.address.currentEditor) return;
    [self.addressField showURL:self.committedAddress];
    [self updateStarVisibility];
}
-(void)controlTextDidEndEditing:(NSNotification *)n {
    if (n.object!=self.address) return;
    self.addressInputInProgress=NO;
    NSString *committed=@"";
    for (NSArray *tab in self.tabs) if ([tab[0] isEqual:self.selected]) committed=tab[2];
    if (self.submittedAddress && [self.address.stringValue isEqual:self.submittedAddress]) {
        [self.addressDrafts removeObjectForKey:self.selected ?: @""];
    } else if (self.selected.length) [self keepDraft:self.typedAddress forTab:self.selected url:committed];
    self.submittedAddress=nil;
    self.replacedInput=nil;
    [self hideSuggestions];
    __weak ShellView *weakSelf=self;
    dispatch_async(dispatch_get_main_queue(), ^{
        ShellView *shell=weakSelf;
        [shell restoreCommittedAddressIfUnfocused];
    });
    [self setNeedsDisplay:YES];
}
// Find bar, after Chrome's FindBarView (chrome/browser/ui/views/find_bar_view.cc,
// checked 2026-12-22): a borderless field, the "n/m" count
// (IDS_FIND_IN_PAGE_COUNT), a divider, then previous, next and close. Previous
// and next are disabled without matches. The count is cleared for an empty
// field (ClearMatchCount) and reads "0/0" when nothing matches. When the
// active match is outside the counted text (ordinal 0), only the total shows.
static NSString *findCountText(NSInteger ordinal, NSInteger total, BOOL limited) {
    if (total<0) return @"";
    static NSNumberFormatter *format;
    if (!format) { format=[NSNumberFormatter new]; format.numberStyle=NSNumberFormatterDecimalStyle; }
    NSString *count=[[format stringFromNumber:@(total)] stringByAppendingString:limited ? @"+" : @""];
    if (total>0 && ordinal<=0) return count;
    return [NSString stringWithFormat:@"%@/%@",[format stringFromNumber:@(MAX(0,MIN(ordinal,total)))],count];
}
-(void)setFindLimitReached:(BOOL)limited {
    _findLimitReached=limited;
    self.findStatus.toolTip=limited ? @"Only the first 2,000 PDF matches can be navigated." : nil;
}
-(void)showFindResult:(NSInteger)ordinal total:(NSInteger)total {
    if (!self.findBar) return;
    BOOL empty=!self.findField.stringValue.length;
    self.findStatus.stringValue=empty ? @"" : findCountText(ordinal,total,self.findLimitReached);
    self.findStatus.accessibilityLabel=empty || total<0 ? nil : (!total ? @"No results" : ordinal>0 ? [NSString stringWithFormat:@"%ld of %ld",(long)ordinal,(long)total] :
        [NSString stringWithFormat:@"%ld results",(long)total]);
    BOOL navigable=!empty && total!=0;
    for (NSView *v in self.findBar.subviews) if ([v isKindOfClass:NSButton.class] && v.tag<2) ((NSButton *)v).enabled=navigable;
}
-(void)closeFind {
    if (!self.findBar) return;
    self.findGeneration++; self.findLimitReached=NO;
    if (self.findHandler) self.findHandler(@"",2,^(NSInteger ordinal, NSInteger total){});
    [self.findBar removeFromSuperview]; self.findBar=nil; self.findField=nil; self.findStatus=nil;
}
// Chrome keeps Find per tab (FindBarController::ChangeWebContents): leaving a
// tab hides its bar, and returning shows it again with its text.
-(void)stashFindForTab:(NSString *)tab {
    if (!self.findBar || !tab.length) { [self closeFind]; return; }
    if (!self.findStash) self.findStash=[NSMutableDictionary dictionary];
    NSString *url=@"";
    for (NSArray *t in self.tabs) if ([t[0] isEqual:tab]) url=t[2];  // Still the previous snapshot.
    self.findStash[tab]=@{@"text":self.findField.stringValue ?: @"",@"focused":@(self.findField.currentEditor!=nil),@"url":url};
    [self closeFind];
}
// A navigation ends the session, as does closing the tab.
-(void)pruneFindStash {
    NSMutableDictionary *urls=[NSMutableDictionary dictionary];
    for (NSArray *t in self.tabs) urls[t[0]]=t[2];
    for (NSString *tab in self.findStash.allKeys)
        if (![urls[tab] isEqual:self.findStash[tab][@"url"]]) [self.findStash removeObjectForKey:tab];
}
-(void)setFindHandler:(void (^)(NSString *, NSInteger, void (^)(NSInteger, NSInteger)))handler {
    _findHandler=[handler copy];
    if (handler) [self restoreFindForSelectedTab];
}
-(void)restoreFindForSelectedTab {
    NSString *tab=self.selected ?: @"";
    NSDictionary *state=self.findStash[tab];
    if (!state || self.findBar || !self.findHandler) return;
    [self.findStash removeObjectForKey:tab];
    [self buildFindBar];
    self.findField.stringValue=state[@"text"];
    [self runFind:0];
    if (![state[@"focused"] boolValue]) return;
    // Focus follows once the host has finished attaching the page.
    __weak ShellView *weakSelf=self;
    NSTextField *field=self.findField;
    dispatch_async(dispatch_get_main_queue(), ^{
        ShellView *s=weakSelf;
        if (s && s.findField==field && [s.selected isEqual:tab]) { [s.window makeFirstResponder:field]; [field selectText:nil]; }
    });
}
-(void)runFind:(NSInteger)direction {
    NSString *query=self.findField.stringValue ?: @"";
    NSUInteger generation=++self.findGeneration;
    if (!direction) self.findLimitReached=NO;
    if (!query.length) {
        [self showFindResult:0 total:-1];
        if (self.findHandler) self.findHandler(@"",2,^(NSInteger o, NSInteger t){});
        return;
    }
    __weak ShellView *weakSelf=self;
    if (self.findHandler) self.findHandler(query,direction,^(NSInteger ordinal, NSInteger total) {
        void (^show)(void)=^{
            ShellView *s=weakSelf;
            if (s && s.findBar && s.findGeneration==generation) [s showFindResult:ordinal total:total];
        };
        if (NSThread.isMainThread) show(); else dispatch_async(dispatch_get_main_queue(), show);
    });
    else [self showFindResult:0 total:0];
}
-(void)buildFindBar {
    CGFloat width=MIN(360,MAX(200,NSWidth(self.bounds)-16));
    BOOL compact=width<300;
    CGFloat height=36, button=compact ? 24 : 28, countWidth=compact ? 44 : 60;
    ThemeFillView *bar=[[ThemeFillView alloc] initWithFrame:NSMakeRect(MAX(8,NSWidth(self.bounds)-width-8),NSHeight(self.bounds)-self.toolbarHeight-height-4,width,height)];
    bar.wantsLayer=YES; bar.fill=ThemePopup; bar.edge=YES;
    bar.layer.cornerRadius=8; bar.autoresizingMask=NSViewMinXMargin|NSViewMinYMargin;
    bar.identifier=@"find-bar";
    self.findBar=bar;
    CGFloat buttons=3*button+6, divider=width-buttons-9;
    CGFloat fieldWidth=MAX(30,divider-8-countWidth-12);
    NSTextField *field=[[NSTextField alloc] initWithFrame:NSMakeRect(12,(height-20)/2,fieldWidth,20)];
    field.bezeled=NO; field.bordered=NO; field.drawsBackground=NO;
    field.focusRingType=NSFocusRingTypeNone; field.usesSingleLineMode=YES;
    field.cell.scrollable=YES; field.cell.wraps=NO;
    field.font=[NSFont systemFontOfSize:13];
    field.placeholderString=@"Find in page"; field.textColor=ThemeColor(ThemePopupText);
    field.accessibilityLabel=@"Find in page";
    field.delegate=self; field.target=self; field.action=@selector(findNext:);
    self.findField=field; [bar addSubview:field];
    self.findStatus=[NSTextField labelWithString:@""];
    self.findStatus.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    self.findStatus.alignment=NSTextAlignmentRight;
    self.findStatus.lineBreakMode=NSLineBreakByClipping;
    self.findStatus.frame=NSMakeRect(divider-8-countWidth,(height-16)/2+1,countWidth,16);  // Baseline with the field text.
    self.findStatus.textColor=ThemeColor(ThemePopupSecondary); [bar addSubview:self.findStatus];
    ThemeFillView *line=[[ThemeFillView alloc] initWithFrame:NSMakeRect(divider,8,1,height-16)];
    line.wantsLayer=YES; line.fill=ThemePopupDivider; [bar addSubview:line];
    NSImageSymbolConfiguration *config=[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
    NSArray *symbols=@[@"chevron.up",@"chevron.down",@"xmark"];
    NSArray *labels=@[@"Previous match",@"Next match",@"Close find bar"];
    for (NSInteger i=0;i<3;i++) {
        NSButton *b=[NSButton buttonWithTitle:@"" target:self action:@selector(findButton:)];
        b.image=[[NSImage imageWithSystemSymbolName:symbols[i] accessibilityDescription:labels[i]] imageWithSymbolConfiguration:config];
        b.imagePosition=NSImageOnly; b.bordered=NO;
        b.tag=i; b.contentTintColor=ThemeColor(ThemeIcon);
        b.toolTip=labels[i]; b.accessibilityLabel=labels[i];
        b.frame=NSMakeRect(divider+5+button*i,(height-button)/2,button,button); [bar addSubview:b];
    }
    [self addSubview:bar positioned:NSWindowAbove relativeTo:nil];
    [self showFindResult:0 total:-1];
}
-(void)showFind {
    if (!self.findBar) {
        NSDictionary *state=self.findStash[self.selected ?: @""];
        [self buildFindBar];
        if (state) {
            [self.findStash removeObjectForKey:self.selected];
            self.findField.stringValue=state[@"text"];
            [self runFind:0];
        }
    }
    [self.window makeFirstResponder:self.findField]; [self.findField selectText:nil];
}
-(void)findButton:(NSButton *)button {
    if (button.tag==2) { [self closeFind]; [self.window makeFirstResponder:self.content.subviews.firstObject ?: self]; }
    else [self runFind:button.tag==0 ? -1 : 1];
}
-(void)findNext:(id)sender { [self runFind:1]; }
-(BOOL)key:(NSEvent *)e {
    NSEventModifierFlags f=e.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagOption|NSEventModifierFlagControl);
    NSString *c=e.charactersIgnoringModifiers.lowercaseString;
    if (self.dropdown) {
        if (!f || (f==NSEventModifierFlagShift && e.keyCode==48)) {
            if ([self.dropdown handleKey:e]) return YES;
        } else [self.dropdown removeFromSuperview];
    }
    if (!f && (e.keyCode==36 || e.keyCode==76 || e.keyCode==49) &&
        [self.window.firstResponder isKindOfClass:DropdownAnchor.class]) {
        if (!e.isARepeat) [(DropdownAnchor *)self.window.firstResponder performClick:nil];
        return YES;
    }
    if (f==(NSEventModifierFlagControl|NSEventModifierFlagCommand) && [c isEqual:@"p"]) {
        if (!e.isARepeat) [self groupCurrentTab:nil];
        return YES;
    }
    if ((f==NSEventModifierFlagControl || f==(NSEventModifierFlagControl|NSEventModifierFlagShift)) && e.keyCode==48) {
        NSInteger index=0, count=self.tabs.count;
        for (NSArray *tab in self.tabs) { if ([tab[0] isEqual:self.selected]) break; index++; }
        if (count>1 && index<count) {
            NSInteger next=(index+(f & NSEventModifierFlagShift ? count-1 : 1))%count;
            [self selectTabID:self.tabs[next][0]];
        }
        return YES;
    }
    // Function/Globe may be reported as the function modifier on external keyboards.
    if (!f && (e.modifierFlags & NSEventModifierFlagFunction) && [c isEqual:@"f"] && !e.isARepeat) {
        [self.window toggleFullScreen:nil]; return YES;
    }

    if (!f && self.stripFocus && self.window.firstResponder==self) {
        NSArray *items=[self.stripViews filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSView *v, NSDictionary *bindings) {
            return ([v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost) || [v isKindOfClass:GroupButton.class];
        }]];
        items=[items sortedArrayUsingComparator:^NSComparisonResult(NSView *a, NSView *b) {
            if (a.superview!=b.superview) return a.superview==self.pinnedStrip ? NSOrderedAscending : NSOrderedDescending;
            return NSMinX(a.frame)<NSMinX(b.frame) ? NSOrderedAscending : NSOrderedDescending;
        }];
        if (self.focusedGroup && (e.keyCode==36 || e.keyCode==49)) {
            for (NSView *v in items) if ([v isKindOfClass:GroupButton.class] && [((GroupButton *)v).gid isEqual:self.focusedGroup]) { [(GroupButton *)v toggle:nil]; return YES; }
        }
        if (e.keyCode==123 || e.keyCode==124) {
            NSInteger current=-1;
            for (NSUInteger i=0;i<items.count;i++) {
                NSView *v=items[i];
                if (self.focusedGroup ? ([v isKindOfClass:GroupButton.class] && [((GroupButton *)v).gid isEqual:self.focusedGroup]) : ([v isKindOfClass:TabButton.class] && [((TabButton *)v).tid isEqual:self.selected])) current=i;
            }
            NSInteger next=current+(e.keyCode==123 ? -1 : 1);
            if (next>=0 && next<(NSInteger)items.count) {
                NSView *v=items[next];
                if ([v isKindOfClass:GroupButton.class]) { self.focusedGroup=((GroupButton *)v).gid; [self.viewport reveal:v.frame]; [self setNeedsDisplay:YES]; }
                else { self.focusedGroup=nil; emit(@[@"select",self.wid,((TabButton *)v).tid]); }
            }
            return YES;
        }
    }
    if (f==NSEventModifierFlagCommand) {
        if ([c isEqual:@"f"]) { [self showFind]; return YES; }
        if ([c isEqual:@"t"]) { [self newTab:nil]; return YES; }
        if ([c isEqual:@"w"]) { if (self.selected.length) emit(@[@"close",self.wid,self.selected]); return YES; }
        if ([c isEqual:@"n"]) { emit(@[@"window"]); return YES; }
        if ([c isEqual:@"l"]) {
            self.stripFocus=NO;
            [self.window makeFirstResponder:self.address];
            [self.address selectText:nil]; return YES;
        }
    }
    if (f==(NSEventModifierFlagCommand|NSEventModifierFlagShift)) {
        if ([c isEqual:@"a"]) { [self searchTabs:self.tabSearch]; return YES; }
        if ([c isEqual:@"t"]) { emit(@[@"reopen"]); return YES; }
        int delta=e.keyCode==123 ? -1 : e.keyCode==124 ? 1 : 0;
        if (!delta) return NO;
        NSResponder *focus=self.window.firstResponder;
        if ([focus isKindOfClass:NSText.class] || [focus isKindOfClass:NSTextField.class]) return NO;
        // WebKit must inspect the actual event target in the focused frame.
        // Keep standalone Shell builds free of any WebKit link dependency.
        Class web=NSClassFromString(@"WKWebView");
        for (NSView *view=[focus isKindOfClass:NSView.class] ? (NSView *)focus : nil; view; view=view.superview)
            if (web && [view isKindOfClass:web]) return NO;
        [self moveSelectedTabBy:delta];
        return YES;
    }
    return NO;
}
-(void)moveSelectedTabBy:(NSInteger)delta {
    if (delta!=1 && delta!=-1) return;
    NSInteger index=0;
    for (NSArray *tab in self.tabs) {
        if ([tab[0] isEqual:self.selected]) {
            NSInteger next=index+delta;
            if (next>=0 && next<(NSInteger)self.tabs.count) emit(@[@"move",self.wid,self.selected,@(next).stringValue]);
            return;
        }
        index++;
    }
}
@end
@interface Host : NSObject <NSApplicationDelegate,NSWindowDelegate>
@property(nonatomic,strong) NSMutableDictionary *windows;
@property(nonatomic,strong) id monitor;
@end
@implementation Host
-(void)applicationDidFinishLaunching:(NSNotification *)n {
    self.windows=[NSMutableDictionary dictionary];
    NSWindow.allowsAutomaticWindowTabbing=NO;
    NSMenu *menu=[NSMenu new], *app=[NSMenu new];
    NSMenuItem *root=[NSMenuItem new]; [menu addItem:root]; root.submenu=app;
    [app addItemWithTitle:@"Quit Shell" action:@selector(terminate:) keyEquivalent:@"q"];
    NSApp.mainMenu=menu;
    __weak Host *weakSelf=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT,0), ^{
        char *line=NULL; size_t cap=0; ssize_t len;
        while ((len=getline(&line,&cap,stdin))!=-1) {
            if (len && line[len-1]=='\n') line[--len]=0;
            NSString *s=[NSString stringWithUTF8String:line];
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf receive:s]; });
        }
        free(line);
    });
    [NSApp activateIgnoringOtherApps:YES];
}
-(void)receive:(NSString *)s {
    NSArray *p=[s componentsSeparatedByString:@"\t"];
    if (p.count<3 || ![p[0] isEqual:@"S"]) return;
    NSWindow *w=self.windows[p[1]];
    if (!w) {
        w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,720)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
            backing:NSBackingStoreBuffered defer:NO];
        w.title=@"Browser"; w.collectionBehavior=NSWindowCollectionBehaviorFullScreenPrimary;
        w.contentView=[[ShellView alloc] initWithFrame:w.contentView.bounds]; w.delegate=self;
        ShellPlaceNewWindow(w); self.windows[p[1]]=w; [w makeKeyAndOrderFront:nil];
    }
    [(ShellView *)w.contentView apply:p];
}
-(void)windowWillClose:(NSNotification *)n {
    NSWindow *w=n.object;
    ShellView *s=(ShellView *)w.contentView;
    emit(@[@"closewindow",s.wid]); [self.windows removeObjectForKey:s.wid];
}
-(BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
@end
#import "ShellKeyboard.h"
#import "Swipe.h"
// Icons arrive after the page is shown. Only what is on screen is redrawn, in
// place: nothing moves, and a menu that is open keeps the icons it has.
void ShellSiteIconsChanged(NSString *host) {
    BOOL (^affected)(NSString *)=^BOOL(NSString *address) {
        NSString *other=[address isKindOfClass:NSString.class] ? [NSURL URLWithString:address].host.lowercaseString : nil;
        // "www." shares its site's icon.
        return !host || [other isEqual:host] || [other isEqual:[@"www." stringByAppendingString:host]] ||
            [host isEqual:[@"www." stringByAppendingString:other ?: @""]];
    };
    for (NSWindow *window in NSApp.windows) {
        ShellView *shell=(ShellView *)window.contentView;
        if (![shell isKindOfClass:ShellView.class]) continue;
        for (NSView *view in shell.stripViews)
            if ([view isKindOfClass:TabButton.class] && affected(((TabButton *)view).url)) view.needsDisplay=YES;
        for (BookmarkButton *button in shell.subviews) {
            if (![button isKindOfClass:BookmarkButton.class] || ![button.payload isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *node=button.payload;
            if (!node[@"children"] && affected(node[@"url"])) button.image=ShellSiteIcon(node[@"url"]);
        }
        if (shell.suggestionPanel.superview) [shell drawSuggestions];
        [shell.tabSearchController refreshIcons];
    }
}
#import "ShellMenus.h"
#import "DownloadList.m"
#import "Library.m"
#import "Appearance.m"
#ifndef SHELL_EMBEDDED
int main(void) {
    @autoreleasepool {
        NSApplication *app=NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) Host *host=[Host new];
        app.delegate=host; [app setActivationPolicy:NSApplicationActivationPolicyRegular]; [app run];
    }
    return 0;
}

#endif
