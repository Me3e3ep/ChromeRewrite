// How wide each tab is, what still shows in a narrow one, and the marks at the
// ends of a strip that hides tabs. Included by Shell.m.
//
// Chromium adc13e779c62, read 2026-12-23:
// - chrome/browser/ui/tabs/tab_style.cc: 56 minimum for the active tab (one
//   16-point close button plus insets), 32 for the others, 64 pinned, with
//   neighbours overlapping by 18. Next to each other that is 38, 14 and 46.
// - views/tabs/tab_strip_layout.cc: every tab narrows together until the
//   active tab reaches its minimum, then only the others go on. Leftover
//   points go to the first tabs, one each.
// - views/tabs/tab.cc UpdateIconVisibility and Layout, tab.h: an inactive tab
//   needs 68 points of contents for a close button, the active tab always has
//   one, the speaker outlasts the favicon, and a last lone icon is centered.
//
// Tabs here sit side by side with their curved feet inside their own frame,
// so the active minimum is 48: the same 32-point body as Chrome's 56, with
// 8-point feet. Chrome no longer scrolls its strip. Tabs that do not fit run
// off its end, so scrolling and the marks below are this shell's own.

static const CGFloat StripTabWidth=232, StripActiveMinimum=48, StripInactiveMinimum=14, StripPinnedWidth=46;
// 68 points of contents: 90 points from one Chrome tab to the next.
static const CGFloat TabCloseMinimumWidth=90;
// The strip starts after Tab Search and leaves room for the + button.
static const CGFloat StripLeft=126, StripMargins=162;
static const CGFloat StripEdgeWidth=26;

typedef struct {
    CGFloat active, inactive;
    // The first this many resizable tabs are one point wider.
    NSUInteger extra;
    // Only the inactive tabs are narrowing.
    BOOL narrow;
} StripWidths;

// Widths for `count` unpinned tabs sharing `space`. `hasActive` says whether
// the selected tab is one of them.
static StripWidths StripFit(CGFloat space, NSUInteger count, BOOL hasActive) {
    StripWidths w={StripTabWidth,StripTabWidth,0,NO};
    if (!count || space>=count*StripTabWidth) return w;
    CGFloat even=floor(space/count);
    if (even>=StripActiveMinimum || !hasActive) {
        w.active=w.inactive=MAX(StripInactiveMinimum,even);
        if (even>=StripInactiveMinimum) w.extra=(NSUInteger)(space-even*count);
        return w;
    }
    w.narrow=YES; w.active=StripActiveMinimum;
    w.inactive=StripInactiveMinimum;
    if (count==1) return w;
    CGFloat rest=space-StripActiveMinimum;
    even=floor(rest/(count-1));
    if (even>=StripInactiveMinimum) { w.inactive=even; w.extra=(NSUInteger)(rest-even*(count-1)); }
    return w;
}

// Left edges of a tab's 16-point parts. A centered icon can start left of a
// tab narrower than it, so a part without room has a value no edge can have.
typedef struct { CGFloat icon, audio, close, titleLeft, titleRight; } TabParts;
static const CGFloat TabNoPart=-100;
static BOOL tabShows(CGFloat part) { return part>TabNoPart; }
static NSRect tabSlot(CGFloat part) { return tabShows(part) ? NSMakeRect(part,8,16,16) : NSZeroRect; }

static TabParts TabPartsFor(CGFloat width, BOOL active, BOOL pinned, BOOL audible) {
    const CGFloat size=16, left=19, right=13, gap=4;
    CGFloat middle=(width-size)/2;
    TabParts p={TabNoPart,TabNoPart,TabNoPart,0,0};
    if (pinned) {
        // One centered icon. The speaker takes the favicon's place.
        if (audible) p.audio=middle; else p.icon=middle;
        return p;
    }
    CGFloat end=width-right, titleRight=width-12;
    if (active || width>=TabCloseMinimumWidth) { p.close=end-size; end=p.close-gap; titleRight=end; }
    if (audible && end-size>=left) { p.audio=end-size; end=p.audio-gap; titleRight=end; }
    if (left+size<=end) p.icon=left;
    if (!tabShows(p.close) && !tabShows(p.audio) && !tabShows(p.icon)) { if (audible) p.audio=middle; else p.icon=middle; }
    if (p.icon==left && titleRight-(left+size+7)>=14) {
        p.titleLeft=left+size+7; p.titleRight=titleRight;
        return p;
    }
    // Without a title, a single icon moves to the middle.
    int parts=tabShows(p.icon)+tabShows(p.audio)+tabShows(p.close);
    if (parts==1) {
        if (tabShows(p.icon)) p.icon=middle;
        if (tabShows(p.audio)) p.audio=middle;
        if (tabShows(p.close)) p.close=middle;
    }
    return p;
}

// Tab rows are parsed snapshot fields; `p` follows the state letter.
static BOOL tabIsPinned(NSArray *t) {
    NSString *state=t.count>7 ? t[7] : nil;
    return state.length>1 && [state rangeOfString:@"p" options:0 range:NSMakeRange(1,state.length-1)].location!=NSNotFound;
}

@class StripViewport;
// Covers the end of a strip that has more tabs past it: the strip fades out
// under an arrow. A click shows the next stretch of tabs.
@interface StripEdge : NSButton
@property(nonatomic,weak) StripViewport *viewport;
@property(nonatomic) BOOL trailing, hovered;
@end

