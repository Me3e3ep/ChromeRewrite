// Typed address classification, following Chromium's omnibox (checked
// 2026-12-22 against main): components/omnibox/browser/autocomplete_input.cc
// (AutocompleteInput::Parse and ShouldUpgradeToHttps), components/url_formatter/
// url_fixer.cc and chrome/browser/ssl/https_upgrades_interceptor.cc.
//
// Chrome's UNKNOWN inputs ("intranet", "node.js", "user@host") default to a
// search, so this returns either a URL or a search for every non-empty input.
#pragma once
#import <Foundation/Foundation.h>
#include <arpa/inet.h>
#include <stdlib.h>
#include <string.h>
#import "KnownTLDs.h"

// Like Chromium's https_port_for_testing: when set, a typed 127.0.0.1:PORT is
// upgraded to https on this port and falls back to the typed http address.
// Only the offline smoke test sets it.
static uint16_t ShellTypedInputHTTPSPortForTesting __attribute__((unused));

// Google search, encoded as Chrome's search template does: spaces become "+",
// and everything but the RFC 3986 unreserved set is percent-encoded as UTF-8.
// "what is c++" → q=what+is+c%2B%2B.
__attribute__((unused)) static NSString *ShellSearchQueryValue(NSString *query) {
    static NSCharacterSet *allowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        allowed = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~ "];
    });
    NSString *escaped = [query stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
    return [escaped stringByReplacingOccurrencesOfString:@" " withString:@"+"];
}
__attribute__((unused)) static NSURL *ShellSearchURL(NSString *query) {
    return [NSURL URLWithString:[@"https://www.google.com/search?q=" stringByAppendingString:ShellSearchQueryValue(query)]];
}

static int ShellCompareTLD(const void *key, const void *item) {
    return strcmp((const char *)key, *(const char *const *)item);
}
// net::registry_controlled_domains with EXCLUDE_UNKNOWN_REGISTRIES and
// EXCLUDE_PRIVATE_REGISTRIES: only ICANN suffixes count. Punycode labels are
// accepted because the list holds their Unicode form.
__attribute__((unused)) static BOOL ShellKnownTLD(NSString *label) {
    if (!label.length) return NO;
    if ([label hasPrefix:@"xn--"]) return label.length > 4;
    const char *key = label.lowercaseString.UTF8String;
    return key && bsearch(key, ShellKnownTLDs, sizeof ShellKnownTLDs / sizeof *ShellKnownTLDs,
                          sizeof *ShellKnownTLDs, ShellCompareTLD) != NULL;
}

// network::IsUrlPotentiallyTrustworthy for http hosts: localhost names and
// loopback addresses. security_state.cc shows no "Not secure" for these.
__attribute__((unused)) static BOOL ShellLoopbackHost(NSString *host) {
    NSString *h = host.lowercaseString;
    if ([h hasPrefix:@"["] && [h hasSuffix:@"]"]) h = [h substringWithRange:NSMakeRange(1, h.length - 2)];
    while ([h hasSuffix:@"."]) h = [h substringToIndex:h.length - 1];
    if ([h isEqual:@"localhost"] || [h hasSuffix:@".localhost"]) return YES;
    struct in_addr v4;
    struct in6_addr v6;
    if (inet_pton(AF_INET, h.UTF8String ?: "", &v4) == 1) return (ntohl(v4.s_addr) >> 24) == 127;
    if (inet_pton(AF_INET6, h.UTF8String ?: "", &v6) == 1) return IN6_IS_ADDR_LOOPBACK(&v6);
    return NO;
}

