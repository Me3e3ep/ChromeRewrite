// Menu bar actions and keyboard focus for a browser window. Imported once at
// the end of Shell.m so it can read the private find and address state.
//
// Menu items reach these methods through the responder chain (nil target), so
// they act on the key browser window and are disabled in other windows.

// Lets ⌘E read a WebKit selection without linking WebKit into the shell.
@protocol ShellScriptableView
-(void)evaluateJavaScript:(NSString *)source inFrame:(id)frame inContentWorld:(id)world
        completionHandler:(void (^)(id, NSError *))handler;
@end

@implementation ShellView (Keyboard)
-(NSString *)selectedURL {
    for (NSArray *tab in self.tabs) if ([tab[0] isEqual:self.selected]) return tab[2];
    return @"";
}
// Called by apply: before the selection changes. Chrome returns focus to the
// address field only for tabs that were left while it was being edited.
-(void)noteAddressFocusForTab:(NSString *)tid {
    if (!tid.length) return;
    if (!self.addressFocusTabs) self.addressFocusTabs=[NSMutableSet set];
    if (self.address.currentEditor) [self.addressFocusTabs addObject:tid];
    else [self.addressFocusTabs removeObject:tid];
}
-(void)prepareTabSwitch {
    self.stripFocus=NO; self.focusedGroup=nil;
    [self hideSuggestions];
}
-(void)restoreFocusForSelectedTab {
    NSWindow *w=self.window;
    if (!w) return;
    // Keyboard navigation in the strip keeps its focus.
    if (self.stripFocus && w.firstResponder==self) return;
    NSString *url=[self selectedURL];
    BOOL blank=!url.length || [url isEqual:@"about:blank"];
    if (blank || [self.addressFocusTabs containsObject:self.selected]) {
        if (!self.address.currentEditor) [w makeFirstResponder:self.address];
        return;
    }
    NSView *page=self.content.subviews.firstObject;
    NSResponder *r=w.firstResponder;
    if (!page || ([r isKindOfClass:NSView.class] && [(NSView *)r isDescendantOf:page])) return;
    // WebKit keeps the focused element of each view and restores it here.
    [w makeFirstResponder:page];
}
// A click on the tab that is already selected leaves editing alone but moves
// focus out of the strip, as a click on another tab does after it loads.
-(void)focusSelectedTabAfterClick {
    [self prepareTabSwitch];
    NSResponder *r=self.window.firstResponder;
    if (!r || r==self.window || r==self) [self restoreFocusForSelectedTab];
}
-(void)selectTabID:(NSString *)tid {
    if (!tid.length) return;
    if ([tid isEqual:self.selected]) [self focusSelectedTabAfterClick];
    else [self prepareTabSwitch];
    emit(@[@"select",self.wid,tid]);
}

#pragma mark Navigation

-(void)emitPageControl:(NSString *)action {
    if (self.selected.length) emit(@[action,self.wid,self.selected]);
}
-(void)browserBack:(id)sender { [self emitPageControl:@"back"]; }
-(void)browserForward:(id)sender { [self emitPageControl:@"forward"]; }
-(void)browserReload:(id)sender { [self emitPageControl:@"reload"]; }
-(void)browserReloadIgnoringCache:(id)sender { [self emitPageControl:@"reload-hard"]; }
-(void)browserStop:(id)sender { if (self.navigationLoading && self.stopNavigation) self.stopNavigation(); }
// Esc stops a load only after the focused view leaves it unhandled. WebKit
// sees it first, so a page can close its own popup, menu or dialog.
-(void)cancelOperation:(id)sender { [self browserStop:sender]; }
-(void)keyDown:(NSEvent *)e {
    NSEventModifierFlags f=e.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagShift|
        NSEventModifierFlagOption|NSEventModifierFlagControl);
    if (!f && e.keyCode==53) [self cancelOperation:nil];
    else [super keyDown:e];
}

#pragma mark Tabs

// Tags 1–8 select that tab. Tag 9 selects the last tab, as in Chrome.
-(void)selectTabFromMenu:(NSMenuItem *)item {
    NSInteger n=item.tag, count=self.tabs.count;
    if (n<1 || !count) return;
    NSInteger index=n==9 ? count-1 : n-1;
    if (index<count) [self selectTabID:self.tabs[index][0]];
}
-(void)selectAdjacentTab:(NSInteger)delta {
    NSInteger index=0, count=self.tabs.count;
    for (NSArray *tab in self.tabs) { if ([tab[0] isEqual:self.selected]) break; index++; }
    if (count<2 || index>=count) return;
    [self selectTabID:self.tabs[(index+delta+count)%count][0]];
}
-(void)selectNextTab:(id)sender { [self selectAdjacentTab:1]; }
-(void)selectPreviousTab:(id)sender { [self selectAdjacentTab:-1]; }

