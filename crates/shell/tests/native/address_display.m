// cargo test -p shell --test native native_address_display
// How the address field, its suggestions, the new tab page and the bookmarks
// bar read beside Chrome's, in Light and Dark at 440, 640 and 1100 points.
// Synthetic hosts and events only. The general pasteboard is never touched:
// copying and pasting go through a pasteboard of this test's own.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
#include <stdio.h>
#include <unistd.h>

static NSWindow *window;
static ShellView *shell;
static NSMutableArray<NSString *> *sent;
static void record(const char *line) { [sent addObject:@(line)]; }
static void drain(void) {
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:0.05];
    while ([until timeIntervalSinceNow]>0) CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.01,true);
}
static void show(NSString *tab,NSString *one,NSString *two) {
    NSMutableArray *rows=[@[@"S",@"1",tab,[NSString stringWithFormat:@"1|%@|%@||",encode(@"One"),encode(one)]] mutableCopy];
    if (two) [rows addObject:[NSString stringWithFormat:@"2|%@|%@||",encode(@"Two"),encode(two)]];
    [shell apply:rows]; [shell layoutSubtreeIfNeeded];
}
static AddressEditor *editor(void) { return shell.addressField.editor; }
static void blur(void) { [window makeFirstResponder:shell]; drain(); assert(!shell.address.currentEditor); }
static void focus(void) { [window makeFirstResponder:shell.address]; assert(editor()); }
static void type(NSString *text) {
    for (NSUInteger i=0;i<text.length;i++)
        [editor() insertText:[text substringWithRange:NSMakeRange(i,1)] replacementRange:NSMakeRange(NSNotFound,0)];
}
static void retype(NSString *text) { [editor() selectAll:nil]; type(text); }
static BOOL command(SEL selector) {
    BOOL handled=[shell control:shell.address textView:editor() doCommandBySelector:selector];
    if (!handled) [editor() doCommandBySelector:selector];
    return handled;
}
// The field holds `typed`, then `rest` selected.
static BOOL completes(NSString *typed,NSString *rest) {
    return [editor().string isEqual:[typed stringByAppendingString:rest]] &&
        NSEqualRanges(editor().selectedRange,NSMakeRange(typed.length,rest.length)) && [editor().typedText isEqual:typed];
}
static NSString *lastURL(void) {
    NSString *line=sent.lastObject; assert([line hasPrefix:@"nav\t1\t"]);
    return decode([line componentsSeparatedByString:@"\t"].lastObject);
}
static BOOL isBold(NSAttributedString *text,NSUInteger index) {
    NSFont *font=[text attribute:NSFontAttributeName atIndex:index effectiveRange:NULL];
    return ([NSFontManager.sharedFontManager traitsOfFont:font] & NSBoldFontMask)!=0;
}
static SuggestionRow *row(NSUInteger i) { return (SuggestionRow *)shell.suggestionPanel.subviews[i]; }
static void save(NSView *view,NSString *name) {
    const char *dir=getenv("SHELL_PREVIEW_DIR"); if (!dir) return;
    NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[@(dir) stringByAppendingPathComponent:name] atomically:YES];
}

