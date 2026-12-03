# SVG Browser

A native macOS app for browsing, searching and copying SVGs from a folder tree. The README covers what users see. This file records the design decisions and the problems already solved, so they are not reopened by accident.

## Build, run, test

```sh
swift build                 # debug build
swift test                  # Swift Testing unit tests (Tests/SVGBrowserTests)
./build-app.sh              # release build → "build/SVG Browser.app" (ad-hoc signed)
open "build/SVG Browser.app"
```

- SwiftPM only. There is no Xcode project, and you can open `Package.swift` in Xcode.
- `build-app.sh` writes `Info.plist` by hand. The bundle ID is `io.github.kswedberg.svgbrowser`.
  - It was `local.svgbrowser` before the GitHub repo. Changing it again would reset everyone's settings.
- The version comes from the latest `vX.Y.Z` tag (0.0.0 before the first release, or `VERSION=`). The build number is the commit count.
- Swift 6 language mode, no third-party dependencies.
- macOS 26 minimum. It is needed for the `DropSession` form of `dropDestination`, and it also covers `toolbarBackgroundVisibility` (macOS 15).
  - `Package.swift` writes the version as `.macOS("26.0")`, because `.v26` needs swift-tools-version 6.2.
  - `LSMinimumSystemVersion` in `build-app.sh` must match. Use Apple frameworks: SwiftUI, AppKit, NaturalLanguage, and Foundation's `XMLDocument`.
- The app is not sandboxed. The base folder is stored as a plain path, with no security-scoped bookmark.

## Releases

- Unsigned for now. There is no Apple Developer ID, so the app is only ad-hoc signed.
  - Users clear the quarantine flag once ("Open Anyway", or `xattr`). The README and the release notes say how.
  - Signing and notarizing would need a $99/year Apple Developer membership. The Mac App Store would also need sandboxing, which is a folder-access rework.
- `release.sh` publishes the version tag on HEAD.
  - It runs only with a clean tree and a pushed tag.
  - It runs `swift test` and `build-app.sh`, zips with `ditto -c -k --keepParent`, then runs `gh release create`.
  - Release notes are install instructions plus notes GitHub generates from merged pull requests.
  - When `gh` has its own saved login, `release.sh` uses it rather than a `GITHUB_TOKEN`/`GH_TOKEN` from the environment. The author's shell exports a token that is invalid for this repo, and `gh` prefers environment tokens. Scripts do not see the author's shell shortcut that works around this.
  - The login is checked before the tests and build, so a bad login fails fast.
- CI (`.github/workflows/test.yml`) runs `swift test` and `build-app.sh` on pushes to `main` and on pull requests.
  - It runs on `macos-26`, because the app needs the macOS 26 SDK.
  - It fetches full history, so the version can be read from tags.
- MIT license.

## Source layout

| File | Owns |
|------|------|
| `SVGFile.swift` | `SVGFile` model, `SVGScanner` (scan, tag file I/O, sections, top-level folders), `SVGSearch` |
| `Tagger.swift` | Tag generation (words, lemmas, synonym table, word embedding) |
| `SVGTransform.swift` | `SVGOptimizer` and `SVGSprite` (XML-based) |
| `Library.swift` | `@MainActor @Observable` store: base folder, loading, copy-to-pasteboard |
| `Views.swift` | App, menu commands, sidebar, grid, list, settings, thumbnails |
| `GridNavigation.swift` | Arrow-key movement in the sectioned grid (pure, unit-tested) |
| `DetailWindows.swift` | Preview window (`PreviewModel`, `PreviewWindow`), the Get Info tray (`InfoTray`, `InfoTrayView`, `SVGInfo`) and View Source windows (`SourceView`) |
| `HelpView.swift` | The Help window (Help › SVG Browser Help, ⌘?) |
| `Icon/AppIcon.svg` | App icon source (1024×1024) |
| `Icon/render-icon.swift` | Renders the SVG to an `.iconset`, which `build-app.sh` turns into `AppIcon.icns` |

Keep pure logic in the first three files with no SwiftUI, so it stays unit-testable. Scanning runs in `Task.detached`, and results are published on the main actor. A newer reload cancels an older one.
- The cancel is passed on to the detached scan with `withTaskCancellationHandler`, because a detached task is not cancelled with the task that awaits it. The cancelled scan stops tagging and saves no tags (a test covers this). Before, a replaced scan kept tagging, waiting on iCloud downloads, and wrote `svg-tags.json` into the folder the user had left.

