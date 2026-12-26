// The new tab page: wordmark, layout at many sizes, alignment inside the search
// box, hover and keyboard focus, VoiceOver labels and contrast. Synthetic data.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>

static NSWindow *window;
static NewTabView *page;
static NSUserDefaults *defaults;
static NSAppearance *look(BOOL dark) { return [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]; }
static NSBitmapImageRep *render(NSView *view) {
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return rep;
}
// Stored components at a pixel, as 0xRRGGBB.
static uint32_t pixel(NSBitmapImageRep *rep, NSInteger x, NSInteger y) {
    NSUInteger p[5]={0}; [rep getPixel:p atX:x y:y];
    CGFloat max=(1<<rep.bitsPerSample)-1;
    return (uint32_t)lround(p[0]/max*255)<<16|(uint32_t)lround(p[1]/max*255)<<8|(uint32_t)lround(p[2]/max*255);
}
static BOOL near(uint32_t a, uint32_t b) {
    for (int s=0;s<24;s+=8) if (abs((int)(a>>s&255)-(int)(b>>s&255))>7) return NO;
    return YES;
}
static void show(CGFloat w, CGFloat h, BOOL dark) {
    NSApp.appearance=look(dark);
    [window setContentSize:NSMakeSize(w,h)];
    [page removeFromSuperview];
    page=[[NewTabView alloc] initWithFrame:NSMakeRect(0,0,w,h) shortcutDefaults:defaults];
    [window.contentView addSubview:page]; [window makeFirstResponder:nil];
    [page layoutSubtreeIfNeeded];
}
static NSRect fromTop(NSView *v) {
    NSRect r=[v convertRect:v.bounds toView:page];
    r.origin.y=NSHeight(page.bounds)-NSMaxY(r); return r;
}

static void checkWordmark(void) {
    // One point inside each letter, in the logo's own units.
    struct { double x, y; uint32_t color; } inside[]={{4.5,31.6,0x3186FF},{70,40.3,0xFC413D},{119.4,40.3,0xFFBE00},
        {168.4,40,0x3186FF},{218.6,30,0x00AF57},{232.5,40.5,0xFC413D}};
    for (int dark=0;dark<2;dark++) for (int scale=1;scale<=4;scale++) {
        int w=(int)WordmarkWidth*scale, h=(int)WordmarkHeight*scale;
        uint32_t ground=dark ? 0x3C3C3C : 0xFFFFFF;
        CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)w*h*4];
        CGContextRef c=CGBitmapContextCreate(data.mutableBytes,w,h,8,w*4,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGContextSetFillColorWithColor(c,ThemeHex(ground<<8|255).CGColor); CGContextFillRect(c,CGRectMake(0,0,w,h));
        CGContextTranslateCTM(c,0,h); CGContextScaleCTM(c,1,-1);
        drawWordmark(c,NSMakeRect(0,0,w,h),dark);
        const uint8_t *bytes=data.bytes;
        uint32_t (^at)(double,double)=^uint32_t(double x,double y) {
            const uint8_t *p=bytes+((int)(y*scale)*w+(int)(x*scale))*4; return p[0]<<16|p[1]<<8|p[2];
        };
        for (int i=0;i<6;i++) assert(near(at(inside[i].x,inside[i].y),dark ? 0xFFFFFF : inside[i].color));
        // Counters stay open and the space between letters is empty.
        assert(near(at(88.3,40.3),ground) && near(at(137.6,40.3),ground) && near(at(210.5,30),ground));
        // Drawn from paths, the share of soft edge pixels falls as the scale grows.
        static double soft[2][5]; int blended=0;
        for (int i=0;i<w*h;i++) {
            const uint8_t *p=bytes+i*4; uint32_t v=p[0]<<16|p[1]<<8|p[2]; BOOL flat=near(v,ground);
            for (int k=0;k<6;k++) flat|=near(v,dark ? 0xFFFFFF : inside[k].color);
            blended+=!flat;
        }
        soft[dark][scale]=(double)blended/(w*h);
        if (scale>1) assert(soft[dark][scale]<soft[dark][scale-1]);
        CGContextRelease(c); CGColorSpaceRelease(space);
    }
}

