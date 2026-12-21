// clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/downloads.m -o /tmp/shell-downloads
// Pass output paths to also write preview PNGs of the list and the active toolbar button.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <assert.h>

static NSArray<NSView *> *find(NSView *root, NSString *identifier) {
    NSMutableArray *found=[NSMutableArray array];
    for (NSView *child in root.subviews) {
        if ([child.identifier isEqual:identifier]) [found addObject:child];
        [found addObjectsFromArray:find(child, identifier)];
    }
    return found;
}

static DownloadItem *item(NSString *name, DownloadState state, int64_t received, int64_t expected, NSURL *file) {
    DownloadItem *i=[DownloadItem new];
    i.name=name; i.state=state; i.received=received; i.expected=expected; i.file=file;
    return i;
}

static ShellView *handled;
static NSView *handledAnchor;
static void recordDownloads(ShellView *shell, NSView *anchor) { handled=shell; handledAnchor=anchor; }

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSString *dir=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *done=[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"lecture-notes.pdf"]];
        assert([[@"synthetic" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:done atomically:YES]);
        NSURL *missing=[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"moved.zip"]];

        DownloadList *list=[DownloadList new];
        // Empty state: one placeholder row, nothing to clear.
        [list view];
        assert(find(list.view,@"cancel").count==0);
        assert(!((NSButton *)find(list.view,@"clear").firstObject).enabled);
        CGFloat emptyHeight=NSHeight(list.view.frame);

        NSArray *items=@[
            item(@"problem-set-3.pdf",DownloadActive,1536000,4096000,nil),
            item(@"dataset.csv",DownloadActive,0,-1,nil),
            item(@"lecture-notes.pdf",DownloadDone,9,9,done),
            item(@"moved.zip",DownloadDone,2,2,missing),
            item(@"slides.key",DownloadFailed,10,100,nil),
        ];
        __block DownloadItem *cancelled=nil;
        __block NSURL *opened=nil, *revealed=nil;
        __block int clears=0, folders=0;
        list.cancel=^(DownloadItem *i) { cancelled=i; };
        list.open=^(NSURL *f) { opened=f; };
        list.reveal=^(NSURL *f) { revealed=f; };
        list.clear=^{ clears++; };
        list.openFolder=^{ folders++; };
        list.items=items;

        NSArray<NSTextField *> *status=(NSArray *)find(list.view,@"status");
        assert(status.count==5);
        assert([status[0].stringValue containsString:@" of "]);
        assert([status[1].stringValue isEqual:@"Starting…"]);
        assert([status[2].stringValue hasPrefix:@"Done · "]);
        assert([status[3].stringValue isEqual:@"Moved or deleted"]);
        assert([status[4].stringValue isEqual:@"Failed"]);
        item(@"x",DownloadCancelled,0,0,nil);
        assert([DownloadStatus(item(@"x",DownloadCancelled,0,0,nil)) isEqual:@"Cancelled"]);
        assert([DownloadStatus(item(@"x",DownloadActive,2048,-1,nil)) hasPrefix:@"2"]);

        // Only active rows offer cancel; only present finished files offer open and reveal.
        NSArray<NSButton *> *cancels=(NSArray *)find(list.view,@"cancel");
        assert(cancels.count==2);
        [cancels[1] performClick:nil];
        assert(cancelled==items[1]);
        NSArray<NSButton *> *opens=(NSArray *)find(list.view,@"open");
        NSArray<NSButton *> *reveals=(NSArray *)find(list.view,@"reveal");
        assert(opens.count==1 && reveals.count==1);
        assert([opens[0].accessibilityLabel isEqual:@"Open lecture-notes.pdf"]);
        [opens[0] performClick:nil];
        [reveals[0] performClick:nil];
        assert([opened isEqual:done] && [revealed isEqual:done]);
        NSButton *clear=(NSButton *)find(list.view,@"clear").firstObject;
        assert(clear.enabled);
        [clear performClick:nil];
        [(NSButton *)find(list.view,@"folder").firstObject performClick:nil];
        assert(clears==1 && folders==1);
        // The list never touches files itself.
        assert([NSFileManager.defaultManager fileExistsAtPath:done.path]);

        // Five rows are visible at most; more scroll.
        CGFloat fiveHeight=NSHeight(list.view.frame);
        assert(fiveHeight>emptyHeight);
        NSMutableArray *many=[items mutableCopy];
        [many addObject:item(@"extra-1.txt",DownloadDone,1,1,done)];
        [many addObject:item(@"extra-2.txt",DownloadDone,1,1,done)];
        list.items=many;
        assert(NSHeight(list.view.frame)==fiveHeight);
        assert(find(list.view,@"status").count==7);

        // A cancelled download that ends up active elsewhere cannot be cancelled twice.
        cancelled=nil;
        list.items=@[item(@"a.txt",DownloadCancelled,0,0,nil)];
        assert(find(list.view,@"cancel").count==0 && cancelled==nil);

        // The toolbar button routes to the host handler and reflects activity.
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        ShellView *shell=[[ShellView alloc] initWithFrame:window.contentView.bounds];
        window.contentView=shell;
        [shell apply:@[@"S",@"1",@"1",@"1|4e657720546162|61626f75743a626c616e6b||"]];
        [shell layoutSubtreeIfNeeded];
        NSButton *button=[shell viewWithTag:33];
        ShellSetDownloadsHandler(recordDownloads);
        [button performClick:nil];
        assert(handled==shell && handledAnchor==button);
        shell.downloadsActive=YES;
        assert([button.toolTip isEqual:@"Downloads in progress"]);
        shell.downloadsActive=NO;
        assert([button.toolTip isEqual:@"Downloads"]);
        ShellSetDownloadsHandler(NULL);

        if (argc>1) {
            // A plain-text file keeps the preview free of locally installed app icons.
            NSURL *text=[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"reading-list.txt"]];
            assert([[@"synthetic" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:text atomically:YES]);
            list.items=@[items[0],item(@"reading-list.txt",DownloadDone,18432,18432,text),items[4]];
            [list.view layoutSubtreeIfNeeded];
            NSBitmapImageRep *image=[list.view bitmapImageRepForCachingDisplayInRect:list.view.bounds];
            [list.view cacheDisplayInRect:list.view.bounds toBitmapImageRep:image];
            assert([[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[1]) atomically:YES]);
        }
        if (argc>2) {
            // The right end of the toolbar with a download in progress.
            shell.downloadsActive=YES;
            [shell displayIfNeeded];
            NSRect crop=NSMakeRect(NSWidth(shell.bounds)-420,NSHeight(shell.bounds)-120,420,120);
            NSBitmapImageRep *bar=[shell bitmapImageRepForCachingDisplayInRect:crop];
            [shell cacheDisplayInRect:crop toBitmapImageRep:bar];
            assert([[bar representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[2]) atomically:YES]);
        }
        [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
        puts("Download list checks passed");
    }
    return 0;
}
