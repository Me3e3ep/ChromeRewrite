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
    [shade(42,43,46) setFill]; NSRectFill(rect);
    NSRect pill=NSMakeRect(14,NSHeight(self.bounds)-75,NSWidth(self.bounds)-28,34);
    [[shade(57,59,63) colorWithAlphaComponent:1] setFill];
    NSBezierPath *path=[NSBezierPath bezierPathWithRoundedRect:pill xRadius:17 yRadius:17];
    [path fill];
    [shade(110,116,124) setStroke]; path.lineWidth=1; [path stroke];
}
@end
@interface SearchDocument : NSView
@end
@implementation SearchDocument
-(BOOL)isFlipped { return YES; }
@end

@protocol SearchRowHover
-(void)hoverRow:(id)row;
@end
@interface SearchRow : NSButton
@property(nonatomic,copy) NSString *tabID;
@property(nonatomic) BOOL highlightedRow;
@property(nonatomic,strong) NSImageView *icon;
@property(nonatomic,strong) NSTextField *caption, *hostLabel;
@property(nonatomic,strong) NSImageView *check;
@end
@implementation SearchRow
-(BOOL)isFlipped { return YES; }
-(NSView *)hitTest:(NSPoint)point {
    NSPoint local=[self convertPoint:point fromView:self.superview];
    return NSPointInRect(local,self.bounds) ? self : nil;
}
-(void)drawRect:(NSRect)rect {
    if (self.highlightedRow) {
        [[NSColor colorWithWhite:0.29 alpha:1] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,3,1) xRadius:7 yRadius:7] fill];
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
-(void)refresh;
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
    self.field=nil; self.scroll=nil; self.document=nil; self.empty=nil;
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
    body.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    vc.view=body;
    NSTextField *heading=searchLabel(@"Search tabs",15,NSColor.labelColor,YES);
    heading.frame=NSMakeRect(16,height-35,width-32,22); [body addSubview:heading];
    self.field=[[CenteredSearchField alloc] initWithFrame:NSMakeRect(22,height-72,width-44,28)];
    self.field.appearance=body.appearance;
    self.field.bezeled=NO;
    self.field.drawsBackground=NO;
    self.field.textColor=NSColor.whiteColor;
    self.field.placeholderAttributedString=[[NSAttributedString alloc]
        initWithString:@"Search tabs by title or site"
        attributes:@{NSForegroundColorAttributeName:shade(180,185,193),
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
    self.empty=searchLabel(@"No matching tabs",13,NSColor.secondaryLabelColor,NO);
    self.empty.alignment=NSTextAlignmentCenter;
    self.empty.frame=NSMakeRect(10,110,width-36,24);
    [self.document addSubview:self.empty];
    self.popover=[NSPopover new];
    self.popover.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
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
        row.icon.image=siteIcon(url) ?: [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:nil];
        row.icon.imageScaling=NSImageScaleProportionallyUpOrDown;
        [row addSubview:row.icon];
        CGFloat right=[tab[0] isEqual:self.shell.selected] ? 30 : 8;
        row.caption=searchLabel(title,13,NSColor.labelColor,YES);
        row.caption.frame=NSMakeRect(42,6,MAX(20,width-42-right),18);
        [row addSubview:row.caption];
        NSString *group=[(NSString *)tab[3] length] ? hoverTitle(tab[3],@"Tab group",nil) : nil;
        NSString *subtitle=host.length ? host : @"New Tab";
        if (group.length) subtitle=[NSString stringWithFormat:@"%@ · %@",subtitle,group];
        row.hostLabel=searchLabel(subtitle,11,NSColor.secondaryLabelColor,NO);
        row.hostLabel.frame=NSMakeRect(42,25,MAX(20,width-42-right),16);
        [row addSubview:row.hostLabel];
        if ([tab[0] isEqual:self.shell.selected]) {
            row.check=[[NSImageView alloc] initWithFrame:NSMakeRect(width-24,17,14,14)];
            row.check.image=[NSImage imageWithSystemSymbolName:@"checkmark" accessibilityDescription:@"Active tab"];
            [row addSubview:row.check];
        }
        [self.document addSubview:row]; [rows addObject:row];
    }
    self.rows=rows;
    self.index=rows.count ? 0 : -1;
    if (previous) for (NSUInteger i=0;i<rows.count;i++) if ([rows[i].tabID isEqual:previous]) { self.index=i; break; }
    self.document.frame=NSMakeRect(0,0,width,MAX(NSHeight(self.scroll.contentView.bounds),rows.count*48));
    self.empty.hidden=rows.count!=0;
    [self updateSelection];
}
-(void)updateSelection {
    for (NSUInteger i=0;i<self.rows.count;i++) {
        self.rows[i].highlightedRow=(NSInteger)i==self.index;
        [self.rows[i] setNeedsDisplay:YES];
    }
    if (self.index>=0 && self.index<(NSInteger)self.rows.count)
        [self.document scrollRectToVisible:self.rows[self.index].frame];
}
-(void)controlTextDidChange:(NSNotification *)note {
    self.index=-1; self.rows=nil;
    [self refresh];
}
-(BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (command==@selector(cancelOperation:)) { [self dismiss]; return YES; }
    if (command==@selector(moveDown:) || command==@selector(moveUp:)) {
        if (self.rows.count) {
            NSInteger count=self.rows.count;
            self.index=(self.index+(command==@selector(moveDown:) ? 1 : count-1)+count)%count;
            [self updateSelection];
        }
        return YES;
    }
    if (command==@selector(insertNewline:)) {
        if (self.index>=0 && self.index<(NSInteger)self.rows.count) [self pick:self.rows[self.index]];
        return YES;
    }
    return NO;
}
-(void)hoverRow:(SearchRow *)row {
    NSUInteger i=[self.rows indexOfObjectIdenticalTo:row];
    if (i!=NSNotFound && self.index!=(NSInteger)i) { self.index=i; [self updateSelection]; }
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
