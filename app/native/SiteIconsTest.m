// Site icons (SiteIcons.h). Public sites are imitated inside the process: a URL
// protocol answers for them and a table replaces name lookup, both compiled in
// only with SITE_ICONS_TESTING. The last part uses real WebKit views and a
// loopback HTTP server. Files go to a temporary 0700 directory. Built and run
// by app/tests/site_icons.rs.
#define SITE_ICONS_TESTING 1
#import "SiteIcons.h"
#include <assert.h>
#include <stdatomic.h>
#include <sys/socket.h>

static void waitUntil(const char *what, BOOL (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:15];
    while (!ready() && end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    if (!ready()) { fprintf(stderr, "Timed out: %s\n", what); exit(1); }
}
static void settle(void) {
    waitUntil("idle", ^BOOL{ return !siteIconActive && !siteIconQueue.count && !siteIconFetches.count; });
    dispatch_barrier_sync(SiteIconWork(), ^{});
    for (int i = 0; i < 5; i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, true);
    dispatch_sync(SiteIconDisk(), ^{});
}
static NSURL *U(NSString *text) { return [NSURL URLWithString:text]; }

#pragma mark Imitated public sites

// address → @{status, headers, body, chunks, hang}. Anything else is a 404.
static NSMutableDictionary<NSString *, NSDictionary *> *routes;
static NSMutableArray<NSURLRequest *> *requests;
@interface PublicWeb : NSURLProtocol
@end
@implementation PublicWeb { BOOL _stopped; }
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    NSDictionary *route;
    @synchronized (routes) {
        [requests addObject:self.request];
        route = routes[self.request.URL.absoluteString] ?: @{@"status":@404};
    }
    if ([route[@"hang"] boolValue]) return;
    NSInteger status = [route[@"status"] ?: @200 integerValue];
    NSDictionary *headers = route[@"headers"] ?: @{};
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
    if (headers[@"Location"]) {
        NSURL *to = [NSURL URLWithString:headers[@"Location"] relativeToURL:self.request.URL].absoluteURL;
        [self.client URLProtocol:self wasRedirectedToRequest:[NSURLRequest requestWithURL:to] redirectResponse:response];
        [self.client URLProtocolDidFinishLoading:self];
        return;
    }
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageAllowed];
    for (NSUInteger i = 0; i < MAX([route[@"chunks"] integerValue], 1) && !_stopped; i++)
        if (route[@"body"]) [self.client URLProtocol:self didLoadData:route[@"body"]];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading { _stopped = YES; }
@end
static NSArray<NSString *> *asked(void) {
    @synchronized (routes) { return [requests valueForKeyPath:@"URL.absoluteString"]; }
}
static void forgetRequests(void) { @synchronized (routes) { [requests removeAllObjects]; } }
static void route(NSString *address, NSDictionary *answer) { @synchronized (routes) { routes[address] = answer; } }

#pragma mark Images

static NSData *image(size_t w, size_t h, CGFloat red, NSString *type) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextSetRGBFillColor(c, red, 0, 1 - red, 1);
    CGContextFillRect(c, CGRectMake(0, 0, w, h));
    CGImageRef cg = CGBitmapContextCreateImage(c);
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef out = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data, (__bridge CFStringRef)type, 1, NULL);
    CGImageDestinationAddImage(out, cg, NULL);
    assert(CGImageDestinationFinalize(out));
    CFRelease(out); CGImageRelease(cg); CGContextRelease(c); CGColorSpaceRelease(space);
    return data;
}
static NSData *png(size_t side) { return image(side, side, 1, @"public.png"); }
static void put(NSMutableData *d, uint32_t v, int bytes) { for (int i = 0; i < bytes; i++) { uint8_t b = v >> 8 * i; [d appendBytes:&b length:1]; } }
// An ICO whose directory states `sides` and whose images are the given PNGs.
static NSData *ico(NSArray<NSNumber *> *sides, NSArray<NSData *> *images) {
    NSMutableData *d = [NSMutableData data], *body = [NSMutableData data];
    put(d, 0, 2); put(d, 1, 2); put(d, (uint32_t)images.count, 2);
    for (NSUInteger i = 0; i < images.count; i++) {
        put(d, sides[i].intValue, 1); put(d, sides[i].intValue, 1); put(d, 0, 2); put(d, 1, 2); put(d, 32, 2);
        put(d, (uint32_t)images[i].length, 4); put(d, (uint32_t)(6 + 16 * images.count + body.length), 4);
        [body appendData:images[i]];
    }
    [d appendData:body];
    return d;
}
static BOOL red(SiteIcon *icon) {
    const uint8_t *p = icon.pixels.bytes;
    return p[2] > 240 && p[0] < 15 && p[3] == 255;
}

#pragma mark Rules

