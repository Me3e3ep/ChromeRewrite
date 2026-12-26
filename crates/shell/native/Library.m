// Bookmark editor, bookmark manager, history, import preview and Clear
// Browsing Data. Included by Shell.m so every Shell build carries it.
#import "Library.h"
#import "Shell.h"
#import "LossyUTF8.h"

static LibraryCall libraryBridge;
static void (^libraryOpener)(NSString *);
static void (^libraryClearer)(BOOL, BOOL, NSDate *, void (^)(void));
static void (^libraryHistoryCleared)(NSString *);
static NSString *const BookmarkDragType=@"com.chromerewrite.bookmark-id";

void library_set_bridge(LibraryCall call) { libraryBridge=call; }
BOOL LibraryAvailable(void) { return libraryBridge!=NULL; }
void LibrarySetOpener(void (^opener)(NSString *)) { libraryOpener=[opener copy]; }
void LibrarySetWebsiteDataClearer(void (^clearer)(BOOL, BOOL, NSDate *, void (^)(void))) { libraryClearer=[clearer copy]; }
void LibrarySetHistoryCleared(void (^cleared)(NSString *)) { libraryHistoryCleared=[cleared copy]; }

static void libraryReceive(void *context, const char *json) {
    NSData *data=[NSData dataWithBytes:json length:strlen(json)];
    id value=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([value isKindOfClass:NSDictionary.class]) [(__bridge NSMutableArray *)context addObject:value];
}

NSDictionary *LibraryRequest(NSDictionary *request) {
    if (!libraryBridge) return @{@"error":@"Library unavailable."};
    NSData *data=[NSJSONSerialization dataWithJSONObject:request options:0 error:nil];
    NSString *json=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSMutableArray *box=[NSMutableArray array];
    if (!json || !libraryBridge(LossyUTF8(json),(__bridge void *)box,libraryReceive) || !box.count)
        return @{@"error":@"The library could not complete this request."};
    return box[0];
}

static void libraryNotice(NSString *message) {
    if (!NSApp.isRunning) { fprintf(stderr,"%s\n",LossyUTF8(message)); return; }
    NSAlert *alert=[NSAlert new];
    alert.messageText=message;
    [alert runModal];
}

// Show the error and return YES when a reply failed.
static BOOL libraryFailed(NSDictionary *reply) {
    NSString *error=reply[@"error"];
    if (![error isKindOfClass:NSString.class]) return NO;
    libraryNotice(error);
    return YES;
}

static BOOL libraryConfirm(NSString *message, NSString *info, NSString *action) {
    if (!NSApp.isRunning) return YES;
    NSAlert *alert=[NSAlert new];
    alert.messageText=message;
    alert.informativeText=info ?: @"";
    [alert addButtonWithTitle:action];
    [alert addButtonWithTitle:@"Cancel"];
    alert.buttons[0].hasDestructiveAction=YES;
    return [alert runModal]==NSAlertFirstButtonReturn;
}

static NSTextField *libraryLabel(NSString *text, NSRect frame) {
    NSTextField *label=[NSTextField labelWithString:text ?: @""];
    label.frame=frame;
    label.lineBreakMode=NSLineBreakByTruncatingTail;
    return label;
}

static NSButton *libraryButton(NSString *title, id target, SEL action, NSRect frame) {
    NSButton *button=[NSButton buttonWithTitle:title target:target action:action];
    button.frame=frame;
    return button;
}

static NSImage *nodeIcon(NSDictionary *node) {
    if (node[@"url"]) return ShellSiteIcon(node[@"url"]);
    return [NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:nil];
}
static NSString *nodeTitle(NSDictionary *node) {
    NSString *title=node[@"title"];
    if ([title isKindOfClass:NSString.class] && title.length) return title;
    return [node[@"url"] isKindOfClass:NSString.class] ? node[@"url"] : @"Untitled folder";
}

static BOOL isFolder(NSDictionary *node) { return [node[@"children"] isKindOfClass:NSArray.class]; }

// Fill a folder menu: "Top level" first, then every folder indented by depth.
static void fillFolderPopup(NSPopUpButton *popup, NSArray *folders, id selected, NSNumber *exclude) {
    [popup removeAllItems];
    [popup addItemWithTitle:@"Top level"];
    popup.lastItem.representedObject=NSNull.null;
    NSInteger skipDepth=-1;
    for (NSDictionary *f in folders) {
        NSInteger depth=[f[@"depth"] integerValue];
        if (skipDepth>=0 && depth>skipDepth) continue;
        skipDepth=-1;
        if (exclude && [f[@"id"] isEqual:exclude]) { skipDepth=depth; continue; }
        [popup addItemWithTitle:@""];
        NSMenuItem *item=popup.lastItem;
        item.title=nodeTitle(f);
        item.indentationLevel=MIN(depth+1,12);
        item.representedObject=f[@"id"];
        item.image=[NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:nil];
    }
    NSInteger index=[popup indexOfItemWithRepresentedObject:selected ?: NSNull.null];
    [popup selectItemAtIndex:MAX(0,index)];
}

#pragma mark - Bookmark editor popover

@interface LibraryEditor : NSViewController <NSPopoverDelegate>
@property(nonatomic,copy) NSDictionary *reply;
@property(nonatomic,strong) NSTextField *name;
@property(nonatomic,strong) NSPopUpButton *folder;
@property(nonatomic,strong) NSPopover *popover;
@property(nonatomic) BOOL finished;
@end

static LibraryEditor *currentEditor;

@implementation LibraryEditor
-(void)loadView {
    NSDictionary *bookmark=self.reply[@"bookmark"];
    NSUInteger duplicates=[self.reply[@"duplicates"] unsignedIntegerValue];
    CGFloat height=duplicates ? 180 : 156;
    NSView *view=[[NSView alloc] initWithFrame:NSMakeRect(0,0,340,height)];
    NSTextField *heading=libraryLabel([self.reply[@"created"] boolValue] ? @"Bookmark added" : @"Edit bookmark",NSMakeRect(16,height-34,308,20));
    heading.font=[NSFont boldSystemFontOfSize:14];
    [view addSubview:heading];
    CGFloat y=height-68;
    [view addSubview:libraryLabel(@"Name",NSMakeRect(16,y+3,60,18))];
    self.name=[NSTextField textFieldWithString:nodeTitle(bookmark)];
    self.name.frame=NSMakeRect(80,y,244,24);
    self.name.accessibilityLabel=@"Bookmark name";
    [view addSubview:self.name];
    y-=34;
    [view addSubview:libraryLabel(@"Folder",NSMakeRect(16,y+4,60,18))];
    self.folder=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(78,y,248,26) pullsDown:NO];
    self.folder.accessibilityLabel=@"Bookmark folder";
    fillFolderPopup(self.folder,self.reply[@"folders"],bookmark[@"parent"],nil);
    [view addSubview:self.folder];
    if (duplicates) {
        y-=26;
        NSString *times=duplicates==1 ? @"1 more time" : [NSString stringWithFormat:@"%lu more times",(unsigned long)duplicates];
        NSTextField *warning=libraryLabel([NSString stringWithFormat:@"⚠︎ Also saved %@. Tidy up in Bookmark Manager.",times],NSMakeRect(16,y,308,18));
        warning.textColor=NSColor.systemOrangeColor;
        warning.font=[NSFont systemFontOfSize:11];
        [view addSubview:warning];
    }
    NSButton *remove=libraryButton(@"Remove",self,@selector(remove:),NSMakeRect(16,12,96,30));
    NSButton *done=libraryButton(@"Done",self,@selector(done:),NSMakeRect(228,12,96,30));
    done.keyEquivalent=@"\r";
    [view addSubview:remove];
    [view addSubview:done];
    self.view=view;
}
-(void)save {
    if (self.finished) return;
    self.finished=YES;
    NSDictionary *bookmark=self.reply[@"bookmark"];
    NSString *title=[self.name.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!title.length) title=nodeTitle(bookmark);
    id parent=self.folder.selectedItem.representedObject ?: NSNull.null;
    if ([title isEqual:bookmark[@"title"]] && [parent isEqual:bookmark[@"parent"] ?: NSNull.null]) return;
    libraryFailed(LibraryRequest(@{@"op":@"update",@"id":bookmark[@"id"],@"title":title,@"url":bookmark[@"url"],@"parent":parent}));
}
-(void)done:(id)sender { [self save]; [self.popover close]; }
-(void)remove:(id)sender {
    self.finished=YES;
    libraryFailed(LibraryRequest(@{@"op":@"remove",@"id":self.reply[@"bookmark"][@"id"]}));
    [self.popover close];
}
-(void)popoverWillClose:(NSNotification *)notification { [self save]; }
-(void)popoverDidClose:(NSNotification *)notification { if (currentEditor==self) currentEditor=nil; }
@end

