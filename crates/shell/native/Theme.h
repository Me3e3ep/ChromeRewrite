// Semantic window colors for the light and dark appearances.
//
// Every name resolves at draw time from the appearance of the view being drawn,
// so the window follows NSApp.effectiveAppearance and redraws live when it
// changes. That is the macOS setting, or Light or Dark when chosen from
// View → Appearance (Appearance.h sets NSApp.appearance). Layer colors (CGColor) are snapshots: resolve
// them with ThemeCGColor() for a view and refresh them from
// viewDidChangeEffectiveAppearance or -updateLayer (Shell.m's ThemeFillView).
// Only static inline functions live here, so the app may include it too.
//
// Values follow Chrome's GM3 grayscale palette, checked 2026-12-22 against
// Chromium main via raw.githubusercontent.com/chromium/chromium/main (no SHA):
//   ui/color/sys_color_mixer.cc                       (kColorSys* tokens, grayscale overrides)
//   ui/color/ref_color_mixer.cc                       (neutral tones, Primary40/80)
//   chrome/browser/ui/color/material_tab_strip_color_mixer.cc
//   chrome/browser/ui/color/material_chrome_color_mixer.cc
//   chrome/browser/ui/color/material_omnibox_color_mixer.cc
// Neutral tones are the default set (kChromeDarkNeutrals26 off). With that
// flag on, dark neutrals turn slightly blue, for example Neutral25 #363840.
// Marked "unverified" where Chromium does not state the value directly or the
// mapping was inferred; see research notes in the branch report.
#ifndef SHELL_THEME_H
#define SHELL_THEME_H
#import <AppKit/AppKit.h>

typedef NS_ENUM(NSInteger, ThemeColorName) {
    ThemeFrame,             // Tab strip / header
    ThemeTabHover,          // Hovered inactive tab
    ThemeToolbar,           // Toolbar, active tab and new-tab page background
    ThemeTabDivider,        // Separator between inactive tabs
    ThemeTitleActive,       // Active tab title
    ThemeTitleInactive,     // Inactive tab titles
    ThemeIcon,              // Toolbar and strip icons
    ThemeIconDisabled,      // Disabled toolbar icons
    ThemeFavicon,           // Generic globe for sites without a bundled icon
    ThemeToolbarSeparator,  // Toolbar dividers and the toolbar's bottom edge
    ThemeOmnibox,           // Address pill
    ThemeOmniboxText,       // Address text and emphasized host
    ThemeOmniboxDim,        // De-emphasized scheme and path
    ThemePlaceholder,       // Placeholder text in fields
    ThemeChip,              // Site-info chip circle inside the pill
    ThemePopup,             // Bubbles: hover card, suggestions, Find, Tab Search, Downloads, site info
    ThemePopupField,        // Search field inside a bubble
    ThemePopupText,         // Primary text in bubbles
    ThemePopupSecondary,    // Secondary text in bubbles
    ThemePopupDivider,      // Dividers inside bubbles
    ThemePopupEdge,         // Hairline around bubbles drawn inside the window
    ThemeHover,             // Hover overlay (translucent)
    ThemePressed,           // Pressed or selected overlay (translucent)
    ThemeFocusRing,         // Focus ring
    ThemeAccent,            // Filled star, active downloads, primary buttons
    ThemeOnAccent,          // Text on ThemeAccent
    ThemeMenu,              // Custom dropdown background
    ThemeMenuHover,         // Custom dropdown row highlight
    ThemeMenuText,          // Custom dropdown text
    ThemeMenuIcon,          // Custom dropdown icons
    ThemeMenuSeparator,     // Custom dropdown separators
    ThemeAnchorHover,       // Hover circle behind dropdown anchors
    ThemeTile,              // New-tab shortcut and service circles
    ThemeTileHover,         // Hovered new-tab shortcut tile
    ThemeNewTabSearch,      // New-tab search box
    ThemeNewTabText,        // Text typed in the new-tab search box
    ThemeNewTabHint,        // Placeholder, magnifier and clear button in that box
    ThemeNewTabLink,        // Gmail and Images links
    ThemeNewTabIcon,        // Nine-dot and tile menu buttons
    ThemeNewTabLabel,       // Shortcut names
    ThemeNewTabAdd,         // Plus sign on Add shortcut
    ThemeBookmarkText,      // Bookmark bar titles and folder icons
    ThemeColorCount
};

