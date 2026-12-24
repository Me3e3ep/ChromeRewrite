// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/tab_strip.m -o /tmp/tab-strip
// Tab widths, overflow marks, widths kept while closing with the mouse, pinned
// tabs, middle click, the tab menu, the group bubble, and drags at the pinned
// border, in Light and Dark at 440, 640 and 1100 points with 1, 18 and 100
// tabs. Synthetic data and events only: nothing reads or moves the real
// pointer. Set SHELL_PREVIEW_DIR to write tab-strip-*.png previews.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
#import <objc/runtime.h>

static BOOL reducedNow=YES;
@interface NSWorkspace (StripMotion)
-(BOOL)stripReducedMotion;
@end
@implementation NSWorkspace (StripMotion)
-(BOOL)stripReducedMotion { return reducedNow; }
@end

// Feeds the drag loop queued events; a queued block runs as a probe.
@interface StripWindow : NSWindow
@property(nonatomic,strong) NSMutableArray *events;
@end
@implementation StripWindow
-(BOOL)isKeyWindow { return YES; }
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

#pragma mark A stand-in for the coordinator

@interface Tab : NSObject
@property(nonatomic,copy) NSString *tid, *title, *url, *gid, *state;
@property(nonatomic) BOOL pinned;
@end
@implementation Tab
@end
static NSMutableArray<Tab *> *model;
static NSMutableDictionary<NSString *, NSMutableDictionary *> *groups;
static NSString *chosen;
static NSMutableArray<NSString *> *commands;
static BOOL applies=YES;
static int nextTab;
static ShellView *shell;
static StripWindow *window;

static NSArray *snapshot(void) {
    NSMutableArray *s=[@[@"S",@"1",chosen ?: @""] mutableCopy];
    for (Tab *t in model) {
        NSDictionary *g=groups[t.gid];
        [s addObject:[NSString stringWithFormat:@"%@|%@|%@|%@|%@|%@|%@|%@%@%@",t.tid,encode(t.title),encode(t.url),
            g ? encode(g[@"name"]) : @"",g ? encode(g[@"color"]) : @"",g ? t.gid : @"",[g[@"collapsed"] boolValue] ? @"1" : @"0",
            [t.state substringToIndex:1],[t.state substringFromIndex:1],t.pinned ? @"p" : @""]];
    }
    return s;
}
static void show(void) { [shell apply:snapshot()]; [shell layoutSubtreeIfNeeded]; }
static Tab *made(NSString *gid, BOOL pinned) {
    Tab *t=[Tab new];
    t.tid=@(++nextTab).stringValue; t.gid=gid ?: @""; t.pinned=pinned; t.state=@"r";
    t.title=[NSString stringWithFormat:@"Page %@ of the notes",t.tid]; t.url=[NSString stringWithFormat:@"https://site%@.example.test/",t.tid];
    return t;
}
// `count` tabs: the first `pinned` pinned, the next `grouped` in group 10.
static void reset(int count, int pinned, int grouped, int select) {
    model=[NSMutableArray array]; nextTab=0;
    groups=[@{@"10":[@{@"name":@"Study",@"color":@"blue",@"collapsed":@NO} mutableCopy]} mutableCopy];
    for (int i=0;i<count;i++) [model addObject:made(i>=pinned && i<pinned+grouped ? @"10" : @"",i<pinned)];
    chosen=@(select).stringValue;
    [shell endHold];
    show();
    [shell.viewport scrollTo:0 animated:NO]; [shell.pinnedViewport scrollTo:0 animated:NO];
    [commands removeAllObjects];
}
static NSUInteger indexOf(NSString *tid) {
    return [model indexOfObjectPassingTest:^BOOL(Tab *t, NSUInteger i, BOOL *stop) { return [t.tid isEqual:tid]; }];
}
static void pinnedFirst(void) {
    NSMutableArray *first=[NSMutableArray array], *rest=[NSMutableArray array];
    for (Tab *t in model) [t.pinned ? first : rest addObject:t];
    [first addObjectsFromArray:rest]; model=first;
}
static void receive(const char *line) {
    NSString *command=@(line);
    [commands addObject:command];
    if (!applies) return;
    NSArray<NSString *> *p=[command componentsSeparatedByString:@"\t"];
    NSString *verb=p[0];
    if ([verb isEqual:@"close"]) {
        NSUInteger i=indexOf(p[2]);
        if (i==NSNotFound) return;
        [model removeObjectAtIndex:i];
        if ([chosen isEqual:p[2]]) chosen=model.count ? model[MIN(i,model.count-1)].tid : nil;
    } else if ([verb isEqual:@"select"]) chosen=p[2];
    else if ([verb isEqual:@"pin"] || [verb isEqual:@"unpin"]) {
        Tab *t=model[indexOf(p[2])]; t.pinned=[verb isEqual:@"pin"]; if (t.pinned) t.gid=@"";
    } else if ([verb isEqual:@"drop"]) {
        Tab *t=model[indexOf(p[2])]; [model removeObject:t];
        if (!t.pinned) t.gid=[p[4] isEqual:@"-"] ? @"" : p[4];
        [model insertObject:t atIndex:MIN((NSUInteger)p[3].integerValue,model.count)];
    } else if ([verb isEqual:@"groupmove"]) {
        NSMutableArray *members=[NSMutableArray array], *rest=[NSMutableArray array];
        for (Tab *t in model) [[t.gid isEqual:p[2]] ? members : rest addObject:t];
        [rest replaceObjectsInRange:NSMakeRange(MIN((NSUInteger)p[3].integerValue,rest.count),0) withObjectsFromArray:members]; model=rest;
    } else if ([verb isEqual:@"open"]) {
        NSUInteger i=indexOf(p[1]); Tab *t=made(model[i].gid,NO); t.title=t.url=decode(p[2]);
        [model insertObject:t atIndex:i+1]; if ([p[3] isEqual:@"fg"]) chosen=t.tid;
    } else if ([verb isEqual:@"groupedit"]) { groups[p[2]][@"name"]=decode(p[3]); groups[p[2]][@"color"]=decode(p[4]); }
    else if ([verb isEqual:@"ungroup"]) { for (Tab *t in model) if ([t.gid isEqual:p[2]]) t.gid=@""; }
    else if ([verb isEqual:@"collapse"]) groups[p[2]][@"collapsed"]=@([p[3] isEqual:@"true"]);
    else return;
    pinnedFirst();
    show();
}