static void checkLayout(void) {
    for (NSNumber *w in @[@320,@440,@640,@1100,@1470]) for (NSNumber *h in @[@160,@240,@300,@361,@362,@447,@448,@680,@900]) {
        show(w.doubleValue,h.doubleValue,NO);
        NSRect box=fromTop(page.searchBox), bar=NSZeroRect;
        assert(NSHeight(box)==48 && fabs(NSMidX(box)-w.doubleValue/2)<=0.5);
        for (NSNumber *tag in @[@3,@4,@6,@7]) {
            NSView *v=[page viewWithTag:tag.integerValue]; NSRect r=fromTop(v);
            assert(NSContainsRect(page.bounds,v.frame) && NSMinX(r)>=NSMaxX(bar));
            assert(fabs(NSMidY(r)-28)<=0.5);
            bar=r;
        }
        assert(NSMaxX(bar)==w.doubleValue-10 && NSMaxY(bar)<=NSMinY(box));
        if (!page.logo.hidden) {
            NSRect logo=fromTop(page.logo);
            assert(NSMinY(logo)>=NSMaxY(bar) && NSMaxY(logo)<=NSMinY(box) && NSContainsRect(page.bounds,page.logo.frame));
            assert(fabs(NSWidth(logo)/NSHeight(logo)-WordmarkWidth/WordmarkHeight)<0.01);
        }
        if (!page.shortcutScroll.hidden) {
            NSRect tiles=fromTop(page.shortcutScroll);
            assert(NSMinY(tiles)==NSMaxY(box)+18 && NSContainsRect(page.bounds,page.shortcutScroll.frame));
        }
        // Chrome's own positions wherever a row of tiles fits below them.
        if (h.doubleValue>=448) assert(NSMinY(box)==262 && NSMinY(fromTop(page.logo))==142 && !page.logo.hidden && !page.shortcutScroll.hidden);
        if (h.doubleValue>=240) assert(!page.shortcutScroll.hidden);
        assert(page.logo.hidden==(h.integerValue<358));
    }
    show(640,680,NO);
    ShortcutTile *tile=(ShortcutTile *)page.shortcutDocument.subviews.firstObject;
    NSRect icon=fromTop(tile.subviews[0]);
    assert(NSMinY(icon)==344 && NSWidth(icon)==48 && NSHeight(icon)==48);
}

// Rows of the page, in pixels, that hold ink between two columns.
static NSRange inkRows(NSBitmapImageRep *rep, CGFloat x0, CGFloat x1, NSRect box) {
    CGFloat s=rep.pixelsWide/NSWidth(page.bounds); NSInteger first=-1, last=-1;
    for (NSInteger y=(NSMinY(box)+4)*s;y<(NSMaxY(box)-4)*s;y++) for (NSInteger x=x0*s;x<x1*s;x++)
        if ((pixel(rep,x,y)>>8&255)<190) { if (first<0) first=y; last=y; break; }
    assert(first>=0); return NSMakeRange(first,last-first+1);
}
static void checkAlignment(BOOL dark) {
    show(640,680,dark);
    NSBitmapImageRep *rep=render(page);
    CGFloat s=rep.pixelsWide/NSWidth(page.bounds);
    NSRect box=fromTop(page.searchBox);
    NSRange icon=inkRows(rep,NSMinX(box)+16,NSMinX(box)+40,box);
    // The S that starts the hint, without the descenders later in it.
    NSRange letter=inkRows(rep,NSMinX(box)+49,NSMinX(box)+59,box);
    double iconMiddle=(icon.location+icon.length/2.0)/s, textMiddle=(letter.location+letter.length/2.0)/s;
    if (fabs(iconMiddle-textMiddle)>0.75 || fabs(textMiddle-NSMidY(box))>0.75) {
        fprintf(stderr,"icon %.2f text %.2f box %.2f\n",iconMiddle,textMiddle,NSMidY(box)); assert(0);
    }
    assert(near(pixel(rep,NSMidX(box)*s,(NSMinY(box)+6)*s),0xFFFFFF));
    assert(near(pixel(rep,10*s,300*s),dark ? 0x3C3C3C : 0xFFFFFF));
}