- iCloud: when "Optimize Mac Storage" has offloaded SVGs, the scan asks iCloud to download every one that is not downloaded (`startDownloadingUbiquitousItem`) before tagging reads them.
  - Offloaded files are found by their `SF_DATALESS` stat flag (`SVGScanner.isOffloaded`). Do not use `ubiquitousItemDownloadingStatusKey`: it made scanning 13,700 files take 25 s instead of 0.14 s.
  - A full scan with all tags saved takes about 0.4 s. Tagging new SVGs takes about 1 ms each once they are downloaded. Loading folder by folder was considered and rejected, because scans are this fast.
  - Reading such a file on its own waits about 0.6–0.8 s for its download. One at a time, newly added offloaded icon packs kept the app on "Scanning and tagging SVGs" for many minutes.
  - Requested together, 769 files were downloaded in about 30 s.
  - When tagging must wait for 100 or more downloads, the loading text (`StatusBar.loadingText`, unit-tested) changes from "Scanning and tagging SVGs…" to "Downloading N SVGs from iCloud. This can take a few minutes." The count comes from `Library.downloadCount`. Fewer than 100 take only a few seconds, so the message would just flash.
  - The loading screen shows this text on the first scan. On a Reload, the icons stay on screen, so the status bar shows it instead.
  - The count includes only offloaded SVGs that have no saved tags, because those are the ones the scan reads.
  - `loadID` keeps a replaced scan from setting the count.

## Persisted state

- UserDefaults keys:
  - `baseFolder`: a path.
  - `viewMode`: `grid` or `list`.
  - `scopes`: the selected sidebar folders as an array. `[""]` means All SVGs. The older single-folder `scope` key is read only when `scopes` is missing.
  - `gridPreviewSize` and `listPreviewSize`: the slider values, in points.
  - `showStatusBar`: whether the status bar is shown.
  - `showInfo`: whether the info tray is open or minimized.
  - `previewColors`: the Settings › Previews choice: `automatic`, `light`, `dark` or `checkerboard`.
- `svg-tags.json` lives in the base folder:
  - One line per SVG: `"relative/path.svg": ["tag", …]`. This keeps the file easy to read, hand-edit and diff.
  - Later scans generate tags only for SVGs missing from the file.
  - Entries for SVGs that were not found are kept. A renamed folder, or an iCloud file that is not downloaded, must not erase hand edits. A test covers this.
  - "Regenerate All Tags…" (Settings) rebuilds the file from the SVGs that exist and discards edits. It asks first, because it cannot be undone.
  - If the file cannot be read or decoded, the app reports it and never overwrites it, because it may hold hand-edited tags. Reading fails without permission, or offline for a file that is only in iCloud. Before, a read failure was treated as a missing file, and the scan replaced it. A test covers both.

## Decisions

### Tagging
- Sources: the words in the file name, the `<title>` and the folder path. Name words are expanded with:
  - their lemma (NLTagger)
  - a curated icon-synonym table (gear → settings, trash → delete)
  - `NLEmbedding` neighbors with cosine distance < 0.8, at most 3
- Why the curated table: the embedding misses UI meanings, such as plus → add and magnifier → search. The 0.8 cutoff was tuned on real icon names. Some noise is accepted (dog → cat), because tag matches rank below name matches.
- Per-file LLM tagging was rejected. It would be far too slow for thousands of files.

### Search
- Every query word must be a substring of the name or a prefix of a tag.
- Rank order: exact name, then name prefix, then name contains the query, then all words in the name, then tag-only match.
- Search is limited to the selected sidebar folder.
- Results are one flat section. Each result shows its relative path.

### Parsing untrusted SVGs
- Icon packs are untrusted input. Always parse with `parseSVG`, which sets `.nodeLoadExternalEntitiesNever`.
  - With the default `XMLDocument` options, `<!ENTITY x SYSTEM "file:///…">` pasted local files into Copy Optimized and Copy as Sprite output.
  - The defaults also fetched URLs.
  - A test covers this.

### Optimizer
- It is a conservative subset of SVGO:
  - drop comments, processing instructions, `<metadata>`, and editor-namespace elements and attributes
  - drop unreferenced IDs, empty `g`/`defs`, and whitespace-only text
  - remove the root `version`/`x=0`/`y=0`
  - round numeric attributes to 3 decimals, except `transform`: `scale(0.0234375)` became `scale(.023)` and shrank an icon by 2 %. SVGO keeps 5 decimals in transforms for the same reason.
