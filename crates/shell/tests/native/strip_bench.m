// Tab strip update cost with many tabs and groups. Synthetic titles and
// example.org addresses only. Run with `cargo test -p shell --test native
// native_strip_bench -- --ignored --nocapture`, or build by hand:
// xcrun clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/strip_bench.m -o target/strip-bench
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <mach/mach_time.h>

static void sink(const char *line) {}
static double ms(uint64_t a, uint64_t b) {
    mach_timebase_info_data_t i; mach_timebase_info(&i);
    return (b-a)*(double)i.numer/i.denom/1e6;
}
// Groups every ten tabs, with every other group left ungrouped. `state` is
// appended only when non-nil so the same lines also run against older shells.
static NSArray *snapshot(int n, int changed, int tick, NSString *state, NSString *selected) {
    NSMutableArray *p=[NSMutableArray arrayWithObjects:@"S",@"1",selected,nil];
    for (int i=1;i<=n;i++) {
        NSString *title=i==changed ? [NSString stringWithFormat:@"Timer %d",tick] : [NSString stringWithFormat:@"Synthetic page %d",i];
        NSString *url=[NSString stringWithFormat:@"https://example%d.org/",i%7];
        int g=(i-1)/10+1; if (g%2==0) g=0;
        NSString *line=[NSString stringWithFormat:@"%d|%@|%@|%@|%@|%@|0",i,encode(title),encode(url),
            g ? encode([NSString stringWithFormat:@"G%d",g]) : @"",g ? encode(@"blue") : @"",g ? @(1000+g).stringValue : @""];
        if (state) line=[line stringByAppendingFormat:@"|%@",i==changed ? state : @"r"];
        [p addObject:line];
    }
    return p;
}
typedef NSArray *(^Frame)(int r);
static void measure(const char *name, int n, Frame frame) {
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed=NO;
    ShellView *shell=[[ShellView alloc] initWithFrame:w.contentView.bounds]; w.contentView=shell;
    [shell apply:frame(-1)]; [shell layoutSubtreeIfNeeded];
    const int reps=40; double total=0, worst=0;
    for (int r=0;r<reps;r++) @autoreleasepool {
        NSArray *parts=frame(r);
        uint64_t a=mach_absolute_time();
        [shell apply:parts];
        [shell layoutSubtreeIfNeeded];
        uint64_t b=mach_absolute_time();
        double t=ms(a,b); total+=t; if (t>worst) worst=t;
        // Let fade and slide animations and ghost views settle, as in the app.
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    printf("STRIP %-9s n=%-3d apply+layout mean=%6.2fms worst=%6.2fms\n",name,n,total/reps,worst);
    [w close];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        ShellSetCommandSink(sink);
        BOOL withState=argc>1 && !strcmp(argv[1],"--state");
        int sizes[]={10,50,100,200};
        for (int k=0;k<4;k++) {
            int n=sizes[k];
            // One background page changes its title, as title KVO causes.
            measure("title",n,^NSArray *(int r) { return snapshot(n,n/2,r,nil,@"1"); });
            // Another window's update re-sends this unchanged window.
            measure("unchanged",n,^NSArray *(int r) { return snapshot(n,0,0,nil,@"1"); });
            // The user switches tabs.
            measure("select",n,^NSArray *(int r) { return snapshot(n,0,0,nil,r%2 ? @"2" : @"1"); });
            // A background tab starts and finishes loading.
            if (withState) measure("loading",n,^NSArray *(int r) { return snapshot(n,n/2,0,r%2 ? @"l" : @"r",@"1"); });
        }
    }
    return 0;
}
