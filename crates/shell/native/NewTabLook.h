// Drawing for the new tab page: the Google wordmark, the search box and the
// small round buttons. Only the wordmark, the magnifier and button images keep
// a bitmap, each no larger than itself. The page and the box are plain layers.
//
// Sizes, colors and states were measured on 2026-12-23 in Chrome 159.0.8154.113
// for macOS, signed out, with a temporary profile.
#ifndef SHELL_NEW_TAB_LOOK_H
#define SHELL_NEW_TAB_LOOK_H
#import "Theme.h"

// Google's 2026 wordmark, 270 by 82 points, as this version of Chrome shows it:
// chrome://resources/cr_components/searchbox/icons/google_logo_26/google_logo.svg
// Google and the Google logo are trademarks of Google LLC.
static const CGFloat WordmarkWidth=270, WordmarkHeight=82;
// Generated from the SVG named above. x right, y down, in a 270 by 82 box.
static const float wordmark0[]={
    15.429f, 59.129f, 20.232f, 61.954f, 25.545f, 63.396f, 31.366f, 63.452f, 37.243f, 63.509f, 42.428f, 62.294f,
    46.922f, 59.807f, 51.443f, 57.32f, 54.932f, 53.802f, 57.391f, 49.253f, 59.849f, 44.675f, 61.078f, 39.419f,
    61.078f, 33.485f, 61.078f, 31.959f, 60.937f, 30.264f, 60.655f, 28.399f, 31.239f, 28.399f, 31.239f, 37.173f,
    51.881f, 37.173f, 51.513f, 40.931f, 50.425f, 44.124f, 48.617f, 46.752f, 46.809f, 49.38f, 44.435f, 51.358f,
    41.496f, 52.686f, 38.586f, 53.986f, 35.279f, 54.636f, 31.578f, 54.636f, 27.424f, 54.636f, 23.68f, 53.661f,
    20.345f, 51.711f, 17.011f, 49.761f, 14.383f, 47.049f, 12.461f, 43.573f, 10.54f, 40.069f, 9.579f, 36.099f,
    9.579f, 31.663f, 9.579f, 27.113f, 10.54f, 23.115f, 12.461f, 19.667f, 14.411f, 16.192f, 17.053f, 13.521f,
    20.388f, 11.656f, 23.722f, 9.791f, 27.452f, 8.859f, 31.578f, 8.859f, 34.827f, 8.859f, 37.71f, 9.396f,
    40.224f, 10.469f, 42.768f, 11.543f, 45.24f, 13.309f, 47.642f, 15.768f, 53.788f, 9.325f, 51.104f, 6.16f,
    47.854f, 3.815f, 44.039f, 2.289f, 40.224f, 0.763f, 36.028f, 0, 31.451f, 0, 25.573f, 0, 20.232f, 1.385f,
    15.429f, 4.154f, 10.625f, 6.895f, 6.852f, 10.667f, 4.111f, 15.471f, 1.37f, 20.275f, 0, 25.63f, 0, 31.535f,
    0, 37.356f, 1.37f, 42.697f, 4.111f, 47.557f, 6.881f, 52.418f, 10.653f, 56.275f, 15.429f, 59.129f,};
static const float wordmark1[]={
    88.332f, 17.251f, 92.656f, 17.251f, 96.541f, 18.226f, 99.989f, 20.176f, 103.464f, 22.125f, 106.191f,
    24.852f, 108.169f, 28.356f, 110.147f, 31.86f, 111.137f, 35.83f, 111.137f, 40.267f, 111.137f, 44.675f,
    110.162f, 48.646f, 108.212f, 52.178f, 106.262f, 55.71f, 103.549f, 58.479f, 100.074f, 60.485f, 96.626f,
    62.463f, 92.712f, 63.452f, 88.332f, 63.452f, 83.981f, 63.452f, 80.068f, 62.449f, 76.592f, 60.442f, 73.145f,
    58.436f, 70.446f, 55.681f, 68.496f, 52.178f, 66.575f, 48.646f, 65.614f, 44.675f, 65.614f, 40.267f, 65.614f,
    35.746f, 66.603f, 31.747f, 68.58f, 28.271f, 70.587f, 24.768f, 73.314f, 22.055f, 76.761f, 20.134f, 80.208f,
    18.212f, 84.066f, 17.251f, 88.332f, 17.251f, 88.333f, 25.305f, 85.847f, 25.305f, 83.557f, 25.94f, 81.466f,
    27.212f, 79.375f, 28.483f, 77.709f, 30.264f, 76.465f, 32.553f, 75.25f, 34.813f, 74.642f, 37.385f, 74.642f,
    40.267f, 74.642f, 43.036f, 75.207f, 45.579f, 76.337f, 47.897f, 77.496f, 50.185f, 79.107f, 52.008f, 81.169f,
    53.364f, 83.26f, 54.721f, 85.649f, 55.398f, 88.333f, 55.398f, 91.018f, 55.398f, 93.391f, 54.734f, 95.453f,
    53.406f, 97.544f, 52.05f, 99.155f, 50.227f, 100.285f, 47.938f, 101.444f, 45.621f, 102.024f, 43.064f,
    102.024f, 40.267f, 102.024f, 37.498f, 101.444f, 34.983f, 100.285f, 32.723f, 99.155f, 30.434f, 97.544f,
    28.625f, 95.453f, 27.297f, 93.362f, 25.969f, 90.989f, 25.305f, 88.333f, 25.305f,};