- Unparsable input is returned unchanged.
- Number rounding must not break path arc flags:
  - A number directly after a digit or `.` is never touched, because `01.665` is flags `0`, `1` and then `1.665`.
  - When rounding drops the decimal point, a space is added before a following `.5`.
  - `-0` is kept.
  - Tests cover these cases.
- Verified to render the same as the original on 8,550 real icons (pixel comparison). Re-run a similar check after changing optimizer rules.

### Sprite
- One `<symbol>` per SVG. The ID comes from a slug of the file name; duplicates get `-2`, `-3`, and so on.
- Root presentation attributes (`fill`, `stroke`, …) move to the symbol.
- Internal IDs are prefixed with the symbol ID, and `url(#…)`/`href="#…"` references are rewritten.
- The sprite is hidden with `position:absolute;width:0;height:0`, not `display:none`, because `display:none` breaks gradients and masks.
- The sprite is built from optimized SVGs.

### Copy and selection
- Copy formats come from `Library.CodeFormat`. Several SVGs are joined by newlines.
  - ⌘C copies `.web`: the code starts at the `<svg` tag (`SVGText.fromRoot`), so it can be pasted into HTML. The context menu calls it "Copy for Web". The Edit menu keeps the standard "Copy" title, because that same item copies text in the search field.
  - ⌥⌘C copies `.fileContents`: each file exactly as it is.
  - ⌃⌘C copies `.optimized`. It moved from ⌥⌘C, which now copies file contents.
  - ⇧⌘C copies a sprite.
- The context menu acts on the whole selection when the clicked item is selected, like Finder.
- The selection is deliberately kept across folder and search changes, so a sprite can collect icons from several places. After a reload, it drops files that no longer exist. The status bar makes this visible: "3 of 240 selected (5 in total)" when part of the selection is not shown.
- The menu item is named "Deselect All" (⇧⌘A), the standard Mac term.
- Dragging SVGs out gives one plain-text item with the same `.web` code as ⌘C (`Library.dragItem`), so editors and IDEs insert the code. A file URL was not added, because some editors would open the file instead of inserting its code.
  - `SVGText.fromRoot` drops XML declarations, comments and DOCTYPEs before the root `<svg` tag. Checked on all 8,550 test icons: 2,414 lose a prolog, and all still render.
  - Grid cells use `.onDrag`.
  - List rows use `.itemProvider`, because `.onDrag` on a row stops clicks from selecting it.
  - A table drag asks every selected row for an item. Only the first selected row returns the combined code, and the others return nil. Otherwise the drop receives the selection once per row.

### Menus
- `BrowserCommands` owns all shortcuts. Toolbar buttons have none, to avoid duplicate key equivalents.
- Menu items reach the selection through `@FocusedBinding(\.selection)`, set with `.focusedSceneValue(\.selection, $selection)`.
  - Never put closures (or structs holding closures) in focused or environment values. Closures never compare equal, so every reader, here the whole menu bar, re-evaluates on each update. This is Apple's SwiftUI guidance.
- View › as Grid / as List is an inline `Picker` bound to `viewMode`, not toggles with closure bindings. It sits after the sidebar item, because an inline picker adds its own separators and would otherwise start the menu with one.
- Shortcuts: ⌘1/⌘2 for grid/list, ⌘R for Reload, ⌘O for File › Open Folder…, ⌥⌘R for File › Show in Finder (as Reveal in Finder in VS Code), ⌥⌘F for Edit › Search (as in Finder and Mail).
- Edit › Search (⌥⌘F) focuses the search field through `.searchFocused`.
  - The menu sets `searchRequest`, a plain `Bool` binding published with `focusedSceneValue`. `ContentView` sees the change, focuses the field and resets the flag. A focus binding built with closures would break the no-closures rule above.
  - Verified in a test copy: the first responder moves from the content to the search field's editor.
  - With `CommandGroup(after: .textEditing)` the item lands after Copy as Sprite, in its own section before AutoFill.
- Reload is disabled while a scan runs. A second scan could read the tag file before the first one rewrites it, and then show stale tags. `SidebarCommands()` adds the sidebar toggle.
- Edit › Copy and Select All are the standard responder-chain items. This keeps ⌘C/⌘A working in the search field.
- Help › SVG Browser Help (⌘?) opens a SwiftUI `Window` scene with `HelpView`, which replaces the default "Help isn't available" item. An Apple Help Book (a separate bundle that needs a search index and registration) was avoided as too much setup.
- When a menu item, shortcut or user-facing behavior changes, update `HelpView` (prose and the shortcut list) and the README menu table too.

