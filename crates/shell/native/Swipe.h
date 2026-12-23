// Two-finger history swipes for page surfaces that WebKit does not handle
// itself, such as the native error page. WebKit pages use WebKit's own gesture
// (allowsBackForwardNavigationGestures), which slides the page and only begins
// once the page cannot scroll further horizontally.
//
// Direction follows AppKit, Safari and Chrome. scrollingDeltaX and the swipe
// gestureAmount already include the "Natural scrolling" setting, so with it on
// (the macOS default) moving two fingers RIGHT goes Back and LEFT goes Forward,
// and the page follows the fingers. With natural scrolling off, both flip.
// Set ShellSwipeBackSign to -1 to swap them here (WebKit pages keep WebKit's
// mapping; see the report on claude/swipe-navigation).
static const CGFloat ShellSwipeBackSign = 1;

// The only commands a swipe sends, matching the toolbar buttons.
typedef NS_ENUM(NSInteger, ShellSwipe) { ShellSwipeBack = -1, ShellSwipeNone = 0, ShellSwipeForward = 1 };

static ShellSwipe ShellSwipeForAmount(CGFloat amount) {
    if (amount == 0) return ShellSwipeNone;
    return amount * ShellSwipeBackSign > 0 ? ShellSwipeBack : ShellSwipeForward;
}

static ShellSwipeTracker swipeTracker;
static int swipePreference = -1;
void ShellSetSwipeTestingHooks(int enabled, ShellSwipeTracker tracker) {
    swipePreference = enabled;
    swipeTracker = tracker;
}
// System Settings → Trackpad → More Gestures → Swipe between pages (scroll with
// two fingers), and Mouse → Swipe between pages for a Magic Mouse.
static BOOL swipeEnabled(void) {
    return swipePreference >= 0 ? swipePreference : NSEvent.isSwipeTrackingFromScrollEventsEnabled;
}

// A gesture starts on the first horizontal-dominant movement of a phased,
// precise scroll (trackpad or Magic Mouse). Legacy wheel clicks, momentum and
// vertical movement never navigate. 0 when this event cannot start a swipe.
static ShellSwipe ShellSwipeCandidate(NSEvent *e, BOOL canBack, BOOL canForward, BOOL fresh) {
    if (e.type != NSEventTypeScrollWheel || !e.hasPreciseScrollingDeltas || e.momentumPhase != NSEventPhaseNone) return ShellSwipeNone;
    if (e.phase != NSEventPhaseBegan && !(fresh && e.phase == NSEventPhaseChanged)) return ShellSwipeNone;
    if (!swipeEnabled() || fabs(e.scrollingDeltaX) <= fabs(e.scrollingDeltaY)) return ShellSwipeNone;
    ShellSwipe direction = ShellSwipeForAmount(e.scrollingDeltaX);
    if (direction == ShellSwipeBack && !canBack) return ShellSwipeNone;
    if (direction == ShellSwipeForward && !canForward) return ShellSwipeNone;
    return direction;
}

// Three-finger "Swipe between pages" arrives as one NSEventTypeSwipe. WebKit
// maps a positive deltaX to Back, so this surface matches its pages.
static ShellSwipe ShellSwipeForSwipeEvent(CGFloat deltaX, BOOL canBack, BOOL canForward) {
    if (deltaX > 0 && canBack) return ShellSwipeBack;
    if (deltaX < 0 && canForward) return ShellSwipeForward;
    return ShellSwipeNone;
}

static void systemTracker(NSEvent *e, CGFloat min, CGFloat max, ShellSwipeHandler handler) {
    [e trackSwipeEventWithOptions:NSEventSwipeTrackingLockDirection | NSEventSwipeTrackingClampGestureAmount
         dampenAmountThresholdMin:min max:max
                     usingHandler:^(CGFloat amount, NSEventPhase phase, BOOL complete, BOOL *stop) {
        handler(amount, phase, complete);
    }];
}

// Chrome-style arrow at the edge the user is pulling from. It fills once
// releasing would navigate.
@interface ShellSwipeArrow : NSView
@property(nonatomic) ShellSwipe direction;
@property(nonatomic) CGFloat progress;
@end
@implementation ShellSwipeArrow
-(NSView *)hitTest:(NSPoint)point { return nil; }
-(void)drawRect:(NSRect)dirty {
    BOOL armed = self.progress >= 1;  // released past AppKit's threshold
    NSRect circle = NSInsetRect(self.bounds, 2, 2);
    NSBezierPath *disc = [NSBezierPath bezierPathWithOvalInRect:circle];
    [(armed ? ThemeColor(ThemeAccent) : ThemeColor(ThemePopup)) setFill];
    [disc fill];
    [ThemeColor(ThemePopupEdge) setStroke];
    [disc stroke];
    NSImage *arrow = [NSImage imageWithSystemSymbolName:self.direction == ShellSwipeBack ? @"arrow.left" : @"arrow.right"
                               accessibilityDescription:nil];
    arrow = [arrow imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:18 weight:NSFontWeightSemibold]];
    NSImage *tinted = [NSImage imageWithSize:arrow.size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [arrow drawInRect:rect];
        [(armed ? ThemeColor(ThemeOnAccent) : ThemeColor(ThemeIcon)) set];
        NSRectFillUsingOperation(rect, NSCompositingOperationSourceAtop);
        return YES;
    }];
    NSSize size = tinted.size;
    [tinted drawInRect:NSMakeRect(NSMidX(circle) - size.width / 2, NSMidY(circle) - size.height / 2, size.width, size.height)];
}
@end

