// Live tab and group dragging in the tab strip. Included by Shell.m after the
// ShellView class extension; uses TabButton, GroupButton and dropIndex.
//
// Chromium main, read 2026-12-22:
// - tabs/dragging/tab_drag_controller.cc: CanStartDrag waits until the pointer
//   is more than kMinimumDragDistance (10) from the press. The strip keeps the
//   drag while the pointer is within kVerticalDetachMagnetism (15) above or
//   below it. Esc ends the drag with kCancel, and RevertDrag returns each tab
//   to its original index and group.
// - tabs/tab_group_header.cc: a left press calls MaybeStartDrag and drags the
//   header with its tabs. A release without a drag toggles collapse.
// - Groups move past other groups as one unit. Nothing lets a group drop inside
//   another group.
// Chrome's slide duration was not found in those files. Tabs slide here for
// 0.16 s, the same as the strip's reorder animation after a render.
//
// The modal tracking loop runs no timers, so the session advances its own
// slide animations on periodic events and on each drag event. Only frames of
// existing views change per move. A render mid-drag rebuilds the strip once,
// then the session lays the live order over it again.

static const CGFloat StripDragThreshold=10, StripDragMagnetism=15;
static const NSTimeInterval StripSlideDuration=0.16;

// Integrate edge motion only on tracking ticks. Pointer events can arrive
// hundreds of times per second, or stop entirely while the pointer rests.
// Ramp speed toward the edge and discard stalled time instead of jumping.
static BOOL advanceDragScroll(NSView *strip, NSPoint point, NSTimeInterval elapsed, CGFloat *remainder) {
    StripViewport *viewport=(StripViewport *)strip.superview;
    NSRect visible=viewport.bounds;
    CGFloat band=MIN(24,NSWidth(visible)/2);
    if (!viewport.overflows || band<=0 || point.y<0 || point.y>NSHeight(visible)) {
        *remainder=0;
        return NO;
    }
    CGFloat left=point.x-NSMinX(visible), right=NSMaxX(visible)-point.x;
    CGFloat depth=MAX(0,MIN(1,1-MIN(left,right)/band));
    CGFloat speed=(left<right ? -1 : 1)*600*depth*depth;
    if (!speed || speed*(*remainder)<0) *remainder=0;
    CGFloat distance=*remainder + speed*MAX(0,MIN(elapsed,1.0/30));
    CGFloat step=trunc(distance);
    *remainder=distance-step;
    if (!step) return NO;
    [viewport scrollTo:NSMinX(visible)+step animated:NO];
    return NSMinX(viewport.bounds)!=NSMinX(visible);
}

@interface StripDragUnit : NSObject
@property(nonatomic,copy) NSArray<NSView *> *views;
@property(nonatomic,copy) NSString *gid;
@property(nonatomic) BOOL chip, collapsed;
@property(nonatomic) CGFloat width;
// Model tabs this unit stands for: hidden members of a collapsed group count.
@property(nonatomic) NSUInteger count;
@end
@implementation StripDragUnit
@end

// Pinned tabs live in a strip of their own. A drag stays in the strip it began
// in, so a tab stops at the pinned border just where Command::DropTab and
// MoveGroup clamp it (Chromium TabStripModel::ConstrainMoveIndex).

@interface StripDrag : NSObject
// The dragged tab, or a group chip followed by its visible members.
@property(nonatomic,copy) NSArray<NSView *> *block;
// Within the strip's band, where a release drops in this window.
@property(nonatomic) BOOL attached;
// A render removed what was being dragged.
@property(nonatomic) BOOL cancelled;
// The gap's position among the units, and the group a dragged tab would join.
@property(nonatomic) NSUInteger slot;
@property(nonatomic,copy) NSString *liveGroup;
-(void)stripRebuilt;
@end

