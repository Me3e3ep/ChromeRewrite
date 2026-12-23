// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/library.m -o /tmp/shell-library
// Set SHELL_PREVIEW_DIR to write sanitized previews. All data is synthetic.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>
#import <objc/runtime.h>

@interface LibraryManager (Test)
-(BOOL)move:(NSNumber *)dragged into:(id)parent index:(NSInteger)index;
-(void)deleteSelection:(id)sender;
-(void)undo:(id)sender;
@end
@interface LibraryHistory (Test)
-(void)deleteSelected:(id)sender;
-(void)deleteSite:(id)sender;
@end
@interface LibraryManager (RowTest)
-(NSString *)askName:(NSString *)title message:(NSString *)message name:(NSString *)name url:(NSString **)url;
@end
@interface LibraryImporter (Test)
-(void)optionsChanged:(id)sender;
-(void)commit:(id)sender;
@end
@interface LibraryClearData (Test)
-(void)clear:(id)sender;
@end
@interface LibraryEditor (Test)
-(void)done:(id)sender;
@end

static NSMutableArray<NSDictionary *> *requests;
static NSArray *tree;
static NSArray *folders;
static BOOL canUndo;
static NSMutableArray<NSDictionary *> *visits;

static NSDictionary *visit(long long i, NSString *title, NSString *url, long long time) {
    return @{@"id":@(i),@"title":title,@"url":url,@"host":[NSURL URLWithString:url].host ?: @"",@"time_us":@(time*1000000)};
}
// Fixed synthetic times on 2025-12-18 and 2025-12-19 UTC.
static void resetVisits(void) {
    visits=[@[visit(41,@"Lecture 7 – Graphs",@"https://course.example.test/lectures/7",1766138400),
              visit(40,@"Example Domain",@"https://www.example.test/",1766134800),
              visit(39,@"Practice problems",@"https://course.example.test/practice",1766131200),
              visit(38,@"",@"https://docs.example.test/guide",1766048400),
              visit(37,@"Reading notes",@"https://notes.example.test/",1766044800)] mutableCopy];
}
static void addOlderVisits(void) {
    // Thursday 11 December and Sunday 2 November.
    [visits addObjectsFromArray:@[visit(36,@"Practice problems",@"https://course.example.test/practice",1765443600),
        visit(35,@"Course mail",@"https://mail.course.example.test/inbox",1765440000),
        visit(34,@"notes.pdf",@"file:///synthetic/notes.pdf",1762070400)]];
}

static NSDictionary *node(long long i, NSString *title, NSString *url) { return @{@"id":@(i),@"title":title,@"url":url}; }
static NSDictionary *folder(long long i, NSString *title, NSArray *children) { return @{@"id":@(i),@"title":title,@"children":children}; }

static NSDictionary *handle(NSDictionary *req) {
    NSString *op=req[@"op"];
    if ([op isEqual:@"tree"]) return @{@"tree":tree,@"folders":folders,@"can_undo":@(canUndo)};
    if ([op isEqual:@"star-tab"]) return @{@"bookmark":@{@"id":@3,@"title":@"Course notes",@"url":@"https://notes.example.test/",@"parent":@1},
        @"created":@NO,@"duplicates":@1,@"folders":folders};
    if ([op isEqual:@"remove"]) { canUndo=YES; return @{@"removed":@{@"title":@"Study",@"count":@4,@"folder":@YES},@"changed":@YES}; }
    if ([op isEqual:@"undo"]) { canUndo=NO; return @{@"restored":@1,@"changed":@YES}; }
    if ([op isEqual:@"history"]) {
        // As the library does: text anywhere in the title or address.
        NSString *query=[req[@"query"] lowercaseString];
        NSMutableArray *out=[NSMutableArray array];
        for (NSDictionary *v in visits) {
            if (out.count>=[req[@"limit"] unsignedIntegerValue]) break;
            if (!query.length || [[v[@"title"] lowercaseString] containsString:query] || [[v[@"url"] lowercaseString] containsString:query]) [out addObject:v];
        }
        return @{@"entries":out};
    }
    if ([op isEqual:@"history-delete"]) {
        NSUInteger before=visits.count;
        [visits filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *v, id b) { return ![req[@"ids"] containsObject:v[@"id"]]; }]];
        return @{@"deleted":@(before-visits.count),@"changed":@YES};
    }
    if ([op hasPrefix:@"history-delete"]) return @{@"deleted":@2,@"changed":@YES};
    if ([op isEqual:@"import-preview"]) return @{@"format":@"html",@"truncated":@NO,@"deleted_imports":@2,@"library_empty":@NO,
        @"counts":@{@"folders":@2,@"bookmarks":@5},@"warnings":@[@{@"message":@"Unsupported bookmark URL",@"count":@1}],
        @"tree":@[@{@"title":@"Bookmarks bar",@"children":@[
            @{@"title":@"Course notes",@"url":@"https://notes.example.test/"},
            @{@"title":@"Week 2",@"children":@[@{@"title":@"Slides",@"url":@"https://course.example.test/slides/2"},
                                                @{@"title":@"Lab sheet",@"url":@"https://course.example.test/lab/2"}]},
            @{@"title":@"Library catalogue",@"url":@"https://library.example.test/"}]},
          @{@"title":@"Example Domain",@"url":@"https://www.example.test/"}],
        @"report":@{@"folders":@2,@"bookmarks":@3,@"duplicates":@2,@"already_imported":@0,@"deleted":@0}};
    if ([op isEqual:@"import-plan"]) {
        BOOL skip=[req[@"skip_duplicates"] boolValue];
        return @{@"report":@{@"folders":@2,@"bookmarks":@(skip ? 3 : 5),@"duplicates":@2,@"already_imported":@0,@"deleted":@0}};
    }
    if ([op isEqual:@"import-commit"]) return @{@"report":@{@"folders":@2,@"bookmarks":@5},@"changed":@YES};
    return @{@"changed":@YES};
}

