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
@interface TabButton : NSButton
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,copy) NSString *tid;
@end
@implementation TabButton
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
        self.layer.backgroundColor=[NSColor colorWithWhite:0.92 alpha:1].CGColor;
        self.strip=[NSView new]; [self addSubview:self.strip];
        self.address=[NSTextField new]; self.address.placeholderString=@"Search Google or type a URL";
        self.address.delegate=self; self.address.target=self; self.address.action=@selector(navigate:);
        [self addSubview:self.address];
        NSArray *titles=@[@"‹",@"›",@"↻"];
        for (NSUInteger i=0;i<titles.count;i++) {
            NSButton *button=[NSButton buttonWithTitle:titles[i] target:self action:@selector(pageControl:)];
            button.tag=21+i; button.toolTip=(@[@"Back",@"Forward",@"Reload"])[i];
            [self addSubview:button];
        }
        self.bookmarkNodes=@[@{@"title":@"Study",@"children":@[@{@"title":@"ChatGPT",@"url":@"https://chatgpt.com"}]}];
        NSButton *book=[NSButton buttonWithTitle:@"Bookmarks ▾" target:self action:@selector(bookmarks:)];
        book.bordered=NO; book.frame=NSMakeRect(16,0,130,20); book.tag=10; [self addSubview:book];
        self.content=[NSView new]; [self addSubview:self.content];
    } return self;
}
-(void)layout {
    [super layout];
    CGFloat w=self.bounds.size.width,h=self.bounds.size.height;
    self.strip.frame=NSMakeRect(10,h-38,w-20,32);
    self.address.frame=NSMakeRect(112,h-72,w-124,26);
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
    search.frame=NSMakeRect(0,0,30,30); [self.strip addSubview:search];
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
        b.bezelStyle=NSBezelStyleRounded; b.lineBreakMode=NSLineBreakByTruncatingTail;
        if ([b.tid isEqual:self.selected]) b.state=NSControlStateValueOn;
        [self.strip addSubview:b]; i++;
    }
    NSButton *plus=[[NSButton alloc] initWithFrame:NSMakeRect(32+i*width,0,32,30)];
    plus.title=@"+"; plus.target=self; plus.action=@selector(newTab:); [self.strip addSubview:plus];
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
    for (NSView *v in self.content.subviews.copy) if (v.tag == 999) [v removeFromSuperview];
    if (!url.length && self.content.subviews.count == 0) {
        NSTextField *label=[NSTextField labelWithString:@"New Tab"];
        label.tag=999; label.font=[NSFont systemFontOfSize:28]; label.frame=NSMakeRect(60,200,220,40);
        [self.content addSubview:label];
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
