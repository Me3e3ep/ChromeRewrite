// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/library.m -o /tmp/shell-library
// Set SHELL_PREVIEW_DIR to write sanitized previews. All data is synthetic.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>

@interface LibraryManager (Test)
-(BOOL)move:(NSNumber *)dragged into:(id)parent index:(NSInteger)index;
-(void)deleteSelection:(id)sender;
-(void)undo:(id)sender;
@end
@interface LibraryHistory (Test)
-(void)deleteSelected:(id)sender;
-(void)deleteSite:(id)sender;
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
        // Fixed synthetic times on 2025-12-18 and 2025-12-19 UTC.
        return @{@"entries":@[
            @{@"id":@41,@"title":@"Lecture 7 – Graphs",@"url":@"https://course.example.test/lectures/7",@"host":@"course.example.test",@"time_us":@1766138400000000},
            @{@"id":@40,@"title":@"Example Domain",@"url":@"https://www.example.test/",@"host":@"www.example.test",@"time_us":@1766134800000000},
            @{@"id":@39,@"title":@"Practice problems",@"url":@"https://course.example.test/practice",@"host":@"course.example.test",@"time_us":@1766131200000000},
            @{@"id":@38,@"title":@"",@"url":@"https://docs.example.test/guide",@"host":@"docs.example.test",@"time_us":@1766048400000000},
            @{@"id":@37,@"title":@"Reading notes",@"url":@"https://notes.example.test/",@"host":@"notes.example.test",@"time_us":@1766044800000000}]};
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
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    assert(rep.pixelsWide>0);
    const char *dir=getenv("SHELL_PREVIEW_DIR");
    if (!dir) return;
    NSString *path=[@(dir) stringByAppendingPathComponent:name];
    assert([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES]);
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
        snapshot(managerWindow.contentView,@"library-bookmark-manager.png");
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
        assert(history.table.numberOfRows==5);
        // Previews never reveal the machine's time zone.
        history.dates.timeZone=[NSTimeZone timeZoneWithAbbreviation:@"UTC"];
        history.dates.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        [history reload];
        [history.table selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1,2)] byExtendingSelection:NO];
        snapshot(historyWindow.contentView,@"library-history.png");
        [history deleteSelected:nil];
        assert(clearedSites.count==0);
        NSDictionary *del=nil;
        for (NSDictionary *r in requests) if ([r[@"op"] isEqual:@"history-delete"]) del=r;
        assert([del[@"ids"] isEqual:(@[@40,@39])]);
        [history.table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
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
        puts("library windows passed");
    }
    return 0;
}