static bool fakeBridge(const char *json, void *context, LibraryReply reply) {
    NSDictionary *req=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:strlen(json)] options:0 error:nil];
    assert([req isKindOfClass:NSDictionary.class]);
    [requests addObject:req];
    NSData *out=[NSJSONSerialization dataWithJSONObject:handle(req) options:0 error:nil];
    reply(context,[[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding].UTF8String);
    return true;
}

static NSDictionary *last(NSString *op) {
    for (NSDictionary *r in requests.reverseObjectEnumerator) if ([r[@"op"] isEqual:op]) return r;
    return nil;
}

static void snapshot(NSView *view, NSString *name) {
    [view layoutSubtreeIfNeeded];
    [view displayIfNeeded];
    NSBitmapImageRep *rep=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    // The window, not the content view, paints the background behind controls.
    if (view.window) [view.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [NSColor.windowBackgroundColor setFill];
        NSRectFill(view.bounds);
        [NSGraphicsContext restoreGraphicsState];
    }];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    assert(rep.pixelsWide>0);
    const char *dir=getenv("SHELL_PREVIEW_DIR");
    if (!dir) return;
    NSString *path=[@(dir) stringByAppendingPathComponent:name];
    assert([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES]);
}

static NSEvent *mouse(NSEventType type, NSTableView *table, NSInteger row) {
    NSRect r=[table rectOfRow:row];
    return [NSEvent mouseEventWithType:type location:[table convertPoint:NSMakePoint(NSMinX(r)+60,NSMidY(r)) toView:nil]
        modifierFlags:0 timestamp:0 windowNumber:table.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}
static NSMenu *rowMenuAt(NSTableView *table, NSInteger row) { return [table menuForEvent:mouse(NSEventTypeRightMouseDown,table,row)]; }
static NSString *titles(NSMenu *menu) {
    NSMutableArray *out=[NSMutableArray array];
    for (NSMenuItem *item in menu.itemArray) [out addObject:item.separatorItem ? @"-" : item.title];
    return [out componentsJoinedByString:@"|"];
}
static void choose(NSMenu *menu, NSString *title) {
    NSInteger i=[menu indexOfItemWithTitle:title];
    assert(i>=0 && menu.itemArray[i].enabled);
    [menu performActionForItemAtIndex:i];
}
static void arrow(NSTableView *table, unichar key) {
    NSString *s=[NSString stringWithCharacters:&key length:1];
    [table keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagNumericPad|NSEventModifierFlagFunction
        timestamp:0 windowNumber:table.window.windowNumber context:nil characters:s charactersIgnoringModifiers:s isARepeat:NO keyCode:key==NSUpArrowFunctionKey ? 126 : 125]];
}
static void press(NSTableView *table, NSString *key) {
    [table keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
        windowNumber:table.window.windowNumber context:nil characters:key charactersIgnoringModifiers:key isARepeat:NO keyCode:51]];
}
static NSUInteger cellCount(NSView *v) {
    NSUInteger n=[v isKindOfClass:NSTableCellView.class];
    for (NSView *s in v.subviews) n+=cellCount(s);
    return n;
}
static NSString *heading(NSInteger row) {
    assert([history tableView:history.table isGroupRow:row] && ![history entryAtRow:row]);
    return ((NSTableCellView *)[history tableView:history.table viewForTableColumn:nil row:row]).textField.stringValue;
}
static NSString *cellText(NSString *column, NSInteger row) {
    return ((NSTableCellView *)[history tableView:history.table viewForTableColumn:[history.table tableColumnWithIdentifier:column] row:row]).textField.stringValue;
}
static NSArray *shownIDs(void) { return [history.entries valueForKey:@"id"]; }
static void pickRows(NSArray<NSNumber *> *rows) {
    NSMutableIndexSet *set=[NSMutableIndexSet indexSet];
    for (NSNumber *r in rows) [set addIndex:r.unsignedIntegerValue];
    [history.table selectRowIndexes:set byExtendingSelection:NO];
}
// Previews never reveal the machine's time zone.
static void fixDates(void) {
    history.dates.timeZone=[NSTimeZone timeZoneWithAbbreviation:@"UTC"];
    history.dates.locale=[NSLocale localeWithLocaleIdentifier:@"en_US"];
    history.now=[NSDate dateWithTimeIntervalSince1970:1766145600];   // Friday 19 December 2025, noon
}
static void checkLook(NSView *view, BOOL dark) {
    NSString *look=[view.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]];
    assert([look isEqual:NSAppearanceNameDarkAqua]==dark);
}

