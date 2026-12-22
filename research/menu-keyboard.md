# Menu keyboard and accessibility QA

Worker 1 from [CLAUDE_UI.md](../CLAUDE_UI.md). This file covers the tab group menu (launcher tag 35) and the browser (three-dot) menu (launcher tag 30). It checks keyboard use, ⌃⌘P and accessibility. Mouse-click dispatch belongs to Codex's `dropdown_clicks.m` and is not repeated here.

- **Tested browser commit:** `88c2120`. It contains the dropdown UI as merged through `4197241`, plus the later Find and dismissal work. The commit was exported with `git archive` into a scratch folder, and only `MenuKeyboard.m` was copied in.
- **Test:** [crates/shell/tests/MenuKeyboard.m](../crates/shell/tests/MenuKeyboard.m). It uses one synthetic window with synthetic tabs and groups. It records commands through `ShellSetCommandSink`. It does not open a web engine, a user profile or user defaults.
- **Environment:** macOS 14.8.3 (23J220) on arm64. Keyboard navigation (Full Keyboard Access) was on. The test window was the key window.

## Results at 88c2120

| | Count |
|---|---|
| PASS (regression checks) | 101 |
| FAIL | 0 |
| GAP (documented defects, listed below) | 15 |
| Untested automatically (manual steps below) | 9 |

The results were the same in three repeated runs. They were also the same with `MENU_KEYBOARD_SIMULATE_FKA=1`. With `MENU_KEYBOARD_STRICT=1` the test exits 1 because the gaps remain open.

Result lines:

- `PASS`/`FAIL`: a regression check. Any FAIL makes the test exit 1.
- `GAP`: the check states the behavior we want, and the current build does not have it. A GAP does not fail the run unless `MENU_KEYBOARD_STRICT=1` is set.
- `GAP-FIXED`: the gap is now fixed. Promote that check to a regular check.
- `INFO`: an observation that the test does not assert.

## How to build and run

From the repository root (or from a `git archive` export of the commit under test):

```sh
xcrun clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/MenuKeyboard.m -o "$TMPDIR/menu-keyboard"
"$TMPDIR/menu-keyboard"
```

Options, all set as environment variables:

- `SHELL_PREVIEW_DIR=<existing dir>` writes `menu-keyboard-groups.png`, `menu-keyboard-group-page.png` and `menu-keyboard-overflow.png`.
- `MENU_KEYBOARD_STRICT=1` fails the run while any gap is open.
- `MENU_KEYBOARD_SIMULATE_FKA=1` forces the simulated keyboard-navigation path described below.

To verify a specific commit, the same way as this run:

```sh
D="$TMPDIR/menu-keyboard-88c2120"; mkdir -p "$D"
git archive 88c2120 | tar -x -C "$D"
cp crates/shell/tests/MenuKeyboard.m "$D/crates/shell/tests/"
(cd "$D" && xcrun clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/MenuKeyboard.m -o "$D/menu-keyboard")
"$D/menu-keyboard"
```

The test must run in a logged-in GUI session, because its window has to become key. A run takes about 10 seconds, and `alarm(90)` stops it if it hangs.

### How the test drives input

Each keypress is posted to the AppKit event queue as a key-down, any auto-repeat key-downs, then a key-up. The test then dequeues the events and calls `-[NSApp sendEvent:]` on them. This means the shell's local key monitor (`Shell.m:847`), the responder chain and the main menu's key equivalents all see the event, as they would for a real key. The main menu is mirrored from `app/native/Browser.m:1214-1254`, with every item recording instead of acting. This lets the test catch a shortcut that fires twice.

Toolbar buttons can take keyboard focus only when keyboard navigation is on in System Settings > Keyboard. That setting is off by default. When it is off, the test adds `acceptsFirstResponder` and `canBecomeKeyView` overrides to `DropdownAnchor` in the test process only, and prints that it did so. The machine's setting is never changed.

Accessibility values are read in-process with `NSAccessibilityUnignoredDescendant(view)` and `accessibilityAttributeValue:`. For NSButton the readable element is the button's cell. Reading through the real AX API would need Accessibility permission for the test process. That permission was not granted, so the VoiceOver steps below confirm what a user actually hears.