static NSURL *ShellParseURL(NSString *text) {
    if (@available(macOS 14.0, *)) return [NSURL URLWithString:text encodingInvalidCharacters:YES];
    NSString *escaped = [text stringByAddingPercentEncodingWithAllowedCharacters:
        [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%"]];
    return escaped ? [NSURL URLWithString:escaped] : nil;
}

static BOOL ShellAllDigits(NSString *s) {
    if (!s.length) return NO;
    return [s rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
}

// Host labels: letters (any script), digits, hyphens and underscores, which
// GURL canonicalizes as host characters; no empty labels except one final
// dot ("localhost.").
static BOOL ShellValidHostName(NSString *host) {
    NSMutableCharacterSet *allowed = [NSMutableCharacterSet alphanumericCharacterSet];
    [allowed addCharactersInString:@"-._"];
    if ([host hasSuffix:@"."]) host = [host substringToIndex:host.length - 1];
    if (!host.length || [host rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return NO;
    for (NSString *label in [host componentsSeparatedByString:@"."])
        if (!label.length || label.length > 63 || [label hasPrefix:@"-"] || [label hasSuffix:@"-"]) return NO;
    return YES;
}

typedef NS_ENUM(NSInteger, ShellInputKind) {
    ShellInputEmpty,   // Nothing to load.
    ShellInputLocal,   // file:, about: and absolute paths; the host handles them.
    ShellInputURL,
    ShellInputSearch,
};

// A leading "?" forces a search, as in Chrome.
static ShellInputKind ShellSearchKind(NSString *text, NSURL **url) {
    // A malformed authority (including an empty host) may have failed every
    // URL parser. Never turn its userinfo into a search or a search-history row.
    if (![text hasPrefix:@"?"] && [text containsString:@"@"]) {
        NSRange colon = [text rangeOfString:@":"];
        if (colon.location != NSNotFound) {
            NSString *prefix = [text substringToIndex:colon.location];
            NSString *rest = [text substringFromIndex:NSMaxRange(colon)];
            if ([rest hasPrefix:@"//"] ||
                ([prefix rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location == NSNotFound &&
                 ![rest hasPrefix:@" "] && [rest containsString:@"@"] &&
                 ![@[@"mailto", @"sip", @"sips", @"xmpp", @"acct"] containsObject:prefix.lowercaseString]))
                return ShellInputEmpty;
        }
    }
    NSString *q = [text hasPrefix:@"?"] ? [[text substringFromIndex:1]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : text;
    if (!q.length) return ShellInputEmpty;
    if (url) *url = ShellSearchURL(q);
    return ShellInputSearch;
}

// "user:password@host…" as one token: a user name, a colon, then an '@'
// that a host follows. Returns the index of the '@' ending the credentials,
// or NSNotFound. The password may hold '/', '?', '#' and '@'; when several
// '@' could end it, the last one whose credentials hold none of "/?#" wins,
// so "u:p@ss@example.com" keeps "p@ss" and "u:p@example.com/?to=a@b" keeps "p".
// A port before the first "/", "?" or "#" makes it host:port, and a later
// '@' belongs to the path or query ("localhost:3000/@scope/pkg"), while
// "user:8080@example.com" has no delimiter before the '@' and stays
// credentials. "mailto:", "sip:", "xmpp:" and "acct:" are schemes whose
// "user@host" is not an address to open.
static NSUInteger ShellCredentialsEnd(NSString *token) {
    NSRange colon = [token rangeOfString:@":"];
    if (colon.location == NSNotFound || colon.location == 0) return NSNotFound;
    NSString *user = [token substringToIndex:colon.location];
    NSCharacterSet *delimiters = [NSCharacterSet characterSetWithCharactersInString:@"/?#"];
    if ([user rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#@[]"]].location != NSNotFound ||
        [@[@"mailto", @"sip", @"sips", @"xmpp", @"acct"] containsObject:user.lowercaseString]) return NSNotFound;
    NSString *afterColon = [token substringFromIndex:NSMaxRange(colon)];
    NSRange cut = [afterColon rangeOfCharacterFromSet:delimiters];
    NSString *port = cut.location == NSNotFound ? afterColon : [afterColon substringToIndex:cut.location];
    if (port.length && port.length <= 5 && [port rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound)
        return NSNotFound;  // host:port, then a path, query or fragment
    NSUInteger plain = NSNotFound, any = NSNotFound;
    for (NSUInteger i = colon.location + 1; i < token.length; i++) {
        if ([token characterAtIndex:i] != '@') continue;
        NSString *rest = [token substringFromIndex:i + 1];
        NSRange end = [rest rangeOfCharacterFromSet:delimiters];
        NSString *authority = end.location == NSNotFound ? rest : [rest substringToIndex:end.location];
        if (!authority.length || [authority containsString:@"@"]) continue;
        any = i;
        if ([[token substringToIndex:i] rangeOfCharacterFromSet:delimiters].location == NSNotFound) plain = i;
    }
    return plain != NSNotFound ? plain : any;
}

__attribute__((unused)) static ShellInputKind ShellClassifyInput(NSString *raw, NSURL **url, NSURL **fallback);

// The address for credentials ending at token[at]. The host part is
// classified as typed (https for a known TLD), but the http fallback is never
// offered: it would send the password in cleartext. Unparseable → nothing.
static ShellInputKind ShellCredentialAddress(NSString *scheme, NSString *token, NSUInteger at, NSURL **url) {
    NSString *userinfo = [token substringToIndex:at], *after = [token substringFromIndex:at + 1];
    NSRange colon = [userinfo rangeOfString:@":"];
    NSString *user = [userinfo substringToIndex:colon.location], *password = [userinfo substringFromIndex:NSMaxRange(colon)];
    NSURL *hostURL = nil;
    if (!scheme && ShellClassifyInput(after, &hostURL, NULL) != ShellInputURL) hostURL = nil;
    if (!hostURL) hostURL = ShellParseURL([NSString stringWithFormat:@"%@://%@", scheme ?: @"https", after]);
    NSString *host = hostURL.host;
    BOOL ip = [host containsString:@":"] || inet_pton(AF_INET, host.UTF8String ?: "", &(struct in_addr){0}) == 1;
    if (!host.length || !(ip || ShellValidHostName(host))) return ShellInputEmpty;
    NSURLComponents *parts = [NSURLComponents componentsWithURL:hostURL resolvingAgainstBaseURL:NO];
    // An implicit scheme never authorizes a cleartext password, even on
    // loopback, private hosts, or explicitly numbered ports.
    if (!scheme) parts.scheme = @"https";
    parts.user = user.stringByRemovingPercentEncoding ?: user;  // The setters encode "/?#@:".
    parts.password = password.stringByRemovingPercentEncoding ?: password;
    if (!parts.URL) return ShellInputEmpty;
    if (url) *url = parts.URL;
    return ShellInputURL;
}

// Classifies typed text. For ShellInputURL and ShellInputSearch, *url is the
// address to load. When a bare host was upgraded to https, *fallback is the
// http address to try after a connection or TLS failure; otherwise nil.
static ShellInputKind ShellClassifyInput(NSString *raw, NSURL **url, NSURL **fallback) {
    if (url) *url = nil;
    if (fallback) *fallback = nil;
    NSString *text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length) return ShellInputEmpty;
    NSString *lower = text.lowercaseString;
    if ([text hasPrefix:@"/"] || [text hasPrefix:@"~"] || [lower hasPrefix:@"file:"] || [lower hasPrefix:@"about:"])
        return ShellInputLocal;
    if ([text hasPrefix:@"?"]) return ShellSearchKind(text, url);
    // Detect credentials before treating spaces or invalid hosts as searches.
    NSRange separator = [text rangeOfString:@"://"];
    if (separator.location != [text rangeOfString:@":"].location) separator.location = NSNotFound;
    NSString *scheme = separator.location != NSNotFound && separator.location > 0 ?
        [lower substringToIndex:separator.location] : nil;
    NSString *token = scheme ? [text substringFromIndex:NSMaxRange(separator)] : text;
    // An http(s) address that already parses keeps the host its parser gives
    // it, so restored and copied addresses are never reinterpreted; only one
    // that does not parse is repaired ("https://u:pa#ss@host").
    BOOL web = [scheme isEqual:@"http"] || [scheme isEqual:@"https"];
    NSURL *strict = web ? [NSURL URLWithString:text] : nil;
    NSUInteger credentials = strict.host.length ? NSNotFound : ShellCredentialsEnd(token);
    BOOL spaced = [text rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound;
    if (credentials != NSNotFound && spaced) {
        NSRange firstSpace = [token rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSRange firstColon = [token rangeOfString:@":"];
        if (scheme || firstSpace.location > NSMaxRange(firstColon)) return ShellInputEmpty;
    }
    if (credentials != NSNotFound && !spaced) {
        NSString *user = [[token substringToIndex:[token rangeOfString:@":"].location] lowercaseString];
        if (scheme ? !([scheme isEqual:@"http"] || [scheme isEqual:@"https"]) : ([user isEqual:@"http"] || [user isEqual:@"https"]))
            return ShellInputEmpty;  // "ftp://u:p@host", "http:u:p@host"
        return ShellCredentialAddress(scheme, token, credentials, url);
    }
    // An explicit scheme keeps spaces in its path, so it may still carry a
    // password: such text loads or does nothing.
    BOOL password = strict.user != nil || strict.password != nil ||
        (scheme && (credentials != NSNotFound || [token containsString:@"@"]));

    // An explicit http(s) scheme is kept as typed, spaces in the path included.
    NSRange colon = [text rangeOfString:@":"];
    if (colon.location != NSNotFound && colon.location > 0 && ![text hasPrefix:@"["]) {
        NSString *scheme = [lower substringToIndex:colon.location];
        NSString *rest = [text substringFromIndex:colon.location + 1];
        NSRange end = [rest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]];
        NSString *port = end.location == NSNotFound ? rest : [rest substringToIndex:end.location];
        BOOL hostPort = ShellAllDigits(port);  // "localhost:8000", not a scheme.
        if ([scheme isEqual:@"http"] || [scheme isEqual:@"https"]) {
            if (![rest hasPrefix:@"//"]) return password ? ShellInputEmpty : ShellSearchKind(text, url);
            NSURL *parsed = ShellParseURL(text);
            NSString *host = parsed.host;
            if (!parsed || !host.length || [host rangeOfString:@" "].location != NSNotFound ||
                (!ShellValidHostName(host) && ![host containsString:@":"] &&
                 inet_pton(AF_INET, host.UTF8String ?: "", &(struct in_addr){0}) != 1))
                return password ? ShellInputEmpty : ShellSearchKind(text, url);
            if (url) *url = parsed;
            return ShellInputURL;
        }
        if (!hostPort) return ShellSearchKind(text, url);  // Unknown schemes and "note:remember".
    }
    // Without a scheme, whitespace means a search (AutocompleteInput::Parse
    // returns QUERY for an invalid host).
    if ([text rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound)
        return ShellSearchKind(text, url);

    NSRange split = [text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]];
    NSString *authority = split.location == NSNotFound ? text : [text substringToIndex:split.location];
    NSString *tail = split.location == NSNotFound ? @"" : [text substringFromIndex:split.location];
    // "user@host" is UNKNOWN in Chrome and searches by default.
    if (!authority.length || [authority containsString:@"@"]) return ShellSearchKind(text, url);

    NSString *host = authority, *port = nil;
    BOOL ipv6 = NO, hasPort = NO;
    if ([authority hasPrefix:@"["]) {
        NSRange close = [authority rangeOfString:@"]"];
        if (close.location == NSNotFound) return ShellSearchKind(text, url);
        host = [authority substringToIndex:close.location + 1];
        NSString *after = [authority substringFromIndex:close.location + 1];
        if (after.length) {
            if (![after hasPrefix:@":"]) return ShellSearchKind(text, url);
            port = [after substringFromIndex:1];
        }
        NSString *inner = [host substringWithRange:NSMakeRange(1, host.length - 2)];
        if (inet_pton(AF_INET6, inner.UTF8String ?: "", &(struct in6_addr){0}) != 1) return ShellSearchKind(text, url);
        ipv6 = YES;
    } else {
        NSRange last = [authority rangeOfString:@":" options:NSBackwardsSearch];
        if (last.location != NSNotFound) {
            host = [authority substringToIndex:last.location];
            port = [authority substringFromIndex:last.location + 1];
        }
    }
    if (port) {
        // url_fixer.cc HasPort: digits only, at most 65535.
        if (!ShellAllDigits(port) || port.length > 5 || port.intValue < 1 || port.intValue > 65535) return ShellSearchKind(text, url);
        hasPort = YES;  // "intranet:80" is a URL even though the port is dropped.
        if (port.intValue == 80) port = nil;  // The default port is dropped by canonicalization.
    }
    while ([host hasSuffix:@"."] && host.length > 1) host = [host substringToIndex:host.length - 1];
    host = host.lowercaseString;

    BOOL ipv4 = NO, isURL = NO, upgrade = NO;
    if (ipv6) {
        isURL = YES;  // host_info.family == IPV6 → URL
    } else {
        if (!ShellValidHostName(host)) return ShellSearchKind(text, url);
        NSArray<NSString *> *labels = [host componentsSeparatedByString:@"."];
        BOOL numeric = YES;
        for (NSString *label in labels) numeric = numeric && ShellAllDigits(label);
        // A path ending in "/" or "\\" ("intranet/", "3.14/") → URL. Parse
        // checks the last character of the path, not the first.
        NSRange queryStart = [tail rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#"]];
        NSString *pathPart = queryStart.location == NSNotFound ? tail : [tail substringToIndex:queryStart.location];
        BOOL slash = [pathPart hasSuffix:@"/"] || [pathPart hasSuffix:@"\\"];
        if (numeric && labels.count == 4) {
            for (NSString *label in labels) if (label.length > 3 || label.intValue > 255) return ShellSearchKind(text, url);
            ipv4 = isURL = YES;  // num_ipv4_components == 4 → URL
        } else if (slash) {
            isURL = YES;
        } else if (numeric) {
            return ShellSearchKind(text, url);  // "3.14", "42": num_ipv4_components > 1 → QUERY
        } else {
            BOOL known = labels.count > 1 && ShellKnownTLD(labels.lastObject);
            BOOL localhost = [host isEqual:@"localhost"] || [host hasSuffix:@".localhost"];
            // has_known_tld || DomainIs("localhost") || has_port() → URL
            isURL = known || localhost || hasPort;
        }
        // ShouldUpgradeToHttps: never IP addresses, non-unique hostnames or
        // non-default ports. A host without a known TLD is non-unique.
        upgrade = isURL && !ipv4 && !port && labels.count > 1 && ShellKnownTLD(labels.lastObject) &&
            ![host hasSuffix:@".localhost"];
    }
    if (!isURL) return ShellSearchKind(text, url);

    NSString *hostPort = port ? [NSString stringWithFormat:@"%@:%@", host, port] : host;
    NSString *path = tail.length ? tail : @"/";
    if (![path hasPrefix:@"/"]) path = [@"/" stringByAppendingString:path];
    NSURL *http = ShellParseURL([NSString stringWithFormat:@"http://%@%@", hostPort, path]);
    if (!http.host.length) return ShellSearchKind(text, url);
    if (ipv4 && ShellTypedInputHTTPSPortForTesting && [host isEqual:@"127.0.0.1"] && port) {
        // Testing hook: exercise the upgrade and fallback against loopback.
        NSURL *https = ShellParseURL([NSString stringWithFormat:@"https://127.0.0.1:%u%@",
                                      (unsigned)ShellTypedInputHTTPSPortForTesting, path]);
        if (url) *url = https;
        if (fallback) *fallback = http;
        return ShellInputURL;
    }
    // A path, query or fragment can contain private tokens. Keep it on
    // HTTPS even on an intranet or alternate port unless HTTP was explicit.
    BOOL sensitive = tail.length && ![tail isEqual:@"/"];
    if (upgrade || (sensitive && !ShellLoopbackHost(host))) {
        NSURLComponents *parts = [NSURLComponents componentsWithURL:http resolvingAgainstBaseURL:NO];
        parts.scheme = @"https";
        if (url) *url = parts.URL;
        if (fallback && !sensitive) *fallback = http;
        return ShellInputURL;
    }
    if (url) *url = http;
    return ShellInputURL;
}

// A generic TLS failure (-1200) that still shows a certificate was
// evaluated: a peer trust is attached or the SSL error is a certificate one
// (errSSLXCertChainInvalid -9807, errSSLBadCert -9808, errSSLUnknownRootCert
// -9812, errSSLNoRootCert -9813, errSSLCertExpired -9814,
// errSSLCertNotYetValid -9815, errSSLPeerBadCert … errSSLPeerCertUnknown
// -9825 … -9829, errSSLHostNameMismatch -9843). Such a failure counts as a
// certificate error: when unsure, never fall back.
__attribute__((unused)) static BOOL ShellDirectCertificateEvidence(NSError *error) {
    if (error.userInfo[NSURLErrorFailingURLPeerTrustErrorKey] || error.userInfo[@"NSErrorPeerCertificateChainKey"]) return YES;
    NSInteger ssl = [error.userInfo[@"_kCFStreamErrorCodeKey"] integerValue];
    return (ssl <= -9807 && ssl >= -9815 && ssl != -9809 && ssl != -9810 && ssl != -9811) ||
        (ssl <= -9825 && ssl >= -9829) || ssl == -9843;
}

// CFNetwork may wrap a trust failure inside a generic transport failure.
// Bound recursion and veto an ambiguous chain rather than downgrade.
static BOOL ShellCertificateChain(NSError *error, unsigned depth) {
    if (!depth || ShellDirectCertificateEvidence(error)) return YES;
    if (([error.domain isEqual:NSURLErrorDomain] || [error.domain isEqual:@"kCFErrorDomainCFNetwork"]) &&
        error.code <= NSURLErrorServerCertificateHasBadDate &&
        error.code >= NSURLErrorClientCertificateRequired) return YES;
    id underlying = error.userInfo[NSUnderlyingErrorKey];
    if (underlying && (![underlying isKindOfClass:NSError.class] ||
                       ShellCertificateChain(underlying, depth - 1))) return YES;
    id causes = error.userInfo[NSMultipleUnderlyingErrorsKey];
    if (causes && ![causes isKindOfClass:NSArray.class]) return YES;
    for (id nested in causes)
        if (![nested isKindOfClass:NSError.class] || ShellCertificateChain(nested, depth - 1)) return YES;
    return NO;
}

// Certificate failures (WebKit reports an untrusted issuer, a bad date and a
// hostname mismatch all as -1202): Chrome's "Your connection is not private"
// page and red "Not secure" chip (security_state.cc HasMajorCertificateError
// → DANGEROUS). A typed upgrade never falls back to http after one.
__attribute__((unused)) static BOOL ShellCertificateError(NSError *error) {
    if (![error.domain isEqual:NSURLErrorDomain]) return NO;
    switch (error.code) {
        case NSURLErrorServerCertificateHasBadDate:      // -1201
        case NSURLErrorServerCertificateUntrusted:       // -1202
        case NSURLErrorServerCertificateHasUnknownRoot:  // -1203
        case NSURLErrorServerCertificateNotYetValid:     // -1204
            return YES;
        case NSURLErrorSecureConnectionFailed:           // -1200, see above
            return ShellCertificateChain(error, 8);
        default:
            return NO;
    }
}

// Errors after which an upgraded https load falls back to http, mirroring
// HttpsUpgradesInterceptor::MaybeCreateLoaderForResponse: connection and TLS
// handshake failures fall back. Certificate errors, client certificate
// requests, HTTP responses of any status, name resolution and offline errors
// never do. Every other code does not fall back either.
__attribute__((unused)) static BOOL ShellHTTPSFallbackError(NSError *error) {
    if (![error.domain isEqual:NSURLErrorDomain] || ShellCertificateChain(error, 8)) return NO;
    switch (error.code) {
        case NSURLErrorCannotConnectToHost:    // -1004 refused
        case NSURLErrorNetworkConnectionLost:  // -1005 reset
        case NSURLErrorTimedOut:               // -1001
            return YES;
        case NSURLErrorSecureConnectionFailed:  // -1200 handshake failure, unless a certificate was involved
            return YES;
        default:
            return NO;
    }
}
