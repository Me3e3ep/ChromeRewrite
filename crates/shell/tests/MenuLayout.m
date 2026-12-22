// Layout stress test for the tab-group launcher and three-dot dropdowns.
//
// Build and run from crates/shell (see research/menu-layout.md for the full commands):
//   xcrun clang -fobjc-arc -fblocks -framework AppKit tests/MenuLayout.m -o "$TMPDIR/menu-layout"
//   MENU_LAYOUT_OUT="$TMPDIR/menu-layout-out" "$TMPDIR/menu-layout"
//
// MENU_LAYOUT_OUT (optional, must exist) receives PNG previews and results.tsv.
// MENU_LAYOUT_STRICT=1 also fails the run when a visual target deviates.
// Synthetic data only. Shell commands are intercepted. No web engine, files or
// user profile are opened. Windows appear briefly; the app is not activated.
//
// Result lines: PASS/FAIL are functional checks (FAIL exits 1). MATCH/DEVIATE
// compare a measurement with the visual target from CLAUDE_UI.md. UNTESTED
// marks a check the environment cannot exercise. INFO records a measurement.
#define SHELL_EMBEDDED
#import "../native/Shell.m"
#include <unistd.h>

static int passes, failures, matches, deviations, untested;
static NSMutableString *results;
static NSString *outDir;
static NSString *lastCommand;
static void sink(const char *line) { lastCommand=@(line); }

static void emitLine(NSString *kind, NSString *name, NSString *detail) {
    NSString *line=[NSString stringWithFormat:@"%@\t%@\t%@",kind,name,detail];
    printf("%s\n",line.UTF8String);
    fflush(stdout);
    [results appendFormat:@"%@\n",line];
}
static void check(BOOL ok, NSString *name, NSString *detail) {
    if (ok) passes++; else failures++;
    emitLine(ok ? @"PASS" : @"FAIL",name,detail);
}
static void info(NSString *name, NSString *detail) { emitLine(@"INFO",name,detail); }
static void skip(NSString *name, NSString *detail) { untested++; emitLine(@"UNTESTED",name,detail); }
static void target(NSString *name, double measured, double goal, double tolerance, NSString *unit) {
    BOOL near=fabs(measured-goal)<=tolerance;
    if (near) matches++; else deviations++;
    emitLine(near ? @"MATCH" : @"DEVIATE",name,
        [NSString stringWithFormat:@"measured %.1f %@, target %.1f %@ (±%.1f)",measured,unit,goal,unit,tolerance]);
}

#pragma mark - Rasterizing

