// Unpaired UTF-16 surrogates must cross the native boundary as U+FFFD.
#import "../../native/LossyUTF8.h"
#include <assert.h>
#include <string.h>

static NSString *units(const unichar *u, NSUInteger n) { return [NSString stringWithCharacters:u length:n]; }

int main(void) {
    @autoreleasepool {
        const unichar high[] = {0xD800, ' ', 'l', 'o', 'n', 'e'};
        NSString *title = units(high, 6);
        assert(title.UTF8String == NULL); // The primitive this header guards against.
        assert(!strcmp(LossyUTF8(title), "\xEF\xBF\xBD lone"));

        // Lone low, valid pair, trailing high.
        const unichar mixed[] = {'a', 0xDC00, 0xD83D, 0xDE00, 'b', 0xD83D};
        assert(!strcmp(LossyUTF8(units(mixed, 6)), "a\xEF\xBF\xBD\xF0\x9F\x98\x80" "b\xEF\xBF\xBD"));

        // A reversed pair is two unpaired surrogates.
        const unichar reversed[] = {0xDE00, 0xD83D};
        assert(!strcmp(LossyUTF8(units(reversed, 2)), "\xEF\xBF\xBD\xEF\xBF\xBD"));

        assert(!strcmp(LossyUTF8(nil), ""));
        assert(!strcmp(LossyUTF8(@"Offline test"), "Offline test"));
        assert([LossyUnicode(@"é") isEqual:@"é"]);

        NSData *data = LossyUTF8Data(title);
        assert(data.length == 8 && !memcmp(data.bytes, "\xEF\xBF\xBD lone", 8));
        assert(LossyUTF8Data(nil).length == 0);
    }
    @autoreleasepool {
        // The returned bytes outlive the temporary string until the pool drains.
        const unichar low[] = {'x', 0xDC00};
        const char *kept = LossyUTF8(units(low, 2));
        for (int i = 0; i < 1000; i++) (void)[NSString stringWithFormat:@"%d", i];
        assert(!strcmp(kept, "x\xEF\xBF\xBD"));
    }
    puts("lossy UTF-8 ok");
    return 0;
}