### Registering the test in the Cargo native suite (proposal for the main chat)

`crates/shell/tests/native.rs` is owned by others, so I did not edit it. To run this test with `cargo test -p shell --test native native_menu_keyboard`, add:

```rust
#[cfg(target_os = "macos")]
#[test]
fn native_menu_keyboard() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-menu-keyboard-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("menu-keyboard");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/MenuKeyboard.m"))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(&exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}
```

Gaps do not fail this Cargo test. A FAIL line does.

## What passes

- **Keyboard activation:** Space on a focused launcher opens its menu. Keyboard focus stays on the launcher, which shows its open state. Opening emits no command.
- **Arrow keys, Tab and Shift-Tab:** they move the highlight and wrap at both ends. In a 40-group list at 440×340 points, the highlighted row is scrolled into view. Right opens a group's page, Left returns to the list, and Return on the back row returns to the list. Return with nothing highlighted does nothing.
- **Return:** on a tab row it emits exactly one `select` and closes the menu. On Create new tab group it emits exactly one `groupnew` for the selected tab. Holding Return, or pressing it again after the menu closes, does not activate the row twice.
- **Escape:** it closes the whole menu, including from a group page, which matches native NSMenu. Focus returns to wherever it was: the launcher, the address field (with its text unchanged) or the focused tab strip. Escape emits no command.
- **While a menu is open:** with the address field focused, arrow keys drive the menu and do not edit the field. With a tab focused, Left and Right drive the menu and do not switch tabs.
- **Switching menus:** opening one menu closes the other, so only one menu and one open launcher exist at a time. Activating the same launcher again closes its menu. With keyboard navigation on, the key-view order runs address field → bookmark star → downloads → profile → Browser menu → Tab groups, and Tab and Shift-Tab move between the two launchers.
- **⌃⌘P:**
  - It emits exactly one `groupnew` per keypress with the address field focused, with a tab focused and with a group chip focused. Five auto-repeats still produce one command, and two presses produce two.
  - The address field keeps focus and its text.
  - With either menu open, ⌃⌘P closes the menu and emits one command.
  - ⌘P, ⌃P, ⇧⌃⌘P and ⌥⌃⌘P do not trigger it.
  - It matches no key equivalent in the app's main menu (Browser.m has ⌘Q/N/O/X/C/V/A/Y/D, ⇧⌘⌫ and ⌥⌘B). It is caught by the shell's key monitor before any main-menu matching.
- **Hints match shortcuts:** each hint shown in the browser menu works. ⌘T emits `new`, ⌘N emits `window`, ⇧⌘T emits `reopen` and ⇧⌘A opens Search Tabs. Each fires exactly once, with no duplicate from the main menu's ⌘N "New Window".
- **Accessibility basics:** both launchers are enabled buttons. The groups launcher is named "Tab groups". Every row is an enabled button named by its visible title. The groups menu's Create row shows ⌃⌘P.
- **Changes while the menu is open:** renaming, recoloring or removing a group closes the open groups menu. Keys pressed after that do not reach the closed menu, Return does not select a removed tab, and the reopened menu shows the new name. Re-sending identical state keeps the menu open. The browser menu stays open across tab updates, which is correct because its commands don't depend on any tab.

## Findings (GAP lines)

There are 14 findings. Finding 10 is checked by two GAP lines (the ⌃⌘P hint and the ⌘T hint), which makes 15 GAP lines. All of them can be reproduced with the test above at `88c2120`. Line numbers refer to `88c2120`. Severity reflects the effect on keyboard and VoiceOver users.