@implementation ShellView (Swipe)
-(BOOL)swipeCanGo:(ShellSwipe)direction {
    if (!self.selected.length) return NO;
    return [(NSButton *)[self viewWithTag:direction == ShellSwipeBack ? 21 : 22] isEnabled];
}
-(void)finishSwipe:(ShellSwipe)direction {
    if (direction != ShellSwipeNone && [self swipeCanGo:direction])
        [self emitPageControl:direction == ShellSwipeBack ? @"back" : @"forward"];
}
-(void)showSwipeArrow:(ShellSwipeArrow *)arrow amount:(CGFloat)amount {
    NSRect bounds = self.content.bounds;
    CGFloat progress = MIN(1, fabs(amount)), size = 48;
    arrow.direction = ShellSwipeForAmount(amount) ?: arrow.direction;
    arrow.progress = progress;
    // Slide in from the edge the page would reveal.
    CGFloat travel = progress * (size + 16) - size;
    CGFloat x = arrow.direction == ShellSwipeBack ? travel : NSMaxX(bounds) - size - travel;
    arrow.frame = NSMakeRect(x, NSMidY(bounds) - size / 2, size, size);
    arrow.hidden = progress == 0;
    arrow.needsDisplay = YES;
}
// Claims a scroll event that begins a history swipe and tracks it to the end.
// Callers swallow claimed events. Back and Forward follow the toolbar buttons,
// so a swipe can never navigate where a click could not. A Began event often
// carries no movement, so the first Changed event of a gesture may start it.
-(BOOL)trackHistorySwipe:(NSEvent *)e {
    static BOOL fresh;
    BOOL wasFresh = fresh;
    fresh = e.phase == NSEventPhaseBegan;
    ShellSwipe direction = ShellSwipeCandidate(e, [self swipeCanGo:ShellSwipeBack], [self swipeCanGo:ShellSwipeForward], wasFresh);
    if (direction == ShellSwipeNone) return NO;
    CGFloat backAmount = ShellSwipeBackSign;
    CGFloat min = MIN(0, MIN([self swipeCanGo:ShellSwipeBack] ? backAmount : 0, [self swipeCanGo:ShellSwipeForward] ? -backAmount : 0));
    CGFloat max = MAX(0, MAX([self swipeCanGo:ShellSwipeBack] ? backAmount : 0, [self swipeCanGo:ShellSwipeForward] ? -backAmount : 0));
    ShellSwipeArrow *arrow = [[ShellSwipeArrow alloc] initWithFrame:NSZeroRect];
    arrow.direction = direction;
    arrow.hidden = YES;
    arrow.identifier = @"swipe-arrow";
    [self.content addSubview:arrow positioned:NSWindowAbove relativeTo:nil];
    __weak ShellView *weak = self;
    NSString *tab = self.selected;
    __block ShellSwipe chosen = ShellSwipeNone;
    __block BOOL ended = NO;
    (swipeTracker ?: systemTracker)(e, min, max, ^(CGFloat amount, NSEventPhase phase, BOOL complete) {
        ShellView *shell = weak;
        if (!ended) [shell showSwipeArrow:arrow amount:amount];
        else arrow.alphaValue = MIN(1, fabs(amount));
        // Lifting past the threshold ends the gesture, and AppKit animates to
        // ±1. Navigate then, as Chrome does, rather than after the animation.
        if (!ended && (phase == NSEventPhaseEnded || phase == NSEventPhaseCancelled)) {
            ended = YES;
            chosen = phase == NSEventPhaseEnded ? ShellSwipeForAmount(amount) : ShellSwipeNone;
            arrow.progress = chosen ? 1 : 0;
            arrow.needsDisplay = YES;
            // A tab switch during the gesture cancels it.
            if ([shell.selected isEqual:tab]) [shell finishSwipe:chosen];
        }
        if (complete) [arrow removeFromSuperview];
    });
    return YES;
}
-(BOOL)historySwipeWithEvent:(NSEvent *)e {
    if (e.type != NSEventTypeSwipe) return NO;
    ShellSwipe direction = ShellSwipeForSwipeEvent(e.deltaX, [self swipeCanGo:ShellSwipeBack], [self swipeCanGo:ShellSwipeForward]);
    [self finishSwipe:direction];
    return direction != ShellSwipeNone;
}
@end
