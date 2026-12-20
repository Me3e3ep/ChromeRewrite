#import <AppKit/AppKit.h>

typedef void (*ShellCommandSink)(const char *line);
void ShellSetCommandSink(ShellCommandSink sink);

@interface ShellView : NSView <NSTextFieldDelegate>
@property(nonatomic,strong) NSView *content;
@property(nonatomic,strong) NSTextField *address;
@property(nonatomic,strong) NSView *strip;
@property(nonatomic,copy) NSString *wid;
@property(nonatomic,copy) NSString *selected;
@property(nonatomic,copy) NSArray *tabs;
@property(nonatomic) BOOL stripFocus;
-(void)apply:(NSArray *)parts;
-(BOOL)key:(NSEvent *)e;
@end
