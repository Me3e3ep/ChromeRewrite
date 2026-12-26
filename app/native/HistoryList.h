// Entries for the menu on the Back and Forward buttons, read from WebKit's own
// list each time the menu opens. Nothing is copied or stored elsewhere.
//
// Chrome lists up to 12 entries, nearest first (checked 2026-12-23:
// chrome/browser/ui/toolbar/back_forward_menu_model.cc, kMaxHistoryItems).
// Its extra "chapter stops" below those 12 are not built.
//
// WebKit has no call to remove entries, so clearing history marks them here
// instead. A marked entry is never listed and cannot be jumped to. Visiting it
// again, which records a new visit, lists it again.
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import "PageTitle.h"

static const NSUInteger HistoryListMax = 12;

@interface HistoryEntry : NSObject
// Identifies one WebKit entry for this run of the app. It never refers to
// another entry, so a menu left open across a navigation cannot go astray.
@property uint64_t identifier;
@property(copy) NSString *title, *address;
@end
@implementation HistoryEntry
@end

// WebKit keeps one object per entry while the entry exists.
@interface HistoryMark : NSObject
@property uint64_t identifier;
@property NSDate *visited;  // nil: not known, for example a restored entry.
@property BOOL cleared;
@end
@implementation HistoryMark
@end

static HistoryMark *HistoryMarkOf(WKBackForwardListItem *item) {
    static const char key;
    static uint64_t next;
    if (!item) return nil;
    HistoryMark *mark = objc_getAssociatedObject(item, &key);
    if (!mark) {
        mark = [HistoryMark new];
        mark.identifier = ++next;
        objc_setAssociatedObject(item, &key, mark, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return mark;
}

static NSArray<WKBackForwardListItem *> *HistoryItems(WKWebView *web) {
    WKBackForwardList *list = web.backForwardList;
    NSMutableArray *all = [NSMutableArray arrayWithArray:list.backList];
    if (list.currentItem) [all addObject:list.currentItem];
    [all addObjectsFromArray:list.forwardList];
    return all;
}

// Call when a main-frame load commits and again when it finishes, so the time
// is never earlier than the visit the library records.
static void HistoryListVisited(WKWebView *web) {
    HistoryMark *mark = HistoryMarkOf(web.backForwardList.currentItem);
    mark.visited = NSDate.date;
    mark.cleared = NO;
}

static NSString *HistoryTitle(WKBackForwardListItem *item) {
    NSString *title = PageTitleShorten(PageTitleClean(item.title, NO), PageTitleMaxLength);
    if (title.length) return title;
    if ([item.URL.pathExtension.lowercaseString isEqual:@"pdf"]) title = PageTitleForPDF(item.URL, nil);
    return title.length ? title : PageTitleForAddress(item.URL);
}

// Nearest entry first. `currentIsBack` is YES while an error page covers the
// committed page: Back returns to that page, so it heads the Back list.
static NSArray<HistoryEntry *> *HistoryListEntries(WKWebView *web, BOOL forward, BOOL currentIsBack) {
    WKBackForwardList *list = web.backForwardList;
    NSMutableArray<WKBackForwardListItem *> *items = [NSMutableArray array];
    if (forward) [items addObjectsFromArray:list.forwardList];
    else {
        if (currentIsBack && list.currentItem) [items addObject:list.currentItem];
        [items addObjectsFromArray:list.backList.reverseObjectEnumerator.allObjects];
    }
    NSMutableArray *entries = [NSMutableArray array];
    for (WKBackForwardListItem *item in items) {
        if (entries.count == HistoryListMax) break;
        HistoryMark *mark = HistoryMarkOf(item);
        if (mark.cleared) continue;
        HistoryEntry *entry = [HistoryEntry new];
        entry.identifier = mark.identifier;
        entry.title = HistoryTitle(item);
        NSURLComponents *parts = [NSURLComponents componentsWithURL:item.URL resolvingAgainstBaseURL:YES];
        parts.user = parts.password = nil;
        entry.address = parts.string ?: @"";
        [entries addObject:entry];
    }
    return entries;
}

// nil if the entry is gone, belongs to another tab or was cleared.
static WKBackForwardListItem *HistoryListFind(WKWebView *web, uint64_t identifier) {
    for (WKBackForwardListItem *item in HistoryItems(web)) {
        HistoryMark *mark = HistoryMarkOf(item);
        if (mark.identifier == identifier) return mark.cleared ? nil : item;
    }
    return nil;
}
static BOOL HistoryListJump(WKWebView *web, uint64_t identifier) {
    WKBackForwardListItem *item = HistoryListFind(web, identifier);
    if (!item || item == web.backForwardList.currentItem) return NO;
    return [web goToBackForwardListItem:item] != nil;
}

#pragma mark Clearing

static void HistoryListClearWhere(WKWebView *web, BOOL (^match)(WKBackForwardListItem *item, HistoryMark *mark)) {
    for (WKBackForwardListItem *item in HistoryItems(web)) {
        HistoryMark *mark = HistoryMarkOf(item);
        if (match(item, mark)) mark.cleared = YES;
    }
}
// Every range ends now. An entry with no known time counts as inside it.
static void HistoryListClearSince(WKWebView *web, NSDate *since) {
    HistoryListClearWhere(web, ^BOOL(WKBackForwardListItem *item, HistoryMark *mark) {
        return !since || !mark.visited || [mark.visited compare:since] != NSOrderedAscending;
    });
}
// Delete Site covers the host and its subdomains, like the library's delete.
static void HistoryListClearSite(WKWebView *web, NSString *site) {
    NSString *host = site.lowercaseString, *suffix = [@"." stringByAppendingString:host ?: @""];
    HistoryListClearWhere(web, ^BOOL(WKBackForwardListItem *item, HistoryMark *mark) {
        NSString *other = item.URL.host.lowercaseString;
        return !host.length || [other isEqual:host] || [other hasSuffix:suffix];
    });
}
// Selected visits. The library stores addresses without query and fragment,
// so entries are compared the same way and every query variant is hidden.
static NSString *HistoryPlainAddress(NSURL *url) {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
    parts.query = parts.fragment = nil;
    if (!parts.path.length) parts.path = @"/";
    parts.scheme = parts.scheme.lowercaseString;
    parts.host = parts.host.lowercaseString;
    return parts.string ?: @"";
}
static void HistoryListClearAddresses(WKWebView *web, NSArray<NSString *> *addresses) {
    NSMutableSet *plain = [NSMutableSet set];
    for (NSString *address in addresses) {
        NSURL *url = [NSURL URLWithString:address];
        if (url) [plain addObject:HistoryPlainAddress(url)];
    }
    HistoryListClearWhere(web, ^BOOL(WKBackForwardListItem *item, HistoryMark *mark) {
        return [plain containsObject:HistoryPlainAddress(item.URL)];
    });
}
