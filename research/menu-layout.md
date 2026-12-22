# Menu layout stress tests

Worker 2 from [CLAUDE_UI.md](../CLAUDE_UI.md). The fixture is [crates/shell/tests/MenuLayout.m](../crates/shell/tests/MenuLayout.m). It renders the tab-group launcher menu and the three-dot menu through the production `ShellView`, `ToolbarDropdown` and `DropdownRow` code and measures the result. It doesn't change production code.

**Tested build:** `88c212032ed30b05b332926693bf80744d32ed1f` (`origin/main`, which contains the reviewed dropdown UI through `4197241`). Tested on macOS 14.8.3 with Apple clang 16.0.0 on one built-in 1470×956 pt display at 2× scale (visible frame 1470×858 pt).

**Result:** 263 pass, 5 fail, 2 untested. Of 8 visual targets, 7 match and 1 deviates. On a patched copy of the archive with the fixes for findings 2 and 3 below, the run was 266 pass, 2 fail (finding 1) and 8 of 8 targets matched. The patched copy was not committed.

## How to run

The run used a `git archive` of the tested commit in a temporary directory outside Git, with only the fixture copied in:

```sh
SHA=88c212032ed30b05b332926693bf80744d32ed1f
WORK="$TMPDIR/menu-layout-verify"
mkdir -p "$WORK/src" "$WORK/out"
git archive "$SHA" | tar -x -C "$WORK/src"
cp crates/shell/tests/MenuLayout.m "$WORK/src/crates/shell/tests/"
cd "$WORK/src/crates/shell"
xcrun clang -fobjc-arc -fblocks -framework AppKit tests/MenuLayout.m -o "$WORK/menu-layout"
MENU_LAYOUT_OUT="$WORK/out" "$WORK/menu-layout" > "$WORK/run.log"
```

In a checkout, the last two commands work from `crates/shell` without the archive. The run takes about 2 seconds. The window appears briefly, but the fixture doesn't activate the app or move the pointer.

- `MENU_LAYOUT_OUT` is optional. It must name an existing directory, which receives PNG previews and `results.tsv`.
- `MENU_LAYOUT_STRICT=1` also fails the run when a visual target deviates.
- The exit status is 1 when any functional check fails. On `88c2120` the run exits 1 because of findings 1 and 2.
- Two consecutive runs gave identical counts.

Every output line is tab-separated: `PASS` or `FAIL` for functional checks, `MATCH` or `DEVIATE` for a visual target, `UNTESTED` for a check the setup can't exercise, and `INFO` for a measurement. A `SUMMARY` line ends the run.

## What the fixture covers

| Axis | Values |
| --- | --- |
| Group sets | 0, 1, 6 and 40 groups. Each group owns one tab. An ungrouped tab is selected. |
| Names | Duplicates (`Work` twice), unnamed groups (two in the 40 set), a 63-character name, a 60-character name without spaces, emoji (including a ZWJ sequence), Chinese, Japanese, Korean, Arabic, Hebrew, mixed Arabic and Latin, Hindi, Thai, Greek and accented Latin |
| Window sizes | 440×280 (the `minSize` at [app/native/Browser.m:697](../app/native/Browser.m)), 800×600 and 1440×900. AppKit limited the 1440×900 request to 1440×858 to fit the visible frame. |
| Screen positions | An 800×600 window flush against each corner of the visible frame, plus a window overhanging the left edge and another overhanging the right edge, each leaving 220 pt visible |
| Long labels | A synthetic menu passed to the same presenter, with long German, Arabic and Japanese labels, plus a label that overflows only once its shortcut hint takes space |

Per menu and size, the fixture checks:

- row count against group count;
- that the menu frame stays inside the window and below its launcher;
- that every row spans the full menu width;
- every label's pixels: it is drawn, starts at or after 47 pt, ends before the right inset or 9 pt before the shortcut hint, isn't clipped vertically against an unclipped rendering of its first six characters, and has a tooltip when truncated;
- that the last group comes into view after mouse-wheel scrolling (whole-line, non-precise events sent to `scrollWheel:`) and is the hit-test target at its centre;
- that the last group's submenu selects that group's own tab;
- that duplicate names select different tabs;
- that the last group chip in the tab strip can be reached by wheel scrolling.