#pragma mark Helpers

static NSString *previewDir;
static TabButton *tab(NSString *tid) {
    for (NSView *v in shell.stripViews) if (isLiveTab(v) && [((TabButton *)v).tid isEqual:tid]) return (TabButton *)v;
    return nil;
}
static GroupButton *chip(NSString *gid) {
    for (NSView *v in shell.stripViews) if ([v isKindOfClass:GroupButton.class] && [((GroupButton *)v).gid isEqual:gid]) return (GroupButton *)v;
    return nil;
}
static NSRect inShell(NSView *v) { return [shell convertRect:v.bounds fromView:v]; }
static NSPoint closeOf(NSString *tid) { TabButton *b=tab(tid); return [b convertPoint:b.closeCenter toView:nil]; }
static NSEvent *mouse(NSEventType kind, NSPoint p) {
    return [NSEvent mouseEventWithType:kind location:p modifierFlags:0 timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
}
static NSEvent *middle(CGEventType kind, NSPoint p) {
    CGEventRef e=CGEventCreateMouseEvent(NULL,kind,CGPointZero,kCGMouseButtonCenter);
    CGEventSetIntegerValueField(e,kCGMouseEventButtonNumber,2);
    NSEvent *made=[NSEvent eventWithCGEvent:e]; CFRelease(e);
    // The location of a CGEvent is on the screen; answer in the window.
    Method m=class_getInstanceMethod(made.class,@selector(locationInWindow)); (void)m;
    objc_setAssociatedObject(made,"at",[NSValue valueWithPoint:p],OBJC_ASSOCIATION_RETAIN);
    return made;
}
@interface NSEvent (StripPlace)
-(NSPoint)stripLocation;
@end
@implementation NSEvent (StripPlace)
-(NSPoint)stripLocation {
    NSValue *at=objc_getAssociatedObject(self,"at");
    return at ? at.pointValue : [self stripLocation];
}
@end
static void click(NSPoint p) {
    NSView *v=[shell hitTest:[shell.superview convertPoint:p fromView:nil]];
    window.events=[@[mouse(NSEventTypeLeftMouseUp,p)] mutableCopy];
    [v mouseDown:mouse(NSEventTypeLeftMouseDown,p)];
}
static void press(NSView *v, NSArray *steps) {
    // The close button is in the middle of a narrow selected tab.
    NSPoint in=NSMakePoint(NSMidX(v.bounds),17);
    if ([v isKindOfClass:TabButton.class] && [(TabButton *)v closeContains:in]) in.x=6;
    NSPoint p=[v convertPoint:in toView:nil];
    [commands removeAllObjects];
    window.events=[steps mutableCopy];
    [v mouseDown:mouse(NSEventTypeLeftMouseDown,p)];
}
// A pointer position in the shell, over the strip.
static NSPoint over(CGFloat x) { return [shell convertPoint:NSMakePoint(x,NSHeight(shell.bounds)-20) toView:nil]; }
static NSEvent *moved(CGFloat x) { return mouse(NSEventTypeLeftMouseDragged,over(x)); }
static NSEvent *up(CGFloat x) { return mouse(NSEventTypeLeftMouseUp,over(x)); }
static void leaveStrip(void) {
    if (!shell.closingArea) return;
    NSEvent *e=[NSEvent enterExitEventWithType:NSEventTypeMouseExited location:NSZeroPoint modifierFlags:0 timestamp:0
        windowNumber:window.windowNumber context:nil eventNumber:0 trackingNumber:(NSInteger)(__bridge void *)shell.closingArea userData:NULL];
    [shell mouseExited:e];
}
static void spin(double s) { [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }
static NSBitmapImageRep *draw(NSView *v, NSRect r) {
    NSBitmapImageRep *rep=[v bitmapImageRepForCachingDisplayInRect:r];
    [v cacheDisplayInRect:r toBitmapImageRep:rep]; return rep;
}
static void save(NSView *v, NSRect r, NSString *name) {
    if (previewDir) assert([[draw(v,r) representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[previewDir stringByAppendingPathComponent:name] atomically:YES]);
}
static NSString *look;
static void setDark(BOOL dark) {
    look=dark ? @"dark" : @"light";
    window.appearance=NSApp.appearance=[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    [shell viewDidChangeEffectiveAppearance];
}
static void resize(CGFloat w) {
    [window setContentSize:NSMakeSize(w,400)]; [shell setFrame:NSMakeRect(0,0,w,400)];
    [shell layout]; [shell layoutSubtreeIfNeeded];
}
static NSRect top(void) { return NSMakeRect(0,NSHeight(shell.bounds)-76,NSWidth(shell.bounds),76); }

#pragma mark Checks

static void checkFit(void) {
    // Everything Chrome's layout promises, for every width and count.
    for (NSUInteger n=1;n<=120;n++) for (CGFloat space=48;space<=1200;space+=7) for (int active=0;active<2;active++) {
        StripWidths w=StripFit(space,n,active);
        CGFloat used=(active ? w.active : w.inactive)+w.inactive*(n-1)+w.extra;
        assert(w.inactive>=StripInactiveMinimum && w.inactive<=StripTabWidth);
        assert(!active || w.active>=MIN(StripActiveMinimum,space));
        // Tabs narrow together until the active one is at its minimum.
        assert(w.narrow || w.active==w.inactive);
        assert(!w.narrow || (w.active==StripActiveMinimum && w.inactive<=StripActiveMinimum));
        assert(w.extra<n);
        // The strip is full unless tabs are at their widest or narrowest.
        if (used>space) assert(w.inactive==StripInactiveMinimum && !w.extra);
        else if (w.inactive<StripTabWidth && n>1) assert(used==space);
    }
}

static void checkLayout(int count, int pinned, int grouped, BOOL dark, CGFloat width) {
    reset(count,pinned,grouped,count);
    NSRect view=shell.viewport.frame, pins=shell.pinnedViewport.frame;
    CGFloat x=0, px=0;
    int seen=0;
    for (Tab *t in model) {
        TabButton *b=tab(t.tid);
        assert(b); seen++;
        if (!t.pinned && seen==pinned+1 && grouped) x+=NSWidth(chip(@"10").frame);
        CGFloat *at=t.pinned ? &px : &x;
        assert(NSMinX(b.frame)==*at); *at=NSMaxX(b.frame);
        assert(b.superview==(t.pinned ? shell.pinnedStrip : shell.strip) && b.pinned==t.pinned);
        if (t.pinned) {
            assert(NSWidth(b.frame)==StripPinnedWidth && NSIsEmptyRect(b.closeCircle) && NSMidX(b.iconRect)==StripPinnedWidth/2);
            assert(![b closeContains:NSMakePoint(StripPinnedWidth/2,17)] && !b.parts.titleRight);
            assert([b.accessibilityLabel hasSuffix:@", pinned"]);
        } else {
            assert(NSWidth(b.frame)>=(b.active ? StripActiveMinimum : StripInactiveMinimum) && NSWidth(b.frame)<=StripTabWidth+1);
            // The selected tab can always be closed from its button.
            if (b.active) assert(!NSIsEmptyRect(b.closeCircle) && NSContainsRect(b.bounds,b.closeCircle));
        }
    }
    assert(shell.viewport.length==x);
    // Pinned tabs, then the scrolling strip, then the + button, all in the window.
    assert(NSMinX(pins)==StripLeft && NSMinX(view)==NSMaxX(pins) && shell.pinnedViewport.hidden==!pinned);
    assert(NSMinX(shell.plus.frame)==NSMinX(view)+MIN(x,NSWidth(view)) && NSMaxX(shell.plus.frame)<=width);
    // The strip marks a side exactly while it hides tabs there.
    CGFloat hidden=MAX(0,x-NSWidth(view));
    assert(shell.viewport.overflows==(hidden>0.5));
    for (NSNumber *at in @[@0,@(hidden/2),@(hidden)]) {
        [shell.viewport scrollTo:at.doubleValue animated:NO];
        CGFloat left=NSMinX(shell.viewport.bounds);
        BOOL before=shell.viewport.leading && !shell.viewport.leading.hidden, after=shell.viewport.trailing && !shell.viewport.trailing.hidden;
        assert(before==(left>0.5) && after==(left<hidden-0.5));
        if (before) assert(NSMinX(shell.viewport.leading.frame)==NSMinX(view));
        if (after) assert(NSMaxX(shell.viewport.trailing.frame)==NSMaxX(view));
        // Pinned tabs do not move with the rest.
        assert(NSEqualRects(pins,shell.pinnedViewport.frame) && NSMinX(shell.pinnedViewport.bounds)==0);
        if (pinned && px<=NSWidth(pins)) assert(NSMinX(inShell(tab(@"1")))==StripLeft);
    }
    // Selecting any tab brings all of it into view, clear of the marks.
    for (NSUInteger i=0;i<model.count;i+=MAX(1,model.count/7)) {
        chosen=model[i].tid; show();
        TabButton *b=tab(chosen);
        NSRect r=inShell(b), room=b.pinned ? pins : shell.viewport.frame;
        assert(NSContainsRect(NSInsetRect(room,-0.5,-0.5),r));
        for (StripEdge *edge in @[shell.viewport.leading ?: [StripEdge new],shell.viewport.trailing ?: [StripEdge new]])
            if (!edge.hidden && edge.superview && !b.pinned) assert(NSIsEmptyRect(NSIntersectionRect(edge.frame,r)));
    }
    if (count==18 || (count==100 && !pinned) || (count==100 && grouped)) {
        model[MIN(model.count-1,(NSUInteger)pinned+3)].state=@"ra";
        if (pinned) model[0].state=@"ra";
        chosen=model[model.count/2].tid; show();
        save(shell,top(),[NSString stringWithFormat:@"tab-strip-%d%@%@-%d-%@.png",count,pinned ? @"-pinned" : @"",grouped ? @"-group" : @"",(int)width,look]);
    }
}

static void checkScrolling(void) {
    reset(100,2,0,3);
    CGFloat full=shell.viewport.length-NSWidth(shell.viewport.bounds);
    assert(full>0);
    CGEventRef wheel=CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitPixel,2,-120,0);
    [shell.viewport scrollWheel:[NSEvent eventWithCGEvent:wheel]];
    CGFloat after=NSMinX(shell.viewport.bounds);
    assert(after>0 && after<=full);
    // A scroll over pinned tabs that all fit moves the tabs that do not.
    [shell.pinnedViewport scrollWheel:[NSEvent eventWithCGEvent:wheel]];
    CFRelease(wheel);
    assert(NSMinX(shell.viewport.bounds)>after && NSMinX(shell.pinnedViewport.bounds)==0);
    // The marks are buttons that show the next stretch and stop at the ends.
    StripEdge *later=shell.viewport.trailing;
    assert((later.isAccessibilityElement || later.cell.isAccessibilityElement) && [later.accessibilityLabel isEqual:@"Show later tabs"]);
    for (int i=0;i<20 && !later.hidden;i++) {
        CGFloat was=NSMinX(shell.viewport.bounds);
        [later performClick:nil];
        assert(NSMinX(shell.viewport.bounds)>was);
    }
    assert(later.hidden && NSMinX(shell.viewport.bounds)==full);
    StripEdge *earlier=shell.viewport.leading;
    assert(!earlier.hidden && [earlier.accessibilityLabel isEqual:@"Show earlier tabs"]);
    for (int i=0;i<20 && !earlier.hidden;i++) [earlier performClick:nil];
    assert(NSMinX(shell.viewport.bounds)==0);
    // A press on a mark reaches the mark, not the tab under it.
    NSPoint p=[shell convertPoint:NSMakePoint(NSMidX(later.frame),NSMidY(later.frame)) toView:nil];
    assert([shell hitTest:[shell.superview convertPoint:p fromView:nil]]==later);
    // A title change elsewhere does not move a strip the user scrolled.
    [shell.viewport scrollTo:300 animated:NO];
    CGFloat put=NSMinX(shell.viewport.bounds);
    model[5].title=@"New title"; show();
    assert(NSMinX(shell.viewport.bounds)==put);
    // Too many pinned tabs scroll on their own and leave room for the rest.
    resize(440); reset(40,30,0,35);
    assert(shell.pinnedViewport.overflows && NSWidth(shell.viewport.bounds)>=StripActiveMinimum);
    chosen=@"25"; show();
    assert(NSMinX(shell.pinnedViewport.bounds)>0 && NSContainsRect(shell.pinnedViewport.frame,inShell(tab(@"25"))));
}

static void checkClosingHold(int count, int pinned, int grouped) {
    // An inner tab: the next close button arrives under the pointer, for as
    // long as there is one.
    reset(count,pinned,grouped,pinned+2);
    CGFloat width=NSWidth(tab(@(pinned+2).stringValue).frame);
    BOOL allClose=NSWidth(tab(@(count).stringValue).frame)>=TabCloseMinimumWidth;
    NSPoint p=closeOf(chosen);
    CGFloat origin=NSMinX(shell.viewport.bounds);
    for (int i=0;i<3 && model.count>(NSUInteger)pinned+3;i++) {
        NSString *closing=chosen, *next=model[indexOf(chosen)+1].tid;
        click(p);
        assert([commands.lastObject isEqual:[@"close\t1\t" stringByAppendingString:closing]] && !tab(closing));
        assert(shell.closingSpace>0 && [chosen isEqual:next]);
        assert(NSMinX(shell.viewport.bounds)==origin);
        assert(fabs(closeOf(next).x-p.x)<=1 && fabs(NSWidth(tab(next).frame)-width)<=1);
        assert([tab(next) closeContains:[tab(next) convertPoint:p fromView:nil]]);
    }
    leaveStrip();
    assert(!(shell.closingSpace>0) && !shell.closingArea);
    StripWidths rest=StripFit(NSWidth(shell.viewport.bounds)-(grouped ? NSWidth(chip(@"10").frame) : 0),model.count-pinned,YES);
    assert(fabs(NSWidth(tab(chosen).frame)-rest.active)<=1);
    // The last tab: the others widen to put the new last button there.
    if (allClose) {
        reset(count,pinned,grouped,pinned+1);
        CGFloat end=NSMaxX(tab(model.lastObject.tid).frame);
        p=closeOf(model.lastObject.tid);
        // At their widest the others cannot follow.
        BOOL grows=NSWidth(tab(model.lastObject.tid).frame)<StripTabWidth*(count-pinned-1.0)/(count-pinned);
        click(p);
        if (grows) assert(NSMaxX(tab(model.lastObject.tid).frame)==end && fabs(closeOf(model.lastObject.tid).x-p.x)<=1);
        leaveStrip();
    }
}

static void checkHoldEnds(void) {
    // Closing with the keyboard, a menu or VoiceOver keeps nothing.
    reset(18,0,0,4);
    assert(tab(@"6").accessibilityCustomActions.firstObject.handler());
    assert(!(shell.closingSpace>0) && !shell.closingArea);
    // A new tab ends the hold.
    click(closeOf(chosen)); assert(shell.closingSpace>0);
    receive([NSString stringWithFormat:@"open\t%@\t%@\tfg",chosen,encode(@"about:blank")].UTF8String);
    assert(!(shell.closingSpace>0));
    // So does a new window width.
    click(closeOf(chosen)); assert(shell.closingSpace>0);
    CGFloat w=NSWidth(shell.bounds);
    resize(w-20); assert(!(shell.closingSpace>0)); resize(w);
    // Middle click holds too. The area reaches Chrome's 40 points below the
    // strip and 60 past its end.
    NSPoint p=[tab(@"9") convertPoint:NSMakePoint(8,17) toView:nil];
    [tab(@"9") otherMouseUp:middle(kCGEventOtherMouseUp,p)];
    assert(shell.closingSpace>0 && !tab(@"9"));
    NSRect area=shell.closingArea.rect;
    assert(NSMinY(area)==NSHeight(shell.bounds)-80 && NSMaxX(area)>=NSMaxX(shell.viewport.frame)+60);
    // Another area's exit is not this one's.
    leaveStrip();
    // Scrolled to the end of a crowded strip, a closed last tab gives its
    // place to the one before it.
    reset(100,0,0,100);
    [shell.viewport scrollTo:1e6 animated:NO];
    CGFloat right=NSMaxX(inShell(tab(@"100")));
    click(closeOf(@"100"));
    assert([chosen isEqual:@"99"] && fabs(NSMaxX(inShell(tab(@"99")))-right)<=1);
    leaveStrip();
    // The slide after the pointer leaves ends at the same place.
    reducedNow=NO;
    reset(18,0,0,4); click(closeOf(chosen)); spin(0.3); leaveStrip(); spin(0.4);
    CGFloat x=0;
    for (Tab *t in model) { assert(fabs(NSMinX(tab(t.tid).frame)-x)<0.01); x=NSMaxX(tab(t.tid).frame); }
    reducedNow=YES;
}

static void checkMiddleClick(void) {
    reset(6,1,0,2);
    NSPoint in=[tab(@"4") convertPoint:NSMakePoint(40,17) toView:nil], out=[tab(@"5") convertPoint:NSMakePoint(40,17) toView:nil];
    [tab(@"4") otherMouseDown:middle(kCGEventOtherMouseDown,in)];
    assert(!commands.count);
    [tab(@"4") otherMouseUp:middle(kCGEventOtherMouseUp,out)];
    assert(!commands.count);
    [tab(@"4") otherMouseUp:middle(kCGEventOtherMouseUp,in)];
    assert([commands isEqual:@[@"close\t1\t4"]]);
    // A pinned tab has no close button but closes this way, as in Chrome.
    [tab(@"1") otherMouseUp:middle(kCGEventOtherMouseUp,[tab(@"1") convertPoint:NSMakePoint(20,17) toView:nil])];
    assert([commands.lastObject isEqual:@"close\t1\t1"]);
    leaveStrip();
}

static NSMenuItem *item(NSMenu *menu, NSString *title) {
    NSInteger i=[menu indexOfItemWithTitle:title];
    assert(i>=0); return [menu itemAtIndex:i];
}
static void choose(NSMenuItem *i) { assert(i.enabled); [NSApp sendAction:i.action to:i.target from:i]; }
static NSString *titles(NSMenu *menu) {
    NSMutableArray *a=[NSMutableArray array];
    for (NSMenuItem *i in menu.itemArray) [a addObject:i.separatorItem ? @"-" : i.title];
    return [a componentsJoinedByString:@"|"];
}
static void checkMenu(void) {
    reset(8,2,2,5); // 1 and 2 pinned, 3 and 4 in the group
    assert([titles([shell menuForTab:@"6"]) isEqual:@"New Tab to the Right|Add Tab to Group|-|Reload|Duplicate|Pin|-|Close|Close Other Tabs|Close Tabs to the Right"]);
    assert([titles([shell menuForTab:@"3"]) isEqual:@"New Tab to the Right|Add Tab to New Group|Remove From Group|-|Reload|Duplicate|Pin|-|Close|Close Other Tabs|Close Tabs to the Right"]);
    assert([titles([shell menuForTab:@"1"]) hasPrefix:@"New Tab to the Right|Add Tab to Group|-|Reload|Duplicate|Unpin|-"]);
    assert([titles(item([shell menuForTab:@"6"],@"Add Tab to Group").submenu) isEqual:@"New Group|-|Study"]);
    assert(![shell menuForTab:@"99"]);
    // Only the selected tab can reload for now.
    assert(!item([shell menuForTab:@"6"],@"Reload").enabled);
    choose(item([shell menuForTab:@"6"],@"New Tab to the Right"));
    assert([commands.lastObject isEqual:([NSString stringWithFormat:@"open\t6\t%@\tfg",encode(@"about:blank")])]);
    assert([model[6].tid isEqual:chosen] && [tab(chosen).title isEqual:@"New Tab"]);
    reset(8,2,2,5);
    choose(item([shell menuForTab:@"3"],@"New Tab to the Right"));
    assert([model[3].gid isEqual:@"10"]);
    reset(8,2,2,5);
    choose(item([shell menuForTab:@"6"],@"Duplicate"));
    assert([commands.lastObject isEqual:([NSString stringWithFormat:@"open\t6\t%@\tfg",encode(@"https://site6.example.test/")])]);
    model[7].url=@"data:text/html,x"; show();
    assert(!item([shell menuForTab:model[7].tid],@"Duplicate").enabled);
    reset(8,2,2,5);
    choose(item([shell menuForTab:@"6"],@"Pin"));
    assert([commands.lastObject isEqual:@"pin\t1\t6"] && tab(@"6").pinned && tab(@"6").superview==shell.pinnedStrip);
    choose(item([shell menuForTab:@"6"],@"Unpin"));
    assert([commands.lastObject isEqual:@"unpin\t1\t6"] && tab(@"6").superview==shell.strip);
    applies=NO;
    choose(item(item([shell menuForTab:@"6"],@"Add Tab to Group").submenu,@"Study")); assert([commands.lastObject isEqual:@"groupjoin\t1\t6\t10"]);
    choose(item(item([shell menuForTab:@"6"],@"Add Tab to Group").submenu,@"New Group")); assert([commands.lastObject hasPrefix:@"groupnew\t1\t6\t"]);
    choose(item([shell menuForTab:@"3"],@"Remove From Group")); assert([commands.lastObject isEqual:@"ungrouptab\t1\t3"]);
    applies=YES;

    // Closing several: pinned tabs and the menu's own tab stay, the selected
    // tab closes last, and each goes through its own close command.
    reset(8,2,2,5);
    choose(item([shell menuForTab:@"4"],@"Close Other Tabs"));
    assert([commands isEqual:(@[@"close\t1\t3",@"close\t1\t6",@"close\t1\t7",@"close\t1\t8",@"close\t1\t5"])]);
    assert(model.count==3 && !(shell.closingSpace>0));
    assert(!item([shell menuForTab:@"4"],@"Close Other Tabs").enabled && !item([shell menuForTab:@"4"],@"Close Tabs to the Right").enabled);
    reset(8,2,2,5);
    choose(item([shell menuForTab:@"6"],@"Close Tabs to the Right"));
    assert([commands isEqual:(@[@"close\t1\t7",@"close\t1\t8"])]);
    // From a pinned tab, everything unpinned is to the right.
    reset(5,2,0,3);
    choose(item([shell menuForTab:@"1"],@"Close Tabs to the Right"));
    assert(model.count==2 && [model[1].tid isEqual:@"2"]);

    // The strip changes while the menu is open. Only tabs that were there
    // close; one pinned meanwhile stays; new ones stay.
    reset(8,0,0,1);
    NSMenuItem *right=item([shell menuForTab:@"4"],@"Close Tabs to the Right");
    [model removeObjectAtIndex:indexOf(@"6")];
    model[indexOf(@"7")].pinned=YES; pinnedFirst();
    [model insertObject:made(@"",NO) atIndex:model.count-1];
    show(); [commands removeAllObjects];
    choose(right);
    assert([commands isEqual:(@[@"close\t1\t5",@"close\t1\t8"])] && indexOf(@"9")!=NSNotFound);
    // The menu's tab is gone: nothing happens.
    reset(8,0,0,1);
    NSMenu *stale=[shell menuForTab:@"4"];
    [model removeObjectAtIndex:3]; show(); [commands removeAllObjects];
    for (NSMenuItem *i in stale.itemArray) if (i.action && i.enabled) [NSApp sendAction:i.action to:i.target from:i];
    assert(!commands.count && model.count==7);
}

static void checkGroupEditor(CGFloat width) {
    reset(6,1,2,4);
    [chip(@"10") rightMouseDown:mouse(NSEventTypeRightMouseDown,over(0))];
    GroupEditor *e=shell.groupEditor;
    assert(e.popover.shown && e.popover.behavior==NSPopoverBehaviorTransient);
    NSView *body=e.popover.contentViewController.view;
    assert(NSWidth(body.frame)==240 && [e.field.stringValue isEqual:@"Study"] && e.field.currentEditor);
    assert([e.field.placeholderAttributedString.string isEqual:@"Name this group"] && [e.field.accessibilityLabel isEqual:@"Tab-group title"]);
    // Nine named radio buttons in Chrome's order, one of them chosen.
    assert([[e.swatches valueForKey:@"accessibilityLabel"] isEqual:(@[@"Grey",@"Blue",@"Red",@"Yellow",@"Green",@"Pink",@"Purple",@"Cyan",@"Orange"])]);
    for (GroupSwatch *s in e.swatches) {
        assert([s.accessibilityRole isEqual:NSAccessibilityRadioButtonRole] && [s.toolTip isEqual:s.accessibilityLabel]);
        assert([s.accessibilityValue boolValue]==[s.colorName isEqual:@"blue"]);
        assert(NSContainsRect(body.bounds,s.frame));
    }
    assert([[e.actions valueForKey:@"title"] isEqual:(@[@"New tab in group",@"Ungroup",@"Close group"])]);
    save(body,body.bounds,[NSString stringWithFormat:@"tab-strip-group-bubble-%d-%@.png",(int)width,look]);
    // The name applies as it is typed. A snapshot leaves the text alone.
    NSTextView *editor=(NSTextView *)e.field.currentEditor;
    [editor setSelectedRange:NSMakeRange(5,0)];
    [editor insertText:@" plan" replacementRange:NSMakeRange(5,0)];
    assert([commands.lastObject isEqual:([NSString stringWithFormat:@"groupedit\t1\t10\t%@\t%@",encode(@"Study plan"),encode(@"blue")])]);
    assert([chip(@"10").label isEqual:@"Study plan"] && [e.field.stringValue isEqual:@"Study plan"] && e.field.currentEditor==editor);
    // A color applies at once. The arrow keys move the choice, around the ends.
    [e.swatches[8] performClick:nil];
    assert([chip(@"10").color isEqual:@"orange"] && e.swatches[8].state==NSControlStateValueOn && e.swatches[1].state==NSControlStateValueOff);
    NSEvent *arrow=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:124];
    [e.swatches[8] keyDown:arrow];
    assert([chip(@"10").color isEqual:@"gray"] && e.swatches[0].canBecomeKeyView && !e.swatches[8].canBecomeKeyView);
    // Return and Esc keep the changes and close the bubble.
    assert([e control:e.field textView:editor doCommandBySelector:@selector(insertNewline:)]);
    assert(!shell.groupEditor && !e.popover && [chip(@"10").label isEqual:@"Study plan"]);
    NSArray *verbs=@[@"grouptab",@"ungroup",@"groupclose"];
    applies=NO;
    for (NSUInteger i=0;i<3;i++) {
        [chip(@"10") edit:nil]; [shell.groupEditor.actions[i] performClick:nil];
        assert([commands.lastObject isEqual:[verbs[i] stringByAppendingString:@"\t1\t10"]] && !shell.groupEditor);
    }
    applies=YES;
    // The bubble goes when its group does.
    [chip(@"10") edit:nil]; assert(shell.groupEditor);
    for (Tab *t in model) t.gid=@"";
    show();
    assert(!shell.groupEditor);
}

static void checkPinnedDrags(void) {
    // 1 to 3 pinned, 4 and 5 in the group, 6 to 9 loose.
    reset(9,3,2,6);
    CGFloat border=NSMinX(shell.viewport.frame), far=MIN(border+200,NSWidth(shell.bounds)-10);
    // A pinned tab stops at the border, however far the pointer goes.
    TabButton *t1=tab(@"1");
    press(t1,@[moved(far),^{
        assert(t1.lifted && t1.superview==shell.pinnedStrip && NSMaxX(inShell(t1))<=border+0.5);
        assert(NSMinX(tab(@"2").frame)==0 && !t1.groupColor);
        if (NSWidth(shell.bounds)==640) save(shell,top(),[NSString stringWithFormat:@"tab-strip-drag-pinned-%@.png",look]);
    },up(far)]);
    assert([commands.lastObject isEqual:@"drop\t1\t1\t2\t-"] && [model[2].tid isEqual:@"1"] && model[2].pinned);
    // Other tabs stop on their side of it.
    TabButton *t8=tab(@"8");
    press(t8,@[moved(StripLeft+5),^{
        assert(t8.superview==shell.strip && NSMinX(inShell(t8))>=border-0.5);
    },up(StripLeft+5)]);
    assert([commands.lastObject isEqual:@"drop\t1\t8\t3\t-"] && [model[3].tid isEqual:@"8"] && !model[3].pinned);
    // So does a group, moved as one.
    reset(9,3,0,6);
    model[6].gid=model[7].gid=@"10"; show();
    press(chip(@"10"),@[moved(StripLeft+5),up(StripLeft+5)]);
    assert([commands.lastObject isEqual:@"groupmove\t1\t10\t3"] && [model[3].gid isEqual:@"10"]);
    // The index counts pinned tabs for every drop in the strip.
    reset(9,3,0,4);
    CGFloat last=NSMidX(inShell(tab(@"9")))+4;
    press(tab(@"4"),@[moved(last),up(last)]);
    assert([commands.lastObject isEqual:@"drop\t1\t4\t8\t-"]);

    // The dragged tab closes: the drag ends without a drop.
    reset(9,3,0,6);
    press(tab(@"7"),@[moved(border+20),^{ assert(shell.stripDrag); [model removeObjectAtIndex:indexOf(@"7")]; chosen=@"6"; show(); },moved(border+30),up(border+30)]);
    for (NSString *c in commands) assert([c hasPrefix:@"select"]);
    assert(!shell.stripDrag && !tab(@"7"));
    // Another tab closes: the drag goes on and drops where it shows.
    reset(9,3,0,6);
    press(tab(@"8"),@[moved(border+4),^{ [model removeObjectAtIndex:indexOf(@"5")]; show(); assert(shell.stripDrag && tab(@"8").lifted); },moved(border+4),up(border+4)]);
    assert([commands.lastObject isEqual:@"drop\t1\t8\t3\t-"] && model.count==8);
    // The dragged tab is pinned by something else: it changes strips and the
    // drag stays inside the new one.
    reset(9,3,0,6);
    press(tab(@"8"),@[moved(border+4),^{ model[indexOf(@"8")].pinned=YES; pinnedFirst(); show(); assert(tab(@"8").superview==shell.pinnedStrip); },moved(StripLeft+2),up(StripLeft+2)]);
    assert([commands.lastObject isEqual:@"drop\t1\t8\t0\t-"] && [model[0].tid isEqual:@"8"]);
    // Closing with a held width and then dragging still lines up.
    reset(18,2,0,5);
    click(closeOf(chosen)); assert(shell.closingSpace>0);
    TabButton *t9=tab(@"9");
    CGFloat to=NSMaxX(shell.pinnedViewport.frame)+2;
    press(t9,@[moved(to),up(to)]);
    assert([commands.lastObject isEqual:@"drop\t1\t9\t2\t-"]);
    leaveStrip();
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]; [NSApp finishLaunching];
        previewDir=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
        commands=[NSMutableArray array];
        ShellSetCommandSink(receive);
        method_exchangeImplementations(class_getInstanceMethod(NSWorkspace.class,@selector(accessibilityDisplayShouldReduceMotion)),
            class_getInstanceMethod(NSWorkspace.class,@selector(stripReducedMotion)));
        method_exchangeImplementations(class_getInstanceMethod(NSEvent.class,@selector(locationInWindow)),
            class_getInstanceMethod(NSEvent.class,@selector(stripLocation)));
        window=[[StripWindow alloc] initWithContentRect:NSMakeRect(80,80,1100,400)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed=NO;
        shell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,1100,400)]; window.contentView=shell;
        [window orderFront:nil];
        checkFit();
        for (int dark=0;dark<2;dark++) {
            setDark(dark);
            for (NSNumber *w in @[@440,@640,@1100]) {
                CGFloat width=w.doubleValue;
                resize(width);
                for (NSNumber *n in @[@1,@18,@100]) {
                    int count=n.intValue;
                    checkLayout(count,0,0,dark,width);
                    checkLayout(count,1,0,dark,width);
                    if (count>1) { checkLayout(count,0,4,dark,width); checkLayout(count,3,4,dark,width); }
                    if (count>1) { checkClosingHold(count,0,0); checkClosingHold(count,3,0); checkClosingHold(count,0,6); }
                }
                checkClosingHold(5,0,0);
                checkHoldEnds();
                checkMiddleClick();
                checkMenu();
                checkGroupEditor(width);
                checkPinnedDrags();
                checkScrolling();
            }
        }
        [window close];
        NSLog(@"tab_strip: all checks passed");
    }
}