static void addresses(void) {
    struct { const char *text; BOOL public; } table[] = {
        {"8.8.8.8", YES}, {"1.1.1.1", YES}, {"172.15.0.1", YES}, {"172.32.0.1", YES}, {"100.63.0.1", YES}, {"100.128.0.1", YES},
        {"0.0.0.0", NO}, {"10.1.2.3", NO}, {"100.64.0.1", NO}, {"127.0.0.1", NO}, {"127.9.9.9", NO}, {"169.254.169.254", NO},
        {"172.16.0.1", NO}, {"172.31.255.255", NO}, {"192.168.0.1", NO}, {"198.18.0.1", NO}, {"224.0.0.1", NO}, {"255.255.255.255", NO},
        {"2606:4700::1", YES}, {"2a00:1450::1", YES}, {"::1", NO}, {"::", NO}, {"fe80::1", NO}, {"fc00::1", NO}, {"fd12::1", NO}, {"ff02::1", NO},
        {"::ffff:127.0.0.1", NO}, {"::ffff:8.8.8.8", YES}, {"64:ff9b::a00:1", NO}, {"64:ff9b::808:808", YES}, {"2002:7f00:1::", NO},
        {"2002:808:808::", YES}, {"2001::1", NO}, {"2001:db8::1", NO}, {"::127.0.0.1", NO},
    };
    for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
        if (SiteIconPublicText(@(table[i].text)) != table[i].public) { fprintf(stderr, "address %s\n", table[i].text); exit(1); }
    }
    assert(!SiteIconPublicText(@"fe80::1%en0") && !SiteIconPublicText(@"example.com") && !SiteIconPublicText(@""));
    for (NSString *host in @[@"localhost", @"a.localhost", @"router", @"nas.local", @"127.0.0.1", @"127.1", @"0x7f000001", @"2130706433",
                             @"::1", @"fe80::1%en0", @"192.168.1.1", @"x.internal", @"x.home.arpa"]) assert(SiteIconLocalHost(host));
    for (NSString *host in @[@"example.com", @"8.8.8.8", @"localhost.example.com", @"2606:4700::1", @"127.0.0.1.example.com"])
        assert(!SiteIconLocalHost(host));

    struct { NSString *icon, *page; BOOL ok; } pairs[] = {
        {@"https://a.example/i.png", @"https://a.example/", YES}, {@"https://cdn.example/i.png", @"https://a.example/", YES},
        {@"http://a.example/i.png", @"https://a.example/", NO}, {@"http://a.example/i.png", @"http://a.example/", NO},
        {@"https://a.example/i.png", @"http://a.example/", YES}, {@"https://u:p@a.example/i.png", @"https://a.example/", NO},
        {@"file:///etc/passwd", @"https://a.example/", NO}, {@"https://localhost/i.png", @"https://a.example/", NO},
        {@"https://127.1/i.png", @"https://a.example/", NO}, {@"https://[::1]/i.png", @"https://a.example/", NO},
        {@"https://localhost./i.png", @"https://a.example/", NO}, {@"https://192.168.0.1/i.png", @"https://a.example/", NO},
        {@"http://127.0.0.1:80/i.png", @"http://127.0.0.1:3000/", YES}, {@"http://localhost/i.png", @"http://127.0.0.1:3000/", NO},
        {@"http://127.0.0.1/i.png", @"http://192.168.0.1/", NO}, {@"http://localhost/i.png", @"https://localhost/", NO},
        {@"https://cdn.example/i.png", @"http://localhost/", YES}, {@"http://cdn.example/i.png", @"http://localhost/", NO},
    };
    for (size_t i = 0; i < sizeof pairs / sizeof pairs[0]; i++)
        if (SiteIconAllowed(U(pairs[i].icon), U(pairs[i].page)) != pairs[i].ok) { fprintf(stderr, "pair %zu\n", i); exit(1); }
}

static void decoding(void) {
    for (NSString *type in @[@"public.png", @"public.jpeg", @"com.compuserve.gif", @"com.microsoft.bmp", @"com.microsoft.ico"]) {
        SiteIcon *icon = SiteIconDecode(image(32, 32, 1, type));
        if (!icon || icon->width != 32 || icon.pixels.length != 4096 || !red(icon)) { fprintf(stderr, "type %s\n", type.UTF8String); exit(1); }
    }
    SiteIcon *wide = SiteIconDecode(image(200, 100, 1, @"public.png"));
    assert(wide->width == 32 && wide->height == 16 && NSEqualSizes(wide.image.size, NSMakeSize(16, 8)));
    SiteIcon *small = SiteIconDecode(png(16));
    assert(small->width == 16 && NSEqualSizes(small.image.size, NSMakeSize(16, 16)));  // Never enlarged.
    // The smallest image that covers 32 pixels.
    NSData *blue = image(16, 16, 0, @"public.png"), *big = image(64, 64, 0, @"public.png");
    assert(red(SiteIconDecode(ico(@[@16, @32, @64], @[blue, png(32), big]))));
    assert(red(SiteIconDecode(ico(@[@64, @48, @16], @[big, png(48), blue]))));

    // Malformed, the wrong type, or too large in pixels. Any cut is harmless.
    NSData *good = image(64, 64, 1, @"public.png"), *noise = [NSMutableData dataWithLength:4000];
    arc4random_buf((void *)noise.bytes, 4000);
    NSString *svg = @"<svg xmlns='http://www.w3.org/2000/svg' width='32' height='32'><rect width='32' height='32'/></svg>";
    assert(!SiteIconDecode(nil) && !SiteIconDecode(NSData.data) && !SiteIconDecode(noise));
    assert(!SiteIconDecode([svg dataUsingEncoding:NSUTF8StringEncoding]));
    assert(!SiteIconDecode([@"<!doctype html><title>404</title>" dataUsingEncoding:NSUTF8StringEncoding]));
    for (NSUInteger n = 0; n < good.length; n++) assert(SiteIconDecode([good subdataWithRange:NSMakeRange(0, n)]).pixels.length <= 4096);
    assert(!SiteIconDecode(image(32, 32, 1, @"public.tiff")));
    assert(!SiteIconDecode(png(2049)) && SiteIconDecode(png(2048)));
    assert(!SiteIconDecode(image(4097, 16, 1, @"public.png")));
    // A directory that states 32 pixels for a much larger image, a cut-off
    // directory and one that points past the end.
    NSData *lie = ico(@[@32], @[png(2049)]), *fine = ico(@[@32], @[png(32)]);
    assert(!SiteIconDecode(lie) && SiteIconDecode(fine));
    assert(!SiteIconDecode([fine subdataWithRange:NSMakeRange(0, 20)]));
    assert(!SiteIconDecode([fine subdataWithRange:NSMakeRange(0, fine.length - 30)]));
    // Damage any byte: no crash, and never a bitmap over the limit.
    for (NSData *sample in @[good, fine, image(32, 32, 1, @"com.compuserve.gif"), image(32, 32, 1, @"public.jpeg")])
        for (int i = 0; i < 300; i++) @autoreleasepool {
            NSMutableData *bad = sample.mutableCopy;
            ((uint8_t *)bad.mutableBytes)[arc4random_uniform((uint32_t)bad.length)] = arc4random_uniform(256);
            assert(SiteIconDecode(bad).pixels.length <= 4096);
        }
}