| # | Severity | Finding | Where |
|---|---|---|---|
| 1 | High | **Groups are told apart by color alone.** The groups menu exposes two rows named "Study" (blue and red) and two named "Unnamed group" (green and orange). The color dot has no accessibility description. Sighted users who can't tell the colors apart, and VoiceOver users, cannot tell these groups apart. | `Shell.m:1268-1274`, `Dropdown.h:130` |
| 2 | High | **VoiceOver cannot follow the keyboard highlight.** The highlight is drawn but never exposed: rows refuse first responder, and no row reports AXSelected or AXFocused. Moving with the arrow keys is silent. | `Dropdown.h:95-99,127` |
| 3 | Medium | **The menu isn't exposed as a menu.** The container is an AXScrollArea and the rows are AXButtons, so VoiceOver doesn't announce "menu, N items". | `Dropdown.h:89,127` |
| 4 | Medium | **The browser menu launcher is read as "⋮".** Its AXTitle is "⋮" and its AXDescription is empty. `accessibilityLabel` is hidden by the visible title, so "Browser menu" survives only as AXHelp (from the tooltip). The groups launcher has an empty title, so its label works. | `Shell.m:971-973` |
| 5 | Medium | **A stale target can still be dispatched.** `activate:` runs on a row of a menu that has already been dismissed. In the test, a group is removed while its page is open, then the old row's action fires and emits `select 1 4` for the removed tab. Keyboard events are safe, because `key:` only reaches an attached menu. A mouse-up that finishes after an update has closed the menu can still take this path. This belongs to Codex's mouse and dismissal work, so it is reported here and not tested by click. | `Dropdown.h:143-149` |
| 6 | Medium | **Any tab update closes the groups menu.** A title change on an ungrouped tab, such as a background page finishing loading, closes the menu while the user is arrowing through it, and the highlight is lost. The whole `tabs` array is compared. | `Shell.m:1173-1174` |
| 7 | Medium | **Holding Space reopens the menu.** With the launcher focused, holding Space on a row activates the row, and the next auto-repeat Space reaches the launcher and opens the menu again. The command still fires only once. | `Dropdown.h:16`, `Shell.m:1763-1766` |
| 8 | Low | **Launchers don't say they open a menu.** Both expose a plain AXButton role, not AXMenuButton or AXPopUpButton. | `Shell.m:958-973` |
| 9 | Low | **The selected tab's checkmark is drawn only.** The "✓" in a group page is not exposed as AXValue or AXMenuItemMarkChar. | `Dropdown.h:72-73` |
| 10 | Low | **Shortcut hints are drawn only.** ⌃⌘P on the Create row and ⌘T, ⌘N, ⇧⌘T and ⇧⌘A in the browser menu are not exposed to accessibility. | `Dropdown.h:76-80,129` |
| 11 | Low | **The back row is read with its glyph.** The spoken name is "‹  Study", including the decorative glyph. | `Dropdown.h:105` |
| 12 | Low | **Left doesn't restore the highlight.** Left from a group page returns to the list with nothing highlighted, where native menus re-highlight the parent item. | `Dropdown.h:155` |
| 13 | Low | **End, Home, Page Up and Page Down close the menu.** They fall into `default:`, which closes the menu and passes the key on. In a 40-group list there is no fast way to the last group. | `Dropdown.h:167` |
| 14 | Low (latent) | **Disabled items are ignored.** `NSMenuItem.enabled` is not honored: a disabled item is exposed as enabled, drawn the same and can be activated with Return. No production item is disabled today. The test checks this with a synthetic menu. | `Dropdown.h:127-133,143-149` |

### Observations (INFO, not asserted)

- After opening from the keyboard, nothing is highlighted, so the first Down selects the first row. After Right opens a group page, nothing is highlighted either. Native menus opened from the keyboard select the first item.
- A printable key closes the menu and goes on to the focused control. With the address field focused, typing "a" closes the menu and inserts "a". Native menus type-select instead.
- Choosing a tab moves focus to the tab strip, at `Shell.m:1326` (`chooseTab:`).
- With keyboard navigation off, which is the macOS default, neither launcher can take keyboard focus, and no shortcut opens either menu. Only ⌃⌘P is reachable.
- These were found by reading code and are not tested here because they belong to other owners:
  - The tab context menu's "Add Tab to Group" list (`Shell.m:291`) shows duplicate group names with no color at all, so two unnamed groups look identical even to sighted users.
  - Group chips in the strip (`Shell.m:1116-1120`) have no accessibilityLabel. The group name is only in the tooltip (AXHelp).

## Proposed minimal fixes (for Codex)