## Visual targets

Measured at 800×600 with six groups, from pixels drawn at 2× scale.

| Target | Measured | Result |
| --- | --- | --- |
| Dark rounded menu, about 241 pt wide | 241 pt wide. Surface rgb(25,29,30), corner radius 12 pt with masking. Three-dot menu is 265 pt. | Match |
| 49 pt create row | **38 pt** | **Deviates by 11 pt** |
| Stacked-plus icon | `plus.square.on.square`, 16 pt box, 12.5×13.5 pt of ink, centre x 27.8 pt | Match |
| ⌃⌘P hint | Present, right inset 20 pt, 11.5 pt from the end of the label ink | Match |
| Thin divider | 1 pt, full width, rgb(64,85,89). 5 pt below the create row and 8 pt above the first group. | Match |
| 28 pt rows | 28 pt | Match |
| Colour dot about 13 pt across, centred 28 pt from the left | 13.0 pt across (a 12 pt image drawn into a 13 pt square), centre x 28.0 pt | Match |
| Text starts about 48 pt from the left | Ink starts at 48.5 pt (the rect starts at 48 pt). RTL labels start at 48.5–49 pt. | Match |
| Hover fills the row | All four edges of a hovered 241×28 row match the fill. Unhovered rows stay clear. | Match |

## Measured gaps, clipping and hit targets

- **Insets:** 6 pt at the top and 11 pt at the bottom. Right text inset 20 pt. The label rect stops 9 pt before the shortcut hint, so visible label-to-hint gaps measured 11.5–13.5 pt with truncated long labels.
- **Height cap:** the menu height is capped at the space between the launcher and 6 pt above the window bottom. At 440×280 that is 156 pt, which holds the create row, the divider and 3.4 group rows. Six groups already need scrolling at the minimum size. Forty groups are 1189 pt of content.
- **Scrolling:** reaching the last of 40 groups took 35 wheel steps (3 lines each) at 440×280, 24 at 800×600 and 16 at 1440×858. The last row ends 11 pt above the visible bottom.
- **Truncation:** every truncated group label ended within the label rect, and its tooltip carried the full name. No label was clipped vertically, including Thai, Hindi, CJK and emoji.
- **Hit targets:** the launcher is 28×28 pt and the three-dot button 36×32 pt. Create row 241×38 pt, group rows 241×28 pt, three-dot rows 265×28 pt. Group chips are 30–110 pt wide with a 34 pt tall hit area, though the drawn pill is 20 pt tall.

## Findings

### 1. Menus can open partly offscreen when the window overhangs a screen edge (FAIL)

With the 800×600 window overhanging the left edge so 220 pt remains visible, the three-dot button is onscreen at x 174–210, but the menu spans x −55…210: 55 pt is offscreen. With the window overhanging the right edge, the launcher is onscreen at x 1256–1284, but the menu spans x 1256…1497 on a 1470 pt screen: 27 pt is offscreen. Windows flush against all four corners pass.

**Cause:** the dropdown is a subview of `ShellView` ([Shell.m:1298-1308](../crates/shell/native/Shell.m)), so it can never extend past the window. It is placed only within the window's bounds ([Dropdown.h:111-114](../crates/shell/native/Dropdown.h)). When less of the window is onscreen than the menu's width plus its 6 pt margins (275 pt for the three-dot menu, 253 pt for the group menu), part of the menu is offscreen whatever its `x`. A clamp against `screen.visibleFrame` inside `show:` was tried on a patched copy and changed nothing, because the onscreen part was narrower than the menu.

**Fix (not minimal):** present `ToolbarDropdown` in a borderless child `NSPanel` positioned in screen coordinates and clamped to `screen.visibleFrame`, the way hover cards already are at [Shell.m:1067-1080](../crates/shell/native/Shell.m). This moves outside-click handling and key routing, so it belongs with Codex's menu-dismissal work. **Severity:** low. It needs a window dragged mostly offscreen.

### 2. A label truncated by a shortcut hint gets no tooltip (FAIL, latent)

