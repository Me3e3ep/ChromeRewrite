// Native tab search uses only the shell's current, unloaded-safe snapshot.
@class TabSearchController;
@interface ShellView (TabSearchLifecycle)
-(void)releaseTabSearch:(TabSearchController *)controller;
@end
@interface CenteredSearchCell : NSSearchFieldCell
@end
@implementation CenteredSearchCell
-(NSRect)searchTextRectForBounds:(NSRect)bounds {
    NSRect r=[super searchTextRectForBounds:bounds];
    CGFloat height=ceil(self.font.ascender-self.font.descender);
    r.origin.y=NSMidY(bounds)-height/2;
    r.size.height=height;
    return r;
}
-(NSRect)searchButtonRectForBounds:(NSRect)bounds {
    NSRect r=[super searchButtonRectForBounds:bounds];
    r.origin.y=NSMidY(bounds)-NSHeight(r)/2;
    return r;
}
-(NSRect)cancelButtonRectForBounds:(NSRect)bounds {
    NSRect r=[super cancelButtonRectForBounds:bounds];
    r.origin.y=NSMidY(bounds)-NSHeight(r)/2;
    return r;
}
@end
@interface CenteredSearchField : NSSearchField
@end
@implementation CenteredSearchField
+(Class)cellClass { return CenteredSearchCell.class; }
@end
@interface SearchBody : NSView
@end
@implementation SearchBody
-(BOOL)isOpaque { return YES; }
-(void)drawRect:(NSRect)rect {
    [ThemeColor(ThemePopup) setFill]; NSRectFill(rect);
    NSRect pill=NSMakeRect(14,NSHeight(self.bounds)-75,NSWidth(self.bounds)-28,34);
    [ThemeColor(ThemePopupField) setFill];
    NSBezierPath *path=[NSBezierPath bezierPathWithRoundedRect:pill xRadius:17 yRadius:17];
    [path fill];
    [ThemeColor(ThemePopupDivider) setStroke]; path.lineWidth=1; [path stroke];
}
@end
@interface SearchDocument : NSView
@end
@implementation SearchDocument
-(BOOL)isFlipped { return YES; }
@end

@protocol SearchRowHover
-(void)hoverRow:(id)row;
-(BOOL)closeCommand:(SEL)command;
@end
// One close button serves the whole list. It sits on the highlighted row,
// which is the hovered one or the one the arrow keys reached. Tab moves the
// keyboard to it from the search field, as in Chrome.
@interface SearchClose : NSButton
@property(nonatomic) BOOL hovered;
@end
@implementation SearchClose
-(BOOL)isFlipped { return YES; }
-(BOOL)acceptsFirstResponder { return YES; }
-(BOOL)becomeFirstResponder { self.needsDisplay=YES; return [super becomeFirstResponder]; }
-(BOOL)resignFirstResponder { self.needsDisplay=YES; return [super resignFirstResponder]; }
-(void)drawRect:(NSRect)rect {
    NSBezierPath *circle=[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(self.bounds,1,1)];
    if (self.hovered || self.cell.highlighted) { [ThemeColor(self.cell.highlighted ? ThemePressed : ThemeHover) setFill]; [circle fill]; }
    if (self.window.firstResponder==self) { [NSColor.keyboardFocusIndicatorColor setStroke]; circle.lineWidth=2; [circle stroke]; }
    CGFloat x=NSMidX(self.bounds), y=NSMidY(self.bounds), r=3.75;
    NSBezierPath *cross=[NSBezierPath bezierPath];
    [cross moveToPoint:NSMakePoint(x-r,y-r)]; [cross lineToPoint:NSMakePoint(x+r,y+r)];
    [cross moveToPoint:NSMakePoint(x-r,y+r)]; [cross lineToPoint:NSMakePoint(x+r,y-r)];
    cross.lineWidth=1.4; cross.lineCapStyle=NSLineCapStyleRound;
    [ThemeColor(ThemePopupSecondary) setStroke]; [cross stroke];
}
-(void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas.copy)
        if (area.owner==self) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
        options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow owner:self userInfo:nil]];
}
-(void)mouseEntered:(NSEvent *)event { self.hovered=YES; self.needsDisplay=YES; }
-(void)mouseExited:(NSEvent *)event { self.hovered=NO; self.needsDisplay=YES; }
-(void)keyDown:(NSEvent *)event {
    // Return, Space, Tab, Escape and the arrows arrive below as commands.
    [self interpretKeyEvents:@[event]];
}
-(void)insertText:(id)text { if ([text isEqual:@" "]) [self performClick:nil]; }
-(void)doCommandBySelector:(SEL)command {
    if (command==@selector(insertNewline:)) [self performClick:nil];
    else if (![(id<SearchRowHover>)self.target closeCommand:command]) [super doCommandBySelector:command];
}
@end
@interface SearchRow : NSButton
@property(nonatomic,copy) NSString *tabID, *address;
@property(nonatomic) BOOL highlightedRow;
@property(nonatomic,strong) NSImageView *icon;
@property(nonatomic,strong) NSTextField *caption, *hostLabel;
@property(nonatomic,strong) NSImageView *check;
@end
@implementation SearchRow
-(BOOL)isFlipped { return YES; }
-(NSView *)hitTest:(NSPoint)point {
    NSPoint local=[self convertPoint:point fromView:self.superview];
    for (NSView *v in self.subviews)
        if ([v isKindOfClass:SearchClose.class] && NSPointInRect(local,v.frame)) return v;
    return NSPointInRect(local,self.bounds) ? self : nil;
}
-(void)drawRect:(NSRect)rect {
    if (self.highlightedRow) {
        [ThemeColor(ThemePressed) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,3,1) xRadius:7 yRadius:7] fill];
    }
}
// Long text and the active tab's check mark make room for the close button
// only while it is on this row.
-(void)place:(NSView *)close {
    CGFloat width=NSWidth(self.bounds);
    if (close) { close.frame=NSMakeRect(width-34,12,24,24); if (close.superview!=self) [self addSubview:close]; }
    CGFloat right=close ? 38 : 8;
    if (self.check) { self.check.frame=NSMakeRect(width-right-16,17,14,14); right+=22; }
    for (NSTextField *label in @[self.caption,self.hostLabel]) {
        NSRect frame=label.frame;
        frame.size.width=MAX(20,width-NSMinX(frame)-right);
        label.frame=frame;
    }
}
-(void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas.copy)
        if (area.owner==self) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
        options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow owner:self userInfo:nil]];
}
-(void)mouseEntered:(NSEvent *)event {
    id<SearchRowHover> controller=(id<SearchRowHover>)self.target;
    [controller hoverRow:self];
}
@end

