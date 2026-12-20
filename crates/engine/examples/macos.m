// clang -fobjc-arc -framework Cocoa -framework WebKit -framework PDFKit macos.m -o /tmp/engine-demo
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <PDFKit/PDFKit.h>

@interface Demo : NSObject <NSApplicationDelegate>
@property(strong) NSWindow *window;
@end
@implementation Demo
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,900,700)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    NSString *input = NSProcessInfo.processInfo.arguments.count > 1
        ? NSProcessInfo.processInfo.arguments[1] : @"https://example.org";
    if ([input hasPrefix:@"/"]) {
        PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:input]];
        if (!doc) {
            NSAlert *alert = [NSAlert new];
            alert.messageText = @"Unable to open PDF";
            [alert runModal];
            [NSApp terminate:nil];
            return;
        }
        PDFView *view = [[PDFView alloc] initWithFrame:self.window.contentView.bounds];
        view.autoScales = YES;
        view.document = doc;
        self.window.contentView = view;
    } else {
        NSURL *url = [NSURL URLWithString:input];
        if (![url.scheme isEqualToString:@"https"]) {
            [NSApp terminate:nil];
            return;
        }
        WKWebView *view = [[WKWebView alloc] initWithFrame:self.window.contentView.bounds];
        self.window.contentView = view;
        [view loadRequest:[NSURLRequest requestWithURL:url]];
    }
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}
@end
int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) Demo *delegate = [Demo new];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
