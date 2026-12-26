// Site icons (favicons): finding, fetching, decoding and caching them.
//
// After a page finishes loading, its declared icons are read from an isolated
// script world, which the page cannot see. The best one is fetched natively,
// decoded away from the main thread to at most 32 × 32 pixels and kept by page
// and by host. /favicon.ico is the last choice, as in Chrome (checked
// 2026-12-23: components/favicon/core/favicon_handler.cc). SVG icons are
// skipped: ImageIO does not decode them and there is no other safe decoder.
//
// Network rules, applied to the first address and to every redirect:
// - No cookies, credentials, client certificates, referrer or HTTP cache.
// - HTTPS only. The exception is a page on a local name or address, which may
//   use http or https on its own host. macOS blocks native http requests to
//   public hosts in the app bundle anyway (App Transport Security).
// - A public page cannot name a local host, and every address its icon host
//   resolves to must be public. URLSession looks the name up again itself, so
//   the address it really used is checked too, before the bytes are used. A name
//   that changes in between can cause one TLS connection attempt, never an
//   http request.
// - Behind a proxy the browser cannot see the address, so only icons on the
//   page's own host load.
// - The browser's filter list applies.
//
// There are no repeating timers. Each fetch has one deadline.
//
// All functions and state belong to the main thread unless noted.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
#import "UserAgent.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <sys/stat.h>
#include <unistd.h>

static const NSUInteger SiteIconMaxBytes = 512 * 1024;      // One download.
static const NSUInteger SiteIconMaxPixels = 2048 * 2048;    // One source image.
static const size_t SiteIconEdge = 32;                      // 16 points at 2×.
static const NSTimeInterval SiteIconSeconds = 10;           // One fetch, name lookup included.
static const NSUInteger SiteIconMaxActive = 4, SiteIconMaxWaiting = 64;
static const NSUInteger SiteIconMaxRedirects = 5, SiteIconMaxCandidates = 8;
static const NSUInteger SiteIconMaxHosts = 200, SiteIconMaxPages = 400, SiteIconMaxFailures = 500;
static const NSUInteger SiteIconMaxMemory = 1024 * 1024;    // All bitmaps together.
static const NSUInteger SiteIconMaxFile = 1024 * 1024;
static const int32_t SiteIconFreshDays = 7;                 // Chrome refetches after a week.
static const NSTimeInterval SiteIconPause = 600;            // After a failure that may pass.

// Posted on the main thread when icons change. userInfo[@"host"] is the host,
// or absent when every icon may have changed.
static NSNotificationName const SiteIconsDidChange = @"ChromeRewriteSiteIconsDidChange";

// The browser's filter list. Called on any thread.
static bool (*siteIconBlocked)(const char *url, const char *page);
static WKContentWorld *siteIconWorld;
static BOOL siteIconsEnabled;  // Nothing is fetched before SiteIconsConfigure.

#ifdef SITE_ICONS_TESTING
// Only the test fixture defines this macro, so no build of the browser has these.
static NSArray<NSString *> *(^siteIconTestAddresses)(NSString *host);
static Class siteIconTestProtocol;
static NSTimeInterval siteIconTestSeconds;
#endif

#pragma mark Addresses

static BOOL SiteIconPublic4(uint32_t a) {  // Host byte order.
    static const struct { uint32_t net; int bits; } reserved[] = {
        {0x00000000, 8}, {0x0A000000, 8}, {0x64400000, 10}, {0x7F000000, 8}, {0xA9FE0000, 16},
        {0xAC100000, 12}, {0xC0000000, 24}, {0xC0000200, 24}, {0xC0586300, 24}, {0xC0A80000, 16},
        {0xC6120000, 15}, {0xC6336400, 24}, {0xCB007100, 24}, {0xE0000000, 4}, {0xF0000000, 4},
    };
    for (size_t i = 0; i < sizeof reserved / sizeof reserved[0]; i++)
        if ((a ^ reserved[i].net) >> (32 - reserved[i].bits) == 0) return NO;
    return YES;
}
static BOOL SiteIconPublicAddress(const struct sockaddr *address) {
    if (address->sa_family == AF_INET)
        return SiteIconPublic4(ntohl(((const struct sockaddr_in *)address)->sin_addr.s_addr));
    if (address->sa_family != AF_INET6) return NO;
    const uint8_t *b = ((const struct sockaddr_in6 *)address)->sin6_addr.s6_addr;
    static const uint8_t zero[12] = {0}, nat64[12] = {0x00, 0x64, 0xff, 0x9b};
    uint32_t last = (uint32_t)b[12] << 24 | b[13] << 16 | b[14] << 8 | b[15];
    if (!memcmp(b, nat64, 12)) return SiteIconPublic4(last);
    if (!memcmp(b, zero, 10) && b[10] == 0xff && b[11] == 0xff) return SiteIconPublic4(last);
    if (b[0] == 0x20 && b[1] == 0x02)  // 6to4 carries an IPv4 address.
        return SiteIconPublic4((uint32_t)b[2] << 24 | b[3] << 16 | b[4] << 8 | b[5]);
    if (b[0] == 0x20 && b[1] == 0x01 && b[2] < 0x02) return NO;                 // 2001::/23, Teredo included.
    if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) return NO;  // Documentation.
    return (b[0] & 0xe0) == 0x20;                                                 // 2000::/3
}

static BOOL SiteIconPublicText(NSString *address) {
    struct addrinfo hints = {.ai_flags = AI_NUMERICHOST}, *found = NULL;
    BOOL ok = !getaddrinfo(address.UTF8String, NULL, &hints, &found) && found && SiteIconPublicAddress(found->ai_addr);
    if (found) freeaddrinfo(found);
    return ok;
}