// A ring of one gray on a clear or solid background.
static NSData *ring(CGFloat gray, CGFloat background) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, 64, 64, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    if (background >= 0) { CGContextSetRGBFillColor(c, background, background, background, 1); CGContextFillRect(c, CGRectMake(0, 0, 64, 64)); }
    CGContextSetRGBStrokeColor(c, gray, gray, gray, 1);
    CGContextSetLineWidth(c, 8);
    CGContextStrokeEllipseInRect(c, CGRectMake(8, 8, 48, 48));
    CGImageRef cg = CGBitmapContextCreateImage(c);
    NSData *data = [[[NSBitmapImageRep alloc] initWithCGImage:cg] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CGImageRelease(cg); CGContextRelease(c); CGColorSpaceRelease(space);
    return data;
}
// The rule itself is tested in crates/shell/tests/native/site_icons.m.
static void backing(void) {
    SiteIcon *dark = SiteIconDecode(ring(0, -1)), *white = SiteIconDecode(ring(1, -1));
    assert(dark->backing == IconBackingInDark && white->backing == IconBackingInLight);
    assert(SiteIconDecode(ring(0, 0.1))->backing == IconBackingNone && SiteIconDecode(png(32))->backing == IconBackingNone);
    assert(NSEqualSizes(dark.image.size, NSMakeSize(16, 16)) && dark.image == dark.image);
}

static void choosing(void) {
    NSURL *page = U(@"https://a.example:8443/x?y#z");
    NSArray *(^pick)(NSArray *) = ^(NSArray *links) { return SiteIconCandidates(page, links); };
    NSString *root = @"https://a.example:8443/favicon.ico";
    assert([pick(@[]) isEqual:@[root]]);
    NSArray *sized = @[@[@"https://a.example/16", @"16x16", @""], @[@"https://a.example/180", @"180x180", @""],
                       @[@"https://a.example/32", @"32x32", @"image/png"], @[@"https://a.example/v", @"any", @"image/svg+xml"],
                       @[@"https://a.example/v.SVG?1", @"", @""], @[@"data:image/svg+xml,<svg/>", @"", @""]];
    assert([pick(sized) isEqual:(@[@"https://a.example/32", @"https://a.example/180", @"https://a.example/16", root])]);
    assert([[pick(@[@[@"https://a.example/one", @"", @""], @[@"https://a.example/two", @"", @""]]) firstObject] isEqual:@"https://a.example/one"]);
    assert([pick(@[@"no", @[@1, @2, @3], @[@"", @"", @""]]) isEqual:@[root]]);
    NSMutableArray *many = [NSMutableArray array];
    for (int i = 0; i < 50; i++) [many addObject:@[[NSString stringWithFormat:@"https://a.example/%d", i], @"", @""]];
    assert(pick(many).count == SiteIconMaxCandidates + 1);
}

#pragma mark Fetching

static NSArray *link_(NSString *address) { return @[@[address, @"", @""]]; }
static void reset(void) {
    settle();
    assert(SiteIconsForget(nil));
    @synchronized (routes) { [routes removeAllObjects]; [requests removeAllObjects]; }
}
static bool blockTracker(const char *url, const char *page) { return strstr(url, "tracker.example") != NULL; }

