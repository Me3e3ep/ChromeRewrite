// Find bar count, icons and per-tab state, and the "Not secure" chip. Uses a
// stub find handler and synthetic snapshots; no web content or network.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>

static NSString *hex(NSString *s) {
    NSMutableString *out=[NSMutableString string];
    const unsigned char *b=(const unsigned char *)s.UTF8String;
    for (size_t i=0;b[i];i++) [out appendFormat:@"%02x",b[i]];
    return out;
}
static NSArray *snapshot(NSString *selected, NSArray<NSArray *> *tabs) {
    NSMutableArray *p=[NSMutableArray arrayWithObjects:@"S",@"1",selected,nil];
    for (NSArray *t in tabs)
        [p addObject:[NSString stringWithFormat:@"%@|%@|%@||||0|%@",t[0],hex(@"Tab"),hex(t[1]),t.count>2 ? t[2] : @"r"]];
    return p;
}
static NSArray<NSButton *> *findButtons(ShellView *s) {
    NSMutableArray *buttons=[NSMutableArray array];
    for (NSView *v in s.findBar.subviews) if ([v isKindOfClass:NSButton.class]) [buttons addObject:v];
    [buttons sortUsingComparator:^NSComparisonResult(NSButton *a, NSButton *b) { return [@(a.tag) compare:@(b.tag)]; }];
    return buttons;
}
static void drain(void) {
    for (int i=0;i<5;i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.01,true);
}

