// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/swipe.m -o /tmp/shell-swipe
// Two-finger history swipes on native page surfaces, driven by synthetic
// phased scroll events and a scripted tracker in place of the trackpad.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>

static NSMutableArray<NSString *> *commands;
static void recordCommand(const char *line) { [commands addObject:@(line)]; }

// Scripted gesture: amounts reported while the fingers move, then the phase
// AppKit reports on lift, then its settle animation.
static NSArray<NSNumber *> *script;
static NSEventPhase liftPhase;
static NSUInteger trackerCalls;
static CGFloat lastMin, lastMax;
static void scriptedTracker(NSEvent *e, CGFloat min, CGFloat max, ShellSwipeHandler handler) {
    trackerCalls++; lastMin = min; lastMax = max;
    for (NSNumber *amount in script) handler(amount.doubleValue, NSEventPhaseChanged, NO);
    CGFloat last = script.lastObject.doubleValue;
    handler(last, liftPhase, NO);
    handler(liftPhase == NSEventPhaseEnded ? (last > 0 ? 1 : -1) : 0, NSEventPhaseNone, YES);
}

static NSView *swipeArrow(ShellView *shell) {
    for (NSView *v in shell.content.subviews) if ([v.identifier isEqual:@"swipe-arrow"]) return v;
    return nil;
}
static ShellView *switchTarget;
static void switchingTracker(NSEvent *e, CGFloat min, CGFloat max, ShellSwipeHandler handler) {
    handler(0.6, NSEventPhaseChanged, NO);
    assert(swipeArrow(switchTarget));
    switchTarget.selected = @"2";
    // The next update drops the gesture and takes its arrow off the new tab.
    handler(0.7, NSEventPhaseChanged, NO);
    assert(!swipeArrow(switchTarget));
    handler(0.8, NSEventPhaseEnded, NO);
    assert(!swipeArrow(switchTarget));
    handler(1, NSEventPhaseNone, YES);
}
// The page loses its Back history while the fingers are down.
static ShellView *disableTarget;
static void disablingTracker(NSEvent *e, CGFloat min, CGFloat max, ShellSwipeHandler handler) {
    handler(0.6, NSEventPhaseChanged, NO);
    [disableTarget setNavigationBack:NO forward:NO loading:NO reload:YES];
    handler(0.9, NSEventPhaseEnded, NO);
    // Nothing was sent, so the arrow does not fill.
    assert(swipeArrow(disableTarget) && ((ShellSwipeArrow *)swipeArrow(disableTarget)).progress == 0);
    handler(1, NSEventPhaseNone, YES);
}

// Mid-gesture preview of the edge arrow when SHELL_PREVIEW_DIR is set.
static ShellView *previewShell;
static void previewTracker(NSEvent *e, CGFloat min, CGFloat max, ShellSwipeHandler handler) {
    handler(0.55, NSEventPhaseChanged, NO);
    NSString *dir = NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
    NSView *arrow = nil;
    for (NSView *v in previewShell.content.subviews) if ([v.identifier isEqual:@"swipe-arrow"]) arrow = v;
    assert(arrow && !arrow.hidden && NSMinX(arrow.frame) >= -48 && NSMinX(arrow.frame) < 40);
    if (dir.length) {
        NSBitmapImageRep *image = [previewShell bitmapImageRepForCachingDisplayInRect:previewShell.bounds];
        [previewShell cacheDisplayInRect:previewShell.bounds toBitmapImageRep:image];
        [[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
            writeToFile:[dir stringByAppendingPathComponent:@"swipe-back.png"] atomically:YES];
    }
    handler(0.55, NSEventPhaseCancelled, NO);
    handler(0, NSEventPhaseNone, YES);
}

// scrollingDeltaX/Y of a precise (trackpad or Magic Mouse) scroll event.
static NSEvent *scroll(CGFloat dx, CGFloat dy, CGScrollPhase phase, BOOL precise) {
    CGEventRef ref = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, (int32_t)dy, (int32_t)dx);
    CGEventSetIntegerValueField(ref, kCGScrollWheelEventIsContinuous, precise);
    CGEventSetIntegerValueField(ref, kCGScrollWheelEventScrollPhase, phase);
    NSEvent *e = [NSEvent eventWithCGEvent:ref];
    CFRelease(ref);
    return e;
}
static NSEvent *momentum(CGFloat dx, CGScrollPhase phase) {
    CGEventRef ref = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, 0, (int32_t)dx);
    CGEventSetIntegerValueField(ref, kCGScrollWheelEventIsContinuous, 1);
    CGEventSetIntegerValueField(ref, kCGScrollWheelEventScrollPhase, phase);
    CGEventSetIntegerValueField(ref, kCGScrollWheelEventMomentumPhase, kCGMomentumScrollPhaseBegin);
    NSEvent *e = [NSEvent eventWithCGEvent:ref];
    CFRelease(ref);
    return e;
}