static NSString *SiteIconHost(NSURL *url) {
    NSString *host = url.host.lowercaseString;
    while ([host hasSuffix:@"."]) host = [host substringToIndex:host.length - 1];
    return host.length && host.length <= 253 ? host : nil;
}
// Local by its spelling alone. A public name that resolves to a local address
// is deliberately not local: its owner could be any website.
static BOOL SiteIconLocalHost(NSString *host) {
    NSString *bare = [host componentsSeparatedByString:@"%"].firstObject;
    struct sockaddr_in v4 = {.sin_len = sizeof v4, .sin_family = AF_INET};
    struct sockaddr_in6 v6 = {.sin6_len = sizeof v6, .sin6_family = AF_INET6};
    if (inet_pton(AF_INET6, bare.UTF8String, &v6.sin6_addr) == 1) return !SiteIconPublicAddress((struct sockaddr *)&v6);
    // inet_aton also reads "127.1", "0x7f000001" and "2130706433".
    if (inet_aton(host.UTF8String, &v4.sin_addr)) return !SiteIconPublicAddress((struct sockaddr *)&v4);
    if (![host containsString:@"."]) return YES;  // localhost, or a name on this network.
    for (NSString *suffix in @[@".localhost", @".local", @".internal", @".home.arpa"])
        if ([host hasSuffix:suffix]) return YES;
    return NO;
}

// What the address itself allows. Safe on any thread.
static BOOL SiteIconAllowed(NSURL *icon, NSURL *page) {
    NSString *scheme = icon.scheme.lowercaseString, *host = SiteIconHost(icon), *owner = SiteIconHost(page);
    if (!host || !owner || icon.user || icon.password || icon.absoluteString.length > 4096) return NO;
    BOOL secure = [scheme isEqual:@"https"], own = [host isEqual:owner], local = SiteIconLocalHost(owner);
    if (!secure && !([scheme isEqual:@"http"] && [page.scheme.lowercaseString isEqual:@"http"] && local && own)) return NO;
    if (SiteIconLocalHost(host) && !(local && own)) return NO;
    return !siteIconBlocked || !siteIconBlocked(icon.absoluteString.UTF8String ?: "", page.absoluteString.UTF8String ?: "");
}

static BOOL SiteIconProxied(NSURL *url) {
#ifdef SITE_ICONS_TESTING
    if (siteIconTestAddresses) return NO;
#endif
    NSDictionary *settings = CFBridgingRelease(CFNetworkCopySystemProxySettings());
    if (!settings) return NO;
    NSArray *proxies = CFBridgingRelease(CFNetworkCopyProxiesForURL((__bridge CFURLRef)url, (__bridge CFDictionaryRef)settings));
    NSString *type = [proxies.firstObject objectForKey:(__bridge NSString *)kCFProxyTypeKey];
    return type && ![type isEqual:(__bridge NSString *)kCFProxyTypeNone];
}

typedef NS_ENUM(NSInteger, SiteIconReach) { SiteIconReachNo, SiteIconReachYes, SiteIconReachUnknown };

// Looks the name up, so it blocks. Never on the main thread.
static SiteIconReach SiteIconReachable(NSURL *icon, NSURL *page) {
    if (!SiteIconAllowed(icon, page)) return SiteIconReachNo;
    NSString *host = SiteIconHost(icon);
    if (SiteIconLocalHost(host)) return SiteIconReachYes;  // Allowed above: a local page's own host.
    if (SiteIconProxied(icon)) return [host isEqual:SiteIconHost(page)] ? SiteIconReachYes : SiteIconReachNo;
    NSArray<NSString *> *names = @[host];
#ifdef SITE_ICONS_TESTING
    if (siteIconTestAddresses) names = siteIconTestAddresses(host);
#endif
    if (!names.count) return SiteIconReachUnknown;
    for (NSString *name in names) {
        struct addrinfo hints = {.ai_family = AF_UNSPEC, .ai_socktype = SOCK_STREAM}, *found = NULL;
        if (getaddrinfo(name.UTF8String, NULL, &hints, &found) || !found) return SiteIconReachUnknown;
        BOOL ok = YES;
        for (struct addrinfo *a = found; a; a = a->ai_next) ok = ok && SiteIconPublicAddress(a->ai_addr);
        freeaddrinfo(found);
        if (!ok) return SiteIconReachNo;
    }
    return SiteIconReachYes;
}

#pragma mark Decoding

#import "IconBacking.h"

@interface SiteIcon : NSObject {
    @public
    size_t width, height;   // At most SiteIconEdge.
    int32_t day;            // Days since 1970 when it was fetched.
    IconBacking backing;    // From the pixels, once, and not stored on disk.
}
@property(strong) NSData *source;  // Digest of the icon's address.
@property(strong) NSData *pixels;  // Premultiplied BGRA, 4 × width bytes per row.
@property(nonatomic, strong) NSImage *image;
@end
@implementation SiteIcon
- (NSImage *)image {
    if (_image) return _image;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)self.pixels);
    CGImageRef image = CGImageCreate(width, height, 8, 32, width * 4, space,
        (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, provider, NULL, YES, kCGRenderingIntentDefault);
    double scale = 16.0 / MAX(width, height);
    if (image) _image = IconWithBacking([[NSImage alloc] initWithCGImage:image
        size:NSMakeSize(width * scale, height * scale)], backing);
    CGImageRelease(image);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);
    return _image;
}
@end