// Empty tab-strip space remains available for dragging the native window.
@interface StripViewport : NSClipView
// Where a scroll goes when everything here already fits.
@property(nonatomic,weak) StripViewport *next;
@property(nonatomic,strong) StripEdge *leading, *trailing;
// The width of the tabs, which can be less than the document's.
@property(nonatomic) CGFloat length;
@property(nonatomic,readonly) BOOL overflows;
-(void)scrollTo:(CGFloat)x animated:(BOOL)animated;
-(void)reveal:(NSRect)target;
-(void)updateEdges;
@end

@implementation StripEdge
-(instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.bordered=NO; self.title=@""; self.refusesFirstResponder=YES;
        self.target=self; self.action=@selector(advance:);
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
    }
    return self;
}
-(void)setTrailing:(BOOL)trailing {
    _trailing=trailing;
    self.accessibilityLabel=self.toolTip=trailing ? @"Show later tabs" : @"Show earlier tabs";
}
-(void)mouseEntered:(NSEvent *)event { self.hovered=YES; self.needsDisplay=YES; }
-(void)mouseExited:(NSEvent *)event { self.hovered=NO; self.needsDisplay=YES; }
-(void)advance:(id)sender {
    CGFloat page=MAX(StripActiveMinimum,NSWidth(self.viewport.bounds)-2*StripEdgeWidth);
    [self.viewport scrollTo:NSMinX(self.viewport.bounds)+(self.trailing ? page : -page) animated:YES];
}
-(void)scrollWheel:(NSEvent *)event { [self.viewport scrollWheel:event]; }
-(void)drawRect:(NSRect)dirty {
    NSRect r=self.bounds;
    NSColor *frame=ThemeResolved(ThemeFrame,self.effectiveAppearance);
    NSGradient *fade=[[NSGradient alloc] initWithColorsAndLocations:frame,0.0,frame,0.6,[frame colorWithAlphaComponent:0],1.0,nil];
    [fade drawInRect:r angle:self.trailing ? 180 : 0];
    // Level with the tabs' icons, 18 points above the toolbar.
    CGFloat x=self.trailing ? NSMaxX(r)-8 : NSMinX(r)+8, y=self.isFlipped ? NSMaxY(r)-18 : 18, way=self.trailing ? 1 : -1;
    if (self.hovered || self.highlighted) {
        [ThemeColor(self.highlighted ? ThemePressed : ThemeHover) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x-8,y-11,16,22) xRadius:6 yRadius:6] fill];
    }
    NSBezierPath *arrow=[NSBezierPath bezierPath];
    [arrow moveToPoint:NSMakePoint(x-2*way,y-4)];
    [arrow lineToPoint:NSMakePoint(x+2*way,y)];
    [arrow lineToPoint:NSMakePoint(x-2*way,y+4)];
    arrow.lineWidth=1.75; arrow.lineCapStyle=NSLineCapStyleRound; arrow.lineJoinStyle=NSLineJoinStyleRound;
    [ThemeColor(ThemeIcon) setStroke]; [arrow stroke];
}
@end

@implementation StripViewport
-(BOOL)overflows { return self.length>NSWidth(self.bounds)+0.5; }
-(void)scrollTo:(CGFloat)x animated:(BOOL)animated {
    NSPoint origin=[self constrainBoundsRect:NSMakeRect(x,0,NSWidth(self.bounds),40)].origin;
    if (NSEqualPoints(origin,self.bounds.origin)) return;
    if (!animated || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) { [self scrollToPoint:origin]; return; }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration=0.16;
        [self.animator setBoundsOrigin:origin];
    } completionHandler:nil];
}
-(void)scrollWheel:(NSEvent *)e {
    if (!self.overflows && self.next) { [self.next scrollWheel:e]; return; }
    CGFloat delta=fabs(e.scrollingDeltaX)>fabs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY;
    [self scrollTo:NSMinX(self.bounds)-delta*(e.hasPreciseScrollingDeltas ? 1 : 24) animated:NO];
}
// Scroll as little as possible to show `target` clear of the marks.
-(void)reveal:(NSRect)target {
    CGFloat width=NSWidth(self.bounds), x=NSMinX(self.bounds);
    if (self.overflows && NSWidth(target)+2*StripEdgeWidth<=width) target=NSInsetRect(target,-StripEdgeWidth,0);
    if (NSWidth(target)>width || NSMinX(target)<x) x=NSMinX(target);
    else if (NSMaxX(target)>x+width) x=NSMaxX(target)-width;
    [self scrollTo:x animated:NO];
}
-(StripEdge *)edge:(BOOL)trailing {
    StripEdge *edge=[[StripEdge alloc] initWithFrame:NSZeroRect];
    edge.viewport=self; edge.trailing=trailing;
    [self.superview addSubview:edge positioned:NSWindowAbove relativeTo:self];
    return edge;
}
-(void)updateEdges {
    BOOL before=self.overflows && NSMinX(self.bounds)>0.5;
    BOOL after=self.overflows && NSMaxX(self.bounds)<self.length-0.5;
    if (before && !self.leading) self.leading=[self edge:NO];
    if (after && !self.trailing) self.trailing=[self edge:YES];
    // Above the strip's bottom row, where the toolbar meets the tabs.
    NSRect r=self.frame;
    if (before) self.leading.frame=NSMakeRect(NSMinX(r),NSMinY(r),StripEdgeWidth,NSHeight(r));
    if (after) self.trailing.frame=NSMakeRect(NSMaxX(r)-StripEdgeWidth,NSMinY(r),StripEdgeWidth,NSHeight(r));
    self.leading.hidden=!before; self.trailing.hidden=!after;
}
@end