I applied the patch below to a scratch copy of `88c2120` only, never to a branch. Against that copy:

- MenuKeyboard reports **101 pass, 0 fail, 0 gaps, 15 gap-fixed**.
- Codex's `dropdown_clicks.m` still prints PASS.
- `cargo test -p shell --locked` passes 10 of 10 tests, including `native_dropdown_clicks`.
- The native tests that `native.rs` does not register (`layout.m`, `groups.m`, `hover.m` and `group_drag.m`) exit 0, both on the patched copy and on unpatched `88c2120`.

| Fix | Findings | Change |
|---|---|---|
| A | 4, 8 | Add a `DropdownAnchorCell` (`+cellClass` on `DropdownAnchor`). It reports AXMenuButton and uses `accessibilityLabel` as AXTitle. |
| B | 7 | In `-[DropdownAnchor keyDown:]`, ignore `event.isARepeat`. |
| C | 2, 3, 9, 10 | Add a `DropdownRowCell` that reports AXMenuItem, AXTitle from `accessibilityLabel`, AXSelected for the highlighted row, AXMenuItemMarkChar "✓" for the checked row and AXHelp from the shortcut hint. `ToolbarDropdown` reports AXMenu. `setHighlight:` posts `NSAccessibilityFocusedUIElementChangedNotification`. |
| D | 1 | In `tabGroupsMenu`, set the color dot's `image.accessibilityDescription` to the color name. In `show:`, append it to the row label, for example "Study, blue". Adding the tab count or the first tab's title would separate two groups that share both name and color. |
| E | 11 | Label the back row "Back to Tab groups". |
| F | 14 | Set `row.enabled=item.isEnabled`, and guard `activate:`. Also draw disabled rows dimmed. That visual change is not included in the patch. |
| G | 5 | Start `activate:` with `if (!self.superview \|\| row.dropdown!=self \|\| !row.enabled) return;` |
| H | 12, 13 | Left re-highlights the parent row. Home and Page Up go to the first row, End and Page Down go to the last. |
| I | 6 | In `apply:`, close the groups menu only when the grouped tabs or the selection changed. |

