#import <AppKit/AppKit.h>
#import "DownloadList.h"
#import "Appearance.h"

typedef void (*ShellCommandSink)(const char *line);
void ShellSetCommandSink(ShellCommandSink sink);
NSView *ShellCreateNewTabView(void);
// Where a link click opens, as Chrome does on macOS: "bg" for ⌘ or the middle
// button, "fg" with ⇧ added, "win" for ⇧ alone, nil for the current tab.
NSString *ShellLinkDisposition(NSEventModifierFlags flags, BOOL middle);
@class ShellView;
// The toolbar Downloads button calls this with itself as the anchor. Without
// a handler it opens ~/Downloads in Finder.
typedef void (*ShellDownloadsHandler)(ShellView *shell, NSView *anchor);
void ShellSetDownloadsHandler(ShellDownloadsHandler handler);

@interface ShellView : NSView <NSTextFieldDelegate>
// Bookmark nodes are dictionaries with title, url, and optional children arrays.
@property(nonatomic,copy) NSArray *bookmarkNodes;
@property(nonatomic,copy) NSArray *recentPages;
@property(nonatomic,strong) NSView *content;
@property(nonatomic,copy) void (^findHandler)(NSString *, NSInteger, void (^)(BOOL));
-(void)closeFind;
-(void)setFindLimitReached:(BOOL)limited;
@property(nonatomic,strong) NSTextField *address;
@property(nonatomic,strong) NSButton *siteButton;
@property(nonatomic,strong) id navigationObserver;
@property(nonatomic,copy) void (^stopNavigation)(void);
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
