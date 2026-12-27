// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/tab_drag_live.m -o /tmp/tab-drag-live
// Live tab and group dragging with synthetic events on offscreen-content
// windows: frames move before mouse-up, the drop matches what was shown, Esc
// reverts, clicks stay clicks, groups move as one block, renders mid-drag
// keep the drag, and the group underline starts at the chip's leading edge.
// Synthetic data only. Set SHELL_PREVIEW_DIR to write tab-drag-*.png previews.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
#import <objc/runtime.h>

@interface NSWorkspace (TestMotion)
-(BOOL)testReducedMotion;
-(BOOL)testFullMotion;
@end
@implementation NSWorkspace (TestMotion)
-(BOOL)testReducedMotion { return YES; }
-(BOOL)testFullMotion { return NO; }
@end

@implementation NSEvent (UnavailablePeriodicEvents)
+(void)testUnavailablePeriodicAfterDelay:(NSTimeInterval)delay withPeriod:(NSTimeInterval)period {
    [NSException raise:NSInternalInconsistencyException format:@"Periodic events already in use"];
}
@end

// Feeds the tracking loop queued events; a queued block runs as a probe after
// the loop has handled the event before it.
@interface DragWindow : NSWindow
@property(nonatomic,strong) NSMutableArray *events;
@end
@implementation DragWindow
-(NSEvent *)nextEventMatchingMask:(NSEventMask)mask {
    while (self.events.count) {
        id next=self.events.firstObject;
        [self.events removeObjectAtIndex:0];
        if ([next isKindOfClass:NSEvent.class]) return next;
        ((void (^)(void))next)();
    }
    return nil;
}
@end

#pragma mark Model and host

// A small stand-in for the coordinator: tabs as [id, gid], groups by id.
static NSMutableArray<NSMutableArray *> *model;
static NSMutableDictionary<NSString *, NSMutableDictionary *> *groups;
static NSMutableDictionary<NSString *, NSString *> *titles;
static NSString *selectedTab=@"1";
static NSString *command;
static NSMutableArray<NSString *> *commands;
static ShellView *host;
static BOOL hostApplies;

static NSArray *snapshot(void) {
    NSMutableArray *s=[@[@"S",@"1",selectedTab] mutableCopy];
    for (NSArray *t in model) {
        NSString *gid=t[1];
        NSDictionary *g=groups[gid];
        [s addObject:[NSString stringWithFormat:@"%@|%@||%@|%@|%@|%@",t[0],encode(titles[t[0]] ?: [@"Tab " stringByAppendingString:t[0]]),
            g ? encode(g[@"name"]) : @"",g ? encode(g[@"color"]) : @"",gid,[g[@"collapsed"] boolValue] ? @"1" : @"0"]];
    }
    return s;
}
static void reset(NSArray *tabs) {
    model=[NSMutableArray array];
    for (NSArray *t in tabs) [model addObject:[t mutableCopy]];
    titles=[NSMutableDictionary dictionary];
    groups=[@{@"10":[@{@"name":@"Hello world",@"color":@"blue",@"collapsed":@NO} mutableCopy],
              @"20":[@{@"name":@"Reading",@"color":@"green",@"collapsed":@NO} mutableCopy]} mutableCopy];
    selectedTab=@"1";
    [host apply:snapshot()];
    [host layoutSubtreeIfNeeded];
}
static void receive(const char *line) {
    command=@(line); [commands addObject:command];
    if (!hostApplies) return;
    NSArray *p=[command componentsSeparatedByString:@"\t"];
    if ([p[0] isEqual:@"drop"]) {
        NSUInteger i=[model indexOfObjectPassingTest:^BOOL(NSMutableArray *t, NSUInteger n, BOOL *stop) { return [t[0] isEqual:p[2]]; }];
        NSMutableArray *tab=model[i]; [model removeObjectAtIndex:i];
        tab[1]=[p[4] isEqual:@"-"] ? @"" : p[4];
        [model insertObject:tab atIndex:MIN((NSUInteger)[p[3] integerValue],model.count)];
    } else if ([p[0] isEqual:@"groupmove"]) {
        NSMutableArray *members=[NSMutableArray array], *rest=[NSMutableArray array];
        for (NSMutableArray *t in model) [([t[1] isEqual:p[2]] ? members : rest) addObject:t];
        [rest replaceObjectsInRange:NSMakeRange(MIN((NSUInteger)[p[3] integerValue],rest.count),0) withObjectsFromArray:members];
        model=rest;
    } else if ([p[0] isEqual:@"select"]) {
        selectedTab=p[2];
    } else if ([p[0] isEqual:@"collapse"]) {
        groups[p[2]][@"collapsed"]=@([p[3] isEqual:@"true"]);
    } else return;
    [host apply:snapshot()];
}

#pragma mark Helpers

