#import "Theme.h"
#import "TypedInput.h"
// Native error page shown over a kept WebKit view. It never runs page script,
// so a failed address cannot inject content or count as a passive document.
@interface ErrorPage : NSView
@property(nonatomic,copy) NSURL *failedURL;
// YES when WebKit never committed the failed address. The view still shows
// the previous document underneath, and Back returns to it.
@property BOOL beforeCommit, crashed;
@property(nonatomic,copy) NSString *code;
@property(nonatomic,copy) void (^retry)(void);
@property(nonatomic,strong) NSButton *reloadButton;
@end

static NSString *errorCode(NSError *error) {
    if ([error.domain isEqual:NSURLErrorDomain]) switch (error.code) {
        case NSURLErrorCannotConnectToHost: return @"ERR_CONNECTION_REFUSED";
        case NSURLErrorCannotFindHost:
        case NSURLErrorDNSLookupFailed: return @"ERR_NAME_NOT_RESOLVED";
        case NSURLErrorTimedOut: return @"ERR_TIMED_OUT";
        case NSURLErrorNotConnectedToInternet: return @"ERR_INTERNET_DISCONNECTED";
        case NSURLErrorNetworkConnectionLost: return @"ERR_CONNECTION_RESET";
        case NSURLErrorBadServerResponse:
        case NSURLErrorCannotParseResponse: return @"ERR_INVALID_RESPONSE";
        case NSURLErrorHTTPTooManyRedirects:
        case NSURLErrorRedirectToNonExistentLocation: return @"ERR_TOO_MANY_REDIRECTS";
        // Chrome's net error names. WebKit reports an untrusted issuer, an
        // expired certificate and a hostname mismatch all as -1202, and
        // telling them apart needs the Security framework; all three
        // self-signed cases tried had an untrusted anchor.
        case NSURLErrorServerCertificateUntrusted:
        case NSURLErrorServerCertificateHasUnknownRoot: return @"NET::ERR_CERT_AUTHORITY_INVALID";
        case NSURLErrorServerCertificateHasBadDate:
        case NSURLErrorServerCertificateNotYetValid: return @"NET::ERR_CERT_DATE_INVALID";
        case NSURLErrorSecureConnectionFailed: return ShellCertificateError(error) ? @"NET::ERR_CERT_INVALID" : @"ERR_SSL_PROTOCOL_ERROR";
        case NSURLErrorClientCertificateRejected:
        case NSURLErrorClientCertificateRequired: return @"ERR_SSL_PROTOCOL_ERROR";
        case NSURLErrorAppTransportSecurityRequiresSecureConnection: return @"ERR_BLOCKED_BY_CLIENT";
    }
    return @"ERR_FAILED";
}

static NSString *errorDetail(NSString *code, NSString *host, NSError *error) {
    if (!host.length) return error.localizedDescription ?: @"The address could not be loaded.";
    if ([code isEqual:@"ERR_CONNECTION_REFUSED"]) return [host stringByAppendingString:@" refused to connect."];
    if ([code isEqual:@"ERR_NAME_NOT_RESOLVED"]) return [host stringByAppendingString:@"’s server IP address could not be found."];
    if ([code isEqual:@"ERR_TIMED_OUT"]) return [host stringByAppendingString:@" took too long to respond."];
    if ([code isEqual:@"ERR_CONNECTION_RESET"]) return @"The connection was reset.";
    return error.localizedDescription ?: @"The address could not be loaded.";
}

