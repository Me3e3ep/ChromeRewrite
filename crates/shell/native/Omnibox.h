// How addresses are shortened for display and completed while typing.
// Foundation only: no views, no state and no I/O.
//
// Follows Chromium main adc13e7 (checked 2026-12-23), written from its
// behaviour rather than copied:
//   components/omnibox/browser/location_bar_model_impl.cc GetURLForDisplay
//     drops "https://", a trivial "www." and a bare host's trailing slash.
//   components/url_formatter/url_formatter.cc StripWWW keeps "www." when it is
//     part of the registrable domain (www.co.uk) or the host has none.
//   components/omnibox/browser/history_url_provider.cc completes a typed
//     prefix of a known URL, and offers its host before the longer URL.
//   chrome/browser/ui/omnibox/omnibox_edit_model.cc StartAutocomplete and
//     omnibox_view.cc GetStateChanges: no completion after deleting or pasting.
//
// Stricter than Chrome on purpose. Chrome also hides "http://" and a user name
// or password. Here an address is shortened only when it is https on the
// default port with a plain ASCII host. Credentials, a port, http, a punycode
// or non-ASCII host and any unexpected character leave it whole.
#pragma once
#import <Foundation/Foundation.h>
#import "TypedInput.h"

// The host of an http(s) address that hides nothing, or {NSNotFound, 0}.
static NSRange ShellPlainHostRange(NSString *url, BOOL allowHTTP) {
    const NSRange none = NSMakeRange(NSNotFound, 0);
    const NSStringCompareOptions prefix = NSAnchoredSearch | NSCaseInsensitiveSearch | NSLiteralSearch;
    NSUInteger start = [url rangeOfString:@"https://" options:prefix].length;
    if (!start && allowHTTP) start = [url rangeOfString:@"http://" options:prefix].length;
    if (!start) return none;
    NSUInteger end = start, length = url.length, label = start;
    BOOL dotted = NO;
    for (; end < length; end++) {
        unichar c = [url characterAtIndex:end];
        if (c == '/' || c == '?' || c == '#') break;
        if (c == '.') {
            if (end == label) return none;
            label = end + 1;
            dotted = YES;
        } else if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-')) return none;
        // A punycode label can hide a look-alike host, so nothing is trimmed around it.
        else if (end == label && length - end >= 4 &&
                 [url rangeOfString:@"xn--" options:prefix range:NSMakeRange(end, 4)].length) return none;
    }
    if (!dotted || end == label) return none;
    return NSMakeRange(start, end - start);
}

static BOOL ShellIPv4Host(NSString *host) {
    struct in_addr v4;
    return inet_pton(AF_INET, host.UTF8String ?: "", &v4) == 1;
}

// YES when "www." in front of this host is trivial. The bundled suffix list
// holds only top-level labels, so second-level registries and shared hosting
// domains, where "www" could be somebody's own site, are listed here. An
// unlisted one is a gap from Chrome, which has the full Public Suffix List.
static BOOL ShellTrivialWWW(NSString *rest) {
    static NSSet<NSString *> *registries, *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        registries = [NSSet setWithArray:@[@"ac", @"co", @"com", @"edu", @"go", @"gob", @"gouv", @"gov", @"govt", @"gv",
            @"id", @"ltd", @"me", @"mil", @"ne", @"net", @"nhs", @"nic", @"nom", @"or", @"org", @"plc", @"police", @"sch"]];
        shared = [NSSet setWithArray:@[@"appspot.com", @"azurewebsites.net", @"blogspot.com", @"cloudfront.net",
            @"firebaseapp.com", @"fly.dev", @"github.io", @"gitlab.io", @"glitch.me", @"herokuapp.com", @"netlify.app",
            @"onrender.com", @"pages.dev", @"surge.sh", @"vercel.app", @"web.app", @"workers.dev"]];
    });
    rest = rest.lowercaseString;
    NSArray<NSString *> *labels = [rest componentsSeparatedByString:@"."];
    if (labels.count < 2 || !ShellKnownTLD(labels.lastObject) || [shared containsObject:rest]) return NO;
    return !(labels.count == 2 && labels[1].length == 2 && [registries containsObject:labels[0]]);
}

// The unfocused form of a committed address: "https://www.github.com/" shows
// "github.com". Always a contiguous part of the address.
static NSString *ShellDisplayURL(NSString *url) {
    NSRange host = ShellPlainHostRange(url, NO);
    if (host.location == NSNotFound) return url ?: @"";
    NSString *name = [url substringWithRange:host];
    NSString *tld = [name substringFromIndex:NSMaxRange([name rangeOfString:@"." options:NSBackwardsSearch])];
    BOOL known = ShellKnownTLD(tld) || ShellIPv4Host(name);
    NSUInteger start = host.location, end = url.length;
    if ([name.lowercaseString hasPrefix:@"www."] && ShellTrivialWWW([name substringFromIndex:4])) start += 4;
    // Without its slash a host outside the known suffixes would read as a
    // search, so it stays (AutocompleteInput::FormattedStringWithEquivalentMeaning).
    if (known && end == NSMaxRange(host) + 1 && [url characterAtIndex:end - 1] == '/') end--;
    return [url substringWithRange:NSMakeRange(start, end - start)];
}

