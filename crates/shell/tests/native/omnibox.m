#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,680) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    ShellView *s=[[ShellView alloc] initWithFrame:w.contentView.bounds]; w.contentView=s;
    [s apply:@[@"S",@"1",@"1",@"1|4e657720546162|61626f75743a626c616e6b||",@"2|4578616d706c65|68747470733a2f2f6578616d706c652e6f7267||"]];
    assert(!s.address.stringValue.length);
    [w makeKeyAndOrderFront:nil];
    [w makeFirstResponder:s.address]; s.address.stringValue=@"draft";
    [s control:s.address textView:(NSTextView *)[NSTextView new] doCommandBySelector:@selector(cancelOperation:)];
    assert(!s.address.stringValue.length);
    s.address.stringValue=@"draft";
    [s apply:@[@"S",@"1",@"2",@"1|4e657720546162|61626f75743a626c616e6b||",@"2|4578616d706c65|68747470733a2f2f6578616d706c652e6f7267||"]];
    [s apply:@[@"S",@"1",@"1",@"1|4e657720546162|61626f75743a626c616e6b||",@"2|4578616d706c65|68747470733a2f2f6578616d706c652e6f7267||"]];
    assert([s.address.stringValue isEqual:@"draft"]);
    [s apply:@[@"S",@"1",@"1",@"1|4e657720546162|68747470733a2f2f6578616d706c652e6f7267||"]];
    assert(![s.address.stringValue isEqual:@"draft"]);
    if (getenv("SHELL_PREVIEW_DIR")) {
      [w makeFirstResponder:s.address]; [s layoutSubtreeIfNeeded];
      NSBitmapImageRep *b=[s bitmapImageRepForCachingDisplayInRect:s.bounds];
      [s cacheDisplayInRect:s.bounds toBitmapImageRep:b];
      [[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[@(getenv("SHELL_PREVIEW_DIR")) stringByAppendingPathComponent:@"omnibox-focused.png"] atomically:YES];
      [w makeFirstResponder:s]; [s styleAddress]; [s cacheDisplayInRect:s.bounds toBitmapImageRep:b];
      [[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[@(getenv("SHELL_PREVIEW_DIR")) stringByAppendingPathComponent:@"omnibox-unfocused.png"] atomically:YES];
    }
 }
 return 0;
}