// A fixed RGBA layout keeps pixel reads independent of the window's backing format.
typedef struct { NSBitmapImageRep *rep; CGFloat scale; NSInteger w,h; } Raster;
static Raster rasterize(NSView *view) {
    CGFloat scale=view.window.backingScaleFactor>0 ? view.window.backingScaleFactor : 2;
    NSInteger w=(NSInteger)ceil(NSWidth(view.bounds)*scale), h=(NSInteger)ceil(NSHeight(view.bounds)*scale);
    NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
        bitmapFormat:0 bytesPerRow:w*4 bitsPerPixel:32];
    rep.size=view.bounds.size;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return (Raster){rep,scale,w,h};
}
static const unsigned char *pixel(Raster r, NSInteger x, NSInteger y) {
    return r.rep.bitmapData+y*r.rep.bytesPerRow+x*4;
}
typedef struct { BOOL any; CGFloat minX,maxX,minY,maxY; } Ink;
typedef BOOL (^PixelTest)(const unsigned char *p);
// Bounding box in points, x from the left edge and y from the top edge.
static Ink inkIn(Raster r, CGFloat x0, CGFloat x1, PixelTest test) {
    Ink ink={NO,CGFLOAT_MAX,-CGFLOAT_MAX,CGFLOAT_MAX,-CGFLOAT_MAX};
    NSInteger a=MAX(0,(NSInteger)floor(x0*r.scale)), b=MIN(r.w,(NSInteger)ceil(x1*r.scale));
    for (NSInteger y=0;y<r.h;y++) for (NSInteger x=a;x<b;x++) {
        if (!test(pixel(r,x,y))) continue;
        ink.any=YES;
        ink.minX=MIN(ink.minX,x/r.scale); ink.maxX=MAX(ink.maxX,(x+1)/r.scale);
        ink.minY=MIN(ink.minY,y/r.scale); ink.maxY=MAX(ink.maxY,(y+1)/r.scale);
    }
    return ink;
}
static PixelTest opaqueInk = ^BOOL(const unsigned char *p) { return p[3]>60; };
static PixelTest colorTest(NSColor *color, int tolerance) {
    NSColor *c=[color colorUsingColorSpace:NSColorSpace.genericRGBColorSpace] ?: color;
    int r=(int)round(c.redComponent*255), g=(int)round(c.greenComponent*255), b=(int)round(c.blueComponent*255);
    return ^BOOL(const unsigned char *p) {
        return p[3]>200 && abs(p[0]-r)<=tolerance && abs(p[1]-g)<=tolerance && abs(p[2]-b)<=tolerance;
    };
}
static BOOL pixelNear(Raster r, CGFloat x, CGFloat yFromTop, int R, int G, int B, int tolerance) {
    const unsigned char *p=pixel(r,MIN(r.w-1,(NSInteger)(x*r.scale)),MIN(r.h-1,(NSInteger)(yFromTop*r.scale)));
    return abs(p[0]-R)<=tolerance && abs(p[1]-G)<=tolerance && abs(p[2]-B)<=tolerance;
}
static void preview(NSView *view, NSString *name) {
    if (!outDir.length) return;
    [view displayIfNeeded];
    Raster r=rasterize(view);
    [[r.rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[outDir stringByAppendingPathComponent:name] atomically:YES];
}
static NSDictionary *rowFont(void) { return @{NSFontAttributeName:[NSFont systemFontOfSize:13]}; }

#pragma mark - Fixture

static NSString *const LONG_NAME=@"Quarterly planning notes for the extended regional review cycle";
static NSArray *colorNames(void) {
    return @[@"blue",@"red",@"yellow",@"green",@"pink",@"purple",@"cyan",@"orange",@"gray"];
}
static NSArray *groupsFor(NSString *set) {
    if ([set isEqual:@"zero"]) return @[];
    if ([set isEqual:@"one"]) return @[@"Research"];
    if ([set isEqual:@"six"]) return @[@"Work",@"Work",@"",LONG_NAME,@"🎨 Design 🚀 研究",@"مجموعة العمل"];
    NSMutableArray *names=[@[@"Research",@"Work",@"Work",@"",@"",LONG_NAME,
        @"Supercalifragilisticexpialidocious_without_any_spaces_at_all",
        @"🎨🚀✨ Emoji only 👩🏽‍💻",@"研究资料",@"日本語のとても長いグループ名を表示するテストです",@"한국어 그룹",
        @"مجموعة العمل",@"קבוצת עבודה ארוכה מאוד לבדיקה",@"Q3 خطة 2027 plan",@"हिन्दी समूह",@"กลุ่มภาษาไทย",
        @"Ελληνικά",@"Ünïcödé Çàfé"] mutableCopy];
    while (names.count<39) [names addObject:[NSString stringWithFormat:@"Group %02lu",(unsigned long)names.count+1]];
    [names addObject:@"Last group 40"];
    return names;
}
// Tab 1 is ungrouped and selected. Group i owns tab i+2 and gid 100+i.
static NSArray *applyData(NSArray *names) {
    NSMutableArray *p=[@[@"S",@"1",@"1",[NSString stringWithFormat:@"1|%@|%@||||0",
        encode(@"Ungrouped example"),encode(@"https://example.org/")]] mutableCopy];
    for (NSUInteger i=0;i<names.count;i++)
        [p addObject:[NSString stringWithFormat:@"%lu|%@|%@|%@|%@|%lu|0",(unsigned long)i+2,
            encode([NSString stringWithFormat:@"Example %lu",(unsigned long)i+1]),encode(@"https://example.org/"),
            encode(names[i]),encode(colorNames()[i%colorNames().count]),(unsigned long)100+i]];
    return p;
}

static void pump(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]]; }