static void checkStates(BOOL dark) {
    show(640,680,dark);
    NewTabField *field=[page viewWithTag:1];
    // A click on the magnifier's side of the box starts typing.
    NSPoint p=[page.searchBox convertPoint:NSMakePoint(24,24) toView:nil];
    NSView *hit=[window.contentView hitTest:[window.contentView.superview convertPoint:p fromView:nil]];
    assert(hit==page.searchBox);
    [hit mouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:p modifierFlags:0 timestamp:0
        windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1]];
    NSTextView *editor=(NSTextView *)field.currentEditor;
    assert(editor && window.firstResponder==editor && !field.placeholderAttributedString);
    assert(!ThemeIsDark(editor.effectiveAppearance));
    [editor insertText:@"tide tables" replacementRange:NSMakeRange(NSNotFound,0)];
    NSButton *clear=[page viewWithTag:5];
    assert(!clear.hidden && NSContainsRect(page.searchRect,clear.frame) && NSMaxX(field.frame)<=NSMinX(clear.frame)+4);
    [clear performClick:nil];
    assert(clear.hidden && !field.stringValue.length && field.currentEditor);
    [window makeFirstResponder:nil];
    assert([field.placeholderAttributedString.string isEqual:@"Search Google or type a URL"]);

    NSColor *(^fill)(NSView *)=^NSColor *(NSView *v) { [v updateLayer]; return v.layer.backgroundColor ? [NSColor colorWithCGColor:v.layer.backgroundColor] : nil; };
    NSEvent *event=[NSEvent new];
    ShortcutTile *tile=(ShortcutTile *)page.shortcutDocument.subviews.firstObject;
    assert(!fill(tile) && tile.menuButton.alphaValue==0);
    [tile mouseEntered:event];
    assert([fill(tile) isEqual:[NSColor colorWithCGColor:ThemeResolved(ThemeTileHover,look(dark)).CGColor]] && tile.menuButton.alphaValue==1);
    [tile mouseExited:event];
    assert(!fill(tile) && tile.menuButton.alphaValue==0);
    NewTabButton *apps=[page viewWithTag:6], *gmail=[page viewWithTag:3];
    [apps mouseEntered:event]; assert(fill(apps)); [apps mouseExited:event]; assert(!fill(apps));
    [gmail mouseEntered:event];
    assert([[gmail.attributedTitle attribute:NSUnderlineStyleAttributeName atIndex:0 effectiveRange:NULL] intValue]==NSUnderlineStyleSingle);
    [gmail mouseExited:event];
    // Keyboard focus rings, whether or not Full Keyboard Access is on.
    for (NSView *v in @[gmail,[page viewWithTag:4],apps,[page viewWithTag:7],tile,tile.menuButton]) {
        assert([window makeFirstResponder:v]); [v updateLayer];
        assert(v.layer.borderWidth==2 && v.alphaValue==1);
        assert([[NSColor colorWithCGColor:v.layer.borderColor] isEqual:[NSColor colorWithCGColor:ThemeResolved(ThemeFocusRing,look(dark)).CGColor]]);
        [window makeFirstResponder:nil]; [v updateLayer];
        assert(v.layer.borderWidth==0);
    }
    assert(tile.menuButton.alphaValue==0);
}

static void checkLabels(void) {
    show(640,680,NO);
    assert(page.logo.isAccessibilityElement && [page.logo.accessibilityLabel isEqual:@"Google"] && [page.logo.accessibilityRole isEqual:NSAccessibilityImageRole]);
    NSTextField *field=[page viewWithTag:1];
    assert([field.accessibilityLabel isEqual:@"Search Google or type a URL"]);
    NSMutableArray *queue=[NSMutableArray arrayWithObject:page]; NSUInteger buttons=0;
    while (queue.count) {
        NSView *v=queue.lastObject; [queue removeLastObject]; [queue addObjectsFromArray:v.subviews];
        if (![v isKindOfClass:NSButton.class] || [v isKindOfClass:NSScroller.class]) continue;
        buttons++;
        NSString *name=v.accessibilityLabel.length ? v.accessibilityLabel : ((NSButton *)v).title;
        if (!name.length) { fprintf(stderr,"no label: %s %ld\n",v.className.UTF8String,(long)v.tag); assert(0); }
    }
    assert(buttons>=12);
    for (NSView *v in page.searchBox.subviews) assert(!v.isAccessibilityElement);
}