static const float wordmark2[]={
    137.628f, 63.452f, 133.276f, 63.452f, 129.363f, 62.449f, 125.887f, 60.443f, 122.439f, 58.436f, 119.741f,
    55.681f, 117.791f, 52.177f, 115.87f, 48.645f, 114.909f, 44.675f, 114.909f, 40.267f, 114.909f, 35.745f,
    115.898f, 31.747f, 117.876f, 28.271f, 119.882f, 24.767f, 122.609f, 22.055f, 126.056f, 20.133f, 129.504f,
    18.212f, 133.361f, 17.251f, 137.628f, 17.251f, 141.951f, 17.251f, 145.837f, 18.226f, 149.284f, 20.176f,
    152.76f, 22.125f, 155.487f, 24.852f, 157.465f, 28.356f, 159.443f, 31.86f, 160.432f, 35.83f, 160.432f,
    40.267f, 160.432f, 44.675f, 159.457f, 48.645f, 157.507f, 52.177f, 155.557f, 55.709f, 152.844f, 58.479f,
    149.369f, 60.485f, 145.921f, 62.463f, 142.008f, 63.452f, 137.628f, 63.452f, 137.628f, 55.398f, 140.312f,
    55.398f, 142.686f, 54.734f, 144.749f, 53.406f, 146.84f, 52.05f, 148.45f, 50.227f, 149.581f, 47.939f,
    150.739f, 45.621f, 151.319f, 43.064f, 151.319f, 40.267f, 151.319f, 37.497f, 150.739f, 34.983f, 149.581f,
    32.722f, 148.45f, 30.433f, 146.84f, 28.625f, 144.749f, 27.297f, 142.658f, 25.968f, 140.284f, 25.304f,
    137.628f, 25.304f, 135.141f, 25.304f, 132.852f, 25.94f, 130.761f, 27.212f, 128.67f, 28.483f, 127.003f,
    30.264f, 125.76f, 32.552f, 124.545f, 34.813f, 123.937f, 37.384f, 123.937f, 40.267f, 123.937f, 43.036f,
    124.502f, 45.579f, 125.633f, 47.896f, 126.791f, 50.185f, 128.402f, 52.008f, 130.465f, 53.364f, 132.556f,
    54.72f, 134.943f, 55.398f, 137.628f, 55.398f,};
