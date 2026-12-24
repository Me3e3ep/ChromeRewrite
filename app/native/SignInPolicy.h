// Navigation rules and the notice a website sign-in needs. Included once by
// Browser.m after Links.h. Browser.m hooks:
//   decidePolicyForNavigationAction → SignInAllowsAction
//   observeValueForKeyPath (URL) → SignInNoticeUpdate
#import "Theme.h"

// Navigations WebKit handles correctly itself:
// - A form that targets a new window. Loading its request here instead would
//   lose the posted data and replace the page that is waiting for the answer.
//   WebKit asks createWebView for the window, which still needs a user gesture.
// - blob: and data: frames, which Chrome allows inside a page. WebKit gives
//   data: frames an opaque origin. Neither may replace the whole page.
static BOOL SignInAllowsAction(WKNavigationAction *action) {
    NSString *scheme = action.request.URL.scheme.lowercaseString;
    if (!action.targetFrame)
        return action.navigationType == WKNavigationTypeFormSubmitted && [@[@"http", @"https"] containsObject:scheme];
    return !action.targetFrame.mainFrame && [@[@"blob", @"data"] containsObject:scheme];
}

// Google shows this address when it refuses a sign-in. Its page often gives no
// reason, so say what the browser knows. Nothing on the page is read.
static BOOL SignInRefused(NSURL *url) {
    return [url.scheme.lowercaseString isEqual:@"https"] && [url.host.lowercaseString isEqual:@"accounts.google.com"] &&
        [url.path hasSuffix:@"/signin/rejected"];
}

@interface SignInNotice : NSView
@property(nonatomic, strong) NSTextField *label;
@property(nonatomic, strong) NSButton *close;
@end
@implementation SignInNotice
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    self.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;  // WebKit's view is flipped.
    self.label = [NSTextField wrappingLabelWithString:@"Google did not allow this sign-in. It can refuse browsers it does not "
        "recognize, and ChromeRewrite cannot override that. Try again later, or use Safari or Chrome for this account."];
    self.label.font = [NSFont systemFontOfSize:13];
    self.label.textColor = ThemeColor(ThemeTitleActive);
    self.close = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Dismiss"]
        target:self action:@selector(removeFromSuperview)];
    self.close.bordered = NO;
    self.close.contentTintColor = ThemeColor(ThemeIcon);
    self.close.accessibilityLabel = @"Dismiss sign-in message";
    [self addSubview:self.label];
    [self addSubview:self.close];
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = self.label.stringValue;
    return self;
}
- (void)drawRect:(NSRect)dirty {
    [ThemeColor(ThemeToolbar) setFill];
    NSRectFill(dirty);
    [ThemeColor(ThemeIcon) setFill];
    NSRectFill(NSMakeRect(0, 0, NSWidth(self.bounds), 1));
}
// A bar along the bottom of the page, as tall as its text.
- (void)place {
    NSView *web = self.superview;
    if (!web) return;
    CGFloat width = MAX(NSWidth(web.bounds) - 72, 80);
    self.label.preferredMaxLayoutWidth = width;
    CGFloat height = ceil([self.label sizeThatFits:NSMakeSize(width, CGFLOAT_MAX)].height);
    NSRect frame = NSMakeRect(0, web.isFlipped ? NSHeight(web.bounds) - height - 24 : 0, NSWidth(web.bounds), height + 24);
    if (!NSEqualRects(self.frame, frame)) self.frame = frame;
    self.label.frame = NSMakeRect(16, 12, width, height);
    self.close.frame = NSMakeRect(NSWidth(self.bounds) - 40, round((NSHeight(self.bounds) - 24) / 2), 24, 24);
}
- (void)setFrameSize:(NSSize)size {
    BOOL changed = size.width != NSWidth(self.frame);
    [super setFrameSize:size];
    if (changed) [self place];
}
- (void)viewDidMoveToSuperview { [super viewDidMoveToSuperview]; [self place]; }
@end

static SignInNotice *SignInNoticeIn(WKWebView *web) {
    for (NSView *view in web.subviews) if ([view isKindOfClass:SignInNotice.class]) return (SignInNotice *)view;
    return nil;
}
// Google moves between sign-in steps without a load, so follow the address.
static void SignInNoticeUpdate(WKWebView *web) {
    SignInNotice *notice = SignInNoticeIn(web);
    if (!SignInRefused(web.URL)) { [notice removeFromSuperview]; return; }
    if (notice) return;
    notice = [[SignInNotice alloc] initWithFrame:web.bounds];
    [web addSubview:notice];
    NSAccessibilityPostNotificationWithUserInfo(NSApp, NSAccessibilityAnnouncementRequestedNotification,
        @{NSAccessibilityAnnouncementKey: notice.label.stringValue, NSAccessibilityPriorityKey: @(NSAccessibilityPriorityMedium)});
}
