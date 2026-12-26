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
//
// While unfocused the field shows the shortened address (ShellDisplayURL) and
// remembers the whole one. Any focus brings the whole address back, so editing,
// copying and ⌘L never see the short form. As in OmniboxViewViews'
// UnapplySteadyStateElisions, a press leaves the text alone until the mouse is
// released, so the characters under the pointer don't move during a drag. The
// selection then follows its characters, and one that began at the start of
// the short form grows to include the hidden start.
//
// AddressEditor is the field's own field editor. It shows an inline completion
// as real, selected text after what the user typed, but keeps it out of the
// undo history. Typing, deleting, input methods, pasting, dropping and Undo
// remove it first. Moving the selection accepts it as an undoable insertion.
#import "Omnibox.h"
#import "Theme.h"

// `shown` is all or part of `address`. The host reads in the main text colour
// and the rest is dimmed, but only when the parsed host is exactly in the text.
static NSAttributedString *ShellStyledAddress(NSString *shown, NSString *address, NSFont *font) {
    NSMutableAttributedString *styled=[[NSMutableAttributedString alloc] initWithString:shown attributes:@{
        NSFontAttributeName:font ?: [NSFont systemFontOfSize:15],NSForegroundColorAttributeName:ThemeColor(ThemeOmniboxText)}];
    NSURLComponents *parts=[NSURLComponents componentsWithString:address];
    if (![parts.string isEqual:address] || !parts.host.length ||
        ![@[@"http",@"https"] containsObject:parts.scheme.lowercaseString ?: @""]) return styled;
    NSRange host=parts.rangeOfHost, part=[address rangeOfString:shown options:NSLiteralSearch];
    if (host.location==NSNotFound || part.location==NSNotFound || NSMaxRange(host)>address.length ||
        [[address substringWithRange:host] caseInsensitiveCompare:parts.host]!=NSOrderedSame) return styled;
    NSRange visible=NSIntersectionRange(host,part);
    if (!visible.length) return styled;
    visible.location-=part.location;
    [styled addAttribute:NSForegroundColorAttributeName value:ThemeColor(ThemeOmniboxDim) range:NSMakeRange(0,shown.length)];
    [styled addAttribute:NSForegroundColorAttributeName value:ThemeColor(ThemeOmniboxText) range:visible];
    return styled;
}

@interface AddressEditor : NSTextView
// The text without an unaccepted completion.
@property(nonatomic,readonly) NSString *typedText;
@property(nonatomic,readonly) BOOL showsCompletion;
// YES while the delegate hears about text typed at the end, outside an input
// method's composition. Deleting, pasting, dropping and Undo never set it.
@property(nonatomic,readonly) BOOL typedAtEnd;
// YES while -replaceText: runs, so the delegate can ignore that change.
@property(nonatomic,readonly) BOOL replacing;
// The word a second click should select, since the first one may have moved the
// text under the pointer. Cleared by any other input.
@property(nonatomic) NSRange secondClickWord;
-(void)showCompletion:(NSString *)rest;
-(void)dropCompletion;
// Replaces everything, undoably, with the caret at the end.
-(void)replaceText:(NSString *)text;
@end