static const float wordmark3[]={
    184.338f, 17.505f, 187.276f, 17.505f, 189.975f, 18.085f, 192.433f, 19.244f, 194.892f, 20.402f, 196.813f,
    22.055f, 198.198f, 24.203f, 198.367f, 24.203f, 198.367f, 18.82f, 207.183f, 18.82f, 207.183f, 57.052f,
    207.183f, 73.498f, 200.006f, 81.721f, 185.651f, 81.721f, 180.791f, 81.721f, 176.779f, 80.704f, 173.614f,
    78.669f, 170.477f, 76.635f, 167.863f, 73.399f, 165.772f, 68.962f, 173.741f, 65.445f, 175.069f, 67.96f,
    176.68f, 69.924f, 178.573f, 71.336f, 180.466f, 72.778f, 182.783f, 73.498f, 185.524f, 73.498f, 189.706f,
    73.498f, 192.885f, 72.283f, 195.061f, 69.853f, 197.265f, 67.423f, 198.367f, 64.032f, 198.367f, 59.68f,
    198.367f, 55.738f, 198.071f, 55.738f, 197.393f, 56.755f, 196.432f, 57.787f, 195.188f, 58.833f, 193.945f,
    59.85f, 192.419f, 60.726f, 190.611f, 61.46f, 188.803f, 62.167f, 186.824f, 62.52f, 184.677f, 62.52f, 180.41f,
    62.52f, 176.708f, 61.573f, 173.571f, 59.68f, 170.435f, 57.787f, 168.033f, 55.159f, 166.366f, 51.796f,
    164.699f, 48.406f, 163.865f, 44.52f, 163.865f, 40.14f, 163.865f, 35.817f, 164.699f, 31.945f, 166.366f,
    28.526f, 168.033f, 25.079f, 170.407f, 22.38f, 173.487f, 20.43f, 176.595f, 18.481f, 180.212f, 17.505f,
    184.338f, 17.505f, 185.694f, 25.729f, 183.179f, 25.729f, 180.961f, 26.323f, 179.04f, 27.509f, 177.118f,
    28.668f, 175.62f, 30.321f, 174.547f, 32.468f, 173.473f, 34.616f, 172.935f, 37.089f, 172.935f, 39.886f,
    172.935f, 42.825f, 173.473f, 45.368f, 174.547f, 47.515f, 175.649f, 49.663f, 177.16f, 51.302f, 179.082f,
    52.432f, 181.003f, 53.562f, 183.193f, 54.127f, 185.651f, 54.127f, 188.251f, 54.127f, 190.512f, 53.52f,
    192.433f, 52.305f, 194.355f, 51.09f, 195.824f, 49.409f, 196.842f, 47.261f, 197.859f, 45.085f, 198.367f,
    42.612f, 198.367f, 39.843f, 198.367f, 37.018f, 197.859f, 34.545f, 196.842f, 32.426f, 195.824f, 30.279f,
    194.355f, 28.625f, 192.433f, 27.466f, 190.512f, 26.308f, 188.265f, 25.729f, 185.694f, 25.729f,};
static const float wordmark4[]={
    214.008f, 1.356f, 214.008f, 62.053f, 223.248f, 62.053f, 223.248f, 1.356f, 214.008f, 1.356f,};
static const float wordmark5[]={
    250.545f, 63.381f, 244.046f, 63.381f, 238.663f, 61.29f, 234.396f, 57.108f, 230.157f, 52.926f, 228.038f,
    47.415f, 228.038f, 40.577f, 228.038f, 33.88f, 230.086f, 28.37f, 234.184f, 24.047f, 238.309f, 19.695f,
    243.692f, 17.519f, 250.333f, 17.519f, 254.684f, 17.519f, 258.443f, 18.635f, 261.608f, 20.867f, 264.801f,
    23.1f, 267.316f, 26.59f, 269.152f, 31.337f, 269.322f, 31.817f, 269.477f, 32.312f, 269.619f, 32.82f, 269.76f,
    33.329f, 269.887f, 33.908f, 270, 34.558f, 235.243f, 49.309f, 232.827f, 42.315f, 261.608f, 30.108f, 260.802f,
    33.965f, 259.728f, 30.941f, 258.231f, 28.751f, 256.309f, 27.395f, 254.416f, 26.039f, 252.311f, 25.36f,
    249.994f, 25.36f, 246.038f, 25.36f, 242.887f, 26.717f, 240.542f, 29.43f, 238.196f, 32.114f, 237.024f,
    35.646f, 237.024f, 40.026f, 237.024f, 44.152f, 238.38f, 47.67f, 241.093f, 50.58f, 243.805f, 53.491f,
    247.097f, 54.946f, 250.969f, 54.946f, 253.286f, 54.946f, 255.447f, 54.367f, 257.454f, 53.208f, 259.46f,
    52.05f, 261.212f, 50.425f, 262.71f, 48.334f, 269.576f, 52.827f, 267.655f, 55.992f, 265.027f, 58.549f,
    261.692f, 60.499f, 258.358f, 62.42f, 254.642f, 63.381f, 250.545f, 63.381f,};
static const struct { uint32_t color; const char *ops; const float *points; } wordmarkLetters[]={
    {0x3186FFFF,"MCCCCCLLLCCCCCCCCCCCLCCCCCCCZ",wordmark0},
    {0xFC413DFF,"MCCCCCCCCCCCCZMCCCCCCCCCCCCZ",wordmark1},
    {0xFFBE00FF,"MCCCCCCCCCCCCZMCCCCCCCCCCCCZ",wordmark2},
    {0x3186FFFF,"MCCLLLLCCCLCCCCLLCCCCCCCCCZMCCCCCCCCCCCCZ",wordmark3},
    {0x00AF57FF,"MLLLLZ",wordmark4},
    {0xFC413DFF,"MCCCCCCCCLLLLCCCCCCCCLCCZ",wordmark5},
};

