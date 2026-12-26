// Dark artwork on a transparent icon disappears on Chrome's dark surfaces, and
// white artwork on light ones. Such an icon gets a plain tile behind it, only in
// the appearance that needs it. Icons with their own background and colorful
// icons are never touched. Used by Shell.m and by app/native/SiteIcons.h.
#import <AppKit/AppKit.h>

typedef NS_OPTIONS(uint8_t, IconBacking) {
    IconBackingNone = 0,
    IconBackingInDark = 1,   // Dark artwork: a white tile in Dark.
    IconBackingInLight = 2,  // White artwork: a dark tile in Light.
};

// From premultiplied sRGB pixels in BGRA order, 4 × width bytes per row. Meant
// to run once per icon, on any thread.
static IconBacking IconBackingFor(const uint8_t *pixels, size_t width, size_t height) {
    static double linear[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (int i = 0; i < 256; i++) linear[i] = i <= 10 ? i / 255.0 / 12.92 : pow((i / 255.0 + 0.055) / 1.055, 2.4);
    });
    // The two ends of the surfaces icons are drawn on (Theme.h): the active tab
    // and toolbar, and the tab strip or pop-ups.
    static const uint8_t surfaces[2][2] = {{0x3C, 0x1F}, {0xFF, 0xE1}};  // Dark, Light.
    double visible = 0, legible[2] = {0, 0};
    size_t solid = 0, clear = 0, count = width * height;
    for (size_t i = 0; i < count; i++) {
        const uint8_t *p = pixels + 4 * i;
        int alpha = p[3];
        if (alpha >= 230) solid++;
        if (alpha >= 128) clear++;
        if (alpha < 16) continue;
        visible += alpha;
        // Strong color is recognizable at any brightness.
        BOOL colorful = MAX(p[0], MAX(p[1], p[2])) - MIN(p[0], MIN(p[1], p[2])) >= 96 * alpha / 255;
        for (int look = 0; look < 2; look++) {
            double least = 21;
            for (int k = 0; k < 2 && !colorful; k++) {
                int under = surfaces[look][k], rest = under * (255 - alpha) / 255;
                double shown = 0.0722 * linear[MIN(255, p[0] + rest)] + 0.7152 * linear[MIN(255, p[1] + rest)] +
                    0.2126 * linear[MIN(255, p[2] + rest)] + 0.05, behind = linear[under] + 0.05;
                least = MIN(least, MAX(shown, behind) / MIN(shown, behind));
            }
            if (least >= 2) legible[look] += alpha;
        }
    }
    // A full square of its own is a background, whatever its color. An icon that
    // is faint all over would not show on a tile either.
    if (solid >= count * 0.9 || clear <= count / 256) return IconBackingNone;
    // A light symbol on a dark disc is a small part of the icon but enough.
    return (legible[0] < visible / 8 ? IconBackingInDark : 0) | (legible[1] < visible / 8 ? IconBackingInLight : 0);
}

// The same for an image drawn at 16 points.
static IconBacking IconBackingForImage(NSImage *image) {
    uint8_t pixels[32 * 32 * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels, 32, 32, 8, 32 * 4, space,
        (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!context) return IconBackingNone;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
    [image drawInRect:NSMakeRect(0, 0, 32, 32)];
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(context);
    return IconBackingFor(pixels, 32, 32);
}

// `image` itself if it needs no tile. Otherwise an image that looks up the
// appearance each time it is drawn, so windows and menus follow a switch.
static NSImage *IconWithBacking(NSImage *image, IconBacking backing) {
    if (!image || !backing) return image;
    NSImage *backed = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        BOOL dark = [[NSAppearance.currentDrawingAppearance bestMatchFromAppearancesWithNames:
            @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
        if (backing & (dark ? IconBackingInDark : IconBackingInLight)) {
            CGFloat unit = NSWidth(rect) / 16;
            [[NSColor colorWithSRGBRed:dark ? 1 : 0.28 green:dark ? 1 : 0.28 blue:dark ? 1 : 0.28 alpha:1] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:4 * unit yRadius:4 * unit] fill];
            rect = NSInsetRect(rect, 2 * unit, 2 * unit);
        }
        CGFloat scale = MIN(NSWidth(rect) / image.size.width, NSHeight(rect) / image.size.height);
        NSSize size = NSMakeSize(image.size.width * scale, image.size.height * scale);
        [image drawInRect:NSMakeRect(NSMidX(rect) - size.width / 2, NSMidY(rect) - size.height / 2, size.width, size.height)];
        return YES;
    }];
    backed.cacheMode = NSImageCacheNever;
    return backed;
}