static void checkDisplay(void) {
    NSArray *cases=@[
        @[@"https://github.com/",@"github.com"],
        @[@"https://www.github.com/",@"github.com"],
        @[@"https://www.github.com/a/?q=1#x",@"github.com/a/?q=1#x"],
        @[@"https://github.com/a/",@"github.com/a/"],
        @[@"https://github.com/?q",@"github.com/?q"],
        @[@"https://mail.example.org/",@"mail.example.org"],
        @[@"https://192.168.1.20/",@"192.168.1.20"],
        // "www" is the site's own name here.
        @[@"https://www.co.uk/",@"www.co.uk"],
        @[@"https://www.com/",@"www.com"],
        @[@"https://www.github.io/",@"www.github.io"],
        @[@"https://www.example.co.uk/",@"example.co.uk"],
        // Without the slash this would read as a search.
        @[@"https://host.invalidtld/",@"host.invalidtld/"],
        @[@"about:blank",@"about:blank"],
        @[@"",@""]];
    for (NSArray *c in cases) {
        NSString *shown=ShellDisplayURL(c[0]);
        if (![shown isEqual:c[1]]) { NSLog(@"%@ shows %@",c[0],shown); assert(0); }
        // What is shown must still open the same page if typed.
        if ([c[1] length] && ![c[1] hasPrefix:@"about"]) assert(ShellClassifyInput(shown,NULL,NULL)!=ShellInputSearch);
    }
    // Anything that could warn of a suspicious address stays whole.
    for (NSString *whole in @[@"http://github.com/",@"http://www.example.org/",@"https://user:pass@example.org/",
        @"https://example.org@evil.example/",@"https://example.org:8443/",@"https://example.org:443/",
        @"https://xn--pple-43d.com/",@"https://www.xn--pple-43d.com/",@"https://sub.xn--80ak6aa92e.com/",
        @"https://\u0430pple.com/",@"https://localhost/",@"https://[::1]/",@"https://exa%6dple.org/",@"https://example.org\\evil/",
        @"file:///tmp/a",@"data:text/html,x",@"javascript:alert(1)"]) {
        if (![ShellDisplayURL(whole) isEqual:whole]) { NSLog(@"shortened %@",whole); assert(0); }
    }
    puts("addresses shorten only when nothing suspicious is hidden");
}

static void checkCompletionRules(void) {
    NSString *to=nil;
    assert([ShellInlineCompletion(@"git",@"https://github.com/a/b",&to) isEqual:@"hub.com"] && [to isEqual:@"https://github.com/"]);
    assert([ShellInlineCompletion(@"GIT",@"https://www.github.com/",&to) isEqual:@"hub.com"] && [to isEqual:@"https://www.github.com/"]);
    assert([ShellInlineCompletion(@"www.g",@"https://www.github.com/",&to) isEqual:@"ithub.com"]);
    assert([ShellInlineCompletion(@"github.com/a",@"https://github.com/a/b",&to) isEqual:@"/b"] && [to isEqual:@"https://github.com/a/b"]);
    assert(!ShellInlineCompletion(@"github.com/A",@"https://github.com/a/b",NULL));
    assert([ShellInlineCompletion(@"github.com",@"https://github.com/a",&to) isEqual:@""]);
    // Return would try https, so a typed host never completes from an http page.
    assert(!ShellInlineCompletion(@"exa",@"http://example.org/",NULL));
    assert([ShellInlineCompletion(@"http://exa",@"http://example.org/",&to) isEqual:@"mple.org"] && [to isEqual:@"http://example.org/"]);
    // Nothing suspicious is ever completed, and the scheme alone matches nothing.
    for (NSString *url in @[@"https://xn--pple-43d.com/",@"https://example.org:8443/",@"https://user@example.org/"])
        for (NSString *typed in @[@"xn",@"exa",@"user",@"https://xn",@"https://exa",@"https://user"]) assert(!ShellInlineCompletion(typed,url,NULL));
    assert(!ShellInlineCompletion(@"http",@"https://example.org/",NULL));
    assert(!ShellInlineCompletion(@"",@"https://example.org/",NULL));
}

