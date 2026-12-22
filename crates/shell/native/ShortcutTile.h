// Shortcut tiles draw locally and keep their menu separate from the open action.
@interface ShortcutTile : NSButton
@property(nonatomic,copy) NSString *shortcutName;
@property(nonatomic,copy) NSDictionary *shortcutItem;
@property(nonatomic) BOOL addTile, hovered;
@property(nonatomic,strong) NSButton *menuButton;
@end
@implementation ShortcutTile
-(BOOL)isFlipped { return YES; }
-(void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas.copy) if (area.owner==self) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
-(void)mouseEntered:(NSEvent *)event { self.hovered=YES; [self setNeedsDisplay:YES]; self.menuButton.alphaValue=1; }
-(void)mouseExited:(NSEvent *)event { self.hovered=NO; [self setNeedsDisplay:YES]; self.menuButton.alphaValue=self.menuButton ? 0.55 : 0; }
-(void)drawRect:(NSRect)dirty {
    CGFloat w=NSWidth(self.bounds);
    if (self.hovered || self.highlighted || self.window.firstResponder==self) {
        [ThemeColor(ThemeTileHover) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,3,2) xRadius:10 yRadius:10] fill];
    }
    [ThemeColor(ThemeTile) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(w/2-24,6,48,48)] fill];
    NSString *mark=self.addTile ? @"+" : (self.shortcutName.length ? [[self.shortcutName substringWithRange:[self.shortcutName rangeOfComposedCharacterSequenceAtIndex:0]] uppercaseString] : @"•");
    NSDictionary *icon=@{NSFontAttributeName:[NSFont systemFontOfSize:self.addTile ? 25 : 20 weight:NSFontWeightMedium],NSForegroundColorAttributeName:ThemeColor(ThemeTitleActive)};
    NSSize size=[mark sizeWithAttributes:icon];
    [mark drawAtPoint:NSMakePoint((w-size.width)/2,30-size.height/2) withAttributes:icon];
    NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
    style.alignment=NSTextAlignmentCenter; style.lineBreakMode=NSLineBreakByTruncatingTail;
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:ThemeColor(ThemeTitleActive),NSParagraphStyleAttributeName:style};
    [(self.addTile ? @"Add shortcut" : self.shortcutName ?: @"") drawWithRect:NSMakeRect(4,63,w-8,20)
        options:NSStringDrawingTruncatesLastVisibleLine attributes:attrs];
}
@end
@interface ShortcutDocument : NSView
@end
@implementation ShortcutDocument
-(BOOL)isFlipped { return YES; }
@end
