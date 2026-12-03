import SwiftUI

/// Help › SVG Browser Help (⌘?). Keep the shortcut list in sync with `BrowserCommands`.
struct HelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HelpSection("Getting Started") {
                    Text("On first launch, click **Choose Folder…** or drop a folder on the window. SVG Browser lists every SVG in that folder and all of its subfolders.")
                    Text("To switch to a different folder, choose **File › Open Folder…** or open **Settings**.")
                }
                HelpSection("Browsing") {
                    Text("The sidebar shows **All SVGs** and each top-level subfolder, with counts. ⌘-click to add or remove folders, or ⇧-click to select a range of them. Choosing **All SVGs** clears the folder selection. The app remembers what you choose. SVGs are grouped by subfolder.")
                    Text("Choose **View › as Grid** or **View › as List**, or use the buttons in the toolbar. In the grid, each preview is above its name. In the list, it is to the left, and the tags are listed under the name.")
                    Text("Double-click an SVG, or select it and press Return, to open it in the preview window. The arrow keys step to the next or previous SVG, and the copy commands copy the SVG shown. To close the window, press ⌘W or Esc.")
                    Text("To see an SVG's size, dimensions, location, dates and tags, choose **File › Get Info** (⌘I). The info tray slides up at the bottom of the sidebar and shows the SVG you selected last. To minimize it, click its header or press ⌘I again.")
                    Text("To see an SVG's code exactly as it is in the file, select it and choose **File › View Source** (⌥⌘U). Each SVG opens in its own window, where you can select and copy any part of the code.")
                    Text("To find an SVG's file, choose **File › Show in Finder** (⌥⌘R). A Finder window opens with the SVG you selected last highlighted.")
                    Text("The status bar at the bottom of the window shows how many SVGs are shown, and how many of them are selected. To make the previews larger or smaller, drag the slider at its right end. The grid and the list each keep their own size. To hide or show the status bar, choose **View › Hide Status Bar**.")
                    Text("To change the colors behind the previews, open **Settings** and choose an option for **Previews**. **Automatic** uses white in Light Mode and dark gray in Dark Mode, where black one-color SVGs are drawn in white. **Light** and **Dark** always use one of them. **Checkerboard** follows the appearance and shows transparent areas.")
                    Text("Hold the pointer over an SVG to see its path and tags. If files change on disk, choose **View › Reload**.")
                }
                HelpSection("Searching") {
                    Text("Type in the search field to find SVGs by name or tag. To go to the search field from anywhere in the window, choose **Edit › Search** (⌥⌘F). Name matches come first. When you type several words, each word must match.")
                    Text("Search covers only the folders selected in the sidebar. To search everything, select **All SVGs**. Each result shows its path in the base folder.")
                }
                HelpSection("Selecting") {
                    Text("Click an SVG to select it. ⌘-click adds or removes an SVG. ⇧-click selects every SVG between the last one you clicked and this one. Use the arrow keys to move the selection, and hold ⇧ to extend it. ⌘↑ or ⌥↑ selects the first SVG, ⌘↓ or ⌥↓ the last, and Home and End scroll to the top or bottom.")
                    Text("The selection stays when you change folders or search, so you can collect SVGs from several places. The status bar shows how many SVGs are selected. When some of them are in other folders or hidden by a search, it also shows the total, as in “0 of 12 selected (3 in total)”. To clear the selection, choose **Edit › Deselect All**.")
                }
                HelpSection("Copying") {
                    Text("**Copy** (⌘C) places web-ready code for the selected SVGs on the clipboard. Each SVG starts at its `<svg>` tag, without the XML declaration, comments or DOCTYPE in front of it, so you can paste it straight into HTML. When several are selected, each one starts on a new line. In the right-click menu, this command is called **Copy for Web**.")
                    Text("**Copy File Contents** (⌥⌘C) copies each file exactly as it is.")
                    Text("**Copy Optimized** (⌃⌘C) makes the code smaller. It removes comments, editor metadata, unused IDs and extra whitespace, and it rounds numbers to 3 decimal places. The drawing does not change.")
                    Text("**Copy as Sprite** combines the selected SVGs into one hidden `<svg>` that holds a `<symbol>` for each one. Each symbol ID comes from the file name. To show an icon, use `<svg><use href=\"#trash\"/></svg>`.")
                    Text("You can also right-click an SVG to copy it. If that SVG is part of the selection, the command copies the whole selection.")
                    Text("To insert code into a text editor or IDE, drag SVGs into it. You get the same web-ready code as **Copy**. Dragging a selected SVG brings the whole selection.")
                }
                HelpSection("Tags") {
                    Text("Tags come from each SVG's file name, title and folder. Related words are added too, so a search for “delete” also finds “trash”.")
                    Text("Tags are saved in **svg-tags.json** in your SVG folder, with one line per SVG. You can edit this file. New SVGs get tags the next time the folder is scanned, and your edits are kept.")
                    Text("To rebuild all tags, open **Settings**, click **Regenerate All Tags…**, and confirm. This also replaces any edits you made.")
                    Text("If your SVG folder is in iCloud Drive, new SVGs that are only in iCloud are downloaded before they get tags. When many SVGs need to download, scanning can take a few minutes. The loading screen says so, or the status bar on a Reload.")
                }
                HelpSection("Keyboard Shortcuts") {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                        ForEach(Self.shortcuts, id: \.keys) { shortcut in
                            GridRow {
                                Text(shortcut.keys).monospaced().foregroundStyle(.secondary)
                                Text(shortcut.action)
                            }
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 620, alignment: .leading)
            .textSelection(.enabled)
        }
        .clipped() // keep scrolled text out from under the title bar
        .frame(minWidth: 420, minHeight: 360)
    }

    private static let shortcuts: [(keys: String, action: String)] = [
        ("⌘O", "Open a folder"),
        ("⌘I", "Show or minimize the info tray"),
        ("⌥⌘U", "View the source of the selected SVGs"),
        ("⌥⌘R", "Show the last selected SVG in the Finder"),
        ("⌘,", "Settings"),
        ("⌘1", "View as grid"),
        ("⌘2", "View as list"),
        ("⌘R", "Reload the folder"),
        ("⌃⌘S", "Show or hide the sidebar"),
        ("⌘/", "Show or hide the status bar"),
        ("Esc", "Close the preview window"),
        ("← → ↑ ↓", "Move the selection"),
        ("⇧ arrow keys", "Extend the selection"),
        ("Return", "Open the preview window"),
        ("⌘↑ or ⌥↑", "Select the first SVG"),
        ("⌘↓ or ⌥↓", "Select the last SVG"),
        ("Home / End", "Scroll to the top or bottom"),
        ("⌘A", "Select all"),
        ("⇧⌘A", "Deselect all"),
        ("⌥⌘F", "Go to the search field"),
        ("⌘C", "Copy SVG code for the web"),
        ("⌥⌘C", "Copy file contents as they are"),
        ("⌃⌘C", "Copy optimized SVG code"),
        ("⇧⌘C", "Copy as sprite"),
        ("⌘?", "SVG Browser Help"),
    ]
}

private struct HelpSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            content
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
