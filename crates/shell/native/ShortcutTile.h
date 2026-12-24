// Shortcut tiles draw locally and keep their menu separate from the open action.
// Chrome's tile is 112 points square with a 48-point icon 16 points down. A view
// that draws keeps a bitmap of its whole bounds, 196 KB for a tile this size on a
// Retina display, so only the icon and the name draw. The layer fills the hover.
#import "NewTabLook.h"
static const CGFloat ShortcutTileSize=112;
// The search box widens in steps with the page, as Chrome's does.
static CGFloat ShellSearchBoxWidth(CGFloat page) {
    CGFloat width=page>=900 ? 746 : page>=672 ? 561 : page>=560 ? 449 : 337;
    return MIN(width,MAX(80,page-48));
}
@interface ShortcutTile : NSButton
@property(nonatomic,copy) NSString *shortcutName;
@property(nonatomic,copy) NSDictionary *shortcutItem;
// A built-in shortcut's icon, with its own circle.
@property(nonatomic,strong) NSImage *icon;
@property(nonatomic) BOOL addTile, hovered;
@property(nonatomic,strong) NSButton *menuButton;
@end
@interface ShortcutTilePart : NSView
@property(nonatomic,weak) ShortcutTile *tile;
@property(nonatomic) BOOL label;
@end
@implementation ShortcutTilePart
-(BOOL)isFlipped { return YES; }
-(NSView *)hitTest:(NSPoint)point { return nil; }
-(BOOL)isAccessibilityElement { return NO; }
-(void)drawRect:(NSRect)dirty {
    ShortcutTile *tile=self.tile;
    NSString *name=tile.shortcutName ?: @"";
    CGFloat w=NSWidth(self.bounds);
    if (self.label) {
        NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
        style.alignment=NSTextAlignmentCenter; style.lineBreakMode=NSLineBreakByTruncatingTail;
        [name drawWithRect:self.bounds options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingTruncatesLastVisibleLine
            attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:ThemeColor(ThemeNewTabLabel),NSParagraphStyleAttributeName:style}];
        return;
    }
    if (tile.icon) {
        [tile.icon drawInRect:NSMakeRect(0,0,tile.icon.size.width,tile.icon.size.height) fromRect:NSZeroRect
            operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        return;
    }
    [ThemeColor(ThemeTile) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:self.bounds] fill];
    if (tile.addTile) {
        [ThemeColor(ThemeNewTabAdd) setFill];
        NSRectFill(NSMakeRect(w/2-7,23,14,2)); NSRectFill(NSMakeRect(w/2-1,17,2,14));
        return;
    }
    NSString *mark=name.length ? [[name substringWithRange:[name rangeOfComposedCharacterSequenceAtIndex:0]] uppercaseString] : @"•";
    NSDictionary *style=@{NSFontAttributeName:[NSFont systemFontOfSize:20 weight:NSFontWeightMedium],NSForegroundColorAttributeName:ThemeColor(ThemeNewTabLabel)};
    NSSize size=[mark sizeWithAttributes:style];
    [mark drawAtPoint:NSMakePoint((w-size.width)/2,24-size.height/2) withAttributes:style];
}
@end
@implementation ShortcutTile {
    ShortcutTilePart *_iconPart, *_namePart;
}
-(instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.bordered=NO; self.title=@""; self.wantsLayer=YES; self.layer.cornerRadius=4;
        _iconPart=[ShortcutTilePart new]; _iconPart.tile=self; [self addSubview:_iconPart];
        _namePart=[ShortcutTilePart new]; _namePart.tile=self; _namePart.label=YES; [self addSubview:_namePart];
    }
    return self;
}
-(BOOL)isFlipped { return YES; }
-(BOOL)wantsUpdateLayer { return YES; }
-(void)updateLayer {
    BOOL focused=self.window.firstResponder==self;
    self.layer.backgroundColor=self.hovered || self.highlighted ? ThemeCGColor(ThemeTileHover,self) : NULL;
    self.layer.borderWidth=focused ? 2 : 0;
    self.layer.borderColor=focused ? ThemeCGColor(ThemeFocusRing,self) : NULL;
}
-(NSFocusRingType)focusRingType { return NSFocusRingTypeNone; }
-(BOOL)becomeFirstResponder { self.needsDisplay=YES; return [super becomeFirstResponder]; }
-(BOOL)resignFirstResponder { self.needsDisplay=YES; return [super resignFirstResponder]; }
-(void)layout {
    [super layout];
    CGFloat w=NSWidth(self.bounds);
    _iconPart.frame=NSMakeRect(round(w/2)-24,16,48,48);
    _namePart.frame=NSMakeRect(8,80,MAX(1,w-16),17);
}
-(void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas.copy) if (area.owner==self) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
-(void)mouseEntered:(NSEvent *)event { self.hovered=YES; [self setNeedsDisplay:YES]; self.menuButton.alphaValue=1; }
-(void)mouseExited:(NSEvent *)event { self.hovered=NO; [self setNeedsDisplay:YES]; self.menuButton.alphaValue=self.window.firstResponder==self.menuButton ? 1 : 0; }
@end
// A tile's menu button shows with the pointer over the tile or keyboard focus on
// the button. It stays in the accessibility tree while transparent.
@interface ShortcutMenuButton : NewTabButton
@end
@implementation ShortcutMenuButton
-(BOOL)becomeFirstResponder { self.alphaValue=1; return [super becomeFirstResponder]; }
-(BOOL)resignFirstResponder {
    self.alphaValue=((ShortcutTile *)self.superview).hovered ? 1 : 0;
    return [super resignFirstResponder];
}
@end
@interface ShortcutDocument : NSView
@end
@implementation ShortcutDocument
-(BOOL)isFlipped { return YES; }
@end
