#import <AppKit/AppKit.h>
#import "DownloadList.h"
#import "Appearance.h"

typedef void (*ShellCommandSink)(const char *line);
void ShellSetCommandSink(ShellCommandSink sink);
// For hosts that enqueue commands and render their result in a single
// dispatch_async block on the main queue. Drops settle behind that block.
void ShellSetQueuedCommandSink(ShellCommandSink sink);
NSView *ShellCreateNewTabView(void);
// Where a link click opens, as Chrome does on macOS: "bg" for ⌘ or the middle
// button, "fg" with ⇧ added, "win" for ⇧ alone, nil for the current tab.
NSString *ShellLinkDisposition(NSEventModifierFlags flags, BOOL middle);
@class ShellView;
// The toolbar Downloads button calls this with itself as the anchor. Without
// a handler it opens ~/Downloads in Finder.
typedef void (*ShellDownloadsHandler)(ShellView *shell, NSView *anchor);
void ShellSetDownloadsHandler(ShellDownloadsHandler handler);

typedef NS_ENUM(NSInteger, ShellSecurityLevel) {
    ShellSecurityNone,       // No chip label: https, local files, loopback http, error pages
    ShellSecurityWarning,    // Grey "Not secure": http (security_state WARNING)
    ShellSecurityDangerous,  // Red "Not secure": certificate error (DANGEROUS)
};
// The selected tab's chip state from its URL, tab state letter and the host's
// certificate error flag.
ShellSecurityLevel ShellSecurityLevelFor(NSString *url, NSString *state, BOOL certificateError);

// Browser preferences (bookmarks bar, last window frame) live in a store
// that answers objectForKey: and setObject:forKey:, such as NSUserDefaults or
// an NSMutableDictionary. Until the app passes one they stay in memory, so
// tests never write a plist.
void ShellUsePreferences(id store);
BOOL ShellShowsBookmarksBar(void);
void ShellSetShowsBookmarksBar(BOOL show);
// Sizes and positions a new browser window as Chrome does: cascaded from the
// frontmost browser window at its size, otherwise at the last saved frame.
// Moving or resizing a browser window (one whose content is a ShellView)
// saves its frame; other windows are only placed.
void ShellPlaceNewWindow(NSWindow *window);

// Real site icons (16 points) for tabs, bookmarks, history and suggestions. The
// source answers from memory with a page's icon, its site's, or nil, and must
// never load anything. Without an icon the shell shows a bundled one or a globe.
typedef NSImage *(*ShellSiteIconSource)(NSString *address);
void ShellSetSiteIconSource(ShellSiteIconSource source);
// Call when the icons of a host changed, or of any host if nil.
void ShellSiteIconsChanged(NSString *host);
// The icon to show for an address, never nil. The globe is a template image.
NSImage *ShellSiteIcon(NSString *address);

@interface ShellView : NSView <NSTextFieldDelegate>
// Bookmark nodes are dictionaries with title, url, and optional children arrays.
@property(nonatomic,copy) NSArray *bookmarkNodes;
@property(nonatomic,copy) NSArray *recentPages;
@property(nonatomic,strong) NSView *content;
// The result reports the active match (1-based, 0 when unknown) and the total:
// 0 for no match, -1 when the count is unavailable. Setting a handler restores
// the Find bar the selected tab had when it was last left.
@property(nonatomic,copy) void (^findHandler)(NSString *, NSInteger, void (^)(NSInteger ordinal, NSInteger total));
-(void)closeFind;
-(void)setFindLimitReached:(BOOL)limited;
@property(nonatomic,strong) NSTextField *address;
@property(nonatomic,strong) NSButton *siteButton;
// Set by the host for the selected page before apply: when its error page is
// for a certificate failure. Shows the red "Not secure" chip.
@property(nonatomic) BOOL certificateError;
// The address the selected page's error page shows, or nil. A failed load
// leaves the tab's address unchanged, so the chip classifies this instead.
@property(nonatomic,copy) NSString *errorURL;
@property(nonatomic,readonly) ShellSecurityLevel securityLevel;
@property(nonatomic,strong) id navigationObserver;
@property(nonatomic,copy) void (^stopNavigation)(void);
// The pages the Back or Forward menu lists, nearest first. Each has identifier
// (a number), title and address. Choosing one sends go, window, tab, identifier.
@property(nonatomic,copy) NSArray<NSDictionary *> *(^historyEntries)(BOOL forward);
@property(nonatomic) BOOL navigationLoading;
-(void)setNavigationBack:(BOOL)back forward:(BOOL)forward loading:(BOOL)loading reload:(BOOL)reload;
@property(nonatomic,copy) void (^showSiteInfo)(ShellView *shell);
@property(nonatomic,strong) NSView *strip;
@property(nonatomic,copy) NSString *wid;
@property(nonatomic,copy) NSString *selected;
@property(nonatomic,copy) NSArray *tabs;
@property(nonatomic) BOOL stripFocus;
@property(nonatomic,copy) NSString *focusedGroup;
@property(nonatomic,strong) id keyMonitor;
// Highlights the Downloads button while any transfer runs.
@property(nonatomic) BOOL downloadsActive;
-(void)apply:(NSArray *)parts;
-(BOOL)key:(NSEvent *)e;
// Shared by AppKit and the isolated WebKit shortcut handler.
-(void)moveSelectedTabBy:(NSInteger)delta;
// Drop this window's typed-search suggestions after history is cleared.
-(void)forgetSearches;
-(void)searchTabs:(id)sender;
-(void)groupCurrentTab:(id)sender;
@end

