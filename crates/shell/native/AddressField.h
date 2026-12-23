// The address field. A click into it selects the whole address, as in Chrome.
//
// Chromium's OmniboxViewViews (checked 2026-12-22) arms
// select_all_on_mouse_release_ when a left or right press lands in an unfocused
// omnibox. A drag that makes a selection or passes the drag threshold disarms
// it, and the release selects all. On macOS, views::PlatformStyle also sets
// kSelectAllOnRightClickWhenUnfocused, so a right-click into an unfocused field
// selects all before the context menu opens. Clicks in a focused field place
// the caret, and double and triple clicks select a word or everything, as the
// field editor already does.
//
// A left press focuses the field before it receives -mouseDown:. NSWindow
// makes the hit view first responder first, so the field records in
// -becomeFirstResponder whether the current event was a press inside it.
// -[NSTextField mouseDown:] then lets the field editor track the mouse until
// mouse-up and returns only after the release. The selection set afterwards
// is final, without timers. Once the field is focused, clicks hit the field
// editor directly and this class stays out of the way.
@class AddressField;
@protocol AddressFieldDelegate <NSTextFieldDelegate>
@optional
// After the field takes focus by any route: a click, ⌘L, Tab or a restored
// tab. The field editor exists and holds the field's text.
-(void)addressFieldDidFocus:(AddressField *)field;
@end

// Movement beyond this distance between press and release counts as a drag,
// even if it returns to the starting character.
static const CGFloat AddressFieldDragThreshold=4;

@interface AddressField : NSTextField
@end

@implementation AddressField {
    BOOL _focusedByPress;
}
-(BOOL)becomeFirstResponder {
    NSEvent *e=NSApp.currentEvent;
    BOOL press=(e.type==NSEventTypeLeftMouseDown || e.type==NSEventTypeRightMouseDown) && e.window==self.window &&
        NSPointInRect([self convertPoint:e.locationInWindow fromView:nil],self.bounds);
    if (![super becomeFirstResponder]) return NO;
    _focusedByPress=press;
    id delegate=self.delegate;
    if ([delegate respondsToSelector:@selector(addressFieldDidFocus:)])
        [(id<AddressFieldDelegate>)delegate addressFieldDidFocus:self];
    return YES;
}
-(void)selectWholeAddress {
    NSText *editor=self.currentEditor;
    [editor setSelectedRange:NSMakeRange(0,editor.string.length)];
}
// YES when this press found the field unfocused or just focused it.
-(BOOL)takeFocusingPress {
    BOOL focusing=!self.currentEditor || _focusedByPress;
    _focusedByPress=NO;
    return focusing;
}
-(void)mouseDown:(NSEvent *)event {
    // Control-click is a right-click on macOS.
    if (event.modifierFlags & NSEventModifierFlagControl) { [self rightMouseDown:event]; return; }
    BOOL focusing=[self takeFocusingPress];
    [super mouseDown:event];
    NSText *editor=self.currentEditor;
    if (!focusing || !editor || event.clickCount!=1 || editor.selectedRange.length) return;
    NSEvent *release=NSApp.currentEvent;
    if (release.type==NSEventTypeLeftMouseUp && release.window==event.window) {
        NSPoint a=event.locationInWindow, b=release.locationInWindow;
        if (hypot(b.x-a.x,b.y-a.y)>AddressFieldDragThreshold) return;
    }
    [self selectWholeAddress];
}
-(void)rightMouseDown:(NSEvent *)event {
    BOOL focusing=[self takeFocusingPress];
    if (focusing && !self.currentEditor) [self.window makeFirstResponder:self];
    _focusedByPress=NO; // this press has been handled
    if (!focusing || !self.currentEditor) {
        [super rightMouseDown:event];
        return;
    }
    // The field editor's own menu then acts on the whole address.
    [self selectWholeAddress];
    [self.currentEditor rightMouseDown:event];
}
@end
