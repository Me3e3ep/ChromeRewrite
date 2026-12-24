// The address field. A click into it selects the whole address, as in Chrome.
//
// Chromium's OmniboxViewViews (checked 2026-12-22) arms
// select_all_on_mouse_release_ when a left or right press lands in an unfocused
// omnibox. A drag that makes a selection or passes the drag threshold
// (View::ExceededDragThreshold, 8 points on either axis) disarms it, and the
// release selects all. On macOS, views::PlatformStyle also sets
// kSelectAllOnRightClickWhenUnfocused, so a right-click into an unfocused field
// selects all before the context menu opens. Select-all applies only when the
// press finds the field unfocused. Clicks in a focused field place the caret,
// and double and triple clicks select a word or everything, as the field
// editor already does.
//
// A left press focuses the field before it receives -mouseDown:. NSWindow
// makes the hit view first responder first, so the field records in
// -becomeFirstResponder whether the current event was a press inside it. The
// field then follows that press itself until release, because the field
// editor reports no selection changes while a drag is in progress. A release
// within the threshold is a click and selects everything. Past the threshold,
// the drag event goes back on the queue, and -[NSTextField mouseDown:] lets
// the field editor track from the original press point, so the drag selects
// what it covers, even if it returns to the start. No timers are involved.
// Once the field is focused, clicks hit the field editor directly and this
// class stays out of the way.
@class AddressField;
@protocol AddressFieldDelegate <NSTextFieldDelegate>
@optional
// After the field takes focus by any route: a click, ⌘L, Tab or a restored
// tab. The field editor exists and holds the field's text.
-(void)addressFieldDidFocus:(AddressField *)field;
@end

// Movement beyond this distance from the press on either axis makes it a drag.
// Chromium's views use 8 points.
static const CGFloat AddressFieldDragThreshold=8;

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
// YES when this press found the field unfocused or just focused it. Focuses
// the field if it is not focused yet.
-(BOOL)takeFocusingPress {
    BOOL focusing=!self.currentEditor || _focusedByPress;
    if (focusing && !self.currentEditor) [self.window makeFirstResponder:self];
    _focusedByPress=NO;
    return focusing && self.currentEditor;
}
-(void)mouseDown:(NSEvent *)event {
    // Control-click is a right-click on macOS.
    if (event.modifierFlags & NSEventModifierFlagControl) { [self rightMouseDown:event]; return; }
    if (![self takeFocusingPress] || event.clickCount!=1) { [super mouseDown:event]; return; }
    NSPoint start=event.locationInWindow;
    for (;;) {
        NSEvent *next=[self.window nextEventMatchingMask:NSEventMaskLeftMouseDragged|NSEventMaskLeftMouseUp
                                               untilDate:NSDate.distantFuture inMode:NSEventTrackingRunLoopMode dequeue:YES];
        if (!next || next.type==NSEventTypeLeftMouseUp) break;
        NSPoint p=next.locationInWindow;
        if (fabs(p.x-start.x)>AddressFieldDragThreshold || fabs(p.y-start.y)>AddressFieldDragThreshold) {
            [NSApp postEvent:next atStart:YES];
            [super mouseDown:event];
            return;
        }
    }
    NSText *editor=self.currentEditor;
    [editor setSelectedRange:NSMakeRange(0,editor.string.length)];
}
-(void)rightMouseDown:(NSEvent *)event {
    if (![self takeFocusingPress]) { [super rightMouseDown:event]; return; }
    // Focus selected everything (addressFieldDidFocus:), so the field editor's
    // own menu acts on the whole address.
    [self.currentEditor rightMouseDown:event];
}
@end