static uint32_t SiteIconRead(const uint8_t *b, int bytes, BOOL big) {
    uint32_t v = 0;
    for (int i = 0; i < bytes; i++) v |= (uint32_t)b[i] << 8 * (big ? bytes - 1 - i : i);
    return v;
}
// An ICO directory states a size for each image, and the image inside states
// its own. Check the inner one: that is the size a decoder allocates.
static BOOL SiteIconDirectorySafe(NSData *data) {
    const uint8_t *b = data.bytes;
    NSUInteger n = data.length, count = n >= 6 ? SiteIconRead(b + 4, 2, NO) : 0;
    if (!count || count > 64 || n < 6 + 16 * count) return NO;
    for (NSUInteger i = 0; i < count; i++) {
        uint64_t size = SiteIconRead(b + 6 + 16 * i + 8, 4, NO), at = SiteIconRead(b + 6 + 16 * i + 12, 4, NO);
        if (size < 40 || at + size > n) return NO;
        const uint8_t *p = b + at;
        uint64_t w, h;
        if (!memcmp(p, "\x89PNG\r\n\x1a\n", 8)) { w = SiteIconRead(p + 16, 4, YES); h = SiteIconRead(p + 20, 4, YES); }
        else { w = SiteIconRead(p + 4, 4, NO); h = SiteIconRead(p + 8, 4, NO) / 2; }  // Image and mask.
        if (!w || !h || w > 4096 || h > 4096 || w * h > SiteIconMaxPixels) return NO;
    }
    return YES;
}

// Safe on any thread. Returns nil for anything but a small image of a known
// type. ImageIO also decodes the start of a cut-off file, as browsers do; a
// response shorter than its stated length fails earlier, in URLSession. The
// caller fills in the source and the day.
static SiteIcon *SiteIconDecode(NSData *data) {
    if (data.length < 8 || data.length > SiteIconMaxBytes) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data,
        (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGImageSourceShouldCache: @NO});
    if (!source) return nil;
    NSString *type = (__bridge NSString *)CGImageSourceGetType(source);
    size_t count = MIN(CGImageSourceGetCount(source), (size_t)64), best = 0;
    BOOL directory = [type isEqual:@"com.microsoft.ico"];
    BOOL ok = count && ([@[@"public.png", @"public.jpeg", @"com.compuserve.gif", @"org.webmproject.webp",
                           @"com.microsoft.bmp"] containsObject:type] || (directory && SiteIconDirectorySafe(data)));
    // The smallest image that covers 32 pixels, otherwise the largest. Only an
    // ICO holds alternatives; other types use their first image.
    double bestSide = 0;
    for (size_t i = 0; ok && i < (directory ? count : 1); i++) {
        NSDictionary *info = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, i, NULL));
        double w = [info[(__bridge NSString *)kCGImagePropertyPixelWidth] doubleValue];
        double h = [info[(__bridge NSString *)kCGImagePropertyPixelHeight] doubleValue];
        if (w < 1 || h < 1 || w > 4096 || h > 4096 || w * h > SiteIconMaxPixels) { ok = NO; break; }
        double side = MAX(w, h);
        BOOL better = bestSide >= SiteIconEdge ? side >= SiteIconEdge && side < bestSide : side > bestSide;
        if (!i || better) { best = i; bestSide = side; }
    }
    CGImageRef small = NULL;
    if (ok) small = CGImageSourceCreateThumbnailAtIndex(source, best, (__bridge CFDictionaryRef)@{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(SiteIconEdge),
        (__bridge NSString *)kCGImageSourceShouldCache: @NO});
    CFRelease(source);
    if (!small) return nil;
    size_t w = CGImageGetWidth(small), h = CGImageGetHeight(small);
    SiteIcon *icon = nil;
    if (w && h && w <= SiteIconEdge && h <= SiteIconEdge) {
        NSMutableData *pixels = [NSMutableData dataWithLength:w * h * 4];
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, w, h, 8, w * 4, space,
            (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        if (context) {
            CGContextDrawImage(context, CGRectMake(0, 0, w, h), small);
            icon = [SiteIcon new];
            icon->width = w;
            icon->height = h;
            icon.pixels = pixels;
            icon->backing = IconBackingFor(pixels.bytes, w, h);
            CGContextRelease(context);
        }
        CGColorSpaceRelease(space);
    }
    CGImageRelease(small);
    return icon;
}

#pragma mark Cache

static NSString *siteIconDirectory;                                  // nil: memory only.
static NSMutableDictionary<NSString *, SiteIcon *> *siteIconHosts;
static NSMutableArray<NSString *> *siteIconHostOrder;                // Oldest first.
static NSMutableDictionary<NSData *, NSArray *> *siteIconPages;      // Address digest → @[host, icon]
static NSMutableArray<NSData *> *siteIconPageOrder;
static NSMutableDictionary<NSData *, NSArray *> *siteIconFailures;   // Host and icon digest → @[host, no retry before]
static NSMutableArray<NSData *> *siteIconFailureOrder;
static BOOL siteIconDirty;
static uint64_t siteIconEpoch;                                       // Changes on every clear.

static NSData *SiteIconDigest(NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    return [NSData dataWithBytes:hash length:16];
}
static NSData *SiteIconPageKey(NSURL *page) {
    return SiteIconDigest([page.absoluteString componentsSeparatedByString:@"#"].firstObject);
}
static int32_t SiteIconToday(void) { return (int32_t)(NSDate.date.timeIntervalSince1970 / 86400); }
static dispatch_queue_t SiteIconDisk(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("site-icons.disk",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); });
    return queue;
}
// The coordinator creates this directory with mode 0700. Use no other kind.
static NSString *SiteIconFile(void) {
    struct stat info;
    if (!siteIconDirectory || lstat(siteIconDirectory.fileSystemRepresentation, &info) || !S_ISDIR(info.st_mode) ||
        (info.st_mode & 077) || info.st_uid != getuid()) return nil;
    return [siteIconDirectory stringByAppendingPathComponent:@"site-icons.plist"];
}
static NSString *SiteIconTemp(NSString *file) { return [file stringByAppendingString:@".tmp"]; }

