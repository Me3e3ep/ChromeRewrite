// Native site information for the currently displayed WebKit document.
@interface SiteCard : NSView
@end
@implementation SiteCard
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    [[NSColor colorWithSRGBRed:0.97 green:0.99 blue:0.99 alpha:1] setFill];
    NSRectFill(self.bounds);
}
@end

@interface SiteInfo : NSViewController
@property(nonatomic,weak) WKWebView *web;
@property(nonatomic,weak) NSPopover *popup;
@property(nonatomic,copy) NSString *heading, *pageTitle;
@property(nonatomic,copy) void (^setPlayback)(BOOL);
@property BOOL paused;
@end

@implementation SiteInfo
- (void)loadView {
    self.view=[[SiteCard alloc] initWithFrame:NSMakeRect(0,0,320,444)];
    self.view.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
}
- (NSTextField *)label:(NSString *)text at:(NSRect)rect size:(CGFloat)size {
    NSTextField *label=[NSTextField labelWithString:text ?: @""];
    label.frame=rect;
    label.font=[NSFont systemFontOfSize:size weight:NSFontWeightMedium];
    label.lineBreakMode=NSLineBreakByTruncatingTail;
    label.textColor=[NSColor colorWithWhite:0.12 alpha:1];
    [self.view addSubview:label];
    return label;
}
- (NSButton *)button:(NSString *)title frame:(NSRect)rect action:(SEL)action {
    NSButton *b=[NSButton buttonWithTitle:title target:self action:action];
    b.bordered=NO; b.contentTintColor=[NSColor colorWithWhite:0.12 alpha:1]; b.frame=rect; b.font=[NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    [self.view addSubview:b];
    return b;
}
- (void)row:(NSString *)title icon:(NSString *)name y:(CGFloat)y action:(SEL)action {
    NSImageView *icon=[NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]];
    icon.contentTintColor=[NSColor colorWithWhite:0.28 alpha:1];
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
- (NSTextField *)detail:(NSString *)title text:(NSString *)text {
    [self header:title];
    [self button:@"‹ Back" frame:NSMakeRect(12,50,65,30) action:@selector(summary:)];
    NSTextField *label=[NSTextField wrappingLabelWithString:text];
    label.frame=NSMakeRect(20,94,280,320); label.selectable=YES;
    [self.view addSubview:label];
    return label;
}
- (BOOL)secure {
    return !self.web.loading && [self.web.URL.scheme.lowercaseString isEqual:@"https"] &&
        self.web.serverTrust && self.web.hasOnlySecureContent;
}
- (void)connection:(id)sender {
    NSString *text=self.secure ? @"WebKit reports a secure HTTPS connection and secure page content." :
        @"A secure connection could not be confirmed for this page.";
    [self detail:@"Connection" text:[NSString stringWithFormat:@"%@\n\n%@",self.web.URL.host,text]];
}
- (void)data:(id)sender {
    NSTextField *label=[self detail:@"Cookies and site data" text:@"Checking website storage…"];
    NSString *host=self.web.URL.host.lowercaseString;
    [self.web.configuration.websiteDataStore fetchDataRecordsOfTypes:WKWebsiteDataStore.allWebsiteDataTypes
        completionHandler:^(NSArray<WKWebsiteDataRecord *> *records) {
        NSMutableSet *types=[NSMutableSet set];
        for (WKWebsiteDataRecord *record in records) {
            NSString *domain=record.displayName.lowercaseString;
            if ([host isEqual:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]])
                for (NSString *type in record.dataTypes)
                    [types addObject:[type stringByReplacingOccurrencesOfString:@"WKWebsiteDataType" withString:@""]];
        }
        label.stringValue=types.count ? [NSString stringWithFormat:@"Stored data for this site and related subdomains\n\n%@",
            [[types.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"\n"]] : @"No stored website data found.";
    }];
}
- (void)about:(id)sender {
    [self detail:@"About this page" text:[NSString stringWithFormat:@"%@\n\n%@",self.pageTitle,self.web.URL.absoluteString ?: self.heading]];
}
- (void)sound:(NSSwitch *)sender {
    self.paused=sender.state!=NSControlStateValueOn;
    self.setPlayback(self.paused);
    [self summary:nil];
}
- (void)reset:(id)sender {
    if (self.paused) self.setPlayback(NO);
    self.paused=NO;
    [self summary:nil];
}
- (void)settings:(id)sender {
    [self detail:@"Site settings" text:@"Sound and video playback can be suspended for this page. Notifications are managed by WebKit. Reset restores the page’s default playback setting."];
    [self button:self.paused ? @"Allow playback" : @"Suspend playback" frame:NSMakeRect(20,210,180,36) action:@selector(togglePlayback:)];
}
- (void)togglePlayback:(id)sender {
    self.paused=!self.paused; self.setPlayback(self.paused); [self summary:nil];
}
- (void)summary:(id)sender {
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
    NSButton *reset=[self button:@"Reset permissions" frame:NSMakeRect(52,218,152,36) action:@selector(reset:)];
    reset.wantsLayer=YES;
    reset.layer.cornerRadius=18; reset.layer.borderWidth=1;
    reset.layer.borderColor=[NSColor colorWithSRGBRed:0.33 green:0.8 blue:0.9 alpha:1].CGColor;
    reset.toolTip=@"Restore default media playback for this page";
    reset.contentTintColor=[NSColor colorWithSRGBRed:0 green:0.4 blue:0.44 alpha:1];
    [self row:@"Cookies and site data" icon:@"internaldrive" y:280 action:@selector(data:)];
    [self row:@"Site settings" icon:@"gearshape" y:321 action:@selector(settings:)];
    [self row:@"About this page" icon:@"info.circle" y:377 action:@selector(about:)];
    [self label:self.pageTitle at:NSMakeRect(48,407,245,20) size:12];
}
@end