static void checkField(void) {
    NSString *url=@"https://www.example.org/alpha/beta";
    show(@"1",url,nil); blur();
    assert([shell.address.stringValue isEqual:@"example.org/alpha/beta"]);
    // Keyboard focus and ⌘L bring back the whole address, selected.
    focus();
    assert([editor().string isEqual:url] && editor().selectedRange.length==url.length);
    NSEvent *cmdL=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0
        windowNumber:window.windowNumber context:nil characters:@"l" charactersIgnoringModifiers:@"l" isARepeat:NO keyCode:37];
    blur(); assert([shell key:cmdL]);
    assert([editor().string isEqual:url] && editor().selectedRange.length==url.length);
    // So does copying.
    NSPasteboard *board=[NSPasteboard pasteboardWithUniqueName];
    assert([editor() writeSelectionToPasteboard:board types:editor().writablePasteboardTypes]);
    assert([[board stringForType:NSPasteboardTypeString] isEqual:url]);
    [board releaseGlobally];
    // Looking at an address leaves no draft; editing it does, per tab.
    blur();
    assert(!shell.addressDrafts.count && [shell.address.stringValue isEqual:@"example.org/alpha/beta"]);
    focus(); retype(@"half typed");
    show(@"2",url,@"https://example.net/");
    assert([shell.addressDrafts[@"1"][@"text"] isEqual:@"half typed"]);
    blur(); assert([shell.address.stringValue isEqual:@"example.net"]);
    show(@"1",url,@"https://example.net/"); focus();
    assert([editor().string isEqual:@"half typed"]);
    [shell.addressDrafts removeAllObjects];
    command(@selector(cancelOperation:)); command(@selector(cancelOperation:)); blur();
    // The full address and chip remain for a page that is not secure.
    show(@"1",@"http://example.org/",nil);
    assert([shell.address.stringValue isEqual:@"http://example.org/"]);
    puts("focus, ⌘L, copy and drafts use the whole address");
}

static void checkInline(void) {
    shell.recentPages=@[@{@"url":@"https://example.com/reading/list",@"title":@"Reading list"},
                        @{@"url":@"https://www.sample.org/",@"title":@"Sample"}];
    shell.bookmarkNodes=@[@{@"title":@"Folder",@"children":@[@{@"title":@"Marked page",@"url":@"https://marked.example.net/"}]}];
    show(@"1",@"https://example.org/",nil); blur(); focus();
    retype(@"exam"); assert(completes(@"exam",@"ple.com"));
    // Typing on through the completion keeps it.
    type(@"p"); assert(completes(@"examp",@"le.com"));
    // Backspace takes away only the completion, then one letter, and neither
    // brings a completion back.
    command(@selector(deleteBackward:)); assert(completes(@"examp",@""));
    command(@selector(deleteBackward:)); assert(completes(@"exam",@""));
    command(@selector(deleteForward:)); assert(completes(@"exam",@""));
    [editor() doCommandBySelector:@selector(deleteWordBackward:)]; assert(!editor().string.length);
    // An input method's composition is never completed.
    retype(@"ex"); assert(editor().showsCompletion);
    [editor() setMarkedText:@"a" selectedRange:NSMakeRange(1,0) replacementRange:NSMakeRange(NSNotFound,0)];
    assert(editor().hasMarkedText && [editor().string isEqual:@"exa"] && !editor().showsCompletion);
    [editor() insertText:@"a" replacementRange:NSMakeRange(NSNotFound,0)];
    assert([editor().string isEqual:@"exa"]);
    // Nor is text typed before the end.
    [editor() setSelectedRange:NSMakeRange(0,0)]; type(@"e"); assert([editor().string isEqual:@"eexa"]);
    // Nor pasted text.
    NSPasteboard *board=[NSPasteboard pasteboardWithUniqueName];
    [board declareTypes:@[NSPasteboardTypeString] owner:nil]; [board setString:@"exam" forType:NSPasteboardTypeString];
    [editor() selectAll:nil];
    assert([editor() readSelectionFromPasteboard:board]);
    assert(completes(@"exam",@""));
    [board releaseGlobally];
    // Moving right accepts it as text, and one Undo takes it back.
    retype(@"exam"); command(@selector(moveRight:));
    assert([editor().string isEqual:@"example.com"] && !editor().showsCompletion && editor().selectedRange.location==11);
    // Esc drops the completion first and restores the address second.
    retype(@"exam"); command(@selector(cancelOperation:)); assert(completes(@"exam",@"") && !shell.suggestions.count);
    [shell navigate:nil]; assert([lastURL() isEqual:@"exam"]);
    // Return opens what the first row names, including a "www." left out of the field.
    focus(); retype(@"samp"); assert(completes(@"samp",@"le.org"));
    assert([row(0).secondary.string isEqual:@"www.sample.org"] && [row(0).primary.string isEqual:@"Sample"]);
    command(@selector(insertNewline:)); assert([lastURL() isEqual:@"https://www.sample.org/"]);
    // A path completes once the host is typed.
    focus(); retype(@"example.com/re"); assert(completes(@"example.com/re",@"ading/list"));
    command(@selector(insertNewline:)); assert([lastURL() isEqual:@"https://example.com/reading/list"]);
    // Without a completion Return keeps what was typed.
    focus(); retype(@"reading"); assert(completes(@"reading",@""));
    assert([row(0).secondary.string isEqual:@"Google Search"]);
    command(@selector(insertNewline:)); assert([lastURL() isEqual:@"reading"]);
    // A bookmark inside a folder completes too.
    focus(); retype(@"mark"); assert(completes(@"mark",@"ed.example.net"));
    // The arrows put the chosen address in the field and bring typed text back.
    retype(@"exam");
    NSUInteger count=shell.suggestions.count; assert(count>=2);
    assert(command(@selector(moveDown:)));
    assert([editor().string isEqual:shell.suggestions[1][@"url"]] && shell.suggestionIndex==1);
    assert(command(@selector(moveUp:))); assert(completes(@"exam",@"ple.com"));
    command(@selector(moveDown:)); command(@selector(cancelOperation:)); assert(completes(@"exam",@""));
    // Leaving the field never saves a completion or an arrow choice as typed.
    retype(@"exam"); blur(); assert([shell.addressDrafts[@"1"][@"text"] isEqual:@"exam"]);
    focus(); retype(@"exam"); command(@selector(moveDown:)); blur();
    assert([shell.addressDrafts[@"1"][@"text"] isEqual:@"exam"]);
    [shell.addressDrafts removeAllObjects];
    puts("inline completion fires only for text typed at the end");
}