// 0xRRGGBBAA, light then dark.
typedef struct { uint32_t light, dark; } ThemePair;
static const ThemePair ThemeTable[ThemeColorCount] = {
    // kColorTabBackgroundInactiveFrameActive = kColorSysHeader.
    // Grayscale Neutral90 / Neutral12. Baseline light is Primary90 #D3E3FD.
    // Which palette Chrome picks with no theme on macOS is unverified.
    [ThemeFrame]            = {0xE3E3E3FF, 0x1F2020FF},
    // kColorTabBackgroundInactiveHoverFrameActive = kColorSysStateHeaderHover:
    // grayscale Neutral80 / Neutral30.
    [ThemeTabHover]         = {0xC7C7C7FF, 0x474747FF},
    // kColorToolbar = kColorTabBackgroundActiveFrameActive = kColorSysBase:
    // Neutral100 / Neutral25.
    [ThemeToolbar]          = {0xFFFFFFFF, 0x3C3C3CFF},
    // kColorTabDividerFrameActive = kColorSysOnHeaderDivider: grayscale
    // Neutral80 / Neutral25.
    [ThemeTabDivider]       = {0xC7C7C7FF, 0x3C3C3CFF},
    // kColorTabForegroundActiveFrameActive = kColorSysOnSurface: Neutral10 / Neutral90.
    [ThemeTitleActive]      = {0x1F1F1FFF, 0xE3E3E3FF},
    // kColorTabForegroundInactiveFrameActive = BlendForMinContrast(
    // kColorSysOnSurfaceSecondary, header): Neutral30 / Neutral80. Both already
    // exceed 4.5:1 on the header (7.1:1 and 10.5:1), so no blend applies.
    [ThemeTitleInactive]    = {0x474747FF, 0xC7C7C7FF},
    // kColorToolbarButtonIcon = kColorSysOnSurfaceSecondary: Neutral30 / Neutral80.
    [ThemeIcon]             = {0x474747FF, 0xC7C7C7FF},
    // kColorToolbarButtonIconInactive = kColorSysStateDisabled painted on the
    // toolbar. kColorSysStateDisabled was not read; GM3 uses OnSurface at 38%.
    // Unverified.
    [ThemeIconDisabled]     = {0x1F1F1F61, 0xE3E3E361},
    // No direct token; uses the icon color. Unverified.
    [ThemeFavicon]          = {0x474747FF, 0xC7C7C7FF},
    // kColorToolbarSeparatorDefault = AlphaBlend(icon, toolbar, 0x3A), resolved
    // by hand: #474747 over #FFFFFF and #C7C7C7 over #3C3C3C at 0x3A/0xFF.
    [ThemeToolbarSeparator] = {0xD5D5D5FF, 0x5C5C5CFF},
    // kColorToolbarBackgroundSubtleEmphasis = kColorSysOmniboxContainer:
    // grayscale Neutral94 / Neutral15.
    [ThemeOmnibox]          = {0xEFEDEDFF, 0x282828FF},
    // kColorSysOnSurface. The omnibox text ID was not found in the omnibox
    // mixer, so this mapping is unverified.
    [ThemeOmniboxText]      = {0x1F1F1FFF, 0xE3E3E3FF},
    // kColorSysOnSurfaceSubtle: Neutral30 / Neutral80. Unverified mapping.
    [ThemeOmniboxDim]       = {0x474747FF, 0xC7C7C7FF},
    // kColorSysOnSurfaceSubtle. Unverified mapping.
    [ThemePlaceholder]      = {0x474747FF, 0xC7C7C7FF},
    // kColorOmniboxChipBackground = kColorSysBaseContainerElevated, which was
    // not resolved. Uses kColorSysBase so the chip reads against the pill.
    // Unverified.
    [ThemeChip]             = {0xFFFFFFFF, 0x3C3C3CFF},
    // kColorFindBarBackground, kColorWebuiDialogBackground and
    // kColorProfileMenuBackground = kColorSysSurface: Neutral100 / Neutral10.
    // Applied to every bubble here. Hover cards and the omnibox popup were not
    // read separately. Partly unverified.
    [ThemePopup]            = {0xFFFFFFFF, 0x1F1F1FFF},
    // kColorSysBaseContainer: Surface4 (blend, resolved approximately) / Neutral15.
    [ThemePopupField]       = {0xEFEDEDFF, 0x282828FF},
    // kColorSysOnSurface.
    [ThemePopupText]        = {0x1F1F1FFF, 0xE3E3E3FF},
    // kColorSysOnSurfaceSubtle.
    [ThemePopupSecondary]   = {0x474747FF, 0xC7C7C7FF},
    // kColorSysDivider: grayscale Neutral90 / Neutral40.
    [ThemePopupDivider]     = {0xE3E3E3FF, 0x5E5E5EFF},
    // Chrome separates bubbles with an elevation shadow, not a token. In-window
    // panels clip to rounded corners, so a translucent hairline stands in.
    // Unverified.
    [ThemePopupEdge]        = {0x1F1F1F29, 0xFDFCFB1F},
    // kColorSysStateHoverOnSubtle: Neutral10 at 0x0F / Neutral99 at 0x1A.
    [ThemeHover]            = {0x1F1F1F0F, 0xFDFCFB1A},
    // kColorSysStatePressed: Neutral10 at 0x1E / Neutral90 at 0x1E.
    [ThemePressed]          = {0x1F1F1F1E, 0xE3E3E31E},
    // kColorSysStateFocusRing = Primary40 / Primary80.
    [ThemeFocusRing]        = {0x0B57D0FF, 0xA8C7FAFF},
    // kColorSysPrimary = Primary40 / Primary80.
    [ThemeAccent]           = {0x0B57D0FF, 0xA8C7FAFF},
    // kColorSysOnPrimary was not read. GM3 baseline Primary100 / Primary20.
    // Unverified.
    [ThemeOnAccent]         = {0xFFFFFFFF, 0x062E6FFF},
    // Custom dropdowns. Dark keeps the tuned values from the menu reference;
    // light uses kColorSysSurface and the shared state overlays. Unverified.
    [ThemeMenu]             = {0xFFFFFFFF, 0x191D1EFF},
    [ThemeMenuHover]        = {0x1F1F1F14, 0x2E3334FF},
    [ThemeMenuText]         = {0x1F1F1FFF, 0xDEE0E1FF},
    [ThemeMenuIcon]         = {0x474747FF, 0xC1C7C8FF},
    [ThemeMenuSeparator]    = {0xE3E3E3FF, 0x405559FF},
    [ThemeAnchorHover]      = {0x1F1F1F1E, 0x4F4F4FFF},
    // The new tab page, measured 2026-12-23 in Chrome 159.0.8154.113 for macOS
    // with a fresh profile set to Light, then Dark.
    [ThemeTile]             = {0xEDF2FAFF, 0x282828FF},
    [ThemeTileHover]        = {0x1F1F1F14, 0xE3E3E314},
    // The box stays white in Dark, so its text and icons do not change.
    [ThemeNewTabSearch]     = {0xFFFFFFFF, 0xFFFFFFFF},
    [ThemeNewTabText]       = {0x000000FF, 0x000000FF},
    [ThemeNewTabHint]       = {0x5F6368FF, 0x5F6368FF},
    [ThemeNewTabLink]       = {0x1F1F1FFF, 0xFFFFFFFF},
    [ThemeNewTabIcon]       = {0x444746FF, 0xFFFFFFFF},
    [ThemeNewTabLabel]      = {0x000000FF, 0xE8EAEDFF},
    [ThemeNewTabAdd]        = {0x041E49FF, 0xFFFFFFFF},
    // kColorBookmarkBarForeground, as cited by the 2026-12-22 visual audit:
    // #474747 / Neutral80. Not re-read for this change.
    [ThemeBookmarkText]     = {0x474747FF, 0xC7C7C7FF},
};

