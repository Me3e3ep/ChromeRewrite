// Table test for typed address classification and search encoding. Pure
// Foundation: no window, network or profile.
#import "../../native/TypedInput.h"
#include <stdio.h>

static int failures;

static void row(NSString *input, ShellInputKind kind, NSString *expected, NSString *fallback) {
    NSURL *url = nil, *back = nil;
    ShellInputKind got = ShellClassifyInput(input, &url, &back);
    NSString *u = url.absoluteString, *b = back.absoluteString;
    BOOL ok = got == kind && (expected ? [u isEqual:expected] : !u) && (fallback ? [b isEqual:fallback] : !b);
    if (!ok) {
        failures++;
        fprintf(stderr, "FAIL %-28s kind %ld want %ld  url %s want %s  fallback %s want %s\n",
                input.UTF8String, (long)got, (long)kind, u.UTF8String ?: "-", expected.UTF8String ?: "-",
                b.UTF8String ?: "-", fallback.UTF8String ?: "-");
    }
}
static NSString *q(NSString *value) { return [@"https://www.google.com/search?q=" stringByAppendingString:value]; }

int main(void) {
 @autoreleasepool {
    ShellInputKind S = ShellInputSearch, U = ShellInputURL, L = ShellInputLocal, E = ShellInputEmpty;
    // F02: reserved characters in searches.
    row(@"what is c++", S, q(@"what+is+c%2B%2B"), nil);
    row(@"c++", S, q(@"c%2B%2B"), nil);
    row(@"2+2", S, q(@"2%2B2"), nil);
    row(@"a&b=c #1 100%", S, q(@"a%26b%3Dc+%231+100%25"), nil);
    row(@"café naïve", S, q(@"caf%C3%A9+na%C3%AFve"), nil);
    row(@"日本 語", S, q(@"%E6%97%A5%E6%9C%AC+%E8%AA%9E"), nil);
    row(@"a/b?c", S, q(@"a%2Fb%3Fc"), nil);  // no known TLD and no trailing slash
    row(@"intranet/wiki/", U, @"https://intranet/wiki/", nil);
    row(@"?example.com", S, q(@"example.com"), nil);
    // F06: hosts Chrome treats as URLs without a scheme.
    row(@"localhost", U, @"http://localhost/", nil);
    row(@"localhost:8000", U, @"http://localhost:8000/", nil);
    row(@"localhost:8000/index.html?x=1#y", U, @"http://localhost:8000/index.html?x=1#y", nil);
    row(@"app.localhost", U, @"http://app.localhost/", nil);
    row(@"127.0.0.1:8080", U, @"http://127.0.0.1:8080/", nil);
    row(@"127.0.0.1", U, @"http://127.0.0.1/", nil);
    row(@"192.168.1.10", U, @"http://192.168.1.10/", nil);
    row(@"10.0.0.1/admin", U, @"https://10.0.0.1/admin", nil);
    row(@"[::1]", U, @"http://[::1]/", nil);
    row(@"[::1]:8080/x", U, @"http://[::1]:8080/x", nil);
    row(@"intranet:8080", U, @"http://intranet:8080/", nil);
    row(@"intranet:80", U, @"http://intranet/", nil);  // has_port, then canonicalized away
    row(@"localhost.", U, @"http://localhost/", nil);
    row(@"foo_bar.example.com", U, @"https://foo_bar.example.com/", @"http://foo_bar.example.com/");
    // A non-default port is never upgraded, 443 included (ShouldUpgradeToHttps).
    row(@"example.com:443", U, @"http://example.com:443/", nil);
    row(@"intranet/", U, @"http://intranet/", nil);
    row(@"node.js/", U, @"http://node.js/", nil);
    // Known TLDs: https first, then http after a connection or TLS failure.
    row(@"example.com", U, @"https://example.com/", @"http://example.com/");
    row(@"Example.COM/Path?q=1", U, @"https://example.com/Path?q=1", nil);
    row(@"neverssl.com", U, @"https://neverssl.com/", @"http://neverssl.com/");
    row(@"en.wikipedia.org/wiki/C++", U, @"https://en.wikipedia.org/wiki/C++", nil);
    row(@"example.com:80", U, @"https://example.com/", @"http://example.com/");
    row(@"example.com:8080", U, @"http://example.com:8080/", nil);
    row(@"main.py", U, @"https://main.py/", @"http://main.py/");
    // Searches: Chrome's QUERY and UNKNOWN inputs.
    row(@"intranet", S, q(@"intranet"), nil);
    row(@"node.js", S, q(@"node.js"), nil);
    row(@"3.14", S, q(@"3.14"), nil);
    row(@"1.2.3", S, q(@"1.2.3"), nil);
    row(@"42", S, q(@"42"), nil);
    row(@"300.1.1.1", S, q(@"300.1.1.1"), nil);
    row(@"user@example.com", S, q(@"user%40example.com"), nil);
    // A password is never sent to search: "user:password@host" is an address.
    // A password is never sent to search: one "user:password@host" token is an
    // address or nothing. It is upgraded to https but never falls back to
    // http, which would send the password in cleartext.
    row(@"user:secret@example.com", U, @"https://user:secret@example.com/", nil);
    row(@"user:secret@example.com/a?b", U, @"https://user:secret@example.com/a?b", nil);
    row(@"user:secret@intranet", U, @"https://user:secret@intranet", nil);
    row(@"user:secret@localhost:8000/x", U, @"https://user:secret@localhost:8000/x", nil);
    row(@"user:pa#ss@example.com", U, @"https://user:pa%23ss@example.com/", nil);
    row(@"user:pa/ss@example.com", U, @"https://user:pa%2Fss@example.com/", nil);
    row(@"user:pa?ss@example.com/x", U, @"https://user:pa%3Fss@example.com/x", nil);
    row(@"user:p@ss@example.com", U, @"https://user:p%40ss@example.com/", nil);
    row(@"user:p@example.com/?to=a@b.org", U, @"https://user:p@example.com/?to=a@b.org", nil);
    row(@"user:pa%23ss@example.com", U, @"https://user:pa%23ss@example.com/", nil);
    row(@"https://user:pa#ss@example.com/", U, @"https://user:pa%23ss@example.com/", nil);
    row(@"user:secret@bad_host!", E, nil, nil);
    row(@"http:user:secret@example.com", E, nil, nil);
    row(@"ftp://user:secret@example.com", E, nil, nil);
    row(@"http://user:secret@exa mple.com", E, nil, nil);
    // Text with whitespace is a search, as in Chromium, and mailto: never
    // opens the host after the "@".
    row(@"user:secret@exa mple.com", E, nil, nil);
    row(@"user:secret@", E, nil, nil);
    row(@":secret@example.com", E, nil, nil);
    row(@"user:secret@example.com/a b", E, nil, nil);
    row(@"https://user:secret@-invalid.com/", E, nil, nil);
    row(@"user:secret@example.com:443", U, @"https://user:secret@example.com:443/", nil);
    row(@"example.com:8080/private", U, @"https://example.com:8080/private", nil);
    row(@"example.com?token=demo", U, @"https://example.com/?token=demo", nil);
    row(@"to: bob@example.com", S, q(@"to%3A+bob%40example.com"), nil);
    row(@"meet 10:30 with joe@example.com", S, q(@"meet+10%3A30+with+joe%40example.com"), nil);
    row(@"what does foo:bar@baz mean", S, q(@"what+does+foo%3Abar%40baz+mean"), nil);
    row(@"mailto:bob@example.com", S, q(@"mailto%3Abob%40example.com"), nil);
    row(@"MAILTO:bob@example.com", S, q(@"MAILTO%3Abob%40example.com"), nil);
    row(@"sip:alice@example.com", S, q(@"sip%3Aalice%40example.com"), nil);
    row(@"xmpp:alice@example.com", S, q(@"xmpp%3Aalice%40example.com"), nil);
    row(@"acct:alice@example.com", S, q(@"acct%3Aalice%40example.com"), nil);
    // A port before the first "/", "?" or "#": the '@' is in the path,
    // query or fragment, never credentials.
    row(@"localhost:3000/@scope/pkg", U, @"http://localhost:3000/@scope/pkg", nil);
    row(@"https://example.com:8443/@user/post", U, @"https://example.com:8443/@user/post", nil);
    row(@"http://localhost:3000/?email=a@b.com", U, @"http://localhost:3000/?email=a@b.com", nil);
    row(@"localhost:3000/?email=a@b.com", U, @"http://localhost:3000/?email=a@b.com", nil);
    row(@"[::1]:8080/@x", U, @"http://[::1]:8080/@x", nil);
    row(@"http://[::1]:8080/@x/y", U, @"http://[::1]:8080/@x/y", nil);
    row(@"example.com/?to=a@b.org", U, @"https://example.com/?to=a@b.org", nil);
    row(@"example.com/#a@b.org", U, @"https://example.com/#a@b.org", nil);
    row(@"https://example.com/?to=a@b.org", U, @"https://example.com/?to=a@b.org", nil);
    row(@"https://example.com/#x:y@b.org", U, @"https://example.com/#x:y@b.org", nil);
    row(@"user:8080@example.com", U, @"https://user:8080@example.com/", nil);
    row(@"user:pa/ss@intranet", U, @"https://user:pa%2Fss@intranet", nil);
    row(@"note:remember", S, q(@"note%3Aremember"), nil);
    row(@"localhost:99999", S, q(@"localhost%3A99999"), nil);
    row(@"example.com is down", S, q(@"example.com+is+down"), nil);
    row(@"printer.local", S, q(@"printer.local"), nil);
    row(@"javascript:alert(1)", S, q(@"javascript%3Aalert%281%29"), nil);
    // Explicit schemes are kept, spaces in the path included.
    row(@"http://example.com", U, @"http://example.com", nil);
    row(@"HTTP://localhost:8000/a", U, @"HTTP://localhost:8000/a", nil);
    row(@"https://example.com/a b", U, @"https://example.com/a%20b", nil);
    row(@"http://[::1]:8080/", U, @"http://[::1]:8080/", nil);
    row(@"http://foo_bar.example.com/", U, @"http://foo_bar.example.com/", nil);
    row(@"http://localhost.", U, @"http://localhost.", nil);
    row(@"http://user:secret@example.com/", U, @"http://user:secret@example.com/", nil);
    row(@"http://exa mple.com", S, q(@"http%3A%2F%2Fexa+mple.com"), nil);
    row(@"http:example.com", S, q(@"http%3Aexample.com"), nil);
    // Addresses that already parse, as restored tabs and copied links are,
    // load exactly as given.
    for (NSString *address in @[@"https://example.com/", @"http://neverssl.example/a?b=c#d", @"https://example.com:8443/@user/post",
                                 @"http://localhost:3000/?email=a@b.com", @"https://user:pw@example.com/x", @"http://[::1]:8080/@x",
                                 @"https://example.com/a%20b?q=c%2B%2B", @"http://intranet/", @"https://xn--p1ai/", @"http://127.0.0.1:8000/x@y"])
        row(address, U, address, nil);
    // Local and empty input is left to the host.
    row(@"file:///tmp/a.pdf", L, nil, nil);
    row(@"/Users/me/a.pdf", L, nil, nil);
    row(@"about:blank", L, nil, nil);
    row(@"   ", E, nil, nil);
    row(@"?", E, nil, nil);
    // The smoke test's https port hook upgrades loopback only.
    ShellTypedInputHTTPSPortForTesting = 4443;
    row(@"127.0.0.1:8080/x", U, @"https://127.0.0.1:4443/x", @"http://127.0.0.1:8080/x");
    row(@"localhost:8080/x", U, @"http://localhost:8080/x", nil);
    ShellTypedInputHTTPSPortForTesting = 0;

    // Loopback hosts are potentially trustworthy: no "Not secure".
    for (NSString *h in @[@"localhost", @"a.localhost", @"127.0.0.1", @"127.9.8.7", @"[::1]", @"::1", @"LOCALHOST."])
        if (!ShellLoopbackHost(h)) { failures++; fprintf(stderr, "FAIL loopback %s\n", h.UTF8String); }
    for (NSString *h in @[@"example.com", @"10.0.0.1", @"128.0.0.1", @"localhost.example.com", @"[::2]"])
        if (ShellLoopbackHost(h)) { failures++; fprintf(stderr, "FAIL not loopback %s\n", h.UTF8String); }

    // Fallback errors: refused, reset, timed out and TLS handshake failures
    // only. Certificate errors never fall back.
    NSError *(^err)(NSInteger) = ^(NSInteger code) { return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:nil]; };
    NSError *(^tls)(NSDictionary *) = ^(NSDictionary *info) {
        return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorSecureConnectionFailed userInfo:info];
    };
    for (NSNumber *code in @[@(NSURLErrorCannotConnectToHost), @(NSURLErrorSecureConnectionFailed),
                              @(NSURLErrorTimedOut), @(NSURLErrorNetworkConnectionLost)])
        if (!ShellHTTPSFallbackError(err(code.integerValue))) { failures++; fprintf(stderr, "FAIL fallback %ld\n", code.longValue); }
    for (NSNumber *code in @[@(NSURLErrorCannotFindHost), @(NSURLErrorDNSLookupFailed), @(NSURLErrorNotConnectedToInternet),
                              @(NSURLErrorCancelled), @(NSURLErrorBadURL), @(NSURLErrorClientCertificateRequired),
                              @(NSURLErrorClientCertificateRejected), @(NSURLErrorBadServerResponse),
                              @(NSURLErrorCannotParseResponse), @(NSURLErrorHTTPTooManyRedirects),
                              @(NSURLErrorServerCertificateHasBadDate), @(NSURLErrorServerCertificateUntrusted),
                              @(NSURLErrorServerCertificateHasUnknownRoot), @(NSURLErrorServerCertificateNotYetValid),
                              @(NSURLErrorAppTransportSecurityRequiresSecureConnection), @(NSURLErrorUnknown)])
        if (ShellHTTPSFallbackError(err(code.integerValue))) { failures++; fprintf(stderr, "FAIL no fallback %ld\n", code.longValue); }
    if (ShellHTTPSFallbackError([NSError errorWithDomain:@"WebKitErrorDomain" code:102 userInfo:nil])) failures++;
    for (NSNumber *code in @[@(NSURLErrorServerCertificateHasBadDate), @(NSURLErrorServerCertificateUntrusted),
                              @(NSURLErrorServerCertificateHasUnknownRoot), @(NSURLErrorServerCertificateNotYetValid)])
        if (!ShellCertificateError(err(code.integerValue))) { failures++; fprintf(stderr, "FAIL certificate %ld\n", code.longValue); }
    if (ShellCertificateError(err(NSURLErrorSecureConnectionFailed)) || ShellCertificateError(err(NSURLErrorCannotConnectToHost)) ||
        ShellCertificateError(err(NSURLErrorClientCertificateRequired))) { failures++; fprintf(stderr, "FAIL not certificate errors\n"); }
    // A generic TLS failure is a certificate error, and never falls back, when
    // a peer trust or chain is attached or the SSL code is a certificate one
    // (-9807 chain invalid, -9813 no root, -9814 expired, -9843 host mismatch).
    NSError *cert = err(NSURLErrorServerCertificateUntrusted);
    for (NSNumber *code in @[@(NSURLErrorNetworkConnectionLost), @(NSURLErrorTimedOut),
                             @(NSURLErrorSecureConnectionFailed), @(NSURLErrorCannotConnectToHost)]) {
        for (NSDictionary *info in @[@{NSUnderlyingErrorKey:tls(@{NSUnderlyingErrorKey:cert})},
                                     @{NSMultipleUnderlyingErrorsKey:@[cert]},
                                     @{NSURLErrorFailingURLPeerTrustErrorKey:@"trust"}]) {
            NSError *wrapped = [NSError errorWithDomain:NSURLErrorDomain code:code.integerValue userInfo:info];
            if (ShellHTTPSFallbackError(wrapped)) failures++;
        }
    }
    // Other SSL codes (-9806 closed abort, -9824 handshake, -9836 protocol
    // version) still fall back.
    for (NSDictionary *info in @[@{@"_kCFStreamErrorCodeKey": @(-9807)}, @{@"_kCFStreamErrorCodeKey": @(-9813)},
                                 @{@"_kCFStreamErrorCodeKey": @(-9814)}, @{@"_kCFStreamErrorCodeKey": @(-9843)},
                                 @{@"_kCFStreamErrorCodeKey": @(-9828)}, @{@"NSErrorPeerCertificateChainKey": @[]},
                                 @{NSURLErrorFailingURLPeerTrustErrorKey: @"trust"}])
        if (!ShellCertificateError(tls(info)) || ShellHTTPSFallbackError(tls(info))) {
            failures++; fprintf(stderr, "FAIL certificate TLS failure %s\n", info.description.UTF8String);
        }
    for (NSNumber *ssl in @[@(-9806), @(-9824), @(-9836), @(-9809)])
        if (ShellCertificateError(tls(@{@"_kCFStreamErrorCodeKey": ssl})) || !ShellHTTPSFallbackError(tls(@{@"_kCFStreamErrorCodeKey": ssl}))) {
            failures++; fprintf(stderr, "FAIL handshake failure %ld\n", ssl.longValue);
        }
    if (!ShellKnownTLD(@"com") || !ShellKnownTLD(@"py") || ShellKnownTLD(@"js") || ShellKnownTLD(@"local") ||
        !ShellKnownTLD(@"xn--p1ai") || !ShellKnownTLD(@"COM") || !ShellKnownTLD(@"kids") || ShellKnownTLD(@"afamilycompany")) { failures++; fprintf(stderr, "FAIL known TLDs\n"); }

    if (failures) { fprintf(stderr, "%d typed input rows failed\n", failures); return 1; }
    puts("Typed input classification and search encoding checks passed");
 }
 return 0;
}
