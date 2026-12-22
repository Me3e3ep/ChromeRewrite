// Chrome's "Warn Before Quitting (⌘Q)": hold ⌘Q to quit, or press it a
// second time while the reminder is showing. Quitting from the menu with the
// pointer, the Dock or a logout never waits.
#import <AppKit/AppKit.h>

typedef NS_ENUM(NSInteger, QuitGuardDecision) { QuitGuardWait, QuitGuardQuit };

@interface QuitGuard : NSObject
@property(nonatomic) NSTimeInterval holdDuration;   // Hold this long to quit.
@property(nonatomic) NSTimeInterval repeatWindow;   // A second press within this time quits.
@property(nonatomic,readonly) NSTimeInterval pressStart, lastRelease;
// Times are event timestamps (seconds since startup).
-(QuitGuardDecision)pressAt:(NSTimeInterval)time;
-(BOOL)heldLongEnoughAt:(NSTimeInterval)time;
-(void)releaseAt:(NSTimeInterval)time;
@end

@implementation QuitGuard
-(instancetype)init {
    if ((self=[super init])) { _holdDuration=1.0; _repeatWindow=2.0; }
    return self;
}
-(QuitGuardDecision)pressAt:(NSTimeInterval)time {
    if (_lastRelease>0 && time>=_lastRelease && time-_lastRelease<=_repeatWindow) {
        _lastRelease=0; _pressStart=0;
        return QuitGuardQuit;
    }
    _pressStart=time; _lastRelease=0;
    return QuitGuardWait;
}
-(BOOL)heldLongEnoughAt:(NSTimeInterval)time {
    return _pressStart>0 && time-_pressStart>=_holdDuration;
}
-(void)releaseAt:(NSTimeInterval)time {
    if (_pressStart>0) _lastRelease=MAX(time,_pressStart);
    _pressStart=0;
}
@end

static NSPanel *quitGuardPanel;
static NSUInteger quitGuardShown;
static BOOL QuitGuardReminderVisible(void) { return quitGuardPanel.visible; }
static void QuitGuardHideReminder(void) { [quitGuardPanel orderOut:nil]; }
static void QuitGuardShowReminder(NSTimeInterval seconds) {
    if (!quitGuardPanel) {
        NSRect frame=NSMakeRect(0,0,300,64);
        quitGuardPanel=[[NSPanel alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:YES];
        quitGuardPanel.releasedWhenClosed=NO;
        quitGuardPanel.opaque=NO;
        quitGuardPanel.backgroundColor=NSColor.clearColor;
        quitGuardPanel.level=NSStatusWindowLevel;
        quitGuardPanel.ignoresMouseEvents=YES;
        NSView *box=[[NSView alloc] initWithFrame:frame];
        box.wantsLayer=YES;
        box.layer.backgroundColor=[NSColor colorWithWhite:0.12 alpha:0.92].CGColor;
        box.layer.cornerRadius=12;
        NSTextField *label=[NSTextField labelWithString:@"Hold ⌘Q to quit, or press it again"];
        label.font=[NSFont systemFontOfSize:15 weight:NSFontWeightMedium];
        label.textColor=NSColor.whiteColor;
        label.alignment=NSTextAlignmentCenter;
        label.frame=NSMakeRect(10,20,280,22);
        [box addSubview:label];
        quitGuardPanel.contentView=box;
        quitGuardPanel.accessibilityLabel=label.stringValue;
    }
    NSScreen *screen=NSScreen.mainScreen ?: NSScreen.screens.firstObject;
    NSRect area=screen.visibleFrame, frame=quitGuardPanel.frame;
    [quitGuardPanel setFrameOrigin:NSMakePoint(NSMidX(area)-NSWidth(frame)/2,NSMidY(area)-NSHeight(frame)/2)];
    [quitGuardPanel orderFrontRegardless];
    NSUInteger shown=++quitGuardShown;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(seconds*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (shown==quitGuardShown) QuitGuardHideReminder();
    });
}

// The ⌘Q key press that triggered terminate:, not a menu click or Apple event.
static BOOL QuitGuardIsQuitKey(NSEvent *event) {
    NSEventModifierFlags f=event.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagShift|
        NSEventModifierFlagOption|NSEventModifierFlagControl);
    return event.type==NSEventTypeKeyDown && f==NSEventModifierFlagCommand &&
        [event.charactersIgnoringModifiers.lowercaseString isEqual:@"q"];
}

// Follows the key until it is released or held long enough. YES means quit.
static BOOL QuitGuardTrack(QuitGuard *guard, NSEvent *press) {
    if ([guard pressAt:press.timestamp]==QuitGuardQuit) { QuitGuardHideReminder(); return YES; }
    QuitGuardShowReminder(guard.holdDuration+guard.repeatWindow);
    for (;;) {
        NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
        if ([guard heldLongEnoughAt:now]) { QuitGuardHideReminder(); return YES; }
        NSDate *until=[NSDate dateWithTimeIntervalSinceNow:MAX(0.01,guard.pressStart+guard.holdDuration-now)];
        NSEvent *e=[NSApp nextEventMatchingMask:NSEventMaskKeyDown|NSEventMaskKeyUp|NSEventMaskFlagsChanged
            untilDate:until inMode:NSEventTrackingRunLoopMode dequeue:YES];
        if (!e || (e.type==NSEventTypeKeyDown && e.isARepeat)) continue;
        BOOL released=(e.type==NSEventTypeKeyUp && e.keyCode==press.keyCode) ||
            (e.type==NSEventTypeFlagsChanged && !(e.modifierFlags & NSEventModifierFlagCommand)) ||
            e.type==NSEventTypeKeyDown;
        if (!released) continue;
        [guard releaseAt:e.timestamp];
        // The reminder stays up exactly as long as a second press still quits.
        QuitGuardShowReminder(guard.repeatWindow);
        // Another key press still reaches its window or menu.
        if (e.type==NSEventTypeKeyDown) [NSApp postEvent:e atStart:YES];
        return NO;
    }
}