@interface ShellView (HistoryMenu)
-(NSMenu *)historyMenuForward:(BOOL)forward;
@end

// Two-finger history swipes for native page surfaces. See Swipe.h.
typedef void (^ShellSwipeHandler)(CGFloat amount, NSEventPhase phase, BOOL complete);
typedef void (*ShellSwipeTracker)(NSEvent *event, CGFloat min, CGFloat max, ShellSwipeHandler handler);
// Tests only: enabled overrides the system setting (-1 restores it) and
// tracker replaces -[NSEvent trackSwipeEventWithOptions:…] (NULL restores it).
void ShellSetSwipeTestingHooks(int enabled, ShellSwipeTracker tracker);
@interface ShellView (Swipe)
// YES when the scroll event began a Back or Forward swipe. Swallow it then.
-(BOOL)trackHistorySwipe:(NSEvent *)e;
// Three-finger swipe events. YES when one sent Back or Forward.
-(BOOL)historySwipeWithEvent:(NSEvent *)e;
@end

// The ⋮ menu, bookmarks bar visibility and window title. See ShellMenus.h.
@interface ShellView (Menus)
// The selected page's zoom in percent for the ⋮ menu, or 0 when it cannot zoom.
@property(nonatomic) NSInteger zoomPercent;
// The bookmarks bar shows when the preference is on, and always on new tabs.
@property(nonatomic,readonly) BOOL bookmarksBarVisible;
// Height of the toolbar above the page: 120 pt with the bookmarks bar, else 84.
@property(nonatomic,readonly) CGFloat toolbarHeight;
// Updates the window title and bar visibility after a snapshot.
-(void)menusDidApply;
-(void)toggleBookmarksBar:(id)sender;
// The Downloads list, anchored to the toolbar button (⇧⌘J).
-(void)showDownloads:(id)sender;
@end

// Menu bar actions (nil target) and keyboard focus. See ShellKeyboard.h.
@interface ShellView (Keyboard)
-(void)browserBack:(id)sender;
-(void)browserForward:(id)sender;
-(void)browserReload:(id)sender;
-(void)browserReloadIgnoringCache:(id)sender;
-(void)browserStop:(id)sender;
// Tags 1–8 select that tab and tag 9 the last tab.
-(void)selectTabFromMenu:(NSMenuItem *)item;
-(void)selectNextTab:(id)sender;
-(void)selectPreviousTab:(id)sender;
-(void)showFindBar:(id)sender;
-(void)findNextMatch:(id)sender;
-(void)findPreviousMatch:(id)sender;
-(void)useSelectionForFind:(id)sender;
-(void)selectTabID:(NSString *)tid;
-(void)noteAddressFocusForTab:(NSString *)tid;
// After a tab's view is attached: the address field for blank tabs and tabs
// left while editing it, otherwise the page with its last focused element.
-(void)restoreFocusForSelectedTab;
@end
