// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/layout.m -o /tmp/shell-layout
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>

static NSString *lastCommand;
static void recordCommand(const char *line) { lastCommand=@(line); }

// Capture fullscreen requests without changing the desktop.
@interface RecordingWindow : NSWindow
@property(nonatomic) NSUInteger fullscreenRequests;
@end
@implementation RecordingWindow
-(void)toggleFullScreen:(id)sender { self.fullscreenRequests++; }
@end

// Render the full hierarchy together. Clipping each child separately masks
// a page painting over its siblings during a full-window redraw.
static void checkToolbar(void) {
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760)
       styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
       backing:NSBackingStoreBuffered defer:NO];
    ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds];
    window.contentView=shell;
    [shell apply:@[@"S",@"1",@"1",@"1|4e657720546162|61626f75743a626c616e6b||"]];
    [shell layoutSubtreeIfNeeded];
    NSView *page=ShellCreateNewTabView();
    page.frame=shell.content.bounds;
    page.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    [shell.content addSubview:page];
    [window makeFirstResponder:shell.address];
    [shell layoutSubtreeIfNeeded];
    NSBitmapImageRep *image=[shell bitmapImageRepForCachingDisplayInRect:shell.bounds];
    [shell cacheDisplayInRect:shell.bounds toBitmapImageRep:image];
    CGFloat scale=image.pixelsWide/NSWidth(shell.bounds);
    // Sample empty strip space, the address pill and the page below it.
    CGFloat strip=[[image colorAtX:400*scale y:20*scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent;
    CGFloat bar=[[image colorAtX:400*scale y:60*scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent;
    CGFloat background=[[image colorAtX:400*scale y:130*scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent;
    assert(strip < bar && bar < background);
    // Inside the flared base but outside the rounded upper corner.
    CGFloat upper=[[image colorAtX:132*scale y:8*scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent;
    CGFloat lower=[[image colorAtX:132*scale y:39*scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent;
    assert(lower>upper);
    assert(fabs(NSMidY(shell.address.frame)-NSMidY(shell.siteButton.frame))<=0.5);
    assert([shell.siteButton.title isEqual:@"G"]);
    __block NSUInteger clicks=0;
    shell.showSiteInfo=^(ShellView *sender) { clicks++; };
    [shell.siteButton performClick:nil];
    [shell apply:@[@"S",@"1",@"1", [NSString stringWithFormat:@"1|%@|%@||",encode(@"Example"),encode(@"https://example.org/")]]];
    assert(shell.siteButton.image && !shell.siteButton.title.length);
    [shell.siteButton performClick:nil];
    assert(clicks==2);
    for (NSButton *button in shell.fullscreenButtons) assert(button.hidden);
    [shell apply:@[@"S",@"1",@"1",[NSString stringWithFormat:@"1|%@|%@|%@|%@|10|0",
        encode(@"Source"),encode(@"https://github.com/"),encode(@"Work"),encode(@"blue")]]];
    TabButton *member=(TabButton *)shell.strip.subviews.lastObject;
    assert([member isKindOfClass:TabButton.class] && [member.gid isEqual:@"10"]);
    assert(member.groupColor && member.siteImage);
    assert(NSMinX(member.frame)>=NSMaxX(shell.strip.subviews.firstObject.frame));

    ShellSetCommandSink(recordCommand);
    NSArray *destinations=@[@"https://mail.google.com",@"https://www.youtube.com",
                            @"https://maps.google.com",@"https://drive.google.com"];
    [page layoutSubtreeIfNeeded];
    for (NSUInteger i=0;i<destinations.count;i++) {
        ShortcutTile *link=(ShortcutTile *)[page viewWithTag:100+i];
        assert(link.icon && !link.hidden && link.shortcutName.length);
        assert(NSContainsRect(page.bounds,[link convertRect:link.bounds toView:page]));
        [link performClick:nil];
        NSString *expected=[@"nav\t1\t1\t" stringByAppendingString:encode(destinations[i])];
        assert([lastCommand isEqual:expected]);
    }
    [shell apply:@[@"S",@"1",@"1",@"1|41||41|626c7565|10|0",
        @"2|42||41|726564|11|1",@"3|43||41|726564|11|1"]];
    NSButton *anchor=(NSButton *)[shell viewWithTag:35];
    [anchor performClick:nil];
    ToolbarDropdown *dropdown=shell.dropdown;
    assert(dropdown.rows.count==3);
    assert(NSContainsRect(shell.bounds,dropdown.frame));
    DropdownRow *create=dropdown.rows.firstObject;
    NSDictionary *style=@{NSFontAttributeName:[NSFont systemFontOfSize:13]};
    assert([create.title sizeWithAttributes:style].width+ceil([create.shortcut sizeWithAttributes:style].width)+77<=NSWidth(create.bounds));
    [dropdown.rows.lastObject performClick:nil];
    assert(dropdown.rows.count==3);
    [dropdown.rows.lastObject performClick:nil];
    assert([lastCommand isEqual:@"select\t1\t3"] && !shell.dropdown);
    [anchor performClick:nil];
    [shell.dropdown.rows.firstObject performClick:nil];
    assert([lastCommand isEqual:@"groupnew\t1\t1\t\t626c7565"] && !shell.dropdown);
    NSButton *more=(NSButton *)[shell viewWithTag:30];
    [more performClick:nil];
    assert(NSContainsRect(shell.bounds,shell.dropdown.frame));
    NSMutableArray *many=[NSMutableArray array];
    for (int i=0;i<30;i++) [many addObject:@{@"title":@"Test bookmark"}];
    shell.bookmarkNodes=many;
    [shell layoutSubtreeIfNeeded];
    NSView *overflow=[shell viewWithTag:34];
    assert(overflow);
    NSPoint point=NSMakePoint(NSMidX(overflow.frame),NSMidY(overflow.frame));
    NSView *hit=[shell hitTest:[shell convertPoint:point toView:shell.superview]];
    assert(hit && [hit isDescendantOf:shell.dropdown]);
    [shell.dropdown.rows.firstObject performClick:nil];
    assert([lastCommand isEqual:@"new\t1"] && !shell.dropdown);
    NSMenu *groups=shell.tabGroupsMenu;
    assert(groups.numberOfItems==4);
    NSMenu *collapsed=groups.itemArray.lastObject.submenu;
    assert(collapsed.numberOfItems==2);
    [collapsed performActionForItemAtIndex:1];
    assert([lastCommand isEqual:@"select\t1\t3"]);
    [groups performActionForItemAtIndex:0];
    assert([lastCommand isEqual:@"groupnew\t1\t1\t\t626c7565"]);
    [anchor performClick:nil];
    assert(shell.dropdown);
    [shell apply:@[@"S",@"1",@"1",@"1|41|||||0"]];
    assert(!shell.dropdown);
    ShellSetCommandSink(NULL);
}

// Website identity is deliberately unknown to the shell in every case.
// These synthetic scenarios exercise identical fallback behavior without
// opening Google or accessing a WebKit data store.
static void checkGoogleActions(void) {
    NSArray *urls=@[@"https://accounts.google.com/AccountChooser",@"https://www.google.com",
        @"https://maps.google.com",@"https://www.youtube.com",@"https://mail.google.com",
        @"https://drive.google.com",@"https://calendar.google.com",
        @"https://photos.google.com",@"https://docs.google.com"];
    for (NSNumber *width in @[@440,@1470]) {
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,width.doubleValue,730)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds];
        window.contentView=shell;
        [shell apply:@[@"S",@"1",@"1",@"1|41|61626f75743a626c616e6b||",@"2|42|61626f75743a626c616e6b||"]];
        NewTabView *page=[[NewTabView alloc] initWithFrame:shell.content.bounds];
        [shell.content addSubview:page];
        [page layout];
        ShellSetCommandSink(recordCommand);
        // Website identity is unobservable. Exercise the generic fallback
        // once for each selected tab.
        for (NSString *tab in @[@"1",@"2"]) {
            [shell apply:@[@"S",@"1",tab,@"1|41|61626f75743a626c616e6b||",@"2|42|61626f75743a626c616e6b||"]];
            NSButton *account=(NSButton *)[page viewWithTag:7];
            assert(account.image && [account.accessibilityLabel isEqual:@"Google Account"]);
            lastCommand=nil;
            [account performClick:nil];
            NSString *(^expected)(NSString *)=^NSString *(NSString *url) {
                return [NSString stringWithFormat:@"nav\t1\t%@\t%@",tab,encode(url)];
            };
            assert([lastCommand isEqual:expected(urls[0])]);
            NSMenu *menu=[page googleServicesMenu];
            assert(menu.numberOfItems==urls.count);
            for (NSUInteger index=0;index<urls.count;index++) {
                lastCommand=nil;
                [menu performActionForItemAtIndex:index];
                assert([lastCommand isEqual:expected(urls[index])]);
            }
        }
        ShellSetCommandSink(NULL);
    }
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{@"ShellNewTabShortcuts":@[]} forName:NSArgumentDomain];
        assert(siteIcon([NSURL URLWithString:@"https://github.com"]) != nil);
        assert(siteIcon([NSURL URLWithString:@"https://www.google.com/"]) != nil);
        assert(siteIcon([NSURL URLWithString:@"https:/missing-host"]) == nil);
        assert(siteIcon([NSURL URLWithString:@"https://www.youtube.com/watch?v=sample"]) != nil);
        assert(siteIcon([NSURL URLWithString:@"https://github.com.example.org"]) == nil);
        assert(siteIcon([NSURL URLWithString:@"http://github.com"]) == nil);
        for (NSNumber *width in @[@440,@1470]) {
            ShellView *shell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,width.doubleValue,850)];
            [shell layout];
            [shell apply:@[@"S",@"1",@"1",[NSString stringWithFormat:@"1|%@|%@||",encode(@"Example"),encode(@"https://example.org/")]]];
            [shell layout];
            NSView *star=[shell viewWithTag:31];
            assert(star && !star.hidden && !NSIntersectsRect(star.frame,shell.address.frame));
            assert(NSContainsRect(shell.addressPill,star.frame));
            assert(NSMinX([shell viewWithTag:33].frame)-NSMaxX(shell.addressPill)>=10);
            NSButton *groups=(NSButton *)[shell viewWithTag:35];
            assert(groups.image && groups.action==@selector(showGroups:) && NSMaxX(groups.frame)<43);
            assert(bookmarkFolderIcon().size.width>=16+8);
            assert(NSContainsRect(shell.addressPill,shell.address.frame));
            NSMutableArray *bookmarks=[NSMutableArray array];
            for (NSUInteger i=0;i<20;i++) [bookmarks addObject:@{@"title":[NSString stringWithFormat:@"Folder %lu",(unsigned long)i],@"children":@[]}];
            shell.bookmarkNodes=bookmarks;
            BookmarkButton *overflow=(BookmarkButton *)[shell viewWithTag:34];
            assert(overflow && [overflow.payload count]>0);
            NSMenu *remaining=[shell bookmarkMenu:overflow.payload];
            assert(remaining.numberOfItems==[overflow.payload count] && remaining.itemArray.firstObject.submenu);
            shell.address.stringValue=@"https://example.org/a/very/long/path?query=abcdefghijklmnopqrstuvwxyz0123456789";
            assert(shell.address.stringValue.length > 60);
            for (NSString *url in @[@"https://example.org@actual.example/path/actual.example",
                                     @"https://actual.example@actual.example/path",
                                     @"https://https.example/path/https.example"]) {
                shell.address.stringValue=url;
                [shell styleAddress];
                assert([shell.address.stringValue isEqual:url]);
                NSURLComponents *parts=[NSURLComponents componentsWithString:url];
                NSRange host=parts.rangeOfHost;
                NSColor *color=[shell.address.attributedStringValue attribute:NSForegroundColorAttributeName atIndex:host.location effectiveRange:NULL];
                assert([color isEqual:ThemeColor(ThemeOmniboxText)]);
                NSColor *scheme=[shell.address.attributedStringValue attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
                assert(![scheme isEqual:ThemeColor(ThemeOmniboxText)]);
            }
            shell.address.stringValue=@"about:blank";
            [shell styleAddress];
            NSColor *reset=[shell.address.attributedStringValue attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
            assert([reset isEqual:ThemeColor(ThemeOmniboxText)]);
            assert(shell.address.placeholderAttributedString.length>0);
            NSColor *hintColor=[shell.address.placeholderAttributedString attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
            assert(hintColor != nil);
            if (width.doubleValue==440) assert([shell.address.placeholderAttributedString.string isEqual:@"Search or type"]);
        }
        {
            NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,800,500) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
            ShellView *shell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,800,500)];
            window.contentView=shell; [shell layout];
            [shell apply:@[@"S",@"1",@"1",@"1|41|68747470733a2f2f6578616d706c652e6f7267||"]];
            [window makeFirstResponder:shell.address];
            NSTextView *editor=(NSTextView *)shell.address.currentEditor;
            assert(editor);
            editor.string=@"unfinished draft";
            [shell apply:@[@"S",@"1",@"1",@"1|41|68747470733a2f2f6578616d706c652e6f7267||"]];
            assert([editor.string isEqual:@"unfinished draft"]);
            [window makeFirstResponder:nil];
            shell.address.stringValue=@"about:blank"; [shell styleAddress];
            assert([shell.address.stringValue isEqual:@"about:blank"]);
        }
        // Google owns account selection in the shared browsing session. With
        // no supported identity signal, signed-out, unknown and multiple-
        // account sessions all use the same chooser and generic icon.
        for (NSNumber *width in @[@440,@1470]) {
            NewTabView *page=[[NewTabView alloc] initWithFrame:NSMakeRect(0,0,width.doubleValue,730)];
            [page layout];
            NSButton *gmail=(NSButton *)[page viewWithTag:3];
            NSButton *images=(NSButton *)[page viewWithTag:4];
            NSButton *apps=(NSButton *)[page viewWithTag:6];
            NSButton *account=(NSButton *)[page viewWithTag:7];
            assert(apps.image && account.image && !apps.hidden && !account.hidden);
            assert(NSContainsRect(page.bounds,account.frame));
            assert(NSMaxX(gmail.frame)<=NSMinX(images.frame));
            assert(NSMaxX(images.frame)<=NSMinX(apps.frame));
            assert(NSMaxX(apps.frame)<=NSMinX(account.frame));
            assert(account.action==@selector(googleAccount:) && apps.action==@selector(googleApps:));
            NSMenu *menu=[page googleServicesMenu];
            assert(menu.numberOfItems>=8);
            assert([menu.itemArray.firstObject.representedObject isEqual:@"https://accounts.google.com/AccountChooser"]);
            for (NSMenuItem *item in menu.itemArray) {
                NSURL *url=[NSURL URLWithString:item.representedObject];
                assert([url.scheme isEqual:@"https"]);
            }
            if (getenv("SHELL_PREVIEW_DIR")) {
                [page layoutSubtreeIfNeeded];
                NSBitmapImageRep *bitmap=[page bitmapImageRepForCachingDisplayInRect:page.bounds];
                [page cacheDisplayInRect:page.bounds toBitmapImageRep:bitmap];
                NSString *path=[@(getenv("SHELL_PREVIEW_DIR")) stringByAppendingPathComponent:[NSString stringWithFormat:@"google-%@.png",width]];
                [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
            }
        }
        {
            ShellView *shell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,1100,760)];
            NSButton *back=(NSButton *)[shell viewWithTag:21];
            NSButton *forward=(NSButton *)[shell viewWithTag:22];
            NSButton *reload=(NSButton *)[shell viewWithTag:23];
            assert(!back.enabled && !forward.enabled && !reload.enabled);
            [shell setNavigationBack:YES forward:NO loading:YES reload:YES];
            assert(back.enabled && !forward.enabled && reload.enabled);
            assert([reload.toolTip isEqual:@"Stop loading"]);
            __block BOOL stopped=NO;
            shell.stopNavigation=^{ stopped=YES; };
            [shell pageControl:reload]; assert(stopped);
            [shell setNavigationBack:NO forward:YES loading:NO reload:YES];
            assert(!back.enabled && forward.enabled && [reload.toolTip isEqual:@"Reload"]);
            [shell setNavigationBack:NO forward:NO loading:NO reload:NO];
            assert(!back.enabled && !forward.enabled && !reload.enabled);
        }
        assert([hoverTitle(@"/Users/test/private.pdf",@"Local document",nil) isEqual:@"Local document"]);
        assert([hoverTitle(@"https://example.test/private?q=secret",@"example.test",nil) isEqual:@"example.test"]);
        assert([hoverTitle(@"Research notes",@"example.test",nil) isEqual:@"Research notes"]);
        assert([hoverTitle(@"Report — /Users/name/private.pdf",@"Local document",@"private.pdf") isEqual:@"private.pdf"]);
        assert([hoverTitle(@"Report — /Users/name/private.pdf",@"example.test",nil) isEqual:@"example.test"]);
        assert([hoverTitle(@"Report https://user:password@example.test/path?q=secret",@"example.test",nil) isEqual:@"example.test"]);
        assert([hoverTitle(@"Report — example.test?token=secret",@"example.test",nil) isEqual:@"example.test"]);
        assert([hoverTitle(@"Report C:\\Users\\name\\file.pdf",@"example.test",nil) isEqual:@"example.test"]);
        ShellView *hoverShell=[[ShellView alloc] initWithFrame:NSMakeRect(0,0,440,300)];
        [hoverShell dismissHover];
        assert(!hoverShell.hoverPanel);
        TabButton *tab=[[TabButton alloc] initWithFrame:NSMakeRect(0,0,30,34)];
        tab.hovered=YES;
        assert(NSIsEmptyRect(tab.closeRect));
        [tab setFrameSize:NSMakeSize(232,34)];
        assert(NSPointInRect(NSMakePoint(210,17),tab.closeRect));
        // Inactive tabs keep the close button without hover, like Chrome.
        tab.hovered=NO;
        assert(NSPointInRect(NSMakePoint(210,17),tab.closeRect));

        // Supply one shortcut in memory without changing the user's defaults.
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{
            @"ShellNewTabShortcuts":@[@{@"name":@"Sample",@"url":@"https://example.org"}]
        } forName:NSArgumentDomain];
        {
            RecordingWindow *window=[[RecordingWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,700) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
            ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds];
            window.contentView=shell;
            ShellSetCommandSink(recordCommand);
            NSArray *snapshot=@[@"S",@"1",@"1",@"1|41|61||",@"2|42|62||",@"3|43|63||"];
            [shell apply:snapshot];
            NSEvent *(^keyEvent)(NSEventModifierFlags)=^NSEvent *(NSEventModifierFlags flags) {
                return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:window.windowNumber context:nil characters:@"\t" charactersIgnoringModifiers:@"\t" isARepeat:NO keyCode:48];
            };
            NSArray *forward=@[@"2",@"3",@"1"], *backward=@[@"3",@"2",@"1"];
            for (NSString *next in forward) {
                assert([shell key:keyEvent(NSEventModifierFlagControl)]);
                assert([lastCommand isEqual:[@"select\t1\t" stringByAppendingString:next]]);
                NSMutableArray *state=[snapshot mutableCopy]; state[2]=next; [shell apply:state];
            }
            for (NSString *next in backward) {
                assert([shell key:keyEvent(NSEventModifierFlagControl|NSEventModifierFlagShift)]);
                assert([lastCommand isEqual:[@"select\t1\t" stringByAppendingString:next]]);
                NSMutableArray *state=[snapshot mutableCopy]; state[2]=next; [shell apply:state];
            }
            NSEvent *fnF=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                modifierFlags:NSEventModifierFlagFunction timestamp:0 windowNumber:window.windowNumber
                context:nil characters:@"f" charactersIgnoringModifiers:@"f" isARepeat:NO keyCode:3];
            assert([shell key:fnF] && window.fullscreenRequests==1);
            NSEvent *commandF=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:window.windowNumber
                context:nil characters:@"f" charactersIgnoringModifiers:@"f" isARepeat:NO keyCode:3];
            assert([shell key:commandF] && window.fullscreenRequests==1);
            assert(shell.findBar.superview==shell && shell.findField);
            NSMutableArray *otherTab=[snapshot mutableCopy];
            otherTab[2]=@"2";
            [shell apply:otherTab];
            assert(!shell.findBar && !shell.findField);
            [shell apply:snapshot];
            shell.recentPages=@[@{@"title":@"Example research",@"url":@"https://example.org/research"}];
            shell.bookmarkNodes=@[@{@"title":@"Research notes",@"url":@"https://example.org/notes"}];
            [window makeFirstResponder:shell.address];
            shell.address.stringValue=@"research";
            [shell updateSuggestions];
            assert(shell.suggestions.count==3);
            assert(NSContainsRect(shell.bounds,shell.suggestionPanel.frame));
            assert(NSMaxY(shell.suggestionPanel.frame)<NSMinY(shell.addressPill));
            assert([shell control:shell.address textView:(NSTextView *)shell.address.currentEditor doCommandBySelector:@selector(moveDown:)]);
            assert(shell.suggestionIndex==1);
            assert([shell control:shell.address textView:(NSTextView *)shell.address.currentEditor doCommandBySelector:@selector(insertNewline:)]);
            assert([lastCommand hasPrefix:@"nav\t1\t1\t"]);
            assert([lastCommand hasSuffix:encode(@"https://example.org/research")]);
            [window makeFirstResponder:shell.address];
            shell.address.stringValue=@"research";
            [shell updateSuggestions];
            NSButton *bookmark=(NSButton *)shell.suggestionPanel.subviews[2];
            NSPoint point=NSMakePoint(NSMidX(bookmark.frame),NSMidY(bookmark.frame));
            assert([shell.suggestionPanel hitTest:[shell convertPoint:point fromView:shell.suggestionPanel]]==bookmark);
            [bookmark performClick:nil];
            assert([lastCommand hasSuffix:encode(@"https://example.org/notes")]);
            assert(!shell.suggestionPanel);
            [window makeFirstResponder:shell.address];
            shell.address.stringValue=@"research";
            [shell updateSuggestions];
            assert([shell control:shell.address textView:(NSTextView *)shell.address.currentEditor doCommandBySelector:@selector(cancelOperation:)]);
            assert(!shell.suggestionPanel);
            [shell updateSuggestions];
            if (getenv("SHELL_PREVIEW_DIR")) {
                [shell layoutSubtreeIfNeeded];
                NSBitmapImageRep *bitmap=[shell bitmapImageRepForCachingDisplayInRect:shell.bounds];
                [shell cacheDisplayInRect:shell.bounds toBitmapImageRep:bitmap];
                NSString *path=[@(getenv("SHELL_PREVIEW_DIR")) stringByAppendingPathComponent:@"address-suggestions.png"];
                [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
            }
            ShellSetCommandSink(NULL);
        }
        checkToolbar();
        checkGoogleActions();
        NewTabView *page=[[NewTabView alloc] initWithFrame:NSMakeRect(0,0,640,300)];
        for (NSNumber *height in @[@160,@300,@359,@360,@480,@730]) {
            [page setFrameSize:NSMakeSize(640,height.doubleValue)];
            [page layout];
            assert(NSContainsRect(page.bounds,page.searchRect));
            NSView *field=[page viewWithTag:1];
            assert(field && !field.hidden && NSContainsRect(page.searchRect,field.frame));
            for (NSView *v in page.subviews) {
                if (!v.hidden) assert(NSContainsRect(page.bounds,v.frame));
            }
            NSArray *tiles=page.shortcutDocument.subviews;
            assert(tiles.count>=2 && page.shortcutScroll.hidden == (NSMinY(page.searchRect)-NewTabTilesGap<120));
            assert(!NSIsEmptyRect([tiles[0] frame]) && !NSIntersectsRect([tiles[0] frame],[tiles[1] frame]));
        }
    }
    return 0;
}