static DragWindow *window;
static NSString *previewDir;
static NSPoint at(CGFloat x, CGFloat y) { return [host.strip convertPoint:NSMakePoint(x,y) toView:nil]; }
static NSEvent *mouse(NSEventType kind, NSPoint p) {
    return [NSEvent mouseEventWithType:kind location:p modifierFlags:0 timestamp:0
        windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
}
static NSEvent *moved(CGFloat x) { return mouse(NSEventTypeLeftMouseDragged,at(x,16)); }
static NSEvent *up(CGFloat x) { return mouse(NSEventTypeLeftMouseUp,at(x,16)); }
static NSEvent *esc(void) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
        windowNumber:window.windowNumber context:nil characters:@"\e" charactersIgnoringModifiers:@"\e" isARepeat:NO keyCode:53];
}
static TabButton *tab(NSString *tid) {
    for (NSView *v in host.strip.subviews) if ([v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost && [((TabButton *)v).tid isEqual:tid]) return (TabButton *)v;
    return nil;
}
static GroupButton *chip(NSString *gid) {
    for (NSView *v in host.strip.subviews) if ([v isKindOfClass:GroupButton.class] && [((GroupButton *)v).gid isEqual:gid]) return (GroupButton *)v;
    return nil;
}
static NSMutableDictionary *frames(void) {
    NSMutableDictionary *f=[NSMutableDictionary dictionary];
    for (NSView *v in host.strip.subviews) {
        if ([v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost) f[((TabButton *)v).tid]=[NSValue valueWithRect:v.frame];
        if ([v isKindOfClass:GroupButton.class]) f[[@"g" stringByAppendingString:((GroupButton *)v).gid]]=[NSValue valueWithRect:v.frame];
    }
    return f;
}
static CGFloat minX(NSDictionary *f, NSString *key) { return NSMinX([f[key] rectValue]); }
// Leftover points widen the first tabs, so tabs can differ by one point and
// a new order can settle by one.
static BOOL near(CGFloat a, CGFloat b) { return fabs(a-b)<=1; }
static void sameFrames(NSDictionary *a, NSDictionary *b) {
    for (NSString *key in a) {
        if (!b[key]) continue;
        if (!NSEqualRects([a[key] rectValue],[b[key] rectValue]))
            NSLog(@"%@ moved %@ -> %@",key,NSStringFromRect([a[key] rectValue]),NSStringFromRect([b[key] rectValue]));
        assert(NSEqualRects([a[key] rectValue],[b[key] rectValue]));
    }
}
// Press `source` at strip x `grab`, then feed the queued events and probes.
// `left` events must remain: the loop ended before them.
static void pressLeaving(NSView *source, CGFloat x, NSArray *steps, NSUInteger left) {
    command=nil; [commands removeAllObjects];
    window.events=[steps mutableCopy];
    [source mouseDown:mouse(NSEventTypeLeftMouseDown,at(x,16))];
    assert(window.events.count==left);
    [window.events removeAllObjects];
}
static void press(NSView *source, CGFloat x, NSArray *steps) { pressLeaving(source,x,steps,0); }
// A drag selects its tab on the way; this asks whether anything else was sent.
static BOOL dropped(void) {
    for (NSString *c in commands) if (![c hasPrefix:@"select\t"]) return YES;
    return NO;
}
static NSBitmapImageRep *capture(void) {
    [host layoutSubtreeIfNeeded];
    [host displayIfNeeded];
    NSRect top=NSMakeRect(0,NSHeight(host.bounds)-48,NSWidth(host.bounds),48);
    NSBitmapImageRep *rep=[host bitmapImageRepForCachingDisplayInRect:top];
    [host cacheDisplayInRect:top toBitmapImageRep:rep];
    return rep;
}
static void preview(NSString *name) {
    if (!previewDir) return;
    if ([name containsString:@"-mid-"])
        name=[name stringByReplacingOccurrencesOfString:@"-mid-" withString:[NSString stringWithFormat:@"-mid-%d-",(int)NSWidth(host.bounds)]];
    NSData *png=[capture() representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert([png writeToFile:[previewDir stringByAppendingPathComponent:name] atomically:YES]);
}
static void setDark(BOOL dark) {
    NSAppearance *look=[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    NSApp.appearance=look; window.appearance=look;
    [host viewDidChangeEffectiveAppearance];
    for (NSView *v in host.strip.subviews) v.needsDisplay=YES;
}

#pragma mark Checks

static NSArray *basic(void) { return @[@[@"1",@"10"],@[@"2",@"10"],@[@"3",@""],@[@"4",@""],@[@"5",@""]]; }

// The underline runs from the chip's leading edge, not its middle, through the
// last member, in both appearances. A collapsed chip has none.
static void checkUnderline(BOOL dark) {
    setDark(dark);
    reset(basic());
    GroupButton *g=chip(@"10");
    __block NSBitmapImageRep *rep=capture();
    CGFloat scale=rep.pixelsWide/NSWidth(host.bounds);
    NSRect r=[host convertRect:g.frame fromView:host.strip];
    // Bitmap rows count down from the top of the capture, which is the top of
    // the shell; the underline is the chip's bottom two points.
    CGFloat row=NSMaxY(host.bounds)-(NSMinY(r)+1);
    NSColorSpace *srgb=NSColorSpace.sRGBColorSpace;
    BOOL (^blue)(CGFloat)=^BOOL(CGFloat x) {
        NSColor *c=[[rep colorAtX:(NSInteger)(x*scale) y:(NSInteger)(row*scale)] colorUsingColorSpace:srgb];
        return c.blueComponent-c.redComponent>0.25;
    };
    CGFloat start=-1;
    for (CGFloat x=NSMinX(r)-4;x<NSMidX(r);x+=0.5) if (blue(x)) { start=x; break; }
    NSLog(@"%@ underline starts at %.1f, chip %.1f-%.1f",dark ? @"dark" : @"light",start,NSMinX(r),NSMaxX(r));
    assert(start>=NSMinX(r) && start-NSMinX(r)<=4);
    // Unbroken under the chip and the inactive member. The selected member's
    // base stays open, as in Chrome.
    for (CGFloat x=start+2;x<NSMaxX(r);x+=2) assert(blue(x));
    NSRect member=[host convertRect:tab(@"2").frame fromView:host.strip];
    for (CGFloat x=NSMinX(member)+1;x<NSMaxX(member)-1;x+=4) assert(blue(x));
    // Geometry matches the pixels: the pill starts 2 points in.
    assert(NSMinX(NSInsetRect(g.bounds,2,7))==2);
    preview(dark ? @"tab-drag-underline-dark.png" : @"tab-drag-underline-light.png");
    groups[@"10"][@"collapsed"]=@YES; [host apply:snapshot()];
    rep=capture();
    for (CGFloat x=NSMinX(r)+3;x<NSMaxX(r)-1;x+=2) assert(!blue(x));
    groups[@"10"][@"collapsed"]=@NO; [host apply:snapshot()];
}

static void checkClicks(void) {
    reset(basic());
    NSDictionary *before=frames();
    TabButton *t3=tab(@"3");
    CGFloat mid=NSMidX(t3.frame);
    // Within Chrome's 10-point threshold a press is a click: it selects.
    press(t3,mid,@[moved(mid+6),^{ sameFrames(before,frames()); assert(!command); },up(mid+8)]);
    assert([command isEqual:@"select\t1\t3"]);
    // A click in the close box closes.
    CGFloat close=NSMinX(t3.frame)+t3.closeCenter.x;
    press(t3,close,@[up(close)]);
    assert([command isEqual:@"close\t1\t3"]);
    // Esc before the threshold just ends the press.
    pressLeaving(t3,mid,@[moved(mid+4),esc(),up(mid+4)],1);
    assert(!command);
    // A press on the close box never drags; releasing outside it does nothing.
    NSDictionary *still=frames();
    press(t3,close,@[moved(close-60),^{ assert(!host.stripDrag); sameFrames(still,frames()); },up(close-60)]);
    assert(!command);
    press(t3,close,@[moved(close-3),up(close-2)]);
    assert([command isEqual:@"close\t1\t3"]);
    sameFrames(before,frames());
    // A group chip click toggles collapse.
    GroupButton *g=chip(@"10");
    press(g,NSMidX(g.frame),@[moved(NSMidX(g.frame)+3),up(NSMidX(g.frame)+3)]);
    assert([command isEqual:@"collapse\t1\t10\ttrue"]);
}

static void checkTabFollows(void) {
    reset(basic());
    NSDictionary *before=frames();
    TabButton *t5=tab(@"5");
    CGFloat w=NSWidth(t5.frame), grab=NSMidX(t5.frame), target=NSMidX([before[@"3"] rectValue]);
    __block NSDictionary *seen=nil;
    press(t5,grab,@[moved(grab-40),^{
        // Lifted after the threshold, following the pointer.
        NSDictionary *f=frames();
        assert(t5.lifted && !dropped());
        // Selected as the drag began, like Chrome.
        assert([commands.firstObject isEqual:@"select\t1\t5"] && t5.active);
        assert(near(minX(f,@"5"),minX(before,@"5")-40));
        assert(host.strip.subviews.lastObject==t5);
    },moved(target),^{
        NSDictionary *f=frames();
        assert(!dropped());
        assert(near(minX(f,@"5"),target-w/2));
        // Tabs it passed slide right by its width; the rest stay.
        assert(near(minX(f,@"3"),minX(before,@"3")+w));
        assert(near(minX(f,@"4"),minX(before,@"4")+w));
        assert(near(minX(f,@"1"),minX(before,@"1")) && near(minX(f,@"g10"),minX(before,@"g10")));
        // The drag stays horizontal.
        assert(NSMinY(t5.frame)==NSMinY([before[@"5"] rectValue]));
        seen=f;
    },moved(target+w/4),^{
        assert(near(NSMinX(t5.frame),target+w/4-w/2) && near(minX(frames(),@"3"),minX(seen,@"3")));
        preview(@"tab-drag-tab-mid-light.png");
        setDark(YES); preview(@"tab-drag-tab-mid-dark.png"); setDark(NO);
    },moved(target),up(target)]);
    assert([command isEqual:@"drop\t1\t5\t2\t-"]);
    // The render that follows matches what the drag showed.
    NSDictionary *after=frames();
    for (NSString *key in @[@"g10",@"1",@"2",@"3",@"4",@"5"]) assert(near(minX(after,key),minX(seen,key)));
    assert(!t5.lifted && !host.stripDrag);
    // Clamped to the strip at both ends.
    reset(basic());
    TabButton *t1=tab(@"1");
    CGFloat g1=NSMidX(t1.frame), total=0;
    for (NSValue *f in frames().allValues) total=MAX(total,NSMaxX(f.rectValue));
    press(t1,g1,@[moved(-30),^{ assert(NSMinX(t1.frame)==0); },moved(total+30),^{ assert(near(NSMaxX(t1.frame),total)); },esc()]);
}

static void checkEscape(void) {
    reset(basic());
    NSDictionary *before=frames();
    TabButton *t5=tab(@"5");
    NSColor *original=t5.groupColor;
    CGFloat grab=NSMidX(t5.frame), target=NSMidX([before[@"2"] rectValue]);
    pressLeaving(t5,grab,@[moved(target),^{
        // Between two members: the tab previews the group's underline.
        assert([host.stripDrag.liveGroup isEqual:@"10"] && t5.groupColor);
        assert(near(minX(frames(),@"2"),minX(before,@"2")+NSWidth(t5.frame)));
    },esc(),up(target)],1);
    // The release after Esc never reaches the loop: no drop.
    assert(!dropped() && !host.stripDrag && !t5.lifted);
    assert(t5.groupColor==original);
    sameFrames(before,frames());
}

static void checkGroupMembership(void) {
    reset(basic());
    NSDictionary *before=frames();
    // Joins a group when dropped between its tabs.
    TabButton *t3=tab(@"3");
    press(t3,NSMidX(t3.frame),@[moved(NSMidX([before[@"2"] rectValue])),^{ assert(t3.groupColor); },up(NSMidX([before[@"2"] rectValue]))]);
    assert([command isEqual:@"drop\t1\t3\t1\t10"]);
    assert(tab(@"3").groupColor && [tab(@"3").gid isEqual:@"10"]);
    // Now 1, 3, 2 in the group. A small nudge keeps the last member in it.
    TabButton *t2=tab(@"2");
    CGFloat m2=NSMidX(t2.frame);
    press(t2,m2,@[moved(m2+60),^{ assert([host.stripDrag.liveGroup isEqual:@"10"]); },up(m2+60)]);
    assert([command isEqual:@"drop\t1\t2\t2\t10"]);
    // Past the group's edge it leaves, and the underline goes with it.
    t2=tab(@"2"); m2=NSMidX(t2.frame);
    press(t2,m2,@[moved(m2+NSWidth(t2.frame)*0.75),^{ assert(!host.stripDrag.liveGroup.length && !t2.groupColor); },up(m2+NSWidth(t2.frame)*0.75)]);
    assert([command isEqual:@"drop\t1\t2\t3\t-"]);
    // Before the chip a tab is never grouped.
    TabButton *t4=tab(@"4");
    press(t4,NSMidX(t4.frame),@[moved(5),up(5)]);
    assert([command isEqual:@"drop\t1\t4\t0\t-"]);
}

static void checkGroupBlock(void) {
    reset(basic());
    NSDictionary *before=frames();
    GroupButton *g=chip(@"10");
    CGFloat w=NSWidth(tab(@"3").frame), cw=NSWidth(g.frame), block=cw+2*w;
    __block NSDictionary *seen=nil;
    press(g,NSMidX(g.frame),@[moved(NSMidX(g.frame)+3*w),^{
        NSDictionary *f=frames();
        assert(!command);
        // Chip and members move as one block; a group drag selects nothing.
        assert(near(minX(f,@"1"),minX(f,@"g10")+cw) && near(minX(f,@"2"),minX(f,@"1")+w));
        assert(near(minX(f,@"g10"),minX(before,@"g10")+3*w));
        // The tabs it passed close up behind it.
        assert(near(minX(f,@"3"),0) && near(minX(f,@"4"),w) && near(minX(f,@"5"),2*w));
        assert(!g.hidden);
        seen=f;
    },moved(NSMidX(g.frame)+3*w-w/3),^{
        preview(@"tab-drag-group-mid-light.png");
        setDark(YES); preview(@"tab-drag-group-mid-dark.png"); setDark(NO);
    },moved(NSMidX(g.frame)+3*w),up(NSMidX(g.frame)+3*w)]);
    assert([command isEqual:@"groupmove\t1\t10\t3"]);
    NSDictionary *after=frames();
    for (NSString *key in seen) assert(near(minX(after,key),minX(seen,key)));
    (void)block;
    // Collapsed: the chip alone is the block, and it can move to the front.
    groups[@"10"][@"collapsed"]=@YES; [host apply:snapshot()]; [host layoutSubtreeIfNeeded];
    g=chip(@"10"); before=frames();
    assert(!tab(@"1") && !tab(@"2"));
    press(g,NSMidX(g.frame),@[moved(10),^{
        NSDictionary *f=frames();
        assert(near(minX(f,@"g10"),0) && near(minX(f,@"3"),NSWidth(g.frame)));
    },up(10)]);
    assert([command isEqual:@"groupmove\t1\t10\t0"]);
}

// A dragged group passes other groups whole; it never lands inside one.
static void checkNoNesting(void) {
    reset(@[@[@"1",@"10"],@[@"2",@"10"],@[@"3",@"20"],@[@"4",@"20"],@[@"5",@""]]);
    NSDictionary *before=frames();
    GroupButton *g=chip(@"10");
    CGFloat from=minX(before,@"g20"), to=NSMaxX([before[@"4"] rectValue]);
    for (CGFloat x=from;x<=to;x+=17) {
        press(g,NSMidX(g.frame),@[moved(x),^{
            NSDictionary *f=frames();
            // Group 20 stays contiguous around the block.
            assert(near(minX(f,@"3"),NSMaxX([f[@"g20"] rectValue])) && near(minX(f,@"4"),NSMaxX([f[@"3"] rectValue])));
        },esc()]);
        press(g,NSMidX(g.frame),@[moved(x),up(x)]);
        // Before group 20 (0), after it (2) or after tab 5 (3); never 1.
        assert([command hasPrefix:@"groupmove\t1\t10\t"] && ![command isEqual:@"groupmove\t1\t10\t1"]);
        reset(@[@[@"1",@"10"],@[@"2",@"10"],@[@"3",@"20"],@[@"4",@"20"],@[@"5",@""]]);
        g=chip(@"10");
    }
}

// A title change or a closed tab arrives while the user drags.
static void checkRenderMidDrag(void) {
    reset(basic());
    NSDictionary *before=frames();
    TabButton *t5=tab(@"5");
    CGFloat w=NSWidth(t5.frame), grab=NSMidX(t5.frame), target=NSMidX([before[@"3"] rectValue]);
    press(t5,grab,@[moved(target),^{
        titles[@"1"]=@"Renamed"; titles[@"5"]=@"Loading"; [host apply:snapshot()];
        NSDictionary *f=frames();
        assert(host.stripDrag && t5.lifted && host.strip.subviews.lastObject==t5);
        assert(near(minX(f,@"5"),target-w/2) && near(minX(f,@"3"),minX(before,@"3")+w));
        assert([tab(@"1").title isEqual:@"Renamed"]);
    },moved(target-10),^{ assert(near(NSMinX(t5.frame),target-10-w/2)); },up(target)]);
    assert([command isEqual:@"drop\t1\t5\t2\t-"]);
    // The dragged tab closes mid-drag: the drag ends without a drop.
    reset(basic());
    t5=tab(@"5");
    pressLeaving(t5,NSMidX(t5.frame),@[moved(target),^{
        [model removeLastObject]; selectedTab=@"1"; [host apply:snapshot()];
    },moved(target-20),up(target-20)],1);
    // The next event ends the drag; the release is not a drop.
    assert(!dropped() && !host.stripDrag && !tab(@"5"));
    assert(near(NSMinX(tab(@"3").frame),NSMaxX(tab(@"2").frame)) && near(NSMinX(tab(@"4").frame),NSMaxX(tab(@"3").frame)));
}

// Release over another window's strip moves the tab there.
static void checkMoveToWindow(void) {
    reset(basic());
    NSWindow *other=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,700,300)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    other.releasedWhenClosed=NO;
    ShellView *dest=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,700,300)];
    other.contentView=dest;
    NSRect screen=(window.screen ?: NSScreen.mainScreen).visibleFrame;
    [window setFrameTopLeftPoint:NSMakePoint(NSMinX(screen),NSMaxY(screen))];
    [other setFrameOrigin:NSMakePoint(NSMinX(screen)+40,NSMinY(screen)+10)];
    [other orderFront:nil];
    [dest apply:@[@"S",@"2",@"7",@"7|41|||||0",@"8|42|||||0"]]; [dest layoutSubtreeIfNeeded];
    NSPoint q=[dest.strip convertPoint:NSMakePoint(NSMaxX(dest.strip.subviews.lastObject.frame)-5,16) toView:nil];
    NSPoint p=[window convertPointFromScreen:[other convertPointToScreen:q]];
    TabButton *t5=tab(@"5");
    NSDictionary *before=frames();
    CGFloat grab=NSMidX(t5.frame);
    window.events=[@[mouse(NSEventTypeLeftMouseDragged,p),^{
        // Outside this strip's band the tab shows where it would return.
        assert(!host.stripDrag.attached);
        sameFrames(before,frames());
    },mouse(NSEventTypeLeftMouseUp,p)] mutableCopy];
    command=nil;
    [t5 mouseDown:mouse(NSEventTypeLeftMouseDown,at(grab,16))];
    NSLog(@"moveto: %@",command);
    assert([command isEqual:@"moveto\t1\t5\t2\t2"]);
    // Another app's window over that strip hides it: no target.
    NSWindow *blocker=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,200,120)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    blocker.releasedWhenClosed=NO;
    NSPoint sp=[other convertPointToScreen:q];
    [blocker setFrameOrigin:NSMakePoint(sp.x-100,sp.y-60)]; [blocker orderFront:nil];
    press(t5,grab,@[mouse(NSEventTypeLeftMouseDragged,p),mouse(NSEventTypeLeftMouseUp,p)]);
    assert(!dropped());
    [blocker close];
    // Below the strip with no window under the pointer: nothing.
    press(t5,grab,@[mouse(NSEventTypeLeftMouseDragged,at(grab,-90)),up(grab),]);
    assert([command isEqual:@"drop\t1\t5\t4\t-"]);
    press(t5,grab,@[mouse(NSEventTypeLeftMouseDragged,at(grab,-90)),mouse(NSEventTypeLeftMouseUp,at(grab,-90))]);
    assert(!command);
    [other close];
}

