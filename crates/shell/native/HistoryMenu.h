// The menu of earlier or later pages on the Back and Forward buttons.
//
// After Chrome (Chromium main, checked 2026-12-23):
//   chrome/browser/ui/views/toolbar/toolbar_button.cc: a right-click opens it
//     at once, holding the button opens it after 500 ms or as soon as the
//     pointer is dragged down, and a disabled button has no menu.
//   chrome/browser/ui/toolbar/back_forward_menu_model.cc: nearest page first,
//     each with its icon and its title cut at 700 points, then a separator and
//     Show Full History. Chrome's chapter stops are not built.
// The host supplies the pages (ShellView.historyEntries), asked at each opening.
static const NSTimeInterval HistoryHoldDelay=0.5;
static const CGFloat HistoryDragDown=4, HistoryMenuWidth=700;

// Tests replace the presentation, because a real menu blocks until it closes.
static void (*historyMenuPresenter)(NSMenu *menu, NSView *button);

static NSString *historyMenuTitle(NSString *title) {
    NSDictionary *style=@{NSFontAttributeName:[NSFont menuFontOfSize:0]};
    if ([title sizeWithAttributes:style].width<=HistoryMenuWidth) return title;
    NSUInteger low=0, high=title.length;
    NSString *best=@"…";
    while (low<high) {
        NSUInteger middle=(low+high+1)/2;
        NSUInteger end=middle<title.length ? [title rangeOfComposedCharacterSequenceAtIndex:middle].location : middle;
        NSString *cut=[[title substringToIndex:end] stringByAppendingString:@"…"];
        if ([cut sizeWithAttributes:style].width<=HistoryMenuWidth) { best=cut; low=middle; } else high=middle-1;
    }
    return best;
}

@interface HistoryButton : NSButton
@end
@implementation HistoryButton
-(void)showPages {
    if (!self.enabled || ![self.superview isKindOfClass:ShellView.class]) return;
    NSMenu *menu=[(ShellView *)self.superview historyMenuForward:self.tag==22];
    [self highlight:YES];
    if (historyMenuPresenter) historyMenuPresenter(menu,self);
    else [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,self.isFlipped ? NSMaxY(self.bounds)+4 : -4) inView:self];
    [self highlight:NO];
}
-(void)rightMouseDown:(NSEvent *)event { [self showPages]; }
-(BOOL)accessibilityPerformShowMenu { [self showPages]; return self.enabled; }
-(void)mouseDown:(NSEvent *)event {
    if (!self.enabled) return;
    if (event.modifierFlags & NSEventModifierFlagControl) { [self showPages]; return; }
    CGFloat start=event.locationInWindow.y;
    NSDate *held=[NSDate dateWithTimeIntervalSinceNow:HistoryHoldDelay];
    [self highlight:YES];
    for (;;) {
        NSEvent *next=[self.window nextEventMatchingMask:NSEventMaskLeftMouseUp|NSEventMaskLeftMouseDragged
            untilDate:held inMode:NSEventTrackingRunLoopMode dequeue:YES];
        if (next.type==NSEventTypeLeftMouseUp) {
            [self highlight:NO];
            // The page may have changed while the button was down.
            if (self.enabled && NSPointInRect([self convertPoint:next.locationInWindow fromView:nil],self.bounds))
                [self sendAction:self.action to:self.target];
            return;
        }
        if (!next || start-next.locationInWindow.y>HistoryDragDown) break;
    }
    [self highlight:NO];
    [self showPages];
}
@end

@implementation ShellView (HistoryMenu)
-(NSMenu *)historyMenuForward:(BOOL)forward {
    NSMenu *menu=[NSMenu new];
    for (NSDictionary *entry in self.historyEntries ? self.historyEntries(forward) : @[]) {
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:historyMenuTitle(entry[@"title"]) action:@selector(openHistoryEntry:) keyEquivalent:@""];
        item.target=self;
        item.image=ShellSiteIcon(entry[@"address"]);
        // The menu can outlive its tab, so the item names the tab it lists.
        item.representedObject=@[@"go",self.wid,self.selected,[entry[@"identifier"] stringValue]];
        [menu addItem:item];
    }
    if (menu.numberOfItems) [menu addItem:NSMenuItem.separatorItem];
    // Handled by the application delegate, like the History menu's item.
    NSMenuItem *all=[[NSMenuItem alloc] initWithTitle:@"Show Full History" action:@selector(showHistory:) keyEquivalent:@""];
    all.target=NSApp.delegate;
    [menu addItem:all];
    return menu;
}
-(void)openHistoryEntry:(NSMenuItem *)item { emit(item.representedObject); }
@end
