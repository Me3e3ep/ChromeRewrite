#import <AppKit/AppKit.h>

// The host owns transfers and refreshes this list. The list never deletes files.
typedef NS_ENUM(NSInteger, DownloadState) {
    DownloadActive,
    DownloadDone,
    DownloadFailed,
    DownloadCancelled,
};

@interface DownloadItem : NSObject
@property(nonatomic,copy) NSString *name;
// Nil until WebKit asks for a destination.
@property(nonatomic,copy) NSURL *file;
@property(nonatomic) DownloadState state;
// A negative expected size means unknown.
@property(nonatomic) int64_t received, expected;
@end

@interface DownloadList : NSViewController
@property(nonatomic,copy) NSArray<DownloadItem *> *items;
@property(nonatomic,copy) void (^cancel)(DownloadItem *item);
// Removes finished, failed and cancelled entries. Files stay on disk.
@property(nonatomic,copy) void (^clear)(void);
// Default to NSWorkspace. Tests replace them to avoid launching Finder.
@property(nonatomic,copy) void (^open)(NSURL *file);
@property(nonatomic,copy) void (^reveal)(NSURL *file);
@property(nonatomic,copy) void (^openFolder)(void);
- (void)reload;
@end

NSString *DownloadStatus(DownloadItem *item);