@implementation AddressEditor {
    NSUInteger _completion;
    BOOL _updating, _typing;
}
-(instancetype)initWithFrame:(NSRect)frame textContainer:(NSTextContainer *)container {
    if ((self=[super initWithFrame:frame textContainer:container])) {
        self.fieldEditor=YES;
        self.secondClickWord=NSMakeRange(NSNotFound,0);
        // Typed addresses stay as typed.
        self.automaticQuoteSubstitutionEnabled=NO; self.automaticDashSubstitutionEnabled=NO;
        self.automaticTextReplacementEnabled=NO; self.automaticSpellingCorrectionEnabled=NO;
        self.continuousSpellCheckingEnabled=NO; self.grammarCheckingEnabled=NO;
        for (NSNotificationName name in @[NSUndoManagerWillUndoChangeNotification,NSUndoManagerWillRedoChangeNotification])
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(willUndo:) name:name object:nil];
    }
    return self;
}
-(void)willUndo:(NSNotification *)note { if (_completion && note.object==self.undoManager) [self dropCompletion]; }
-(BOOL)showsCompletion {
    NSUInteger length=self.string.length;
    return _completion && _completion<=length && NSEqualRanges(self.selectedRange,NSMakeRange(length-_completion,_completion));
}
-(NSString *)typedText {
    NSString *text=self.string;
    return self.showsCompletion ? [text substringToIndex:text.length-_completion] : [text copy];
}
-(BOOL)typedAtEnd {
    return _typing && !self.hasMarkedText && NSEqualRanges(self.selectedRange,NSMakeRange(self.string.length,0));
}
-(void)showCompletion:(NSString *)rest {
    [self dropCompletion];
    if (!rest.length || self.hasMarkedText) return;
    NSUInteger end=self.string.length;
    _updating=YES;
    [self.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:rest attributes:self.typingAttributes]];
    self.selectedRange=NSMakeRange(end,rest.length);
    _updating=NO;
    _completion=rest.length;
}
-(void)dropCompletion {
    BOOL shown=self.showsCompletion;
    NSUInteger rest=_completion, end=self.string.length;
    _completion=0;
    if (!shown) return;
    _updating=YES;
    [self.textStorage deleteCharactersInRange:NSMakeRange(end-rest,rest)];
    self.selectedRange=NSMakeRange(end-rest,0);
    _updating=NO;
}
-(void)acceptCompletion {
    if (!self.showsCompletion) return;
    NSString *rest=[self.string substringFromIndex:self.string.length-_completion];
    [self dropCompletion];
    [super insertText:rest replacementRange:NSMakeRange(self.string.length,0)];
}
-(void)replaceText:(NSString *)text {
    [self dropCompletion];
    NSRange all=NSMakeRange(0,self.string.length);
    _replacing=YES;
    if ([self shouldChangeTextInRange:all replacementString:text]) {
        [self.textStorage replaceCharactersInRange:all withAttributedString:[[NSAttributedString alloc] initWithString:text attributes:self.typingAttributes]];
        [self didChangeText];
        self.selectedRange=NSMakeRange(text.length,0);
    }
    _replacing=NO;
}
-(void)setString:(NSString *)string { _completion=0; [super setString:string]; }
// Every caret or selection move by the mouse, the keyboard or accessibility.
-(void)setSelectedRanges:(NSArray<NSValue *> *)ranges affinity:(NSSelectionAffinity)affinity stillSelecting:(BOOL)selecting {
    if (_completion && !_updating && !(ranges.count==1 && NSEqualRanges(ranges[0].rangeValue,self.selectedRange))) [self acceptCompletion];
    [super setSelectedRanges:ranges affinity:affinity stillSelecting:selecting];
}
-(void)insertText:(id)string replacementRange:(NSRange)range {
    BOOL composing=self.hasMarkedText;
    self.secondClickWord=NSMakeRange(NSNotFound,0);
    [self dropCompletion];
    if (range.location!=NSNotFound) range=NSIntersectionRange(range,NSMakeRange(0,self.string.length));
    _typing=!composing && [string length]>0;
    [super insertText:string replacementRange:range];
    _typing=NO;
}
-(void)setMarkedText:(id)string selectedRange:(NSRange)selected replacementRange:(NSRange)range {
    self.secondClickWord=NSMakeRange(NSNotFound,0);
    [self dropCompletion];
    if (range.location!=NSNotFound) range=NSIntersectionRange(range,NSMakeRange(0,self.string.length));
    [super setMarkedText:string selectedRange:selected replacementRange:range];
}
// Any delete removes just the completion, as deleting a selection would.
-(BOOL)deleteCompletion {
    if (!self.showsCompletion) return NO;
    [self dropCompletion];
    [self didChangeText];
    return YES;
}
-(void)doCommandBySelector:(SEL)selector {
    self.secondClickWord=NSMakeRange(NSNotFound,0);
    if ([NSStringFromSelector(selector) hasPrefix:@"delete"] && [self deleteCompletion]) return;
    [super doCommandBySelector:selector];
}
-(void)deleteBackward:(id)sender { if (![self deleteCompletion]) [super deleteBackward:sender]; }
-(void)deleteForward:(id)sender { if (![self deleteCompletion]) [super deleteForward:sender]; }
-(void)delete:(id)sender { if (![self deleteCompletion]) [super delete:sender]; }
-(void)cut:(id)sender {
    if (!self.showsCompletion) { [super cut:sender]; return; }
    [self copy:sender];
    [self deleteCompletion];
}
-(void)paste:(id)sender { [self dropCompletion]; [super paste:sender]; }
-(void)pasteAsPlainText:(id)sender { [self dropCompletion]; [super pasteAsPlainText:sender]; }
-(BOOL)performDragOperation:(id<NSDraggingInfo>)info { [self dropCompletion]; return [super performDragOperation:info]; }
-(void)mouseDown:(NSEvent *)event {
    NSRange word=self.secondClickWord;
    self.secondClickWord=NSMakeRange(NSNotFound,0);
    if (event.clickCount==2 && word.location!=NSNotFound && NSMaxRange(word)<=self.string.length) { self.selectedRange=word; return; }
    [self acceptCompletion];
    [super mouseDown:event];
}
@end

@interface AddressFieldCell : NSTextFieldCell
@end
@implementation AddressFieldCell {
    AddressEditor *_editor;
}
-(NSTextView *)fieldEditorForView:(NSView *)view {
    if (!_editor) _editor=[[AddressEditor alloc] initWithFrame:NSZeroRect];
    return _editor;
}
@end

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
// The whole address while the field shows a committed one it was given with
// -showURL:. Setting any other value clears it.
@property(nonatomic,copy,readonly) NSString *fullURL;
@property(nonatomic,readonly) AddressEditor *editor;
-(void)showURL:(NSString *)url;
@end