// Slides animate on periodic events while the loop runs.
static void checkAnimation(void) {
    reset(basic());
    NSDictionary *before=frames();
    TabButton *t5=tab(@"5");
    CGFloat w=NSWidth(t5.frame), grab=NSMidX(t5.frame), target=NSMidX([before[@"4"] rectValue]);
    NSEvent *tickEvent=[NSEvent otherEventWithType:NSEventTypePeriodic location:NSZeroPoint modifierFlags:0 timestamp:0
        windowNumber:0 context:nil subtype:0 data1:0 data2:0];
    pressLeaving(t5,grab,@[moved(target),^{
        // Just started: tab 4 has not reached its place yet.
        assert(NSMinX(tab(@"4").frame)<minX(before,@"4")+w);
        [NSThread sleepForTimeInterval:StripSlideDuration+0.05];
    },tickEvent,^{ assert(near(NSMinX(tab(@"4").frame),minX(before,@"4")+w)); },esc(),up(target)],1);
    // A loading or title render keeps a slide in flight.
    reset(basic());
    t5=tab(@"5");
    pressLeaving(t5,grab,@[moved(target),^{
        CGFloat x0=NSMinX(tab(@"4").frame);
        assert(x0<minX(before,@"4")+w);
        titles[@"2"]=@"Loading"; [host apply:snapshot()];
        assert(NSMinX(tab(@"4").frame)<minX(before,@"4")+w-1);
        [NSThread sleepForTimeInterval:StripSlideDuration+0.05];
    },tickEvent,^{ assert(near(NSMinX(tab(@"4").frame),minX(before,@"4")+w)); },esc(),up(target)],1);
    // The host reorders other tabs mid-drag: they take their places at once,
    // without the render's reorder animation starting from old frames.
    reset(basic());
    t5=tab(@"5");
    pressLeaving(t5,grab,@[moved(target),^{ [NSThread sleepForTimeInterval:StripSlideDuration+0.05]; },tickEvent,^{
        NSDictionary *live=frames();
        [model exchangeObjectAtIndex:0 withObjectAtIndex:1]; [host apply:snapshot()];
        NSDictionary *f=frames();
        assert(near(minX(f,@"2"),minX(live,@"1")) && near(minX(f,@"1"),minX(live,@"2")));
        assert(near(minX(f,@"5"),minX(live,@"5")) && near(minX(f,@"4"),minX(live,@"4")));
    },esc(),up(target)],1);
}

