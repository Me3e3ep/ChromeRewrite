// Implementation of Appearance.h. Shell.m includes this file once.
#import "Appearance.h"

NSString *const ShellAppearanceDefaultsKey=@"BrowserAppearance";

// Both classes already implement the three methods.
@implementation NSUserDefaults (ShellAppearanceStore)
@end
@implementation NSMutableDictionary (ShellAppearanceStore)
@end

static id<ShellAppearanceStore> appearanceStore;
static BOOL appearanceStoreSet;
static ShellAppearanceMode appearanceInMemory=ShellAppearanceSystem;

void ShellAppearanceSetStore(id<ShellAppearanceStore> store) {
    appearanceStore=store;
    appearanceStoreSet=YES;
    appearanceInMemory=ShellAppearanceSystem;
}
// The smoke test runs with an isolated profile and must not touch the user's
// defaults. The coordinator passes --smoke-test on the command line.
static id<ShellAppearanceStore> appearanceDefaults(void) {
    if (!appearanceStoreSet) {
        appearanceStoreSet=YES;
        appearanceStore=[NSProcessInfo.processInfo.arguments containsObject:@"--smoke-test"]
            ? nil : NSUserDefaults.standardUserDefaults;
    }
    return appearanceStore;
}
static NSString *appearanceValue(ShellAppearanceMode mode) {
    switch (mode) {
        case ShellAppearanceLight: return @"light";
        case ShellAppearanceDark: return @"dark";
        default: return @"system";
    }
}
ShellAppearanceMode ShellAppearanceCurrent(void) {
    id<ShellAppearanceStore> store=appearanceDefaults();
    if (!store) return appearanceInMemory;
    id value=[store objectForKey:ShellAppearanceDefaultsKey];
    if (![value isKindOfClass:NSString.class]) return ShellAppearanceSystem;
    if ([value isEqualToString:@"light"]) return ShellAppearanceLight;
    if ([value isEqualToString:@"dark"]) return ShellAppearanceDark;
    return ShellAppearanceSystem;
}
static void appearanceApply(ShellAppearanceMode mode) {
    NSAppearance *look=nil;
    if (mode==ShellAppearanceLight) look=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
    else if (mode==ShellAppearanceDark) look=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    // Setting the same value again would still walk every window.
    if (NSApp.appearance==look || [NSApp.appearance.name isEqualToString:look.name]) return;
    NSApp.appearance=look;
}
void ShellAppearanceChoose(ShellAppearanceMode mode) {
    if (mode<ShellAppearanceSystem || mode>ShellAppearanceDark) mode=ShellAppearanceSystem;
    id<ShellAppearanceStore> store=appearanceDefaults();
    if (!store) appearanceInMemory=mode;
    // System is the default, so it leaves no key behind.
    else if (mode==ShellAppearanceSystem) [store removeObjectForKey:ShellAppearanceDefaultsKey];
    else [store setObject:appearanceValue(mode) forKey:ShellAppearanceDefaultsKey];
    appearanceApply(mode);
}
void ShellAppearanceRestore(void) { appearanceApply(ShellAppearanceCurrent()); }

@implementation ShellAppearanceMenu
+(instancetype)shared {
    static ShellAppearanceMenu *menu;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ menu=[ShellAppearanceMenu new]; });
    return menu;
}
-(void)chooseAppearance:(NSMenuItem *)item { ShellAppearanceChoose((ShellAppearanceMode)item.tag); }
-(BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action==@selector(chooseAppearance:))
        item.state=item.tag==ShellAppearanceCurrent() ? NSControlStateValueOn : NSControlStateValueOff;
    return YES;
}
@end