static void SiteIconsLoad(void) {
    if (siteIconHosts) return;
    siteIconHosts = [NSMutableDictionary dictionary];
    siteIconHostOrder = [NSMutableArray array];
    siteIconPages = [NSMutableDictionary dictionary];
    siteIconPageOrder = [NSMutableArray array];
    siteIconFailures = [NSMutableDictionary dictionary];
    siteIconFailureOrder = [NSMutableArray array];
    NSString *file = SiteIconFile();
    int fd = file ? open(file.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) : -1;
    if (fd < 0) return;
    struct stat info;
    NSData *data = nil;
    if (!fstat(fd, &info) && S_ISREG(info.st_mode) && info.st_size <= (off_t)SiteIconMaxFile)
        data = [[[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:NO] readDataUpToLength:SiteIconMaxFile error:nil];
    close(fd);
    NSDictionary *plist = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
    if (![plist isKindOfClass:NSDictionary.class] || ![plist[@"version"] isEqual:@1]) return;
    NSArray *icons = plist[@"icons"], *hosts = plist[@"hosts"];
    if (![icons isKindOfClass:NSArray.class] || ![hosts isKindOfClass:NSArray.class]) return;
    NSMutableArray *decoded = [NSMutableArray array];
    for (NSArray *entry in icons) {  // @[source, width, height, day, pixels]
        id slot = NSNull.null;
        if ([entry isKindOfClass:NSArray.class] && entry.count == 5 && [entry[0] isKindOfClass:NSData.class] &&
            [entry[1] isKindOfClass:NSNumber.class] && [entry[2] isKindOfClass:NSNumber.class] &&
            [entry[3] isKindOfClass:NSNumber.class] && [entry[4] isKindOfClass:NSData.class]) {
            NSUInteger w = [entry[1] unsignedIntegerValue], h = [entry[2] unsignedIntegerValue];
            if ([entry[0] length] == 16 && w && h && w <= SiteIconEdge && h <= SiteIconEdge && [entry[4] length] == w * h * 4) {
                SiteIcon *icon = [SiteIcon new];
                icon->width = w;
                icon->height = h;
                icon->day = [entry[3] intValue];
                icon.source = entry[0];
                icon.pixels = entry[4];
                icon->backing = IconBackingFor(icon.pixels.bytes, w, h);
                slot = icon;
            }
        }
        [decoded addObject:slot];
    }
    for (NSArray *entry in hosts) {  // @[host, index], oldest first
        if (siteIconHosts.count >= SiteIconMaxHosts) break;
        if (![entry isKindOfClass:NSArray.class] || entry.count != 2 || ![entry[0] isKindOfClass:NSString.class] ||
            ![entry[1] isKindOfClass:NSNumber.class] || [entry[0] length] > 253 || siteIconHosts[entry[0]]) continue;
        NSUInteger index = [entry[1] unsignedIntegerValue];
        if (index >= decoded.count || decoded[index] == NSNull.null) continue;
        siteIconHosts[entry[0]] = decoded[index];
        [siteIconHostOrder addObject:entry[0]];
    }
}

// Hosts only. Page addresses stay in memory, as digests.
static NSDictionary *SiteIconSnapshot(void) {
    NSMutableArray *icons = [NSMutableArray array], *hosts = [NSMutableArray array];
    NSMapTable *index = [NSMapTable strongToStrongObjectsMapTable];
    for (NSString *host in siteIconHostOrder) {
        SiteIcon *icon = siteIconHosts[host];
        NSNumber *slot = [index objectForKey:icon];
        if (!slot) {
            slot = @(icons.count);
            [index setObject:slot forKey:icon];
            [icons addObject:@[icon.source, @(icon->width), @(icon->height), @(icon->day), icon.pixels]];
        }
        [hosts addObject:@[host, slot]];
    }
    return @{@"version":@1, @"icons":icons, @"hosts":hosts};
}
// Private temporary file, then rename. Runs on the disk queue.
static BOOL SiteIconWrite(NSString *file, NSDictionary *snapshot) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:snapshot format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!data || data.length > SiteIconMaxFile) return NO;
    const char *temp = SiteIconTemp(file).fileSystemRepresentation;
    unlink(temp);  // Left by an interrupted write.
    int fd = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return NO;
    BOOL ok = write(fd, data.bytes, data.length) == (ssize_t)data.length;
    ok = close(fd) == 0 && ok;
    if (ok && rename(temp, file.fileSystemRepresentation) == 0) return YES;
    unlink(temp);
    return NO;
}
static void SiteIconsSave(void) {
    if (!siteIconDirty) return;
    siteIconDirty = NO;
    NSString *file = SiteIconFile();
    if (!file) return;
    NSDictionary *snapshot = SiteIconSnapshot();
    dispatch_async(SiteIconDisk(), ^{ SiteIconWrite(file, snapshot); });
}