static void fetching(void) {
    // Declared icon, with nothing that identifies the user.
    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:@{NSHTTPCookieDomain:@"a.example", NSHTTPCookiePath:@"/",
        NSHTTPCookieName:@"synthetic", NSHTTPCookieValue:@"1"}];
    [NSHTTPCookieStorage.sharedHTTPCookieStorage setCookie:cookie];
    route(@"https://a.example/i.png", @{@"body":png(64), @"headers":@{@"Set-Cookie":@"x=1; Path=/", @"Cache-Control":@"max-age=9999"}});
    SiteIconsRequest(U(@"https://a.example/one"), link_(@"https://a.example/i.png"));
    settle();
    assert([asked() isEqual:@[@"https://a.example/i.png"]]);
    for (NSString *field in @[@"Cookie", @"Authorization", @"Referer"]) assert(![requests[0] valueForHTTPHeaderField:field]);
    assert(SiteIconForAddress(@"https://a.example/one#part") && SiteIconForHost(@"A.example") && SiteIconForHost(@"www.a.example"));
    assert(SiteIconForAddress(@"https://a.example/never-visited") && !SiteIconForAddress(@"https://b.example/"));
    assert(!SiteIconForAddress(@"about:blank") && !SiteIconForAddress(@"file:///a.example") && !SiteIconForAddress(nil));
    // A second page and a repeat visit use the cached icon.
    SiteIconsRequest(U(@"https://a.example/two"), link_(@"https://a.example/i.png"));
    SiteIconsRequest(U(@"https://a.example/one"), link_(@"https://a.example/i.png"));
    settle();
    assert(asked().count == 1 && !siteIconSession);
    [NSHTTPCookieStorage.sharedHTTPCookieStorage deleteCookie:cookie];

    // Pages on one host keep their own icons.
    route(@"https://a.example/other.png", @{@"body":png(16)});
    SiteIconsRequest(U(@"https://a.example/app"), link_(@"https://a.example/other.png"));
    settle();
    assert(SiteIconForAddress(@"https://a.example/app").size.width == 16);
    assert(SiteIconForAddress(@"https://a.example/app") != SiteIconForAddress(@"https://a.example/one"));

    // Missing icons fall back once and are not asked for again on each load.
    reset();
    SiteIconsRequest(U(@"https://b.example/"), link_(@"https://b.example/missing.png"));
    settle();
    assert([asked() isEqual:(@[@"https://b.example/missing.png", @"https://b.example/favicon.ico"])]);
    for (int i = 0; i < 5; i++) { SiteIconsRequest(U(@"https://b.example/"), link_(@"https://b.example/missing.png")); settle(); }
    assert(asked().count == 2);
    route(@"https://b.example/favicon.ico", @{@"body":ico(@[@32], @[png(32)])});
    SiteIconsRetry(U(@"https://b.example/"));
    SiteIconsRequest(U(@"https://b.example/"), link_(@"https://b.example/missing.png"));
    settle();
    assert(asked().count == 4 && SiteIconForHost(@"b.example"));

    // A server error or an unknown name pauses retries for a while only.
    reset();
    route(@"https://c.example/favicon.ico", @{@"status":@503});
    SiteIconsRequest(U(@"https://c.example/"), @[]);
    SiteIconsRequest(U(@"https://unknown.example/"), @[]);
    settle();
    SiteIconsRequest(U(@"https://c.example/"), @[]);
    settle();
    assert(asked().count == 1 && siteIconFailures.count == 2);
    for (NSArray *failure in siteIconFailures.allValues) assert(isfinite([failure[1] doubleValue]));

    // Pages that load together share one fetch, and no more than four run.
    reset();
    for (int i = 0; i < 20; i++) {
        NSString *site = [NSString stringWithFormat:@"https://n%d.example/", i];
        route([site stringByAppendingString:@"favicon.ico"], @{@"body":png(32)});
        for (int j = 0; j < 3; j++) SiteIconsRequest(U([site stringByAppendingFormat:@"%d", j]), @[]);
    }
    settle();
    assert(asked().count == 20 && siteIconHosts.count == 20);

    // The filter list, for the first address and for a redirect.
    reset();
    siteIconBlocked = blockTracker;
    route(@"https://tracker.example/i.png", @{@"body":png(32)});
    route(@"https://d.example/go", @{@"status":@302, @"headers":@{@"Location":@"https://tracker.example/i.png"}});
    SiteIconsRequest(U(@"https://d.example/"), link_(@"https://tracker.example/i.png"));
    SiteIconsRequest(U(@"https://d.example/x"), link_(@"https://d.example/go"));
    settle();
    assert(![asked() containsObject:@"https://tracker.example/i.png"] && !SiteIconForHost(@"d.example"));
    siteIconBlocked = NULL;

    // Icons written into the page need no request.
    reset();
    NSString *inline_ = [@"data:image/png;base64," stringByAppendingString:[png(32) base64EncodedStringWithOptions:0]];
    SiteIconsRequest(U(@"https://e.example/"), link_(inline_));
    settle();
    assert(SiteIconForHost(@"e.example") && !asked().count);
}