@implementation AddressField {
    BOOL _focusedByPress, _tracking;
    NSString *_shownURL;
}
+(Class)cellClass { return AddressFieldCell.class; }
-(AddressEditor *)editor {
    NSText *editor=self.currentEditor;
    return [editor isKindOfClass:AddressEditor.class] ? (AddressEditor *)editor : nil;
}
-(void)setStringValue:(NSString *)value { _fullURL=nil; [super setStringValue:value]; }
-(void)setAttributedStringValue:(NSAttributedString *)value { _fullURL=nil; [super setAttributedStringValue:value]; }
-(void)showURL:(NSString *)url {
    _shownURL=ShellDisplayURL(url);
    [super setAttributedStringValue:ShellStyledAddress(_shownURL,url,self.font)];
    _fullURL=[url copy];
}
// Puts the whole address back, moving the selection with its characters.
-(void)revealURL {
    NSString *url=_fullURL, *shown=_shownURL;
    AddressEditor *editor=self.editor;
    if (!url || !editor) return;
    _fullURL=nil;
    if ([shown isEqual:url] || ![editor.string isEqual:shown]) return;
    NSRange selected=editor.selectedRange, hidden=[url rangeOfString:shown options:NSLiteralSearch];
    if (NSEqualRanges(selected,NSMakeRange(0,shown.length))) selected.length=url.length;
    else if (!selected.location && selected.length && ShellClassifyInput([shown substringWithRange:selected],NULL,NULL)!=ShellInputSearch)
        selected.length+=hidden.location;
    else selected.location+=hidden.location;
    NSAttributedString *styled=ShellStyledAddress(url,url,self.font);
    [super setAttributedStringValue:styled];
    [editor.textStorage setAttributedString:styled];
    editor.selectedRange=selected;
}
-(BOOL)becomeFirstResponder {
    NSEvent *e=NSApp.currentEvent;
    BOOL press=(e.type==NSEventTypeLeftMouseDown || e.type==NSEventTypeRightMouseDown) && e.window==self.window &&
        NSPointInRect([self convertPoint:e.locationInWindow fromView:nil],self.bounds);
    NSString *url=_fullURL;
    if (url && !press) self.attributedStringValue=ShellStyledAddress(url,url,self.font);
    if (![super becomeFirstResponder]) {
        if (url) [self showURL:url];
        return NO;
    }
    _focusedByPress=press;
    // -mouseDown: follows a press and brings the address back when it ends.
    // Should that press go elsewhere, this does.
    if (_fullURL) {
        __weak AddressField *weakSelf=self;
        dispatch_async(dispatch_get_main_queue(), ^{
            AddressField *field=weakSelf;
            if (field && !field->_tracking) [field revealURL];
        });
    }
    id delegate=self.delegate;
    if ([delegate respondsToSelector:@selector(addressFieldDidFocus:)])
        [(id<AddressFieldDelegate>)delegate addressFieldDidFocus:self];
    return YES;
}
// An unaccepted completion is not the user's text, so it doesn't outlive focus.
-(void)textDidEndEditing:(NSNotification *)note {
    [self.editor dropCompletion];
    [super textDidEndEditing:note];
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
    _tracking=YES;
    if (![self takeFocusingPress] || event.clickCount!=1 || ![self followClick:event]) {
        [super mouseDown:event];
        [self revealURL];
    }
    _tracking=NO;
}
// YES when the press ends as a click, which selects everything. NO when it
// turns into a drag, with the drag event back on the queue.
-(BOOL)followClick:(NSEvent *)event {
    NSPoint start=event.locationInWindow;
    for (;;) {
        NSEvent *next=[self.window nextEventMatchingMask:NSEventMaskLeftMouseDragged|NSEventMaskLeftMouseUp
                                               untilDate:NSDate.distantFuture inMode:NSEventTrackingRunLoopMode dequeue:YES];
        if (!next || next.type==NSEventTypeLeftMouseUp) break;
        NSPoint p=next.locationInWindow;
        if (fabs(p.x-start.x)>AddressFieldDragThreshold || fabs(p.y-start.y)>AddressFieldDragThreshold) {
            [NSApp postEvent:next atStart:YES];
            return NO;
        }
    }
    AddressEditor *editor=self.editor;
    NSRange word=NSMakeRange(NSNotFound,0);
    if (_fullURL && editor.string.length) {
        NSUInteger index=[editor characterIndexForInsertionAtPoint:[editor convertPoint:start fromView:nil]];
        word=[editor selectionRangeForProposedRange:NSMakeRange(MIN(index,editor.string.length-1),0) granularity:NSSelectByWord];
        word.location+=[_fullURL rangeOfString:_shownURL options:NSLiteralSearch].location;
    }
    [self revealURL];
    editor.selectedRange=NSMakeRange(0,editor.string.length);
    editor.secondClickWord=word;
    return YES;
}
-(void)rightMouseDown:(NSEvent *)event {
    if (![self takeFocusingPress]) { [super rightMouseDown:event]; return; }
    // Focus selected everything (addressFieldDidFocus:), so the field editor's
    // own menu acts on the whole address.
    [self revealURL];
    [self.currentEditor rightMouseDown:event];
}
@end
