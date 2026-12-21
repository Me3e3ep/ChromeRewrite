#import <AppKit/AppKit.h>

typedef void (*ShellCommandSink)(const char *line);
void ShellSetCommandSink(ShellCommandSink sink);
NSView *ShellCreateNewTabView(void);

@interface ShellView : NSView <NSTextFieldDelegate>
// Bookmark nodes are dictionaries with title, url, and optional children arrays.
@property(nonatomic,copy) NSArray *bookmarkNodes;
@property(nonatomic,copy) NSArray *recentPages;
@property(nonatomic,strong) NSView *content;
@property(nonatomic,strong) NSTextField *address;
@property(nonatomic,strong) NSButton *siteButton;
@property(nonatomic,copy) void (^showSiteInfo)(ShellView *shell);
@property(nonatomic,strong) NSView *strip;
@property(nonatomic,copy) NSString *wid;
@property(nonatomic,copy) NSString *selected;
@property(nonatomic,copy) NSArray *tabs;
@property(nonatomic) BOOL stripFocus;
@property(nonatomic,copy) NSString *focusedGroup;
@property(nonatomic,strong) id keyMonitor;
-(void)apply:(NSArray *)parts;
-(BOOL)key:(NSEvent *)e;
// Drop this window's typed-search suggestions after history is cleared.
-(void)forgetSearches;
@end
