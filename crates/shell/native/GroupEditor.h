// The bubble for one tab group: its name, color and actions. Included by
// Shell.m. It exists only while it is open.
//
// Chromium adc13e779c62, read 2026-12-23:
// - views/tabs/groups/tab_group_editor_bubble_view.cc: 240 points wide. Name,
//   colors, then New tab in group, Ungroup and Close group for a group that is
//   not saved. The name and color apply as they change. Return and Esc close
//   the bubble and keep them.
// - views/tabs/groups/color_picker_view.cc: 16-point circles that are radio
//   buttons, with a 2-point ring inset by 3 in the chosen one.
// - components/tab_groups/tab_group_color.cc: the order and names of colors.
// Move group to new window is left out: no command does it yet.

@class GroupEditor;
@interface GroupSwatch : NSButton
@property(nonatomic,weak) GroupEditor *editor;
@property(nonatomic,copy) NSString *colorName;
@end
@interface GroupAction : NSButton
@property(nonatomic) BOOL hovered;
@end
@interface GroupEditorBody : NSView
@end
@interface GroupEditor : NSObject <NSPopoverDelegate,NSTextFieldDelegate>
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,copy) NSString *gid, *color, *sentName, *sentColor;
@property(nonatomic,strong) NSPopover *popover;
@property(nonatomic,strong) NSTextField *field;
@property(nonatomic,copy) NSArray<GroupSwatch *> *swatches;
@property(nonatomic,copy) NSArray<GroupAction *> *actions;
-(instancetype)initWithShell:(ShellView *)shell group:(NSString *)gid;
-(void)show:(NSView *)anchor;
-(void)dismiss;
-(void)refresh;
-(void)choose:(NSString *)color;
@end

static NSImage *groupDot(NSString *name) {
    NSColor *color=groupColor(name);
    NSImage *dot=[NSImage imageWithSize:NSMakeSize(12,12) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [color setFill]; [[NSBezierPath bezierPathWithOvalInRect:r] fill]; return YES;
    }];
    // Redraw per appearance instead of keeping the first render.
    dot.cacheMode=NSImageCacheNever;
    return dot;
}
static void drawBubbleFocus(NSBezierPath *path) {
    [ThemeColor(ThemeFocusRing) setStroke]; path.lineWidth=2; [path stroke];
}

@implementation GroupSwatch
// Tab reaches the chosen color only; the arrow keys move between them.
-(BOOL)acceptsFirstResponder { return YES; }
-(BOOL)canBecomeKeyView { return self.state==NSControlStateValueOn; }
-(BOOL)becomeFirstResponder { self.needsDisplay=YES; return [super becomeFirstResponder]; }
-(BOOL)resignFirstResponder { self.needsDisplay=YES; return [super resignFirstResponder]; }
-(NSAccessibilityRole)accessibilityRole { return NSAccessibilityRadioButtonRole; }
-(id)accessibilityValue { return @(self.state==NSControlStateValueOn); }
-(void)drawRect:(NSRect)dirty {
    NSRect circle=NSInsetRect(self.bounds,(NSWidth(self.bounds)-16)/2,(NSHeight(self.bounds)-16)/2);
    [groupColor(self.colorName) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:circle] fill];
    if (self.state==NSControlStateValueOn) {
        NSBezierPath *ring=[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(circle,3,3)];
        ring.lineWidth=2; [ThemeColor(ThemePopup) setStroke]; [ring stroke];
    }
    if (self.window.firstResponder==self) drawBubbleFocus([NSBezierPath bezierPathWithOvalInRect:NSInsetRect(circle,-3,-3)]);
}
-(void)keyDown:(NSEvent *)event {
    NSInteger step=event.keyCode==123 || event.keyCode==126 ? -1 : event.keyCode==124 || event.keyCode==125 ? 1 : 0;
    NSArray<GroupSwatch *> *all=self.editor.swatches;
    if (!step || !all.count) { [super keyDown:event]; return; }
    GroupSwatch *next=all[([all indexOfObject:self]+all.count+step)%all.count];
    [self.editor choose:next.colorName];
    [self.window makeFirstResponder:next];
}
@end