static void refusals(void) {
    reset();
    // Each address would answer with a good icon if it were asked.
    NSDictionary *good = @{@"body":png(32)};
    NSArray *targets = @[@"http://p.example/i.png", @"https://127.0.0.1/i.png", @"https://localhost/i.png", @"https://[::1]/i.png",
                         @"https://10.0.0.1/i.png", @"https://private.example/i.png", @"https://mixed.example/i.png",
                         @"https://loop6.example/i.png", @"https://metadata.example/i.png", @"http://127.0.0.1/i.png"];
    for (NSUInteger i = 0; i < targets.count; i++) {
        route(targets[i], good);
        NSString *hop = [NSString stringWithFormat:@"https://p.example/hop%lu", i], *first = [NSString stringWithFormat:@"https://p.example/first%lu", i];
        route(hop, @{@"status":@302, @"headers":@{@"Location":targets[i]}});
        route(first, @{@"status":@301, @"headers":@{@"Location":hop}});
        // Named directly, after one redirect and after two.
        SiteIconsRequest(U([NSString stringWithFormat:@"https://p.example/a%lu", i]), link_(targets[i]));
        SiteIconsRequest(U([NSString stringWithFormat:@"https://p.example/b%lu", i]), link_(hop));
        SiteIconsRequest(U([NSString stringWithFormat:@"https://p.example/c%lu", i]), link_(first));
        settle();
    }
    for (NSString *target in targets) if ([asked() containsObject:target]) { fprintf(stderr, "asked %s\n", target.UTF8String); exit(1); }
    assert([asked() containsObject:@"https://p.example/hop9"] && !SiteIconForHost(@"p.example"));
    // A public name that resolves to this Mac is no more trusted as a page.
    route(@"https://private.example/favicon.ico", good);
    SiteIconsRequest(U(@"https://private.example/"), @[]);
    settle();
    assert(!SiteIconForHost(@"private.example"));

    // An allowed redirect works, an endless one stops.
    route(@"https://p.example/ok", @{@"status":@302, @"headers":@{@"Location":@"https://cdn.example/i.png"}});
    route(@"https://cdn.example/i.png", good);
    route(@"https://q.example/loop", @{@"status":@302, @"headers":@{@"Location":@"https://q.example/loop"}});
    forgetRequests();
    SiteIconsRequest(U(@"https://q.example/"), link_(@"https://q.example/loop"));
    settle();
    assert(asked().count <= SiteIconMaxRedirects + 2 && !SiteIconForHost(@"q.example"));
    SiteIconsRequest(U(@"https://p.example/"), link_(@"https://p.example/ok"));
    settle();
    assert(SiteIconForHost(@"p.example"));

    // Too many bytes, stated or not, and bodies that are not images.
    reset();
    NSData *block = [NSMutableData dataWithLength:64 * 1024];
    NSMutableData *padded = png(32).mutableCopy;
    [padded appendData:[NSMutableData dataWithLength:SiteIconMaxBytes]];
    NSDictionary *bad = @{
        @"stated": @{@"body":png(32), @"headers":@{@"Content-Length":@"600000"}},
        @"stream": @{@"body":block, @"chunks":@100},
        @"padded": @{@"body":padded},
        @"html": @{@"body":[@"<html>" dataUsingEncoding:NSUTF8StringEncoding]},
        @"empty": @{},
        @"pixels": @{@"body":png(2049)},
        @"status": @{@"status":@403, @"body":png(32)},
        @"cut": @{@"body":[png(64) subdataWithRange:NSMakeRange(0, 30)]},
    };
    for (NSString *name in bad) {
        NSString *site = [NSString stringWithFormat:@"%@.example", name], *address = [NSString stringWithFormat:@"https://%@/i.png", site];
        route(address, bad[name]);
        SiteIconsRequest(U([NSString stringWithFormat:@"https://%@/", site]), link_(address));
        settle();
        if (SiteIconForHost(site) || !SiteIconHasFailed(site, address)) { fprintf(stderr, "accepted %s\n", name.UTF8String); exit(1); }
    }

    // A server that never answers gives up its place at the deadline.
    reset();
    siteIconTestSeconds = 0.4;
    for (int i = 0; i < 6; i++) {
        NSString *address = [NSString stringWithFormat:@"https://slow%d.example/favicon.ico", i];
        route(address, @{@"hang":@YES});
        SiteIconsRequest(U(address), @[]);
    }
    waitUntil("four", ^BOOL{ return asked().count >= SiteIconMaxActive; });
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    assert(asked().count == SiteIconMaxActive);
    settle();
    assert(asked().count == 6 && !siteIconHosts.count && !siteIconActive);
    siteIconTestSeconds = 0;
}

#pragma mark Clearing and storage