static NSUInteger SiteIconMemory(void) {
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (SiteIcon *icon in siteIconHosts.objectEnumerator) [seen addObject:icon];
    for (NSArray *entry in siteIconPages.objectEnumerator) [seen addObject:entry[1]];
    NSUInteger bytes = 0;
    for (SiteIcon *icon in seen) bytes += icon.pixels.length;
    return bytes;
}
static void SiteIconEvict(void) {
    while (siteIconPages.count > SiteIconMaxPages || (siteIconPages.count && SiteIconMemory() > SiteIconMaxMemory)) {
        [siteIconPages removeObjectForKey:siteIconPageOrder.firstObject];
        [siteIconPageOrder removeObjectAtIndex:0];
    }
    while (siteIconHosts.count > SiteIconMaxHosts || (siteIconHosts.count && SiteIconMemory() > SiteIconMaxMemory)) {
        [siteIconHosts removeObjectForKey:siteIconHostOrder.firstObject];
        [siteIconHostOrder removeObjectAtIndex:0];
    }
}
static void SiteIconNotify(NSString *host) {
    [NSNotificationCenter.defaultCenter postNotificationName:SiteIconsDidChange object:nil
        userInfo:host ? @{@"host":host} : nil];
}
static void SiteIconAssign(NSURL *page, SiteIcon *icon) {
    NSString *host = SiteIconHost(page);
    NSData *key = SiteIconPageKey(page);
    BOOL changed = siteIconHosts[host] != icon || siteIconPages[key][1] != icon;
    // A new host and a refreshed icon are worth a write. Order alone is not.
    if (siteIconHosts[host] != icon) siteIconDirty = YES;
    siteIconHosts[host] = icon;
    [siteIconHostOrder removeObject:host];
    [siteIconHostOrder addObject:host];
    siteIconPages[key] = @[host, icon];
    [siteIconPageOrder removeObject:key];
    [siteIconPageOrder addObject:key];
    SiteIconEvict();
    if (changed) SiteIconNotify(host);
}
// Not retried on every load: a missing or bad icon for the rest of the run, as
// in Chrome, and an unreachable one for SiteIconPause.
static NSData *SiteIconFailureKey(NSString *host, NSString *address) {
    return SiteIconDigest([NSString stringWithFormat:@"%@ %@", host, address]);
}
static BOOL SiteIconHasFailed(NSString *host, NSString *address) {
    NSArray *failure = siteIconFailures[SiteIconFailureKey(host, address)];
    return failure && NSProcessInfo.processInfo.systemUptime < [failure[1] doubleValue];
}
static void SiteIconFailed(NSString *host, NSString *address, BOOL passing) {
    NSData *source = SiteIconFailureKey(host, address);
    if (!siteIconFailures[source]) [siteIconFailureOrder addObject:source];
    siteIconFailures[source] = @[host, @(passing ? NSProcessInfo.processInfo.systemUptime + SiteIconPause : INFINITY)];
    while (siteIconFailures.count > SiteIconMaxFailures) {
        [siteIconFailures removeObjectForKey:siteIconFailureOrder.firstObject];
        [siteIconFailureOrder removeObjectAtIndex:0];
    }
}
// Any cached icon that came from this address.
static SiteIcon *SiteIconFromSource(NSData *source) {
    for (SiteIcon *icon in siteIconHosts.objectEnumerator) if ([icon.source isEqual:source]) return icon;
    for (NSArray *entry in siteIconPages.objectEnumerator) if ([((SiteIcon *)entry[1]).source isEqual:source]) return entry[1];
    return nil;
}

#pragma mark Fetching

// One page waiting for an icon.
@interface SiteIconRequest : NSObject
@property(strong) NSURL *page;
@property(copy) NSString *host;
@property(strong) NSArray<NSString *> *candidates;
@property NSUInteger next;
@end
@implementation SiteIconRequest
@end

// One icon address being fetched for pages on one host. `done` and `waiting`
// belong to the main thread, the rest to the session's queue once it starts.
@interface SiteIconFetch : NSObject
@property(strong) NSURL *url, *page;
@property(strong) NSData *source;
@property(copy) NSString *key;
@property(strong) NSMutableArray<SiteIconRequest *> *waiting;
@property(strong) NSURLSessionDataTask *task;
@property BOOL done, resolving;
@property(strong) NSMutableData *data;
@property NSUInteger redirects;
@property BOOL refused, unknown, checked;
@end
@implementation SiteIconFetch
@end

static NSMutableDictionary<NSString *, SiteIconFetch *> *siteIconFetches;  // Waiting and active, by key.
static NSMutableArray<SiteIconFetch *> *siteIconQueue;                     // Waiting only.
static NSUInteger siteIconActive;
static NSURLSession *siteIconSession;
static void SiteIconAdvance(SiteIconRequest *request);
static void SiteIconPump(void);

static dispatch_queue_t SiteIconWork(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("site-icons.work",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_CONCURRENT, QOS_CLASS_UTILITY, 0)); });
    return queue;
}

// A slot is held until the name lookup has returned as well, so slow name
// servers cannot pile up threads.
static void SiteIconRelease(SiteIconFetch *fetch) {
    if (fetch.resolving || !fetch.done) return;
    siteIconActive--;
    SiteIconPump();
}
typedef NS_ENUM(NSInteger, SiteIconOutcome) { SiteIconStopped, SiteIconPassing, SiteIconFinal };
static void SiteIconFinish(SiteIconFetch *fetch, SiteIcon *icon, SiteIconOutcome outcome) {
    if (fetch.done) return;
    fetch.done = YES;
    [fetch.task cancel];
    fetch.task = nil;  // The task holds the fetch.
    if (siteIconFetches[fetch.key] == fetch) [siteIconFetches removeObjectForKey:fetch.key];
    NSArray *waiting = fetch.waiting.copy;
    [fetch.waiting removeAllObjects];
    if (icon) {
        icon.source = fetch.source;
        icon->day = SiteIconToday();
        for (SiteIconRequest *request in waiting) SiteIconAssign(request.page, icon);
    } else {
        if (outcome != SiteIconStopped) SiteIconFailed(SiteIconHost(fetch.page), fetch.url.absoluteString, outcome == SiteIconPassing);
        for (SiteIconRequest *request in waiting) SiteIconAdvance(request);
    }
    SiteIconRelease(fetch);
}

