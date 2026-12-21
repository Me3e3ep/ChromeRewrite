// Included once by Shell.m. The host supplies items and a cancel action.
#import "DownloadList.h"

@implementation DownloadItem
@end

static NSString *byteText(int64_t bytes) {
    return [NSByteCountFormatter stringFromByteCount:MAX(bytes,0) countStyle:NSByteCountFormatterCountStyleFile];
}

static BOOL fileExists(DownloadItem *item) {
    return item.file.isFileURL && [NSFileManager.defaultManager fileExistsAtPath:item.file.path];
}

NSString *DownloadStatus(DownloadItem *item) {
    switch (item.state) {
    case DownloadActive:
        if (item.received <= 0) return @"Starting…";
        if (item.expected > 0) return [NSString stringWithFormat:@"%@ of %@",byteText(item.received),byteText(item.expected)];
        return byteText(item.received);
    case DownloadDone:
        return fileExists(item) ? [@"Done · " stringByAppendingString:byteText(item.received)] : @"Moved or deleted";
    case DownloadFailed: return @"Failed";
    case DownloadCancelled: return @"Cancelled";
    }
    return @"";
}

@interface DownloadRows : NSView
@end
@implementation DownloadRows
- (BOOL)isFlipped { return YES; }
@end

@interface DownloadPanel : NSView
@end
@implementation DownloadPanel
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    [NSColor.whiteColor setFill];
    NSRectFill(dirty);
    [[NSColor colorWithWhite:0.88 alpha:1] setFill];
    NSRectFill(NSMakeRect(0,43,NSWidth(self.bounds),1));
    NSRectFill(NSMakeRect(0,NSHeight(self.bounds)-45,NSWidth(self.bounds),1));
}
@end

static const CGFloat DownloadWidth=340, DownloadRow=58, DownloadChrome=88;
static const NSUInteger DownloadVisibleRows=5;