static CGPathRef wordmarkPath(const char *ops, const float *p) {
    CGMutablePathRef path=CGPathCreateMutable();
    for (;*ops;ops++) switch (*ops) {
        case 'M': CGPathMoveToPoint(path,NULL,p[0],p[1]); p+=2; break;
        case 'L': CGPathAddLineToPoint(path,NULL,p[0],p[1]); p+=2; break;
        case 'C': CGPathAddCurveToPoint(path,NULL,p[0],p[1],p[2],p[3],p[4],p[5]); p+=6; break;
        default: CGPathCloseSubpath(path);
    }
    return path;
}
// Fills the letters across `rect` of a flipped context: Google's colors in
// Light, white in Dark.
static void drawWordmark(CGContextRef context, NSRect rect, BOOL dark) {
    CGContextSaveGState(context);
    CGContextTranslateCTM(context,NSMinX(rect),NSMinY(rect));
    CGContextScaleCTM(context,NSWidth(rect)/WordmarkWidth,NSHeight(rect)/WordmarkHeight);
    for (size_t i=0;i<sizeof wordmarkLetters/sizeof *wordmarkLetters;i++) {
        CGPathRef path=wordmarkPath(wordmarkLetters[i].ops,wordmarkLetters[i].points);
        CGContextSetFillColorWithColor(context,ThemeHex(dark ? 0xFFFFFFFF : wordmarkLetters[i].color).CGColor);
        CGContextAddPath(context,path); CGContextFillPath(context);
        CGPathRelease(path);
    }
    CGContextRestoreGState(context);
}
@interface NewTabLogo : NSView
@end
@implementation NewTabLogo
-(BOOL)isFlipped { return YES; }
-(NSView *)hitTest:(NSPoint)point { return nil; }
-(BOOL)isAccessibilityElement { return YES; }
-(NSAccessibilityRole)accessibilityRole { return NSAccessibilityImageRole; }
-(NSString *)accessibilityLabel { return @"Google"; }
-(void)drawRect:(NSRect)dirty {
    drawWordmark(NSGraphicsContext.currentContext.CGContext,self.bounds,ThemeIsDark(self.effectiveAppearance));
}
@end

// Distances down the page. Chrome keeps these at every window height and
// scrolls. This page moves up instead when a row of shortcuts would not fit,
// and drops the wordmark once it would reach the links at the top.
static const CGFloat NewTabBar=52, NewTabBoxHeight=48, NewTabTilesGap=18;
typedef struct { CGFloat logoTop, boxTop; BOOL showsLogo; } NewTabRows;
static NewTabRows newTabRows(CGFloat height, CGFloat tile) {
    CGFloat box=MIN(262,height-8-tile-NewTabTilesGap-NewTabBoxHeight);
    box=MIN(MAX(NewTabBar,box),MAX(0,height-NewTabBoxHeight-4));
    CGFloat logo=box-38-WordmarkHeight;
    return (NewTabRows){logo,box,logo>=NewTabBar};
}