@implementation ErrorPage
- (BOOL)isFlipped { return YES; }
// WebKit's own swipe would skip the page committed underneath a provisional
// failure, or do nothing when only the error page leads back. Swipes over the
// overlay send the toolbar's Back and Forward commands instead. The overlay
// keeps every scroll event, so WebKit never starts a second gesture.
- (void)scrollWheel:(NSEvent *)e {
    ShellView *shell = (ShellView *)self.window.contentView;
    if ([shell isKindOfClass:ShellView.class]) [shell trackHistorySwipe:e];
}
- (void)swipeWithEvent:(NSEvent *)e {
    ShellView *shell = (ShellView *)self.window.contentView;
    if ([shell isKindOfClass:ShellView.class]) [shell historySwipeWithEvent:e];
}
// A pinch must not magnify the page hidden underneath.
- (void)magnifyWithEvent:(NSEvent *)e {}
- (void)smartMagnifyWithEvent:(NSEvent *)e {}
// Follows the window's appearance, like the new-tab page and Chrome's error page.
- (void)drawRect:(NSRect)dirty {
    [ThemeColor(ThemeToolbar) setFill];
    NSRectFill(dirty);
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    self.reloadButton.layer.backgroundColor=ThemeCGColor(ThemeAccent,self);
    self.needsDisplay=YES;
}
- (NSTextField *)text:(NSString *)value size:(CGFloat)size color:(ThemeColorName)color weight:(NSFontWeight)weight {
    NSTextField *label=[NSTextField wrappingLabelWithString:value ?: @""];
    label.font=[NSFont systemFontOfSize:size weight:weight];
    label.textColor=ThemeColor(color);
    label.selectable=YES;
    [self addSubview:label];
    return label;
}
- (instancetype)initWithTitle:(NSString *)title detail:(NSString *)detail code:(NSString *)code symbol:(NSString *)symbol {
    self=[super initWithFrame:NSMakeRect(0,0,800,600)];
    self.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    self.code=code;
    NSImageView *icon=[NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]];
    icon.symbolConfiguration=[NSImageSymbolConfiguration configurationWithPointSize:52 weight:NSFontWeightLight];
    icon.contentTintColor=ThemeColor(ThemeIcon);
    icon.identifier=@"icon";
    [self addSubview:icon];
    [self text:title size:24 color:ThemeTitleActive weight:NSFontWeightRegular].identifier=@"title";
    [self text:detail size:14 color:ThemePopupSecondary weight:NSFontWeightRegular].identifier=@"detail";
    [self text:code size:12 color:ThemePopupSecondary weight:NSFontWeightRegular].identifier=@"code";
    // A filled pill keeps its colour in inactive and offscreen windows.
    self.reloadButton=[NSButton buttonWithTitle:@"Reload" target:self action:@selector(reload:)];
    self.reloadButton.bordered=NO;
    self.reloadButton.wantsLayer=YES;
    self.reloadButton.layer.backgroundColor=ThemeCGColor(ThemeAccent,self);
    self.reloadButton.layer.cornerRadius=16;
    self.reloadButton.attributedTitle=[[NSAttributedString alloc] initWithString:@"Reload" attributes:@{
        NSForegroundColorAttributeName:ThemeColor(ThemeOnAccent),
        NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium]}];
    self.reloadButton.accessibilityLabel=@"Reload this page";
    [self addSubview:self.reloadButton];
    self.accessibilityElement=YES;
    self.accessibilityRole=NSAccessibilityGroupRole;
    self.accessibilityLabel=title;
    return self;
}
// A centered, left-aligned column like Chrome's interstitials.
- (void)layout {
    [super layout];
    CGFloat width=MIN(600, NSWidth(self.bounds)-48), x=round((NSWidth(self.bounds)-width)/2);
    CGFloat y=MAX(24, round(NSHeight(self.bounds)*0.14));
    for (NSView *v in self.subviews) {
        if ([v.identifier isEqual:@"icon"]) { v.frame=NSMakeRect(x,y,64,64); y+=84; }
    }
    for (NSString *name in @[@"title",@"detail",@"code"]) {
        for (NSView *v in self.subviews) if ([v.identifier isEqual:name]) {
            NSTextField *t=(NSTextField *)v;
            t.preferredMaxLayoutWidth=width;
            NSSize size=[t sizeThatFits:NSMakeSize(width, CGFLOAT_MAX)];
            t.frame=NSMakeRect(x,y,width,ceil(size.height));
            y+=ceil(size.height)+([name isEqual:@"title"] ? 16 : 10);
        }
    }
    self.reloadButton.frame=NSMakeRect(x+width-88,y+24,88,32);
}
- (void)reload:(id)sender { if (self.retry) self.retry(); }
@end

// A certificate failure: Chrome's privacy error, with Reload (which tries
// https again) and no way to continue to the site.
static ErrorPage *ErrorPageForCertificate(NSError *error, NSURL *url) {
    NSString *host=url.host.length ? url.host : @"this site", *code=errorCode(error);
    NSString *reason=[code isEqual:@"NET::ERR_CERT_DATE_INVALID"] ? @"Its security certificate has expired or is not yet valid."
        : @"Its security certificate is not trusted.";
    ErrorPage *page=[[ErrorPage alloc] initWithTitle:@"Your connection is not private"
        detail:[NSString stringWithFormat:@"Attackers might be trying to steal your information from %@ (for example, passwords, messages or credit cards). %@",host,reason]
        code:code symbol:@"exclamationmark.triangle.fill"];
    for (NSView *v in page.subviews)
        if ([v.identifier isEqual:@"icon"]) ((NSImageView *)v).contentTintColor=NSColor.systemRedColor;
    page.failedURL=url;
    return page;
}

static ErrorPage *ErrorPageForFailure(NSError *error, NSURL *url) {
    if (ShellCertificateError(error)) return ErrorPageForCertificate(error, url);
    NSString *code=errorCode(error);
    NSString *title=[code isEqual:@"ERR_INTERNET_DISCONNECTED"] ? @"No internet" : @"This site can’t be reached";
    ErrorPage *page=[[ErrorPage alloc] initWithTitle:title detail:errorDetail(code,url.host,error)
        code:code symbol:@"exclamationmark.triangle"];
    page.failedURL=url;
    return page;
}

static ErrorPage *ErrorPageForCrash(NSURL *url) {
    ErrorPage *page=[[ErrorPage alloc] initWithTitle:@"Something went wrong while displaying this webpage."
        detail:@"Reload to try again. Back and forward history is kept." code:@"WEB_PROCESS_TERMINATED"
        symbol:@"exclamationmark.bubble"];
    page.failedURL=url;
    page.crashed=YES;
    return page;
}
