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
    // A stored draft ends when its tab navigates. Text typed in the focused
    // field stays (address_clicks.m), so leave the field first.
    [w makeFirstResponder:s];
    [s apply:@[@"S",@"1",@"1",@"1|4e657720546162|68747470733a2f2f6578616d706c652e6f7267||"]];
    assert(![s.address.stringValue isEqual:@"draft"]);
    [w makeFirstResponder:s.address];
    s.address.stringValue=@"private draft";
    ((NSText *)s.address.currentEditor).string=@"private draft";
    [w makeFirstResponder:s];
    assert(!s.address.currentEditor);
    // Drain the main queue through the AppKit run loop. A missing blur
    // notification or deferred restoration must time out and fail.
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:2];
    while (![s.address.stringValue isEqual:@"https://example.org"] && [deadline timeIntervalSinceNow]>0) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.01,true);
    }
    assert([s.address.stringValue isEqual:@"https://example.org"]);
    NSEvent *cmdL=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:w.windowNumber context:nil characters:@"l" charactersIgnoringModifiers:@"l" isARepeat:NO keyCode:37];
    assert([s key:cmdL]);
    assert([s.address.stringValue isEqual:@"private draft"]);
    s.suggestions=@[@{@"url":@"https://example.org",@"label":@"Example"}];
    [s control:s.address textView:(NSTextView *)[NSTextView new] doCommandBySelector:@selector(cancelOperation:)];
    assert(!s.suggestions.count);
    [s control:s.address textView:(NSTextView *)[NSTextView new] doCommandBySelector:@selector(cancelOperation:)];
    assert([s.address.stringValue isEqual:@"https://example.org"]);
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
