#!/bin/zsh
# Builds "SVG Browser.app" into ./build. Ad-hoc signed only: no Apple Developer ID, so downloaded
# copies need "Open Anyway" once (see README › Install).
set -euo pipefail
cd "$(dirname "$0")"

bundle_id=io.github.kswedberg.svgbrowser
# Version from the latest vX.Y.Z tag (0.0.0 before the first release, or set VERSION=…);
# the build number is the commit count, so every build from a new commit sorts higher.
version=${VERSION:-$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)}
version=${version#v}
version=${version:-0.0.0}
build=$(git rev-list --count HEAD 2>/dev/null || echo 0)

swift build -c release
app="build/SVG Browser.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/SVGBrowser" "$app/Contents/MacOS/SVGBrowser"

# App icon: rendered from Icon/AppIcon.svg, re-rendered only when the SVG or the script changes.
icns=build/AppIcon.icns
if [[ ! -f $icns || Icon/AppIcon.svg -nt $icns || Icon/render-icon.swift -nt $icns ]]; then
    swift Icon/render-icon.swift Icon/AppIcon.svg build/AppIcon.iconset
    iconutil -c icns -o "$icns" build/AppIcon.iconset
fi
mkdir -p "$app/Contents/Resources"
cp "$icns" "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>SVG Browser</string>
    <key>CFBundleDisplayName</key><string>SVG Browser</string>
    <key>CFBundleIdentifier</key><string>$bundle_id</string>
    <key>CFBundleExecutable</key><string>SVGBrowser</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$build</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
touch "$app" # nudges Finder and the Dock to pick up a changed icon
echo "Built $app $version ($build)"
