#import <AppKit/AppKit.h>

static NSString *decode(NSString *s) {
    NSMutableData *d = [NSMutableData data];
    for (NSUInteger i=0; i+1<s.length; i+=2) {
        unsigned n=0;
        [[NSScanner scannerWithString:[s substringWithRange:NSMakeRange(i,2)]] scanHexInt:&n];
        unsigned char c=(unsigned char)n; [d appendBytes:&c length:1];
    }
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
}
static NSString *encode(NSString *s) {
    NSData *d=[s dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *b=d.bytes;
    NSMutableString *r=[NSMutableString string];
    for (NSUInteger i=0;i<d.length;i++) [r appendFormat:@"%02x",b[i]];
    return r;
}
static void (*commandSink)(const char *);
void ShellSetCommandSink(void (*sink)(const char *)) { commandSink=sink; }
static void emit(NSArray *a) {
    NSString *line=[a componentsJoinedByString:@"\t"];
    if (commandSink) commandSink(line.UTF8String);
    else { puts(line.UTF8String); fflush(stdout); }
}
#import "Shell.h"
#include "DragIndex.h"
static NSColor *shade(CGFloat r, CGFloat g, CGFloat b) {
    return [NSColor colorWithSRGBRed:r/255 green:g/255 blue:b/255 alpha:1];
}
static NSColor *surface(void) { return shade(53,53,53); }
@interface TabButton : NSButton
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,copy) NSString *tid;
@end
@implementation TabButton
-(void)drawRect:(NSRect)dirty {
    NSRect r=self.bounds;
    BOOL active=[self.tid isEqual:self.shell.selected];
    if (active) {
        NSBezierPath *p=[NSBezierPath bezierPath];
        [p moveToPoint:NSMakePoint(0,0)];
        [p curveToPoint:NSMakePoint(8,10) controlPoint1:NSMakePoint(6,0) controlPoint2:NSMakePoint(8,4)];
        [p lineToPoint:NSMakePoint(8,20)];
        [p curveToPoint:NSMakePoint(19,30) controlPoint1:NSMakePoint(8,28) controlPoint2:NSMakePoint(12,30)];
        [p lineToPoint:NSMakePoint(r.size.width-19,30)];
        [p curveToPoint:NSMakePoint(r.size.width-8,20) controlPoint1:NSMakePoint(r.size.width-12,30) controlPoint2:NSMakePoint(r.size.width-8,28)];
        [p lineToPoint:NSMakePoint(r.size.width-8,10)];
        [p curveToPoint:NSMakePoint(r.size.width,0) controlPoint1:NSMakePoint(r.size.width-8,4) controlPoint2:NSMakePoint(r.size.width-6,0)];
        [p closePath]; [surface() setFill]; [p fill];
    }
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:NSColor.whiteColor};
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSMakeRect(15,0,MAX(0,r.size.width-38),30));
    [self.title drawAtPoint:NSMakePoint(16,8) withAttributes:attrs];
    [NSGraphicsContext restoreGraphicsState];
    if (active) [@"×" drawAtPoint:NSMakePoint(r.size.width-24,7) withAttributes:attrs];
}
-(void)mouseDown:(NSEvent *)e {
    NSPoint start=e.locationInWindow;
    while (YES) {
        NSEvent *n=[self.window nextEventMatchingMask:NSEventMaskLeftMouseUp|NSEventMaskLeftMouseDragged];
        if (!n) return;
        if (n.type==NSEventTypeLeftMouseUp) {
            NSPoint p=n.locationInWindow;
            if (fabs(p.x-start.x)>5 || fabs(p.y-start.y)>5) {
                NSPoint screen=[self.window convertPointToScreen:p];
                for (NSWindow *w in NSApp.windows) {
                    if (![w isVisible] || !NSPointInRect(screen,w.frame) || ![w.contentView isKindOfClass:ShellView.class]) continue;
                    ShellView *dest=(ShellView *)w.contentView;
                    NSPoint q=[dest.strip convertPoint:[w convertPointFromScreen:screen] fromView:nil];
                    NSMutableArray<NSNumber *> *centers=[NSMutableArray array];
                    NSMutableArray<NSString *> *ids=[NSMutableArray array];
                    for (NSView *v in dest.strip.subviews) if ([v isKindOfClass:TabButton.class]) {
                        [centers addObject:@(NSMidX(v.frame))];
                        [ids addObject:((TabButton *)v).tid];
                    }
                    size_t count=ids.count;
                    double *positions=calloc(MAX(count,1),sizeof(double));
                    const char **names=calloc(MAX(count,1),sizeof(char *));
                    for (size_t i=0;i<count;i++) { positions[i]=centers[i].doubleValue; names[i]=ids[i].UTF8String; }
                    BOOL same=[dest.wid isEqual:self.shell.wid];
                    NSUInteger index=shell_insertion_index(positions,names,count,self.tid.UTF8String,same,q.x);
                    free(positions); free(names);
                    if (same) {
                        emit(@[@"move",dest.wid,self.tid,@(index).stringValue]);
                    } else emit(@[@"moveto",self.shell.wid,self.tid,dest.wid,@(index).stringValue]);
                    break;
                }
            } else {
                self.shell.stripFocus=YES;
                [self.window makeFirstResponder:self.shell];
                emit(@[@"select",self.shell.wid,self.tid]);
            }
            return;
        }
    }
}
-(void)otherMouseDown:(NSEvent *)e {
    if (e.buttonNumber==2) emit(@[@"close",self.shell.wid,self.tid]);
}
-(void)rightMouseDown:(NSEvent *)e {
    NSMenu *m=[NSMenu new];
    NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:@"Close Tab" action:@selector(closeTab:) keyEquivalent:@""];
    item.target=self; [m addItem:item]; [NSMenu popUpContextMenu:m withEvent:e forView:self];
}
-(void)closeTab:(id)sender { emit(@[@"close",self.shell.wid,self.tid]); }
@end
@interface NewTabView : NSView
@property(nonatomic,weak) ShellView *shell;
@end
@implementation NewTabView
-(void)drawRect:(NSRect)dirty {
    [surface() setFill]; NSRectFill(dirty);
    NSString *logo=@"Google";
    NSDictionary *a=@{NSFontAttributeName:[NSFont systemFontOfSize:88 weight:NSFontWeightMedium],NSForegroundColorAttributeName:NSColor.whiteColor};
    NSSize size=[logo sizeWithAttributes:a];
    CGFloat y=self.bounds.size.height*0.76;
    [logo drawAtPoint:NSMakePoint((self.bounds.size.width-size.width)/2,y) withAttributes:a];
    CGFloat width=MIN(740,MAX(20,self.bounds.size.width-48));
    [[NSColor colorWithWhite:0.98 alpha:1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect((self.bounds.size.width-width)/2,y-62,width,48) xRadius:24 yRadius:24] fill];
}
-(void)layout {
    [super layout];
    CGFloat width=MIN(740,MAX(20,self.bounds.size.width-48));
    for (NSView *v in self.subviews) v.frame=NSMakeRect((self.bounds.size.width-width)/2+20,self.bounds.size.height*0.76-54,width-40,32);
}
-(void)submit:(NSTextField *)field {
    self.shell.address.stringValue=field.stringValue;
    [self.shell performSelector:@selector(navigate:) withObject:field];
}
-(instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        NSTextField *field=[NSTextField new];
        field.bordered=NO; field.drawsBackground=NO;
        field.placeholderString=@"Search Google or type a URL";
        field.font=[NSFont systemFontOfSize:16];
        field.target=self; field.action=@selector(submit:); [self addSubview:field];
    } return self;
}
@end
@implementation ShellView
-(BOOL)acceptsFirstResponder { return YES; }
-(void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.keyMonitor) { [NSEvent removeMonitor:self.keyMonitor]; self.keyMonitor=nil; }
    if (!self.window) return;
    __weak ShellView *weakSelf=self;
    self.keyMonitor=[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        ShellView *view=weakSelf;
        if (view && event.window==view.window && [view key:event]) return nil;
        return event;
    }];
}
-(void)dealloc {
    if (_keyMonitor) [NSEvent removeMonitor:_keyMonitor];
}
-(instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.wantsLayer=YES;
        self.layer.backgroundColor=surface().CGColor;
        self.strip=[NSView new]; [self addSubview:self.strip];
        self.address=[NSTextField new]; self.address.placeholderString=@"Search Google or type a URL";
        self.address.bordered=NO; self.address.drawsBackground=NO;
        self.address.textColor=NSColor.whiteColor; self.address.font=[NSFont systemFontOfSize:14];
        self.address.delegate=self; self.address.target=self; self.address.action=@selector(navigate:);
        [self addSubview:self.address];
        NSArray *titles=@[@"‹",@"›",@"↻"];
        for (NSUInteger i=0;i<titles.count;i++) {
            NSButton *button=[NSButton buttonWithTitle:titles[i] target:self action:@selector(pageControl:)];
            button.tag=21+i; button.toolTip=(@[@"Back",@"Forward",@"Reload"])[i];
            [self addSubview:button];
        }
        self.bookmarkNodes=@[];
        NSButton *book=[NSButton buttonWithTitle:@"Bookmarks ▾" target:self action:@selector(bookmarks:)];
        book.bordered=NO; book.frame=NSMakeRect(16,0,130,20); book.tag=10; [self addSubview:book];
        self.content=[NSView new]; [self addSubview:self.content];
    } return self;
}
-(void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    CGFloat h=self.bounds.size.height,w=self.bounds.size.width;
    [shade(5,5,5) setFill]; NSRectFill(NSMakeRect(0,h-36,w,36));
    [shade(32,33,36) setFill];
    NSBezierPath *bar=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(110,h-76,MAX(20,w-120),34) xRadius:17 yRadius:17]; [bar fill];
    if (self.address.currentEditor) {
        [shade(113,218,235) setStroke]; bar.lineWidth=2; [bar stroke];
    }
    [shade(100,100,100) setFill]; NSRectFill(NSMakeRect(0,h-106,w,1));
}
-(void)layout {
    [super layout];
    CGFloat w=self.bounds.size.width,h=self.bounds.size.height;
    self.strip.frame=NSMakeRect(8,h-36,MAX(0,w-16),36);
    self.address.frame=NSMakeRect(116,h-69,MAX(20,w-132),24);
    for (NSButton *button in self.subviews) if ([button isKindOfClass:NSButton.class] && button.tag >= 21 && button.tag <= 23)
        button.frame=NSMakeRect(8+(button.tag-21)*34,h-73,32,28);
    [self viewWithTag:10].frame=NSMakeRect(16,h-99,130,20);
    self.content.frame=NSMakeRect(0,0,w,MAX(0,h-106));
    [self rebuild];
}
-(void)rebuild {
    for (NSView *v in self.strip.subviews.copy) [v removeFromSuperview];
    CGFloat width=MIN(190,MAX(30,(self.strip.bounds.size.width-68)/MAX(1,self.tabs.count)));
    NSButton *search=[NSButton buttonWithTitle:@"⌄" target:self action:@selector(searchTabs:)];
    search.bordered=NO; search.contentTintColor=NSColor.whiteColor; search.frame=NSMakeRect(0,0,30,30); [self.strip addSubview:search];
    NSUInteger i=0;
    for (NSArray *t in self.tabs) {
        TabButton *b=[[TabButton alloc] initWithFrame:NSMakeRect(32+i*width,0,width-3,30)];
        b.shell=self; b.tid=t[0]; b.title=[t[1] length] ? t[1] : @"New Tab";
        if ([t[3] length]) {
            NSString *color=t[4];
            NSDictionary *colors=@{@"blue":NSColor.systemBlueColor, @"red":NSColor.systemRedColor,
                @"green":NSColor.systemGreenColor, @"yellow":NSColor.systemYellowColor,
                @"purple":NSColor.systemPurpleColor};
            NSColor *c=colors[color.lowercaseString] ?: NSColor.systemGrayColor;
            NSMutableAttributedString *title=[[NSMutableAttributedString alloc] initWithString:[@"● " stringByAppendingString:b.title]];
            [title addAttribute:NSForegroundColorAttributeName value:c range:NSMakeRange(0,1)];
            b.attributedTitle=title;
            b.toolTip=t[3];
        }
        b.bordered=NO; b.lineBreakMode=NSLineBreakByTruncatingTail;
        if ([b.tid isEqual:self.selected]) b.state=NSControlStateValueOn;
        [self.strip addSubview:b]; i++;
    }
    NSButton *plus=[[NSButton alloc] initWithFrame:NSMakeRect(32+i*width,0,32,30)];
    plus.bordered=NO; plus.contentTintColor=NSColor.whiteColor; plus.title=@"+"; plus.target=self; plus.action=@selector(newTab:); [self.strip addSubview:plus];
}
-(void)apply:(NSArray *)p {
    NSString *old=self.selected;
    self.wid=p[1]; self.selected=p[2];
    NSMutableArray *tabs=[NSMutableArray array];
    for (NSUInteger i=3;i<p.count;i++) {
        NSArray *f=[p[i] componentsSeparatedByString:@"|"];
        if (f.count==5) [tabs addObject:@[f[0],decode(f[1]),decode(f[2]),decode(f[3]),decode(f[4])]];
    }
    self.tabs=tabs;
    NSString *url=@"";
    for (NSArray *t in tabs) if ([t[0] isEqual:self.selected]) url=t[2];
    if (![old isEqual:self.selected] || !self.address.currentEditor) self.address.stringValue=url;
    [self rebuild];
    for (NSView *v in self.content.subviews.copy) if ([v isKindOfClass:NewTabView.class]) [v removeFromSuperview];
    if (!url.length) {
        NewTabView *overlay=[[NewTabView alloc] initWithFrame:self.content.bounds];
        overlay.shell=self;
        overlay.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [self.content addSubview:overlay];
    }
}
-(void)searchTabs:(id)sender {
    NSMenu *menu=[NSMenu new];
    for (NSArray *t in self.tabs) {
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:[t[1] length] ? t[1] : @"New Tab" action:@selector(chooseTab:) keyEquivalent:@""];
        item.target=self; item.representedObject=t[0]; [menu addItem:item];
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,0) inView:sender];
}
-(void)chooseTab:(NSMenuItem *)item {
    self.stripFocus=YES; [self.window makeFirstResponder:self];
    emit(@[@"select",self.wid,item.representedObject]);
}
-(void)pageControl:(NSButton *)sender {
    if (self.selected.length) emit(@[(@[@"back",@"forward",@"reload"])[sender.tag-21],self.wid,self.selected]);
}
-(NSMenu *)bookmarkMenu:(NSArray *)nodes {
    NSMenu *menu=[NSMenu new];
    for (NSDictionary *node in nodes) {
        if (![node isKindOfClass:NSDictionary.class] || ![node[@"title"] isKindOfClass:NSString.class]) continue;
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:node[@"title"] action:nil keyEquivalent:@""];
        if ([node[@"children"] isKindOfClass:NSArray.class]) item.submenu=[self bookmarkMenu:node[@"children"]];
        else if ([node[@"url"] isKindOfClass:NSString.class]) {
            item.target=self; item.action=@selector(openBookmark:); item.representedObject=node[@"url"];
        } else continue;
        [menu addItem:item];
    }
    return menu;
}
-(void)bookmarks:(id)sender {
    NSMenu *menu=[self bookmarkMenu:self.bookmarkNodes ?: @[]];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,0) inView:sender];
}
-(void)openBookmark:(NSMenuItem *)item {
    if (self.selected.length) emit(@[@"nav",self.wid,self.selected,encode(item.representedObject)]);
}
-(void)newTab:(id)sender { emit(@[@"new",self.wid]); }
-(void)navigate:(id)sender {
    if (self.selected.length) emit(@[@"nav",self.wid,self.selected,encode(self.address.stringValue)]);
}
-(void)controlTextDidBeginEditing:(NSNotification *)n { self.stripFocus=NO; }
-(BOOL)key:(NSEvent *)e {
    NSEventModifierFlags f=e.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagOption|NSEventModifierFlagControl);
    NSString *c=e.charactersIgnoringModifiers.lowercaseString;
    if (f==NSEventModifierFlagCommand) {
        if ([c isEqual:@"t"]) { [self newTab:nil]; return YES; }
        if ([c isEqual:@"w"]) { if (self.selected.length) emit(@[@"close",self.wid,self.selected]); return YES; }
        if ([c isEqual:@"n"]) { emit(@[@"window"]); return YES; }
        if ([c isEqual:@"l"]) { self.stripFocus=NO; [self.window makeFirstResponder:self.address]; [self.address selectText:nil]; return YES; }
    }
    if (f==(NSEventModifierFlagCommand|NSEventModifierFlagShift)) {
        if ([c isEqual:@"t"]) { emit(@[@"reopen"]); return YES; }
        if (!self.stripFocus || self.window.firstResponder!=self) return NO;
        int delta=e.keyCode==123 ? -1 : e.keyCode==124 ? 1 : 0;
        if (!delta) return NO;
        NSUInteger i=0;
        for (NSArray *t in self.tabs) {
            if ([t[0] isEqual:self.selected]) {
                NSInteger next=(NSInteger)i+delta;
                if (next>=0 && next<(NSInteger)self.tabs.count) emit(@[@"move",self.wid,self.selected,@(next).stringValue]);
                return YES;
            } i++;
        }
    }
    return NO;
}
@end
@interface Host : NSObject <NSApplicationDelegate,NSWindowDelegate>
@property(nonatomic,strong) NSMutableDictionary *windows;
@property(nonatomic,strong) id monitor;
@end
@implementation Host
-(void)applicationDidFinishLaunching:(NSNotification *)n {
    self.windows=[NSMutableDictionary dictionary];
    NSMenu *menu=[NSMenu new], *app=[NSMenu new];
    NSMenuItem *root=[NSMenuItem new]; [menu addItem:root]; root.submenu=app;
    [app addItemWithTitle:@"Quit Shell" action:@selector(terminate:) keyEquivalent:@"q"];
    NSApp.mainMenu=menu;
    __weak Host *weakSelf=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT,0), ^{
        char *line=NULL; size_t cap=0; ssize_t len;
        while ((len=getline(&line,&cap,stdin))!=-1) {
            if (len && line[len-1]=='\n') line[--len]=0;
            NSString *s=[NSString stringWithUTF8String:line];
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf receive:s]; });
        }
        free(line);
    });
    [NSApp activateIgnoringOtherApps:YES];
}
-(void)receive:(NSString *)s {
    NSArray *p=[s componentsSeparatedByString:@"\t"];
    if (p.count<3 || ![p[0] isEqual:@"S"]) return;
    NSWindow *w=self.windows[p[1]];
    if (!w) {
        w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,720)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
            backing:NSBackingStoreBuffered defer:NO];
        w.title=@"Browser"; w.collectionBehavior=NSWindowCollectionBehaviorFullScreenPrimary;
        w.contentView=[[ShellView alloc] initWithFrame:w.contentView.bounds]; w.delegate=self;
        [w center]; self.windows[p[1]]=w; [w makeKeyAndOrderFront:nil];
    }
    [(ShellView *)w.contentView apply:p];
}
-(void)windowWillClose:(NSNotification *)n {
    NSWindow *w=n.object;
    ShellView *s=(ShellView *)w.contentView;
    emit(@[@"closewindow",s.wid]); [self.windows removeObjectForKey:s.wid];
}
-(BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
@end
#ifndef SHELL_EMBEDDED
int main(void) {
    @autoreleasepool {
        NSApplication *app=NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) Host *host=[Host new];
        app.delegate=host; [app setActivationPolicy:NSApplicationActivationPolicyRegular]; [app run];
    }
    return 0;
}

#endif