// Feed AppKit's tracking loop without moving the physical pointer.
static void press(NSView *view) {
    NSWindow *window=view.window;
    NSPoint pt=[view convertPoint:NSMakePoint(NSMidX(view.bounds),NSMidY(view.bounds)) toView:nil];
    NSView *hit=[window.contentView hitTest:[window.contentView.superview convertPoint:pt fromView:nil]];
    NSEvent *(^mouse)(NSEventType)=^NSEvent *(NSEventType type) {
        return [NSEvent mouseEventWithType:type location:pt modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
            windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
    };
    lastCommand=nil;
    [NSApp postEvent:mouse(NSEventTypeLeftMouseUp) atStart:YES];
    @autoreleasepool { [hit mouseDown:mouse(NSEventTypeLeftMouseDown)]; }
}
static BOOL hitReaches(NSView *view) {
    NSWindow *window=view.window;
    NSPoint pt=[view convertPoint:NSMakePoint(NSMidX(view.bounds),NSMidY(view.bounds)) toView:nil];
    NSView *hit=[window.contentView hitTest:[window.contentView.superview convertPoint:pt fromView:nil]];
    return hit==view || [hit isDescendantOf:view];
}
// Mouse-wheel scrolling as a user would do it: whole-line, non-precise events.
static NSUInteger wheelToEnd(NSScrollView *scroll, BOOL horizontal) {
    NSUInteger steps=0;
    for (;steps<400;steps++) {
        NSPoint before=scroll.contentView.bounds.origin;
        CGEventRef cg=horizontal ? CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitLine,2,0,-3)
                                 : CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitLine,1,-3);
        NSEvent *event=[NSEvent eventWithCGEvent:cg];
        CFRelease(cg);
        [scroll scrollWheel:event];
        pump();
        if (NSEqualPoints(before,scroll.contentView.bounds.origin)) break;
    }
    return steps;
}
static NSUInteger stripWheelToEnd(NSClipView *viewport) {
    NSUInteger steps=0;
    for (;steps<400;steps++) {
        NSPoint before=viewport.bounds.origin;
        CGEventRef cg=CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitLine,1,-3);
        [viewport scrollWheel:[NSEvent eventWithCGEvent:cg]];
        CFRelease(cg);
        if (NSEqualPoints(before,viewport.bounds.origin)) break;
    }
    return steps;
}
static BOOL rtlText(NSString *s) {
    for (NSUInteger i=0;i<s.length;i++) {
        unichar c=[s characterAtIndex:i];
        if ((c>=0x0590 && c<=0x08FF) || (c>=0xFB1D && c<=0xFDFF) || (c>=0xFE70 && c<=0xFEFF)) return YES;
        if ((c>='A' && c<='Z') || (c>='a' && c<='z')) return NO;
    }
    return NO;
}
static NSString *prefixOf(NSString *s, NSUInteger composed) {
    NSUInteger end=0;
    for (NSUInteger n=0;n<composed && end<s.length;n++) end=NSMaxRange([s rangeOfComposedCharacterSequenceAtIndex:end]);
    return [s substringToIndex:end];
}
// Ink height of a string drawn without any clipping rectangle.
static CGFloat referenceInkHeight(NSString *s, CGFloat scale) {
    NSDictionary *style=@{NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:NSColor.whiteColor};
    NSSize size=[s sizeWithAttributes:style];
    NSView *canvas=[[NSView alloc] initWithFrame:NSMakeRect(0,0,ceil(size.width)+20,60)];
    NSInteger w=(NSInteger)(NSWidth(canvas.bounds)*scale), h=(NSInteger)(60*scale);
    NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8
        samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bitmapFormat:0 bytesPerRow:w*4 bitsPerPixel:32];
    rep.size=canvas.bounds.size;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [s drawAtPoint:NSMakePoint(10,20) withAttributes:style];
    [NSGraphicsContext restoreGraphicsState];
    Ink ink=inkIn((Raster){rep,scale,w,h},0,NSWidth(canvas.bounds),opaqueInk);
    return ink.any ? ink.maxY-ink.minY : 0;
}

#pragma mark - Row checks

// Returns the measured text start, or -1 when no label ink was found.
static CGFloat checkRowLabel(DropdownRow *row, NSString *name, BOOL quiet) {
    CGFloat width=NSWidth(row.bounds);
    NSString *title=row.title;
    Raster r=rasterize(row);
    CGFloat shortcutWidth=row.shortcut.length ? ceil([row.shortcut sizeWithAttributes:rowFont()].width) : 0;
    CGFloat shortcutStart=width-20-shortcutWidth;
    CGFloat labelRight=row.shortcut.length ? shortcutStart-9 : width-20;
    Ink label=inkIn(r,40,row.shortcut.length ? shortcutStart-0.5 : width,opaqueInk);
    BOOL ok=label.any;
    NSMutableArray *problems=[NSMutableArray array];
    if (!label.any) [problems addObject:@"no label ink"];
    if (label.any && label.minX<47) { ok=NO; [problems addObject:[NSString stringWithFormat:@"label ink starts at %.1f, inside the icon column",label.minX]]; }
    if (label.any && label.maxX>labelRight+1) { ok=NO; [problems addObject:[NSString stringWithFormat:@"label ink ends at %.1f past %.1f",label.maxX,labelRight]]; }
    if (row.shortcut.length) {
        Ink hint=inkIn(r,shortcutStart-0.5,width,opaqueInk);
        if (!hint.any || hint.maxX>width-20+1) { ok=NO; [problems addObject:@"shortcut hint missing or past the right inset"]; }
        if (hint.any && label.any && hint.minX-label.maxX<4) {
            ok=NO; [problems addObject:[NSString stringWithFormat:@"label-to-hint gap %.1f pt",hint.minX-label.maxX]];
        }
        if (hint.any && label.any && !quiet)
            info([name stringByAppendingString:@" hint gap"],[NSString stringWithFormat:@"%.1f pt between label ink and %@",hint.minX-label.maxX,row.shortcut]);
    }
    // Vertical clipping: the first characters must keep their full height.
    if (label.any) {
        CGFloat reference=referenceInkHeight(prefixOf(title,6),r.scale);
        if (label.maxY-label.minY+1<reference) {
            ok=NO; [problems addObject:[NSString stringWithFormat:@"ink height %.1f below unclipped %.1f",label.maxY-label.minY,reference]];
        }
    }
    BOOL overflow=[title sizeWithAttributes:rowFont()].width>labelRight-48;
    if (overflow && !row.toolTip.length) { ok=NO; [problems addObject:@"truncated label has no tooltip"]; }
    check(ok,[name stringByAppendingString:@" label"],problems.count ? [problems componentsJoinedByString:@"; "] :
        [NSString stringWithFormat:@"ink %.1f–%.1f within 48–%.1f%@",label.minX,label.maxX,labelRight,overflow ? @", truncated with tooltip" : @""]);
    return label.any ? label.minX : -1;
}

