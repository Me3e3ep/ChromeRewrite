#import <Foundation/Foundation.h>

// -[NSString UTF8String] returns NULL, and -dataUsingEncoding: returns nil or
// empty data even when lossy, if a string holds an unpaired UTF-16 surrogate.
// Any web page can produce one (document.title, editor text). These helpers
// replace each unpaired surrogate with U+FFFD instead.
static inline BOOL LossyHasSurrogate(NSString *s) {
    CFStringRef cf = (__bridge CFStringRef)s;
    CFIndex n = CFStringGetLength(cf);
    CFStringInlineBuffer buffer;
    CFStringInitInlineBuffer(cf, &buffer, CFRangeMake(0, n));
    for (CFIndex i = 0; i < n; i++) {
        UniChar c = CFStringGetCharacterFromInlineBuffer(&buffer, i);
        if (c >= 0xD800 && c <= 0xDFFF) return YES;
    }
    return NO;
}

static inline NSString *LossyUnicode(NSString *s) {
    if (!s) return @"";
    // One scan without allocating; only strings with surrogates are rebuilt.
    if (!LossyHasSurrogate(s)) return s;
    NSUInteger n = s.length;
    NSMutableData *buffer = [NSMutableData dataWithLength:n * sizeof(unichar)];
    unichar *u = buffer.mutableBytes;
    [s getCharacters:u range:NSMakeRange(0, n)];
    for (NSUInteger i = 0; i < n; i++) {
        if (CFStringIsSurrogateHighCharacter(u[i]) && i + 1 < n && CFStringIsSurrogateLowCharacter(u[i + 1])) i++;
        else if (CFStringIsSurrogateHighCharacter(u[i]) || CFStringIsSurrogateLowCharacter(u[i])) u[i] = 0xFFFD;
    }
    return [[NSString alloc] initWithCharacters:u length:n];
}

// Never NULL. Like UTF8String, the bytes live until the autorelease pool drains.
static inline const char *LossyUTF8(NSString *s) {
    __autoreleasing NSString *safe = LossyUnicode(s);
    return safe.UTF8String ?: "";
}

static inline NSData *LossyUTF8Data(NSString *s) {
    return [LossyUnicode(s) dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
}
