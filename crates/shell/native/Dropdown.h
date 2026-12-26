// Custom presentation of the shell's menu models. Keep action targets and
// represented tab IDs on the original items, including duplicate titles.
// Template symbols drawn directly into a custom button receive no automatic tint.
static NSImage *dropdownIcon(NSString *name) {
    NSImage *symbol=[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    NSImage *icon=[NSImage imageWithSize:NSMakeSize(16,16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [symbol drawInRect:rect];
        [ThemeColor(ThemeMenuIcon) setFill];
        NSRectFillUsingOperation(rect,NSCompositingOperationSourceIn);
        return YES;
    }];
    icon.cacheMode=NSImageCacheNever;
    return icon;
}
@interface DropdownAnchor : NSButton
@property(nonatomic) BOOL hovered, menuOpen;
@end
@implementation DropdownAnchor
-(instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
    }
    return self;
}
-(void)mouseEntered:(NSEvent *)event { self.hovered=YES; self.needsDisplay=YES; }
-(void)mouseExited:(NSEvent *)event { self.hovered=NO; self.needsDisplay=YES; }
-(void)drawRect:(NSRect)dirty {
    if (self.hovered || self.menuOpen || self.highlighted) {
        [ThemeColor(ThemeAnchorHover) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMidX(self.bounds)-14,NSMidY(self.bounds)-14,28,28)] fill];
    }
    [super drawRect:dirty];
}
@end

@class ToolbarDropdown;
@interface DropdownRow : NSButton
@property(nonatomic,strong) NSMenuItem *item;
@property(nonatomic,copy) NSString *shortcut;
@property(nonatomic,weak) ToolbarDropdown *dropdown;
// Where the ✓ of a checked item goes: in the icon column, or before the
// shortcut when the item has an icon. Empty when unchecked.
-(NSRect)checkRect;
@end

@interface DropdownDocument : NSView
@end
@implementation DropdownDocument
-(BOOL)isFlipped { return YES; }
@end

@interface ToolbarDropdown : NSScrollView
@property(nonatomic,strong) NSMenu *root;
@property(nonatomic,strong) NSMenu *page;
@property(nonatomic,weak) DropdownAnchor *anchor;
@property(nonatomic,strong) NSArray<DropdownRow *> *rows;
@property(nonatomic,weak) DropdownRow *highlight;
@property(nonatomic) BOOL keyboardSelection, pointerInside;
@property(nonatomic) NSPoint pointerLocation;
-(BOOL)handleKey:(NSEvent *)event;
-(void)show:(NSMenu *)page;
@end

@implementation DropdownRow
-(NSDictionary *)textStyle {
    NSColor *ink=ThemeColor(self.item.enabled ? ThemeMenuText : ThemeIconDisabled);
    return @{NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:ink};
}
-(CGFloat)shortcutLeft {
    CGFloat right=NSWidth(self.bounds)-20;
    if (self.shortcut.length) right-=ceil([self.shortcut sizeWithAttributes:self.textStyle].width)+9;
    return right;
}
-(NSRect)checkRect {
    if (self.item.state!=NSControlStateValueOn) return NSZeroRect;
    NSSize size=[@"✓" sizeWithAttributes:self.textStyle];
    CGFloat center=NSMidY(self.bounds);
    CGFloat x=self.item.image ? self.shortcutLeft-ceil(size.width) : 22;
    return NSMakeRect(x,center-8,ceil(size.width),ceil(size.height));
}
-(void)drawRect:(NSRect)dirty {
    // A row that embeds controls (the zoom row) highlights only its controls.
    if (self.enabled && !self.item.view && (self.dropdown.highlight==self || self.highlighted)) {
        [ThemeColor(self.highlighted ? ThemeAnchorHover : ThemeMenuHover) setFill];
        NSRectFillUsingOperation(self.bounds,NSCompositingOperationSourceOver);
        if (self.dropdown.keyboardSelection && self.dropdown.highlight==self) {
            [ThemeColor(ThemeFocusRing) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(3,5,3,NSHeight(self.bounds)-10)
                xRadius:1.5 yRadius:1.5] fill];
        }
    }
    CGFloat center=NSMidY(self.bounds);
    NSDictionary *style=self.textStyle;
    if (self.item.image) {
        CGFloat size=self.item.submenu ? 13 : 16;
        [self.item.image drawInRect:NSMakeRect(28-size/2,center-size/2,size,size)];
    }
    CGFloat right=self.shortcutLeft;
    if (self.shortcut.length) [self.shortcut drawAtPoint:NSMakePoint(right+9,center-8) withAttributes:style];
    NSRect check=self.checkRect;
    if (!NSIsEmptyRect(check)) {
        [@"✓" drawAtPoint:check.origin withAttributes:style];
        if (self.item.image) right=NSMinX(check)-9;
    }
    NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];
    paragraph.lineBreakMode=NSLineBreakByTruncatingTail;
    NSMutableDictionary *label=style.mutableCopy;
    label[NSParagraphStyleAttributeName]=paragraph;
    [self.title drawInRect:NSMakeRect(48,center-8,MAX(0,right-48),17) withAttributes:label];
}
@end