static void checkUndo(void) {
    show(@"1",@"https://example.org/",nil); blur(); focus();
    retype(@"exam"); assert(editor().showsCompletion);
    NSUndoManager *undo=editor().undoManager;
    assert(undo.canUndo);
    [undo undo];
    // Undo never leaves part of a completion behind.
    assert(![editor().string containsString:@"ple.com"]);
    while (undo.canUndo) [undo undo];
    assert([editor().string isEqual:@"https://example.org/"]);
    while (undo.canRedo) [undo redo];
    assert([editor().string isEqual:@"exam"]);
    [shell.addressDrafts removeAllObjects]; blur(); [shell.addressDrafts removeAllObjects];
}

static void checkStar(void) {
    NSView *star=[shell viewWithTag:31];
    show(@"1",@"https://example.org/",nil); blur();
    assert(!star.hidden && NSMaxX(shell.address.frame)<=NSMinX(star.frame));
    focus(); assert(!star.hidden);
    type(@"n"); assert(star.hidden && NSMaxX(shell.address.frame)>NSMinX(star.frame));
    command(@selector(cancelOperation:)); command(@selector(cancelOperation:)); assert(!star.hidden);
    blur(); show(@"1",@"about:blank",nil); assert(star.hidden);
    show(@"1",@"https://example.org/",nil); assert(!star.hidden);
}