The tooltip test at [Dropdown.h:131](../crates/shell/native/Dropdown.h) compares the title with `width-68`, but a row with a shortcut has only `width-68-hintWidth-9` for its label. A title between those two widths is truncated with no tooltip. The fixture builds such a title ("Reopen tab tab …" beside ⇧⌘T) and fails at all three sizes. No production row hits this today, because only the fixed English create row and three-dot rows carry hints. It would surface with localization or longer menu items.

**Minimal fix:** at line 131, subtract the hint before comparing:

```objc
CGFloat room=width-68-(row.shortcut.length ? ceil([row.shortcut sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13]}].width)+9 : 0);
if ([row.title sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13]}].width>room)
```

### 3. The create row is 38 pt, not 49 pt (DEVIATE)

[Dropdown.h:125](../crates/shell/native/Dropdown.h) sets `38`. Changing it to `49` matches the reference. The cost is 11 pt of the 156 pt available at the minimum window size, leaving 3 visible group rows instead of 3.4.

### 4. No cue that rows are hidden below (observation)

The scroller is overlay style and autohides, as set at [Shell.m:1301-1303](../crates/shell/native/Shell.m). At 440×280 with six groups, the menu cuts the fourth row in half and shows no scroller (see `groups-six-440x280.png`). The half-cut row is the only cue. **Minimal fix:** call `[self flashScrollers];` at the end of `show:` ([Dropdown.h:141](../crates/shell/native/Dropdown.h)) when the document is taller than the viewport. This one was not tried.

### 5. Duplicate group names are told apart only by colour (observation, for the keyboard and accessibility worker)

Two groups named `Work` produce rows whose accessibility labels are both `Work` ([Dropdown.h:130](../crates/shell/native/Dropdown.h)). The same happens with every unnamed group, which is labelled `Unnamed group` ([Shell.m:1268](../crates/shell/native/Shell.m)). Clicks are routed correctly (duplicates selected tabs 2 and 3). A screen reader user can't distinguish the rows. One option is to append the colour name to the accessibility label, for example `Work, blue group`. That belongs to `claude/menu-keyboard`'s scope, so it is noted here only.

### Not findings

- RTL labels (Arabic and Hebrew) start at the text column like LTR labels, and truncate at their logical end.
- Emoji, ZWJ sequences, CJK, Hindi and Thai draw without vertical clipping.
- The hover fill reaches all four edges of the row.
- The unnamed group chip in the strip is an unlabeled pill. Its tooltip reads "Unnamed group".

## Untested

- **Two edge-overhang cases:** the group menu with the window overhanging the left edge, and the three-dot menu with it overhanging the right, can't be tested, because the launcher itself is offscreen.
- **Other setups:** a second display, Stage Manager, full-screen Spaces, and accessibility text-size or Increase Contrast settings. The menu font is a fixed 13 pt, so Dynamic Type doesn't apply.
- **Live input:** physical trackpad momentum scrolling, and the visual rendering of hover while a real pointer moves. These need manual checking.

## Previews

The run wrote sanitized PNG previews at 2× scale. They contain synthetic tabs and `https://example.org/` only. Copies are outside Git in the shared notes folder for this group of sessions, under `menu-layout/previews/`:

- `groups-six-800.png`: six groups, hover on the second `Work`
- `groups-six-440x280.png`: the same at the minimum size, with the fourth row cut and no scroller
- `groups-forty-440x280-scrolled.png`: forty groups scrolled to `Last group 40`
- `three-dot-440x280.png`: the three-dot menu at the minimum size
- `long-labels-440x280.png`: truncated long labels beside shortcut hints

None are committed. `previews/` holds images that progress.md links to, and this worker owns only its two files.

## Proposed Cargo registration

The fixture isn't registered in the Cargo native suite. It would fail there because of findings 1 and 2. After finding 2 is fixed, the overhang checks for finding 1 could report UNTESTED rather than FAIL until the menu moves to a child panel, or stay as a known failure, at the main chat's choice. Then the B owner could add this test to [crates/shell/tests/native.rs](../crates/shell/tests/native.rs):

```rust
#[cfg(target_os = "macos")]
#[test]
fn native_menu_layout() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-menu-layout-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("menu-layout");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/MenuLayout.m"))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}
```

The edge-overhang checks depend on the screen layout. On a machine where those anchors land offscreen, they report UNTESTED instead of failing.
