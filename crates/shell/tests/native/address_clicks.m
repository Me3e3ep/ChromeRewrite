// cargo test -p shell --test native native_address_clicks
// Synthetic mouse events into the address field. A press on the unfocused
// field is dispatched as the run loop does: dequeued, so it is
// NSApp.currentEvent, and sent through NSApp, so NSWindow focuses the field
// before -mouseDown:. A press on the focused field goes straight to the field
// editor, as in the other fixtures, because the editor's press recognizers
// hold synthetic presses that arrive through the window. Tracking loops take
// the queued drag and release events, so the real mouse-up path runs without
// moving the pointer. Events left in the queue are sent afterwards. Mouse
// coalescing is off, so queued drag events arrive one by one as they would
// from a moving pointer.
// Synthetic URLs only. No web engine, files or user profile are opened.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
#include <stdio.h>
#include <unistd.h>

static NSString *const kURL=@"https://example.org/alpha/beta/gamma";
static NSString *const kNext=@"https://example.net/next/page";
// How an unfocused field shows them.
static NSString *const kShortURL=@"example.org/alpha/beta/gamma";
static NSString *const kShortNext=@"example.net/next/page";
static NSWindow *window;
static ShellView *shell;
static NSUInteger menus;

static NSString *hex(NSString *s) {
    NSMutableString *r=[NSMutableString string];
    NSData *d=[s dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *b=d.bytes;
    for (NSUInteger i=0;i<d.length;i++) [r appendFormat:@"%02x",b[i]];
    return r;
}
static void show(NSString *title,NSString *url) {
    [shell apply:@[@"S",@"1",@"1",[NSString stringWithFormat:@"1|%@|%@||",hex(title),hex(url)]]];
    [shell layoutSubtreeIfNeeded];
}
// Tab 1 at kURL and tab 2 at kNext, with `selected` chosen.
static void showTwo(NSString *selected) {
    [shell apply:@[@"S",@"1",selected,[NSString stringWithFormat:@"1|%@|%@||",hex(@"Alpha"),hex(kURL)],
                   [NSString stringWithFormat:@"2|%@|%@||",hex(@"Next"),hex(kNext)]]];
    [shell layoutSubtreeIfNeeded];
}
static void drain(void) {
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:0.05];
    while ([until timeIntervalSinceNow]>0) CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.01,true);
}
static NSText *editor(void) { return shell.address.currentEditor; }
static NSRange selection(void) { return editor() ? editor().selectedRange : NSMakeRange(NSNotFound,0); }
static BOOL allSelected(void) {
    NSText *e=editor();
    return e && e.string.length && NSEqualRanges(e.selectedRange,NSMakeRange(0,e.string.length));
}
static void blur(void) {
    [window makeFirstResponder:shell];
    drain();
    assert(!editor());
}
// A point in the field's text, `x` points from its left edge.
static NSPoint at(CGFloat x) {
    NSRect f=shell.address.frame;
    return [shell convertPoint:NSMakePoint(NSMinX(f)+x,NSMidY(f)) toView:nil];
}
static void dispatch(NSEvent *down) {
    NSView *hit=[window.contentView hitTest:[window.contentView.superview convertPoint:down.locationInWindow fromView:nil]];
    assert(hit==shell.address || hit==(NSView *)editor());
    NSEvent *e;
    if (hit==shell.address) {
        [NSApp postEvent:down atStart:YES];
        e=[NSApp nextEventMatchingMask:NSEventMaskLeftMouseDown|NSEventMaskRightMouseDown untilDate:NSDate.distantPast inMode:NSDefaultRunLoopMode dequeue:YES];
        assert(e && e.type==down.type);
        [NSApp sendEvent:e];
    } else if (down.type==NSEventTypeRightMouseDown) [hit rightMouseDown:down];
    else [hit mouseDown:down];
    NSEventMask rest=NSEventMaskLeftMouseDragged|NSEventMaskLeftMouseUp|NSEventMaskRightMouseUp;
    while ((e=[NSApp nextEventMatchingMask:rest untilDate:NSDate.distantPast inMode:NSDefaultRunLoopMode dequeue:YES]))
        [NSApp sendEvent:e];
}
static NSEvent *mouse(NSEventType type,NSPoint p,NSInteger clicks,NSEventModifierFlags flags) {
    return [NSEvent mouseEventWithType:type location:p modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:clicks pressure:1];
}
// Press at `from`, drag to `to` if it differs, release there.
static void press(CGFloat from,CGFloat to,NSInteger clicks) {
    NSPoint a=at(from), b=at(to);
    if (from!=to) {
        for (int i=1;i<=4;i++)
            [NSApp postEvent:mouse(NSEventTypeLeftMouseDragged,NSMakePoint(a.x+(b.x-a.x)*i/4,a.y),clicks,0) atStart:NO];
    }
    [NSApp postEvent:mouse(NSEventTypeLeftMouseUp,b,clicks,0) atStart:NO];
    dispatch(mouse(NSEventTypeLeftMouseDown,a,clicks,0));
}
static void click(CGFloat x) { press(x,x,1); }
// Key events through NSApp, so the field editor and its delegate see typing.
static void type(NSString *text) {
    for (NSUInteger i=0;i<text.length;i++) {
        NSString *c=[text substringWithRange:NSMakeRange(i,1)];
        [NSApp sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
            windowNumber:window.windowNumber context:nil characters:c charactersIgnoringModifiers:c isARepeat:NO keyCode:0]];
    }
}
static void escape(void) {
    [shell control:shell.address textView:(NSTextView *)editor() doCommandBySelector:@selector(cancelOperation:)];
}