@implementation DownloadList {
    NSScrollView *scroll;
    DownloadRows *rows;
    NSButton *clearButton;
    NSTextField *empty;
}
- (void)loadView {
    DownloadPanel *panel=[[DownloadPanel alloc] initWithFrame:NSMakeRect(0,0,DownloadWidth,DownloadChrome+DownloadRow)];
    panel.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
    self.view=panel;
    NSTextField *title=[NSTextField labelWithString:@"Downloads"];
    title.font=[NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    title.frame=NSMakeRect(16,12,200,20);
    [panel addSubview:title];
    scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,44,DownloadWidth,DownloadRow)];
    scroll.drawsBackground=NO;
    scroll.hasVerticalScroller=YES;
    scroll.autohidesScrollers=YES;
    rows=[[DownloadRows alloc] initWithFrame:NSMakeRect(0,0,DownloadWidth,DownloadRow)];
    scroll.documentView=rows;
    [panel addSubview:scroll];
    empty=[NSTextField labelWithString:@"Files you download appear here."];
    empty.textColor=NSColor.secondaryLabelColor;
    empty.alignment=NSTextAlignmentCenter;
    empty.frame=NSMakeRect(16,20,DownloadWidth-32,18);
    [rows addSubview:empty];
    NSButton *folder=[NSButton buttonWithTitle:@"Open Downloads Folder" target:self action:@selector(openDownloads:)];
    folder.identifier=@"folder";
    folder.bezelStyle=NSBezelStyleRounded;
    [panel addSubview:folder];
    clearButton=[NSButton buttonWithTitle:@"Clear List" target:self action:@selector(clearList:)];
    clearButton.identifier=@"clear";
    clearButton.toolTip=@"Remove finished entries. Files stay in Downloads.";
    clearButton.bezelStyle=NSBezelStyleRounded;
    [panel addSubview:clearButton];
    [self reload];
}
- (void)setItems:(NSArray<DownloadItem *> *)items {
    _items=[items copy];
    if (self.isViewLoaded) [self reload];
}
- (NSButton *)symbol:(NSString *)name label:(NSString *)label identifier:(NSString *)identifier
                  at:(CGFloat)x row:(NSUInteger)index action:(SEL)action {
    NSButton *b=[NSButton buttonWithTitle:@"" target:self action:action];
    b.image=[NSImage imageWithSystemSymbolName:name accessibilityDescription:label];
    b.imagePosition=NSImageOnly;
    b.bordered=NO;
    b.contentTintColor=[NSColor colorWithWhite:0.3 alpha:1];
    b.toolTip=label;
    b.accessibilityLabel=label;
    b.identifier=identifier;
    b.tag=index;
    b.frame=NSMakeRect(x,index*DownloadRow+15,28,28);
    [rows addSubview:b];
    return b;
}
- (void)reload {
    if (!self.isViewLoaded) return;
    for (NSView *old in rows.subviews.copy) if (old!=empty) [old removeFromSuperview];
    NSArray<DownloadItem *> *items=self.items ?: @[];
    empty.hidden=items.count>0;
    BOOL finished=NO;
    for (NSUInteger i=0;i<items.count;i++) {
        DownloadItem *item=items[i];
        CGFloat y=i*DownloadRow;
        if (item.state!=DownloadActive) finished=YES;
        // Finder's icon needs a file. Before WebKit picks a destination, use a generic symbol.
        NSImage *image=item.file.isFileURL ? [NSWorkspace.sharedWorkspace iconForFile:item.file.path] :
            [NSImage imageWithSystemSymbolName:@"doc" accessibilityDescription:nil];
        NSImageView *icon=[NSImageView imageViewWithImage:image];
        icon.frame=NSMakeRect(14,y+13,32,32);
        [rows addSubview:icon];
        NSTextField *name=[NSTextField labelWithString:item.name ?: @"Download"];
        name.font=[NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        name.lineBreakMode=NSLineBreakByTruncatingMiddle;
        name.frame=NSMakeRect(56,y+8,DownloadWidth-56-76,18);
        name.toolTip=item.name;
        [rows addSubview:name];
        CGFloat statusY=y+30;
        if (item.state==DownloadActive) {
            NSProgressIndicator *bar=[[NSProgressIndicator alloc] initWithFrame:NSMakeRect(56,y+28,DownloadWidth-56-76,6)];
            bar.style=NSProgressIndicatorStyleBar;
            bar.controlSize=NSControlSizeSmall;
            bar.indeterminate=item.expected<=0;
            bar.maxValue=1;
            bar.doubleValue=item.expected>0 ? (double)item.received/item.expected : 0;
            if (bar.indeterminate) [bar startAnimation:nil];
            [rows addSubview:bar];
            statusY=y+37;
        }
        NSTextField *status=[NSTextField labelWithString:DownloadStatus(item)];
        status.font=[NSFont systemFontOfSize:11];
        status.textColor=item.state==DownloadFailed ? NSColor.systemRedColor : NSColor.secondaryLabelColor;
        status.frame=NSMakeRect(56,statusY,DownloadWidth-56-76,15);
        status.identifier=@"status";
        [rows addSubview:status];
        NSString *file=item.name ?: @"download";
        if (item.state==DownloadActive) {
            [self symbol:@"xmark.circle" label:[@"Cancel " stringByAppendingString:file] identifier:@"cancel"
                      at:DownloadWidth-48 row:i action:@selector(cancelItem:)];
        } else if (item.state==DownloadDone && fileExists(item)) {
            [self symbol:@"arrow.up.forward.square" label:[@"Open " stringByAppendingString:file] identifier:@"open"
                      at:DownloadWidth-76 row:i action:@selector(openItem:)];
            [self symbol:@"folder" label:[NSString stringWithFormat:@"Show %@ in Finder",file] identifier:@"reveal"
                      at:DownloadWidth-46 row:i action:@selector(revealItem:)];
        }
    }
    clearButton.enabled=finished;
    NSUInteger visible=MAX(1,MIN(items.count,DownloadVisibleRows));
    CGFloat height=DownloadChrome+visible*DownloadRow;
    rows.frame=NSMakeRect(0,0,DownloadWidth,MAX(1,items.count)*DownloadRow);
    scroll.frame=NSMakeRect(0,44,DownloadWidth,visible*DownloadRow);
    self.view.frame=NSMakeRect(0,0,DownloadWidth,height);
    self.preferredContentSize=self.view.frame.size;
    NSButton *folder=nil;
    for (NSView *v in self.view.subviews) if ([v.identifier isEqual:@"folder"]) folder=(NSButton *)v;
    [folder sizeToFit];
    [clearButton sizeToFit];
    folder.frame=NSMakeRect(12,height-37,NSWidth(folder.frame),28);
    clearButton.frame=NSMakeRect(DownloadWidth-12-NSWidth(clearButton.frame),height-37,NSWidth(clearButton.frame),28);
    self.view.needsDisplay=YES;
}
- (DownloadItem *)itemFor:(NSButton *)sender {
    return sender.tag>=0 && (NSUInteger)sender.tag<self.items.count ? self.items[sender.tag] : nil;
}
- (void)cancelItem:(NSButton *)sender {
    DownloadItem *item=[self itemFor:sender];
    if (item.state==DownloadActive && self.cancel) self.cancel(item);
}
- (void)openItem:(NSButton *)sender {
    DownloadItem *item=[self itemFor:sender];
    if (!fileExists(item)) return;
    if (self.open) self.open(item.file);
    else [NSWorkspace.sharedWorkspace openURL:item.file];
}
- (void)revealItem:(NSButton *)sender {
    DownloadItem *item=[self itemFor:sender];
    if (!fileExists(item)) return;
    if (self.reveal) self.reveal(item.file);
    else [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[item.file]];
}
- (void)clearList:(id)sender { if (self.clear) self.clear(); }
- (void)openDownloads:(id)sender {
    if (self.openFolder) { self.openFolder(); return; }
    NSURL *url=[NSFileManager.defaultManager URLForDirectory:NSDownloadsDirectory inDomain:NSUserDomainMask
                                          appropriateForURL:nil create:NO error:nil];
    if (url) [NSWorkspace.sharedWorkspace openURL:url];
}
@end