NSViewController *LibraryEditorForReply(NSDictionary *reply) {
    LibraryEditor *editor=[LibraryEditor new];
    editor.reply=reply;
    [editor loadView];
    return editor;
}

NSPopover *LibraryShowEditor(ShellView *shell) {
    if (!shell.wid.length) return nil;
    NSDictionary *reply=LibraryRequest(@{@"op":@"star-tab",@"window":@(shell.wid.longLongValue)});
    if (libraryFailed(reply)) return nil;
    [currentEditor.popover close];
    LibraryEditor *editor=(LibraryEditor *)LibraryEditorForReply(reply);
    NSPopover *popover=[NSPopover new];
    popover.behavior=NSPopoverBehaviorTransient;
    popover.contentViewController=editor;
    popover.delegate=editor;
    editor.popover=popover;
    currentEditor=editor;
    NSView *anchor=[shell viewWithTag:31];
    if (!anchor || anchor.hidden) anchor=shell.address ?: shell;
    if (anchor.window) [popover showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSRectEdgeMaxY];
    [editor.view.window makeFirstResponder:editor.name];
    return popover;
}

#pragma mark - Shared list views

// Delete and ⌘Delete remove rows. ⇧⌘Delete belongs to Clear Browsing Data.
static BOOL LibraryPlainDelete(NSEvent *event) {
    NSEventModifierFlags f=event.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagShift|
        NSEventModifierFlagOption|NSEventModifierFlagControl);
    return !f || f==NSEventModifierFlagCommand;
}

// Row menus target the clicked row, which need not be the selected one, and
// carry its item so that a reload while the menu is open cannot retarget it.
// The builder returns nil where there is no menu, such as a day heading.
static NSMenu *libraryRowMenu(NSTableView *table, NSEvent *event, NSMenu *(^build)(NSInteger row)) {
    NSInteger row=[table rowAtPoint:[table convertPoint:event.locationInWindow fromView:nil]];
    return row>=0 && build ? build(row) : nil;
}
static NSMenuItem *libraryRowItem(NSMenu *menu, NSString *title, id target, SEL action, NSDictionary *item) {
    NSMenuItem *entry=[menu addItemWithTitle:title action:action keyEquivalent:@""];
    entry.target=target;
    entry.representedObject=item;
    return entry;
}
static NSPasteboard *libraryPasteboard;   // Tests set a private one; nil is the clipboard.
static void libraryCopy(NSString *text) {
    if (![text isKindOfClass:NSString.class] || !text.length) return;
    NSPasteboard *board=libraryPasteboard ?: NSPasteboard.generalPasteboard;
    [board clearContents];
    [board setString:text forType:NSPasteboardTypeString];
}

@interface LibraryOutline : NSOutlineView
@property(nonatomic,copy) void (^onDelete)(void);
@property(nonatomic,copy) NSMenu *(^rowMenu)(NSInteger row);
@end
@implementation LibraryOutline
-(void)keyDown:(NSEvent *)event {
    unichar c=event.charactersIgnoringModifiers.length ? [event.charactersIgnoringModifiers characterAtIndex:0] : 0;
    if ((c==NSDeleteCharacter || c==NSDeleteFunctionKey || c==NSBackspaceCharacter) && LibraryPlainDelete(event) && self.onDelete) self.onDelete();
    else [super keyDown:event];
}
-(NSMenu *)menuForEvent:(NSEvent *)event {
    // AppKit marks the clicked row only for the view's own menu.
    self.menu=libraryRowMenu(self,event,self.rowMenu);
    return self.menu ? [super menuForEvent:event] : nil;
}
@end

@interface LibraryTable : NSTableView
@property(nonatomic,copy) void (^onDelete)(void);
@property(nonatomic,copy) NSMenu *(^rowMenu)(NSInteger row);
@end
@implementation LibraryTable
-(void)keyDown:(NSEvent *)event {
    unichar c=event.charactersIgnoringModifiers.length ? [event.charactersIgnoringModifiers characterAtIndex:0] : 0;
    if ((c==NSDeleteCharacter || c==NSDeleteFunctionKey || c==NSBackspaceCharacter) && LibraryPlainDelete(event) && self.onDelete) self.onDelete();
    else [super keyDown:event];
}
-(NSMenu *)menuForEvent:(NSEvent *)event {
    // AppKit marks the clicked row only for the view's own menu.
    self.menu=libraryRowMenu(self,event,self.rowMenu);
    return self.menu ? [super menuForEvent:event] : nil;
}
@end

static NSTableColumn *libraryColumn(NSString *identifier, NSString *title, CGFloat width) {
    NSTableColumn *column=[[NSTableColumn alloc] initWithIdentifier:identifier];
    column.title=title;
    column.width=width;
    column.resizingMask=NSTableColumnUserResizingMask|NSTableColumnAutoresizingMask;
    return column;
}

static NSTableCellView *libraryCell(NSTableView *table, NSString *identifier, NSString *text, NSImage *image, BOOL secondary) {
    NSTableCellView *cell=[table makeViewWithIdentifier:identifier owner:nil];
    if (!cell) {
        cell=[[NSTableCellView alloc] initWithFrame:NSMakeRect(0,0,100,22)];
        cell.identifier=identifier;
        NSImageView *icon=[NSImageView imageViewWithImage:[NSImage new]];
        icon.frame=NSMakeRect(2,3,16,16);
        icon.autoresizingMask=NSViewMaxXMargin;
        [cell addSubview:icon];
        cell.imageView=icon;
        NSTextField *field=libraryLabel(@"",NSMakeRect(22,3,78,17));
        field.autoresizingMask=NSViewWidthSizable;
        [cell addSubview:field];
        cell.textField=field;
    }
    cell.imageView.image=image;
    cell.imageView.hidden=image==nil;
    NSRect frame=cell.textField.frame;
    frame.origin.x=image ? 22 : 2;
    frame.size.width=NSWidth(cell.bounds)-frame.origin.x;
    cell.textField.frame=frame;
    cell.textField.stringValue=text ?: @"";
    cell.textField.textColor=secondary ? NSColor.secondaryLabelColor : NSColor.labelColor;
    return cell;
}

static NSScrollView *libraryScroll(NSView *document, NSRect frame) {
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:frame];
    scroll.documentView=document;
    scroll.hasVerticalScroller=YES;
    scroll.autohidesScrollers=YES;
    scroll.borderType=NSBezelBorder;
    scroll.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    return scroll;
}

static NSWindow *libraryWindow(NSString *title, NSSize size, NSString *autosave) {
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,size.width,size.height)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable|NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    window.title=title;
    window.releasedWhenClosed=NO;
    window.minSize=NSMakeSize(MIN(size.width,520),MIN(size.height,320));
    [window center];
    if (autosave) [window setFrameAutosaveName:autosave];
    return window;
}

static void present(NSWindow *window) {
    if (NSApp.isRunning) [window makeKeyAndOrderFront:nil];
}

#pragma mark - Bookmark manager

@interface LibraryManager : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate, NSWindowDelegate>
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,strong) LibraryOutline *outline;
@property(nonatomic,strong) NSSearchField *search;
@property(nonatomic,strong) NSTextField *status;
@property(nonatomic,strong) NSButton *undoButton, *editButton, *deleteButton;
@property(nonatomic,copy) NSArray *roots, *folders, *results;
@property(nonatomic,strong) NSMutableDictionary *parents;
@end

static LibraryManager *manager;

