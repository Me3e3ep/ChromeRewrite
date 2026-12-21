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
@end
@implementation FixtureWebView
- (NSURL *)URL { return [NSURL URLWithString:@"https://example.test/guide"]; }
@end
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
        SiteInfo *card=[SiteInfo new]; card.popup=popup; card.web=web; card.heading=@"example.test"; card.pageTitle=@"Fixture";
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
        NSString *directory=NSProcessInfo.processInfo.environment[@"SITE_INFO_PREVIEW_DIR"];
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,320,444) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        window.contentView=card.view;
        [card connection:nil]; capture(card,directory,@"connection.png");
        [card data:nil];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
        capture(card,directory,@"site-data.png");
        [card settings:nil]; capture(card,directory,@"site-settings.png");
        [card about:nil]; capture(card,directory,@"about-page.png");
        [web stopLoading];
    }
    return 0;
}