static void checkRows(void) {
    shell.recentPages=@[@{@"url":@"https://www.example.org/research/plan",@"title":@"Research plan"},
        @{@"url":@"https://example.org/research/plan",@"title":@"Duplicate"},
        @{@"url":@"http://plain.example.org/research",@"title":@""},
        @{@"url":@"https://example.org/long",@"title":@"A research title that runs on for much longer than any window here could show on one single line without an ellipsis"}];
    shell.sessionSearches=[@[@"research methods"] mutableCopy];
    shell.bookmarkNodes=@[@{@"title":@"My research",@"url":@"https://example.net/notes"}];
    show(@"1",@"https://example.org/",nil); blur(); focus(); retype(@"research");
    assert(shell.suggestions.count==6);
    // A search emboldens what was not typed.
    assert([row(1).primary.string isEqual:@"research methods"] && !isBold(row(1).primary,0) && isBold(row(1).primary,9));
    // A page emboldens what was, in the title and in the shortened address.
    assert([row(2).primary.string isEqual:@"Research plan"] && isBold(row(2).primary,0) && !isBold(row(2).primary,9));
    assert([row(2).secondary.string isEqual:@"example.org/research/plan"] && !isBold(row(2).secondary,0) && isBold(row(2).secondary,12));
    assert(![[row(2).primary attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL]
        isEqual:[row(2).secondary attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL]]);
    // An http address stays whole and the duplicate is gone.
    assert([row(3).primary.string isEqual:@"http://plain.example.org/research"] && !row(3).secondary);
    assert([shell.suggestions[5][@"kind"] isEqual:@"bookmark"]);
    // Paths that differ only in case are different pages, and a typed address
    // takes the title of the page it opens instead of listing it twice.
    shell.recentPages=@[@{@"url":@"https://www.example.org/Plan",@"title":@"Upper"},@{@"url":@"https://example.org/plan",@"title":@"Lower"}];
    retype(@"plan"); assert(shell.suggestions.count==3);
    retype(@"Example.org/plan"); assert(shell.suggestions.count==2);
    assert([row(0).primary.string isEqual:@"Lower"] && [row(1).primary.string isEqual:@"Upper"]);
    // Long texts share the row: the title keeps 300 points or half, the address the rest.
    CGFloat a=900,b=100; [SuggestionRow fitPrimary:&a secondary:&b separator:10 available:510]; assert(a==400 && b==100);
    a=900; b=900; [SuggestionRow fitPrimary:&a secondary:&b separator:10 available:510]; assert(a==300 && b==200);
    a=900; b=100; [SuggestionRow fitPrimary:&a secondary:&b separator:10 available:200]; assert(a==200 && b==0);
    a=50; b=60; [SuggestionRow fitPrimary:&a secondary:&b separator:10 available:510]; assert(a==50 && b==60);
}