static NSString *directory;
static NSString *stored(void) { return [directory stringByAppendingPathComponent:@"site-icons.plist"]; }
static BOOL onDisk(NSString *text) {
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil]) {
        NSData *data = [NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:name]];
        if ([data rangeOfData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, data.length)].location != NSNotFound) return YES;
    }
    return NO;
}
static void restart(void) {
    settle();
    siteIconHosts = nil;
}
static void clearing(void) {
    reset();
    route(@"https://keep.example/favicon.ico", @{@"body":png(32)});
    route(@"https://sub.gone.example/favicon.ico", @{@"body":png(32)});
    route(@"https://dark.example/favicon.ico", @{@"body":ring(0, -1)});
    SiteIconsRequest(U(@"https://dark.example/"), @[]);
    SiteIconsRequest(U(@"https://keep.example/secret-path?q=1"), @[]);
    SiteIconsRequest(U(@"https://sub.gone.example/"), @[]);
    settle();
    struct stat info;
    assert(!stat(stored().fileSystemRepresentation, &info) && (info.st_mode & 0777) == 0600);
    assert(onDisk(@"keep.example") && onDisk(@"sub.gone.example") && !onDisk(@"secret-path"));

    // After a restart, an unloaded tab has its icon and nothing is requested.
    restart();
    forgetRequests();
    assert(SiteIconForAddress(@"https://keep.example/secret-path?q=1") && SiteIconForHost(@"keep.example"));
    settle();
    assert(!asked().count && siteIconHosts[@"dark.example"]->backing == IconBackingInDark);

    // Delete Site takes its subdomains and leaves the rest.
    __block NSUInteger notices = 0;
    id token = [NSNotificationCenter.defaultCenter addObserverForName:SiteIconsDidChange object:nil queue:nil usingBlock:^(NSNotification *n) { notices++; }];
    assert(SiteIconsForget(@"Gone.example"));
    assert(SiteIconForHost(@"dark.example") && notices == 1 && !SiteIconForHost(@"sub.gone.example") && SiteIconForHost(@"keep.example"));
    assert(!onDisk(@"gone.example") && onDisk(@"keep.example"));
    [NSNotificationCenter.defaultCenter removeObserver:token];
    assert(SiteIconsForget(nil));
    assert(access(stored().fileSystemRepresentation, F_OK) && !SiteIconForHost(@"keep.example"));
    restart();
    assert(!SiteIconForHost(@"keep.example"));

    // Clearing at each stage of a fetch: queued, looking up the name, waiting
    // for the server, and with the bytes on their way back to the main thread.
    dispatch_semaphore_t gate = dispatch_semaphore_create(0);
    NSArray *(^plain)(NSString *) = siteIconTestAddresses;
    for (NSString *site in @[@"", @"f.example"]) for (int stage = 0; stage < 4; stage++) {
        reset();
        route(@"https://f.example/favicon.ico", stage == 2 ? @{@"hang":@YES} : @{@"body":png(32)});
        __block BOOL looking = NO;
        if (stage == 1) siteIconTestAddresses = ^NSArray *(NSString *host) {
            looking = YES;
            dispatch_semaphore_wait(gate, DISPATCH_TIME_FOREVER);
            return @[@"93.184.216.34"];
        };
        // Two choices each time, so that stopping one must not start the other.
        route(@"https://f.example/first.png", routes[@"https://f.example/favicon.ico"]);
        SiteIconsRequest(U(@"https://f.example/"), link_(@"https://f.example/first.png"));
        SiteIconFetch *fetch = siteIconFetches.allValues.firstObject;
        assert(fetch);
        if (stage == 1) waitUntil("lookup", ^BOOL{ return looking; });
        if (stage == 2) waitUntil("request", ^BOOL{ return asked().count == 1; });
        if (stage == 3) {
            waitUntil("task", ^BOOL{ return fetch.task != nil; });
            usleep(100000);  // Finished on its own queue. The main thread has not seen it.
        }
        assert(SiteIconsForget(site.length ? site : nil));
        if (stage == 2) route(@"https://f.example/favicon.ico", @{@"body":png(32)});
        if (stage == 1) dispatch_semaphore_signal(gate);
        settle();
        siteIconTestAddresses = plain;
        if (SiteIconForHost(@"f.example") || siteIconPages.count || siteIconFailures.count || onDisk(@"f.example")) {
            fprintf(stderr, "reappeared at stage %d\n", stage); exit(1);
        }
        // Visiting again brings it back.
        route(@"https://f.example/favicon.ico", @{@"body":png(32)});
        SiteIconsRequest(U(@"https://f.example/"), @[]);
        settle();
        assert(SiteIconForHost(@"f.example"));
    }
    // Another site's fetch goes on.
    reset();
    route(@"https://f.example/favicon.ico", @{@"body":png(32)});
    SiteIconsRequest(U(@"https://f.example/"), @[]);
    assert(SiteIconsForget(@"other.example"));
    settle();
    assert(SiteIconForHost(@"f.example"));
    // An icon written into the page, while it decodes.
    reset();
    NSString *inline_ = [@"data:image/png;base64," stringByAppendingString:[png(32) base64EncodedStringWithOptions:0]];
    SiteIconsRequest(U(@"https://e.example/"), link_(inline_));
    assert(SiteIconsForget(nil));
    settle();
    assert(!SiteIconForHost(@"e.example"));

    // Damaged files and a directory others can read are ignored.
    for (NSData *junk in @[[@"junk" dataUsingEncoding:NSUTF8StringEncoding],
        [NSPropertyListSerialization dataWithPropertyList:@{@"version":@1, @"icons":@[@[NSData.data, @99, @1, @0, NSData.data], @5], @"hosts":@[@[@"x.example", @0], @[@"y.example", @7], @3]}
            format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil], [NSMutableData dataWithLength:SiteIconMaxFile + 1]]) {
        [junk writeToFile:stored() atomically:NO];
        restart();
        assert(!SiteIconForHost(@"x.example") && !siteIconHosts.count);
    }
    [NSFileManager.defaultManager removeItemAtPath:stored() error:nil];
    chmod(directory.fileSystemRepresentation, 0755);
    route(@"https://f.example/favicon.ico", @{@"body":png(32)});
    SiteIconsRequest(U(@"https://f.example/"), @[]);
    settle();
    assert(SiteIconForHost(@"f.example") && access(stored().fileSystemRepresentation, F_OK));
    chmod(directory.fileSystemRepresentation, 0700);
    // A clear that cannot remove the file says so.
    reset();
    SiteIconsRequest(U(@"https://f.example/"), @[]);
    route(@"https://f.example/favicon.ico", @{@"body":png(32)});
    settle();
    SiteIconsRetry(U(@"https://f.example/"));
    SiteIconsRequest(U(@"https://f.example/"), @[]);
    settle();
    assert(onDisk(@"f.example"));
    chmod(directory.fileSystemRepresentation, 0500);
    assert(!SiteIconsForget(nil) && !SiteIconForHost(@"f.example"));
    chmod(directory.fileSystemRepresentation, 0700);

    // Limits, in memory and in the file.
    reset();
    for (int i = 0; i < 500; i++) {
        SiteIcon *icon = SiteIconDecode(image(32, 32, i / 500.0, @"public.png"));
        icon.source = SiteIconDigest(@(i).stringValue);
        SiteIconAssign(U([NSString stringWithFormat:@"https://l%d.example/", i]), icon);
        SiteIconFailed(@"l.example", @(i * 2).stringValue, NO);
        SiteIconFailed(@"l.example", @(i * 2 + 1).stringValue, NO);
    }
    assert(siteIconHosts.count == SiteIconMaxHosts && siteIconPages.count <= SiteIconMaxPages && SiteIconMemory() <= SiteIconMaxMemory);
    assert(siteIconFailures.count == SiteIconMaxFailures && siteIconFailureOrder.count == SiteIconMaxFailures);
    assert(SiteIconForHost(@"l499.example") && !SiteIconForHost(@"l0.example"));
    SiteIconsSave();
    restart();
    CFTimeInterval start = NSProcessInfo.processInfo.systemUptime;
    assert(SiteIconForHost(@"l499.example") && siteIconHosts.count == SiteIconMaxHosts);
    double load = NSProcessInfo.processInfo.systemUptime - start;
    assert(!stat(stored().fileSystemRepresentation, &info) && info.st_size <= (off_t)SiteIconMaxFile);
    start = NSProcessInfo.processInfo.systemUptime;
    for (int i = 0; i < 40000; i++) SiteIconForAddress(@"https://l499.example/some/path");
    printf("icons: full file %lld KB, first read %.2f ms, lookup %.2f us\n", info.st_size / 1024, load * 1000,
           (NSProcessInfo.processInfo.systemUptime - start) / 40000 * 1e6);
}