// An http(s) address without its scheme or a bare host's slash, "www." kept.
static NSString *ShellURLWithoutScheme(NSString *url) {
    NSRange scheme = [url rangeOfString:@"://"];
    NSString *rest = scheme.location == NSNotFound ? url : [url substringFromIndex:NSMaxRange(scheme)];
    return [rest rangeOfString:@"/"].location == rest.length - 1 ? [rest substringToIndex:rest.length - 1] : rest;
}

// Addresses with the same key read the same in a list. A typed host counts as
// the https page it opens. Case matters in a path but not in a host.
static NSString *ShellAddressKey(NSString *text) {
    if (![text containsString:@"://"]) text = [@"https://" stringByAppendingString:text];
    NSRange host = ShellPlainHostRange(text, NO);
    if (host.location == NSNotFound) return text;
    NSUInteger end = NSMaxRange(host);
    text = [[text substringToIndex:end].lowercaseString stringByAppendingString:end == text.length ? @"/" : [text substringFromIndex:end]];
    return ShellDisplayURL(text);
}

// Where typed text may match inside a stored address. The scheme and "www."
// count only once the user types them, so "h" does not match every address.
typedef struct { BOOL scheme, www; } ShellTypedLead;
static ShellTypedLead ShellLead(NSString *typed) {
    return (ShellTypedLead){[typed containsString:@"://"],
        [typed rangeOfString:@"www." options:NSAnchoredSearch | NSCaseInsensitiveSearch].location != NSNotFound};
}
static NSUInteger ShellMatchStart(NSString *url, ShellTypedLead typed) {
    if (typed.scheme) return 0;
    NSUInteger start = [url hasPrefix:@"https://"] ? 8 : [url hasPrefix:@"http://"] ? 7 : 0;
    if (start && !typed.www && url.length >= start + 4 && [url characterAtIndex:start] == 'w' &&
        [url rangeOfString:@"www." options:NSAnchoredSearch | NSLiteralSearch range:NSMakeRange(start, 4)].length) start += 4;
    return start;
}

// The rest of a known host or address after `typed`, for selecting inline.
// nil: no match. Empty: `typed` already names it. `destination` is what Return
// opens. Until a "/" follows the host, only the host is completed.
static NSString *ShellInlineCompletion(NSString *typed, NSString *url, NSString **destination) {
    const NSStringCompareOptions prefix = NSAnchoredSearch | NSCaseInsensitiveSearch | NSLiteralSearch;
    NSUInteger start = ShellMatchStart(url, ShellLead(typed)), length = url.length;
    if (!typed.length || start >= length) return nil;
    if (![url rangeOfString:typed options:prefix range:NSMakeRange(start, length - start)].length) return nil;
    // Without a typed scheme Return tries https, so only https pages qualify.
    NSRange host = ShellPlainHostRange(url, [typed containsString:@"://"]);
    if (host.location == NSNotFound) return nil;
    NSUInteger reached = start + typed.length, end = NSMaxRange(host);
    if (reached <= host.location) return nil;
    NSString *target;
    if (reached <= end) {
        target = [[url substringToIndex:end] stringByAppendingString:@"/"];
    } else {
        // Paths are case-sensitive.
        NSString *path = [typed substringFromIndex:end - start];
        if (![[url substringWithRange:NSMakeRange(end, path.length)] isEqual:path]) return nil;
        end = length;
        target = url;
    }
    NSString *rest = [url substringWithRange:NSMakeRange(reached, end - reached)];
    if (ShellClassifyInput([typed stringByAppendingString:rest], NULL, NULL) != ShellInputURL) return nil;
    if (destination) *destination = target;
    return rest;
}

// The part of a suggestion's text that the user typed, or an empty range.
static NSRange ShellTypedRange(NSString *text, NSString *typed) {
    NSRange r = typed.length ? [text rangeOfString:typed options:NSCaseInsensitiveSearch] : NSMakeRange(0, 0);
    if (r.location != NSNotFound) return r;
    // A typed scheme or "www." may have been trimmed from the text.
    NSString *shorter = typed;
    for (NSString *lead in @[@"https://", @"www."])
        if ([shorter rangeOfString:lead options:NSAnchoredSearch | NSCaseInsensitiveSearch].length) shorter = [shorter substringFromIndex:lead.length];
    if (shorter.length && shorter.length < typed.length) r = [text rangeOfString:shorter options:NSCaseInsensitiveSearch];
    return r.location == NSNotFound ? NSMakeRange(0, 0) : r;
}