static double luminance(NSColor *c) {
    double v[3]={c.redComponent,c.greenComponent,c.blueComponent};
    for (int i=0;i<3;i++) v[i]=v[i]<=0.04045 ? v[i]/12.92 : pow((v[i]+0.055)/1.055,2.4);
    return 0.2126*v[0]+0.7152*v[1]+0.0722*v[2];
}
static void checkContrast(void) {
    struct { ThemeColorName text, ground; double least; } pairs[]={{ThemeNewTabText,ThemeNewTabSearch,7},{ThemeNewTabHint,ThemeNewTabSearch,4.5},
        {ThemeNewTabLink,ThemeToolbar,4.5},{ThemeNewTabLabel,ThemeToolbar,4.5},{ThemeNewTabLabel,ThemeTile,4.5},
        {ThemeNewTabAdd,ThemeTile,4.5},{ThemeNewTabIcon,ThemeToolbar,4.5},{ThemeNewTabIcon,ThemeTile,4.5},{ThemeFocusRing,ThemeToolbar,3}};
    for (int dark=0;dark<2;dark++) for (size_t i=0;i<sizeof pairs/sizeof *pairs;i++) {
        double a=luminance(ThemeResolved(pairs[i].text,look(dark))), b=luminance(ThemeResolved(pairs[i].ground,look(dark)));
        assert((MAX(a,b)+0.05)/(MIN(a,b)+0.05)>=pairs[i].least);
    }
}
// An open page follows the appearance without being rebuilt.
static void checkSwitch(void) {
    show(640,680,NO);
    for (int i=0;i<3;i++) {
        BOOL dark=i%2; NSApp.appearance=look(dark);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        NSBitmapImageRep *rep=render(page); CGFloat s=rep.pixelsWide/NSWidth(page.bounds);
        NSRect logo=fromTop(page.logo);
        assert(near(pixel(rep,10*s,300*s),dark ? 0x3C3C3C : 0xFFFFFF));
        // Inside the l. The render goes through the display's profile, which
        // shifts saturated colors, so only check that it is green or white.
        uint32_t l=pixel(rep,(NSMinX(logo)+218.6)*s,(NSMinY(logo)+30)*s);
        int r=l>>16&255, g=l>>8&255, b=l&255;
        assert(dark ? near(l,0xFFFFFF) : g>r+60 && g>b+60);
    }
}

int main(void) {
    alarm(60);
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSString *suite=[@"shell-new-tab-look-" stringByAppendingString:NSUUID.UUID.UUIDString];
        defaults=[[NSUserDefaults alloc] initWithSuiteName:suite];
        [defaults setObject:@[@{@"name":@"Course notes",@"url":@"https://example.org"}] forKey:@"ShellNewTabShortcuts"];
        window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,640,680) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed=NO;
        checkWordmark(); checkLayout(); checkLabels(); checkContrast(); checkSwitch();
        for (int dark=0;dark<2;dark++) { checkAlignment(dark); checkStates(dark); }
        const char *dir=getenv("SHELL_PREVIEW_DIR");
        if (dir) for (int dark=0;dark<2;dark++) for (NSNumber *w in @[@440,@640,@1100]) {
            show(w.doubleValue,680,dark);
            NSString *file=[NSString stringWithFormat:@"new-tab-%@-%@.png",w,dark ? @"dark" : @"light"];
            assert([[render(page) representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[@(dir) stringByAppendingPathComponent:file] atomically:YES]);
        }
        [defaults removePersistentDomainForName:suite];
        puts("new tab page look passed");
    }
    return 0;
}