### Preview window, info tray and View Source windows
- **Preview:** double-click opens a single `Window("Preview")`, like Quick Look. Opening another SVG reuses the window.
  - `PreviewModel` is shared through the environment. It snapshots the shown SVGs in display order when the preview opens; ← → ↑ ↓ step through them and wrap around.
  - The window reuses `EditCommandResponder`: Copy, the arrow keys, and Esc (`cancel`) to close. It also publishes `PreviewModel.selection` (a one-item set) as the focused `selection`. So ⌥⌘C, ⌃⌘C, ⇧⌘C, ⌘I, ⌥⌘U and ⌥⌘R act on the SVG shown.
  - ⌘W and the close button come with the window.
  - It draws the SVG at 1,024 pt (`SVGImageCache` `points:`), so it stays sharp.
- **Double-click detection:**
  - In the grid, `click` checks `NSApp.currentEvent?.clickCount == 2`. A separate count-2 tap gesture would delay single clicks.
  - It reads the click count and modifier keys only from a mouse event. `clickCount` throws on any other event.
  - Grid cells have `.accessibilityAction`, which calls `click`. The tap gesture alone gave the button no press action, so VoiceOver could not select an SVG.
  - VoiceOver's press comes with whatever event came last, often a key press, so it acts as a plain click. Verified in a test copy: without the mouse-event check, a press after a key press crashed the app. With it, the press selects the SVG, and ⌘-click and double-click still work.
  - The list uses `.contextMenu(forSelectionType:primaryAction:)`. The table's own menu targets the clicked row, or the selection when that row is in it, and `primaryAction` handles double-click and Return.
- **Get Info (⌘I): the info tray**, not a window. It replaced the earlier one-window-per-SVG Get Info.
  - It sits at the bottom of the sidebar and shows one SVG: the last selected one. With the tray open, it slides up over the folder list. Minimized, only its header shows.
  - ⌘I toggles it, and the menu item reads Get Info or Hide Info. Clicking the header toggles it too. The state is saved in `showInfo`.
  - `InfoTray` (`@MainActor @Observable`, in the environment) holds `isOpen` and `fileID`. It uses plain UserDefaults with `didSet`, because `@AppStorage` does not work inside `@Observable`.
  - It is injected into the Preview scene too, because `CopyMenu` (Get Info) reads it there.
  - "Last selected" comes from `InfoTray.target` (pure, unit-tested). It runs on selection changes:
    - One SVG added: that one.
    - Several added at once (⇧-click, Select All): the one farthest from the current SVG in display order, which is where a ⇧-click range ends.
    - None added: the current SVG while it stays selected, else the first selected one.
  - Get Info from a menu or the context menu (`InfoTray.show`) shows the right-clicked SVG, or the preview's SVG, when the current one is not among the targets.
  - The tray is a `safeAreaBar(edge: .bottom)` on `SidebarView`, so rows scroll under it and every row can still be scrolled into view. It is attached in `ContentView`, so tray changes don't rebuild the folder list.
  - It has no background or shadow of its own. The sidebar is Liquid Glass, and glass takes no material on top.
    - The system scroll edge effect marks rows under the tray.
    - The style is `.hard`, because the tray shows text at rest and needs a backing, not just a fade.
    - This follows the liquid-glass skill: no hand-made scrims under bars.
  - Tray text is `.primary`, with labels set apart by weight. `.secondary` is too faint on glass.
  - Under Reduce Motion it crossfades instead of sliding.
  - Line limits on Where (3) and Tags (4) keep the tray shorter than the sidebar. The full text is in the tooltip.
  - File facts are read in `.task(id: file)`, not during `body`. The id is the whole `SVGFile`: the same view shows another SVG when the selection changes, and two SVGs can share a modification date.
- **Show in Finder (⌥⌘R):** File menu and context menu. It reveals one SVG, the last selected one, with `NSWorkspace.activateFileViewerSelecting`.
  - It picks the SVG the same way as Get Info (`InfoTray.file(for:in:)`): the info tray's SVG when it is among the targets, else the first target in library order.
  - It reveals one SVG, not the whole selection, because a selection can span many folders.