#pragma mark Real pages

static NSMutableDictionary<NSString *, NSArray *> *served;  // path → @[head, body]
static NSMutableArray<NSString *> *log_, *heads;
static atomic_long endless;  // Bytes sent for /endless.png, a body with no stated end.
static uint16_t serve(void) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t n = sizeof a;
    assert(!bind(fd, (struct sockaddr *)&a, n) && !listen(fd, 32) && !getsockname(fd, (struct sockaddr *)&a, &n));
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        for (;;) {
            int client = accept(fd, NULL, NULL);
            if (client < 0) return;
            dispatch_async(dispatch_get_global_queue(0, 0), ^{
                NSMutableString *head = [NSMutableString string];
                char buffer[4096];
                while (![head containsString:@"\r\n\r\n"]) {
                    ssize_t got = read(client, buffer, sizeof buffer);
                    if (got <= 0) { close(client); return; }
                    [head appendString:[[NSString alloc] initWithBytes:buffer length:got encoding:NSISOLatin1StringEncoding]];
                }
                NSString *path = [head componentsSeparatedByString:@" "][1];
                NSArray *answer;
                @synchronized (served) { [log_ addObject:path]; [heads addObject:head]; answer = served[path] ?: @[@"404 Not Found\r\n", NSData.data]; }
                if ([path isEqual:@"/endless.png"]) {
                    const char *start = "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nConnection: close\r\n\r\n";
                    static char block[16384];
                    ssize_t sent = write(client, start, strlen(start));
                    while (sent > 0 && endless < 64 << 20) { sent = write(client, block, sizeof block); endless += MAX(sent, 0); }
                    close(client);
                    return;
                }
                NSData *body = answer[1];
                NSString *text = [NSString stringWithFormat:@"HTTP/1.1 %@Content-Length: %lu\r\nConnection: close\r\n\r\n", answer[0], body.length];
                NSMutableData *out = [text dataUsingEncoding:NSISOLatin1StringEncoding].mutableCopy;
                [out appendData:body];
                write(client, out.bytes, out.length);
                close(client);
            });
        }
    });
    return ntohs(a.sin_port);
}
@interface Finish : NSObject <WKNavigationDelegate>
@property NSUInteger count;
@property BOOL icons;
@end
@implementation Finish
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
    @synchronized (served) { [log_ addObject:@"finished"]; }
    self.count++;
    if (self.icons) SiteIconsPageFinished(web);
}
@end

