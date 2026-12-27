// cargo test -p shell --test native native_tab_state
// Tab indicators, close buttons and in-place strip updates. Synthetic titles
// and example.test addresses only. Set SHELL_PREVIEW_DIR to write previews.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
#import <objc/runtime.h>

static NSString *result;
static void sink(const char *cmd) { result=@(cmd); }
static BOOL reduced;
@interface NSWorkspace (TabStateMotion)
-(BOOL)tabStateReducedMotion;
@end
@implementation NSWorkspace (TabStateMotion)
-(BOOL)tabStateReducedMotion { return reduced; }
@end
// The arc is a few pixels long for part of every cycle, so checking it at
// whatever moment the test gets there passes or fails with the machine's
// load. Pixel checks draw it at a chosen time instead.
static NSTimeInterval spun;
@interface TabThrobber (TabStateClock)
-(NSTimeInterval)tabStateElapsed;
@end
@implementation TabThrobber (TabStateClock)
-(NSTimeInterval)tabStateElapsed { return spun; }
@end
static void spin(double seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static NSString *tab(int id, NSString *title, NSString *state) {
    NSString *line=[NSString stringWithFormat:@"%d|%@|%@||||0",id,encode(title),encode([NSString stringWithFormat:@"https://site%d.example.test/",id])];
    return state ? [line stringByAppendingFormat:@"|%@",state] : line;
}
static NSArray<TabButton *> *tabButtons(ShellView *shell) {
    NSMutableArray *found=[NSMutableArray array];
    for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost) [found addObject:v];
    return found;
}
static TabButton *button(ShellView *shell, NSString *tid) {
    for (TabButton *b in tabButtons(shell)) if ([b.tid isEqual:tid]) return b;
    return nil;
}
static NSBitmapImageRep *render(NSView *view) {
    [view.window.contentView layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return rep;
}
// Previews show the strip and toolbar together, as in the window.
static void save(ShellView *shell, NSString *name) {
    NSString *dir=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
    if (!dir.length) return;
    [shell layoutSubtreeIfNeeded];
    NSRect top=NSMakeRect(0,NSHeight(shell.bounds)-84,NSWidth(shell.bounds),84);
    NSBitmapImageRep *rep=[shell bitmapImageRepForCachingDisplayInRect:top];
    [shell cacheDisplayInRect:top toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES];
}
// Count pixels in a view-local rect (flipped, like TabButton) whose color passes `test`.
static NSUInteger pixels(NSBitmapImageRep *rep, NSView *view, NSRect r, BOOL (^test)(NSColor *)) {
    CGFloat scale=rep.pixelsWide/NSWidth(view.bounds);
    NSUInteger n=0;
    for (CGFloat y=NSMinY(r);y<NSMaxY(r);y+=0.5) for (CGFloat x=NSMinX(r);x<NSMaxX(r);x+=0.5) {
        NSColor *c=[[rep colorAtX:(NSInteger)(x*scale) y:(NSInteger)((view.isFlipped ? y : NSHeight(view.bounds)-y)*scale)] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (test(c)) n++;
    }
    return n;
}
static void clickAt(TabButton *b, NSPoint local) {
    NSWindow *window=b.window;
    NSPoint pt=[b convertPoint:local toView:nil];
    NSEvent *(^mouse)(NSEventType)=^NSEvent *(NSEventType type) {
        return [NSEvent mouseEventWithType:type location:pt modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
    };
    result=nil;
    [NSApp postEvent:mouse(NSEventTypeLeftMouseUp) atStart:YES];
    @autoreleasepool { [b mouseDown:mouse(NSEventTypeLeftMouseDown)]; }
}

// Whether other apps' windows cover this one is up to the desktop, so the test
// says when the window counts as visible and announces it as AppKit does.
@interface OcclusionWindow : NSWindow
@property(nonatomic) BOOL covered, real;
@end
@implementation OcclusionWindow
-(NSWindowOcclusionState)occlusionState {
    return self.real ? super.occlusionState : self.covered ? 0 : NSWindowOcclusionStateVisible;
}
-(void)setCovered:(BOOL)covered {
    _covered=covered;
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeOcclusionStateNotification object:self];
}
@end

int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    ShellSetCommandSink(sink);
    Method original=class_getInstanceMethod(NSWorkspace.class,@selector(accessibilityDisplayShouldReduceMotion));
    Method replacement=class_getInstanceMethod(NSWorkspace.class,@selector(tabStateReducedMotion));
    method_exchangeImplementations(original,replacement);

    // Throbber geometry follows Chromium's paint_throbber.cc: the arc never
    // drops below 5°, never exceeds 270°, and neither end runs backwards.
    CGFloat lastStart=-INFINITY, lastEnd=-INFINITY;
    for (NSTimeInterval t=0;t<8;t+=0.005) {
        CGFloat start, end; throbberArc(t,&start,&end);
        assert(end-start>=5-1e-6 && end-start<=270+1e-6);
        assert(start>=lastStart-1e-6 && end>=lastEnd-1e-6);
        lastStart=start; lastEnd=end;
    }
    assert(fabs(easeFastOutSlowIn(0))<1e-6 && fabs(easeFastOutSlowIn(1)-1)<1e-6 && easeFastOutSlowIn(0.5)>0.7);

    OcclusionWindow *window=[[OcclusionWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,400) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;
    // The pixel checks below use the dark palette (Theme.h), whatever the
    // system appearance is.
    window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds]; window.contentView=shell;
    [window orderFront:nil];
    [shell layout];

    // Older seven-field lines still parse, as ready tabs.
    [shell apply:@[@"S",@"1",@"1",tab(1,@"Reading",nil),tab(2,@"Notes",nil),tab(3,@"Lecture",nil),tab(4,@"Problems",nil)]];
    [shell layoutSubtreeIfNeeded];
    NSArray<TabButton *> *first=tabButtons(shell);
    assert(first.count==4);
    for (TabButton *b in first) assert(!b.loading && !b.unloaded && !b.audible);

    // Close buttons: every tab above the minimum width shows one without
    // hover. The highlight is a 16-point circle and the target a 28-point circle.
    for (TabButton *b in first) {
        assert(!b.hovered && NSWidth(b.frame)>=TabCloseMinimumWidth);
        assert(NSWidth(b.closeCircle)==16 && NSHeight(b.closeCircle)==16);
        assert(NSWidth(b.closeRect)==28 && NSHeight(b.closeRect)==28);
        NSPoint c=b.closeCenter;
        assert([b closeContains:c] && [b closeContains:NSMakePoint(c.x+13,c.y)]);
        assert(![b closeContains:NSMakePoint(NSMaxX(b.closeRect)-1,NSMaxY(b.closeRect)-1)]);
    }
    TabButton *notes=button(shell,@"2");
    NSBitmapImageRep *rep=render(notes);
    NSUInteger glyph=pixels(rep,notes,notes.closeCircle,^BOOL(NSColor *c) { return c.brightnessComponent>0.7; });
    assert(glyph>4);
    // Hovering the circle fills it; the square's corner stays outside it.
    notes.closeHovered=YES; [notes setNeedsDisplay:YES];
    rep=render(notes);
    NSRect circle=notes.closeCircle;
    NSColor *(^at)(CGFloat,CGFloat)=^NSColor *(CGFloat x, CGFloat y) {
        CGFloat scale=rep.pixelsWide/NSWidth(notes.bounds);
        return [[rep colorAtX:(NSInteger)(x*scale) y:(NSInteger)(y*scale)] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    };
    // Sample the top of the circle, clear of the glyph's arms.
    NSColor *ring=at(NSMidX(circle),NSMinY(circle)+2), *corner=at(NSMinX(circle)+0.5,NSMinY(circle)+0.5);
    // ThemePressed is a translucent neutral overlay (0x1E alpha). Offscreen
    // rendering converts color spaces, so check for a faint neutral fill
    // rather than exact components.
    assert(ring.alphaComponent>0.06 && ring.alphaComponent<0.3 && fabs(ring.redComponent-ring.blueComponent)<0.02);
    assert(corner.alphaComponent<ring.alphaComponent/2);
    notes.closeHovered=NO;
    // Clicking the inactive tab's close circle closes it without selecting it.
    clickAt(notes,notes.closeCenter);
    assert([result isEqual:@"close\t1\t2"]);
    clickAt(notes,NSMakePoint(60,17));
    assert([result isEqual:@"select\t1\t2"]);
    // VoiceOver can close a tab through a custom action.
    NSAccessibilityCustomAction *action=notes.accessibilityCustomActions.firstObject;
    assert([action.name isEqual:@"Close Tab"]);
    result=nil; assert(action.handler()); assert([result isEqual:@"close\t1\t2"]);
    save(shell,@"tab-close-buttons.png");

    // An identical snapshot is skipped and a title change updates in place.
    NSArray *same=@[@"S",@"1",@"1",tab(1,@"Reading",@"r"),tab(2,@"Notes",@"r"),tab(3,@"Lecture",@"r"),tab(4,@"Problems",@"r")];
    [shell apply:same];
    assert([tabButtons(shell) isEqualToArray:first]);
    NSArray *snapshot=shell.lastSnapshot;
    [shell apply:[same copy]];
    assert(shell.lastSnapshot==snapshot);
    [shell apply:@[@"S",@"1",@"1",tab(1,@"Reading",@"r"),tab(2,@"Timer 2",@"r"),tab(3,@"Lecture",@"r"),tab(4,@"Problems",@"r")]];
    assert([tabButtons(shell) isEqualToArray:first]);
    assert([notes.title isEqual:@"Timer 2"]);

    // Reordering and selection reuse the same buttons in the new order.
    [shell apply:@[@"S",@"1",@"3",tab(3,@"Lecture",@"r"),tab(1,@"Reading",@"r"),tab(2,@"Timer 2",@"r"),tab(4,@"Problems",@"r")]];
    NSArray<TabButton *> *moved=tabButtons(shell);
    assert(moved[0]==first[2] && moved[1]==first[0] && moved[2]==first[1] && moved[3]==first[3]);
    assert(moved[0].active && moved[0].state==NSControlStateValueOn);
    assert(!first[0].active && first[0].state==NSControlStateValueOff);
    assert(NSMinX(moved[0].frame)<NSMinX(moved[1].frame));

    // Loading replaces the favicon with the throbber; ready removes it.
    [shell apply:@[@"S",@"1",@"3",tab(3,@"Lecture",@"r"),tab(1,@"Reading",@"l"),tab(2,@"Timer 2",@"u"),tab(4,@"Problems",@"ra")]];
    assert([tabButtons(shell) isEqualToArray:moved]);
    TabButton *reading=button(shell,@"1"), *problems=button(shell,@"4");
    assert(reading.loading && reading.throbber && reading.throbber.superview==reading);
    assert(NSEqualRects(reading.throbber.frame,reading.iconRect));
    assert([liveThrobbers containsObject:reading.throbber]);
    assert([reading.accessibilityLabel isEqual:@"Reading, loading"]);
    assert(notes.unloaded && !notes.throbber);
    assert([notes.accessibilityLabel isEqual:@"Timer 2, unloaded to save memory"]);
    assert(problems.audible && [problems.accessibilityLabel isEqual:@"Problems, playing audio"]);
    // Every width a tab can have, as Chromium's Tab::UpdateIconVisibility
    // orders the parts. Inactive: the close button goes first, then the
    // favicon; the speaker stays. Active: the close button stays, then the
    // speaker, then the favicon. Parts never overlap or leave the tab.
    TabButton *compact=[[TabButton alloc] initWithFrame:NSMakeRect(0,0,232,34)];
    for (int kind=0;kind<4;kind++) {
        BOOL active=kind&1, audible=kind&2;
        compact.active=active; compact.audible=audible;
        for (NSInteger width=StripInactiveMinimum;width<=StripTabWidth;width++) {
            [compact setFrameSize:NSMakeSize(width,34)];
            NSRect icon=compact.iconRect, audio=compact.audioRect, close=compact.closeCircle;
            BOOL hasIcon=!NSIsEmptyRect(icon), hasAudio=!NSIsEmptyRect(audio), hasClose=!NSIsEmptyRect(close);
            assert(hasClose==(active || width>=90));
            if (!active) {
                assert(hasAudio==audible);
                assert(hasIcon==(!audible || width>=(width>=90 ? 88 : 68)));
            } else {
                assert(hasAudio==(audible && width>=68));
                assert(hasIcon==(width>=(audible ? 88 : 68)));
            }
            if (hasIcon+hasAudio+hasClose==1 && !compact.parts.titleRight) {
                NSRect only=hasIcon ? icon : hasAudio ? audio : close;
                assert(NSMidX(only)==width/2.0);
            } else {
                assert(!hasIcon || NSMinX(icon)==19);
                if (hasIcon && hasAudio) assert(NSMinX(audio)>=NSMaxX(icon)+4);
                if (hasAudio && hasClose) assert(NSMaxX(audio)==NSMinX(close)-4);
                if (hasClose) assert(NSMaxX(close)==width-13);
                TabParts parts=compact.parts;
                if (parts.titleRight) assert(parts.titleRight-parts.titleLeft>=14 && parts.titleLeft>=NSMaxX(icon));
            }
        }
    }
    // The speaker sits 4 points left of the close button, inside the tab.
    NSRect audio=problems.audioRect;
    assert(NSWidth(audio)==16 && NSMaxX(audio)==NSMinX(problems.closeCircle)-4);
    spin(0.3);
    // The timer runs while the window is on screen.
    assert(throbberTimer);
    TabThrobber *throbber=reading.throbber;
    NSRect icon=reading.iconRect;
    // Real time moves the arc on.
    NSTimeInterval early=throbber.elapsed;
    assert(early>0);
    spin(0.05);
    assert(throbber.elapsed>=early+0.04);
    Method clock=class_getInstanceMethod(TabThrobber.class,@selector(elapsed));
    Method fixed=class_getInstanceMethod(TabThrobber.class,@selector(tabStateElapsed));
    method_exchangeImplementations(clock,fixed);
    NSBitmapImageRep *(^frame)(NSTimeInterval)=^NSBitmapImageRep *(NSTimeInterval t) {
        spun=t; [throbber setNeedsDisplay:YES]; return render(reading);
    };
    // Any pixel the arc touches, including its soft edges. On a display at 1x
    // almost all of a 2-point stroke is soft edge.
    BOOL (^inked)(NSColor *)=^BOOL(NSColor *c) { return c.alphaComponent>0.3 && c.blueComponent>c.redComponent+0.15; };
    // The arc is fully drawn out at the end of the first phase and at its
    // shortest a phase later.
    const NSTimeInterval phase=2.0/3.0;
    NSUInteger full=pixels(frame(phase),reading,icon,inked), least=pixels(frame(2*phase-0.001),reading,icon,inked);
    assert(full>150 && least>0 && least<full/2);
    // It is somewhere else, or another length, in each frame of a cycle.
    NSMutableSet *drawn=[NSMutableSet set];
    for (int i=0;i<8;i++) {
        rep=frame(i*phase/4);
        assert(pixels(rep,reading,icon,inked)>0);
        [drawn addObject:[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]];
    }
    assert(drawn.count==8);
    frame(phase);
    // The discard ring draws outside the shrunken favicon.
    rep=render(notes);
    BOOL (^gray)(NSColor *)=^BOOL(NSColor *c) { return c.brightnessComponent>0.45 && fabs(c.redComponent-c.blueComponent)<0.1; };
    NSRect slot=notes.iconRect;
    assert(pixels(rep,notes,NSMakeRect(NSMinX(slot)-1,NSMinY(slot),3,16),gray)>4);
    rep=render(problems);
    assert(pixels(rep,problems,audio,^BOOL(NSColor *c) { return c.brightnessComponent>0.7; })>6);
    save(shell,@"tab-states.png");
    method_exchangeImplementations(clock,fixed);

    [shell apply:@[@"S",@"1",@"3",tab(3,@"Lecture",@"r"),tab(1,@"Reading",@"r"),tab(2,@"Timer 2",@"r"),tab(4,@"Problems",@"r")]];
    assert(!reading.loading && !reading.throbber && !throbber.superview);
    assert(!notes.unloaded && !problems.audible && NSIsEmptyRect(problems.audioRect));
    spin(0.1);
    assert(!throbberTimer);

    // Reduced motion draws a still arc without starting the timer.
    reduced=YES;
    [shell apply:@[@"S",@"1",@"3",tab(3,@"Lecture",@"r"),tab(1,@"Reading",@"l"),tab(2,@"Timer 2",@"r"),tab(4,@"Problems",@"r")]];
    assert(reading.throbber && !throbberTimer);
    assert(pixels(render(reading),reading,reading.iconRect,inked)>150);
    reduced=NO;

    // Closing a tab keeps the remaining buttons.
    [shell apply:@[@"S",@"1",@"3",tab(3,@"Lecture",@"r"),tab(1,@"Reading",@"r"),tab(4,@"Problems",@"r")]];
    NSArray<TabButton *> *after=tabButtons(shell);
    assert(after.count==3 && after[0]==first[2] && after[1]==first[0] && after[2]==first[3]);

    // Narrow tabs hide inactive close buttons below the minimum width. The
    // selected tab stays wide enough for its own.
    NSMutableArray *many=[NSMutableArray arrayWithObjects:@"S",@"1",@"1",nil];
    for (int i=1;i<=40;i++) [many addObject:tab(i,[NSString stringWithFormat:@"Page %d",i],i==2 ? @"l" : i==3 ? @"u" : i==4 ? @"ra" : @"r")];
    [shell apply:many];
    [shell layoutSubtreeIfNeeded];
    for (TabButton *b in tabButtons(shell)) {
        assert(NSWidth(b.frame)<TabCloseMinimumWidth);
        assert(NSIsEmptyRect(b.closeRect)==!b.active);
        assert(NSIsEmptyRect(b.audioRect)==!b.audible);
        assert(NSWidth(b.frame)>=(b.active ? StripActiveMinimum : StripInactiveMinimum));
    }
    assert(NSEqualRects(button(shell,@"2").throbber.frame,button(shell,@"2").iconRect));
    spin(0.4);
    save(shell,@"tab-states-narrow.png");
    for (int i=41;i<=120;i++) [many addObject:tab(i,@"Extra",@"r")];
    [shell apply:many];
    [shell layoutSubtreeIfNeeded];
    assert(shell.viewport.overflows);
    // Occlusion alone cannot tell that the sole spinner is outside the strip.
    assert(throbberTimer);
    [shell.viewport scrollTo:shell.viewport.length animated:NO];
    spin(0.1);
    assert(!button(shell,@"2").throbber.onScreen && !throbberTimer);
    [shell.viewport scrollTo:0 animated:NO];
    spin(0.1);
    assert(button(shell,@"2").throbber.onScreen && throbberTimer);

    // Group chips keep their button through collapse and expand.
    NSString *(^member)(int,NSString *,NSString *)=^NSString *(int id, NSString *collapsed, NSString *state) {
        return [NSString stringWithFormat:@"%d|%@|%@|%@|%@|77|%@|%@",id,encode([NSString stringWithFormat:@"Member %d",id]),
            encode(@"https://group.example.test/"),encode(@"Study"),encode(@"blue"),collapsed,state];
    };
    [shell apply:@[@"S",@"1",@"9",member(5,@"0",@"r"),member(6,@"0",@"r"),tab(9,@"Outside",@"r")]];
    GroupButton *chip=nil;
    for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:GroupButton.class]) chip=(GroupButton *)v;
    assert(chip && !chip.collapsed);
    TabButton *outside=button(shell,@"9");
    [shell apply:@[@"S",@"1",@"9",member(5,@"1",@"r"),member(6,@"1",@"r"),tab(9,@"Outside",@"r")]];
    assert([shell.strip.subviews containsObject:chip] && chip.collapsed && !button(shell,@"5") && button(shell,@"9")==outside);
    [shell apply:@[@"S",@"1",@"9",member(5,@"0",@"r"),member(6,@"0",@"r"),tab(9,@"Outside",@"r")]];
    assert([shell.strip.subviews containsObject:chip] && !chip.collapsed && button(shell,@"5") && button(shell,@"9")==outside);

    // The Tab groups menu stays open through loading and audio changes and
    // closes when a title it lists changes.
    [shell showGroups:(DropdownAnchor *)[shell viewWithTag:35]];
    assert(shell.dropdown);
    [shell apply:@[@"S",@"1",@"9",member(5,@"0",@"l"),member(6,@"0",@"ra"),tab(9,@"Outside",@"l")]];
    assert(shell.dropdown);
    [shell apply:@[@"S",@"1",@"9",member(5,@"0",@"l"),member(6,@"0",@"ra"),tab(9,@"Renamed",@"l")]];
    assert(shell.dropdown);  // Tab 9 is not in a group, so the menu does not list it.
    NSString *renamed=[member(6,@"0",@"ra") stringByReplacingOccurrencesOfString:encode(@"Member 6") withString:encode(@"Member six")];
    [shell apply:@[@"S",@"1",@"9",member(5,@"0",@"l"),renamed,tab(9,@"Renamed",@"l")]];
    assert(!shell.dropdown);

    // The throbber timer stops while no visible window shows a throbber and
    // resumes when the window returns.
    assert(button(shell,@"5").throbber);
    assert(throbberTimer);
    window.covered=YES;
    assert(!throbberTimer);
    window.covered=NO;
    assert(throbberTimer);
    // The same with the state AppKit reports for a window that is ordered out.
    window.real=YES;
    [window orderOut:nil]; spin(0.5);
    assert(!(window.occlusionState & NSWindowOcclusionStateVisible) && !throbberTimer);
    [window orderFront:nil]; spin(0.5);
    assert(!!throbberTimer==!!(window.occlusionState & NSWindowOcclusionStateVisible));
    window.real=NO; window.covered=NO;

    // Moving a tab to another window creates its button there, owned by that
    // window, and leaves the source window's other buttons in place.
    NSWindow *second=[[NSWindow alloc] initWithContentRect:NSMakeRect(40,40,900,400) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    second.releasedWhenClosed=NO;
    ShellView *other=[[ShellView alloc] initWithFrame:second.contentView.bounds]; second.contentView=other;
    [other layout];
    [shell apply:@[@"S",@"1",@"1",tab(1,@"Reading",@"r"),tab(2,@"Notes",@"l"),tab(3,@"Lecture",@"r")]];
    [other apply:@[@"S",@"2",@"4",tab(4,@"Problems",@"r")]];
    TabButton *source=button(shell,@"2"), *stay=button(shell,@"3"), *dest=button(other,@"4");
    [shell apply:@[@"S",@"1",@"1",tab(1,@"Reading",@"r"),tab(3,@"Lecture",@"r")]];
    [other apply:@[@"S",@"2",@"2",tab(4,@"Problems",@"r"),tab(2,@"Notes",@"l")]];
    TabButton *moved2=button(other,@"2");
    assert(moved2 && moved2!=source && moved2.shell==other && moved2.active && moved2.loading && moved2.throbber);
    assert(button(shell,@"3")==stay && button(other,@"4")==dest && !button(shell,@"2"));
    action=moved2.accessibilityCustomActions.firstObject;
    result=nil; assert(action.handler()); assert([result isEqual:@"close\t2\t2"]);
    [second close];

    method_exchangeImplementations(original,replacement);
    [window close];
 }
 return 0;
}
