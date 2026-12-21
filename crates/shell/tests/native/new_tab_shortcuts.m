// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/new_tab_shortcuts.m -o /tmp/new-tab-shortcuts
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
static NSString *lastNavigation;
static void recordNavigation(const char *line) { lastNavigation=@(line); }
@interface TestNewTab : NewTabView
@property(nonatomic) NSInteger responseIndex;
@property(nonatomic,copy) NSArray *responses;
@property(nonatomic,copy) NSString *testName, *testURL;
@end
@implementation TestNewTab
-(NSModalResponse)runShortcutAlert:(NSAlert *)alert {
    NSView *form=alert.accessoryView;
    for (NSView *v in form.subviews) if ([v isKindOfClass:NSTextField.class]) {
        NSTextField *field=(NSTextField *)v;
        if ([field.placeholderString isEqual:@"Name"]) field.stringValue=self.testName ?: @"";
        if ([field.placeholderString isEqual:@"Website URL"]) field.stringValue=self.testURL ?: @"";
    }
    return [self.responses[self.responseIndex++] integerValue];
}
@end
int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    NSString *suite=[@"shell-shortcut-test-" stringByAppendingString:NSUUID.UUID.UUIDString];
    NSUserDefaults *defaults=[[NSUserDefaults alloc] initWithSuiteName:suite];
    [defaults removePersistentDomainForName:suite];
    NSArray *initial=@[@{@"name":@"Sample",@"url":@"https://example.org"}];
    [defaults setObject:initial forKey:@"ShellNewTabShortcuts"];
    TestNewTab *page=[[TestNewTab alloc] initWithFrame:NSMakeRect(0,0,440,600) shortcutDefaults:defaults];
    [page layout];
    assert([[page shortcutItems] isEqual:initial]);
    ShortcutTile *tile=(ShortcutTile *)page.shortcutDocument.subviews[0];
    assert(tile.menuButton && [tile.accessibilityLabel isEqual:@"Sample"]);
    NSMenu *menu=[page shortcutMenuForIndex:0];
    assert(menu.numberOfItems==2 && menu.itemArray[0].action==@selector(editShortcut:) && menu.itemArray[1].action==@selector(removeShortcut:));
    page.responses=@[@(NSAlertSecondButtonReturn)];
    [page editShortcut:menu.itemArray[0]];
    assert([[page shortcutItems] isEqual:initial]);
    page.responseIndex=0; page.testName=@"Updated"; page.testURL=@"example.com/path";
    page.responses=@[@(NSAlertFirstButtonReturn)];
    [page editShortcut:menu.itemArray[0]];
    assert([[page shortcutItems][0][@"url"] isEqual:@"https://example.com/path"]);
    menu=[page shortcutMenuForIndex:0];
    [menu performActionForItemAtIndex:1];
    assert(![page shortcutItems].count && page.removedShortcut);
    [page undoShortcutRemoval:nil];
    assert([page shortcutItems].count==1 && !page.removedShortcut);
    NSArray *before=[page shortcutItems];
    page.responseIndex=0; page.testURL=@"javascript://bad";
    page.responses=@[@(NSAlertFirstButtonReturn),@(NSAlertSecondButtonReturn)];
    [page addShortcut:nil];
    assert([[page shortcutItems] isEqual:before] && page.responseIndex==2);
    page.responseIndex=0; page.testName=@"New"; page.testURL=@"https://example.net";
    page.responses=@[@(NSAlertFirstButtonReturn)];
    [page addShortcut:nil];
    assert([page shortcutItems].count==2);
    NSWindow *host=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,800,700)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    ShellView *shell=[[ShellView alloc] initWithFrame:host.contentView.bounds];
    host.contentView=shell;
    [shell apply:@[@"S",@"1",@"1",@"1|4e657720546162|61626f75743a626c616e6b||"]];
    [shell.content addSubview:page];
    ShellSetCommandSink(recordNavigation);
    [(ShortcutTile *)page.shortcutDocument.subviews[1] performClick:nil];
    assert([lastNavigation hasPrefix:@"nav\t1\t1\t"] && [lastNavigation hasSuffix:encode(@"https://example.net")]);
    NSWindow *otherWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,800,700)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    ShellView *otherShell=[[ShellView alloc] initWithFrame:otherWindow.contentView.bounds];
    otherWindow.contentView=otherShell;
    [otherShell apply:@[@"S",@"2",@"2",@"2|4e657720546162|61626f75743a626c616e6b||"]];
    TestNewTab *other=[[TestNewTab alloc] initWithFrame:otherShell.content.bounds shortcutDefaults:defaults];
    [otherShell.content addSubview:other];
    [other layout];
    ShortcutTile *staleTile=(ShortcutTile *)other.shortcutDocument.subviews[0];
    NSMenu *staleMenu=[other shortcutMenuForIndex:0];
    menu=[page shortcutMenuForIndex:0];
    [menu performActionForItemAtIndex:1];
    assert([other shortcutItems].count==1);
    assert(![other currentTile:staleTile]);
    lastNavigation=nil;
    [other openShortcut:staleTile];
    [other removeShortcut:staleMenu.itemArray[1]];
    [other editShortcut:staleMenu.itemArray[0]];
    assert(!lastNavigation && [other shortcutItems].count==1);
    [page undoShortcutRemoval:nil];
    assert([other shortcutItems].count==2);
    menu=[page shortcutMenuForIndex:0];
    [menu performActionForItemAtIndex:1];
    assert(page.removedShortcut);
    NSMutableArray *changed=[other shortcutItems];
    [changed addObject:@{@"name":@"Elsewhere",@"url":@"https://example.edu"}];
    [other saveShortcuts:changed];
    assert(!page.removedShortcut);
    [page undoShortcutRemoval:nil];
    assert([page shortcutItems].count==2);
    ShellSetCommandSink(NULL);

    if (getenv("SHELL_PREVIEW_DIR")) {
        [defaults setObject:@[
            @{@"name":@"Research",@"url":@"https://example.org"},
            @{@"name":@"Design notes",@"url":@"https://example.com"},
            @{@"name":@"Reading list",@"url":@"https://example.net"}
        ] forKey:@"ShellNewTabShortcuts"];
        for (NSNumber *width in @[@1470,@440]) {
            NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,width.doubleValue,850)
                styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable
                backing:NSBackingStoreBuffered defer:NO];
            ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds];
            window.contentView=shell;
            [shell apply:@[@"S",@"1",@"1",@"1|4e657720546162|61626f75743a626c616e6b||"]];
            NewTabView *preview=[[NewTabView alloc] initWithFrame:shell.content.bounds shortcutDefaults:defaults];
            preview.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
            [shell.content addSubview:preview]; [shell layoutSubtreeIfNeeded]; [preview layoutSubtreeIfNeeded];
            NSBitmapImageRep *bitmap=[shell bitmapImageRepForCachingDisplayInRect:shell.bounds];
            [shell cacheDisplayInRect:shell.bounds toBitmapImageRep:bitmap];
            NSString *file=[NSString stringWithFormat:@"new-tab-shortcuts-%@.png",width];
            [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:[@(getenv("SHELL_PREVIEW_DIR")) stringByAppendingPathComponent:file] atomically:YES];
        }
    }
    for (NSUInteger i=0;i<20;i++) {
        NSMutableArray *many=[page shortcutItems];
        [many addObject:@{@"name":@"Long shortcut name",@"url":@"https://example.org"}];
        [page saveShortcuts:many];
    }
    for (NSNumber *width in @[@320,@440,@1470]) {
        [page setFrameSize:NSMakeSize(width.doubleValue,730)]; [page layout];
        assert(NSContainsRect(page.bounds,page.shortcutScroll.frame));
        NSArray *tiles=page.shortcutDocument.subviews;
        for (NSUInteger i=0;i<tiles.count;i++) {
            NSView *v=tiles[i];
            assert(NSContainsRect(page.shortcutDocument.bounds,v.frame));
            for (NSUInteger j=0;j<i;j++) assert(!NSIntersectsRect(v.frame,[tiles[j] frame]));
        }
    }
    [defaults removePersistentDomainForName:suite];
 }
 return 0;
}