@interface MenuCloser : NSObject
@end
@implementation MenuCloser
-(void)began:(NSNotification *)n {
    menus++;
    NSMenu *menu=n.object;
    [menu performSelector:@selector(cancelTrackingWithoutAnimation) withObject:nil afterDelay:0
                  inModes:@[NSRunLoopCommonModes,NSEventTrackingRunLoopMode]];
}
@end

int main(void) {
 // A context menu or tracking loop left open fails the test instead of hanging.
 alarm(30);
 @autoreleasepool {
    [NSApplication sharedApplication];
    [NSEvent setMouseCoalescingEnabled:NO];
    window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,680) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    shell=[[ShellView alloc] initWithFrame:window.contentView.bounds]; window.contentView=shell;
    show(@"Alpha",kURL);
    [window makeKeyAndOrderFront:nil];
    blur();
    assert([shell.address isKindOfClass:AddressField.class]);
    assert([shell.address.stringValue isEqual:kShortURL]);

    // 1. The first click selects everything, and the selection survives mouse-up
    // and the run loop afterwards.
    click(40);
    assert(allSelected());
    drain();
    assert(allSelected());
    puts("first click selects all");

    // 2. A click in the focused field places the caret where it lands.
    click(40);
    NSRange caret=selection();
    assert(caret.length==0 && caret.location>0 && caret.location<kURL.length);
    puts("second click places the caret");

    // Double-click selects a word and triple-click selects everything.
    click(110); press(110,110,2);
    NSRange word=selection();
    assert(word.length>0 && word.length<kURL.length);
    press(110,110,3);
    assert(allSelected());
    puts("double and triple clicks select a word and everything");

    // 3. Dragging on the first click selects the dragged range, not everything.
    blur();
    press(40,150,1);
    NSRange dragged=selection();
    assert(dragged.length>0 && dragged.length<kURL.length);
    drain();
    assert(NSEqualRanges(selection(),dragged));
    // It holds the characters that were under the pointer in the short form.
    NSString *picked=[kURL substringWithRange:dragged];
    assert([kShortURL containsString:picked] && dragged.location>=8+3 && [[@"example.org/alpha" substringFromIndex:3] containsString:[picked substringToIndex:3]]);
    // From the very start of a host it takes the hidden scheme too.
    blur();
    press(1,150,1);
    assert(selection().location==0 && selection().length>8+11);
    // A double-click from unfocused selects the word first pointed at.
    blur();
    click(40); press(40,40,2);
    assert([[kURL substringWithRange:selection()] hasPrefix:@"example"]);
    // Dragging away and releasing exactly at the press point is still a drag:
    // it leaves a caret, not everything selected.
    blur();
    NSPoint a=at(60);
    for (CGFloat x=70;x<=160;x+=10) [NSApp postEvent:mouse(NSEventTypeLeftMouseDragged,at(x),1,0) atStart:NO];
    for (CGFloat x=150;x>=60;x-=10) [NSApp postEvent:mouse(NSEventTypeLeftMouseDragged,at(x),1,0) atStart:NO];
    [NSApp postEvent:mouse(NSEventTypeLeftMouseUp,a,1,0) atStart:NO];
    dispatch(mouse(NSEventTypeLeftMouseDown,a,1,0));
    assert(editor() && selection().length==0);
    // Movement within the 8-point threshold is still a click.
    blur();
    press(60,66,1);
    assert(allSelected());
    puts("a drag on the first click selects the dragged range");

    // 4. ⌘L and Tab-style focus select everything.
    blur();
    NSEvent *cmdL=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:window.windowNumber context:nil characters:@"l" charactersIgnoringModifiers:@"l" isARepeat:NO keyCode:37];
    assert([shell key:cmdL]);
    assert(allSelected());
    blur();
    [window makeFirstResponder:shell.address];
    assert(allSelected());
    // Keyboard focus brings back an unsubmitted edit, all selected, though
    // the unfocused field showed the committed address.
    [editor() setSelectedRange:NSMakeRange(kURL.length,0)];
    type(@" notes");
    blur();
    assert([shell.address.stringValue isEqual:kShortURL]);
    [window makeFirstResponder:shell.address];
    assert([editor().string isEqual:[kURL stringByAppendingString:@" notes"]] && allSelected());
    type(@"newer unsent text");
    assert([shell key:cmdL]);
    assert([editor().string isEqual:@"newer unsent text"] && allSelected());
    escape();
    assert([editor().string isEqual:kURL]);
    puts("⌘L and keyboard focus select all");

    // 5. A navigation while unfocused re-arms select-all on the next click.
    blur();
    show(@"Next",kNext);
    assert([shell.address.stringValue isEqual:kShortNext]);
    click(40);
    assert(allSelected() && [editor().string isEqual:kNext]);
    puts("a URL update while unfocused re-arms select-all");

    // While focused and untouched, a new URL replaces the text, all selected.
    show(@"Alpha",kURL);
    assert(allSelected() && [editor().string isEqual:kURL]);
    // Typed text and its caret survive title and URL updates.
    type(@"study notes");
    [editor() setSelectedRange:NSMakeRange(5,0)];
    show(@"Alpha renamed",kURL);
    show(@"Next",kNext);
    assert([editor().string isEqual:@"study notes"]);
    assert(NSEqualRanges(selection(),NSMakeRange(5,0)));
    // Editing back to exactly the current address is still input.
    [editor() setSelectedRange:NSMakeRange(0,editor().string.length)];
    type(kNext);
    show(@"Alpha",kURL);
    assert([editor().string isEqual:kNext]);
    puts("updates while editing keep typed text and the caret");

    // Submitted text is no longer in progress. With no page to take focus,
    // the field keeps it, and the resulting URL replaces it.
    [editor() setSelectedRange:NSMakeRange(0,editor().string.length)];
    type(@"example.org");
    [shell navigate:nil];
    assert(editor() && [editor().string isEqual:@"example.org"]);
    show(@"Example",@"https://example.org/");
    assert(allSelected() && [editor().string isEqual:@"https://example.org/"]);
    puts("a submitted address gives way to the resulting URL");

    // 6. A right-click or Control-click into an unfocused field focuses it,
    // selects everything and then shows the menu.
    MenuCloser *closer=[MenuCloser new];
    [NSNotificationCenter.defaultCenter addObserver:closer selector:@selector(began:) name:NSMenuDidBeginTrackingNotification object:nil];
    blur();
    escape(); // nothing focused: no effect
    show(@"Alpha",kURL);
    [shell.addressDrafts removeAllObjects];
    blur();
    dispatch(mouse(NSEventTypeRightMouseDown,at(40),1,0));
    drain();
    assert(allSelected() && [editor().string isEqual:kURL]);
    assert(menus==1);
    blur();
    dispatch(mouse(NSEventTypeLeftMouseDown,at(40),1,NSEventModifierFlagControl));
    drain();
    assert(allSelected() && menus==2);
    puts("right-click and Control-click select all, then show the menu");

    // 7. Typing replaces the selection, suggestions appear, and Esc restores.
    blur();
    shell.recentPages=@[@{@"url":@"https://example.com/reading",@"title":@"Reading list"}];
    click(40);
    assert(allSelected());
    type(@"exam");
    // The rest of a known host is selected after the typed text.
    assert([editor().string isEqual:@"example.com"] && NSEqualRanges(selection(),NSMakeRange(4,7)));
    assert(shell.suggestions.count);
    escape();
    assert(!shell.suggestions.count && [editor().string isEqual:@"exam"]);
    escape();
    assert([editor().string isEqual:kURL]);
    puts("typing replaces the selection and Esc restores the address");

    // An unsubmitted edit returns on the next click, selected, and typing
    // replaces it.
    type(@" draft");
    NSString *draft=editor().string;
    blur();
    assert([shell.address.stringValue isEqual:kShortURL]);
    click(40);
    assert([editor().string isEqual:draft] && allSelected());
    type(@"x");
    assert([editor().string isEqual:@"x"]);
    puts("an unsubmitted edit returns selected on the next click");

    // A submitted address saves no draft on leaving the field. When the URL
    // stays the same (a reload or a download), the next focus shows the URL.
    show(@"Alpha",kURL);
    blur();
    click(40);
    type(@"example.org/file.zip");
    [shell navigate:nil];
    blur();
    assert(!shell.addressDrafts[@"1"] && [shell.address.stringValue isEqual:kShortURL]);
    click(40);
    assert([editor().string isEqual:kURL] && allSelected());
    puts("a submitted address does not return as a draft");

    // Returning to a tab left while its address was edited restores the
    // draft, all selected. A tab switch while the field keeps focus is not a
    // new focus: the caret goes to the end.
    blur();
    showTwo(@"1");
    click(40);
    type(@"tab one draft");
    showTwo(@"2");
    assert([editor().string isEqual:kNext] && NSEqualRanges(selection(),NSMakeRange(kNext.length,0)));
    blur();
    showTwo(@"1");
    [shell restoreFocusForSelectedTab];
    assert([editor().string isEqual:@"tab one draft"] && allSelected());
    puts("returning to an edited tab restores its draft, all selected");
 }
 return 0;
}