@interface SiteIconSessionDelegate : NSObject <NSURLSessionDataDelegate>
@end
@implementation SiteIconSessionDelegate
static const char SiteIconTaskKey;
static SiteIconFetch *SiteIconFetchOf(NSURLSessionTask *task) { return objc_getAssociatedObject(task, &SiteIconTaskKey); }
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
    newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))decide {
    SiteIconFetch *fetch = SiteIconFetchOf(task);
    if (++fetch.redirects > SiteIconMaxRedirects) { fetch.refused = YES; decide(nil); [task cancel]; return; }
    dispatch_async(SiteIconWork(), ^{
        SiteIconReach reach = SiteIconReachable(request.URL, fetch.page);
        if (reach != SiteIconReachYes) {
            fetch.refused = YES;
            fetch.unknown = reach == SiteIconReachUnknown;
        }
        decide(reach == SiteIconReachYes ? request : nil);
        if (reach != SiteIconReachYes) [task cancel];
    });
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))decide {
    BOOL trust = [challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust];
    decide(trust ? NSURLSessionAuthChallengePerformDefaultHandling : NSURLSessionAuthChallengeRejectProtectionSpace, nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))decide {
    SiteIconFetch *fetch = SiteIconFetchOf(task);
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
    BOOL ok = status == 200 && response.expectedContentLength <= (long long)SiteIconMaxBytes && !fetch.refused;
    // A busy or failing server may answer the next visit.
    if (status == 429 || status >= 500) fetch.unknown = YES;
    if (!ok) fetch.refused = YES;
    decide(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    SiteIconFetch *fetch = SiteIconFetchOf(task);
    if (fetch.refused) return;
    if (!fetch.data) fetch.data = [NSMutableData data];
    if (fetch.data.length + data.length > SiteIconMaxBytes) {
        fetch.refused = YES;
        fetch.data = nil;
        [task cancel];
    } else [fetch.data appendData:data];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task willCacheResponse:(NSCachedURLResponse *)response
    completionHandler:(void (^)(NSCachedURLResponse *))decide { decide(nil); }
// The addresses the connections really used. Arrives before the completion.
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)metrics {
    SiteIconFetch *fetch = SiteIconFetchOf(task);
    fetch.checked = YES;
    if (SiteIconLocalHost(SiteIconHost(fetch.page))) return;
    for (NSURLSessionTaskTransactionMetrics *step in metrics.transactionMetrics) {
        if (step.isProxyConnection || !step.remoteAddress.length) continue;
        if (!SiteIconPublicText(step.remoteAddress)) fetch.refused = YES;
    }
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    SiteIconFetch *fetch = SiteIconFetchOf(task);
    // Offline, a slow server and similar causes can pass. Nothing else can.
    BOOL passing = fetch.unknown || (error && !fetch.refused && [error.domain isEqual:NSURLErrorDomain]);
    // This queue runs one completion at a time, so at most one image decodes.
    SiteIcon *icon = error || fetch.refused || !fetch.checked ? nil : SiteIconDecode(fetch.data);
    fetch.data = nil;
    dispatch_async(dispatch_get_main_queue(), ^{ SiteIconFinish(fetch, icon, passing ? SiteIconPassing : SiteIconFinal); });
}
@end

static NSURLSession *SiteIconSession(void) {
    if (siteIconSession) return siteIconSession;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    config.URLCredentialStorage = nil;
    config.URLCache = nil;
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForRequest = config.timeoutIntervalForResource = SiteIconSeconds;
    config.waitsForConnectivity = NO;
    config.networkServiceType = NSURLNetworkServiceTypeBackground;
    config.HTTPMaximumConnectionsPerHost = 2;
    // Some servers refuse unknown clients. Pages send the same string.
    config.HTTPAdditionalHeaders = @{@"Accept":@"image/png,image/*;q=0.8,*/*;q=0.5",
        @"User-Agent":BrowserUserAgent()};
#ifdef SITE_ICONS_TESTING
    if (siteIconTestProtocol) config.protocolClasses = @[siteIconTestProtocol];
#endif
    NSOperationQueue *queue = [NSOperationQueue new];
    queue.maxConcurrentOperationCount = 1;
    queue.qualityOfService = NSQualityOfServiceUtility;
    siteIconSession = [NSURLSession sessionWithConfiguration:config delegate:[SiteIconSessionDelegate new] delegateQueue:queue];
    return siteIconSession;
}

static void SiteIconStart(SiteIconFetch *fetch) {
    siteIconActive++;
    fetch.resolving = YES;
    NSTimeInterval seconds = SiteIconSeconds;
#ifdef SITE_ICONS_TESTING
    if (siteIconTestSeconds) seconds = siteIconTestSeconds;
#endif
    __weak SiteIconFetch *weak = fetch;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weak) SiteIconFinish(weak, nil, SiteIconPassing);
    });
    NSURL *url = fetch.url, *page = fetch.page;
    dispatch_async(SiteIconWork(), ^{
        SiteIconReach reach = SiteIconReachable(url, page);
        dispatch_async(dispatch_get_main_queue(), ^{
            fetch.resolving = NO;
            if (fetch.done) { SiteIconRelease(fetch); return; }
            if (reach != SiteIconReachYes) { SiteIconFinish(fetch, nil, reach == SiteIconReachNo ? SiteIconFinal : SiteIconPassing); return; }
            NSURLSessionDataTask *task = [SiteIconSession() dataTaskWithURL:url];
            objc_setAssociatedObject(task, &SiteIconTaskKey, fetch, OBJC_ASSOCIATION_RETAIN);
            fetch.task = task;
            [task resume];
        });
    });
}
static void SiteIconPump(void) {
    while (siteIconActive < SiteIconMaxActive && siteIconQueue.count) {
        SiteIconFetch *fetch = siteIconQueue.firstObject;
        [siteIconQueue removeObjectAtIndex:0];
        SiteIconStart(fetch);
    }
    if (siteIconActive || siteIconQueue.count) return;
    // Idle: write once for the whole burst and drop the idle connections.
    [siteIconSession finishTasksAndInvalidate];
    siteIconSession = nil;
    SiteIconsSave();
}

