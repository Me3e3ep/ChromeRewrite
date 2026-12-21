// clang -fobjc-arc -fblocks -framework AppKit -framework WebKit app/tests/native/site_info.m -o /tmp/site-info-test
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import "../../native/SiteInfo.h"
#include <assert.h>
@interface FixturePopover : NSPopover
@end
@implementation FixturePopover
- (BOOL)isShown { return YES; }
@end
@interface FixtureWebView : WKWebView
@property(nonatomic,copy) NSString *fixtureURL;
@end
@implementation FixtureWebView
- (NSURL *)URL { return [NSURL URLWithString:self.fixtureURL ?: @"https://example.test/guide"]; }
@end
@interface FixtureCard : SiteInfo
@property(nonatomic) BOOL approve;
@property(nonatomic) NSUInteger confirmations;
@end
@implementation FixtureCard
- (BOOL)confirmRemoval:(NSArray<WKWebsiteDataRecord *> *)records {
    self.confirmations++;
    return self.approve;
}
@end
static void waitFor(BOOL (^condition)(void)) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:10];
    while (!condition() && deadline.timeIntervalSinceNow>0)
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    assert(condition());
}
static NSArray *records(WKWebsiteDataStore *store) {
    __block NSArray *result=nil;
    [store fetchDataRecordsOfTypes:WKWebsiteDataStore.allWebsiteDataTypes completionHandler:^(NSArray *r){ result=r; }];
    waitFor(^BOOL{ return result!=nil; });
    return result;
}
static void seed(WKWebsiteDataStore *store, NSString *domain) {
    NSHTTPCookie *cookie=[NSHTTPCookie cookieWithProperties:@{NSHTTPCookieDomain:domain,
        NSHTTPCookiePath:@"/",NSHTTPCookieName:@"fixture",NSHTTPCookieValue:@"test",
        NSHTTPCookieSecure:@"TRUE"}];
    __block BOOL done=NO;
    [store.httpCookieStore setCookie:cookie completionHandler:^{ done=YES; }];
    waitFor(^BOOL{ return done; });
}
static void capture(SiteInfo *card, NSString *directory, NSString *name) {
    if (!directory) return;
    NSView *view=card.view;
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[directory stringByAppendingPathComponent:name] atomically:YES];
}
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        WKWebViewConfiguration *config=[WKWebViewConfiguration new];
        config.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
        WKWebView *web=[[FixtureWebView alloc] initWithFrame:NSMakeRect(0,0,320,444) configuration:config];
        FixturePopover *popup=[FixturePopover new];
        FixtureCard *card=[FixtureCard new]; card.popup=popup; card.web=web; card.heading=@"example.test"; card.pageTitle=@"Fixture";
        __block BOOL paused=NO;
        card.setPlayback=^(BOOL value){ paused=value; };
        [card settings:nil];
        [card togglePlayback:nil]; assert(paused && card.paused);
        [card reset:nil]; assert(!paused && !card.paused);
        NSArray *labels=[card categories:[NSSet setWithObjects:WKWebsiteDataTypeCookies,WKWebsiteDataTypeLocalStorage,nil]];
        assert([labels containsObject:@"Cookies"] && [labels containsObject:@"Local storage"]);
        [card connection:nil]; assert(!card.secure);
        [card about:nil];
        assert(card.view.subviews.count>=3);
        // Exercise WebKit's actual record fetch on the ephemeral store.
        __block BOOL fetched=NO;
        [config.websiteDataStore fetchDataRecordsOfTypes:WKWebsiteDataStore.allWebsiteDataTypes
            completionHandler:^(NSArray *records){ fetched=YES; }];
        NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:10];
        while (!fetched && deadline.timeIntervalSinceNow>0)
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        assert(fetched);
        WKWebsiteDataStore *store=config.websiteDataStore;
        seed(store,@"example.test"); seed(store,@"unrelated.test");
        NSArray *initial=records(store);
        assert([[initial valueForKey:@"displayName"] containsObject:@"example.test"]);
        assert([[initial valueForKey:@"displayName"] containsObject:@"unrelated.test"]);
        NSString *directory=NSProcessInfo.processInfo.environment[@"SITE_INFO_PREVIEW_DIR"];
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,320,444) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        window.contentView=card.view;
        [card connection:nil]; capture(card,directory,@"connection.png");
        [card data:nil];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
        waitFor(^BOOL{ return card.matchedRecords.count>0; });
        assert(card.matchedRecords.count==1);
        capture(card,directory,@"site-data.png");
        if (directory) {
            [card detail:@"Cookies and site data"];
            NSScrollView *body=[card body];
            NSSet *types=[NSSet setWithObjects:WKWebsiteDataTypeCookies,WKWebsiteDataTypeDiskCache,
                WKWebsiteDataTypeFetchCache,WKWebsiteDataTypeIndexedDBDatabases,WKWebsiteDataTypeLocalStorage,
                WKWebsiteDataTypeMemoryCache,WKWebsiteDataTypeServiceWorkerRegistrations,WKWebsiteDataTypeSessionStorage,nil];
            [card labeled:@"example.test" value:[[card categories:types] componentsJoinedByString:@" · "] icon:@"internaldrive" in:body];
            [card bodyButton:@"Refresh" in:body action:@selector(data:)];
            [card bodyButton:@"Remove listed records…" in:body action:@selector(removeData:)];
            capture(card,directory,@"site-data-categories.png");
        }
        [card data:nil];
        waitFor(^BOOL{ return [card.matchedPanel isEqual:card.view.identifier]; });
        [card removeData:nil]; // Cancel
        assert(card.confirmations==1);
        assert([[records(store) valueForKey:@"displayName"] containsObject:@"example.test"]);
        // A popup for the previous origin must never remove records after navigation.
        ((FixtureWebView *)web).fixtureURL=@"https://unrelated.test/";
        card.approve=YES;
        [card removeData:nil]; assert(card.confirmations==1);
        ((FixtureWebView *)web).fixtureURL=nil;
        [card data:nil];
        ((FixtureWebView *)web).fixtureURL=@"https://unrelated.test/";
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
        assert(![card.matchedURL isEqual:web.URL.absoluteString]);
        ((FixtureWebView *)web).fixtureURL=nil;
        [card data:nil];
        waitFor(^BOOL{ return [card.matchedURL isEqual:web.URL.absoluteString] && [card.matchedPanel isEqual:card.view.identifier] && card.matchedRecords.count==1; });
        [card removeData:nil]; assert(card.confirmations==2);
        waitFor(^BOOL{ return ![[records(store) valueForKey:@"displayName"] containsObject:@"example.test"]; });
        assert([[records(store) valueForKey:@"displayName"] containsObject:@"unrelated.test"]);
        [card settings:nil];
        waitFor(^BOOL{ return card.notificationState!=nil; });
        capture(card,directory,@"site-settings.png");
        [card about:nil]; capture(card,directory,@"about-page.png");
        [web stopLoading];
    }
    return 0;
}
