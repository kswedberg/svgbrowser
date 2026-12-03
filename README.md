# SVG Browser

A native macOS app (SwiftUI, macOS 26+) for browsing a folder of SVGs.

I built this app to replace [SVGSUS](https://github.com/department-stockholm/svgsus), which hasn't been updated for 9 years. The SVGSUS Mac app requires Rosetta (which I'm not installing), and a cursory search didn't turn up a viable alternative.

> *CAUTION:* This app was "vibe coded" using Claude. I am not a Swift developer, though I do develop web apps, and I care about quality. The app works for me. If it doesn't work for you, let me know and I'll see what I can do to improve it.

## Install

1. Download `SVG-Browser-<version>.zip` from the latest [release](../../releases/latest), unzip it, and move **SVG Browser** to your Applications folder.
2. The app is not signed with an Apple Developer ID, so macOS blocks it the first time. Open it once, then go to **System Settings › Privacy & Security** and click **Open Anyway**. Or run this in Terminal:

   ```sh
   xattr -dr com.apple.quarantine "/Applications/SVG Browser.app"
   ```

## Use

- On first launch, choose a folder or drop one on the window. To change it later, open **Settings** (⌘,).
- SVGs from all subfolders are grouped by folder. The sidebar switches between all SVGs and the top-level subfolders. ⌘-click or ⇧-click to select several folders, and choose All SVGs to clear them. Search covers only the folders you select.
- The toolbar provides buttons for switching between grid and list views.
- Search matches file names first and then tags. Each result shows its path relative to the base folder.
- Right-click any SVG to copy it **for web** (starting at the `<svg>` tag), **as file contents**, **optimized**, or **as a sprite**. If the SVG is part of the selection, the menu acts on the whole selection.
- ⌘-click to add or remove an SVG from the selection, or ⇧-click to select a range, in grid or list view. The arrow keys move the selection, ⇧ and an arrow key extends it; ⌘↑/⌥↑ and ⌘↓/⌥↓ jump to the first or last SVG, and Home/End scroll to the top or bottom. Then use **Copy as Sprite** (⇧⌘C) to get one hidden `<svg>` of `<symbol>`s. Each symbol ID comes from the file name, so you can use an icon with `<svg><use href="#trash"/></svg>`.
- A Finder-style status bar at the bottom shows the SVG count ("240 SVGs" or "3 of 240 selected"). Its slider sets the preview size: 32–128 pt in the grid and 16–64 pt in the list. View › Hide Status Bar (⌘/) turns it off.
- In list view, each SVG's tags are listed under its name, in smaller, lighter text.
- Double-click an SVG, or select it and press Return, to open it in the preview window (like Quick Look). With VoiceOver, use the Open Preview action. The arrow keys step through the SVGs shown, every copy command, Get Info, View Source and Show in Finder act on the SVG in the preview, and ⌘W, the close button or Esc closes it.
- **File › Get Info** (⌘I) opens the info tray at the bottom of the sidebar. It shows the size, dimensions, location, dates and tags of the SVG you selected last. To minimize it, click its header or press ⌘I again. The app remembers whether it is open.
- **File › View Source** (⌥⌘U) opens a window with the code of each selected SVG (up to 10), exactly as it is in the file. You can select and copy any part of it.
- **File › Show in Finder** (⌥⌘R) opens a Finder window with the SVG you selected last highlighted.
- Drag SVGs into a text editor or IDE to insert their code. You get the same web-ready code as ⌘C. Dragging a selected SVG brings the whole selection.
- The selection is kept when you change folders or search, so you can build a sprite from several places. The status bar shows the selection count, and the total when some selected SVGs are in other folders or hidden by a search.
- **Settings › Previews** sets the colors SVGs are drawn on. **Automatic** (the default) uses white in Light Mode and dark gray in Dark Mode, where black one-color icons are drawn in white. **Light** and **Dark** always use one of them. **Checkerboard** follows the appearance and shows transparent areas.
- The sidebar folders, the view mode, the preview sizes and colors are remembered between launches.

### Menus

| Menu | Item | Shortcut |
| ------ | ------ | ---------- |
| File | Open Folder… | ⌘O |
| File | Get Info / Hide Info (the info tray) | ⌘I |
| File | View Source | ⌥⌘U |
| File | Show in Finder | ⌥⌘R |
| Edit | Copy: web-ready SVG code, starting at the `<svg>` tag with anything before it left out. Several SVGs are joined by line breaks. | ⌘C |
| Edit | Copy File Contents (exactly as in the file) | ⌥⌘C |
| Edit | Select All / Deselect All | ⌘A / ⇧⌘A |
| Edit | Copy Optimized | ⌃⌘C |
| Edit | Copy as Sprite | ⇧⌘C |
| Edit | Search (go to the search field) | ⌥⌘F |
| View | as Grid / as List | ⌘1 / ⌘2 |
| View | Reload (rescan the folder) | ⌘R |
| View | Show/Hide Sidebar | ⌃⌘S |
| View | Show/Hide Status Bar | ⌘/ |
| Help | SVG Browser Help | ⌘? |

While you type in the search field, ⌘C and ⌘A act on the search text.

### Tags

The first scan writes `svg-tags.json` to the base folder, with one line per SVG. Tags come from:

- the words in the file name, the `<title>` and the folder path
- the base forms of those words ("arrows" → "arrow")
- a built-in table of icon synonyms ("gear" → "settings", "trash" → "delete")
- related words from macOS's on-device word embedding

You can edit the file by hand. Later scans only add tags for new SVGs. Entries for SVGs that are missing are kept, so renaming a folder, or an iCloud file that is not downloaded, never loses your edits. **Settings › Regenerate All Tags…** rebuilds the whole file from the SVGs that exist and discards your edits. It asks first. If the file cannot be read, the app reports it and does not overwrite it.

If your SVG folder is in iCloud Drive and macOS has offloaded some of the SVGs, the scan downloads them before tagging them. When there are many, the app says how many SVGs are downloading, because this can take a few minutes. The message appears on the loading screen, or in the status bar on a Reload.

### Optimizer

The optimizer does a conservative subset of what SVGO does. It removes:

- comments and the XML declaration
- `<metadata>` and editor namespaces (Inkscape, Sodipodi, Sketch, Illustrator)
- IDs that nothing references, and empty groups
- extra whitespace

It also rounds numbers to 3 decimals, except in transforms. It is safe for path arc flags. Unparsable files are copied unchanged.

## Development

### Build and run

```sh
./build-app.sh                  # creates "build/SVG Browser.app"
open "build/SVG Browser.app"
swift test                      # unit tests for tagging, search, the optimizer and sprites
```

You can also open `Package.swift` in Xcode and run the `SVGBrowser` scheme.

The app icon comes from `Icon/AppIcon.svg`. `build-app.sh` renders it to `AppIcon.icns` whenever the SVG changes.

### Releasing

Releases are tagged `vMAJOR.MINOR.PATCH`. `build-app.sh` takes the app version from the latest tag and the build number from the commit count. To publish a release, you need the [GitHub CLI](https://cli.github.com) (`gh`):

```sh
git tag v1.0.0
git push origin v1.0.0
./release.sh   # tests, builds, zips, and creates the GitHub release with install notes
```

`release.sh` stops unless the working tree is clean and the tag is on this commit and pushed. GitHub Actions runs the tests and a build on every push to `main` and every pull request (`.github/workflows/test.yml`).

## License

MIT. See [LICENSE](LICENSE).
