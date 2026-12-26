// Names shown for pages that give no title of their own.
//
// A web PDF without a document title is named after its file, as Chrome does
// (checked 2026-12-23: pdf/pdf_view_web_plugin.cc uses the metadata title, then
// the Content-Disposition name; chrome/browser/resources/pdf/pdf_viewer.ts
// falls back to the last path component, percent-decoded when it decodes).
// Chrome shows that name as it is. Here characters that can hide or reorder
// the rest of the name are removed first, and long names are shortened.
#import <Foundation/Foundation.h>

// UTF-16 units kept in a tab title made from a file name or an address.
static const NSUInteger PageTitleMaxLength = 200;

// Control characters and line breaks become spaces. With `invisible`, format
// characters are removed too: bidirectional overrides (which can make
// "exe.pdf" read as "fdp.exe"), zero-width spaces, byte order marks and tags.
// The two joiners stay, because Persian, Indic scripts and emoji need them.
static NSString *PageTitleClean(NSString *text, BOOL invisible) {
    if (!text.length) return @"";
    NSMutableString *out = [NSMutableString stringWithCapacity:MIN(text.length, PageTitleMaxLength * 2)];
    NSCharacterSet *control = NSCharacterSet.controlCharacterSet;  // Categories Cc and Cf.
    NSCharacterSet *breaks = NSCharacterSet.newlineCharacterSet, *space = NSCharacterSet.whitespaceCharacterSet;
    BOOL gap = NO;
    for (NSUInteger i = 0; i < text.length && out.length <= PageTitleMaxLength * 4; i++) {
        unichar u = [text characterAtIndex:i];
        UTF32Char c = u;
        if (CFStringIsSurrogateHighCharacter(u) && i + 1 < text.length &&
            CFStringIsSurrogateLowCharacter([text characterAtIndex:i + 1])) {
            c = CFStringGetLongCharacterForSurrogatePair(u, [text characterAtIndex:++i]);
        } else if (CFStringIsSurrogateHighCharacter(u) || CFStringIsSurrogateLowCharacter(u)) c = 0xFFFD;
        BOOL plain = c < 0x20 || (c >= 0x7F && c < 0xA0);
        // Foundation counts the zero-width space as white space.
        if (invisible && !plain && c != 0x200C && c != 0x200D && (c == 0x200B || [control longCharacterIsMember:c])) continue;
        if (plain || [breaks longCharacterIsMember:c] || [space longCharacterIsMember:c]) {
            gap = YES;
            continue;
        }
        if (gap && out.length) [out appendString:@" "];
        gap = NO;
        if (c > 0xFFFF) {
            unichar pair[2];
            CFStringGetSurrogatePairForLongCharacter(c, pair);
            [out appendString:[NSString stringWithCharacters:pair length:2]];
        } else {
            unichar one = (unichar)c;
            [out appendString:[NSString stringWithCharacters:&one length:1]];
        }
    }
    return out;
}

// Keeps the end, so a long file name still shows its extension. Never splits
// a composed character.
static NSString *PageTitleShorten(NSString *text, NSUInteger limit) {
    if (text.length <= limit) return text;
    NSUInteger tail = MIN((NSUInteger)16, limit / 4), head = limit - tail - 1;
    NSRange first = [text rangeOfComposedCharacterSequenceAtIndex:head];
    NSRange last = [text rangeOfComposedCharacterSequenceAtIndex:text.length - tail];
    NSUInteger from = last.location < text.length - tail ? NSMaxRange(last) : last.location;
    return [NSString stringWithFormat:@"%@…%@", [text substringToIndex:first.location], [text substringFromIndex:from]];
}

// The tab title for a PDF with no title. `disposition` is the file name the
// server suggested, or nil. Returns nil if no usable name is left; the caller
// then shows the host, as for any untitled page.
static NSString *PageTitleForPDF(NSURL *url, NSString *disposition) {
    NSString *name = PageTitleClean(disposition, YES);
    if (!name.length) {
        // Split before decoding, so an encoded slash stays part of the name.
        NSString *path = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES].percentEncodedPath;
        NSString *raw = [path componentsSeparatedByString:@"/"].lastObject;
        name = PageTitleClean(raw.stringByRemovingPercentEncoding ?: raw, YES);
    }
    return name.length ? PageTitleShorten(name, PageTitleMaxLength) : nil;
}

// The same for a main-frame response; nil if it is not a PDF. suggestedFilename
// is never empty, so it counts only when the server sent a name.
static NSString *PageTitleForResponse(NSURLResponse *response) {
    if (![response.MIMEType.lowercaseString isEqual:@"application/pdf"]) return nil;
    NSString *header = [response isKindOfClass:NSHTTPURLResponse.class] ?
        [(NSHTTPURLResponse *)response valueForHTTPHeaderField:@"Content-Disposition"] : nil;
    BOOL named = [header rangeOfString:@"filename" options:NSCaseInsensitiveSearch].location != NSNotFound && header;
    return PageTitleForPDF(response.URL, named ? response.suggestedFilename : nil);
}

// An address as a title, as Chrome's NavigationEntry::GetTitleForDisplay
// formats it: no user name or password, no "http://" and no bare trailing slash.
static NSString *PageTitleForAddress(NSURL *url) {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
    if (!parts) return @"";
    parts.user = parts.password = nil;
    NSString *text = parts.string ?: @"";
    if ([parts.path isEqual:@"/"] && !parts.query && !parts.fragment) text = [text substringToIndex:text.length - 1];
    if ([text.lowercaseString hasPrefix:@"http://"]) text = [text substringFromIndex:7];
    return PageTitleShorten(PageTitleClean(text, YES), PageTitleMaxLength);
}