static void screenCheck(NSView *menu, NSView *anchor, NSString *name) {
    NSWindow *window=menu.window;
    NSRect m=[window convertRectToScreen:[menu convertRect:menu.bounds toView:nil]];
    NSRect a=[window convertRectToScreen:[anchor convertRect:anchor.bounds toView:nil]];
    BOOL (^visible)(NSPoint)=^BOOL(NSPoint p) {
        for (NSScreen *screen in NSScreen.screens) if (NSPointInRect(p,NSInsetRect(screen.visibleFrame,-0.5,-0.5))) return YES;
        return NO;
    };
    if (!visible(NSMakePoint(NSMidX(a),NSMidY(a)))) {
        skip(name,[NSString stringWithFormat:@"anchor is offscreen at %@",NSStringFromRect(a)]);
        return;
    }
    BOOL inside=visible(NSMakePoint(NSMinX(m)+0.5,NSMinY(m)+0.5)) && visible(NSMakePoint(NSMaxX(m)-0.5,NSMinY(m)+0.5)) &&
                visible(NSMakePoint(NSMinX(m)+0.5,NSMaxY(m)-0.5)) && visible(NSMakePoint(NSMaxX(m)-0.5,NSMaxY(m)-0.5));
    check(inside,name,[NSString stringWithFormat:@"menu %@ anchor %@",NSStringFromRect(m),NSStringFromRect(a)]);
}

static void reachLast(ToolbarDropdown *menu, NSString *name) {
    NSClipView *clip=menu.contentView;
    DropdownRow *last=menu.rows.lastObject;
    BOOL overflow=NSHeight(menu.documentView.frame)>NSHeight(clip.bounds)+0.5;
    if (overflow) {
        BOOL hiddenAtFirst=!NSContainsRect(clip.documentVisibleRect,last.frame);
        NSUInteger steps=wheelToEnd(menu,NO);
        BOOL shown=NSContainsRect(clip.documentVisibleRect,last.frame);
        CGFloat bottomGap=NSMaxY(clip.documentVisibleRect)-NSMaxY(last.frame);
        check(hiddenAtFirst && shown && hitReaches(last),[name stringByAppendingString:@" last group reachable by scrolling"],
            [NSString stringWithFormat:@"%lu wheel steps of 3 lines; document %.0f pt in a %.0f pt viewport; %.0f pt below the last row",
                (unsigned long)steps,NSHeight(menu.documentView.frame),NSHeight(clip.bounds),bottomGap]);
        info([name stringByAppendingString:@" scroll affordance"],[NSString stringWithFormat:@"vertical scroller %@ before scrolling (overlay, autohides); no arrow or fade marks hidden rows",
            menu.verticalScroller.hidden ? @"hidden" : @"present"]);
    } else {
        check(NSContainsRect(clip.documentVisibleRect,last.frame) && hitReaches(last),
            [name stringByAppendingString:@" last row visible without scrolling"],
            [NSString stringWithFormat:@"menu %.0f pt tall",NSHeight(menu.frame)]);
    }
}

#pragma mark - Menus

static ShellView *shell;
static NSWindow *window;

static void resize(CGFloat w, CGFloat h) {
    [window setContentSize:NSMakeSize(w,h)];
    [shell layoutSubtreeIfNeeded];
    [shell layout];
}