#pragma mark Find

-(void)showFindBar:(id)sender { [self showFind]; }
// ⌘G and ⇧⌘G open Find when it is closed, and repeat the last query.
-(void)repeatFind:(NSInteger)direction {
    BOOL open=self.findBar!=nil;
    [self showFind];
    if (!self.findField.stringValue.length) {
        NSString *last=[[NSPasteboard pasteboardWithName:NSPasteboardNameFind] stringForType:NSPasteboardTypeString];
        if (last.length) { self.findField.stringValue=last; open=NO; }
    }
    if (self.findField.stringValue.length) [self runFind:open ? direction : 0];
}
-(void)findNextMatch:(id)sender { [self repeatFind:1]; }
-(void)findPreviousMatch:(id)sender { [self repeatFind:-1]; }
-(void)findString:(NSString *)text {
    text=[text stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
    if (!text.length) { NSBeep(); return; }
    if (text.length>1000) text=[text substringToIndex:1000];
    NSPasteboard *board=[NSPasteboard pasteboardWithName:NSPasteboardNameFind];
    [board clearContents];
    [board setString:text forType:NSPasteboardTypeString];
    [self showFind];
    self.findField.stringValue=text;
    [self runFind:0];
}
// ⌘E searches for the current selection in a text field, PDF or webpage.
-(void)useSelectionForFind:(id)sender {
    NSResponder *focus=self.window.firstResponder;
    if ([focus isKindOfClass:NSTextView.class]) {
        NSTextView *text=(NSTextView *)focus;
        NSRange range=text.selectedRange;
        if (range.location!=NSNotFound && NSMaxRange(range)<=text.string.length)
            [self findString:[text.string substringWithRange:range]];
        return;
    }
    NSView *page=self.content.subviews.firstObject;
    Class pdf=NSClassFromString(@"PDFView"), web=NSClassFromString(@"WKWebView");
    if (pdf && [page isKindOfClass:pdf]) {
        id selection=[page valueForKeyPath:@"currentSelection.string"];
        [self findString:[selection isKindOfClass:NSString.class] ? selection : @""];
    } else if (web && [page isKindOfClass:web] && [page respondsToSelector:@selector(evaluateJavaScript:inFrame:inContentWorld:completionHandler:)]) {
        // An isolated world keeps page scripts from replacing getSelection.
        id world=[NSClassFromString(@"WKContentWorld") valueForKey:@"defaultClientWorld"];
        NSString *tid=self.selected;
        __weak ShellView *weakSelf=self;
        __weak NSView *weakPage=page;
        [(id<ShellScriptableView>)page evaluateJavaScript:@"String(getSelection())" inFrame:nil inContentWorld:world
            completionHandler:^(id value, NSError *error) {
                ShellView *s=weakSelf;
                if (!s || ![s.selected isEqual:tid] || s.content.subviews.firstObject!=weakPage) return;
                [s findString:[value isKindOfClass:NSString.class] ? value : @""];
            }];
    } else NSBeep();
}

#pragma mark Validation

-(BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL a=item.action;
    BOOL page=self.selected.length && self.content.subviews.firstObject;
    if (a==@selector(browserBack:)) return [(NSButton *)[self viewWithTag:21] isEnabled];
    if (a==@selector(browserForward:)) return [(NSButton *)[self viewWithTag:22] isEnabled];
    if (a==@selector(browserReload:) || a==@selector(browserReloadIgnoringCache:))
        return self.selected.length && [(NSButton *)[self viewWithTag:23] isEnabled];
    if (a==@selector(browserStop:)) return self.navigationLoading && self.stopNavigation;
    if (a==@selector(selectTabFromMenu:)) return item.tag==9 ? self.tabs.count>0 : item.tag<=(NSInteger)self.tabs.count;
    if (a==@selector(selectNextTab:) || a==@selector(selectPreviousTab:)) return self.tabs.count>1;
    if (a==@selector(showFindBar:) || a==@selector(findNextMatch:) || a==@selector(findPreviousMatch:) ||
        a==@selector(useSelectionForFind:)) return page;
    if (a==@selector(groupCurrentTab:)) return self.selected.length>0;
    if (a==@selector(toggleBookmarksBar:))
        item.state=ShellShowsBookmarksBar() ? NSControlStateValueOn : NSControlStateValueOff;
    return YES;
}
@end