static void checkHistory(BOOL dark) {
    resetVisits(); addOlderVisits();
    NSMutableArray *forgotten=[NSMutableArray array], *opened=[NSMutableArray array];
    LibrarySetHistoryCleared(^(NSString *site) { [forgotten addObject:site ?: NSNull.null]; });
    LibrarySetOpener(^(NSString *url) { [opened addObject:url]; });
    NSWindow *window=LibraryShowHistory();
    NSTableView *table=history.table;
    fixDates(); [history reload];
    checkLook(window.contentView,dark);

    // A heading before each day. Rows show only the time.
    assert(table.numberOfRows==12);
    assert([heading(0) isEqual:@"Today - Friday, December 19, 2025"]);
    assert([heading(4) isEqual:@"Yesterday - Thursday, December 18, 2025"]);
    assert([heading(7) isEqual:@"Thursday, December 11, 2025"]);
    assert([heading(10) isEqual:@"Sunday, November 2, 2025"]);
    NSString *time=[cellText(@"time",1) stringByReplacingOccurrencesOfString:@"\u202f" withString:@" "];
    assert([time isEqual:@"10:00 AM"]);
    assert([cellText(@"title",1) isEqual:@"Lecture 7 – Graphs"] && [cellText(@"host",1) isEqual:@"course.example.test"]);
    assert([cellText(@"title",5) isEqual:@"https://docs.example.test/guide"]);
    // Other languages use the system's words and order.
    history.dates.locale=[NSLocale localeWithLocaleIdentifier:@"fr_FR"];
    [history reload];
    assert([heading(0).lowercaseString hasSuffix:@" - vendredi 19 décembre 2025"] && [heading(0).lowercaseString hasPrefix:@"aujourd"]);
    fixDates(); [history reload];

    // Headings cannot be selected, and the arrow keys pass over them.
    [table selectAll:nil];
    assert(table.selectedRowIndexes.count==8 && ![table.selectedRowIndexes containsIndex:0] && ![table.selectedRowIndexes containsIndex:4]);
    pickRows(@[@3]);
    arrow(table,NSDownArrowFunctionKey);
    assert(table.selectedRow==5);
    arrow(table,NSUpArrowFunctionKey);
    assert(table.selectedRow==3);
    // The selection follows its visits when the rows shift.
    pickRows(@[@3,@5]);
    snapshot(window.contentView,dark ? @"library-history-dark.png" : @"library-history.png");
    [visits insertObject:visit(42,@"New visit",@"https://new.example.test/",1766142000) atIndex:0];
    [history reload];
    assert([table.selectedRowIndexes isEqual:({ NSMutableIndexSet *s=[NSMutableIndexSet indexSetWithIndex:4]; [s addIndex:6]; s; })]);
    [visits removeObjectAtIndex:0];
    [history reload];

    // Row menu. No menu on a heading.
    assert(!rowMenuAt(table,0) && !rowMenuAt(table,4));
    NSMenu *menu=rowMenuAt(table,1);
    assert([titles(menu) isEqual:@"Open in New Tab|Copy Link|-|More from This Site|Remove from History"]);
    assert(table.clickedRow==1);
    choose(menu,@"Open in New Tab");
    assert([opened isEqual:@[@"https://course.example.test/lectures/7"]]);
    choose(rowMenuAt(table,6),@"Copy Link");
    assert([[libraryPasteboard stringForType:NSPasteboardTypeString] isEqual:@"https://notes.example.test/"]);
    assert([titles(rowMenuAt(table,11)) isEqual:@"Open in New Tab|Copy Link|-|Remove from History"]);   // A local file

    // More from This Site shows the site and its subdomains, across days.
    choose(rowMenuAt(table,1),@"More from This Site");
    assert([history.search.stringValue isEqual:@"host:course.example.test"]);
    assert([shownIDs() isEqual:(@[@41,@39,@36,@35])] && table.numberOfRows==6);
    assert(![titles(rowMenuAt(table,1)) containsString:@"More from"]);
    snapshot(window.contentView,dark ? @"library-history-site-dark.png" : @"library-history-site.png");
    // Ordinary search still matches titles and addresses.
    history.search.stringValue=@"practice"; [history controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:nil]];
    assert([shownIDs() isEqual:(@[@39,@36])]);
    assert([last(@"history")[@"query"] isEqual:@"practice"] && [last(@"history")[@"limit"] isEqual:@1000]);
    history.search.stringValue=@""; [history reload];

    // Remove from History takes the clicked visit only, not the selection,
    // even while the list reloads under the open menu.
    pickRows(@[@1,@2,@3]);
    menu=rowMenuAt(table,2);
    [visits insertObject:visit(42,@"New visit",@"https://new.example.test/",1766142000) atIndex:0];
    [history reload];
    [requests removeAllObjects];
    choose(menu,@"Remove from History");
    assert([last(@"history-delete")[@"ids"] isEqual:@[@40]]);
    assert([shownIDs() isEqual:(@[@42,@41,@39,@38,@37,@36,@35,@34])]);
    assert([forgotten isEqual:@[@"www.example.test"]]);
    assert([history.status.stringValue isEqual:@"Deleted 1 visit."]);
    [forgotten removeAllObjects];

    // Delete Selected across headings: 39 (today), 38 (yesterday, alone with
    // 37) and 34 (the only visit of its day, so its heading goes too).
    pickRows(@[@3,@5,@11]);
    [requests removeAllObjects];
    [history deleteSelected:nil];
    assert([last(@"history-delete")[@"ids"] isEqual:(@[@39,@38,@34])]);
    assert([shownIDs() isEqual:(@[@42,@41,@37,@36,@35])] && table.numberOfRows==8);
    assert([heading(3) hasPrefix:@"Yesterday - "] && table.selectedRowIndexes.count==0);
    // course has visits left; docs has none; a file has no site.
    assert([forgotten isEqual:@[@"docs.example.test"]]);
    [forgotten removeAllObjects];
    // A selected heading row, which AppKit allows from code, deletes nothing.
    pickRows(@[@0,@3]);
    [requests removeAllObjects];
    [history deleteSelected:nil];
    assert(!last(@"history-delete"));
    // The Delete key. The last two course visits go, but its subdomain was
    // visited: forgetting the site would reset that one too.
    pickRows(@[@2,@6]);
    press(table,@"\x7f");
    assert([shownIDs() isEqual:(@[@42,@37,@35])] && forgotten.count==0);
    // With the subdomain gone as well, it is forgotten; notes stays.
    pickRows(@[@5]);
    [history deleteSelected:nil];
    assert([forgotten isEqual:@[@"mail.course.example.test"]]);
    [forgotten removeAllObjects];
    // During a search, visits the search hides still count.
    [visits addObject:visit(30,@"Older",@"https://notes.example.test/old",1762000000)];
    history.search.stringValue=@"reading"; [history reload];
    pickRows(@[@1]);
    [history deleteSelected:nil];
    assert(forgotten.count==0 && history.entries.count==0 && [history.status.stringValue isEqual:@"Deleted 1 visit."]);
    // So does one that many newer text matches hide from the first small reply.
    [visits removeAllObjects];
    [visits addObject:visit(200,@"Old notes",@"https://notes.example.test/",1766138400)];
    for (NSInteger i=0;i<60;i++) [visits addObject:visit(199-i,@"About notes.example.test",@"https://other.example.test/",1766138000-i)];
    [visits addObject:visit(100,@"Older",@"https://notes.example.test/old",1762000000)];
    history.search.stringValue=@"old notes"; [history reload];
    pickRows(@[@1]);
    [history deleteSelected:nil];
    assert(forgotten.count==0);
    // Many sites at once: all but those with visits left are forgotten soon after.
    resetVisits(); addOlderVisits();
    history.search.stringValue=@"example.test/"; [history reload];
    [visits addObject:visit(1,@"Kept",@"file:///synthetic/kept",1750000000)];
    [visits addObject:visit(2,@"Kept",@"https://www.example.test",1750000000)];
    [table selectAll:nil];
    assert(table.selectedRowIndexes.count==7);
    [history deleteSelected:nil];
    for (NSDate *end=[NSDate dateWithTimeIntervalSinceNow:5]; forgotten.count<4 && end.timeIntervalSinceNow>0;)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.01,true);
    assert([shownIDs() count]==0 && visits.count==3);
    assert([[forgotten sortedArrayUsingSelector:@selector(compare:)] isEqual:
        (@[@"course.example.test",@"docs.example.test",@"mail.course.example.test",@"notes.example.test"])]);
    [window close];

    // A 25-hour day is one day.
    visits=[@[visit(2,@"Late",@"https://a.example.test/",1762144200),visit(1,@"Early",@"https://a.example.test/",1762057800)] mutableCopy];
    window=LibraryShowHistory();
    fixDates();
    history.dates.timeZone=[NSTimeZone timeZoneWithName:@"America/New_York"];
    [history reload];
    assert(history.days.count==1 && [heading(0) isEqual:@"Sunday, November 2, 2025"]);
    // Midnight moves "Today" without a timer.
    [requests removeAllObjects];
    [NSNotificationCenter.defaultCenter postNotificationName:NSCalendarDayChangedNotification object:nil];
    for (NSDate *end=[NSDate dateWithTimeIntervalSinceNow:5]; !last(@"history") && end.timeIntervalSinceNow>0;)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.01,true);
    assert(last(@"history"));
    [window close];
}