@implementation GroupAction
-(instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame]))
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
    return self;
}
-(BOOL)acceptsFirstResponder { return YES; }
-(BOOL)canBecomeKeyView { return YES; }
-(BOOL)becomeFirstResponder { self.needsDisplay=YES; return [super becomeFirstResponder]; }
-(BOOL)resignFirstResponder { self.needsDisplay=YES; return [super resignFirstResponder]; }
-(void)mouseEntered:(NSEvent *)event { self.hovered=YES; self.needsDisplay=YES; }
-(void)mouseExited:(NSEvent *)event { self.hovered=NO; self.needsDisplay=YES; }
-(void)drawRect:(NSRect)dirty {
    if (self.hovered || self.highlighted) {
        [ThemeColor(self.highlighted ? ThemePressed : ThemeHover) setFill];
        NSRectFillUsingOperation(self.bounds,NSCompositingOperationSourceOver);
    }
    CGFloat middle=NSMidY(self.bounds);
    [self.image drawInRect:NSMakeRect(16,middle-8,16,16) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    [self.title drawAtPoint:NSMakePoint(44,middle-8) withAttributes:@{
        NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:ThemeColor(ThemePopupText)}];
    if (self.window.firstResponder==self)
        drawBubbleFocus([NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,4,2) xRadius:6 yRadius:6]);
}
@end

@implementation GroupEditorBody
-(BOOL)isFlipped { return YES; }
-(BOOL)isOpaque { return YES; }
-(void)drawRect:(NSRect)dirty {
    [ThemeColor(ThemePopup) setFill]; NSRectFill(dirty);
    [ThemeColor(ThemePopupField) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(16,14,NSWidth(self.bounds)-32,32) xRadius:8 yRadius:8] fill];
    [ThemeColor(ThemePopupDivider) setFill];
    NSRectFill(NSMakeRect(0,94,NSWidth(self.bounds),1)); NSRectFill(NSMakeRect(0,143,NSWidth(self.bounds),1));
}
@end