- **View Source (⌥⌘U, as in Safari and Chrome):** File menu and context menu. It opens a `WindowGroup(id: "source", for: SVGFile.ID.self)` window per SVG, so asking again for the same SVG brings its window forward.
  - It opens at most 10 windows (`openSourceWindows`), so Select All then ⌥⌘U can't open thousands.
  - It shows the file exactly as it is (`SVGText.read`, the same text as Copy File Contents). It is read-only and not reformatted.
  - The text is a read-only `NSTextView`, not SwiftUI `Text`, which lays out the whole string at once and is slow on large files. Edit › Copy and Select All reach it through the responder chain.
  - It uses TextKit 1 (`usingTextLayoutManager: false`) with noncontiguous layout. A minified SVG is one paragraph, and TextKit 2 lays out whole paragraphs. On a 1.3 MB one-line file, TextKit 2 took 0.2–0.6 s for each scroll, selection or redraw, and stalled the app for about 17 s when other windows opened. TextKit 1 is instant after the first layout.
- In list view, the tags line is `.caption` and `.tertiary`, quieter than the name.

### Keyboard focus
- The grid or list gets initial focus, like Finder's file view. Secondary controls such as the slider, search field and sidebar are reached with Tab or a click.
  - Without this, when system keyboard navigation is on, macOS gave the first focusable control, the status-bar slider, focus at launch.
- `focusedMode` records which view mode's content last took focus. Content takes focus when `focusedMode != mode`, which is true at launch and after ⌘1/⌘2.
  - Folder changes do not take focus, so arrowing through the sidebar keeps working.
  - An `onChange(of: mode)` flag was too late: the new view is created before `onChange` runs.
- The list uses `@FocusState`. The grid's `ResponderView` makes itself first responder from `viewDidMoveToWindow`, one run-loop turn later.
- `ResponderView` handles Tab and ⇧Tab itself (`selectNextKeyView` / `selectPreviousKeyView`), because its `keyDown` would otherwise swallow them.
- Verified Tab loop: sidebar → toolbar controls → search → grid → slider → sidebar.

### View structure and performance
- The sidebar is its own `SidebarView`, so selection changes don't rebuild it.
- `ContentView` caches the folder sections and search results in `@State`. They are refreshed with `onChange` of the query, the active folder, and `Library.revision` (bumped after each load). A selection click no longer re-runs the search over every file.
- Counts use `countLabel` ("1 SVG", "8,550 SVGs", "1 result"). The UI is English only, with no String Catalog.
- A problem with the tag file shows as a banner above the content, with an Open Settings button.
  - Do not put `.fixedSize(horizontal: false, vertical: true)` on text in that banner. The text's ideal height at a narrow width became the window's minimum height, and the whole layout broke.

### Sidebar
- It shows All SVGs plus the top-level subfolders with counts. Nested folders appear as sections in the content area.
- Use plain `String` tags on sidebar rows (`.tag("")`, `.tag(folder.name)`). A `String?` tag can be selected from code but not by clicking. That is why All SVGs once could not be clicked.
- It uses multiple selection (`Set<String>`): ⌘-click and ⇧-click come from the table itself.
- All SVGs (`""`) and folders exclude each other. `.onChange(of: scopes)` keeps whichever was just picked:
  - All SVGs plus folders, where All was already selected, becomes just the folders.
  - All SVGs plus folders, where All was just added, becomes `[""]`.
  - An empty selection becomes `[""]`.
- `scopes` is saved in `.onChange(of: scopes)`, not in the binding's setter.
- `activeFolders` is the saved folders that still exist; empty means all SVGs. Search and sections filter by each file's top-level folder.
- The title shows one folder's name, or a list ("boxicons, feather, and tabler").
- The list and grid have `.id(activeFolders)`, so changing folders starts at the top.

### Grid
- Each section has its own `LazyVGrid` inside a `LazyVStack` with pinned headers. This lets the headers span the full width, flush against the sidebar. Do not go back to one grid with outer padding.
- Click selects, ⌘-click toggles, and ⇧-click adds the range from the anchor (the last plain-clicked or ⌘-clicked SVG).
- Arrow keys move the selection (`GridNavigation`): left and right by one SVG, up and down by one row, crossing into the next or previous folder section.
- ⇧-arrow keys extend the selection, as ⇧↑/⇧↓ do in the list (verified in a test copy).
  - The grid keeps a `lead`: where ⇧-arrows or ⇧-click last extended the selection to. ⇧-arrows move the lead and select the range from the anchor to it, in display order. So ⇧↓ adds a whole row, and moving back toward the anchor shrinks the selection.
  - `GridNavigation.extend` (pure, unit-tested) replaces the old anchor-to-lead range with the new one. SVGs selected outside it by ⌘-click stay selected.
  - Plain arrow keys move on from the lead, as in a table. A click or a plain arrow key clears the lead.
  - `ResponderView` gets them as `moveLeftAndModifySelection:` and the like (`extend`).