// After a collapsed chip a dragged tab stays ungrouped (Chromium's
// CalculateGroupForDraggedTabs never joins a collapsed neighbour).
static void checkCollapsedNeighbour(void) {
    reset(basic());
    groups[@"10"][@"collapsed"]=@YES; [host apply:snapshot()]; [host layoutSubtreeIfNeeded];
    TabButton *t3=tab(@"3"), *t4=tab(@"4");
    CGFloat to=NSMidX(t3.frame);
    press(t4,NSMidX(t4.frame),@[moved(to),^{
        assert(host.stripDrag.slot==1 && !host.stripDrag.liveGroup.length && !t4.groupColor);
    },up(to)]);
    assert([command isEqual:@"drop\t1\t4\t2\t-"]);
}

// The drag stays attached within 15 points above or below the strip.
static void checkBand(void) {
    reset(basic());
    NSDictionary *before=frames();
    TabButton *t5=tab(@"5");
    CGFloat w=NSWidth(t5.frame), grab=NSMidX(t5.frame), target=NSMidX([before[@"3"] rectValue]);
    NSEvent *(^dragAt)(CGFloat)=^NSEvent *(CGFloat y) { return mouse(NSEventTypeLeftMouseDragged,at(target,y)); };
    void (^attached)(void)=^{ assert(host.stripDrag.attached && near(NSMinX(t5.frame),target-w/2)); };
    void (^detached)(void)=^{ assert(!host.stripDrag.attached); sameFrames(before,frames()); };
    CGFloat top=NSHeight(host.strip.bounds);
    pressLeaving(t5,grab,@[dragAt(-10),attached,dragAt(-20),detached,dragAt(top+10),attached,dragAt(top+20),detached,esc(),up(target)],1);
    assert(!dropped());
}