// 10,000 visits keep a screenful of row views.
static void checkManyVisits(void) {
    visits=[NSMutableArray array];
    for (NSInteger i=0;i<10000;i++) [visits addObject:visit(10000-i,@"Synthetic page",[NSString stringWithFormat:@"https://site%ld.example.test/%ld",(long)i%97,(long)i],1766138400-i*600)];
    NSWindow *window=LibraryShowHistory();
    fixDates();
    // The window asks for 1,000. Hand it all of them to check the table itself.
    history.entries=visits; [history groupByDay]; [history.table reloadData];
    assert(history.table.numberOfRows==(NSInteger)(10000+history.days.count) && history.days.count==71);
    for (NSInteger row=0; row<history.table.numberOfRows; row+=97) {
        [history.table scrollRowToVisible:row];
        [window.contentView layoutSubtreeIfNeeded];
        assert(cellCount(history.table)<200);
    }
    [window close];
}

static NSString *askedMessage;
static NSString *renameTo(id self, SEL _cmd, NSString *title, NSString *message, NSString *name, NSString **url) {
    askedMessage=[NSString stringWithFormat:@"%@|%@|%@",message,name,url ? *url : @""];
    if (url) *url=@"https://edited.example.test/";
    return @"Edited";
}
static void checkManager(BOOL dark) {
    NSMutableArray *opened=[NSMutableArray array];
    LibrarySetOpener(^(NSString *url) { [opened addObject:url]; });
    canUndo=NO;
    NSWindow *window=LibraryShowManager();
    NSOutlineView *outline=manager.outline;
    checkLook(window.contentView,dark);
    Method ask=class_getInstanceMethod(LibraryManager.class,@selector(askName:message:name:url:));
    IMP asked=method_setImplementation(ask,(IMP)renameTo);
    // The menu acts on the clicked row and leaves the selection alone.
    [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:6] byExtendingSelection:NO];
    NSMenu *menu=rowMenuAt(outline,2);
    assert([titles(menu) isEqual:@"Open in New Tab|-|Edit…|Copy URL|-|Delete"] && outline.clickedRow==2);
    snapshot(window.contentView,dark ? @"library-bookmark-manager-dark.png" : @"library-bookmark-manager.png");
    choose(menu,@"Open in New Tab");
    assert([opened isEqual:@[@"https://course.example.test/syllabus"]]);
    choose(menu,@"Copy URL");
    assert([[libraryPasteboard stringForType:NSPasteboardTypeString] isEqual:@"https://course.example.test/syllabus"]);
    [requests removeAllObjects];
    choose(menu,@"Edit…");
    assert([askedMessage isEqual:@"Edit bookmark|Syllabus|https://course.example.test/syllabus"]);
    NSDictionary *update=last(@"update");
    assert([update[@"id"] isEqual:@4] && [update[@"title"] isEqual:@"Edited"] && [update[@"url"] isEqual:@"https://edited.example.test/"]);
    assert(outline.selectedRow==6);
    // Delete keeps the Undo button and the Edit menu's undo.
    window.undoManager.groupsByEvent=NO;
    [window.undoManager beginUndoGrouping];
    choose(menu,@"Delete");
    [window.undoManager endUndoGrouping];
    assert([last(@"remove")[@"id"] isEqual:@4] && manager.undoButton.enabled);
    [window.undoManager undo];
    assert(last(@"undo") && !manager.undoButton.enabled);
    // Folders have no address.
    menu=rowMenuAt(outline,0);
    assert([titles(menu) isEqual:@"Rename…|-|Delete"]);
    choose(menu,@"Rename…");
    assert([askedMessage isEqual:@"Edit folder|Study|"] && [last(@"update")[@"id"] isEqual:@1] && !last(@"update")[@"url"]);
    // A folder found by search is still a folder, with its contents counted.
    manager.search.stringValue=@"study"; [manager reload];
    assert(outline.numberOfRows==1 && [titles(rowMenuAt(outline,0)) isEqual:@"Rename…|-|Delete"]);
    assert([[manager nodeFor:[outline itemAtRow:0]][@"children"] count]==3);
    choose(rowMenuAt(outline,0),@"Rename…");
    assert([askedMessage hasPrefix:@"Edit folder|"]);
    // Below the last row there is no menu.
    NSEvent *below=[NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:[outline convertPoint:NSMakePoint(40,300) toView:nil]
        modifierFlags:0 timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    assert(![outline menuForEvent:below]);
    method_setImplementation(ask,asked);
    [window close];
    canUndo=NO;
}