static inline BOOL ThemeIsDark(NSAppearance *appearance) {
    NSAppearanceName match=[appearance ?: NSApp.effectiveAppearance
        bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]];
    return [match isEqualToString:NSAppearanceNameDarkAqua];
}
static inline NSColor *ThemeHex(uint32_t rgba) {
    return [NSColor colorWithSRGBRed:((rgba>>24)&0xFF)/255.0 green:((rgba>>16)&0xFF)/255.0
                                blue:((rgba>>8)&0xFF)/255.0 alpha:(rgba&0xFF)/255.0];
}
// A fixed color for one appearance.
static inline NSColor *ThemeResolved(ThemeColorName name, NSAppearance *appearance) {
    if (name<0 || name>=ThemeColorCount) return NSColor.clearColor;
    return ThemeHex(ThemeIsDark(appearance) ? ThemeTable[name].dark : ThemeTable[name].light);
}
// A dynamic color that resolves for whatever appearance draws it. The same
// object is returned for each name, so callers may compare with isEqual:.
static inline NSColor *ThemeColor(ThemeColorName name) {
    static NSColor *colors[ThemeColorCount];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSInteger i=0;i<ThemeColorCount;i++) {
            ThemeColorName n=(ThemeColorName)i;
            NSColor *light=ThemeHex(ThemeTable[n].light), *dark=ThemeHex(ThemeTable[n].dark);
            colors[i]=[NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
                return ThemeIsDark(appearance) ? dark : light;
            }];
        }
    });
    if (name<0 || name>=ThemeColorCount) return NSColor.clearColor;
    return colors[name];
}
static inline CGColorRef ThemeCGColor(ThemeColorName name, NSView *view) {
    return ThemeResolved(name, view.effectiveAppearance).CGColor;
}

