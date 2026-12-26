// Creation time and process footprint of new tab pages. Uses only calls that
// older shells also have, so the same file measures both; pass another Shell.m
// with -DSHELL='"..."'. Run with
// `cargo test -p shell --test native native_new_tab_bench -- --ignored --nocapture`.
#define SHELL_EMBEDDED
#ifndef SHELL
#define SHELL "../../native/Shell.m"
#endif
#import SHELL
#import <QuartzCore/QuartzCore.h>
#include <mach/mach.h>
static double footprint(void) {
    task_vm_info_data_t info; mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)!=KERN_SUCCESS) return 0;
    return info.phys_footprint/1048576.0;
}
static void settle(double s) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }
static int ascending(const void *a,const void *b) { double x=*(double *)a, y=*(double *)b; return x<y ? -1 : x>y; }
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{@"ShellNewTabShortcuts":@[]} forName:NSArgumentDomain];
        NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,680) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        w.releasedWhenClosed=NO; [w orderFront:nil]; settle(0.3);
        double samples[60], first=0;
        for (int i=-1;i<60;i++) @autoreleasepool {
            CFTimeInterval start=CACurrentMediaTime();
            NSView *page=ShellCreateNewTabView(); page.frame=w.contentView.bounds; [w.contentView addSubview:page];
            [w.contentView layoutSubtreeIfNeeded]; [w displayIfNeeded]; [CATransaction flush];
            double ms=(CACurrentMediaTime()-start)*1000;
            if (i<0) first=ms; else samples[i]=ms;
            [page removeFromSuperview];
        }
        qsort(samples,60,sizeof *samples,ascending);
        settle(0.3);
        double before=footprint();
        NSMutableArray *pages=[NSMutableArray array];
        for (int i=0;i<8;i++) {
            NSView *page=ShellCreateNewTabView(); page.frame=w.contentView.bounds;
            [w.contentView addSubview:page]; [pages addObject:page];
            [w.contentView layoutSubtreeIfNeeded]; [w displayIfNeeded]; settle(0.05);
        }
        settle(0.3);
        printf("NEWTAB first=%.2fms median=%.2fms p95=%.2fms perpage=%.2fMB\n",first,samples[30],samples[57],(footprint()-before)/8);
    }
    return 0;
}