@interface TabSearchController : NSObject <NSPopoverDelegate,NSSearchFieldDelegate,SearchRowHover>
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,strong) NSPopover *popover;
@property(nonatomic,strong) NSSearchField *field;
@property(nonatomic,strong) NSScrollView *scroll;
@property(nonatomic,strong) SearchDocument *document;
@property(nonatomic,copy) NSArray<SearchRow *> *rows;
@property(nonatomic,strong) NSTextField *empty;
@property(nonatomic) NSInteger index;
@property(nonatomic,strong) SearchClose *close;
-(void)closeTab:(id)sender;
-(void)refresh;
-(void)refreshIcons;
-(void)show:(NSView *)anchor;
-(void)pick:(SearchRow *)row;
-(void)hoverRow:(SearchRow *)row;
@end
static NSTextField *searchLabel(NSString *value, CGFloat size, NSColor *color, BOOL medium) {
    NSTextField *label=[NSTextField labelWithString:value ?: @""];
    label.font=[NSFont systemFontOfSize:size weight:medium ? NSFontWeightMedium : NSFontWeightRegular];
    label.textColor=color;
    label.lineBreakMode=NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines=1;
    return label;
}
@implementation TabSearchController
-(void)clearContent {
    self.field.stringValue=@"";
    self.rows=nil; self.index=-1;
    self.field=nil; self.scroll=nil; self.document=nil; self.empty=nil; self.close=nil;
    [self.shell releaseTabSearch:self];
}
-(void)dismiss {
    NSPopover *popover=self.popover;
    self.popover=nil;
    popover.delegate=nil;
    [popover close];
    [self clearContent];
}
-(void)popoverDidClose:(NSNotification *)notification {
    if (notification.object!=self.popover) return;
    self.popover=nil;
    [self clearContent];
}
-(void)show:(NSView *)anchor {
    if (self.popover.shown) { [self dismiss]; return; }
    CGFloat width=MIN(360,MAX(180,NSWidth(self.shell.bounds)-20));
    CGFloat height=90+MIN(260,MAX(72,self.shell.tabs.count*48+8));
    NSViewController *vc=[NSViewController new];
    NSView *body=[[SearchBody alloc] initWithFrame:NSMakeRect(0,0,width,height)];
    vc.view=body;
    NSTextField *heading=searchLabel(@"Search tabs",15,ThemeColor(ThemePopupText),YES);
    heading.frame=NSMakeRect(16,height-35,width-32,22); [body addSubview:heading];
    self.field=[[CenteredSearchField alloc] initWithFrame:NSMakeRect(22,height-72,width-44,28)];
    self.field.bezeled=NO;
    self.field.drawsBackground=NO;
    self.field.textColor=ThemeColor(ThemePopupText);
    self.field.placeholderAttributedString=[[NSAttributedString alloc]
        initWithString:@"Search tabs by title or site"
        attributes:@{NSForegroundColorAttributeName:ThemeColor(ThemePopupSecondary),
                     NSFontAttributeName:[NSFont systemFontOfSize:13]}];
    self.field.font=[NSFont systemFontOfSize:13];
    self.field.delegate=self;
    self.field.sendsSearchStringImmediately=YES;
    self.field.autoresizingMask=NSViewWidthSizable;
    [body addSubview:self.field];
    self.scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(8,8,width-16,height-90)];
    self.scroll.hasVerticalScroller=YES;
    self.scroll.scrollerStyle=NSScrollerStyleOverlay;
    self.scroll.autohidesScrollers=YES;
    self.scroll.drawsBackground=NO;
    self.scroll.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    self.document=[[SearchDocument alloc] initWithFrame:NSMakeRect(0,0,width-16,260)];
    self.scroll.documentView=self.document; [body addSubview:self.scroll];
    self.empty=searchLabel(@"No matching tabs",13,ThemeColor(ThemePopupSecondary),NO);
    self.empty.alignment=NSTextAlignmentCenter;
    self.empty.frame=NSMakeRect(10,110,width-36,24);
    [self.document addSubview:self.empty];
    self.close=[[SearchClose alloc] initWithFrame:NSMakeRect(0,0,24,24)];
    self.close.bordered=NO; self.close.title=@""; self.close.toolTip=@"Close Tab";
    self.close.target=self; self.close.action=@selector(closeTab:);
    self.popover=[NSPopover new];
    // No fixed appearance: the popover follows its anchor's window, live.
    self.popover.behavior=NSPopoverBehaviorTransient;
    self.popover.delegate=self;
    self.popover.contentViewController=vc;
    self.popover.contentSize=body.bounds.size;
    [self refresh];
    [self.popover showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSRectEdgeMaxY];
    [self.popover.contentViewController.view.window makeFirstResponder:self.field];
}
-(void)refresh {
    if (!self.document) return;
    NSString *query=[self.field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSInteger place=self.index;
    BOOL closing=self.closeFocused;   // Rebuilding the rows drops the focus.
    NSString *previous=(self.index>=0 && self.index<(NSInteger)self.rows.count) ? self.rows[self.index].tabID : nil;
    for (NSView *v in self.document.subviews.copy) if (v!=self.empty) [v removeFromSuperview];
    NSMutableArray<SearchRow *> *rows=[NSMutableArray array];
    CGFloat width=NSWidth(self.scroll.contentView.bounds);
    for (NSArray *tab in self.shell.tabs) {
        if (tab.count<7) continue;
        NSURL *url=[NSURL URLWithString:tab[2]];
        NSString *host=url.isFileURL ? @"Local document" : (url.host ?: @"");
        NSString *title=hoverTitle(tab[1],host,url.isFileURL ? url.lastPathComponent : nil);
        if (query.length && [title rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location==NSNotFound &&
            [host rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location==NSNotFound) continue;
        SearchRow *row=[[SearchRow alloc] initWithFrame:NSMakeRect(0,rows.count*48,width,48)];
        row.bordered=NO; row.title=@""; row.target=self; row.action=@selector(pick:);
        row.tabID=tab[0]; row.accessibilityLabel=title;
        row.icon=[[NSImageView alloc] initWithFrame:NSMakeRect(12,14,20,20)];
        row.address=tab[2]; row.icon.image=ShellSiteIcon(row.address);
        row.icon.imageScaling=NSImageScaleProportionallyUpOrDown;
        [row addSubview:row.icon];
        row.caption=searchLabel(title,13,ThemeColor(ThemePopupText),YES);
        row.caption.frame=NSMakeRect(42,6,width-50,18);
        [row addSubview:row.caption];
        NSString *group=[(NSString *)tab[3] length] ? hoverTitle(tab[3],@"Tab group",nil) : nil;
        NSString *subtitle=host.length ? host : @"New Tab";
        if (group.length) subtitle=[NSString stringWithFormat:@"%@ · %@",subtitle,group];
        row.hostLabel=searchLabel(subtitle,11,ThemeColor(ThemePopupSecondary),NO);
        row.hostLabel.frame=NSMakeRect(42,25,width-50,16);
        [row addSubview:row.hostLabel];
        if ([tab[0] isEqual:self.shell.selected]) {
            row.check=[[NSImageView alloc] initWithFrame:NSMakeRect(width-24,17,14,14)];
            row.check.image=[NSImage imageWithSystemSymbolName:@"checkmark" accessibilityDescription:@"Active tab"];
            [row addSubview:row.check];
        }
        // A button hides its subviews from assistive apps, so offer Close here too.
        NSString *tabID=tab[0];
        __weak TabSearchController *weak=self;
        row.accessibilityCustomActions=@[[[NSAccessibilityCustomAction alloc] initWithName:@"Close Tab"
            handler:^BOOL{ [weak closeTabID:tabID]; return YES; }]];
        [self.document addSubview:row]; [rows addObject:row];
    }
    self.rows=rows;
    // Stay on the same tab. If it closed, the next one takes its place in the
    // list, or the new last one after closing the last, as in Chrome.
    self.index=MIN(MAX(place,0),(NSInteger)rows.count-1);
    if (previous) for (NSUInteger i=0;i<rows.count;i++) if ([rows[i].tabID isEqual:previous]) { self.index=i; break; }
    self.document.frame=NSMakeRect(0,0,width,MAX(NSHeight(self.scroll.contentView.bounds),rows.count*48));
    self.empty.hidden=rows.count!=0;
    [self updateSelection];
    if (closing) [self focusClose];
}
-(BOOL)closeFocused { return self.close.window && self.close.window.firstResponder==self.close; }
-(void)focusClose { [self.field.window makeFirstResponder:self.close.superview ? self.close : self.field]; }
-(void)updateSelection {
    BOOL closing=self.closeFocused;   // Moving the button to another row does too.
    if (!self.rows.count) [self.close removeFromSuperview];
    for (NSUInteger i=0;i<self.rows.count;i++) {
        SearchRow *row=self.rows[i];
        row.highlightedRow=(NSInteger)i==self.index;
        [row place:row.highlightedRow ? self.close : nil];
        if (row.highlightedRow) self.close.accessibilityLabel=[@"Close Tab " stringByAppendingString:row.accessibilityLabel ?: @""];
        [row setNeedsDisplay:YES];
    }
    if (self.index>=0 && self.index<(NSInteger)self.rows.count)
        [self.document scrollRectToVisible:self.rows[self.index].frame];
    // After a close the next row's button can already be under a still pointer.
    NSWindow *window=self.close.window;
    self.close.hovered=window && NSPointInRect([self.close convertPoint:window.mouseLocationOutsideOfEventStream fromView:nil],self.close.bounds);
    if (closing && !self.closeFocused) [self focusClose];
}
-(void)controlTextDidChange:(NSNotification *)note {
    self.index=-1; self.rows=nil;
    [self refresh];
}
-(BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (command==@selector(insertTab:) && self.close.superview) { [self focusClose]; return YES; }
    if (command==@selector(insertNewline:)) {
        if (self.index>=0 && self.index<(NSInteger)self.rows.count) [self pick:self.rows[self.index]];
        return YES;
    }
    return [self listCommand:command];
}
// Keys that work the same in the search field and on the close button.
-(BOOL)listCommand:(SEL)command {
    if (command==@selector(cancelOperation:)) { [self dismiss]; return YES; }
    if (command==@selector(moveDown:) || command==@selector(moveUp:)) {
        if (self.rows.count) {
            NSInteger count=self.rows.count;
            self.index=(self.index+(command==@selector(moveDown:) ? 1 : count-1)+count)%count;
            [self updateSelection];
        }
        return YES;
    }
    return NO;
}
-(BOOL)closeCommand:(SEL)command {
    if (command!=@selector(insertTab:) && command!=@selector(insertBacktab:)) return [self listCommand:command];
    [self.field.window makeFirstResponder:self.field];
    return YES;
}
-(void)closeTab:(id)sender {
    if (self.index>=0 && self.index<(NSInteger)self.rows.count) [self closeTabID:self.rows[self.index].tabID];
}
// The snapshot that follows refreshes the list. A tab the browser keeps open
// therefore stays listed.
-(void)closeTabID:(NSString *)tabID {
    ShellView *shell=self.shell;
    BOOL open=NO;
    for (NSArray *tab in shell.tabs) if ([tab[0] isEqual:tabID]) open=YES;
    if (!open) { [self refresh]; return; }
    // Closing the only tab closes the window under the popover.
    if (shell.tabs.count==1) [self dismiss];
    emit(@[@"close",shell.wid,tabID]);
}
-(void)hoverRow:(SearchRow *)row {
    NSUInteger i=[self.rows indexOfObjectIdenticalTo:row];
    if (i!=NSNotFound && self.index!=(NSInteger)i) { self.index=i; [self updateSelection]; }
}
-(void)refreshIcons {
    for (SearchRow *row in self.rows) row.icon.image=ShellSiteIcon(row.address);
}
-(void)pick:(SearchRow *)row {
    for (NSArray *tab in self.shell.tabs) if ([tab[0] isEqual:row.tabID]) {
        [self dismiss];
        self.shell.stripFocus=YES; self.shell.focusedGroup=nil;
        [self.shell.window makeFirstResponder:self.shell];
        emit(@[@"select",self.shell.wid,row.tabID]);
        return;
    }
    [self refresh];
}
@end