static void pages_(void) {
    reset();
    siteIconTestProtocol = nil;
    siteIconTestAddresses = nil;
    served = [NSMutableDictionary dictionary];
    log_ = [NSMutableArray array];
    heads = [NSMutableArray array];
    NSString *root = [NSString stringWithFormat:@"http://127.0.0.1:%u", serve()];
    NSArray *(^html)(NSString *) = ^(NSString *text) { return @[@"200 OK\r\nContent-Type: text/html\r\n", [text dataUsingEncoding:NSUTF8StringEncoding]]; };
    NSArray *(^icon)(CGFloat) = ^(CGFloat r) { return @[@"200 OK\r\nContent-Type: image/png\r\n", image(32, 32, r, @"public.png")]; };
    NSArray *(^to)(NSString *) = ^(NSString *where) { return @[[NSString stringWithFormat:@"302 Found\r\nLocation: %@\r\n", where], NSData.data]; };
    served[@"/page"] = html(@"<!doctype html><link rel='SHORTCUT  icon' sizes=16x16 href=small.png><link rel=icon href=dark.png sizes=32x32 media='not all'>"
        "<link rel=icon sizes=32x32 href=best.png><link rel=apple-touch-icon sizes=32x32 href=touch.png>"
        "<img name=querySelectorAll><script>new MutationObserver(m => document.title = 'seen').observe(document, {subtree:true,childList:true,attributes:true})</script>");
    served[@"/best.png"] = icon(1);
    served[@"/away"] = html(@"<!doctype html><link rel=icon href=/hop.png>");
    served[@"/hop.png"] = to([root stringByReplacingOccurrencesOfString:@"127.0.0.1" withString:@"localhost"]);
    served[@"/near"] = html(@"<!doctype html><link rel=icon href=/step.png>");
    served[@"/step.png"] = to(@"/best.png");

    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    __block WKWebView *web = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300) configuration:config];
    Finish *finish = [Finish new];
    finish.icons = YES;
    web.navigationDelegate = finish;
    void (^visit)(NSString *) = ^(NSString *path) {
        NSUInteger before = finish.count;
        @synchronized (served) { [log_ removeAllObjects]; }
        [web loadRequest:[NSURLRequest requestWithURL:U([root stringByAppendingString:path])]];
        waitUntil(path.UTF8String, ^BOOL{ return finish.count > before; });
    };
    served[@"/endless"] = html(@"<!doctype html><link rel=icon href=/endless.png>");
    // A cookie for this host in the browser process must not be sent.
    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:@{NSHTTPCookieDomain:@"127.0.0.1", NSHTTPCookiePath:@"/",
        NSHTTPCookieName:@"synthetic", NSHTTPCookieValue:@"1"}];
    [NSHTTPCookieStorage.sharedHTTPCookieStorage setCookie:cookie];
    visit(@"/page");
    waitUntil("page icon", ^BOOL{ return SiteIconForAddress([root stringByAppendingString:@"/page"]) != nil; });
    settle();
    // Asked for only after the page had finished.
    assert([log_ isEqual:(@[@"/page", @"finished", @"/best.png"])]);
    assert(red(siteIconHosts[@"127.0.0.1"]) && !web.title.length);
    [NSHTTPCookieStorage.sharedHTTPCookieStorage deleteCookie:cookie];
    NSString *asked_ = heads.lastObject.lowercaseString;
    assert([asked_ hasPrefix:@"get /best.png"] && ![asked_ containsString:@"cookie:"] && ![asked_ containsString:@"referer:"]);

    // Unloaded: the view is gone, the icon stays and nothing is requested.
    [log_ removeAllObjects];
    web.navigationDelegate = nil;
    web = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300) configuration:config];
    web.navigationDelegate = finish;
    assert(SiteIconForAddress([root stringByAppendingString:@"/page"]));
    settle();
    assert(!log_.count);

    // Even a local page stays on its own host, after a redirect too.
    assert(SiteIconsForget(nil));
    visit(@"/away");
    waitUntil("away", ^BOOL{ return [log_ containsObject:@"/favicon.ico"]; });
    settle();
    assert(!SiteIconForHost(@"127.0.0.1") && ![log_ containsObject:@"/"]);
    visit(@"/near");
    waitUntil("near", ^BOOL{ return SiteIconForHost(@"127.0.0.1") != nil; });
    settle();

    // A body with no end is dropped soon after the limit.
    assert(SiteIconsForget(nil));
    visit(@"/endless");
    waitUntil("endless", ^BOOL{ return [log_ containsObject:@"/favicon.ico"]; });
    settle();
    assert(!SiteIconForHost(@"127.0.0.1") && endless < 16 << 20);

    // Cleared while the page is being asked for its links.
    finish.icons = NO;
    visit(@"/page");
    SiteIconsPageFinished(web);
    assert(SiteIconsForget(nil));
    [web evaluateJavaScript:@"1" completionHandler:^(id v, NSError *e) { finish.count++; }];
    NSUInteger before = finish.count;
    waitUntil("script", ^BOOL{ return finish.count > before; });
    settle();
    assert(!SiteIconForHost(@"127.0.0.1") && !onDisk(@"127.0.0.1"));
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication].activationPolicy = NSApplicationActivationPolicyProhibited;
        signal(SIGPIPE, SIG_IGN);
        char temp[] = "/tmp/site-icons-XXXXXX";
        assert(mkdtemp(temp));
        directory = @(temp);
        routes = [NSMutableDictionary dictionary];
        requests = [NSMutableArray array];
        siteIconTestProtocol = PublicWeb.class;
        NSDictionary *names = @{@"private.example":@[@"10.0.0.5"], @"mixed.example":@[@"93.184.216.34", @"192.168.0.9"],
            @"loop6.example":@[@"::1"], @"metadata.example":@[@"169.254.169.254"], @"unknown.example":@[]};
        siteIconTestAddresses = ^(NSString *host) { return names[host] ?: @[@"93.184.216.34"]; };
        SiteIconsConfigure(directory, NULL, nil);
        addresses();
        decoding();
        backing();
        choosing();
        fetching();
        refusals();
        clearing();
        pages_();
        [NSFileManager.defaultManager removeItemAtPath:directory error:nil];
        puts("Site icon checks passed");
    }
    return 0;
}
