#import <AppKit/AppKit.h>
#import "DownloadList.h"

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
@end
