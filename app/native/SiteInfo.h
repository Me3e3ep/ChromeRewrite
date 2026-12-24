#import "Theme.h"
// Posted with the removed records' display names, so data held for
// released tabs of those sites goes too.
static NSString *const SiteInfoDataRemoved = @"ChromeRewriteSiteInfoDataRemoved";
// Native site information for the currently displayed WebKit document.
@interface SiteCard : NSView
@end
@implementation SiteCard
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    [ThemeColor(ThemePopup) setFill];
    NSRectFill(self.bounds);
}
// Outline buttons hold a resolved layer color; refresh it with the appearance.
static void SiteOutlines(NSView *root, NSAppearance *appearance) {
    for (NSView *v in root.subviews) {
        if ([v.identifier isEqual:@"outline"]) v.layer.borderColor=ThemeResolved(ThemeAccent,appearance).CGColor;
        SiteOutlines(v,appearance);
    }
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    // Descendants still report the old appearance during this callback.
    SiteOutlines(self,self.effectiveAppearance);
}
@end

@interface SiteInfo : NSViewController
@property(nonatomic,weak) WKWebView *web;
@property(nonatomic,weak) NSPopover *popup;
@property(nonatomic,copy) NSString *heading, *pageTitle;
@property(nonatomic,copy) void (^setPlayback)(BOOL);
@property BOOL paused;
@property(nonatomic,copy) NSString *notificationState;
@property(nonatomic,copy) NSArray<WKWebsiteDataRecord *> *matchedRecords;
@property(nonatomic,copy) NSString *matchedURL, *matchedPanel;
@end