static void SiteIconAdvance(SiteIconRequest *request) {
    while (request.next < request.candidates.count) {
        NSString *address = request.candidates[request.next++];
        NSURL *url = [NSURL URLWithString:address];
        NSData *source = SiteIconDigest(address);
        if (!url || SiteIconHasFailed(request.host, url.absoluteString)) continue;
        SiteIcon *known = SiteIconFromSource(source);
        if (known && SiteIconToday() - known->day < SiteIconFreshDays && SiteIconToday() >= known->day) {
            SiteIconAssign(request.page, known);
            break;
        }
        if ([url.scheme.lowercaseString isEqual:@"data"]) {
            uint64_t epoch = siteIconEpoch;
            dispatch_async(SiteIconWork(), ^{
                SiteIcon *icon = SiteIconDecode([NSData dataWithContentsOfURL:url]);
                if (icon) { icon.source = source; icon->day = SiteIconToday(); }
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (epoch != siteIconEpoch) return;
                    if (icon) { SiteIconAssign(request.page, icon); SiteIconPump(); }
                    else { SiteIconFailed(request.host, url.absoluteString, NO); SiteIconAdvance(request); }
                });
            });
            return;
        }
        if (!SiteIconAllowed(url, request.page)) continue;
        // Pages on one host share a fetch. Other hosts have their own rules.
        NSString *key = [NSString stringWithFormat:@"%@ %@ %@", request.page.scheme, request.host, address];
        SiteIconFetch *fetch = siteIconFetches[key];
        if (fetch) { [fetch.waiting addObject:request]; return; }
        if (siteIconQueue.count >= SiteIconMaxWaiting) break;
        fetch = [SiteIconFetch new];
        fetch.url = url;
        fetch.page = request.page;
        fetch.source = source;
        fetch.key = key;
        fetch.waiting = [NSMutableArray arrayWithObject:request];
        siteIconFetches[key] = fetch;
        [siteIconQueue addObject:fetch];
        break;
    }
    SiteIconPump();
}

#pragma mark Choosing

// 1 is ideal. Without sizes an icon counts as ideal, as in Chrome, because it
// may well be. Larger images shrink well, smaller ones look soft.
static double SiteIconScore(NSString *sizes) {
    double best = -1;
    for (NSString *part in [sizes.lowercaseString componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        if ([part isEqual:@"any"]) return 1;
        NSInteger side = part.integerValue;
        if (side <= 0 || ![part containsString:@"x"]) continue;
        double score = side == SiteIconEdge ? 1 : side > SiteIconEdge ? 0.5 + 0.4 * SiteIconEdge / side : 0.5 * side / SiteIconEdge;
        best = MAX(best, score);
    }
    return best < 0 ? 1 : best;
}
// `declared` holds @[address, sizes, type] in document order.
static NSArray<NSString *> *SiteIconCandidates(NSURL *page, NSArray *declared) {
    NSMutableArray<NSArray *> *scored = [NSMutableArray array];
    for (NSArray *link in declared) {
        if (![link isKindOfClass:NSArray.class] || link.count != 3) continue;
        NSString *address = link[0], *sizes = link[1], *type = link[2];
        if (![address isKindOfClass:NSString.class] || ![sizes isKindOfClass:NSString.class] ||
            ![type isKindOfClass:NSString.class] || !address.length) continue;
        NSString *lower = [address substringToIndex:MIN(address.length, (NSUInteger)64)].lowercaseString;
        NSString *path = [lower hasPrefix:@"data:"] ? @"" : [NSURL URLWithString:address].path.lowercaseString;
        if ([type.lowercaseString hasPrefix:@"image/svg"] || [lower hasPrefix:@"data:image/svg"] || [path hasSuffix:@".svg"]) continue;
        [scored addObject:@[address, @(SiteIconScore(sizes))]];
    }
    [scored sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [b[1] compare:a[1]]; }];
    NSMutableOrderedSet *addresses = [NSMutableOrderedSet orderedSet];
    for (NSArray *entry in scored) if (addresses.count < SiteIconMaxCandidates) [addresses addObject:entry[0]];
    NSURLComponents *root = [NSURLComponents new];
    root.scheme = page.scheme.lowercaseString;
    root.percentEncodedHost = [NSURLComponents componentsWithURL:page resolvingAgainstBaseURL:YES].percentEncodedHost;
    root.port = page.port;
    root.path = @"/favicon.ico";
    if (root.string) [addresses addObject:root.string];
    return addresses.array;
}

#pragma mark Interface

// Call once at launch with the app's private directory, or nil to keep icons
// in memory only (smoke test).
// `world` runs the one query for a page's icon links. Pass an isolated world
// the app already uses on every page: a new one costs each page process about
// 0.4 MB. nil means WebKit's default client world.
static void SiteIconsConfigure(NSString *directory, bool (*blocked)(const char *, const char *), WKContentWorld *world) {
    siteIconsEnabled = YES;
    siteIconWorld = world;
    siteIconDirectory = directory.copy;
    siteIconBlocked = blocked;
}