static void reset(void) { [commands removeAllObjects]; trackerCalls = 0; }

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        commands = [NSMutableArray array];
        ShellSetCommandSink(recordCommand);
        ShellSetSwipeTestingHooks(1, scriptedTracker);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,900,640)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        ShellView *shell = [[ShellView alloc] initWithFrame:window.contentView.bounds];
        window.contentView = shell;
        [shell apply:@[@"S",@"1",@"1",@"1|4e657720546162|61626f75743a626c616e6b||"]];
        [shell layoutSubtreeIfNeeded];

        // The synthetic events carry the deltas AppKit reports to views.
        NSEvent *right = scroll(12, 1, kCGScrollPhaseBegan, YES);
        assert(right.phase == NSEventPhaseBegan && right.hasPreciseScrollingDeltas && right.scrollingDeltaX > 0);

        // Direction: content moving right (positive scrollingDeltaX, two
        // fingers moving right with natural scrolling) is Back.
        assert(ShellSwipeForAmount(0.4, NO) == ShellSwipeBack && ShellSwipeForAmount(-0.4, NO) == ShellSwipeForward);
        // Right-to-left layouts swap them, as WebKit does.
        assert(ShellSwipeForAmount(0.4, YES) == ShellSwipeForward && ShellSwipeForAmount(-0.4, YES) == ShellSwipeBack);
        assert(ShellSwipeForSwipeEvent(1, YES, YES) == ShellSwipeBack);
        assert(ShellSwipeForSwipeEvent(-1, YES, YES) == ShellSwipeForward);
        assert(ShellSwipeForSwipeEvent(1, NO, YES) == ShellSwipeNone);

        // New tab, PDF and other views without history: Back and Forward are
        // disabled, so nothing is claimed and scrolling continues as usual.
        [shell setNavigationBack:NO forward:NO loading:NO reload:NO];
        assert(![shell trackHistorySwipe:right] && ![shell trackHistorySwipe:scroll(-12, 1, kCGScrollPhaseBegan, YES)]);
        assert(!trackerCalls && !commands.count);

        // Back available: a completed swipe sends exactly the Back command.
        [shell setNavigationBack:YES forward:NO loading:NO reload:YES];
        script = @[@0.2, @0.6, @0.9]; liftPhase = NSEventPhaseEnded;
        assert([shell trackHistorySwipe:right]);
        assert(trackerCalls == 1 && lastMin == 0 && lastMax == 1);
        assert([commands isEqual:@[@"back\t1\t1"]]);
        // The edge arrow goes away when the gesture settles.
        for (NSView *v in shell.content.subviews) assert(![v.identifier isEqual:@"swipe-arrow"]);
        reset();

        // Lifting before AppKit's threshold cancels: no navigation.
        liftPhase = NSEventPhaseCancelled; script = @[@0.1, @0.2];
        assert([shell trackHistorySwipe:right] && trackerCalls == 1 && !commands.count);
        reset();

        // Forward is disabled, so a leftward gesture is not claimed.
        assert(![shell trackHistorySwipe:scroll(-12, 1, kCGScrollPhaseBegan, YES)] && !trackerCalls);

        // Both directions: Forward follows the Forward button.
        [shell setNavigationBack:YES forward:YES loading:NO reload:YES];
        script = @[@-0.3, @-0.8]; liftPhase = NSEventPhaseEnded;
        assert([shell trackHistorySwipe:scroll(-12, 2, kCGScrollPhaseBegan, YES)]);
        assert(lastMin == -1 && lastMax == 1 && [commands isEqual:@[@"forward\t1\t1"]]);
        reset();

        // A Began event without movement lets the first Changed event start it.
        script = @[@0.5]; liftPhase = NSEventPhaseEnded;
        assert(![shell trackHistorySwipe:scroll(0, 0, kCGScrollPhaseBegan, YES)]);
        assert([shell trackHistorySwipe:scroll(9, 1, kCGScrollPhaseChanged, YES)]);
        assert([commands isEqual:@[@"back\t1\t1"]]);
        reset();
        // Later Changed events of a gesture never start one.
        assert(![shell trackHistorySwipe:scroll(9, 1, kCGScrollPhaseChanged, YES)]);

        // Vertical scrolling, wheel clicks and momentum never navigate.
        assert(![shell trackHistorySwipe:scroll(3, 20, kCGScrollPhaseBegan, YES)]);
        assert(![shell trackHistorySwipe:scroll(5, 5, kCGScrollPhaseBegan, YES)]);
        assert(![shell trackHistorySwipe:scroll(12, 0, 0, NO)]);
        assert(![shell trackHistorySwipe:momentum(30, 0)]);
        // A momentum event never starts a swipe, even one carrying a scroll phase.
        NSEvent *phasedMomentum = momentum(30, kCGScrollPhaseBegan);
        assert(phasedMomentum.phase == NSEventPhaseBegan && phasedMomentum.momentumPhase != NSEventPhaseNone);
        assert(![shell trackHistorySwipe:phasedMomentum]);
        // A phased event without precise deltas (a plain wheel) never does either.
        NSEvent *coarse = scroll(12, 0, kCGScrollPhaseBegan, NO);
        assert(coarse.phase == NSEventPhaseBegan && !coarse.hasPreciseScrollingDeltas);
        assert(![shell trackHistorySwipe:coarse]);
        assert(!trackerCalls && !commands.count);

        // Only the toolbar's own buttons count. An enabled button tagged 21 in
        // the page does not make Back available.
        [shell setNavigationBack:NO forward:NO loading:NO reload:YES];
        NSButton *impostor = [NSButton buttonWithTitle:@"x" target:nil action:nil];
        impostor.tag = 21;
        [shell.content addSubview:impostor];
        // Put content first, so a deep tag search would reach the page's button.
        NSView *content = shell.content;
        [content removeFromSuperview];
        [shell addSubview:content positioned:NSWindowBelow relativeTo:nil];
        assert([shell viewWithTag:21] == impostor && ![shell trackHistorySwipe:right] && !trackerCalls);
        [impostor removeFromSuperview];
        [content removeFromSuperview];
        [shell addSubview:content];
        [shell setNavigationBack:YES forward:YES loading:NO reload:YES];

        // Back disabled while the fingers are down: the release sends nothing.
        disableTarget = shell;
        ShellSetSwipeTestingHooks(1, disablingTracker);
        assert([shell trackHistorySwipe:right] && !commands.count);
        [shell setNavigationBack:YES forward:YES loading:NO reload:YES];
        ShellSetSwipeTestingHooks(1, scriptedTracker);
        reset();

        // Each window tracks its own gesture start: a Began in one window does
        // not let a Changed event in another start a swipe.
        ShellView *other = [[ShellView alloc] initWithFrame:NSMakeRect(0,0,900,640)];
        [other apply:@[@"S",@"2",@"1",@"1|4e657720546162|61626f75743a626c616e6b||"]];
        [other setNavigationBack:YES forward:YES loading:NO reload:YES];
        assert(![shell trackHistorySwipe:scroll(0, 0, kCGScrollPhaseBegan, YES)]);
        assert(![other trackHistorySwipe:scroll(9, 1, kCGScrollPhaseChanged, YES)] && !trackerCalls);
        liftPhase = NSEventPhaseEnded; script = @[@0.5];
        assert([shell trackHistorySwipe:scroll(9, 1, kCGScrollPhaseChanged, YES)]);
        assert([commands isEqual:@[@"back\t1\t1"]]);
        reset();

        // Right-to-left: content moving left is Back.
        shell.userInterfaceLayoutDirection = NSUserInterfaceLayoutDirectionRightToLeft;
        [shell setNavigationBack:YES forward:NO loading:NO reload:YES];
        assert(![shell trackHistorySwipe:right] && !trackerCalls);
        script = @[@-0.5]; liftPhase = NSEventPhaseEnded;
        assert([shell trackHistorySwipe:scroll(-12, 1, kCGScrollPhaseBegan, YES)]);
        assert(lastMin == -1 && lastMax == 0 && [commands isEqual:@[@"back\t1\t1"]]);
        shell.userInterfaceLayoutDirection = NSUserInterfaceLayoutDirectionLeftToRight;
        reset();

        // System Settings → Swipe between pages off: nothing is claimed.
        ShellSetSwipeTestingHooks(0, scriptedTracker);
        assert(![shell trackHistorySwipe:right] && !trackerCalls);
        ShellSetSwipeTestingHooks(1, scriptedTracker);

        // Switching tabs during a gesture drops it and its arrow.
        [shell setNavigationBack:YES forward:NO loading:NO reload:YES];
        switchTarget = shell;
        ShellSetSwipeTestingHooks(1, switchingTracker);
        assert([shell trackHistorySwipe:right] && !commands.count);
        shell.selected = @"1";
        ShellSetSwipeTestingHooks(1, scriptedTracker);

        // The Back arrow slides in from the left edge while the fingers move.
        previewShell = shell;
        [shell setNavigationBack:YES forward:NO loading:NO reload:YES];
        NSView *page = ShellCreateNewTabView();
        page.frame = shell.content.bounds;
        [shell.content addSubview:page];
        ShellSetSwipeTestingHooks(1, previewTracker);
        assert([shell trackHistorySwipe:right] && !commands.count);
        ShellSetSwipeTestingHooks(1, scriptedTracker);

        // The tab strip scrolls horizontally on its own and never navigates.
        NSScrollView *stripScroll = (NSScrollView *)shell.strip.enclosingScrollView;
        if (stripScroll) [stripScroll.contentView scrollWheel:right];
        assert(!commands.count);

        ShellSetSwipeTestingHooks(-1, NULL);
        puts("Swipe navigation checks passed");
    }
    return 0;
}