@interface StripDrag ()
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,weak) NSView *container;
@property(nonatomic,copy) NSString *tid, *gid;
@property(nonatomic,copy) NSString *originalGroup;
@property(nonatomic,copy) NSArray<NSNumber *> *offsets;
@property(nonatomic,copy) NSArray<StripDragUnit *> *units;
@property(nonatomic) CGFloat blockWidth, grab, pointer;
@property(nonatomic) NSUInteger originalSlot;
@property(nonatomic) CGFloat gapOrigin;
@property(nonatomic) BOOL hasGap;
@property(nonatomic,strong) NSMapTable<NSView *, NSArray *> *slides;
@end

@implementation StripDrag
-(instancetype)initWithShell:(ShellView *)shell tab:(NSString *)tid group:(NSString *)gid {
    if ((self=[super init])) {
        _shell=shell; _tid=[tid copy]; _gid=[gid copy];
        _slides=[NSMapTable strongToStrongObjectsMapTable];
    }
    return self;
}
static BOOL isLiveTab(NSView *v) { return [v isKindOfClass:TabButton.class] && !((TabButton *)v).animationGhost; }
static NSUInteger modelMembers(ShellView *shell, NSString *gid) {
    NSUInteger n=0;
    for (NSArray *t in shell.tabs) if ([t[5] isEqual:gid]) n++;
    return n;
}
// Read the strip as rebuild laid it out: the dragged block and the units
// that slide around it. Returns NO when the dragged tab or group is gone.
-(BOOL)capture {
    ShellView *shell=self.shell;
    NSView *container=shell.strip;
    if (self.tid) for (NSView *v in shell.pinnedStrip.subviews) if (isLiveTab(v) && [((TabButton *)v).tid isEqual:self.tid]) container=shell.pinnedStrip;
    self.container=container;
    NSMutableArray<NSView *> *items=[NSMutableArray array];
    for (NSView *v in container.subviews) if (isLiveTab(v) || [v isKindOfClass:GroupButton.class]) [items addObject:v];
    [items sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSView *a, NSView *b) {
        return NSMinX(a.frame)<NSMinX(b.frame) ? NSOrderedAscending : NSMinX(a.frame)>NSMinX(b.frame) ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableArray<NSView *> *block=[NSMutableArray array];
    for (NSView *v in items) {
        if (self.tid && isLiveTab(v) && [((TabButton *)v).tid isEqual:self.tid]) [block addObject:v];
        if (self.gid && [v isKindOfClass:GroupButton.class] && [((GroupButton *)v).gid isEqual:self.gid]) [block addObject:v];
        if (self.gid && isLiveTab(v) && [((TabButton *)v).gid isEqual:self.gid]) [block addObject:v];
    }
    if (!block.count || (self.gid && ![block.firstObject isKindOfClass:GroupButton.class])) return NO;
    NSMutableArray<StripDragUnit *> *units=[NSMutableArray array];
    CGFloat blockLeft=NSMinX(block.firstObject.frame);
    NSUInteger slot=0;
    for (NSView *v in items) {
        if ([block containsObject:v]) continue;
        BOOL chip=[v isKindOfClass:GroupButton.class];
        NSString *gid=chip ? ((GroupButton *)v).gid : ((TabButton *)v).gid ?: @"";
        StripDragUnit *last=units.lastObject;
        // A dragged group passes whole groups, never single members.
        if (self.gid && !chip && gid.length && [last.gid isEqual:gid]) {
            last.views=[last.views arrayByAddingObject:v]; last.width+=NSWidth(v.frame);
            continue;
        }
        StripDragUnit *unit=[StripDragUnit new];
        unit.views=@[v]; unit.gid=gid; unit.chip=chip; unit.width=NSWidth(v.frame);
        unit.collapsed=chip && ((GroupButton *)v).collapsed;
        // A dragged group counts a whole group at its chip. A dragged tab counts
        // each visible tab, and hidden members at a collapsed chip.
        unit.count=self.gid && gid.length ? modelMembers(shell,gid) : !chip ? 1 : unit.collapsed ? modelMembers(shell,gid) : 0;
        [units addObject:unit];
        if (NSMinX(v.frame)<blockLeft) slot++;
    }
    NSMutableArray *offsets=[NSMutableArray array];
    CGFloat width=0;
    for (NSView *v in block) { [offsets addObject:@(width)]; width+=NSWidth(v.frame); }
    self.block=block; self.offsets=offsets; self.units=units;
    self.blockWidth=width; self.originalSlot=slot; self.hasGap=NO;
    self.grab=MIN(MAX(0,self.grab),width);
    if (self.tid) {
        self.originalGroup=@"";
        for (NSArray *t in shell.tabs) if ([t[0] isEqual:self.tid]) self.originalGroup=t[5];
    }
    // Lift the block above the tabs it passes.
    for (NSView *v in block) [container addSubview:v positioned:NSWindowAbove relativeTo:nil];
    if (self.tid) { ((TabButton *)block.firstObject).lifted=YES; [block.firstObject setNeedsDisplay:YES]; }
    return YES;
}
-(void)slide:(NSView *)view to:(NSRect)target animated:(BOOL)animated {
    NSArray *record=[self.slides objectForKey:view];
    NSRect current=record ? [record[1] rectValue] : view.frame;
    if (NSEqualRects(current,target)) return;
    if (!animated || reduceMotion()) { [self.slides removeObjectForKey:view]; view.frame=target; return; }
    [self.slides setObject:@[[NSValue valueWithRect:view.frame],[NSValue valueWithRect:target],@(NSProcessInfo.processInfo.systemUptime)] forKey:view];
}
-(void)tick {
    if (!self.slides.count) return;
    NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    BOOL movedChip=NO;
    for (NSView *view in [[self.slides keyEnumerator] allObjects]) {
        if ([view isKindOfClass:GroupButton.class]) movedChip=YES;
        NSArray *r=[self.slides objectForKey:view];
        NSRect from=[r[0] rectValue], to=[r[1] rectValue];
        CGFloat t=MIN(1,MAX(0,(now-[r[2] doubleValue])/StripSlideDuration)), e=easeFastOutSlowIn(t);
        view.frame=t>=1 ? to : NSMakeRect(round(NSMinX(from)+(NSMinX(to)-NSMinX(from))*e),NSMinY(to),NSWidth(to),NSHeight(to));
        if (t>=1) [self.slides removeObjectForKey:view];
    }
    if (movedChip) [self.shell updateChipVisibility:nil];
}
-(NSString *)colorForGroup:(NSString *)gid {
    for (NSArray *t in self.shell.tabs) if ([t[5] isEqual:gid]) return t[4];
    return nil;
}
// The group a dragged tab joins at `slot`, with its left edge at `left` and the
// gap starting at `gap`. Between a chip or member and another member it joins
// that group. At a group's trailing edge a member stays until its center is
// half a tab past its slot, and another tab joins once it overlaps the last
// member by a quarter of its width. Before a chip or after a collapsed chip it
// is ungrouped.
-(NSString *)groupAtSlot:(NSUInteger)slot left:(CGFloat)left gap:(CGFloat)gap {
    StripDragUnit *l=slot>0 ? self.units[slot-1] : nil, *r=slot<self.units.count ? self.units[slot] : nil;
    if (!l.gid.length) return @"";
    if (l.chip) return l.collapsed ? @"" : l.gid;
    if (r && !r.chip && [r.gid isEqual:l.gid]) return l.gid;
    CGFloat center=left+self.blockWidth/2;
    CGFloat limit=[self.originalGroup isEqual:l.gid] ? gap+self.blockWidth : gap+self.blockWidth/4;
    return center<limit ? l.gid : @"";
}
-(void)layoutAnimated:(BOOL)animated {
    CGFloat total=self.blockWidth;
    for (StripDragUnit *u in self.units) total+=u.width;
    NSUInteger slot=self.originalSlot;
    CGFloat left=MIN(MAX(0,self.pointer-self.grab),MAX(0,total-self.blockWidth));
    // At the pinned border the block stops in sight instead of sliding under
    // the other strip, also when this one is scrolled.
    if (self.shell.pinnedViewport.length>0) {
        NSRect visible=self.container.superview.bounds;
        if (self.container==self.shell.strip) left=MAX(left,MIN(NSMinX(visible),MAX(0,total-self.blockWidth)));
        else left=MIN(left,MAX(NSMinX(visible),NSMaxX(visible)-self.blockWidth));
    }
    if (self.attached) {
        slot=0;
        CGFloat a=0;
        for (StripDragUnit *u in self.units) { if (left>a+u.width/2) slot++; else break; a+=u.width; }
    }
    // Within one slot, only the dragged block moves. Neighboring tabs
    // already have their slide targets until a slot change or model rebuild.
    CGFloat gap=self.gapOrigin;
    if (!self.hasGap || slot!=self.slot) {
        CGFloat x=0;
        for (NSUInteger i=0;i<=self.units.count;i++) {
            if (i==slot) { gap=x; x+=self.blockWidth; }
            if (i==self.units.count) break;
            for (NSView *v in self.units[i].views) {
                [self slide:v to:NSMakeRect(x,NSMinY(v.frame),NSWidth(v.frame),NSHeight(v.frame)) animated:animated];
                x+=NSWidth(v.frame);
            }
        }
        self.gapOrigin=gap;
        self.hasGap=YES;
    }
    if (!self.attached) left=gap;
    for (NSUInteger i=0;i<self.block.count;i++) {
        NSView *v=self.block[i];
        [self.slides removeObjectForKey:v];
        v.frame=NSMakeRect(left+self.offsets[i].doubleValue,NSMinY(v.frame),NSWidth(v.frame),NSHeight(v.frame));
    }
    self.slot=slot;
    if (self.tid) {
        self.liveGroup=self.attached ? [self groupAtSlot:slot left:left gap:gap] : self.originalGroup;
        TabButton *tab=(TabButton *)self.block.firstObject;
        NSColor *color=self.liveGroup.length ? groupColor([self colorForGroup:self.liveGroup]) : nil;
        if (color!=tab.groupColor && ![color isEqual:tab.groupColor]) { tab.groupColor=color; [tab setNeedsDisplay:YES]; }
    }
    [self.shell updateChipVisibility:nil];
}
-(void)moveTo:(NSPoint)windowPoint {
    ShellView *shell=self.shell;
    NSPoint q=[self.container convertPoint:windowPoint fromView:nil];
    NSPoint s=[shell convertPoint:windowPoint fromView:nil];
    self.attached=q.y>=-StripDragMagnetism && q.y<=NSHeight(shell.strip.bounds)+StripDragMagnetism &&
        s.x>=0 && s.x<=NSWidth(shell.bounds);
    self.pointer=q.x;
    [self layoutAnimated:YES];
    [self tick];
}
// Model tabs before the gap, the index Command::DropTab and MoveGroup expect.
-(NSUInteger)dropIndex {
    NSUInteger index=0;
    if (self.container==self.shell.strip) for (NSArray *t in self.shell.tabs) if (tabIsPinned(t)) index++;
    for (NSUInteger i=0;i<self.slot && i<self.units.count;i++) index+=self.units[i].count;
    return index;
}
// A render arrived mid-drag: rebuild has laid the strip out from the model.
-(void)stripRebuilt {
    // Slides in flight keep going toward unchanged targets; anything else
    // takes its live place at once.
    for (NSView *v in [[self.slides keyEnumerator] allObjects])
        if (!v.superview) [self.slides removeObjectForKey:v];
    if (![self capture]) { [self.slides removeAllObjects]; self.cancelled=YES; return; }
    [self layoutAnimated:NO];
    [self tick];
}
// End the drag. Every view slides from where the user last saw it to where
// the render (or, without one, the unchanged model) puts it.
-(void)finishWithCommand:(NSArray *)command {
    ShellView *shell=self.shell;
    if (!shell) return;
    [self tick];
    NSMapTable<NSView *, NSValue *> *before=shell.stripFrames;
    [self.slides removeAllObjects];
    shell.stripDrag=nil;
    if (self.tid) { ((TabButton *)self.block.firstObject).lifted=NO; [self.block.firstObject setNeedsDisplay:YES]; }
    NSArray *snapshot=shell.lastSnapshot;
    shell.stripSettling=self;
    if (command) emit(command);
    // Browser.m enqueues the model update on the main queue. Leave the live
    // geometry in place and suppress the regular reorder animation until
    // that update has run. Escape and synchronous hosts finish immediately.
    void (^settle)(void)=^{
        if (shell.stripSettling!=self) return;
        shell.stripSettling=nil;
        [self settleFrom:before snapshot:snapshot dropped:command!=nil];
    };
    if (command && queuedCommands) dispatch_async(dispatch_get_main_queue(),settle);
    else settle();
}
-(void)settleFrom:(NSMapTable<NSView *, NSValue *> *)before snapshot:(NSArray *)snapshot dropped:(BOOL)committed {
    ShellView *shell=self.shell;
    // A rejected or no-op drop produces no render. Restore the model then.
    if (shell.lastSnapshot==snapshot) [shell rebuild];
    // The render scrolls to the selected tab; keep what was dropped in view.
    if (committed && self.attached) {
        NSRect dropped=NSZeroRect;
        for (NSView *v in self.block) if (v.superview==self.container)
            dropped=NSIsEmptyRect(dropped) ? v.frame : NSUnionRect(dropped,v.frame);
        if (NSWidth(dropped)>NSWidth(self.container.visibleRect)) dropped=self.block.firstObject.frame;
        if (!NSIsEmptyRect(dropped)) [(StripViewport *)self.container.superview reveal:dropped];
    }
    [shell slideFrom:before];
}
-(NSArray *)dropCommandAt:(NSPoint)windowPoint {
    ShellView *shell=self.shell;
    if (self.attached) {
        if (self.gid) return @[@"groupmove",shell.wid,self.gid,@(self.dropIndex).stringValue];
        return @[@"drop",shell.wid,self.tid,@(self.dropIndex).stringValue,self.liveGroup.length ? self.liveGroup : @"-"];
    }
    if (!self.tid) return nil;
    // Another browser window's strip under the pointer takes the tab.
    NSPoint screen=[shell.window convertPointToScreen:windowPoint];
    for (NSWindow *w in NSApp.orderedWindows) {
        if (![w isVisible] || w.ignoresMouseEvents || !NSPointInRect(screen,w.frame)) continue;
        // Another app window on top hides any strip below it.
        if (![w.contentView isKindOfClass:ShellView.class]) return nil;
        ShellView *dest=(ShellView *)w.contentView;
        if (dest==shell) return nil;
        NSPoint q=[dest.strip convertPoint:[w convertPointFromScreen:screen] fromView:nil];
        if (!NSPointInRect(q,dest.strip.visibleRect) &&
            !NSPointInRect([dest.pinnedStrip convertPoint:[w convertPointFromScreen:screen] fromView:nil],dest.pinnedStrip.visibleRect)) return nil;
        return @[@"moveto",shell.wid,self.tid,dest.wid,@(dropIndex(dest,q.x,nil,nil)).stringValue];
    }
    return nil;
}
@end

// Track a press on a tab or group chip. A release within the threshold is a
// click: select the tab, close it from its close box, or toggle the group.
static void StripDragTrack(NSView *source, NSEvent *down) {
    BOOL chip=[source isKindOfClass:GroupButton.class];
    ShellView *shell=chip ? ((GroupButton *)source).shell : ((TabButton *)source).shell;
    NSWindow *window=source.window;
    if (!shell || !window) return;
    // Control-click is the Mac's other right click.
    if (down.modifierFlags & NSEventModifierFlagControl) { [source rightMouseDown:down]; return; }
    if (shell.stripSettling) {
        // Supersede an outstanding completion before capturing a new drag.
        shell.stripSettling=nil;
        [shell rebuild];
    }
    [shell dismissHover];
    NSPoint start=down.locationInWindow, last=start;
    __block StripDrag *drag=nil;
    BOOL periodic=NO;
    NSTimeInterval lastTick=0;
    CGFloat remainder=0;
    void (^begin)(void)=^{
        drag=[[StripDrag alloc] initWithShell:shell tab:chip ? nil : ((TabButton *)source).tid group:chip ? ((GroupButton *)source).gid : nil];
        if (![drag capture]) { drag=nil; return; }
        drag.grab=MAX(0,[drag.container convertPoint:start fromView:nil].x-NSMinX(drag.block.firstObject.frame));
        shell.stripDrag=drag;
        // Chrome's Tab::OnMousePressed selects the tab it drags.
        NSString *tid=chip ? nil : ((TabButton *)source).tid;
        if (tid && ![tid isEqual:shell.selected]) [shell selectTabID:tid];
    };
    // Chrome's close button takes a press on it: no drag, and the release
    // closes only inside the close box.
    BOOL onClose=!chip && [(TabButton *)source closeContains:[source convertPoint:start fromView:nil]];
    @try {
        while (YES) {
            NSEvent *n=[window nextEventMatchingMask:NSEventMaskLeftMouseUp|NSEventMaskLeftMouseDragged|NSEventMaskKeyDown|NSEventMaskPeriodic];
            if (!n) { [drag finishWithCommand:nil]; return; }
            if (drag.cancelled) { [drag finishWithCommand:nil]; return; }
            if (n.type==NSEventTypeKeyDown) {
                if (n.keyCode==53) { [drag finishWithCommand:nil]; return; }
                continue;
            }
            if (n.type==NSEventTypePeriodic) {
                if (!drag || !periodic) continue;
                NSView *strip=drag.container;
                // AppKit's real periodic events can report a zero timestamp.
                NSTimeInterval now=n.timestamp>0 ? n.timestamp : NSProcessInfo.processInfo.systemUptime;
                NSTimeInterval elapsed=now-lastTick;
                lastTick=now;
                if (advanceDragScroll(strip,[strip convertPoint:last fromView:nil],elapsed,&remainder))
                    [drag moveTo:last];
                else [drag tick];
                continue;
            }
            last=n.locationInWindow;
            if (!drag && !onClose && hypot(last.x-start.x,last.y-start.y)>StripDragThreshold) {
                begin();
                lastTick=n.timestamp;
                if (drag && !periodic) {
                    @try { [NSEvent startPeriodicEventsAfterDelay:0 withPeriod:1.0/60]; periodic=YES; }
                    @catch (NSException *e) {}
                }
            }
            if (n.type==NSEventTypeLeftMouseDragged) {
                if (!drag) continue;
                // Another tracking loop may own AppKit's periodic events.
                // Only in that case integrate motion from pointer timestamps.
                if (!periodic) {
                    NSView *strip=drag.container;
                    NSTimeInterval elapsed=MAX(0,n.timestamp-lastTick);
                    lastTick=MAX(lastTick,n.timestamp);
                    advanceDragScroll(strip,[strip convertPoint:last fromView:nil],elapsed,&remainder);
                }
                [drag moveTo:last];
                continue;
            }
            // Mouse up.
            if (drag) {
                [drag moveTo:last];
                [drag finishWithCommand:[drag dropCommandAt:last]];
            } else if (chip) {
                [(GroupButton *)source toggle:nil];
            } else if (onClose) {
                if ([(TabButton *)source closeContains:[source convertPoint:last fromView:nil]])
                    [shell closeTabWithMouse:((TabButton *)source).tid];
            } else {
                // Like Chrome, a clicked tab gives keyboard focus to its page.
                [shell selectTabID:((TabButton *)source).tid];
            }
            return;
        }
    } @finally {
        if (periodic) [NSEvent stopPeriodicEvents];
        if (shell.stripDrag==drag && drag) shell.stripDrag=nil;
    }
}
