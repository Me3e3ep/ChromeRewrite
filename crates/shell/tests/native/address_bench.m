// Cost of typing in the address field with a large history, and the process
// footprint of one browser window. Synthetic titles and hosts only. Uses only
// calls that older shells also have, so the same file times both. Run with
// `cargo test -p shell --test native native_address_bench -- --ignored --nocapture`.
#define SHELL_EMBEDDED
#import "../../native/Shell.m"
#include <mach/mach.h>
#include <mach/mach_time.h>

static double ms(uint64_t ticks) {
    mach_timebase_info_data_t i; mach_timebase_info(&i);
    return ticks*(double)i.numer/i.denom/1e6;
}
static double footprint(void) {
    task_vm_info_data_t info; mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)!=KERN_SUCCESS) return 0;
    return info.phys_footprint/1048576.0;
}
static void settle(void) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]]; }
static int descending(const void *a,const void *b) { double x=*(double *)a, y=*(double *)b; return x<y ? 1 : x>y ? -1 : 0; }

static void type(ShellView *shell, NSString *name, NSString *text) {
    double samples[400]; int n=0; double total=0;
    for (int r=0;r<20;r++) @autoreleasepool {
        NSTextView *editor=(NSTextView *)shell.address.currentEditor;
        [editor setSelectedRange:NSMakeRange(0,editor.string.length)];
        for (NSUInteger i=0;i<text.length && n<400;i++) @autoreleasepool {
            uint64_t a=mach_absolute_time();
            [editor insertText:[text substringWithRange:NSMakeRange(i,1)] replacementRange:NSMakeRange(NSNotFound,0)];
            [shell layoutSubtreeIfNeeded];
            [shell displayIfNeeded];
            double t=ms(mach_absolute_time()-a); samples[n++]=t; total+=t;
        }
    }
    qsort(samples,n,sizeof *samples,descending);
    printf("ADDRESS %-22s keys=%-3d mean=%6.2fms p95=%6.2fms worst=%6.2fms\n",name.UTF8String,n,total/n,samples[n/20],samples[0]);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{@"ShellNewTabShortcuts":@[]} forName:NSArgumentDomain];
        NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        w.releasedWhenClosed=NO;
        ShellView *shell=[[ShellView alloc] initWithFrame:w.contentView.bounds]; w.contentView=shell;
        NSMutableArray *bookmarks=[NSMutableArray array];
        for (int i=0;i<12;i++) [bookmarks addObject:@{@"title":[NSString stringWithFormat:@"Course %d",i],@"url":[NSString stringWithFormat:@"https://course%d.example.org/",i]}];
        shell.bookmarkNodes=bookmarks;
        [shell apply:@[@"S",@"1",@"1",[NSString stringWithFormat:@"1|%@|%@||",encode(@"New Tab"),encode(@"about:blank")]]];
        NSView *page=ShellCreateNewTabView(); page.frame=shell.content.bounds; [shell.content addSubview:page];
        [w orderFront:nil]; settle(); [shell displayIfNeeded]; settle();
        printf("MEMORY new tab window          %6.2f MB\n",footprint());
        [page removeFromSuperview];
        [shell apply:@[@"S",@"1",@"1",[NSString stringWithFormat:@"1|%@|%@||",encode(@"Example"),encode(@"https://www.example.org/")]]];
        settle();
        printf("MEMORY page window             %6.2f MB\n",footprint());
        [w makeFirstResponder:shell.address];
        for (NSNumber *size in @[@25,@5000]) @autoreleasepool {
            NSMutableArray *recent=[NSMutableArray array];
            for (int i=0;i<size.intValue;i++)
                [recent addObject:@{@"title":[NSString stringWithFormat:@"Synthetic article number %d about topic %d",i,i%97],
                                    @"url":[NSString stringWithFormat:@"https://www.site%d.example.com/articles/%d/section-%d",i,i,i%13]}];
            shell.recentPages=recent;
            type(shell,[NSString stringWithFormat:@"history=%@ match",size],@"article number");
            type(shell,[NSString stringWithFormat:@"history=%@ host",size],[NSString stringWithFormat:@"site%d.exam",size.intValue-1]);
            type(shell,[NSString stringWithFormat:@"history=%@ no match",size],@"zebra crossing");
        }
        settle();
        printf("MEMORY suggestions open        %6.2f MB (includes 5000 history rows)\n",footprint());
        shell.recentPages=@[];
        [w makeFirstResponder:shell]; settle();
        printf("MEMORY after leaving the field %6.2f MB\n",footprint());
    }
    return 0;
}