@implementation LibraryManager
-(instancetype)init {
    if (!(self=[super init])) return nil;
    self.window=libraryWindow(@"Bookmarks",NSMakeSize(780,520),@"LibraryBookmarkManager");
    self.window.delegate=self;
    NSView *root=self.window.contentView;
    CGFloat w=NSWidth(root.bounds), h=NSHeight(root.bounds);
    self.search=[[NSSearchField alloc] initWithFrame:NSMakeRect(12,h-38,260,26)];
    self.search.placeholderString=@"Search bookmarks";
    self.search.delegate=self;
    self.search.autoresizingMask=NSViewMinYMargin;
    [root addSubview:self.search];
    NSArray *buttons=@[@[@"New Folder",@"newFolder:"],@[@"Edit…",@"edit:"],@[@"Delete",@"deleteSelection:"],@[@"Undo",@"undo:"]];
    CGFloat x=w-12;
    for (NSArray *spec in buttons.reverseObjectEnumerator) {
        NSButton *b=libraryButton(spec[0],self,NSSelectorFromString(spec[1]),NSZeroRect);
        [b sizeToFit];
        x-=MAX(NSWidth(b.frame),70);
        b.frame=NSMakeRect(x,h-40,MAX(NSWidth(b.frame),70),30);
        b.autoresizingMask=NSViewMinXMargin|NSViewMinYMargin;
        x-=6;
        [root addSubview:b];
        if ([spec[0] isEqual:@"Undo"]) self.undoButton=b;
        if ([spec[0] isEqual:@"Edit…"]) self.editButton=b;
        if ([spec[0] isEqual:@"Delete"]) self.deleteButton=b;
    }
    self.outline=[[LibraryOutline alloc] initWithFrame:NSZeroRect];
    NSTableColumn *name=libraryColumn(@"name",@"Name",360), *url=libraryColumn(@"url",@"Address",360);
    [self.outline addTableColumn:name];
    [self.outline addTableColumn:url];
    self.outline.outlineTableColumn=name;
    self.outline.dataSource=self;
    self.outline.delegate=self;
    self.outline.usesAlternatingRowBackgroundColors=YES;
    self.outline.allowsMultipleSelection=NO;
    self.outline.target=self;
    self.outline.doubleAction=@selector(open:);
    self.outline.autosaveExpandedItems=NO;
    [self.outline registerForDraggedTypes:@[BookmarkDragType]];
    [self.outline setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
    __weak LibraryManager *weak=self;
    self.outline.onDelete=^{ [weak deleteSelection:nil]; };
    self.outline.rowMenu=^NSMenu *(NSInteger row) { return [weak menuForItem:[weak.outline itemAtRow:row]]; };
    [root addSubview:libraryScroll(self.outline,NSMakeRect(12,34,w-24,h-82))];
    self.status=libraryLabel(@"",NSMakeRect(14,9,w-28,18));
    self.status.textColor=NSColor.secondaryLabelColor;
    self.status.autoresizingMask=NSViewWidthSizable|NSViewMaxYMargin;
    [root addSubview:self.status];
    [self reload];
    return self;
}
-(void)collectExpanded:(NSArray *)nodes into:(NSMutableSet *)ids {
    for (NSDictionary *n in nodes) if (isFolder(n)) {
        if ([self.outline isItemExpanded:n]) [ids addObject:n[@"id"]];
        [self collectExpanded:n[@"children"] into:ids];
    }
}
-(void)expand:(NSArray *)nodes ids:(NSSet *)ids {
    for (NSDictionary *n in nodes) if (isFolder(n) && [ids containsObject:n[@"id"]]) {
        [self.outline expandItem:n];
        [self expand:n[@"children"] ids:ids];
    }
}
-(void)index:(NSArray *)nodes parent:(id)parent {
    for (NSDictionary *n in nodes) {
        self.parents[n[@"id"]]=parent;
        if (isFolder(n)) [self index:n[@"children"] parent:n[@"id"]];
    }
}
-(void)collect:(NSArray *)nodes matching:(NSString *)query into:(NSMutableArray *)out {
    for (NSDictionary *n in nodes) {
        NSString *url=[n[@"url"] isKindOfClass:NSString.class] ? n[@"url"] : @"";
        if ([nodeTitle(n) localizedCaseInsensitiveContainsString:query] || [url localizedCaseInsensitiveContainsString:query])
            [out addObject:isFolder(n) ? @{@"id":n[@"id"],@"title":n[@"title"]} : n];
        if (isFolder(n)) [self collect:n[@"children"] matching:query into:out];
    }
}
-(void)reload {
    NSDictionary *reply=LibraryRequest(@{@"op":@"tree"});
    if (reply[@"error"]) { self.status.stringValue=reply[@"error"]; return; }
    NSMutableSet *expanded=[NSMutableSet set];
    BOOL first=self.roots==nil;
    [self collectExpanded:self.roots into:expanded];
    id selected=[[self.outline itemAtRow:self.outline.selectedRow] objectForKey:@"id"];
    self.roots=reply[@"tree"];
    self.folders=reply[@"folders"];
    self.parents=[NSMutableDictionary dictionary];
    [self index:self.roots parent:NSNull.null];
    NSString *query=self.search.stringValue;
    if (query.length) {
        NSMutableArray *results=[NSMutableArray array];
        [self collect:self.roots matching:query into:results];
        self.results=results;
    } else self.results=nil;
    [self.outline reloadData];
    if (first) for (NSDictionary *n in self.roots) { if (isFolder(n)) [self.outline expandItem:n]; }
    else [self expand:self.roots ids:expanded];
    if (selected) for (NSInteger row=0; row<self.outline.numberOfRows; row++)
        if ([[[self.outline itemAtRow:row] objectForKey:@"id"] isEqual:selected]) { [self.outline selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO]; break; }
    self.undoButton.enabled=[reply[@"can_undo"] boolValue];
    [self updateButtons];
    if (!self.roots.count) self.status.stringValue=@"No bookmarks yet. Press ⌘D on a page or choose File → Import Bookmarks….";
    else if (self.results) self.status.stringValue=[NSString stringWithFormat:@"%lu matching %@",(unsigned long)self.results.count,self.results.count==1 ? @"item" : @"items"];
}
-(void)updateButtons {
    BOOL any=self.outline.selectedRow>=0;
    self.editButton.enabled=any;
    self.deleteButton.enabled=any;
}
-(void)controlTextDidChange:(NSNotification *)notification { [self reload]; }
-(NSDictionary *)selection { return self.outline.selectedRow<0 ? nil : [self.outline itemAtRow:self.outline.selectedRow]; }

// Data source
-(NSArray *)childrenOf:(NSDictionary *)item {
    if (!item) return self.results ?: self.roots ?: @[];
    return isFolder(item) && !self.results ? item[@"children"] : @[];
}
-(NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item { return [self childrenOf:item].count; }
-(id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item { return [self childrenOf:item][index]; }
-(BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item { return !self.results && isFolder(item); }
-(NSView *)outlineView:(NSOutlineView *)view viewForTableColumn:(NSTableColumn *)column item:(NSDictionary *)item {
    if ([column.identifier isEqual:@"url"])
        return libraryCell(view,@"url",[item[@"url"] isKindOfClass:NSString.class] ? item[@"url"] : @"",nil,YES);
    return libraryCell(view,@"name",nodeTitle(item),nodeIcon(item),NO);
}
-(void)outlineViewSelectionDidChange:(NSNotification *)notification { [self updateButtons]; }

// Drag to reorder or move between folders. Disabled while searching.
-(id<NSPasteboardWriting>)outlineView:(NSOutlineView *)view pasteboardWriterForItem:(NSDictionary *)item {
    if (self.results) return nil;
    NSPasteboardItem *pb=[NSPasteboardItem new];
    [pb setString:[item[@"id"] stringValue] forType:BookmarkDragType];
    return pb;
}
-(BOOL)isNode:(id)ancestor aboveOrEqual:(id)node {
    for (id cursor=node; cursor && cursor!=NSNull.null; cursor=self.parents[cursor])
        if ([cursor isEqual:ancestor]) return YES;
    return NO;
}
-(NSNumber *)draggedID:(id<NSDraggingInfo>)info {
    NSString *s=[info.draggingPasteboard stringForType:BookmarkDragType];
    return s.length ? @(s.longLongValue) : nil;
}
-(NSDragOperation)outlineView:(NSOutlineView *)view validateDrop:(id<NSDraggingInfo>)info proposedItem:(NSDictionary *)item proposedChildIndex:(NSInteger)index {
    NSNumber *dragged=[self draggedID:info];
    if (self.results || !dragged || info.draggingSource!=view) return NSDragOperationNone;
    if (item && !isFolder(item)) return NSDragOperationNone;
    if (item && [self isNode:dragged aboveOrEqual:item[@"id"]]) return NSDragOperationNone;
    return NSDragOperationMove;
}
-(BOOL)outlineView:(NSOutlineView *)view acceptDrop:(id<NSDraggingInfo>)info item:(NSDictionary *)item childIndex:(NSInteger)index {
    NSNumber *dragged=[self draggedID:info];
    if (!dragged) return NO;
    return [self move:dragged into:item[@"id"] ?: NSNull.null index:index];
}
-(BOOL)move:(NSNumber *)dragged into:(id)parent index:(NSInteger)index {
    NSArray *siblings=[parent isEqual:NSNull.null] ? self.roots : nil;
    if (!siblings) {
        NSMutableArray *stack=[self.roots mutableCopy];
        while (stack.count && !siblings) {
            NSDictionary *n=stack.lastObject; [stack removeLastObject];
            if ([n[@"id"] isEqual:parent]) siblings=n[@"children"];
            else if (isFolder(n)) [stack addObjectsFromArray:n[@"children"]];
        }
    }
    NSInteger target=index<0 ? (NSInteger)siblings.count : index;
    // The library counts the destination without the moved item.
    if ([self.parents[dragged] isEqual:parent]) {
        NSUInteger old=[siblings indexOfObjectPassingTest:^BOOL(NSDictionary *n, NSUInteger i, BOOL *stop) { return [n[@"id"] isEqual:dragged]; }];
        if (old!=NSNotFound && (NSInteger)old<target) target--;
    }
    if (libraryFailed(LibraryRequest(@{@"op":@"move",@"id":dragged,@"parent":parent,@"index":@(MAX(0,target))}))) return NO;
    [self reload];
    return YES;
}

// Actions
-(NSMenu *)menuForItem:(NSDictionary *)item {
    if (!item) return nil;
    NSMenu *menu=[NSMenu new];
    menu.autoenablesItems=NO;
    if (item[@"url"]) {
        libraryRowItem(menu,@"Open in New Tab",self,@selector(openRow:),item).enabled=libraryOpener!=nil;
        [menu addItem:NSMenuItem.separatorItem];
        libraryRowItem(menu,@"Edit…",self,@selector(editRow:),item);
        libraryRowItem(menu,@"Copy URL",self,@selector(copyRow:),item);
    } else libraryRowItem(menu,@"Rename…",self,@selector(editRow:),item);
    [menu addItem:NSMenuItem.separatorItem];
    libraryRowItem(menu,@"Delete",self,@selector(deleteRow:),item);
    return menu;
}
-(void)openRow:(NSMenuItem *)sender { if (libraryOpener) libraryOpener(sender.representedObject[@"url"]); }
-(void)copyRow:(NSMenuItem *)sender { libraryCopy(sender.representedObject[@"url"]); }
-(void)editRow:(NSMenuItem *)sender { [self editItem:sender.representedObject]; }
-(void)deleteRow:(NSMenuItem *)sender { [self deleteItem:sender.representedObject]; }
// Search results list folders without their contents. Editing and deleting
// need the real node, so that deleting a folder counts what is inside it.
-(NSDictionary *)nodeFor:(NSDictionary *)item {
    NSMutableArray *stack=[NSMutableArray arrayWithArray:self.roots ?: @[]];
    while (item && stack.count) {
        NSDictionary *n=stack.lastObject; [stack removeLastObject];
        if ([n[@"id"] isEqual:item[@"id"]]) return n;
        if (isFolder(n)) [stack addObjectsFromArray:n[@"children"]];
    }
    return item;
}
-(void)open:(id)sender {
    NSDictionary *item=self.outline.clickedRow>=0 ? [self.outline itemAtRow:self.outline.clickedRow] : self.selection;
    if (!item) return;
    if (!isFolder(item) && item[@"url"] && libraryOpener) libraryOpener(item[@"url"]);
    else if (!item[@"url"] && self.results) { self.search.stringValue=@""; [self reload]; }
    else if (!libraryOpener) [self edit:nil];
}
-(NSString *)askName:(NSString *)title message:(NSString *)message name:(NSString *)name url:(NSString **)url {
    NSAlert *alert=[NSAlert new];
    alert.messageText=message;
    [alert addButtonWithTitle:title];
    [alert addButtonWithTitle:@"Cancel"];
    NSView *box=[[NSView alloc] initWithFrame:NSMakeRect(0,0,320,url ? 56 : 24)];
    NSTextField *nameField=[NSTextField textFieldWithString:name ?: @""];
    nameField.frame=NSMakeRect(0,url ? 32 : 0,320,24);
    nameField.placeholderString=@"Name";
    [box addSubview:nameField];
    NSTextField *urlField=nil;
    if (url) {
        urlField=[NSTextField textFieldWithString:*url ?: @""];
        urlField.frame=NSMakeRect(0,0,320,24);
        urlField.placeholderString=@"URL";
        [box addSubview:urlField];
    }
    alert.accessoryView=box;
    alert.window.initialFirstResponder=nameField;
    if ([alert runModal]!=NSAlertFirstButtonReturn) return nil;
    if (url) *url=[urlField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return [nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}
-(void)newFolder:(id)sender {
    NSDictionary *item=self.selection;
    id parent=item ? (isFolder(item) ? item[@"id"] : self.parents[item[@"id"]]) : NSNull.null;
    NSString *name=[self askName:@"Create" message:@"New folder" name:@"New folder" url:nil];
    if (!name.length) return;
    if (!libraryFailed(LibraryRequest(@{@"op":@"add-folder",@"title":name,@"parent":parent ?: NSNull.null}))) [self reload];
}
-(void)edit:(id)sender { [self editItem:self.selection]; }
-(void)editItem:(NSDictionary *)item {
    item=[self nodeFor:item];
    if (!item) return;
    NSString *url=item[@"url"];
    NSString *name=[self askName:@"Save" message:isFolder(item) ? @"Edit folder" : @"Edit bookmark" name:nodeTitle(item) url:url ? &url : NULL];
    if (!name.length) return;
    NSMutableDictionary *req=[@{@"op":@"update",@"id":item[@"id"],@"title":name} mutableCopy];
    if (url) req[@"url"]=url;
    if (!libraryFailed(LibraryRequest(req))) [self reload];
}
-(void)deleteSelection:(id)sender { [self deleteItem:self.selection]; }
-(void)deleteItem:(NSDictionary *)item {
    item=[self nodeFor:item];
    if (!item) return;
    NSUInteger count=0;
    NSMutableArray *stack=[NSMutableArray arrayWithArray:isFolder(item) ? item[@"children"] ?: @[] : @[]];
    while (stack.count) {
        NSDictionary *n=stack.lastObject; [stack removeLastObject]; count++;
        if (isFolder(n)) [stack addObjectsFromArray:n[@"children"]];
    }
    if (count && !libraryConfirm([NSString stringWithFormat:@"Delete “%@” and the %lu %@ inside it?",nodeTitle(item),(unsigned long)count,count==1 ? @"item" : @"items"],@"You can undo this until you delete something else.",@"Delete")) return;
    NSDictionary *reply=LibraryRequest(@{@"op":@"remove",@"id":item[@"id"]});
    if (libraryFailed(reply)) return;
    [self.window.undoManager registerUndoWithTarget:self selector:@selector(undo:) object:nil];
    [self.window.undoManager setActionName:@"Delete Bookmark"];
    [self reload];
    self.status.stringValue=[NSString stringWithFormat:@"Deleted “%@”. Choose Undo to restore it.",nodeTitle(item)];
}
-(void)undo:(id)sender {
    if (libraryFailed(LibraryRequest(@{@"op":@"undo"}))) return;
    [self reload];
    self.status.stringValue=@"Restored.";
}
-(void)windowWillClose:(NSNotification *)notification { if (manager==self) manager=nil; }
@end

NSWindow *LibraryShowManager(void) {
    if (!manager) manager=[LibraryManager new];
    else [manager reload];
    present(manager.window);
    return manager.window;
}

#pragma mark - History

@interface LibraryHistory : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate>
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,strong) LibraryTable *table;
@property(nonatomic,strong) NSSearchField *search;
@property(nonatomic,strong) NSTextField *status;
@property(nonatomic,strong) NSButton *deleteButton, *siteButton;
@property(nonatomic,copy) NSArray *entries;
// `dates` formats the time on a row; day headings share its locale and zone.
@property(nonatomic,strong) NSDateFormatter *dates;
// Table rows are the entries plus one heading before each day's first visit.
// Only the headings' row numbers and titles are kept.
@property(nonatomic,copy) NSIndexSet *headings;
@property(nonatomic,copy) NSArray<NSString *> *days;
@property(nonatomic,strong) NSDate *now;   // Set by tests; nil is the clock.
@property(nonatomic,strong) id dayObserver;
@end

static LibraryHistory *history;
static const NSUInteger HistoryRows=1000;
static const NSUInteger HistoryScan=5000;   // The most one library reply holds.

// As Delete Site and Chrome's host: search match: a site and its subdomains.
static BOOL hostWithin(NSString *host, NSString *site) {
    if (![host isKindOfClass:NSString.class] || !site.length) return NO;
    return [host isEqual:site] || [host hasSuffix:[@"." stringByAppendingString:site]];
}
static NSArray *historyWithin(NSArray *entries, NSString *site) {
    return [entries objectsAtIndexes:[entries indexesOfObjectsPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) { return hostWithin(e[@"host"],site); }]];
}
// The site in a lone host: term, which More from This Site searches for.
static NSString *historySite(NSString *query) {
    query=[query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].lowercaseString;
    if (![query hasPrefix:@"host:"] || [query containsString:@" "]) return nil;
    NSString *site=[query substringFromIndex:5];
    return site.length ? site : nil;
}
// Whether any visit to the site or a subdomain is left. The library matches
// text anywhere in a title or address, so a small reply is tried first. If
// even the largest one cannot settle it, the site counts as still visited.
static BOOL historyHasSite(NSString *site) {
    for (NSNumber *limit in @[@50,@(HistoryScan)]) {
        NSArray *entries=LibraryRequest(@{@"op":@"history",@"query":site,@"limit":limit})[@"entries"];
        if (![entries isKindOfClass:NSArray.class] || historyWithin(entries,site).count) return YES;
        if (entries.count<limit.unsignedIntegerValue) return NO;
    }
    return YES;
}
// Each check reads the whole history, so a large delete spreads them over run
// loop turns to keep the window responsive.
static void historyForget(NSArray<NSString *> *sites) {
    if (!sites.count || !libraryHistoryCleared) return;
    if (!historyHasSite(sites[0])) libraryHistoryCleared(sites[0]);
    if (sites.count>1) dispatch_async(dispatch_get_main_queue(), ^{
        historyForget([sites subarrayWithRange:NSMakeRange(1,sites.count-1)]);
    });
}

@implementation LibraryHistory
-(instancetype)init {
    if (!(self=[super init])) return nil;
    self.window=libraryWindow(@"History",NSMakeSize(820,540),@"LibraryHistory");
    self.window.delegate=self;
    self.dates=[NSDateFormatter new];
    self.dates.dateStyle=NSDateFormatterNoStyle;
    self.dates.timeStyle=NSDateFormatterShortStyle;
    NSView *root=self.window.contentView;
    CGFloat w=NSWidth(root.bounds), h=NSHeight(root.bounds);
    self.search=[[NSSearchField alloc] initWithFrame:NSMakeRect(12,h-38,280,26)];
    self.search.placeholderString=@"Search history";
    self.search.delegate=self;
    self.search.autoresizingMask=NSViewMinYMargin;
    [root addSubview:self.search];
    NSArray *buttons=@[@[@"Delete Selected",@"deleteSelected:"],@[@"Delete Site…",@"deleteSite:"],@[@"Clear Browsing Data…",@"clearData:"]];
    CGFloat x=w-12;
    for (NSArray *spec in buttons.reverseObjectEnumerator) {
        NSButton *b=libraryButton(spec[0],self,NSSelectorFromString(spec[1]),NSZeroRect);
        [b sizeToFit];
        x-=NSWidth(b.frame)+4;
        b.frame=NSMakeRect(x,h-40,NSWidth(b.frame)+4,30);
        b.autoresizingMask=NSViewMinXMargin|NSViewMinYMargin;
        x-=6;
        [root addSubview:b];
        if ([spec[1] isEqual:@"deleteSelected:"]) self.deleteButton=b;
        if ([spec[1] isEqual:@"deleteSite:"]) self.siteButton=b;
    }
    self.table=[[LibraryTable alloc] initWithFrame:NSZeroRect];
    [self.table addTableColumn:libraryColumn(@"time",@"Time",90)];
    [self.table addTableColumn:libraryColumn(@"title",@"Title",440)];
    [self.table addTableColumn:libraryColumn(@"host",@"Site",220)];
    self.table.dataSource=self;
    self.table.delegate=self;
    self.table.allowsMultipleSelection=YES;
    self.table.usesAlternatingRowBackgroundColors=YES;
    self.table.target=self;
    self.table.doubleAction=@selector(open:);
    __weak LibraryHistory *weak=self;
    self.table.onDelete=^{ [weak deleteSelected:nil]; };
    self.table.rowMenu=^NSMenu *(NSInteger row) { return [weak menuForEntry:[weak entryAtRow:row]]; };
    self.table.floatsGroupRows=NO;   // Headings scroll with their visits, as in Chrome.
    // The system posts this once at midnight, so "Today" stays right in an open window.
    self.dayObserver=[NSNotificationCenter.defaultCenter addObserverForName:NSCalendarDayChangedNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { [weak reload]; }];
    [root addSubview:libraryScroll(self.table,NSMakeRect(12,34,w-24,h-82))];
    self.status=libraryLabel(@"",NSMakeRect(14,9,w-28,18));
    self.status.textColor=NSColor.secondaryLabelColor;
    self.status.autoresizingMask=NSViewWidthSizable|NSViewMaxYMargin;
    [root addSubview:self.status];
    [self reload];
    return self;
}
// Chrome's heading: "Today - Tuesday, December 23, 2025", with the relative
// word for today and yesterday only. The system supplies words and formats.
-(void)groupByDay {
    NSCalendar *calendar=[NSCalendar.currentCalendar copy];
    calendar.timeZone=self.dates.timeZone;
    NSDateFormatter *full=[NSDateFormatter new], *relative=[NSDateFormatter new];
    for (NSDateFormatter *f in @[full,relative]) {
        f.locale=self.dates.locale;
        f.timeZone=self.dates.timeZone;
        f.dateStyle=NSDateFormatterFullStyle;
        f.timeStyle=NSDateFormatterNoStyle;
        f.formattingContext=NSFormattingContextBeginningOfSentence;
    }
    relative.doesRelativeDateFormatting=YES;
    NSDate *today=[calendar startOfDayForDate:self.now ?: NSDate.date];
    NSDate *yesterday=[calendar dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:today options:0];
    NSMutableIndexSet *headings=[NSMutableIndexSet indexSet];
    NSMutableArray *days=[NSMutableArray array];
    NSTimeInterval start=0, end=0;
    NSUInteger i=0;
    for (NSDictionary *e in self.entries) {
        NSTimeInterval time=[e[@"time_us"] doubleValue]/1e6;
        if (!days.count || time<start || time>=end) {
            NSDate *day=nil;
            NSTimeInterval length=0;
            [calendar rangeOfUnit:NSCalendarUnitDay startDate:&day interval:&length forDate:[NSDate dateWithTimeIntervalSince1970:time]];
            start=day.timeIntervalSince1970; end=start+length;
            NSString *title=[full stringFromDate:day];
            // The relative words come from the real clock, whatever day it is.
            NSInteger back=[day isEqual:today] ? 0 : [day isEqual:yesterday] ? 1 : -1;
            if (back>=0) title=[NSString stringWithFormat:@"%@ - %@",
                [relative stringFromDate:[calendar dateByAddingUnit:NSCalendarUnitDay value:-back toDate:NSDate.date options:0]],title];
            [headings addIndex:i+days.count];
            [days addObject:title];
        }
        i++;
    }
    self.headings=headings;
    self.days=days;
}
// Nil for a day heading or no row.
-(NSDictionary *)entryAtRow:(NSInteger)row {
    if (row<0 || [self.headings containsIndex:row]) return nil;
    NSUInteger i=row-[self.headings countOfIndexesInRange:NSMakeRange(0,row)];
    return i<self.entries.count ? self.entries[i] : nil;
}
-(NSArray<NSDictionary *> *)selectedEntries {
    NSMutableArray *out=[NSMutableArray array];
    [self.table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        NSDictionary *e=[self entryAtRow:row];
        if (e) [out addObject:e];
    }];
    return out;
}
-(void)reload {
    NSString *query=self.search.stringValue ?: @"", *site=historySite(query);
    NSDictionary *reply=LibraryRequest(@{@"op":@"history",@"query":site ?: query,@"limit":@(site ? HistoryScan : HistoryRows)});
    if (reply[@"error"]) { self.status.stringValue=reply[@"error"]; return; }
    NSSet *selected=[NSSet setWithArray:[self.selectedEntries valueForKey:@"id"]];
    NSArray *entries=reply[@"entries"];
    if (site) {
        entries=historyWithin(entries,site);
        if (entries.count>HistoryRows) entries=[entries subarrayWithRange:NSMakeRange(0,HistoryRows)];
    }
    self.entries=entries;
    [self groupByDay];
    [self.table reloadData];
    NSMutableIndexSet *keep=[NSMutableIndexSet indexSet];
    if (selected.count) {
        NSUInteger row=0;
        for (NSDictionary *e in self.entries) {
            if ([self.headings containsIndex:row]) row++;
            if ([selected containsObject:e[@"id"]]) [keep addIndex:row];
            row++;
        }
    }
    [self.table selectRowIndexes:keep byExtendingSelection:NO];
    NSUInteger n=self.entries.count;
    if (!n) self.status.stringValue=self.search.stringValue.length ? @"No matching visits." : @"No history.";
    else self.status.stringValue=[NSString stringWithFormat:@"%@%lu %@ shown%@",n>=HistoryRows ? @"Latest " : @"",(unsigned long)n,n==1 ? @"visit" : @"visits",
        self.search.stringValue.length ? @" for this search" : @""];
    [self updateButtons];
}
-(void)updateButtons {
    self.deleteButton.enabled=self.siteButton.enabled=self.table.selectedRowIndexes.count>0;
}
-(void)controlTextDidChange:(NSNotification *)notification { [self reload]; }
-(void)tableViewSelectionDidChange:(NSNotification *)notification { [self updateButtons]; }
-(NSInteger)numberOfRowsInTableView:(NSTableView *)view { return self.entries.count+self.headings.count; }
-(BOOL)tableView:(NSTableView *)view isGroupRow:(NSInteger)row { return [self.headings containsIndex:row]; }
-(BOOL)tableView:(NSTableView *)view shouldSelectRow:(NSInteger)row { return ![self.headings containsIndex:row]; }
-(NSView *)tableView:(NSTableView *)view viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSDictionary *e=[self entryAtRow:row];
    if (!e) {
        NSUInteger day=[self.headings countOfIndexesInRange:NSMakeRange(0,row)];
        NSTableCellView *cell=libraryCell(view,@"day",day<self.days.count ? self.days[day] : @"",nil,NO);
        cell.textField.font=[NSFont boldSystemFontOfSize:NSFont.systemFontSize];
        return cell;
    }
    if ([column.identifier isEqual:@"time"]) {
        NSDate *date=[NSDate dateWithTimeIntervalSince1970:[e[@"time_us"] doubleValue]/1e6];
        return libraryCell(view,@"time",[self.dates stringFromDate:date],nil,YES);
    }
    if ([column.identifier isEqual:@"host"]) return libraryCell(view,@"host",e[@"host"],nil,YES);
    NSString *title=[e[@"title"] length] ? e[@"title"] : e[@"url"];
    NSTableCellView *cell=libraryCell(view,@"title",title,ShellSiteIcon(e[@"url"]),NO);
    cell.toolTip=e[@"url"];
    return cell;
}
-(void)open:(id)sender {
    NSDictionary *e=[self entryAtRow:self.table.clickedRow];
    if (e && libraryOpener) libraryOpener(e[@"url"]);
}
-(NSMenu *)menuForEntry:(NSDictionary *)entry {
    if (!entry) return nil;
    NSMenu *menu=[NSMenu new];
    menu.autoenablesItems=NO;
    libraryRowItem(menu,@"Open in New Tab",self,@selector(openRow:),entry).enabled=libraryOpener!=nil;
    libraryRowItem(menu,@"Copy Link",self,@selector(copyRow:),entry);
    [menu addItem:NSMenuItem.separatorItem];
    // Chrome hides this when the list already shows just that site. A local
    // file has no site.
    NSString *host=entry[@"host"];
    if (host.length && ![historySite(self.search.stringValue) isEqual:host])
        libraryRowItem(menu,@"More from This Site",self,@selector(moreFromSite:),entry);
    libraryRowItem(menu,@"Remove from History",self,@selector(removeRow:),entry);
    return menu;
}
-(void)openRow:(NSMenuItem *)sender { if (libraryOpener) libraryOpener(sender.representedObject[@"url"]); }
-(void)copyRow:(NSMenuItem *)sender { libraryCopy(sender.representedObject[@"url"]); }
-(void)moreFromSite:(NSMenuItem *)sender {
    self.search.stringValue=[@"host:" stringByAppendingString:sender.representedObject[@"host"]];
    [self reload];
    [self.table scrollRowToVisible:0];
}
// The clicked visit only, even inside a larger selection, as in Chrome.
-(void)removeRow:(NSMenuItem *)sender { [self deleteEntries:@[sender.representedObject]]; }
-(void)deleteSelected:(id)sender {
    NSArray *entries=self.selectedEntries;
    if (!entries.count) return;
    if (entries.count>1 && !libraryConfirm([NSString stringWithFormat:@"Delete %lu selected visits?",(unsigned long)entries.count],@"This cannot be undone.",@"Delete")) return;
    [self deleteEntries:entries];
}
-(void)deleteEntries:(NSArray *)entries {
    NSDictionary *reply=LibraryRequest(@{@"op":@"history-delete",@"ids":[entries valueForKey:@"id"],@"urls":[entries valueForKey:@"url"]});
    if (libraryFailed(reply)) return;
    [self reload];
    [self forgetSitesOf:entries];
    self.status.stringValue=[NSString stringWithFormat:@"Deleted %@ %@.",reply[@"deleted"],[reply[@"deleted"] integerValue]==1 ? @"visit" : @"visits"];
}
// A site whose last visit went leaves no per-site state behind. The host
// forgets subdomains too, so a site with visited subdomains is kept.
-(void)forgetSitesOf:(NSArray *)deleted {
    NSMutableSet *sites=[NSMutableSet setWithArray:[deleted valueForKey:@"host"]];
    [sites removeObject:@""];
    // Visits still listed answer for most sites without a request.
    [sites minusSet:[NSSet setWithArray:[self.entries valueForKey:@"host"]]];
    historyForget(sites.allObjects);
}
-(void)deleteSite:(id)sender {
    NSDictionary *entry=[self entryAtRow:self.table.selectedRow];
    if (!entry) return;
    NSString *host=entry[@"host"];
    if ([host hasPrefix:@"www."]) host=[host substringFromIndex:4];
    if (!host.length) { libraryNotice(@"This visit has no site to delete."); return; }
    if (!libraryConfirm([NSString stringWithFormat:@"Delete all history from %@?",host],@"Visits to its subdomains are deleted too. This cannot be undone.",@"Delete")) return;
    NSDictionary *reply=LibraryRequest(@{@"op":@"history-delete-site",@"host":host});
    if (libraryFailed(reply)) return;
    if (libraryHistoryCleared) libraryHistoryCleared(host);
    [self reload];
    self.status.stringValue=[NSString stringWithFormat:@"Deleted %@ visits from %@.",reply[@"deleted"],host];
}
-(void)clearData:(id)sender { LibraryShowClearData(); }
-(void)windowWillClose:(NSNotification *)notification {
    [NSNotificationCenter.defaultCenter removeObserver:self.dayObserver];
    if (history==self) history=nil;
}
@end

NSWindow *LibraryShowHistory(void) {
    if (!history) history=[LibraryHistory new];
    else [history reload];
    present(history.window);
    return history.window;
}

#pragma mark - Import preview

@interface LibraryImporter : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate, NSWindowDelegate>
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,copy) NSDictionary *preview;
@property(nonatomic,copy) NSString *folderTitle;
@property(nonatomic,strong) NSOutlineView *outline;
@property(nonatomic,strong) NSPopUpButton *target, *duplicates;
@property(nonatomic,strong) NSButton *restore, *importButton;
@property(nonatomic,strong) NSTextField *summary, *duplicateLabel;
@property(nonatomic) BOOL committed;
@end

static LibraryImporter *importer;

@implementation LibraryImporter
-(instancetype)initWithPreview:(NSDictionary *)preview file:(NSString *)file folderTitle:(NSString *)folderTitle {
    if (!(self=[super init])) return nil;
    self.preview=preview;
    self.folderTitle=folderTitle;
    self.window=libraryWindow(@"Import Bookmarks",NSMakeSize(640,540),nil);
    self.window.delegate=self;
    NSView *root=self.window.contentView;
    CGFloat w=NSWidth(root.bounds), h=NSHeight(root.bounds);
    NSTextField *heading=libraryLabel([NSString stringWithFormat:@"Import from “%@”",file],NSMakeRect(16,h-36,w-32,20));
    heading.font=[NSFont boldSystemFontOfSize:14];
    heading.autoresizingMask=NSViewWidthSizable|NSViewMinYMargin;
    [root addSubview:heading];
    NSDictionary *counts=preview[@"counts"];
    NSMutableString *info=[NSMutableString stringWithFormat:@"%@ file with %@ bookmarks in %@ folders.",
        [preview[@"format"] isEqual:@"html"] ? @"HTML export" : @"Chrome bookmarks",counts[@"bookmarks"],counts[@"folders"]];
    NSUInteger skipped=0;
    for (NSDictionary *warning in preview[@"warnings"]) skipped+=[warning[@"count"] unsignedIntegerValue];
    if (skipped) {
        NSMutableArray *parts=[NSMutableArray array];
        for (NSDictionary *warning in preview[@"warnings"]) [parts addObject:[NSString stringWithFormat:@"%@ (%@)",warning[@"message"],warning[@"count"]]];
        [info appendFormat:@" %lu %@ skipped: %@.",(unsigned long)skipped,skipped==1 ? @"entry" : @"entries",[parts componentsJoinedByString:@", "]];
    }
    if ([preview[@"truncated"] boolValue]) [info appendString:@" Only the first 2,000 items are listed below."];
    NSTextField *details=[NSTextField wrappingLabelWithString:info];
    details.frame=NSMakeRect(16,h-78,w-32,36);
    details.textColor=NSColor.secondaryLabelColor;
    details.autoresizingMask=NSViewWidthSizable|NSViewMinYMargin;
    [root addSubview:details];
    self.outline=[[NSOutlineView alloc] initWithFrame:NSZeroRect];
    NSTableColumn *name=libraryColumn(@"name",@"Name",280), *url=libraryColumn(@"url",@"Address",300);
    [self.outline addTableColumn:name];
    [self.outline addTableColumn:url];
    self.outline.outlineTableColumn=name;
    self.outline.dataSource=self;
    self.outline.delegate=self;
    self.outline.usesAlternatingRowBackgroundColors=YES;
    [root addSubview:libraryScroll(self.outline,NSMakeRect(16,196,w-32,h-284))];
    [self.outline reloadData];
    for (id item in preview[@"tree"]) [self.outline expandItem:item];

    CGFloat y=158;
    NSTextField *dest=libraryLabel(@"Add to",NSMakeRect(16,y+4,110,18));
    dest.autoresizingMask=NSViewMaxYMargin;
    [root addSubview:dest];
    self.target=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(130,y,w-146,26) pullsDown:NO];
    self.target.autoresizingMask=NSViewWidthSizable|NSViewMaxYMargin;
    [self.target addItemWithTitle:[NSString stringWithFormat:@"New folder “%@”",folderTitle]];
    self.target.lastItem.representedObject=@"new-folder";
    [self.target addItemWithTitle:@"Top level"];
    self.target.lastItem.representedObject=@"root";
    NSArray *folders=LibraryRequest(@{@"op":@"tree"})[@"folders"];
    if ([folders isKindOfClass:NSArray.class] && folders.count) {
        [self.target.menu addItem:NSMenuItem.separatorItem];
        for (NSDictionary *f in folders) {
            [self.target addItemWithTitle:@""];
            self.target.lastItem.title=nodeTitle(f);
            self.target.lastItem.indentationLevel=MIN([f[@"depth"] integerValue],12);
            self.target.lastItem.representedObject=f[@"id"];
            self.target.lastItem.image=[NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:nil];
        }
    }
    // Merging into an empty library cannot disturb existing order.
    [self.target selectItemAtIndex:[preview[@"library_empty"] boolValue] ? 1 : 0];
    self.target.target=self;
    self.target.action=@selector(optionsChanged:);
    [root addSubview:self.target];
    y-=32;
    self.duplicateLabel=libraryLabel(@"",NSMakeRect(16,y+4,110,18));
    self.duplicateLabel.autoresizingMask=NSViewMaxYMargin;
    [root addSubview:self.duplicateLabel];
    self.duplicates=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(130,y,220,26) pullsDown:NO];
    [self.duplicates addItemsWithTitles:@[@"Skip them",@"Import anyway"]];
    self.duplicates.autoresizingMask=NSViewMaxYMargin;
    self.duplicates.target=self;
    self.duplicates.action=@selector(optionsChanged:);
    [root addSubview:self.duplicates];
    y-=28;
    NSUInteger deleted=[preview[@"deleted_imports"] unsignedIntegerValue];
    self.restore=[NSButton checkboxWithTitle:[NSString stringWithFormat:@"Restore %lu %@ deleted after an earlier import",(unsigned long)deleted,deleted==1 ? @"item" : @"items"] target:self action:@selector(optionsChanged:)];
    self.restore.frame=NSMakeRect(128,y,w-144,20);
    self.restore.autoresizingMask=NSViewMaxYMargin;
    self.restore.hidden=deleted==0;
    [root addSubview:self.restore];
    y-=30;
    self.summary=libraryLabel(@"",NSMakeRect(16,y,w-32,18));
    self.summary.font=[NSFont boldSystemFontOfSize:12];
    self.summary.autoresizingMask=NSViewWidthSizable|NSViewMaxYMargin;
    [root addSubview:self.summary];
    NSTextField *privacy=[NSTextField wrappingLabelWithString:@"Bookmarks are stored unencrypted on this Mac. Addresses can contain sign-in tokens."];
    privacy.frame=NSMakeRect(16,14,w-250,34);
    privacy.font=[NSFont systemFontOfSize:11];
    privacy.textColor=NSColor.secondaryLabelColor;
    privacy.autoresizingMask=NSViewWidthSizable|NSViewMaxYMargin;
    [root addSubview:privacy];
    NSButton *cancel=libraryButton(@"Cancel",self,@selector(cancel:),NSMakeRect(w-218,16,96,30));
    cancel.keyEquivalent=@"\e";
    self.importButton=libraryButton(@"Import",self,@selector(commit:),NSMakeRect(w-114,16,98,30));
    self.importButton.keyEquivalent=@"\r";
    for (NSButton *b in @[cancel,self.importButton]) { b.autoresizingMask=NSViewMinXMargin|NSViewMaxYMargin; [root addSubview:b]; }
    [self showReport:preview[@"report"]];
    [self optionsChanged:nil];
    return self;
}
-(NSDictionary *)options {
    id target=self.target.selectedItem.representedObject;
    NSMutableDictionary *o=[@{@"skip_duplicates":@(self.duplicates.indexOfSelectedItem==0),@"restore_deleted":@(self.restore.state==NSControlStateValueOn),
        @"folder_title":self.folderTitle} mutableCopy];
    if ([target isKindOfClass:NSNumber.class]) { o[@"target"]=@"folder"; o[@"folder"]=target; }
    else o[@"target"]=target ?: @"new-folder";
    return o;
}
-(void)showReport:(NSDictionary *)r {
    if (![r isKindOfClass:NSDictionary.class]) return;
    NSUInteger dupes=[r[@"duplicates"] unsignedIntegerValue], adds=[r[@"bookmarks"] unsignedIntegerValue], folders=[r[@"folders"] unsignedIntegerValue];
    self.duplicateLabel.stringValue=[NSString stringWithFormat:@"%lu already saved",(unsigned long)dupes];
    self.duplicateLabel.hidden=self.duplicates.hidden=dupes==0;
    NSMutableArray *parts=[NSMutableArray arrayWithObject:[NSString stringWithFormat:@"Adds %lu %@ and %lu %@.",(unsigned long)adds,adds==1 ? @"bookmark" : @"bookmarks",(unsigned long)folders,folders==1 ? @"folder" : @"folders"]];
    if ([r[@"already_imported"] unsignedIntegerValue]) [parts addObject:[NSString stringWithFormat:@"%@ already imported.",r[@"already_imported"]]];
    if ([r[@"deleted"] unsignedIntegerValue] && self.restore.state!=NSControlStateValueOn) [parts addObject:[NSString stringWithFormat:@"%@ deleted earlier, skipped.",r[@"deleted"]]];
    self.summary.stringValue=[parts componentsJoinedByString:@" "];
    self.importButton.enabled=adds+folders>0;
}
-(void)optionsChanged:(id)sender {
    NSMutableDictionary *req=[self.options mutableCopy];
    req[@"op"]=@"import-plan";
    NSDictionary *reply=LibraryRequest(req);
    if (reply[@"error"]) { self.summary.stringValue=reply[@"error"]; self.importButton.enabled=NO; return; }
    [self showReport:reply[@"report"]];
}
-(void)commit:(id)sender {
    NSMutableDictionary *req=[self.options mutableCopy];
    req[@"op"]=@"import-commit";
    NSDictionary *reply=LibraryRequest(req);
    if (libraryFailed(reply)) return;
    self.committed=YES;
    [self.window close];
    NSUInteger n=[reply[@"report"][@"bookmarks"] unsignedIntegerValue];
    libraryNotice([NSString stringWithFormat:@"Imported %lu %@.",(unsigned long)n,n==1 ? @"bookmark" : @"bookmarks"]);
}
-(void)cancel:(id)sender { [self.window close]; }
-(void)windowWillClose:(NSNotification *)notification {
    if (!self.committed) LibraryRequest(@{@"op":@"import-cancel"});
    if (importer==self) importer=nil;
}
-(NSArray *)childrenOf:(NSDictionary *)item { return item ? (isFolder(item) ? item[@"children"] : @[]) : self.preview[@"tree"]; }
-(NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item { return [self childrenOf:item].count; }
-(id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item { return [self childrenOf:item][index]; }
-(BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item { return isFolder(item); }
-(NSView *)outlineView:(NSOutlineView *)view viewForTableColumn:(NSTableColumn *)column item:(NSDictionary *)item {
    if ([column.identifier isEqual:@"url"]) return libraryCell(view,@"url",item[@"url"] ?: @"",nil,YES);
    return libraryCell(view,@"name",nodeTitle(item),nodeIcon(item),NO);
}
@end

NSWindow *LibraryShowImportPreview(NSString *path) {
    NSDateFormatter *day=[NSDateFormatter new];
    day.dateFormat=@"yyyy-MM-dd";
    NSString *file=path.lastPathComponent;
    NSString *folder=[NSString stringWithFormat:@"Imported – %@ – %@",file,[day stringFromDate:NSDate.date]];
    NSDictionary *reply=LibraryRequest(@{@"op":@"import-preview",@"path":path,@"folder_title":folder});
    if (libraryFailed(reply)) return nil;
    [importer.window close];
    importer=[[LibraryImporter alloc] initWithPreview:reply file:file folderTitle:folder];
    present(importer.window);
    return importer.window;
}

void LibraryImport(void) {
    NSOpenPanel *panel=[NSOpenPanel openPanel];
    panel.message=@"Choose a bookmarks HTML export or a Chrome Bookmarks file. Nothing is imported until you confirm.";
    panel.prompt=@"Preview";
    panel.canChooseDirectories=NO;
    panel.allowsMultipleSelection=NO;
    if ([panel runModal]==NSModalResponseOK && panel.URL.isFileURL) LibraryShowImportPreview(panel.URL.path);
}

#pragma mark - Clear Browsing Data

@interface LibraryClearData : NSObject <NSWindowDelegate>
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,strong) NSPopUpButton *range;
@property(nonatomic,strong) NSButton *historyBox, *cookiesBox, *cacheBox, *clearButton;
@end

static LibraryClearData *clearData;
static const NSTimeInterval ClearRanges[]={3600,86400,7*86400,28*86400,0};

@implementation LibraryClearData
-(instancetype)init {
    if (!(self=[super init])) return nil;
    self.window=libraryWindow(@"Clear Browsing Data",NSMakeSize(460,316),nil);
    self.window.styleMask&=~NSWindowStyleMaskResizable;
    self.window.delegate=self;
    NSView *root=self.window.contentView;
    [root addSubview:libraryLabel(@"Time range",NSMakeRect(20,270,90,18))];
    self.range=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(114,264,200,26) pullsDown:NO];
    [self.range addItemsWithTitles:@[@"Last hour",@"Last 24 hours",@"Last 7 days",@"Last 4 weeks",@"All time"]];
    [root addSubview:self.range];
    self.historyBox=[NSButton checkboxWithTitle:@"Browsing history" target:self action:@selector(changed:)];
    self.historyBox.state=NSControlStateValueOn;
    self.historyBox.frame=NSMakeRect(18,224,420,20);
    [root addSubview:self.historyBox];
    NSTextField *historyNote=libraryLabel(@"Visits and address suggestions in the selected range.",NSMakeRect(40,206,400,16));
    BOOL web=libraryClearer!=nil;
    self.cookiesBox=[NSButton checkboxWithTitle:@"Cookies and other site data" target:self action:@selector(changed:)];
    self.cookiesBox.frame=NSMakeRect(18,176,420,20);
    NSTextField *cookieNote=libraryLabel(web ? @"Signs you out of most sites, including Google and ChatGPT." : @"Not available in this build.",NSMakeRect(40,158,400,16));
    self.cacheBox=[NSButton checkboxWithTitle:@"Cached images and files" target:self action:@selector(changed:)];
    self.cacheBox.frame=NSMakeRect(18,128,420,20);
    NSTextField *cacheNote=libraryLabel(web ? @"Some sites may load more slowly next time." : @"Not available in this build.",NSMakeRect(40,110,400,16));
    for (NSButton *b in @[self.cookiesBox,self.cacheBox]) { b.enabled=web; [root addSubview:b]; }
    for (NSTextField *note in @[historyNote,cookieNote,cacheNote]) {
        note.font=[NSFont systemFontOfSize:11];
        note.textColor=NSColor.secondaryLabelColor;
        [root addSubview:note];
    }
    NSTextField *kept=libraryLabel(@"Any history clear removes saved Back/Forward checkpoints for all time.\nIt also resets every site’s zoom level. Open tabs keep theirs until they reload.\nLive Back/Forward and explicitly saved sessions are kept.\nBookmarks and draft backups are kept.",NSMakeRect(20,48,420,58));
    kept.lineBreakMode=NSLineBreakByWordWrapping;
    kept.maximumNumberOfLines=4;
    kept.font=[NSFont systemFontOfSize:11];
    kept.textColor=NSColor.secondaryLabelColor;
    [root addSubview:kept];
    NSButton *cancel=libraryButton(@"Cancel",self,@selector(cancel:),NSMakeRect(240,16,96,30));
    cancel.keyEquivalent=@"\e";
    self.clearButton=libraryButton(@"Clear Data",self,@selector(clear:),NSMakeRect(344,16,100,30));
    self.clearButton.keyEquivalent=@"\r";
    [root addSubview:cancel];
    [root addSubview:self.clearButton];
    return self;
}
-(void)changed:(id)sender {
    self.clearButton.enabled=self.historyBox.state || self.cookiesBox.state || self.cacheBox.state;
}
-(void)cancel:(id)sender { [self.window close]; }
-(void)clear:(id)sender {
    NSTimeInterval span=ClearRanges[MAX(0,MIN(4,self.range.indexOfSelectedItem))];
    NSDate *since=span>0 ? [NSDate dateWithTimeIntervalSinceNow:-span] : NSDate.distantPast;
    if (self.historyBox.state==NSControlStateValueOn) {
        NSMutableDictionary *req=[@{@"op":@"history-delete-range"} mutableCopy];
        if (span>0) req[@"start_us"]=@((long long)(since.timeIntervalSince1970*1e6));
        if (libraryFailed(LibraryRequest(req))) return;
        for (NSWindow *w in NSApp.windows)
            if ([w.contentView isKindOfClass:ShellView.class]) [(ShellView *)w.contentView forgetSearches];
        if (libraryHistoryCleared) libraryHistoryCleared(nil);
    }
    BOOL cookies=self.cookiesBox.state==NSControlStateValueOn, cache=self.cacheBox.state==NSControlStateValueOn;
    if ((cookies || cache) && libraryClearer) {
        self.clearButton.enabled=NO;
        NSWindow *window=self.window;
        libraryClearer(cookies,cache,since,^{ [window close]; });
    } else [self.window close];
}
-(void)windowWillClose:(NSNotification *)notification { if (clearData==self) clearData=nil; }
@end

NSWindow *LibraryShowClearData(void) {
    if (!clearData) clearData=[LibraryClearData new];
    present(clearData.window);
    return clearData.window;
}

void LibrarySiteIconsChanged(void) {
    for (NSTableView *table in @[manager.outline ?: NSNull.null,history.table ?: NSNull.null]) {
        if (![table isKindOfClass:NSTableView.class]) continue;
        NSInteger column=[table columnWithIdentifier:table==history.table ? @"title" : @"name"];
        NSRange rows=[table rowsInRect:table.visibleRect];
        if (column>=0 && table.window.visible) [table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:rows]
            columnIndexes:[NSIndexSet indexSetWithIndex:column]];
    }
}
void LibraryRefresh(void) {
    // Called from the host while it may still be handling a request.
    dispatch_async(dispatch_get_main_queue(), ^{
        [manager reload];
        [history reload];
    });
}
