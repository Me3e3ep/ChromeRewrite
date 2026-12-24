// The browser's user agent. WebKit's default stops after "(KHTML, like Gecko)".
// Google answers that with its basic pages, including a reduced sign-in page.
//
// The string names ChromeRewrite and the Safari release that matches the WebKit
// this process runs. The installed Safari app is not a source for that: a Safari
// update on an older macOS brings its own WebKit, while other apps keep the
// system's. macOS 14.8.3 with Safari 26.5 still gives this app the WebKit of
// Safari 17.6, and claiming 26.5 would promise features it lacks.
#import <Foundation/Foundation.h>

// For builds without an Info.plist, such as cargo run. app/tests/sign_in.rs
// checks that it matches app/Info.plist.
#define BROWSER_VERSION @"0.1.4"

// macOS 26 and Safari 26 share version numbers. Before that, macOS N came with
// Safari N+3, whose last feature release was .6. An older macOS can be one minor
// release ahead of this, so the result never claims more than WebKit has.
static NSString *BrowserSafariVersion(NSOperatingSystemVersion os) {
    // Programs built with an older SDK are told that macOS 26 is 16.
    NSInteger major = os.majorVersion == 16 ? 26 : os.majorVersion;
    if (major >= 26) return [NSString stringWithFormat:@"%ld.%ld", (long)major, (long)os.minorVersion];
    return [NSString stringWithFormat:@"%ld.%ld", (long)major + 3, (long)MIN(os.minorVersion, 6)];
}

// For WKWebViewConfiguration.applicationNameForUserAgent. Built once, from
// values already in memory.
static NSString *BrowserUserAgentName(void) {
    static NSString *name;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *own = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        BOOL plain = [own isKindOfClass:NSString.class] && own.length &&
            ![own stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789."]].length;
        name = [NSString stringWithFormat:@"Version/%@ Safari/605.1.15 ChromeRewrite/%@",
            BrowserSafariVersion(NSProcessInfo.processInfo.operatingSystemVersion), plain ? own : BROWSER_VERSION];
    });
    return name;
}

// The same string for requests made outside WebKit. WebKit has frozen the part
// before the name.
static NSString *BrowserUserAgent(void) {
    return [@"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
        stringByAppendingString:BrowserUserAgentName()];
}