static void SiteIconsRequest(NSURL *page, NSArray *declared) {
    NSString *scheme = page.scheme.lowercaseString, *host = SiteIconHost(page);
    if (!host || !([scheme isEqual:@"http"] || [scheme isEqual:@"https"])) return;
    SiteIconsLoad();
    if (!siteIconFetches) { siteIconFetches = [NSMutableDictionary dictionary]; siteIconQueue = [NSMutableArray array]; }
    SiteIconRequest *request = [SiteIconRequest new];
    request.page = page;
    request.host = host;
    request.candidates = SiteIconCandidates(page, declared);
    SiteIconAdvance(request);
}

// Call after a main-frame load finishes. The prototype call keeps an element
// named "querySelectorAll" from standing in for the method.
static void SiteIconsPageFinished(WKWebView *web) {
    NSURL *page = web.URL;
    NSString *scheme = page.scheme.lowercaseString;
    if (!siteIconsEnabled || !page.host.length || !([scheme isEqual:@"http"] || [scheme isEqual:@"https"])) return;
    uint64_t epoch = siteIconEpoch;
    __weak WKWebView *weak = web;
    [web evaluateJavaScript:
        @"(() => { const out = [];"
         "for (const l of Document.prototype.querySelectorAll.call(document, 'link[rel][href]')) {"
         "  if (!/(^|\\s)icon(\\s|$)/i.test(l.rel) || l.href.length > 65536 || (l.media && !matchMedia(l.media).matches)) continue;"
         "  if (out.push([l.href, String(l.sizes), l.type]) == 32) break;"
         "} return out; })()"
        inFrame:nil inContentWorld:siteIconWorld ?: WKContentWorld.defaultClientWorld completionHandler:^(id value, NSError *error) {
            // The page moved on, or history was cleared meanwhile.
            if (epoch != siteIconEpoch || ![weak.URL isEqual:page]) return;
            SiteIconsRequest(page, [value isKindOfClass:NSArray.class] ? value : @[]);
        }];
}

// The icon last seen on a host, or nil. "www." counts as the same site if the
// exact host has no icon, because one usually redirects to the other.
static NSImage *SiteIconForHost(NSString *name) {
    SiteIconsLoad();
    NSString *host = name.lowercaseString;
    if (!host.length) return nil;
    SiteIcon *icon = siteIconHosts[host] ?: siteIconHosts[[host hasPrefix:@"www."] ? [host substringFromIndex:4] : [@"www." stringByAppendingString:host]];
    return icon.image;
}
// The icon of a page, otherwise of its host. Works for unloaded tabs,
// bookmarks, history and suggestions. Never loads or fetches anything.
static NSImage *SiteIconForAddress(NSString *address) {
    SiteIconsLoad();
    NSURL *url = address.length ? [NSURL URLWithString:address] : nil;
    NSString *scheme = url.scheme.lowercaseString;
    if (!([scheme isEqual:@"http"] || [scheme isEqual:@"https"])) return nil;
    SiteIcon *icon = siteIconPages.count ? siteIconPages[SiteIconPageKey(url)][1] : nil;
    return icon ? icon.image : SiteIconForHost(SiteIconHost(url));
}

// Reload Ignoring Cache: allow addresses that failed to be tried again.
static void SiteIconsRetry(NSURL *page) {
    NSString *host = SiteIconHost(page);
    for (NSData *source in siteIconFailureOrder.copy)
        if ([siteIconFailures[source][0] isEqual:host]) {
            [siteIconFailures removeObjectForKey:source];
            [siteIconFailureOrder removeObject:source];
        }
}

// Forget icons and stop fetches: every site if `site` is nil (any history
// range, cookies or cache), otherwise the site and its subdomains (Delete
// Site, removing its website data). Icons keep no visit times, so a range
// cannot be narrowed. Returns NO if a file with the old hosts may remain.
static BOOL SiteIconsForget(NSString *site) {
    SiteIconsLoad();
    siteIconEpoch++;
    siteIconDirty = NO;  // Everything kept is written below.
    NSString *host = site.lowercaseString, *suffix = [@"." stringByAppendingString:host ?: @""];
    BOOL (^gone)(NSString *) = ^BOOL(NSString *other) {
        return !host || [other isEqual:host] || [other hasSuffix:suffix];
    };
    // A fetch serves pages of one host, so it stops as a whole.
    for (SiteIconFetch *fetch in siteIconFetches.allValues) {
        if (!gone(SiteIconHost(fetch.page))) continue;
        [fetch.waiting removeAllObjects];
        [siteIconFetches removeObjectForKey:fetch.key];
        if ([siteIconQueue containsObject:fetch]) [siteIconQueue removeObject:fetch];
        else SiteIconFinish(fetch, nil, SiteIconStopped);
    }
    for (NSString *other in siteIconHostOrder.copy) if (gone(other)) {
        [siteIconHosts removeObjectForKey:other];
        [siteIconHostOrder removeObject:other];
    }
    for (NSData *key in siteIconPageOrder.copy) if (gone(siteIconPages[key][0])) {
        [siteIconPages removeObjectForKey:key];
        [siteIconPageOrder removeObject:key];
    }
    for (NSData *source in siteIconFailureOrder.copy) if (gone(siteIconFailures[source][0])) {
        [siteIconFailures removeObjectForKey:source];
        [siteIconFailureOrder removeObject:source];
    }
    NSString *file = SiteIconFile();
    __block BOOL ok = YES;
    if (file) {
        NSDictionary *snapshot = siteIconHosts.count ? SiteIconSnapshot() : nil;
        // After any earlier write, and finished before the user is told.
        dispatch_sync(SiteIconDisk(), ^{
            unlink(SiteIconTemp(file).fileSystemRepresentation);
            if (snapshot && SiteIconWrite(file, snapshot)) return;
            // Losing other sites' icons is better than keeping a cleared host.
            ok = unlink(file.fileSystemRepresentation) == 0 || errno == ENOENT;
        });
    }
    SiteIconNotify(nil);
    return ok;
}