static NSView *findTitle(NSView *root, NSString *title) {
    for (NSView *v in root.subviews) {
        if ([v isKindOfClass:NSButton.class] && [((NSButton *)v).title isEqual:title]) return v;
        NSView *found=findTitle(v,title);
        if (found) return found;
    }
    return nil;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSApp.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
        NSTimeZone.defaultTimeZone=[NSTimeZone timeZoneWithAbbreviation:@"UTC"];
        // Never the real clipboard.
        libraryPasteboard=[NSPasteboard pasteboardWithUniqueName];
        NSInteger clipboard=NSPasteboard.generalPasteboard.changeCount;
        resetVisits();
        requests=[NSMutableArray array];
        folders=@[@{@"id":@1,@"title":@"Study",@"depth":@0},@{@"id":@5,@"title":@"Week 1",@"depth":@1},@{@"id":@2,@"title":@"Reading list",@"depth":@0}];
        tree=@[folder(1,@"Study",@[node(3,@"Course notes",@"https://notes.example.test/"),node(4,@"Syllabus",@"https://course.example.test/syllabus"),
                                    folder(5,@"Week 1",@[node(6,@"Slides",@"https://course.example.test/slides/1")])]),
               folder(2,@"Reading list",@[node(7,@"Article",@"https://news.example.test/a")]),
               node(8,@"Example Domain",@"https://www.example.test/")];
        assert(!LibraryAvailable());
        assert(LibraryRequest(@{@"op":@"tree"})[@"error"]);
        library_set_bridge(fakeBridge);
        assert(LibraryAvailable());

        // Star state follows the selected tab and the bookmark tree.
        NSWindow *browser=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,700) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        ShellView *shell=[[ShellView alloc] initWithFrame:browser.contentView.bounds];
        browser.contentView=shell;
        [shell apply:@[@"S",@"7",@"1",[NSString stringWithFormat:@"1|%@|%@||",encode(@"Notes"),encode(@"https://NOTES.example.test/#top")]]];
        NSButton *star=[shell viewWithTag:31];
        assert([star.image.accessibilityDescription isEqual:@"Bookmark this tab"]);
        shell.bookmarkNodes=tree;
        assert([star.image.accessibilityDescription isEqual:@"Edit bookmark"]);
        [shell apply:@[@"S",@"7",@"1",[NSString stringWithFormat:@"1|%@|%@||",encode(@"Other"),encode(@"https://other.example.test/")]]];
        assert([star.image.accessibilityDescription isEqual:@"Bookmark this tab"]);

        // ⌘D or the star asks Rust for the selected tab of this window.
        [shell bookmarkCurrent:nil];
        assert([requests.lastObject[@"op"] isEqual:@"star-tab"] && [requests.lastObject[@"window"] isEqual:@7]);
        [currentEditor.popover close];

        // Editor popover: name, folder and duplicate warning.
        LibraryEditor *editor=(LibraryEditor *)LibraryEditorForReply(handle(@{@"op":@"star-tab"}));
        assert([editor.name.stringValue isEqual:@"Course notes"]);
        assert([editor.folder.selectedItem.title isEqual:@"Study"]);
        assert(editor.folder.numberOfItems==4 && [editor.folder itemAtIndex:2].indentationLevel==2);
        snapshot(editor.view,@"library-bookmark-editor.png");
        editor.name.stringValue=@"Notes";
        [editor.folder selectItemAtIndex:3];
        [requests removeAllObjects];
        [editor done:nil];
        NSDictionary *update=requests.lastObject;
        assert([update[@"op"] isEqual:@"update"] && [update[@"title"] isEqual:@"Notes"] && [update[@"parent"] isEqual:@2]);
        [requests removeAllObjects];
        [editor popoverWillClose:[NSNotification notificationWithName:NSPopoverWillCloseNotification object:nil]];
        assert(!requests.count);

        // Manager: tree, drag index correction, delete with confirmation and undo.
        NSWindow *managerWindow=LibraryShowManager();
        assert(manager.outline.numberOfRows==7);
        [manager.outline selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        assert([manager move:@3 into:@1 index:2]);
        assert([last(@"move")[@"index"] isEqual:@1]);
        assert([manager move:@8 into:@1 index:0]);
        assert([last(@"move")[@"index"] isEqual:@0] && [last(@"move")[@"parent"] isEqual:@1]);
        assert([manager move:@3 into:NSNull.null index:-1]);
        assert([last(@"move")[@"parent"] isEqual:NSNull.null] && [last(@"move")[@"index"] isEqual:@3]);
        [manager.outline selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        assert(!manager.undoButton.enabled);
        // Outside a run loop, group undo registration explicitly.
        managerWindow.undoManager.groupsByEvent=NO;
        [managerWindow.undoManager beginUndoGrouping];
        [manager deleteSelection:nil];
        [managerWindow.undoManager endUndoGrouping];
        NSUInteger removes=[[requests valueForKey:@"op"] indexOfObject:@"remove"];
        assert(removes!=NSNotFound && [requests[removes][@"id"] isEqual:@1]);
        assert(manager.undoButton.enabled && managerWindow.undoManager.canUndo);
        [managerWindow.undoManager undo];
        assert([[requests valueForKey:@"op"] containsObject:@"undo"] && !manager.undoButton.enabled);
        manager.search.stringValue=@"example.test/s";
        [manager reload];
        assert(manager.outline.numberOfRows==2);
        manager.search.stringValue=@"";
        [manager reload];

        // History: delete selected and delete site. The host hears which
        // history went: the site, or nil for a clear of any range.
        NSMutableArray *clearedSites=[NSMutableArray array];
        LibrarySetHistoryCleared(^(NSString *site) { [clearedSites addObject:site ?: NSNull.null]; });
        NSWindow *historyWindow=LibraryShowHistory();
        assert(historyWindow && history.table.numberOfRows==7);
        [history.table selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2,2)] byExtendingSelection:NO];
        [history deleteSelected:nil];
        // The last visit to www went. One to course is left.
        assert([clearedSites isEqual:@[@"www.example.test"]]);
        [clearedSites removeAllObjects];
        resetVisits(); [history reload];
        NSDictionary *del=nil;
        for (NSDictionary *r in requests) if ([r[@"op"] isEqual:@"history-delete"]) del=r;
        assert([del[@"ids"] isEqual:(@[@40,@39])]);
        [history.table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
        [history deleteSite:nil];
        for (NSDictionary *r in requests) if ([r[@"op"] isEqual:@"history-delete-site"]) del=r;
        assert([del[@"host"] isEqual:@"example.test"]);
        assert([clearedSites isEqual:(@[@"example.test"])]);

        // Import preview: counts, duplicates choice, deleted imports, commit.
        NSWindow *importWindow=LibraryShowImportPreview(@"/synthetic/bookmarks.html");
        assert(importWindow && !importer.duplicates.hidden && !importer.restore.hidden);
        assert([importer.summary.stringValue hasPrefix:@"Adds 3 bookmarks and 2 folders."]);
        snapshot(importWindow.contentView,@"library-import-preview.png");
        [importer.duplicates selectItemAtIndex:1];
        [importer optionsChanged:nil];
        assert([requests.lastObject[@"op"] isEqual:@"import-plan"] && ![requests.lastObject[@"skip_duplicates"] boolValue]);
        assert([importer.summary.stringValue hasPrefix:@"Adds 5 bookmarks"]);
        [importer commit:nil];
        NSDictionary *commit=nil;
        for (NSDictionary *r in requests) if ([r[@"op"] isEqual:@"import-commit"]) commit=r;
        assert([commit[@"target"] isEqual:@"new-folder"] && [commit[@"folder_title"] hasPrefix:@"Imported – bookmarks.html – "]);
        assert(![[requests valueForKey:@"op"] containsObject:@"import-cancel"]);
        LibraryShowImportPreview(@"/synthetic/bookmarks.html");
        [importer.window close];
        assert(last(@"import-cancel"));

        // Clear Browsing Data: history range, website data hook and session searches.
        __block BOOL clearedCookies=NO, clearedCache=YES;
        __block NSDate *clearedSince=nil;
        LibrarySetWebsiteDataClearer(^(BOOL cookies, BOOL cache, NSDate *since, void (^done)(void)) {
            clearedCookies=cookies; clearedCache=cache; clearedSince=since; done();
        });
        shell.sessionSearches=[NSMutableArray arrayWithObject:@"synthetic search"];
        NSWindow *clearWindow=LibraryShowClearData();
        assert(clearData.historyBox.state==NSControlStateValueOn && clearData.cookiesBox.state==NSControlStateValueOff);
        snapshot(clearWindow.contentView,@"library-clear-data.png");
        BOOL zoomNote=NO;
        for (NSView *v in clearWindow.contentView.subviews)
            if ([v isKindOfClass:NSTextField.class] && [((NSTextField *)v).stringValue containsString:@"resets every site’s zoom level"]) zoomNote=YES;
        assert(zoomNote);
        [clearData.range selectItemAtIndex:1];
        clearData.cookiesBox.state=NSControlStateValueOn;
        NSTimeInterval before=NSDate.date.timeIntervalSince1970;
        [clearData clear:nil];
        NSDictionary *range=nil;
        for (NSDictionary *r in requests) if ([r[@"op"] isEqual:@"history-delete-range"]) range=r;
        double start=[range[@"start_us"] doubleValue]/1e6;
        assert(range && !range[@"end_us"] && fabs(start-(before-86400))<5);
        assert(clearedCookies && !clearedCache && fabs(clearedSince.timeIntervalSince1970-start)<1);
        assert(shell.sessionSearches.count==0);
        assert([clearedSites isEqual:(@[@"example.test",NSNull.null])]);
        assert(!clearData);
        clearWindow=LibraryShowClearData();
        [clearData.range selectItemAtIndex:4];
        clearData.cookiesBox.state=NSControlStateValueOff;
        [requests removeAllObjects];
        [clearData clear:nil];
        assert([requests.lastObject[@"op"] isEqual:@"history-delete-range"] && !requests.lastObject[@"start_us"]);
        assert(clearedSites.count==3);
        // Website data alone leaves history and zoom levels.
        LibraryShowClearData();
        clearData.historyBox.state=NSControlStateValueOff;
        clearData.cacheBox.state=NSControlStateValueOn;
        [requests removeAllObjects];
        [clearData clear:nil];
        assert(clearedCache && clearedSites.count==3 && ![[requests valueForKey:@"op"] containsObject:@"history-delete-range"]);
        (void)findTitle;
        [historyWindow close]; [managerWindow close];
        for (NSNumber *dark in @[@NO,@YES]) {
            NSApp.appearance=[NSAppearance appearanceNamed:dark.boolValue ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
            checkHistory(dark.boolValue);
            checkManager(dark.boolValue);
        }
        checkManyVisits();
        assert(NSPasteboard.generalPasteboard.changeCount==clipboard);
        [libraryPasteboard releaseGlobally];
        puts("library windows passed");
    }
    return 0;
}