static void groupMenu(NSString *set, NSString *size, BOOL measure, NSString *previewName) {
    NSArray *names=groupsFor(set);
    NSString *name=[NSString stringWithFormat:@"groups/%@/%@",set,size];
    [shell apply:applyData(names)];
    [shell layoutSubtreeIfNeeded];
    DropdownAnchor *anchor=(DropdownAnchor *)[shell viewWithTag:35];
    [shell showGroups:anchor];
    ToolbarDropdown *menu=shell.dropdown;
    if (!menu) { check(NO,[name stringByAppendingString:@" opens"],@"no dropdown"); return; }
    [menu layoutSubtreeIfNeeded];
    CGFloat width=NSWidth(menu.frame);
    check(menu.rows.count==names.count+1,[name stringByAppendingString:@" rows"],
        [NSString stringWithFormat:@"%lu rows for %lu groups",(unsigned long)menu.rows.count,(unsigned long)names.count]);
    NSRect a=[anchor convertRect:anchor.bounds toView:shell];
    check(NSContainsRect(shell.bounds,menu.frame) && NSMaxY(menu.frame)<=NSMinY(a)+0.5,
        [name stringByAppendingString:@" inside window, below launcher"],
        [NSString stringWithFormat:@"menu %@ in %@, launcher %@",NSStringFromRect(menu.frame),NSStringFromRect(shell.bounds),NSStringFromRect(a)]);
    BOOL fullRows=YES;
    for (DropdownRow *row in menu.rows) if (NSMinX(row.frame)!=0 || fabs(NSWidth(row.frame)-width)>0.5) fullRows=NO;
    check(fullRows && fabs(NSWidth(menu.contentView.bounds)-NSWidth(menu.documentView.frame))<0.5 && !menu.hasHorizontalScroller,
        [name stringByAppendingString:@" rows span the menu"],[NSString stringWithFormat:@"menu %.0f pt, document %.0f pt",width,NSWidth(menu.documentView.frame)]);
    // Duplicate and unnamed groups keep separate rows bound to their own tabs.
    NSMutableArray *rtlStarts=[NSMutableArray array];
    for (NSUInteger i=0;i<menu.rows.count;i++) {
        DropdownRow *row=menu.rows[i];
        NSString *rowName=[NSString stringWithFormat:@"%@ row %lu",name,(unsigned long)i];
        CGFloat start=checkRowLabel(row,rowName,i>0);
        if (i>0) {
            NSString *expected=[names[i-1] length] ? names[i-1] : @"Unnamed group";
            if (![row.title isEqual:expected]) check(NO,[rowName stringByAppendingString:@" title"],[NSString stringWithFormat:@"%@ != %@",row.title,expected]);
            if (rtlText(expected) && start>=0) [rtlStarts addObject:[NSString stringWithFormat:@"%@ starts %.1f",row.title,start]];
        }
    }
    if (rtlStarts.count) {
        BOOL left=YES;
        for (NSUInteger i=1;i<menu.rows.count;i++) {
            NSString *expected=[names[i-1] length] ? names[i-1] : @"Unnamed group";
            if (!rtlText(expected)) continue;
            Ink ink=inkIn(rasterize(menu.rows[i]),40,width,opaqueInk);
            if (ink.minX>52) left=NO;
        }
        check(left,[name stringByAppendingString:@" RTL labels start at the text column"],[rtlStarts componentsJoinedByString:@"; "]);
    }
    if (measure) {
        DropdownRow *create=menu.rows.firstObject;
        target(@"group menu width",width,241,0.5,@"pt");
        target(@"create row height",NSHeight(create.frame),49,1,@"pt");
        check([create.shortcut isEqual:@"⌃⌘P"],@"create row hint",create.shortcut ?: @"(none)");
        Raster cr=rasterize(create);
        Ink icon=inkIn(cr,10,44,opaqueInk);
        info(@"create icon",[NSString stringWithFormat:@"plus.square.on.square drawn %.1f×%.1f pt ink, centre x %.1f",icon.maxX-icon.minX,icon.maxY-icon.minY,(icon.minX+icon.maxX)/2]);
        target(@"create icon centre x",(icon.minX+icon.maxX)/2,28,1,@"pt");
        NSView *divider=nil;
        for (NSView *v in menu.documentView.subviews) if (![v isKindOfClass:DropdownRow.class]) divider=v;
        if (divider) {
            DropdownRow *next=menu.rows[1];
            info(@"divider",[NSString stringWithFormat:@"%.1f pt thick, %.0f pt wide (menu %.0f), %.0f pt below create row, %.0f pt above first group",
                NSHeight(divider.frame),NSWidth(divider.frame),width,NSMinY(divider.frame)-NSMaxY(create.frame),NSMinY(next.frame)-NSMaxY(divider.frame)]);
            target(@"divider thickness",NSHeight(divider.frame),1,0.5,@"pt");
        }
        DropdownRow *row=menu.rows[1];
        target(@"group row height",NSHeight(row.frame),28,0.5,@"pt");
        Raster rr=rasterize(row);
        Ink dot=inkIn(rr,10,44,colorTest(groupColor(colorNames()[0]),40));
        target(@"color dot diameter",dot.maxX-dot.minX,13,1,@"pt");
        target(@"color dot centre x",(dot.minX+dot.maxX)/2,28,1,@"pt");
        Ink text=inkIn(rr,40,width,opaqueInk);
        target(@"text start x",text.minX,48,1.5,@"pt");
        // Compare the row's edges with an empty point of the fill; colour values shift with
        // the bitmap's colour space, so only uniformity and opacity are asserted.
        menu.highlight=row;
        Raster hr=rasterize(row);
        const unsigned char *ref=pixel(hr,(NSInteger)(42*hr.scale),(NSInteger)(2*hr.scale));
        BOOL filled=ref[3]>200;
        CGFloat probes[4][2]={{0.25,NSHeight(row.bounds)/2},{width-0.25,NSHeight(row.bounds)/2},{width/2,0.25},{width/2,NSHeight(row.bounds)-0.25}};
        for (int i=0;i<4;i++) filled=filled && pixelNear(hr,probes[i][0],probes[i][1],ref[0],ref[1],ref[2],6) &&
            pixel(hr,MIN(hr.w-1,(NSInteger)(probes[i][0]*hr.scale)),MIN(hr.h-1,(NSInteger)(probes[i][1]*hr.scale)))[3]>200;
        Raster plain=rasterize(menu.rows[2]);
        filled=filled && pixel(plain,0,(NSInteger)(14*plain.scale))[3]<20;
        check(filled,@"hover fills the whole row",[NSString stringWithFormat:@"all four edges of the %.0f×%.0f row match the fill rgb(%d,%d,%d); unhovered rows stay clear",
            width,NSHeight(row.bounds),ref[0],ref[1],ref[2]]);
        NSColor *bg=[menu.backgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        info(@"menu surface",[NSString stringWithFormat:@"rgb(%.0f,%.0f,%.0f), corner radius %.0f pt, top inset %.0f pt, bottom inset 11 pt",
            bg.redComponent*255,bg.greenComponent*255,bg.blueComponent*255,menu.layer.cornerRadius,NSMinY(create.frame)]);
        check(bg.redComponent<0.2 && bg.greenComponent<0.2 && bg.blueComponent<0.2 && menu.layer.cornerRadius>=8 && menu.layer.masksToBounds,
            @"dark rounded surface",@"background darker than 20% and corner radius ≥ 8 pt with masking");
        info(@"hit targets",[NSString stringWithFormat:@"launcher %.0f×%.0f pt, create row %.0f×%.0f pt, group rows %.0f×%.0f pt",
            NSWidth(anchor.frame),NSHeight(anchor.frame),width,NSHeight(create.frame),width,NSHeight(row.frame)]);
        menu.highlight=nil;
    }
    if (previewName && [set isEqual:@"six"]) menu.highlight=menu.rows[2];
    if (previewName && ![set isEqual:@"forty"]) preview(shell,previewName);
    reachLast(menu,name);
    if (previewName && [set isEqual:@"forty"]) { menu.highlight=menu.rows.lastObject; preview(shell,previewName); }
    // The last group's submenu opens and selects its own tab.
    DropdownRow *last=menu.rows.lastObject;
    if (names.count) {
        press(last);
        ToolbarDropdown *page=shell.dropdown;
        BOOL opened=page && page.page!=page.root && page.rows.count==2;
        if (opened) press(page.rows.lastObject);
        NSString *expected=[NSString stringWithFormat:@"select\t1\t%lu",(unsigned long)names.count+1];
        check(opened && [lastCommand isEqual:expected],[name stringByAppendingString:@" last group selects its tab"],
            [NSString stringWithFormat:@"%@",[lastCommand stringByReplacingOccurrencesOfString:@"\t" withString:@" "] ?: @"no command"]);
    }
    if ([set isEqual:@"six"]) {
        NSMutableArray *chosen=[NSMutableArray array];
        for (NSUInteger i=1;i<=2;i++) {
            [shell showGroups:anchor];
            press(shell.dropdown.rows[i]);
            if (shell.dropdown.rows.count==2) press(shell.dropdown.rows.lastObject);
            [chosen addObject:[lastCommand stringByReplacingOccurrencesOfString:@"\t" withString:@" "] ?: @"none"];
        }
        check(![chosen[0] isEqual:chosen[1]],[name stringByAppendingString:@" duplicate names select different tabs"],[chosen componentsJoinedByString:@" / "]);
        [shell showGroups:anchor];
        NSArray *labels=@[shell.dropdown.rows[1].accessibilityLabel ?: @"",shell.dropdown.rows[2].accessibilityLabel ?: @""];
        info([name stringByAppendingString:@" duplicate accessibility labels"],[NSString stringWithFormat:@"%@ / %@ (only the colour dot differs)",labels[0],labels[1]]);
    }
    [shell.dropdown removeFromSuperview];
}

static void threeDotMenu(NSString *size, NSString *previewName) {
    NSString *name=[@"three-dot/" stringByAppendingString:size];
    DropdownAnchor *anchor=(DropdownAnchor *)[shell viewWithTag:30];
    [shell browserMenu:anchor];
    ToolbarDropdown *menu=shell.dropdown;
    NSRect a=[anchor convertRect:anchor.bounds toView:shell];
    CGFloat width=NSWidth(menu.frame);
    check(menu.rows.count==5 && NSContainsRect(shell.bounds,menu.frame) && NSMaxY(menu.frame)<=NSMinY(a)+0.5,
        [name stringByAppendingString:@" inside window, below button"],
        [NSString stringWithFormat:@"menu %@ in %@; right edge %.0f vs button %.0f",NSStringFromRect(menu.frame),NSStringFromRect(shell.bounds),NSMaxX(menu.frame),NSMaxX(a)]);
    for (NSUInteger i=0;i<menu.rows.count;i++)
        checkRowLabel(menu.rows[i],[NSString stringWithFormat:@"%@ row %lu",name,(unsigned long)i],NO);
    Raster first=rasterize(menu.rows.firstObject);
    Ink icon=inkIn(first,10,44,opaqueInk);
    info([name stringByAppendingString:@" geometry"],[NSString stringWithFormat:@"width %.0f pt, rows %.0f pt, icon centre x %.1f, button %.0f×%.0f pt",
        width,NSHeight(menu.rows.firstObject.frame),(icon.minX+icon.maxX)/2,NSWidth(a),NSHeight(a)]);
    if (previewName) preview(shell,previewName);
    [menu removeFromSuperview];
}

// Long localized-length labels beside shortcut hints, through the same presenter.
static void longLabelMenu(NSString *size, NSString *previewName) {
    NSString *name=[@"long-labels/" stringByAppendingString:size];
    DropdownAnchor *anchor=(DropdownAnchor *)[shell viewWithTag:30];
    CGFloat width=MIN(265,NSWidth(shell.bounds)-12);
    // Pick a title that overflows only once the hint is subtracted.
    NSString *shortcut=@"⇧⌘T";
    CGFloat available=width-68-ceil([shortcut sizeWithAttributes:rowFont()].width)-9;
    NSMutableString *edge=[NSMutableString stringWithString:@"Reopen"];
    while ([edge sizeWithAttributes:rowFont()].width<available+12) [edge appendString:@" tab"];
    NSArray *titles=@[@"Wiederherstellen des zuletzt geschlossenen Tabs und Fensters",edge,
        @"إعادة فتح علامة التبويب المغلقة مؤخرًا مع النوافذ",@"最近閉じたタブとウィンドウをもう一度開く",@"Short"];
    NSArray *keys=@[@"⇧⌘T",shortcut,@"⌥⇧⌘⌫",@"⌃⌘P",@"⌘N"];
    NSMenu *custom=[NSMenu new];
    for (NSUInteger i=0;i<titles.count;i++) {
        NSMenuItem *item=[custom addItemWithTitle:titles[i] action:@selector(menuCommand:) keyEquivalent:@""];
        item.target=shell; item.tag=99; item.toolTip=keys[i]; item.image=dropdownIcon(@"plus.square");
    }
    [shell displayDropdown:custom anchor:anchor];
    ToolbarDropdown *menu=shell.dropdown;
    for (NSUInteger i=0;i<menu.rows.count;i++)
        checkRowLabel(menu.rows[i],[NSString stringWithFormat:@"%@ row %lu",name,(unsigned long)i],NO);
    if (previewName) preview(shell,previewName);
    [menu removeFromSuperview];
}

static void stripChips(NSString *size) {
    NSArray *names=groupsFor(@"forty");
    [shell apply:applyData(names)];
    [shell layoutSubtreeIfNeeded];
    NSString *name=[@"chips/forty/" stringByAppendingString:size];
    GroupButton *lastChip=nil;
    CGFloat minChip=CGFLOAT_MAX;
    for (NSView *v in shell.strip.subviews) if ([v isKindOfClass:GroupButton.class]) { lastChip=(GroupButton *)v; minChip=MIN(minChip,NSWidth(v.frame)); }
    NSUInteger steps=stripWheelToEnd(shell.viewport);
    [shell updateChipVisibility:nil];
    check(lastChip && !lastChip.hidden && NSContainsRect(shell.viewport.bounds,lastChip.frame) && hitReaches(lastChip),
        [name stringByAppendingString:@" last chip reachable by scrolling"],
        [NSString stringWithFormat:@"%lu wheel steps; strip %.0f pt in a %.0f pt viewport; chip %@",(unsigned long)steps,
            NSWidth(shell.strip.frame),NSWidth(shell.viewport.bounds),NSStringFromRect(lastChip.frame)]);
    info([name stringByAppendingString:@" chip targets"],[NSString stringWithFormat:@"chips %.0f–110 pt wide, %.0f pt tall hit area, %.0f pt tall pill",
        minChip,NSHeight(lastChip.frame),NSHeight(lastChip.frame)-14]);
}

static void edgeCases(void) {
    NSScreen *screen=NSScreen.mainScreen;
    NSRect vis=screen.visibleFrame;
    info(@"screen",[NSString stringWithFormat:@"%lu screen(s); main frame %@, visible %@, scale %.0f",(unsigned long)NSScreen.screens.count,
        NSStringFromRect(screen.frame),NSStringFromRect(vis),screen.backingScaleFactor]);
    CGFloat w=800,h=600;
    NSDictionary *places=@{
        @"top-left":[NSValue valueWithPoint:NSMakePoint(NSMinX(vis),NSMaxY(vis)-h)],
        @"top-right":[NSValue valueWithPoint:NSMakePoint(NSMaxX(vis)-w,NSMaxY(vis)-h)],
        @"bottom-left":[NSValue valueWithPoint:NSMakePoint(NSMinX(vis),NSMinY(vis))],
        @"bottom-right":[NSValue valueWithPoint:NSMakePoint(NSMaxX(vis)-w,NSMinY(vis))],
        @"overhang-left":[NSValue valueWithPoint:NSMakePoint(NSMinX(vis)-(w-220),NSMinY(vis)+40)],
        @"overhang-right":[NSValue valueWithPoint:NSMakePoint(NSMaxX(vis)-220,NSMinY(vis)+40)]};
    [shell apply:applyData(groupsFor(@"six"))];
    for (NSString *place in @[@"top-left",@"top-right",@"bottom-left",@"bottom-right",@"overhang-left",@"overhang-right"]) {
        NSPoint origin=[places[place] pointValue];
        [window setFrame:NSMakeRect(origin.x,origin.y,w,h) display:YES];
        [shell layoutSubtreeIfNeeded]; [shell layout];
        info([@"edge/" stringByAppendingString:place],[NSString stringWithFormat:@"window %@",NSStringFromRect(window.frame)]);
        DropdownAnchor *dots=(DropdownAnchor *)[shell viewWithTag:30];
        [shell browserMenu:dots];
        screenCheck(shell.dropdown,dots,[NSString stringWithFormat:@"edge/%@ three-dot menu onscreen",place]);
        [shell.dropdown removeFromSuperview];
        DropdownAnchor *groups=(DropdownAnchor *)[shell viewWithTag:35];
        [shell showGroups:groups];
        screenCheck(shell.dropdown,groups,[NSString stringWithFormat:@"edge/%@ group menu onscreen",place]);
        [shell.dropdown removeFromSuperview];
    }
}

int main(void) {
 @autoreleasepool {
    alarm(120);
    results=[NSMutableString string];
    outDir=NSProcessInfo.processInfo.environment[@"MENU_LAYOUT_OUT"];
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [NSApp finishLaunching];
    ShellSetCommandSink(sink);
    window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,800,600)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    window.minSize=NSMakeSize(440,280);
    shell=[[ShellView alloc] initWithFrame:window.contentView.bounds];
    window.contentView=shell;
    [window center];
    [window orderFrontRegardless];
    NSArray *sizes=@[@[@440,@280],@[@800,@600],@[@1440,@900]];
    for (NSArray *size in sizes) {
        CGFloat w=[size[0] doubleValue], h=[size[1] doubleValue];
        resize(w,h);
        NSString *label=[NSString stringWithFormat:@"%.0fx%.0f",NSWidth(shell.bounds),NSHeight(shell.bounds)];
        if (NSWidth(shell.bounds)!=w || NSHeight(shell.bounds)!=h)
            info(@"window size",[NSString stringWithFormat:@"requested %.0fx%.0f, got %@",w,h,label]);
        for (NSString *set in @[@"zero",@"one",@"six",@"forty"]) {
            BOOL measure=[set isEqual:@"six"] && w==800;
            NSString *png=nil;
            if ([set isEqual:@"six"] && w==800) png=@"groups-six-800.png";
            if ([set isEqual:@"forty"] && w==440) png=@"groups-forty-440x280-scrolled.png";
            if ([set isEqual:@"six"] && w==440) png=@"groups-six-440x280.png";
            groupMenu(set,label,measure,png);
        }
        [shell apply:applyData(groupsFor(@"six"))];
        threeDotMenu(label,w==440 ? @"three-dot-440x280.png" : nil);
        longLabelMenu(label,w==440 ? @"long-labels-440x280.png" : nil);
        stripChips(label);
    }
    edgeCases();
    printf("SUMMARY\tpass %d\tfail %d\tmatch %d\tdeviate %d\tuntested %d\n",passes,failures,matches,deviations,untested);
    [results appendFormat:@"SUMMARY\tpass %d\tfail %d\tmatch %d\tdeviate %d\tuntested %d\n",passes,failures,matches,deviations,untested];
    if (outDir.length) [results writeToFile:[outDir stringByAppendingPathComponent:@"results.tsv"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    BOOL strict=[NSProcessInfo.processInfo.environment[@"MENU_LAYOUT_STRICT"] isEqual:@"1"];
    [window orderOut:nil];
    return failures || (strict && deviations) ? 1 : 0;
 }
}
