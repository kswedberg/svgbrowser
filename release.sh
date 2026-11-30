#!/bin/zsh
# Publishes a GitHub release for the version tag on HEAD: runs the tests, builds the app, zips it
# and uploads it with install notes and notes generated from merged pull requests.
#
#   git tag v1.0.0 && git push origin v1.0.0 && ./release.sh
set -euo pipefail
cd "$(dirname "$0")"

command -v gh >/dev/null || { echo "Install the GitHub CLI first: brew install gh" >&2; exit 1; }
[[ -z $(git status --porcelain) ]] || { echo "Commit or stash your changes first." >&2; exit 1; }
tag=$(git describe --tags --exact-match --match 'v[0-9]*' 2>/dev/null) \
    || { echo "Tag this commit first, e.g. git tag v1.0.0" >&2; exit 1; }
git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null 2>&1 \
    || { echo "Push the tag first: git push origin $tag" >&2; exit 1; }

version=${tag#v}
swift test
VERSION=$version ./build-app.sh
zip="build/SVG-Browser-$version.zip"
rm -f "$zip"
ditto -c -k --keepParent "build/SVG Browser.app" "$zip"

gh release create "$tag" "$zip" --title "SVG Browser $version" --generate-notes --notes "$(cat <<'NOTES'
Requires macOS 26 or later.

**Install:** unzip, then move **SVG Browser** to your Applications folder.

**First launch:** this build is not signed with an Apple Developer ID, so macOS blocks it the first time.
Open it once, then go to **System Settings › Privacy & Security** and click **Open Anyway**.
Or run this in Terminal: `xattr -dr com.apple.quarantine "/Applications/SVG Browser.app"`
NOTES
)"