int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,680) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    ShellView *s=[[ShellView alloc] initWithFrame:w.contentView.bounds]; w.contentView=s;
    NSArray *tabs=@[@[@"1",@"https://example.org/a"],@[@"2",@"https://example.org/b"]];
    [s apply:snapshot(@"1",tabs)];

    // A stub page with four matches for "fox" and none for anything else.
    __block NSInteger active=0;
    __block NSMutableArray *calls=[NSMutableArray array];
    void (^handler)(NSString *, NSInteger, void (^)(NSInteger, NSInteger))=^(NSString *q, NSInteger d, void (^done)(NSInteger, NSInteger)) {
        [calls addObject:[NSString stringWithFormat:@"%@ %ld",q,(long)d]];
        if (d==2) return;
        if (![q isEqual:@"fox"]) { done(0,0); return; }
        active=d==0 ? 1 : ((active-1+d+4)%4)+1;
        done(active,4);
    };
    s.findHandler=handler;
    [s showFind];
    assert(s.findBar && s.findField);
    // Borderless field and SF Symbol buttons, no glyph titles.
    assert(!s.findField.bezeled && !s.findField.bordered && !s.findField.drawsBackground);
    NSArray<NSButton *> *buttons=findButtons(s);
    assert(buttons.count==3);
    for (NSButton *b in buttons) assert(b.image && !b.title.length && b.image.isTemplate);
    assert([buttons[0].accessibilityLabel isEqual:@"Previous match"] && [buttons[2].accessibilityLabel isEqual:@"Close find bar"]);
    // Empty field: no count, chevrons disabled.
    assert(!s.findStatus.stringValue.length && !buttons[0].enabled && !buttons[1].enabled);

    // Typing updates the count; next and previous move it and wrap.
    s.findField.stringValue=@"fox";
    [s controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:s.findField]];
    assert([s.findStatus.stringValue isEqual:@"1/4"] && buttons[0].enabled && buttons[1].enabled);
    [s findButton:buttons[1]]; assert([s.findStatus.stringValue isEqual:@"2/4"]);
    [s findNext:nil]; [s findNext:nil]; assert([s.findStatus.stringValue isEqual:@"4/4"]);
    [s findNext:nil]; assert([s.findStatus.stringValue isEqual:@"1/4"]);
    [s findButton:buttons[0]]; assert([s.findStatus.stringValue isEqual:@"4/4"]);
    assert([s.findStatus.accessibilityLabel isEqual:@"4 of 4"]);
    s.findField.stringValue=@"wolf";
    [s controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:s.findField]];
    assert([s.findStatus.stringValue isEqual:@"0/0"] && !buttons[0].enabled && !buttons[1].enabled);
    // A late result from an older query never overwrites the current count.
    __block void (^late)(NSInteger, NSInteger)=nil;
    s.findHandler=^(NSString *q, NSInteger d, void (^done)(NSInteger, NSInteger)) { if (d!=2) late=done; };
    s.findField.stringValue=@"fox";
    [s runFind:0];
    void (^stale)(NSInteger, NSInteger)=late;
    s.findHandler=handler;
    [s runFind:0];
    stale(9,9);
    drain();
    assert([s.findStatus.stringValue isEqual:@"1/4"]);
    // A count above 999 uses grouping; the PDF limit adds "+".
    [s showFindResult:1234 total:5678];
    NSString *sep=NSLocale.currentLocale.groupingSeparator ?: @",";
    NSString *grouped=[NSString stringWithFormat:@"1%@234/5%@678",sep,sep];
    assert([s.findStatus.stringValue isEqual:grouped]);
    [s setFindLimitReached:YES];
    [s showFindResult:3 total:2000];
    assert([s.findStatus.stringValue hasSuffix:@"+"] && s.findStatus.toolTip.length);
    [s setFindLimitReached:NO];
    // The active match is outside the counted text: the total alone.
    [s showFindResult:0 total:2];
    assert([s.findStatus.stringValue isEqual:@"2"] && [s.findStatus.accessibilityLabel isEqual:@"2 results"] && buttons[1].enabled);
    [s runFind:0];
    assert([s.findStatus.stringValue isEqual:@"1/4"]);

    // Per-tab state: leaving tab 1 hides its bar and clears its page.
    [calls removeAllObjects];
    [w makeFirstResponder:s.findField];
    [s apply:snapshot(@"2",tabs)];
    assert(!s.findBar && [calls containsObject:@" 2"]);
    s.findHandler=handler;  // The host binds tab 2's view; it had no Find.
    assert(!s.findBar);
    // Returning restores the bar, its text and the count.
    [s apply:snapshot(@"1",tabs)];
    s.findHandler=handler;
    assert(s.findBar && [s.findField.stringValue isEqual:@"fox"] && [s.findStatus.stringValue isEqual:@"1/4"]);
    drain();
    assert(s.findField.currentEditor!=nil);  // It had focus when the tab was left.
    // Escape ends the session: no restore after another round trip.
    [s control:s.findField textView:(NSTextView *)[NSTextView new] doCommandBySelector:@selector(cancelOperation:)];
    assert(!s.findBar);
    [s apply:snapshot(@"2",tabs)]; s.findHandler=handler;
    [s apply:snapshot(@"1",tabs)]; s.findHandler=handler;
    assert(!s.findBar);
    // A navigation in a tab with a stashed bar ends its session.
    [s showFind]; s.findField.stringValue=@"fox"; [s runFind:0];
    [s apply:snapshot(@"2",tabs)]; s.findHandler=handler;
    NSArray *moved=@[@[@"1",@"https://example.org/elsewhere"],@[@"2",@"https://example.org/b"]];
    [s apply:snapshot(@"2",moved)];
    [s apply:snapshot(@"1",moved)]; s.findHandler=handler;
    assert(!s.findBar);
    // ⌘F on a tab whose view was never rebound still shows its text.
    [s showFind]; s.findField.stringValue=@"fox"; [s runFind:0];
    [s apply:snapshot(@"2",moved)]; s.findHandler=nil;
    [s apply:snapshot(@"1",moved)]; s.findHandler=nil;
    assert(!s.findBar);
    s.findHandler=handler;
    assert(s.findBar && [s.findField.stringValue isEqual:@"fox"]);
    // Closing a tab forgets its state.
    [s apply:snapshot(@"2",moved)];
    [s apply:snapshot(@"2",@[@[@"2",@"https://example.org/b"]])];
    [s apply:snapshot(@"3",@[@[@"2",@"https://example.org/b"],@[@"3",@"https://example.org/a"]])];
    s.findHandler=handler;
    assert(!s.findBar);
    [s closeFind];
    s.findHandler=nil;

    // "Not secure" chip states (security_state.cc GetSecurityLevel).
    assert(ShellSecurityLevelFor(@"http://neverssl.example/",@"r",NO)==ShellSecurityWarning);
    assert(ShellSecurityLevelFor(@"http://neverssl.example/",@"l",NO)==ShellSecurityWarning);
    assert(ShellSecurityLevelFor(@"http://neverssl.example/",@"f",NO)==ShellSecurityNone);
    assert(ShellSecurityLevelFor(@"http://localhost:8000/",@"r",NO)==ShellSecurityNone);
    assert(ShellSecurityLevelFor(@"http://127.0.0.1:8000/",@"r",NO)==ShellSecurityNone);
    assert(ShellSecurityLevelFor(@"http://[::1]/",@"r",NO)==ShellSecurityNone);
    assert(ShellSecurityLevelFor(@"https://example.org/",@"r",NO)==ShellSecurityNone);
    assert(ShellSecurityLevelFor(@"https://expired.example/",@"f",YES)==ShellSecurityDangerous);
    assert(ShellSecurityLevelFor(@"file:///tmp/a.pdf",@"r",NO)==ShellSecurityNone);

    NSArray *httpTabs=@[@[@"1",@"http://neverssl.example/"],@[@"2",@"https://example.org/b"]];
    [s apply:snapshot(@"1",httpTabs)];
    [s layoutSubtreeIfNeeded];
    assert(s.securityLevel==ShellSecurityWarning);
    assert([s.siteButton.title hasSuffix:@"Not secure"] && s.siteButton.image && NSWidth(s.siteButton.frame)>60);
    assert(NSMinX(s.address.frame)>=NSMaxX(s.siteButton.frame));
    assert([s.siteButton.accessibilityLabel hasPrefix:@"Not secure"]);
    assert(s.siteButton.target==s && s.siteButton.action==@selector(siteInfo:));
    // The site information panel still opens from the chip.
    __block BOOL opened=NO;
    s.showSiteInfo=^(ShellView *shell) { opened=YES; };
    [s.siteButton performClick:nil];
    assert(opened);
    // Typing hides the label; ending the edit brings it back.
    [NSNotificationCenter.defaultCenter postNotificationName:NSControlTextDidBeginEditingNotification object:s.address];
    [s layoutSubtreeIfNeeded];
    assert(!s.siteButton.title.length && NSWidth(s.siteButton.frame)==24);
    [NSNotificationCenter.defaultCenter postNotificationName:NSControlTextDidEndEditingNotification object:s.address];
    [s layoutSubtreeIfNeeded];
    assert([s.siteButton.title hasSuffix:@"Not secure"]);
    // A narrow window keeps the icon only.
    [w setContentSize:NSMakeSize(460,500)];
    [s layoutSubtreeIfNeeded];
    [s apply:snapshot(@"1",httpTabs)];
    [s layoutSubtreeIfNeeded];
    assert(s.securityLevel==ShellSecurityWarning && !s.siteButton.title.length && NSWidth(s.siteButton.frame)==24);
    [w setContentSize:NSMakeSize(1000,680)];
    [s layoutSubtreeIfNeeded];
    // https: the tune icon and no label.
    [s apply:snapshot(@"2",httpTabs)];
    [s layoutSubtreeIfNeeded];
    assert(s.securityLevel==ShellSecurityNone && !s.siteButton.title.length && NSWidth(s.siteButton.frame)==24);
    // A certificate error page: red "Not secure".
    s.certificateError=YES;
    [s apply:snapshot(@"2",@[@[@"1",@"http://neverssl.example/"],@[@"2",@"https://expired.example/",@"f"]])];
    [s layoutSubtreeIfNeeded];
    assert(s.securityLevel==ShellSecurityDangerous && [s.siteButton.title hasSuffix:@"Not secure"]);
    s.certificateError=NO;
    assert(s.securityLevel==ShellSecurityNone);
    // A bad-certificate link from an http page: the tab keeps its http address,
    // so the chip classifies the error page's address.
    s.errorURL=@"https://expired.example/";
    s.certificateError=YES;
    [s apply:snapshot(@"1",httpTabs)];
    assert(s.securityLevel==ShellSecurityDangerous);
    // Any other error page, even for http, is not "Not secure".
    s.errorURL=@"http://neverssl.example/";
    s.certificateError=NO;
    [s apply:snapshot(@"1",httpTabs)];
    assert(s.securityLevel==ShellSecurityNone);
    s.errorURL=nil;
    [s apply:snapshot(@"1",httpTabs)];
    assert(s.securityLevel==ShellSecurityWarning);
    // A password is never kept as a session search (or offered as one).
    s.address.stringValue=@"user:secret@intranet";
    [s navigate:nil];
    assert(![s.sessionSearches containsObject:@"user:secret@intranet"]);
    s.address.stringValue=@"synthetic words";
    [s navigate:nil];
    assert([s.sessionSearches containsObject:@"synthetic words"]);
    // Suggestions and saved searches follow the classifier, not "contains a
    // dot": "3.14" and "node.js" are searches, "intranet:8080" and "localhost"
    // are addresses, and a password is never a search row.
    [w makeFirstResponder:s.address];
    assert(s.address.currentEditor);
    NSDictionary *kinds=@{@"3.14":@"search",@"node.js":@"search",@"intranet":@"search",@"what is c++":@"search",
                          @"example.com":@"history",@"intranet:8080":@"history",@"localhost":@"history",
                          @"user:secret@intranet":@"history",@"user:pa#ss@example.com":@"history"};
    for (NSString *text in kinds) {
        s.address.stringValue=text;
        ((NSText *)s.address.currentEditor).string=text;
        [s updateSuggestions];
        NSDictionary *first=s.suggestions.firstObject;
        if (![first[@"kind"] isEqual:kinds[text]]) { fprintf(stderr,"suggestion %s: %s\n",text.UTF8String,[first[@"kind"] UTF8String]); assert(0); }
        if ([kinds[text] isEqual:@"history"]) assert(![first[@"label"] containsString:@"Google Search"]);
    }
    [s hideSuggestions];
    [w makeFirstResponder:s];
    for (NSString *text in @[@"3.14",@"node.js",@"intranet:8080",@"user:pa#ss@example.com"]) { s.address.stringValue=text; [s navigate:nil]; }
    assert([s.sessionSearches containsObject:@"3.14"] && [s.sessionSearches containsObject:@"node.js"]);
    assert(![s.sessionSearches containsObject:@"intranet:8080"] && ![s.sessionSearches containsObject:@"user:pa#ss@example.com"]);
    // The new-tab page keeps the "G".
    [s apply:snapshot(@"2",@[@[@"2",@"about:blank"]])];
    assert([s.siteButton.title isEqual:@"G"] && s.securityLevel==ShellSecurityNone);

    // Sanitized previews of the Find bar and the chip in both appearances.
    NSString *dir=NSProcessInfo.processInfo.environment[@"SHELL_PREVIEW_DIR"];
    if (dir.length) {
        for (NSString *name in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]) {
            BOOL dark=[name isEqual:NSAppearanceNameDarkAqua];
            w.appearance=[NSAppearance appearanceNamed:name];
            [s apply:snapshot(@"1",httpTabs)];
            s.findHandler=handler;
            [s showFind]; s.findField.stringValue=@"fox"; [s runFind:0]; [s findNext:nil];
            [w makeFirstResponder:s];
            [s layoutSubtreeIfNeeded]; [s display];
            NSRect r=NSMakeRect(0,NSHeight(s.bounds)-200,NSWidth(s.bounds),200);
            NSBitmapImageRep *rep=[s bitmapImageRepForCachingDisplayInRect:r];
            [s cacheDisplayInRect:r toBitmapImageRep:rep];
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:[dir stringByAppendingPathComponent:dark ? @"find-not-secure-dark.png" : @"find-not-secure-light.png"] atomically:YES];
            [s closeFind];
            s.certificateError=YES;
            [s apply:snapshot(@"2",@[@[@"1",@"http://neverssl.example/"],@[@"2",@"https://expired.example/",@"f"]])];
            [s layoutSubtreeIfNeeded]; [s display];
            r=NSMakeRect(0,NSHeight(s.bounds)-120,NSWidth(s.bounds)/2,80);
            rep=[s bitmapImageRepForCachingDisplayInRect:r];
            [s cacheDisplayInRect:r toBitmapImageRep:rep];
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:[dir stringByAppendingPathComponent:dark ? @"chip-dangerous-dark.png" : @"chip-dangerous-light.png"] atomically:YES];
            s.certificateError=NO;
        }
    }
    puts("Find bar count, icons, per-tab state and security chip checks passed");
 }
 return 0;
}