```diff
diff --git a/crates/shell/native/Dropdown.h b/crates/shell/native/Dropdown.h
@@ -13,7 +13,21 @@ static NSImage *dropdownIcon(NSString *name) {
 @interface DropdownAnchor : NSButton
 @property(nonatomic) BOOL hovered, menuOpen;
 @end
+// Buttons expose their cell to accessibility; a visible title hides
+// accessibilityLabel, so answer the cell's role and title here.
+@interface DropdownAnchorCell : NSButtonCell
+@end
+@implementation DropdownAnchorCell
+-(id)accessibilityAttributeValue:(NSAccessibilityAttributeName)name {
+    if ([name isEqual:NSAccessibilityRoleAttribute]) return NSAccessibilityMenuButtonRole;
+    if ([name isEqual:NSAccessibilityTitleAttribute] && self.controlView.accessibilityLabel.length) return self.controlView.accessibilityLabel;
+    return [super accessibilityAttributeValue:name];
+}
+@end
 @implementation DropdownAnchor
++(Class)cellClass { return DropdownAnchorCell.class; }
+// An auto-repeating Space that activated a row must not reopen the menu.
+-(void)keyDown:(NSEvent *)event { if (!event.isARepeat) [super keyDown:event]; }
@@ -38,6 +52,9 @@
 @property(nonatomic,weak) ToolbarDropdown *dropdown;
 @end
 
+@interface DropdownRowCell : NSButtonCell
+@end
+
@@ -54,7 +71,23 @@
+@implementation DropdownRowCell
+-(NSArray *)accessibilityAttributeNames {
+    return [[super accessibilityAttributeNames] arrayByAddingObjectsFromArray:@[NSAccessibilitySelectedAttribute,@"AXMenuItemMarkChar"]];
+}
+-(id)accessibilityAttributeValue:(NSAccessibilityAttributeName)name {
+    DropdownRow *row=(DropdownRow *)self.controlView;
+    if ([name isEqual:NSAccessibilityRoleAttribute]) return NSAccessibilityMenuItemRole;
+    if ([name isEqual:NSAccessibilityTitleAttribute]) return row.accessibilityLabel ?: row.title;
+    if ([name isEqual:NSAccessibilitySelectedAttribute]) return @(row.dropdown.highlight==row);
+    if ([name isEqual:@"AXMenuItemMarkChar"]) return row.item.state==NSControlStateValueOn ? @"✓" : nil;
+    if ([name isEqual:NSAccessibilityHelpAttribute] && row.shortcut.length) return row.shortcut;
+    return [super accessibilityAttributeValue:name];
+}
+@end
+
 @implementation DropdownRow
++(Class)cellClass { return DropdownRowCell.class; }
@@ -87,6 +120,10 @@
 @implementation ToolbarDropdown
+-(id)accessibilityAttributeValue:(NSAccessibilityAttributeName)name {
+    if ([name isEqual:NSAccessibilityRoleAttribute]) return NSAccessibilityMenuRole;
+    return [super accessibilityAttributeValue:name];
+}
@@ -96,6 +133,7 @@
     _highlight=row;
     [row setNeedsDisplay:YES];
+    if (row) NSAccessibilityPostNotification(NSAccessibilityUnignoredDescendant(row),NSAccessibilityFocusedUIElementChangedNotification);
@@ -128,6 +166,10 @@
         row.accessibilityLabel=row.title;
+        if (item.image.accessibilityDescription.length)
+            row.accessibilityLabel=[NSString stringWithFormat:@"%@, %@",row.title,item.image.accessibilityDescription];
+        if (page!=self.root && !rows.count) row.accessibilityLabel=[@"Back to " stringByAppendingString:self.root.title];
+        row.enabled=item.isEnabled;
@@ -141,6 +183,7 @@
 -(void)activate:(DropdownRow *)row {
+    if (!self.superview || row.dropdown!=self || !row.enabled) return;
@@ -152,7 +195,17 @@
-        case 123: if (self.page!=self.root) [self show:self.root]; return YES;
+        case 123:
+            if (self.page!=self.root) {
+                NSMenu *from=self.page;
+                [self show:self.root];
+                for (DropdownRow *row in self.rows) if (row.item.submenu==from) self.highlight=row;
+            }
+            return YES;
+        case 115: case 116: case 119: case 121:
+            self.highlight=(event.keyCode==115 || event.keyCode==116) ? self.rows.firstObject : self.rows.lastObject;
+            [self.highlight scrollRectToVisible:self.highlight.bounds];
+            return YES;
diff --git a/crates/shell/native/Shell.m b/crates/shell/native/Shell.m
@@ -1170,7 +1170,8 @@ -(void)apply:(NSArray *)p {
-    if (self.dropdown.anchor.tag==35 && (![old isEqual:self.selected] || ![oldTabs isEqual:tabs]))
+    NSPredicate *grouped=[NSPredicate predicateWithBlock:^BOOL(NSArray *tab, NSDictionary *bindings) { return [tab[5] length]>0; }];
+    if (self.dropdown.anchor.tag==35 && (![old isEqual:self.selected] || ![[oldTabs filteredArrayUsingPredicate:grouped] isEqual:[tabs filteredArrayUsingPredicate:grouped]]))
         [self.dropdown removeFromSuperview];
@@ -1271,6 +1272,7 @@ -(NSMenu *)tabGroupsMenu {
             item.image=[NSImage imageWithSize:NSMakeSize(12,12) flipped:NO drawingHandler:^BOOL(NSRect r) {
                 [color setFill]; [[NSBezierPath bezierPathWithOvalInRect:r] fill]; return YES;
             }];
+            item.image.accessibilityDescription=[tab[4] length] ? tab[4] : @"gray";
```

Notes for the fix owner:

- **Two different AX surfaces.** The cell overrides use the legacy `accessibilityAttributeValue:`. On NSButtonCell, setting the new-style properties (`setAccessibilityRole:`, `setAccessibilityTitle:`) changed only the role description in my probe, not AXRole or AXTitle. Confirm the result with Accessibility Inspector or VoiceOver (manual steps 1-3).
- **Fix I is deliberately narrow.** It still closes the menu when a grouped tab's title or URL changes. Rebuilding the page in place and keeping the highlight would be the fuller fix.