- Return (`insertNewline:`, `open`) opens the preview of the first selected SVG in display order, as in the list.
- VoiceOver: each cell has a press action (select, through `click`) and an "Open Preview" action, so VoiceOver can do what a click and a double-click do. Verified in a test copy.
  - The column count is worked out from the measured grid width, using the same cell width, spacing and inset as the `LazyVGrid`.
  - The selected SVG is scrolled into view.
- Jump keys (both views, and the preview window for the first two):
  - ⌘↑/⌥↑ select the first SVG, and ⌘↓/⌥↓ select the last one, as in Finder.
  - Home/End scroll to the top or bottom without changing the selection.
  - ⇧↑/⇧↓ stay the standard extend-the-selection keys. The user first asked for ⇧↑/⇧↓ as the jump keys, and chose these instead.
- In the grid, `ResponderView` gets these from the standard key bindings: `moveToBeginningOfDocument:`/`moveToEndOfDocument:` (⌘), `moveToBeginningOfParagraph:`/`moveToEndOfParagraph:` (⌥) and `scrollToBeginningOfDocument:`/`scrollToEndOfDocument:` (Home/End).
  - ⌥↑ also sends `moveBackward:` (and ⌥↓ `moveForward:`). Both are overridden to do nothing, so they don't beep.
- Grid scrolling to the top or bottom uses `ScrollPosition.scrollTo(edge:)`.
  - `proxy.scrollTo` cannot reach a cell of a nested lazy grid that is far off screen, and that includes `ScrollPosition.scrollTo(id:)` with `.scrollTargetLayout()`.
  - A section's ID scrolls to its header.
  - Verified in a test copy, two runs: End, ⌘↓ and ⌥↓ reach the bottom, and Home, ⌘↑ and ⌥↑ reach the top.
- Read modifier keys from `NSApp.currentEvent?.modifierFlags`, not `NSEvent.modifierFlags`. That gives the keys pressed during that click, and it also works with test events.
- `EditCommandResponder` is a hidden `NSView` behind the grid. A click makes it first responder, so Edit › Copy, Select All and the arrow keys reach the grid.
  - Why: SwiftUI `.focusable()` (even `interactions: .edit`) and `@FocusState` did not take focus on click.

### List
- The list uses native `List(selection:)` and `.onCopyCommand`.
- Jump keys in the list (verified in a test copy):
  - ⌥↑/⌥↓ are the table's own. They select the first or last row and scroll all the way, and ⇧↓ extends from there.
  - ⌘↑/⌘↓ and Home/End are `.onKeyPress` handlers that use `proxy.scrollTo`: the first section (so its header shows) or the last row.
  - The table's own End stops short. It measures rows lazily, so the list grows after it scrolls. Its Home also stopped partway once End had run.
  - Natively, ⌘↓ selected the first row.
  - After ⌘↑/⌘↓, ⇧↑/⇧↓ need one plain arrow first, because the table only extends from selections it made itself.
- Section headers have `.selectionDisabled()`. Without it, Select All also selects the header rows, which are tagged with the folder ID.

### Toolbar and layout
- `.toolbarBackground(.hidden, for: .windowToolbar)` keeps the sidebar edge as one straight line. With the default background, the toolbar region starts 2–3 pt left of the split-view divider.
- Because the background is hidden, the content has `.clipped()`, so scrolled icons don't appear under the toolbar. The Help window's scroll view is clipped for the same reason, so text doesn't scroll under its title bar.