// A dragged chip stays visible even where a resting chip would hide at the edge.
static void checkChipVisibility(void) {
    NSMutableArray *many=[NSMutableArray array];
    for (int i=1;i<=120;i++) [many addObject:@[[NSString stringWithFormat:@"%d",i],i==61 || i==62 ? @"20" : @""]];
    reset(many);
    GroupButton *g=chip(@"20");
    [host.strip scrollPoint:NSMakePoint(NSMinX(g.frame)-200,0)];
    assert(!g.hidden);
    CGFloat to=NSMinX(host.strip.visibleRect)+20;
    pressLeaving(g,NSMidX(g.frame),@[moved(to),^{
        assert(NSMinX(g.frame)<NSMinX(host.strip.visibleRect));
        assert(!g.hidden);
        // A resting chip in the same place would hide.
        BOOL wouldHide=NSMinX(g.frame)<NSMinX(host.strip.visibleRect);
        assert(wouldHide);
    },esc(),up(to)],1);
}

// The render after a drop keeps the dropped tab in view, even when the
// selected tab moved too.
static void enqueueDrop(const char *raw) {
    NSString *line=@(raw);
    dispatch_async(dispatch_get_main_queue(),^{
        assert(host.stripSettling);
        receive(line.UTF8String);
    });
}
static void checkDropStaysInView(BOOL queued, BOOL fallback) {
    NSMutableArray *many=[NSMutableArray array];
    for (int i=1;i<=120;i++) [many addObject:@[[NSString stringWithFormat:@"%d",i],@""]];
    reset(many);
    selectedTab=@"3"; [host apply:snapshot()];
    [host.strip scrollPoint:NSZeroPoint];
    // Bound a stalled tick and let a left-edge hold reverse direction.
    CGFloat remainder=0;
    assert(advanceDragScroll(host.strip,NSMakePoint(NSMaxX(host.strip.visibleRect),16),1,&remainder));
    assert(near(NSMinX(host.strip.visibleRect),20));
    assert(!advanceDragScroll(host.strip,NSMakePoint(NSMidX(host.strip.visibleRect),16),1,&remainder));
    assert(!advanceDragScroll(host.strip,NSMakePoint(NSMinX(host.strip.visibleRect),50),1,&remainder));
    assert(advanceDragScroll(host.strip,NSMakePoint(NSMinX(host.strip.visibleRect),16),1,&remainder));
    assert(near(NSMinX(host.strip.visibleRect),0));
    TabButton *t2=tab(@"2");
    CGFloat grab=NSWidth(t2.frame)/2;
    CGFloat edge=NSMaxX(host.strip.visibleRect)-4;
    NSMutableArray *steps=[@[moved(NSMidX(t2.frame)+20)] mutableCopy];
    // A burst of input with no elapsed time must not fling the strip.
    for (int i=0;i<40;i++) [steps addObject:moved(edge)];
    [steps addObject:^{ assert(NSMinX(host.strip.visibleRect)==0); }];
    // A stationary pointer continues to scroll without more mouse events.
    for (int i=1;i<=30;i++) {
        if (fallback) [steps addObject:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:at(edge,16)
            modifierFlags:0 timestamp:i/60.0 windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1]];
        // In fallback mode this belongs to the other tracking loop.
        [steps addObject:[NSEvent otherEventWithType:NSEventTypePeriodic location:NSZeroPoint
            modifierFlags:0 timestamp:i/60.0 windowNumber:window.windowNumber context:nil subtype:0 data1:0 data2:0]];
    }
    [steps addObject:^{
        assert(fabs(NSMinX(host.strip.visibleRect)-208)<2);
        assert(near(NSMinX(t2.frame)+grab-NSMinX(host.strip.visibleRect),edge));
    }];
    [steps addObject:up(edge)];
    if (queued) ShellSetQueuedCommandSink(enqueueDrop);
    press(t2,NSMidX(t2.frame),steps);
    if (queued) {
        // The release cannot snap back to tab 2's old slot while the
        // selection and drop are waiting on the host's main queue.
        assert(host.stripSettling && !host.stripDrag);
        assert(NSMinX(host.strip.visibleRect)>0 && NSIntersectsRect(host.strip.visibleRect,t2.frame));
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
        assert(!host.stripSettling);
        ShellSetCommandSink(receive);
    }
    NSLog(@"dropped far: %@ visible %@ tab %@",command,NSStringFromRect(host.strip.visibleRect),NSStringFromRect(tab(@"2").frame));
    assert([command hasPrefix:@"drop\t1\t2\t"]);
    assert([command componentsSeparatedByString:@"\t"][3].integerValue>5);
    assert(NSMinX(host.strip.visibleRect)>0 && NSContainsRect(host.strip.visibleRect,tab(@"2").frame));
}