@interface NewTabMagnifier : NSView
@end
@implementation NewTabMagnifier
-(BOOL)isFlipped { return YES; }
-(NSView *)hitTest:(NSPoint)point { return nil; }
-(BOOL)isAccessibilityElement { return NO; }
-(void)drawRect:(NSRect)dirty {
    [ThemeColor(ThemeNewTabHint) setStroke];
    NSBezierPath *glass=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(3.75,3.75,8.5,8.5)];
    [glass moveToPoint:NSMakePoint(11,11)]; [glass lineToPoint:NSMakePoint(15.9,15.9)];
    glass.lineWidth=1.5; glass.lineCapStyle=NSLineCapStyleRound; [glass stroke];
}
@end
// The white search box. It is white in Dark too, as in Chrome, so everything
// inside uses the light appearance. A click anywhere on it starts typing.
@interface NewTabSearchBox : NSView
@property(nonatomic,weak) NSTextField *field;
@end
@implementation NewTabSearchBox
-(instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.wantsLayer=YES;
        [self addSubview:[[NewTabMagnifier alloc] initWithFrame:NSMakeRect(18,14,20,20)]];
    }
    return self;
}
-(BOOL)isFlipped { return YES; }
-(BOOL)wantsUpdateLayer { return YES; }
-(BOOL)isAccessibilityElement { return NO; }
-(void)updateLayer {
    CALayer *layer=self.layer;
    layer.backgroundColor=ThemeCGColor(ThemeNewTabSearch,self);
    layer.cornerRadius=NewTabBoxHeight/2;
    layer.masksToBounds=NO;
    layer.shadowColor=ThemeHex(0x3C4043FF).CGColor; layer.shadowOpacity=0.16;
    layer.shadowRadius=3; layer.shadowOffset=CGSizeMake(0,layer.geometryFlipped || self.isFlipped ? 2 : -2);
}
-(void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    // An explicit path saves Core Animation from deriving one off screen.
    CGFloat r=MIN(NewTabBoxHeight,MIN(size.width,size.height))/2;
    CGPathRef path=CGPathCreateWithRoundedRect(CGRectMake(0,0,size.width,size.height),r,r,NULL);
    self.layer.shadowPath=path; CGPathRelease(path);
}
-(BOOL)acceptsFirstMouse:(NSEvent *)event { return NO; }
-(void)mouseDown:(NSEvent *)event { [self.window makeFirstResponder:self.field]; }
-(void)resetCursorRects { [self addCursorRect:self.bounds cursor:NSCursor.IBeamCursor]; }
@end
// Chrome hides the hint as soon as the field has focus.
@interface NewTabField : NSTextField
@property(nonatomic,copy) NSAttributedString *hint;
@end
@implementation NewTabField
-(void)setHint:(NSAttributedString *)hint { _hint=[hint copy]; self.placeholderAttributedString=hint; }
-(BOOL)becomeFirstResponder {
    // Before editing starts, because changing the hint would end it.
    self.placeholderAttributedString=nil;
    BOOL ok=[super becomeFirstResponder];
    if (!ok) self.placeholderAttributedString=self.hint;
    return ok;
}
-(void)textDidEndEditing:(NSNotification *)note {
    [super textDidEndEditing:note];
    self.placeholderAttributedString=self.hint;
}
@end

// Borderless buttons on the page. Round ones fill a circle under the pointer,
// text ones underline. Keyboard focus draws a two-point ring.
@interface NewTabButton : NSButton
@property(nonatomic) BOOL round, hovered;
@end
@implementation NewTabButton
-(instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) self.wantsLayer=YES;
    return self;
}
-(BOOL)wantsUpdateLayer { return YES; }
-(NSFocusRingType)focusRingType { return NSFocusRingTypeNone; }
-(void)updateLayer {
    [super updateLayer];
    BOOL focused=self.window.firstResponder==self;
    self.layer.cornerRadius=self.round ? NSHeight(self.bounds)/2 : 4;
    self.layer.backgroundColor=self.round && (self.hovered || self.highlighted) ? ThemeCGColor(ThemeTileHover,self) : NULL;
    self.layer.borderWidth=focused ? 2 : 0;
    self.layer.borderColor=focused ? ThemeCGColor(ThemeFocusRing,self) : NULL;
}
-(void)setHovered:(BOOL)hovered {
    if (_hovered==hovered) return;
    _hovered=hovered; self.needsDisplay=YES;
    if (self.title.length && !self.round) [self setLinkTitle:self.title];
}
-(void)setLinkTitle:(NSString *)title {
    self.attributedTitle=[[NSAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName:[NSFont fontWithName:@"Arial" size:13] ?: [NSFont systemFontOfSize:13],
        NSForegroundColorAttributeName:ThemeColor(ThemeNewTabLink),
        NSUnderlineStyleAttributeName:@(self.hovered ? NSUnderlineStyleSingle : NSUnderlineStyleNone)}];
}
-(BOOL)becomeFirstResponder { self.needsDisplay=YES; return [super becomeFirstResponder]; }
-(BOOL)resignFirstResponder { self.needsDisplay=YES; return [super resignFirstResponder]; }
-(void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas.copy) if (area.owner==self) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
-(void)mouseEntered:(NSEvent *)event { self.hovered=YES; }
-(void)mouseExited:(NSEvent *)event { self.hovered=NO; }
@end
// Dots in a `columns` by `rows` grid, for the apps button and a tile's menu.
static NSImage *newTabDots(CGFloat side, int columns, int rows, CGFloat diameter, CGFloat step) {
    NSImage *image=[NSImage imageWithSize:NSMakeSize(side,side) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [ThemeColor(ThemeNewTabIcon) setFill];
        for (int x=0;x<columns;x++) for (int y=0;y<rows;y++) {
            NSPoint c=NSMakePoint(side/2+(x-(columns-1)/2.0)*step,side/2+(y-(rows-1)/2.0)*step);
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c.x-diameter/2,c.y-diameter/2,diameter,diameter)] fill];
        }
        return YES;
    }];
    image.cacheMode=NSImageCacheNever;
    return image;
}
#endif