// Geometry shared by every width and appearance, with previews.
static void checkSizes(void) {
    NSArray *titles=@[@"Docs",@"Course outline and weekly reading schedule",@"Folder",@"Lab"];
    for (NSAppearanceName name in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]) for (NSNumber *size in @[@440,@640,@1100]) @autoreleasepool {
        NSString *tag=[NSString stringWithFormat:@"%@-%@",size,[name isEqual:NSAppearanceNameAqua] ? @"light" : @"dark"];
        window.appearance=[NSAppearance appearanceNamed:name];
        [window setContentSize:NSMakeSize(size.doubleValue,760)];
        shell.bookmarkNodes=@[@{@"title":titles[0],@"url":@"https://example.org/1"},@{@"title":titles[1],@"url":@"https://example.org/2"},
            @{@"title":titles[2],@"children":@[]},@{@"title":titles[3],@"url":@"https://example.org/3"}];
        show(@"1",@"https://www.example.org/research/plan",nil); blur(); [shell setNeedsLayout:YES]; [shell layoutSubtreeIfNeeded];

        // Bookmarks: one gap throughout, icon room for each.
        CGFloat edge=0; NSUInteger shown=0;
        for (NSUInteger i=0;i<titles.count;i++) {
            NSButton *button=nil;
            for (NSView *v in shell.subviews) if (v.tag==(NSInteger)(1000+i) && [v isKindOfClass:BookmarkButton.class]) button=(NSButton *)v;
            if (!button) break;
            shown++;
            if (edge) assert(NSMinX(button.frame)-edge==4);
            edge=NSMaxX(button.frame);
            assert(edge<=size.doubleValue-137 && NSWidth(button.frame)<=150);
            BookmarkCell *cell=button.cell;
            BOOL folder=i==2;
            assert(NSMinX([cell titleRectForBounds:button.bounds])==28);
            assert(button.image.size.width==(folder ? 24 : ShellSiteIcon(nil).size.width) && cell.lineBreakMode==NSLineBreakByTruncatingTail);
            CGFloat need=ceil(cell.attributedTitle.size.width), room=NSWidth([cell titleRectForBounds:button.bounds]);
            assert(i==1 ? need>room && [button.toolTip isEqual:titles[1]] : need<=room && !button.toolTip);
        }
        assert(shown>=2 || [shell viewWithTag:34]);
        assert(size.intValue<640 || shown==titles.count);
        save(shell,[NSString stringWithFormat:@"address-page-%@.png",tag]);

        // Suggestions line up with the address field's icon and text.
        focus(); retype(@"research"); [shell layoutSubtreeIfNeeded];
        NSRect chip=shell.siteButton.frame, address=shell.address.frame;
        for (NSUInteger i=0;i<shell.suggestions.count;i++) {
            NSRect frame=[row(i) convertRect:row(i).bounds toView:shell];
            assert(fabs(NSMinX(frame)+row(i).iconCenter-NSMidX(chip))<=1 || shell.siteChipLabeled);
            assert(fabs(NSMinX(frame)+row(i).textLeft-(NSMinX(address)+2))<=0.5);
            assert(NSHeight(frame)==40 && NSContainsRect(shell.bounds,frame));
        }
        assert([shell viewWithTag:31].hidden);
        save(shell,[NSString stringWithFormat:@"address-suggestions-%@.png",tag]);
        retype(@"exam"); assert(editor().showsCompletion);
        save(shell,[NSString stringWithFormat:@"address-inline-%@.png",tag]);
        [shell.addressDrafts removeAllObjects]; blur(); [shell.addressDrafts removeAllObjects];

        // The new tab page.
        show(@"1",@"about:blank",nil);
        NSUserDefaults *defaults=[[NSUserDefaults alloc] initWithSuiteName:NSUUID.UUID.UUIDString];
        NewTabView *page=[[NewTabView alloc] initWithFrame:shell.content.bounds shortcutDefaults:defaults];
        [shell.content addSubview:page]; [shell layoutSubtreeIfNeeded]; [page layoutSubtreeIfNeeded];
        CGFloat expected=size.intValue==440 ? 337 : size.intValue==640 ? 449 : 746;
        assert(NSWidth(page.searchRect)==expected && fabs(NSMidX(page.searchRect)-NSMidX(page.bounds))<=0.5);
        NSTextField *field=[page viewWithTag:1];
        assert([field.placeholderAttributedString.string isEqual:@"Search Google or type a URL"]);
        assert(field.placeholderAttributedString.size.width<=NSWidth(field.frame)-4);
        assert([shell viewWithTag:31].hidden);
        // Gmail, YouTube, Maps, Drive and Add shortcut: one centred row when it fits.
        NSArray<NSView *> *tiles=page.shortcutDocument.subviews;
        assert(tiles.count==5 && ((ShortcutTile *)tiles.lastObject).addTile && !page.shortcutScroll.hidden);
        if (size.intValue>=640) for (NSView *tile in tiles) assert(NSMinY(tile.frame)==0);
        NSRect line=NSZeroRect;
        for (NSView *tile in tiles) if (NSMinY(tile.frame)==0) line=NSUnionRect(line,[tile convertRect:tile.bounds toView:page]);
        assert(fabs(NSMidX(line)-NSMidX(page.bounds))<=0.5 && NSMaxY(line)<=NSMinY(page.searchRect));
        save(shell,[NSString stringWithFormat:@"new-tab-%@.png",tag]);
        [page removeFromSuperview];
    }
}

int main(void) {
 alarm(60);
 @autoreleasepool {
    [NSApplication sharedApplication];
    sent=[NSMutableArray array]; ShellSetCommandSink(record);
    checkDisplay();
    checkCompletionRules();
    window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    shell=[[ShellView alloc] initWithFrame:window.contentView.bounds]; window.contentView=shell;
    show(@"1",@"https://example.org/",nil);
    [window makeKeyAndOrderFront:nil];
    checkField(); checkInline(); checkUndo(); checkStar();
    checkRows(); checkSizes();
    ShellSetCommandSink(NULL);
    puts("address display, suggestions, new tab page and bookmarks bar passed");
 }
 return 0;
}