### App icon
- The icon is an SVG, rendered with macOS's own SVG renderer (the one the app uses for previews), then packed with `iconutil`.
- `build-app.sh` re-renders it only when the SVG or the script is newer than `build/AppIcon.icns`.
- The renderer supports gradients, opacity, transforms and even-odd fills, but no filters. Shadows are made from stacked translucent shapes, not blur.
- The design follows the macOS icon grid: an 824 pt rounded square inside the 1024 pt canvas.
- The style is Japanese minimalist: one off-white (#FFF7EC) ensō, a Zen brush circle, on a persimmon-orange gradient (#F48A4A to #E4612D), with lots of empty space. It replaced an earlier "techie" design: a violet grid with a pen-tool curve.
- An eye sits in the center of the ensō, for viewing and browsing. It is an off-white almond whose upper lid arches more than the lower one.
  - The pupil is a circle filled with the background gradient. The gradient uses `userSpaceOnUse`, so the pupil matches the background exactly and looks like a hole.
  - The stroke is a single filled path made of points along a circle. It lands heavily at the lower left with a rounded start, swells, then thins into a dry tail. It leaves a small gap.
  - It still reads at 32 pt.
  - To change the shape, regenerate the points; for colors, edit the SVG directly.
- It is a classic `.icns`, not a layered Icon Composer `.icon`. That format needs Xcode's asset compiler, which this SwiftPM build does not use.

### Status bar
- It works like Finder's status bar: a thin bar at the bottom of the content, with the count centered and the size slider at the right end.
- View › Hide Status Bar (⌘/) toggles it, and the choice is saved in `showStatusBar`. The window has no subtitle.
- The text comes from `StatusBar.text`, which is unit-tested: "240 SVGs", "3 of 240 selected", or "… (5 in total)".
  - While a Reload runs, it shows `StatusBar.loadingText` instead.
  - The text is padded by the slider's width on both sides. It stays centered and never runs under the slider. A long message truncates, and its tooltip shows the full text.
  - "Of" counts the SVGs shown: the selected folders, or the search results.
  - `visibleIDs` is cached next to `sections`, so a selection click does not rebuild it.

### Preview size
- The slider is at the right end of the Finder-style `StatusBar`, not in the toolbar. The grid and the list each keep their own size (`PreviewSize`): 32–128 pt (default 48) in the grid, 16–64 pt (default 28) in the list.
- Grid cell width is `max(80, tile + 40)`, where the tile is the preview plus its padding (`SVGThumbnail.tileSize`). Small previews therefore fit more columns: 7 at 32 pt and 3 at 128 pt, in a 900 pt window.
- Arrow-key column math uses the same cell width.
- The 128 pt maximum matches the size the image cache renders at, so previews never scale up.

### Thumbnails
- `NSImage` renders SVG natively. Images are cached in an `NSCache`.
  - The cache key and `SVGThumbnail`'s input include the file's modification date, so a file edited on disk redraws after Reload.
  - Clearing the cache alone would not be enough: SwiftUI never redraws a view whose inputs are unchanged.
- Each image is resized to 128 pt on its longest side, so SwiftUI scales down instead of up and the preview stays sharp.
- Before drawing, `SVGText.spacingArcFlags` puts a space after every arc flag in `d` attributes (unit-tested).
  - macOS's SVG renderer misreads some packed flags (`a3.42 3.42 0 001.946.806`), and browsers do not. On the author's icons, 17 Heroicons drew as scribbles, including badge-check, cake, link and wifi. Simple packed flags render correctly, and the exact trigger was not found.
  - Spacing every flag fixed all 17 and changed no other render (pixel comparison across all test icons).
  - Only previews use it. Copied code stays as it is in the file. A file the spacing leaves unchanged still loads with `NSImage(contentsOf:)`.
  - Previews read files as UTF-8 only. The spaced text goes to the renderer as UTF-8, and a UTF-16 file's XML declaration would then name the wrong encoding, so it would not draw.
- Everything else reads files with `SVGText.read` (unit-tested): copying, View Source, tagging and Get Info. It handles UTF-8, a byte-order mark's encoding, or an 8-bit encoding named in the XML declaration (`encoding="ISO-8859-1"`). `String(contentsOf:usedEncoding:)` alone fails on those, so copying such a file beeped.
- A preview that looks cut off is usually the file's fault: the paths draw past the viewBox, and browsers clip them the same way. One IcoMoon Font Awesome export rounded each glyph's width down (27 instead of 27.43).
- Settings › Previews (`PreviewColors`) sets the tile behind every preview: grid, list, info tray and Preview window. `TiledSVG` draws an SVG on its tile for all of them.
  - Automatic (the default) is white in Light Mode and #121212 in Dark Mode. Light and Dark always use one of them.
  - Checkerboard follows the appearance, in 8 pt squares (`PreviewTile`, a `Canvas`). It shows transparent areas.
- On the dark tile, near-black one-color SVGs are drawn in white. `SVGImageCache` marks them as template images, and the views draw templates with `.foregroundStyle(.white)`.
  - "Near black" (`SVGImageCache.isNearBlack`, unit-tested): the image is drawn at 32×32 px, and every visible pixel has each channel under 30 % of its alpha.
  - The pixel test was chosen over recoloring the SVG code (adding a root `fill` and `color` for `currentColor`). Measured on the 8,550 test icons, recoloring left 1,209 icons dark, because Feather and Orion set `#000` and `#202020` on each element. The pixel test leaves 5: Heroicons that draw white details on black. Recoloring would not fix those either.
  - Colored SVGs keep their colors, so black parts of a colored icon stay black on the dark tile.
  - The cache key includes the dark flag, so both versions can be cached.

## Verifying UI changes

- Since the macOS 26 minimum, the app uses the new Liquid Glass design. `cacheDisplay` snapshots draw the glass sidebar as empty, even though its rows are there and can be clicked.
- `screencapture` has no permission here. To inspect the UI, add a temporary hook file:
  - It calls `cacheDisplay` on the window's frame view to save a PNG.
  - It can post `NSEvent` mouse and key events with `NSApp.postEvent` and log the window title to a file.
  - Wire it with `.onAppear`, and delete it afterward.
- Run tests against a copy of the app bundle with a different `CFBundleIdentifier` (for example `io.github.kswedberg.svgbrowser.test`), launched with `open -n --env …`. Never write to the real app's defaults or relaunch the user's copy, because the user may have it open.
- Test drops by calling the drop handlers directly on the view that registered for drags, with a fake `NSDraggingInfo`. A drag started from test events never finishes, because the system drag session follows the real pointer.
- Test events with Shift do not reliably trigger menu shortcuts. Test those menu items through `NSMenu.performActionForItem` instead.
- Use a fresh `mktemp -d` folder for test copies and logs, and give every test run a self-quit timeout so `open -W` never hangs.
- Test with a large real icon folder; the author's has about 8,550 SVGs in 33 folders. Use a copy, because scanning writes `svg-tags.json` into the folder.

## Known gaps

- In the grid, an arrow key does not scroll to the new selection when the selection is far off screen, for example after Home/End or scrolling by hand. The selection still moves. Neither `proxy.scrollTo` nor `ScrollPosition.scrollTo(id:)` can reach unrealized cells in the nested lazy grids. A fix would scroll to an estimated offset first, then to the cell.
- The app does not watch the folder for changes (use Reload).
- Thumbnails read files on the main actor. A file offloaded to iCloud after the scan has requested its download blocks the UI for a moment while it downloads.
- Sprites do not rewrite `#id` selectors inside `<style>`. The optimizer keeps all IDs when a `<style>` exists.
- In list view, the console logs "Application performed a reentrant operation in its NSTableView delegate. This warning will become an assert in the future." It is a bug in SwiftUI's `List`, not in this app. Decided: keep `List` and report it to Apple.
  - It appears once, when the list first shows rows. The backtrace has no app code: `OutlineListCoordinator.diffRows` → `NSTableView endUpdates` → `NSTableRowHeightData _cacheRowSpansInRange:heightProvider:` → `_adjustRowSpansStartingAtRow:` → `_updateTableViewSize` → `_cacheRowSpansInRange:` again.
  - A 20-line app with only a `List` of 400 `Text` rows logs it too, in every list style. Lists that fit their view don't (the sidebar).
  - Matching the estimated row height (`defaultMinListRowHeight`) or dropping the section headers did not help.
  - A one-column SwiftUI `Table` does not log it, with sections and tall rows. That is the workaround if a macOS release turns the warning into an assert. If that happened without a fix, every SwiftUI app with a long `List` would crash, so Apple has to fix `List` first.
- The blur behind the pinned section headers was not visually verified.
- The `.hard` scroll edge effect under the info tray was not visually verified. `cacheDisplay` snapshots draw the tray's text but not the glass sidebar's rows or the edge effect. The test hook confirmed the list's bottom inset (30 pt minimized, about 244 pt open) and that the last folder scrolls fully above the tray.

## Conventions

- Make the smallest complete change and add no dependencies.
- Mark known limits with `// shortcut: <limit>` comments.
- Use American English in code, comments and docs.