@implementation ToolbarDropdown
// NSScrollView resets its layer border from borderType when it redraws, as it
// does after an appearance change, so the hairline is restored each time.
-(void)applyEdge {
    if (!self.layer) return;
    self.layer.borderWidth=1;
    self.layer.borderColor=ThemeCGColor(ThemePopupEdge,self);
}
-(void)updateLayer { [super updateLayer]; [self applyEdge]; }
-(void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self applyEdge];
    for (DropdownRow *row in self.rows) row.needsDisplay=YES;
}
-(void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    self.anchor.menuOpen=self.superview!=nil;
    self.anchor.needsDisplay=YES;
}
// Track the viewport once. Scrolling changes the row under a stationary
// pointer without a mouse move, and keyboard reveals must not steal focus.
-(void)refreshHover {
    if (!self.pointerInside || self.keyboardSelection || !self.superview) return;
    NSView *hit=[self hitTest:[self.superview convertPoint:self.pointerLocation fromView:nil]];
    DropdownRow *row=[hit isKindOfClass:DropdownRow.class] ? (DropdownRow *)hit : nil;
    self.highlight=row.enabled && !row.item.view ? row : nil;
}
-(void)mouseMoved:(NSEvent *)event {
    if (self.keyboardSelection && self.pointerInside && NSEqualPoints(self.pointerLocation,event.locationInWindow)) return;
    self.pointerInside=YES;
    self.pointerLocation=event.locationInWindow;
    if (self.keyboardSelection) self.highlight.needsDisplay=YES;
    self.keyboardSelection=NO;
    [self refreshHover];
}
-(void)mouseEntered:(NSEvent *)event {
    if (!self.keyboardSelection) [self mouseMoved:event];
}
-(void)mouseExited:(NSEvent *)event {
    self.pointerInside=NO;
    if (!self.keyboardSelection) self.highlight=nil;
}
-(void)reflectScrolledClipView:(NSClipView *)clip {
    [super reflectScrolledClipView:clip];
    if (clip==self.contentView) [self refreshHover];
}
-(void)scrollWheel:(NSEvent *)event {
    self.keyboardSelection=NO;
    self.highlight=nil;
    self.pointerInside=YES;
    self.pointerLocation=event.locationInWindow;
    [super scrollWheel:event];
    [self refreshHover];
}
-(void)setHighlight:(DropdownRow *)row {
    if (_highlight==row) return;
    [_highlight setNeedsDisplay:YES];
    _highlight=row;
    [row setNeedsDisplay:YES];
}
-(void)show:(NSMenu *)page {
    NSMenu *previous=self.page;
    self.page=page;
    self.highlight=nil;
    NSMutableArray *items=page.itemArray.mutableCopy;
    if (page!=self.root) {
        NSMenuItem *back=[[NSMenuItem alloc] initWithTitle:[@"‹  " stringByAppendingString:page.title] action:nil keyEquivalent:@""];
        [items insertObject:NSMenuItem.separatorItem atIndex:0];
        [items insertObject:back atIndex:0];
    }
    NSView *parent=self.superview;
    NSRect anchor=[self.anchor convertRect:self.anchor.bounds toView:parent];
    CGFloat width=MIN(self.anchor.tag==35 ? 241 : 265,NSWidth(parent.bounds)-12);
    CGFloat top=NSMinY(anchor)-1;
    CGFloat x=self.anchor.tag==35 ? NSMinX(anchor) : NSMaxX(anchor)-width;
    x=MAX(6,MIN(NSWidth(parent.bounds)-width-6,x));
    DropdownDocument *doc=[DropdownDocument new];
    CGFloat y=6;
    NSMutableArray *rows=[NSMutableArray array];
    for (NSMenuItem *item in items) {
        if (item.separatorItem) {
            ThemeFillView *line=[[ThemeFillView alloc] initWithFrame:NSMakeRect(0,y+5,width,1)];
            line.wantsLayer=YES; line.fill=ThemeMenuSeparator;
            [doc addSubview:line]; y+=14;
            continue;
        }
        CGFloat height=self.anchor.tag==35 && !rows.count ? 38 : 28;
        DropdownRow *row=[[DropdownRow alloc] initWithFrame:NSMakeRect(0,y,width,height)];
        row.bordered=NO; row.refusesFirstResponder=YES; row.dropdown=self;
        row.title=item.title; row.item=item; row.target=self; row.action=@selector(activate:);
        row.shortcut=item.toolTip;
        row.accessibilityLabel=row.title;
        // Items the menu model disabled stay visible but do nothing, as in Chrome.
        row.enabled=item.enabled;
        if (item.view) {
            item.view.frame=row.bounds;
            item.view.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
            [row addSubview:item.view];
        }
        if ([row.title sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13]}].width>width-68)
            row.toolTip=row.title;
        [doc addSubview:row]; [rows addObject:row]; y+=height;
    }
    self.rows=rows;
    CGFloat height=MIN(y+11,MAX(0,top-6));
    self.frame=NSMakeRect(x,top-height,width,height);
    doc.frame=NSMakeRect(0,0,width,y+11);
    self.documentView=doc;
    [doc scrollPoint:NSZeroPoint];
    if (!previous) {
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingMouseEnteredAndExited|NSTrackingMouseMoved|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect
            owner:self userInfo:nil]];
        // Animate only the initial paint. The final frame and all targets are
        // already in place, including during the first click or key event.
        if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion && self.window.visible) {
            self.alphaValue=0.86;
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
                context.duration=0.09;
                self.animator.alphaValue=1;
            } completionHandler:nil];
        }
    }
    // Return to the exact group, including duplicate names and scrolled lists.
    if (page==self.root && previous && previous!=page) {
        for (DropdownRow *row in rows) {
            if (row.item.submenu!=previous) continue;
            self.highlight=row;
            [row scrollRectToVisible:row.bounds];
            break;
        }
    }
}
-(void)activate:(DropdownRow *)row {
    if (row.item.view || !row.item.enabled) return;
    if (row.item.submenu) { [self show:row.item.submenu]; return; }
    if (!row.item.action) { [self show:self.root]; return; }
    NSMenuItem *item=row.item;
    [self removeFromSuperview];
    [NSApp sendAction:item.action to:item.target from:item];
}
-(BOOL)handleKey:(NSEvent *)event {
    self.keyboardSelection=YES;
    NSInteger count=self.rows.count;
    NSInteger index=self.highlight ? [self.rows indexOfObject:self.highlight] : -1;
    switch (event.keyCode) {
        case 53: [self removeFromSuperview]; return YES;
        case 123: if (self.page!=self.root) [self show:self.root]; return YES;
        case 124: if (self.highlight.item.submenu) [self activate:self.highlight]; return YES;
        case 36: case 76: case 49:
            if (self.highlight) [self activate:self.highlight];
            return YES;
        case 125: case 126: case 48: {
            BOOL up=event.keyCode==126 || (event.keyCode==48 && (event.modifierFlags & NSEventModifierFlagShift));
            if (up && index<0) index=0;
            for (NSInteger i=0;i<count;i++) {
                index=(index+count+(up ? -1 : 1))%count;
                DropdownRow *row=self.rows[index];
                if (!row.enabled || row.item.view) continue;
                self.highlight=row;
                [row scrollRectToVisible:row.bounds];
                break;
            }
            return YES;
        }
        default: [self removeFromSuperview]; return NO;
    }
}
@end