@implementation SiteInfo
- (void)loadView {
    self.view=[[SiteCard alloc] initWithFrame:NSMakeRect(0,0,320,444)];
}
- (NSTextField *)label:(NSString *)text at:(NSRect)rect size:(CGFloat)size {
    NSTextField *label=[NSTextField labelWithString:text ?: @""];
    label.frame=rect;
    label.font=[NSFont systemFontOfSize:size weight:NSFontWeightMedium];
    label.lineBreakMode=NSLineBreakByTruncatingTail;
    label.textColor=ThemeColor(ThemePopupText);
    [self.view addSubview:label];
    return label;
}
- (NSButton *)button:(NSString *)title frame:(NSRect)rect action:(SEL)action {
    NSButton *b=[NSButton buttonWithTitle:title target:self action:action];
    b.bordered=NO; b.contentTintColor=ThemeColor(ThemePopupText); b.frame=rect; b.font=[NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    [self.view addSubview:b];
    return b;
}
- (void)row:(NSString *)title icon:(NSString *)name y:(CGFloat)y action:(SEL)action {
    NSImageView *icon=[NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]];
    icon.contentTintColor=ThemeColor(ThemeIcon);
    icon.frame=NSMakeRect(21,y+10,18,18);
    [self.view addSubview:icon];
    if (action) {
        [self label:@"›" at:NSMakeRect(286,y+4,16,26) size:20];
        NSButton *b=[self button:title frame:NSMakeRect(47,y,255,38) action:action];
        b.alignment=NSTextAlignmentLeft;
    } else [self label:title at:NSMakeRect(48,y+10,180,20) size:13];
}
- (void)close:(id)sender { [self.popup performClose:sender]; }
- (void)header:(NSString *)title {
    for (NSView *child in self.view.subviews.copy) [child removeFromSuperview];
    NSTextField *h=[self label:title at:NSMakeRect(20,18,250,24) size:16];
    h.toolTip=title; h.lineBreakMode=NSLineBreakByTruncatingMiddle;
    NSButton *close=[self button:@"×" frame:NSMakeRect(274,12,30,30) action:@selector(close:)];
    close.font=[NSFont systemFontOfSize:21]; close.accessibilityLabel=@"Close site information";
}
// Each panel owns its scroll document. Replacing a panel invalidates outstanding work.
- (void)detail:(NSString *)title {
    self.view.identifier=[NSUUID UUID].UUIDString;
    [self header:title];
    for (NSView *v in self.view.subviews)
        if ([v isKindOfClass:NSTextField.class]) { v.frame=NSMakeRect(48,18,218,24); break; }
    NSButton *back=[self button:@"‹" frame:NSMakeRect(12,12,30,34) action:@selector(summary:)];
    back.accessibilityLabel=@"Back to site information"; back.font=[NSFont systemFontOfSize:24];
    NSBox *line=[NSBox new]; line.boxType=NSBoxSeparator;
    line.frame=NSMakeRect(20,52,280,1); [self.view addSubview:line];
}
- (NSScrollView *)body {
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(20,66,280,358)];
    scroll.drawsBackground=NO; scroll.hasVerticalScroller=YES; scroll.autohidesScrollers=YES;
    scroll.documentView=[[SiteCard alloc] initWithFrame:NSMakeRect(0,0,264,332)];
    scroll.documentView.wantsLayer=NO;
    [self.view addSubview:scroll];
    NSView *doc=scroll.documentView;
    NSImageView *icon=[NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:nil]];
    icon.contentTintColor=ThemeColor(ThemeIcon); icon.frame=NSMakeRect(0,4,18,18); [doc addSubview:icon];
    NSTextField *host=[NSTextField labelWithString:self.web.URL.host ?: self.heading ?: @"Website"];
    host.font=[NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    host.lineBreakMode=NSLineBreakByTruncatingMiddle; host.toolTip=host.stringValue;
    host.frame=NSMakeRect(26,2,232,22); [doc addSubview:host];
    NSBox *line=[NSBox new]; line.boxType=NSBoxSeparator; line.frame=NSMakeRect(0,34,256,1); [doc addSubview:line];
    return scroll;
}
- (void)paragraph:(NSString *)text in:(NSScrollView *)scroll {
    NSView *document=scroll.documentView;
    NSTextField *label=[NSTextField wrappingLabelWithString:text ?: @""];
    label.selectable=YES; label.font=[NSFont systemFontOfSize:14];
    label.textColor=ThemeColor(ThemePopupText);
    CGFloat width=MAX(180,NSWidth(scroll.contentView.bounds)-8);
    label.preferredMaxLayoutWidth=width;
    CGFloat fit=[label cell] ? [label.cell cellSizeForBounds:NSMakeRect(0,0,width,CGFLOAT_MAX)].height : 30;
    CGFloat height=MAX(24,ceil(fit)+8);
    CGFloat y=0;
    for (NSView *v in document.subviews) y=MAX(y,NSMaxY(v.frame)+12);
    label.frame=NSMakeRect(0,y,width,height);
    [document addSubview:label];
    [document setFrameSize:NSMakeSize(width,MAX(332,y+height+12))];
}
- (void)labeled:(NSString *)title value:(NSString *)value icon:(NSString *)symbol in:(NSScrollView *)scroll {
    NSView *doc=scroll.documentView; CGFloat y=0;
    for (NSView *v in doc.subviews) y=MAX(y,NSMaxY(v.frame)+12);
    CGFloat width=MAX(150,NSWidth(scroll.contentView.bounds)-36);
    NSTextField *label=[NSTextField wrappingLabelWithString:@""];
    NSMutableAttributedString *text=[[NSMutableAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName:[NSFont systemFontOfSize:14 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName:ThemeColor(ThemePopupText)}];
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:value ?: @"Unavailable"] attributes:@{
        NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:ThemeColor(ThemePopupSecondary)}]];
    label.attributedStringValue=text; label.selectable=YES; label.preferredMaxLayoutWidth=width;
    CGFloat height=MAX(38,[label.cell cellSizeForBounds:NSMakeRect(0,0,width,CGFLOAT_MAX)].height+8);
    label.frame=NSMakeRect(28,y,width,height); [doc addSubview:label];
    NSImageView *icon=[NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]];
    icon.contentTintColor=ThemeColor(ThemeIcon); icon.frame=NSMakeRect(0,y,18,18); [doc addSubview:icon];
    [doc setFrameSize:NSMakeSize(NSWidth(doc.bounds),MAX(332,y+height+12))];
}
- (void)bodyButton:(NSString *)title in:(NSScrollView *)scroll action:(SEL)action {
    NSView *doc=scroll.documentView; CGFloat y=0;
    for (NSView *v in doc.subviews) y=MAX(y,NSMaxY(v.frame)+12);
    NSButton *b=[NSButton buttonWithTitle:title target:self action:action];
    b.bordered=NO; b.wantsLayer=YES; b.layer.cornerRadius=16; b.layer.borderWidth=1;
    b.identifier=@"outline"; b.layer.borderColor=ThemeCGColor(ThemeAccent,scroll);
    b.contentTintColor=ThemeColor(ThemeAccent);
    CGFloat width=MIN(240,MAX(120,NSWidth(doc.bounds)-24));
    b.frame=NSMakeRect((NSWidth(doc.bounds)-width)/2,y,width,32); [doc addSubview:b];
    [doc setFrameSize:NSMakeSize(NSWidth(doc.bounds),MAX(332,y+44))];
}
- (BOOL)secure {
    return !self.web.loading && [self.web.URL.scheme.lowercaseString isEqual:@"https"] &&
        self.web.serverTrust && self.web.hasOnlySecureContent;
}
- (void)connection:(id)sender {
    [self detail:@"Connection"];
    NSScrollView *body=[self body];
    [self labeled:self.secure ? @"Secure HTTPS" : @"Security not confirmed"
        value:self.secure ? @"WebKit reports secure page content and a server trust object." :
        @"WebKit has not confirmed secure HTTPS content for this page." icon:self.secure ? @"lock" : @"lock.open" in:body];
}
- (BOOL)matchesURL:(NSString *)url panel:(NSString *)panel {
    return self.web && [self.web.URL.absoluteString isEqual:url] &&
        [self.view.identifier isEqual:panel] && self.popup.shown;
}
- (NSArray<NSString *> *)categories:(NSSet<NSString *> *)types {
    NSMutableOrderedSet *labels=[NSMutableOrderedSet orderedSet];
    NSDictionary *map=@{WKWebsiteDataTypeCookies:@"Cookies",
        WKWebsiteDataTypeDiskCache:@"Disk cache", WKWebsiteDataTypeMemoryCache:@"Memory cache",
        WKWebsiteDataTypeFetchCache:@"Fetch cache", WKWebsiteDataTypeLocalStorage:@"Local storage",
        WKWebsiteDataTypeSessionStorage:@"Session storage",
        WKWebsiteDataTypeIndexedDBDatabases:@"IndexedDB databases",
        WKWebsiteDataTypeServiceWorkerRegistrations:@"Service workers",
        WKWebsiteDataTypeWebSQLDatabases:@"Web SQL databases"};
    for (NSString *type in [types.allObjects sortedArrayUsingSelector:@selector(compare:)])
        [labels addObject:map[type] ?: @"Other website storage"];
    return labels.array;
}
- (void)data:(id)sender {
    [self detail:@"Cookies and site data"];
    NSScrollView *body=[self body];
    [self paragraph:@"Checking website storage…" in:body];
    NSString *url=self.web.URL.absoluteString, *host=self.web.URL.host.lowercaseString;
    NSString *panel=self.view.identifier;
    if (!host.length) {
        [body removeFromSuperview];
        [self paragraph:@"No website is active." in:[self body]];
        return;
    }
    WKWebsiteDataStore *store=self.web.configuration.websiteDataStore;
    __weak SiteInfo *weakSelf=self;
    [store fetchDataRecordsOfTypes:WKWebsiteDataStore.allWebsiteDataTypes completionHandler:^(NSArray<WKWebsiteDataRecord *> *records) {
        SiteInfo *owner=weakSelf;
        if (![owner matchesURL:url panel:panel]) return;
        NSMutableArray *matches=[NSMutableArray array];
        for (WKWebsiteDataRecord *record in records) {
            NSString *domain=record.displayName.lowercaseString;
            if (domain.length && ([host isEqual:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]]))
                [matches addObject:record];
        }
        owner.matchedRecords=matches; owner.matchedURL=url; owner.matchedPanel=panel;
        [body removeFromSuperview];
        NSScrollView *result=[owner body];
        if (!matches.count) [owner paragraph:@"No stored website data found." in:result];
        for (WKWebsiteDataRecord *record in matches) {
            [owner labeled:record.displayName value:[[owner categories:record.dataTypes] componentsJoinedByString:@" · "] icon:@"internaldrive" in:result];
        }
        [owner bodyButton:@"Refresh" in:result action:@selector(data:)];
        if (matches.count) [owner bodyButton:@"Remove listed records…" in:result action:@selector(removeData:)];
    }];
}
- (BOOL)confirmRemoval:(NSArray<WKWebsiteDataRecord *> *)records {
    NSAlert *alert=[NSAlert new]; alert.messageText=@"Remove website data?";
    alert.informativeText=[NSString stringWithFormat:@"WebKit will remove all stored data types in these records: %@. A record may include related subdomains and may sign you out.",
        [[records valueForKey:@"displayName"] componentsJoinedByString:@", "]];
    [alert addButtonWithTitle:@"Remove"]; [alert addButtonWithTitle:@"Cancel"];
    return [alert runModal]==NSAlertFirstButtonReturn;
}
- (void)removeData:(id)sender {
    NSArray *records=self.matchedRecords;
    NSString *url=self.matchedURL, *panel=self.matchedPanel;
    if (!records.count || ![self matchesURL:url panel:panel]) return;
    if (![self confirmRemoval:records] || ![self matchesURL:url panel:panel]) return;
    WKWebsiteDataStore *store=self.web.configuration.websiteDataStore;
    __weak SiteInfo *weakSelf=self;
    [NSNotificationCenter.defaultCenter postNotificationName:SiteInfoDataRemoved object:nil
        userInfo:@{@"names": [records valueForKey:@"displayName"] ?: @[]}];
    [store removeDataOfTypes:WKWebsiteDataStore.allWebsiteDataTypes forDataRecords:records completionHandler:^{
        if ([weakSelf matchesURL:url panel:panel]) [weakSelf data:nil];
    }];
}
- (void)about:(id)sender {
    [self detail:@"About this page"];
    NSScrollView *body=[self body];
    NSString *title=self.web.title.length ? self.web.title : self.pageTitle.length ? self.pageTitle : @"Untitled page";
    [self labeled:@"Page title" value:title icon:@"doc.text" in:body];
    [self labeled:@"Address" value:self.web.URL.absoluteString ?: self.heading ?: @"Unavailable" icon:@"link" in:body];
    [self bodyButton:@"Copy address" in:body action:@selector(copyAddress:)];
}
- (void)copyAddress:(id)sender {
    NSString *url=self.web.URL.absoluteString;
    if (url.length) { NSPasteboard *p=NSPasteboard.generalPasteboard; [p clearContents]; [p setString:url forType:NSPasteboardTypeString]; }
}
- (void)sound:(NSSwitch *)sender {
    self.paused=sender.state!=NSControlStateValueOn;
    if (self.setPlayback) self.setPlayback(self.paused);
    [self summary:nil];
}
- (void)reset:(id)sender {
    if (self.paused && self.setPlayback) self.setPlayback(NO);
    self.paused=NO;
    [self summary:nil];
}
- (void)settings:(id)sender {
    [self detail:@"Site settings"];
    NSScrollView *body=[self body];
    [self paragraph:self.paused ? @"Audio and video playback is suspended for this page." : @"Audio and video playback is automatic for this page." in:body];
    [self bodyButton:self.paused ? @"Allow playback" : @"Suspend playback" in:body action:@selector(togglePlayback:)];
    [self paragraph:@"Notifications · Checking permission…" in:body];
    NSTextField *status=(NSTextField *)body.documentView.subviews.lastObject;
    // Reserve space before the asynchronous result arrives. Subsequent controls
    // are laid out below this frame for every permission state.
    NSRect statusFrame=status.frame; statusFrame.size.height=58; status.frame=statusFrame;
    self.notificationState=nil;
    NSString *panel=self.view.identifier;
    __weak SiteInfo *weakSelf=self;
    [self.web evaluateJavaScript:@"typeof Notification === 'undefined' ? null : Notification.permission"
        inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id value, NSError *error) {
        SiteInfo *owner=weakSelf;
        if (![owner.view.identifier isEqual:panel]) return;
        NSString *state=[value isKindOfClass:NSString.class] ? [value capitalizedString] : @"Unavailable";
        owner.notificationState=state;
        status.stringValue=[NSString stringWithFormat:@"Notifications · %@\nManaged by WebKit.",state];
    }];
    [self bodyButton:@"Reset playback" in:body action:@selector(reset:)];
}
- (void)togglePlayback:(id)sender {
    self.paused=!self.paused; if (self.setPlayback) self.setPlayback(self.paused); [self summary:nil];
}
- (void)summary:(id)sender {
    self.view.identifier=[NSUUID UUID].UUIDString;
    [self header:self.heading];
    if (!self.web.URL.host.length) {
        [self label:self.pageTitle at:NSMakeRect(20,60,280,30) size:14];
        return;
    }
    for (NSNumber *y in @[@104,@271,@368]) {
        NSBox *line=[NSBox new]; line.boxType=NSBoxSeparator;
        line.frame=NSMakeRect(20,y.doubleValue,280,1); [self.view addSubview:line];
    }
    BOOL secure=self.secure;
    [self row:secure ? @"Connection is secure" : @"Security not confirmed" icon:secure ? @"lock" : @"lock.open" y:56 action:@selector(connection:)];
    [self row:@"Notifications" icon:@"bell" y:114 action:NULL];
    NSTextField *status=[self label:@"Unavailable" at:NSMakeRect(195,126,105,18) size:12];
    status.alignment=NSTextAlignmentRight;
    [self.web evaluateJavaScript:@"typeof Notification === 'undefined' ? null : Notification.permission"
        inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id value, NSError *error) {
            if ([value isKindOfClass:NSString.class]) status.stringValue=[value capitalizedString];
        }];
    [self row:@"Sound" icon:self.paused ? @"speaker.slash" : @"speaker.wave.2" y:155 action:NULL];
    [self label:self.paused ? @"Audio and video paused" : @"Automatic (default)" at:NSMakeRect(48,184,240,19) size:12];
    NSSwitch *sound=[NSSwitch new]; sound.frame=NSMakeRect(263,164,38,24);
    sound.state=self.paused ? NSControlStateValueOff : NSControlStateValueOn;
    sound.accessibilityLabel=@"Allow audio and video playback"; sound.toolTip=@"Controls audio and video playback on this page";
    sound.target=self; sound.action=@selector(sound:); [self.view addSubview:sound];
    NSButton *reset=[self button:@"Reset playback" frame:NSMakeRect(52,218,152,36) action:@selector(reset:)];
    reset.wantsLayer=YES;
    reset.layer.cornerRadius=18; reset.layer.borderWidth=1;
    reset.identifier=@"outline"; reset.layer.borderColor=ThemeCGColor(ThemeAccent,self.view);
    reset.toolTip=@"Restore default media playback for this page";
    reset.contentTintColor=ThemeColor(ThemeAccent);
    [self row:@"Cookies and site data" icon:@"internaldrive" y:280 action:@selector(data:)];
    [self row:@"Site settings" icon:@"gearshape" y:321 action:@selector(settings:)];
    [self row:@"About this page" icon:@"info.circle" y:377 action:@selector(about:)];
    [self label:self.pageTitle at:NSMakeRect(48,407,245,20) size:12];
}
@end