// 200 tabs: each move only sets frames; no rebuild per move.
static void checkScale(void) {
    NSMutableArray *many=[NSMutableArray array];
    for (int i=1;i<=200;i++) [many addObject:@[[NSString stringWithFormat:@"%d",i],i<=20 ? @"10" : @""]];
    reset(many);
    NSArray *views=[host.strip.subviews copy];
    TabButton *first=tab(@"21");
    [host.strip scrollRectToVisible:first.frame];
    CGFloat grab=NSMidX(first.frame);
    NSMutableArray *steps=[NSMutableArray array];
    for (int i=1;i<=200;i++) [steps addObject:moved(grab+i*3)];
    [steps addObject:^{ assert([[NSSet setWithArray:host.strip.subviews] isEqual:[NSSet setWithArray:views]]); }];
    [steps addObject:esc()];
    NSTimeInterval begin=NSProcessInfo.processInfo.systemUptime;
    press(first,grab,steps);
    NSTimeInterval spent=NSProcessInfo.processInfo.systemUptime-begin;
    NSLog(@"200 tabs: 200 moves in %.1f ms",spent*1000);
    assert(spent<2);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]; [NSApp finishLaunching];
        previewDir=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
        ShellSetCommandSink(receive);
        commands=[NSMutableArray array];
        window=[[DragWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,400)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed=NO;
        host=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,1100,400)];
        host.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        window.contentView=host;
        [window makeKeyAndOrderFront:nil];
        [host layout];
        hostApplies=YES;
        checkUnderline(NO);
        checkUnderline(YES);
        setDark(NO);
        // Whatever this Mac's Reduce Motion setting, check the slides once.
        Method system=class_getInstanceMethod(NSWorkspace.class,@selector(accessibilityDisplayShouldReduceMotion));
        Method full=class_getInstanceMethod(NSWorkspace.class,@selector(testFullMotion));
        method_exchangeImplementations(system,full);
        checkAnimation();
        method_exchangeImplementations(system,full);
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
        Method original=class_getInstanceMethod(NSWorkspace.class,@selector(accessibilityDisplayShouldReduceMotion));
        Method replacement=class_getInstanceMethod(NSWorkspace.class,@selector(testReducedMotion));
        method_exchangeImplementations(original,replacement);
        checkClicks();
        checkTabFollows();
        checkEscape();
        checkGroupMembership();
        checkGroupBlock();
        checkNoNesting();
        checkRenderMidDrag();
        checkMoveToWindow();
        checkCollapsedNeighbour();
        checkBand();
        checkChipVisibility();
        checkDropStaysInView(NO,NO);
        checkDropStaysInView(YES,NO);
        Method start=class_getClassMethod(NSEvent.class,@selector(startPeriodicEventsAfterDelay:withPeriod:));
        Method unavailable=class_getClassMethod(NSEvent.class,@selector(testUnavailablePeriodicAfterDelay:withPeriod:));
        method_exchangeImplementations(start,unavailable);
        checkDropStaysInView(NO,YES);
        method_exchangeImplementations(start,unavailable);
        // Narrower tabs.
        [window setContentSize:NSMakeSize(640,340)]; [host layout];
        checkTabFollows();
        checkGroupBlock();
        [window setContentSize:NSMakeSize(1100,400)]; [host layout];
        checkScale();
        [window close];
        NSLog(@"tab_drag_live: all checks passed");
    }
}
