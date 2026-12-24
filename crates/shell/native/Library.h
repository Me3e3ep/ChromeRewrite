#import <AppKit/AppKit.h>

// Native bookmark and history management. Requests and replies are JSON
// objects handled by library::api in Rust. A reply holds either the result or
// {"error": message}. The host never calls back into this file while handling
// a request; LibraryRefresh defers its reload for that reason.
@class ShellView;
typedef void (*LibraryReply)(void *context, const char *json);
typedef bool (*LibraryCall)(const char *request, void *context, LibraryReply reply);
void library_set_bridge(LibraryCall call);
BOOL LibraryAvailable(void);
NSDictionary *LibraryRequest(NSDictionary *request);

// Host hooks. The opener loads a URL in the frontmost browser window. The
// clearer removes WebKit cookies and site data or caches modified since a date.
void LibrarySetOpener(void (^opener)(NSString *url));
void LibrarySetWebsiteDataClearer(void (^clearer)(BOOL cookies, BOOL cache, NSDate *since, void (^done)(void)));
// Called after history is cleared for any range (site nil), after Delete Site
// removes one site's history, or after deleting visits leaves none to a site or
// its subdomains, so the host can forget per-site state.
void LibrarySetHistoryCleared(void (^cleared)(NSString *site));

// Each returns the presented UI so tests can render it offscreen.
NSPopover *LibraryShowEditor(ShellView *shell);
NSViewController *LibraryEditorForReply(NSDictionary *starReply);
NSWindow *LibraryShowManager(void);
NSWindow *LibraryShowHistory(void);
void LibraryImport(void);
NSWindow *LibraryShowImportPreview(NSString *path);
NSWindow *LibraryShowClearData(void);
// Redraw the icons of the visible rows (ShellSiteIcon).
void LibrarySiteIconsChanged(void);
// Reload open library windows after any change, from any window.
void LibraryRefresh(void);