@implementation GroupEditor
-(instancetype)initWithShell:(ShellView *)shell group:(NSString *)gid {
    if ((self=[super init])) { _shell=shell; _gid=[gid copy]; }
    return self;
}
-(NSArray *)row {
    for (NSArray *t in self.shell.tabs) if ([t[5] isEqual:self.gid]) return t;
    return nil;
}
-(NSView *)body {
    NSArray *row=self.row;
    self.color=self.sentColor=row[4]; self.sentName=row[3];
    GroupEditorBody *body=[[GroupEditorBody alloc] initWithFrame:NSMakeRect(0,0,240,224)];
    self.field=[[NSTextField alloc] initWithFrame:NSMakeRect(24,21,192,18)];
    self.field.bordered=NO; self.field.drawsBackground=NO; self.field.focusRingType=NSFocusRingTypeNone;
    self.field.font=[NSFont systemFontOfSize:13]; self.field.textColor=ThemeColor(ThemePopupText);
    self.field.usesSingleLineMode=YES; self.field.cell.scrollable=YES;
    self.field.placeholderAttributedString=[[NSAttributedString alloc] initWithString:@"Name this group" attributes:@{
        NSFontAttributeName:self.field.font,NSForegroundColorAttributeName:ThemeColor(ThemePopupSecondary)}];
    self.field.accessibilityLabel=@"Tab-group title";
    self.field.stringValue=row[3]; self.field.delegate=self;
    [body addSubview:self.field];
    NSMutableArray *swatches=[NSMutableArray array];
    for (NSString *name in @[@"gray",@"blue",@"red",@"yellow",@"green",@"pink",@"purple",@"cyan",@"orange"]) {
        GroupSwatch *swatch=[[GroupSwatch alloc] initWithFrame:NSMakeRect(12+24*swatches.count,58,24,24)];
        swatch.bordered=NO; swatch.title=@""; swatch.editor=self; swatch.colorName=name;
        swatch.target=self; swatch.action=@selector(pickColor:);
        swatch.accessibilityLabel=swatch.toolTip=[name isEqual:@"gray"] ? @"Grey" : name.capitalizedString;
        [body addSubview:swatch]; [swatches addObject:swatch];
    }
    self.swatches=swatches;
    [self markColor];
    NSArray *titles=@[@"New tab in group",@"Ungroup",@"Close group"], *icons=@[@"plus.square.on.square",@"square.dashed",@"xmark.square"];
    NSArray *names=@[@"grouptab",@"ungroup",@"groupclose"];
    const CGFloat tops[]={103,152,184};
    NSMutableArray *actions=[NSMutableArray array];
    for (NSUInteger i=0;i<3;i++) {
        GroupAction *button=[[GroupAction alloc] initWithFrame:NSMakeRect(0,tops[i],240,32)];
        button.bordered=NO; button.title=titles[i]; button.image=dropdownIcon(icons[i]);
        button.identifier=names[i]; button.accessibilityLabel=titles[i];
        button.target=self; button.action=@selector(act:);
        [body addSubview:button]; [actions addObject:button];
    }
    self.actions=actions;
    NSArray<NSView *> *order=[[@[self.field] arrayByAddingObjectsFromArray:swatches] arrayByAddingObjectsFromArray:actions];
    for (NSUInteger i=0;i<order.count;i++) order[i].nextKeyView=order[(i+1)%order.count];
    return body;
}
-(void)show:(NSView *)anchor {
    if (!self.row) return;
    NSViewController *vc=[NSViewController new];
    vc.view=self.body;
    self.popover=[NSPopover new];
    // No fixed appearance: the popover follows its anchor's window, live.
    self.popover.behavior=NSPopoverBehaviorTransient;
    self.popover.delegate=self;
    self.popover.contentViewController=vc;
    self.popover.contentSize=vc.view.frame.size;
    [self.popover showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:anchor.isFlipped ? NSRectEdgeMaxY : NSRectEdgeMinY];
    [vc.view.window makeFirstResponder:self.field];
}
-(void)finish {
    self.field.delegate=nil;
    self.field=nil; self.swatches=nil; self.actions=nil;
    if (self.shell.groupEditor==self) self.shell.groupEditor=nil;
}
-(void)dismiss {
    NSPopover *popover=self.popover;
    self.popover=nil;
    popover.delegate=nil;
    [popover close];
    [self finish];
}
-(void)popoverDidClose:(NSNotification *)note {
    if (note.object!=self.popover) return;
    self.popover=nil;
    [self finish];
}
-(void)markColor {
    for (GroupSwatch *s in self.swatches) {
        NSControlStateValue on=[s.colorName isEqual:self.color] ? NSControlStateValueOn : NSControlStateValueOff;
        if (s.state!=on) s.state=on;
        s.needsDisplay=YES;
    }
}
-(void)send {
    if (!self.row) return;
    NSString *name=self.field.stringValue;
    if ([name isEqual:self.sentName] && [self.color isEqual:self.sentColor]) return;
    self.sentName=name; self.sentColor=self.color;
    emit(@[@"groupedit",self.shell.wid,self.gid,encode(name),encode(self.color)]);
}
-(void)choose:(NSString *)color {
    self.color=color;
    [self markColor];
    [self send];
}
-(void)pickColor:(GroupSwatch *)swatch { [self choose:swatch.colorName]; }
-(void)act:(GroupAction *)button {
    NSString *what=button.identifier, *wid=self.shell.wid, *gid=self.gid;
    BOOL live=self.row!=nil;
    [self dismiss];
    if (live) emit(@[what,wid,gid]);
}
-(void)controlTextDidChange:(NSNotification *)note {
    // Wait for an input method to finish its word.
    if (![(NSTextView *)self.field.currentEditor hasMarkedText]) [self send];
}
-(BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)command {
    if (command!=@selector(insertNewline:) && command!=@selector(cancelOperation:)) return NO;
    [self dismiss];
    return YES;
}
// After every snapshot: close with the group, and follow a change made
// elsewhere without touching a name that is being typed.
-(void)refresh {
    NSArray *row=self.row;
    if (!row) { [self dismiss]; return; }
    if (![row[4] isEqual:self.sentColor]) { self.color=self.sentColor=row[4]; [self markColor]; }
    if (![row[3] isEqual:self.sentName] && !self.field.currentEditor) { self.sentName=row[3]; self.field.stringValue=row[3]; }
}
@end
