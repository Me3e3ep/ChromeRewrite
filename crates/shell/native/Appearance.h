// The browser's appearance choice: System (follow macOS), Light or Dark.
//
// Chrome offers the same three modes: Settings → Appearance → Mode, and
// Customize Chrome → Appearance on the new-tab page, labelled Light, Dark and
// Device. Device is the default. Checked 2026-12-22 against Chrome Help
// support.google.com/chrome/answer/9275525 ("Browse in Dark mode or Dark
// theme"). Chrome's own menu bar has no such item; View → Appearance is where
// macOS apps put it, so a Mac user finds it without a Settings page.
//
// The choice sets NSApp.appearance (nil, Aqua or DarkAqua), so every window,
// panel, popover, alert and menu follows it live, and WebKit reports the
// matching prefers-color-scheme to pages. It is stored in the standard user
// defaults. The host picks the store and calls ShellAppearanceRestore from
// applicationWillFinishLaunching, before the first window: Browser.m keeps the
// choice in memory under --smoke-test, and tests pass a dictionary.
#ifndef SHELL_APPEARANCE_H
#define SHELL_APPEARANCE_H
#import <AppKit/AppKit.h>

typedef NS_ENUM(NSInteger, ShellAppearanceMode) {
    ShellAppearanceSystem=0,
    ShellAppearanceLight=1,
    ShellAppearanceDark=2,
};

// User defaults key. Values: "system", "light" or "dark".
extern NSString *const ShellAppearanceDefaultsKey;
// Where the choice persists: NSUserDefaults in the app, an NSMutableDictionary
// in tests, so a test never writes a preferences file.
@protocol ShellAppearanceStore <NSObject>
-(id)objectForKey:(NSString *)key;
-(void)setObject:(id)value forKey:(NSString *)key;
-(void)removeObjectForKey:(NSString *)key;
@end
@interface NSUserDefaults (ShellAppearanceStore) <ShellAppearanceStore>
@end
@interface NSMutableDictionary (ShellAppearanceStore) <ShellAppearanceStore>
@end
// nil keeps the choice in memory for this process only.
void ShellAppearanceSetStore(id<ShellAppearanceStore> store);
// The stored choice, System when unset or unreadable.
ShellAppearanceMode ShellAppearanceCurrent(void);
// Stores the choice and applies it to NSApp at once.
void ShellAppearanceChoose(ShellAppearanceMode mode);
// Applies the stored choice without writing it. Call before any window opens.
void ShellAppearanceRestore(void);

// Target of the View → Appearance items. The item's tag is its mode, and
// validation checks the item that matches the current choice.
@interface ShellAppearanceMenu : NSObject <NSMenuItemValidation>
+(instancetype)shared;
-(void)chooseAppearance:(NSMenuItem *)item;
@end

#endif