## Manual checks (untested automatically: 9)

Each step needs VoiceOver or a physical keyboard. Run them on a build of the commit under test, with synthetic tabs only: open about:blank or example.org pages and create groups named "Study" (blue), "Study" (red) and two unnamed groups.

1. **VoiceOver launchers.**
   1. Turn on VoiceOver with ⌘F5.
   2. Turn on keyboard navigation in System Settings > Keyboard.
   3. Press Tab from the address field until the three-dot button is focused.
   4. Expected: VoiceOver says "Browser menu, menu button". At 88c2120 I expect "⋮" or "vertical ellipsis, button" (finding 4).
   5. Move to the grid button. Expected: "Tab groups, menu button".
2. **VoiceOver navigation.**
   1. Press Space on the Tab groups button.
   2. Press Down repeatedly.
   3. Expected: each row is announced as you reach it. At 88c2120 I expect silence (finding 2).
   4. Press VO-Right instead. Note what is announced for the color-only groups (finding 1).
3. **VoiceOver group page.**
   1. Press Right on the blue "Study" row.
   2. Expected: the back row is announced without "‹" (finding 11), and the current tab is announced as checked or selected (finding 9).
4. **⌃⌘P on a physical keyboard, address field focused.**
   1. Click the address field and type text.
   2. Press ⌃⌘P once. Expected: one new group, and the text stays.
   3. Hold ⌃⌘P for 2 seconds. Expected: exactly one more group.
5. **⌃⌘P on a physical keyboard, tab focused.**
   1. Click a tab, press ⌃⌘P once, then hold it.
   2. Expected: one group per press.
6. **Keyboard menu round trip on a physical keyboard, with keyboard navigation on.**
   1. Tab to the Tab groups button and check that a focus ring is visible. Offscreen previews don't capture focus rings.
   2. Press Space, Down, Down, Right, Down, Return.
   3. Expected: the second tab in that group is selected.
   4. Press Escape inside a menu. Expected: focus stays on the launcher.
7. **Holding Space on a physical keyboard.**
   1. Tab to the Tab groups button and press Space, then Down.
   2. Hold Space on "Create new tab group" for about 1 second.
   3. Expected: one group and the menu closed. At 88c2120 I expect the menu to reopen (finding 7).
8. **Other keyboard layouts.**
   1. Switch to Dvorak, AZERTY and one non-Latin layout, such as Russian.
   2. Press ⌃⌘P where the layout's "P" key is.
   3. Record whether a group is created. The shell matches the character (`charactersIgnoringModifiers`), not the key position, so a non-Latin layout may not trigger it.
9. **System and third-party shortcut conflicts.**
   1. In System Settings > Keyboard > Keyboard Shortcuts, check every category for ⌃⌘P.
   2. Repeat steps 4-5 with any utilities you normally run, such as clipboard managers or window managers.
   3. Expected: the browser receives ⌃⌘P.

## Sanitized previews

Previews were generated with `SHELL_PREVIEW_DIR` and contain only synthetic data. They are kept outside Git, in the shared side-session notes folder of the session that started this work, under `menu-keyboard/previews/`. That folder also holds both run logs and `proposed-fixes.diff`.

- `menu-keyboard-groups.png`: groups menu with the keyboard highlight on the blue "Study" row. It shows that the duplicate and unnamed groups differ only by dot color.
- `menu-keyboard-group-page.png`: group page with "Lecture notes" highlighted.
- `menu-keyboard-overflow.png`: 40 groups at 440×340 points, with row 26 highlighted and scrolled into view.

## Limits of this run

- The key events are synthetic but go through the real AppKit queue, the local monitor and the responder chain. The timing of real hardware key repeat, input methods and dead keys is not covered (manual steps 4-8).
- Accessibility was read in-process. The real AX server path was not used, because that would need Accessibility permission for the test process.
- The test simulates keyboard navigation for the launchers when it is off. On this machine it was on, so both paths ran: with the real setting and with `MENU_KEYBOARD_SIMULATE_FKA=1`.