// Tab group colors. Dark matches Chrome's dark tab-group set already used by
// the shell. The light set is the Google 600-series palette Chrome used for
// light tab groups; gfx::kTabGroup*LightMode was not found, so unverified.
static inline NSColor *ThemeGroupColor(NSString *name) {
    static NSDictionary<NSString *,NSColor *> *colors;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary<NSString *,NSArray<NSNumber *> *> *pairs=@{
            @"blue":@[@0x1A73E8FF,@0x8AB4F8FF], @"red":@[@0xD93025FF,@0xF28B82FF],
            @"green":@[@0x1E8E3EFF,@0x81C995FF], @"yellow":@[@0xF9AB00FF,@0xFDD663FF],
            @"purple":@[@0xA142F4FF,@0xC58AF9FF], @"orange":@[@0xFA903EFF,@0xFCAD70FF],
            @"pink":@[@0xD01884FF,@0xFF8BCBFF], @"cyan":@[@0x007B83FF,@0x78D9ECFF],
            @"gray":@[@0x5F6368FF,@0xBDC1C6FF]};
        NSMutableDictionary *built=[NSMutableDictionary dictionary];
        for (NSString *key in pairs) {
            NSColor *light=ThemeHex(pairs[key][0].unsignedIntValue), *dark=ThemeHex(pairs[key][1].unsignedIntValue);
            built[key]=[NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
                return ThemeIsDark(appearance) ? dark : light;
            }];
        }
        colors=[built copy];
    });
    return colors[name.lowercaseString] ?: colors[@"gray"];
}
// Text for a fill resolved in the current drawing appearance, following
// Chrome's color_utils::GetColorWithMaxContrast: white on fills darker than
// the 0.211 relative-luminance midpoint, otherwise Grey900 #202124. The
// midpoint and dark color are from memory of ui/gfx/color_utils.cc and were
// not re-read for this change. Unverified.
static inline NSColor *ThemeTextOn(NSColor *background) {
    NSColor *c=[background colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSColor *darkest=ThemeHex(0x202124FF);
    if (!c) return darkest;
    CGFloat (^lin)(CGFloat)=^CGFloat(CGFloat v) { return v<=0.03928 ? v/12.92 : pow((v+0.055)/1.055,2.4); };
    CGFloat l=0.2126*lin(c.redComponent)+0.7152*lin(c.greenComponent)+0.0722*lin(c.blueComponent);
    return l<0.211 ? NSColor.whiteColor : darkest;
}

#endif
