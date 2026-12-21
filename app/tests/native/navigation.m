// clang -fobjc-arc -fblocks -DSHELL_EMBEDDED -framework AppKit -framework WebKit -framework PDFKit -framework UniformTypeIdentifiers -I crates/shell/native app/tests/native/navigation.m crates/shell/native/Shell.m -Wl,-undefined,dynamic_lookup -o /tmp/navigation-test
#import "../../native/Browser.m"
#include <assert.h>
@interface DelayedScheme : NSObject <WKURLSchemeHandler>
@property(nonatomic,strong) NSMutableDictionary<NSString *,id<WKURLSchemeTask>> *tasks;
@property(nonatomic,strong) NSMutableSet<NSString *> *stopped;
-(void)finish:(NSString *)key;
@end
@implementation DelayedScheme
-(instancetype)init { if ((self=[super init])) { _tasks=[NSMutableDictionary dictionary]; _stopped=[NSMutableSet set]; } return self; }
-(void)webView:(WKWebView *)web startURLSchemeTask:(id<WKURLSchemeTask>)task {
    self.tasks[task.request.URL.absoluteString]=task;
}
-(void)webView:(WKWebView *)web stopURLSchemeTask:(id<WKURLSchemeTask>)task {
    NSString *key=task.request.URL.absoluteString;
    [self.stopped addObject:key]; [self.tasks removeObjectForKey:key];
}
-(void)finish:(NSString *)key {
    id<WKURLSchemeTask> task=self.tasks[key]; assert(task);
    NSURLResponse *response=[[NSURLResponse alloc] initWithURL:task.request.URL MIMEType:@"text/html" expectedContentLength:-1 textEncodingName:@"utf-8"];
    [task didReceiveResponse:response];
    [task didReceiveData:[@"<html><body>Fixture</body></html>" dataUsingEncoding:NSUTF8StringEncoding]];
    [task didFinish]; [self.tasks removeObjectForKey:key];
}
@end
static void waitAt(BOOL (^condition)(void), int line) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:12];
    while (!condition() && deadline.timeIntervalSinceNow>0)
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    if (!condition()) NSLog(@"Timed out at line %d",line);
    assert(condition());
}
#define until(c) waitAt(c,__LINE__)
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        DelayedScheme *scheme=[DelayedScheme new];
        WKWebViewConfiguration *config=[WKWebViewConfiguration new];
        config.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
        [config setURLSchemeHandler:scheme forURLScheme:@"fixture"];
        WKWebView *a=[[WKWebView alloc] initWithFrame:NSMakeRect(0,0,800,500) configuration:config];
        WKWebView *b=[[WKWebView alloc] initWithFrame:NSMakeRect(0,0,800,500) configuration:config];
        BrowserPage *pa=[BrowserPage new], *pb=[BrowserPage new]; pa.view=a; pb.view=b;
        ShellView *shell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,800,500)];
        [shell layout];
        NSString *one=@"fixture://a/one", *two=@"fixture://a/two", *other=@"fixture://b/slow";
        bindNavigation(shell,pa);
        [a loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:one]]];
        until(^BOOL{ return scheme.tasks[one] && shell.navigationLoading; });
        bindNavigation(shell,pb);
        [b loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:other]]];
        until(^BOOL{ return scheme.tasks[other] && shell.navigationLoading; });
        NSButton *reload=(NSButton *)[shell viewWithTag:23];
        [reload performClick:nil];
        until(^BOOL{ return [scheme.stopped containsObject:other] && !b.loading; });
        assert(a.loading && scheme.tasks[one] && ![scheme.stopped containsObject:one]);
        [scheme finish:one];
        until(^BOOL{ return !a.loading; });
        assert(!shell.navigationLoading); // background completion cannot select A
        bindNavigation(shell,pa);
        [a loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:two]]];
        until(^BOOL{ return scheme.tasks[two] && shell.navigationLoading; });
        [scheme finish:two];
        until(^BOOL{ return !a.loading && a.canGoBack && !shell.navigationLoading; });
        [a goBack];
        until(^BOOL{ return scheme.tasks[one]!=nil || (a.canGoForward && !a.loading); });
        if (scheme.tasks[one]) [scheme finish:one];
        until(^BOOL{ return !a.loading && a.canGoForward; });
        assert(((NSButton *)[shell viewWithTag:22]).enabled);
        [a goForward];
        until(^BOOL{ return scheme.tasks[two]!=nil || (!a.canGoForward && !a.loading && [a.URL.absoluteString isEqual:two]); });
        if (scheme.tasks[two]) [scheme finish:two];
        until(^BOOL{ return !a.loading; });
        assert(reload.enabled && [reload.toolTip isEqual:@"Reload"]);
        [a reload];
        until(^BOOL{ return scheme.tasks[two]!=nil && shell.navigationLoading; });
        [scheme finish:two];
        until(^BOOL{ return !a.loading && !shell.navigationLoading; });
        assert(((NSButton *)[shell viewWithTag:21]).enabled);
        shell.navigationObserver=nil; shell.stopNavigation=nil;
    }
    return 0;
}
