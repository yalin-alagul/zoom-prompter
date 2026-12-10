#!/bin/bash
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

release_dir="$repo_root/build/release"
derived_data="$repo_root/build/release-derived"
app="$derived_data/Build/Products/Release/ZoomPrompter.app"
staging_dir="$(mktemp -d -t zoom-prompter-release)"
trap 'rm -rf -- "$staging_dir"' EXIT

xcodegen generate
xcodebuild -project ZoomPrompter.xcodeproj -scheme ZoomPrompter \
    -configuration Release -derivedDataPath "$derived_data" \
    -destination 'generic/platform=macOS' \
    ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build

version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
binary="$app/Contents/MacOS/ZoomPrompter"
architectures="$(lipo -archs "$binary")"
for architecture in arm64 x86_64; do
    if [[ " $architectures " != *" $architecture "* ]]; then
        printf 'Missing architecture: %s\n' "$architecture" >&2
        exit 1
    fi
done
codesign --verify --deep --strict "$app"

mkdir -p "$release_dir"
dmg_name="ZoomPrompter-$version-macOS-universal.dmg"
ditto "$app" "$staging_dir/ZoomPrompter.app"
ln -s /Applications "$staging_dir/Applications"
hdiutil create -ov -volname "Zoom Prompter" -format UDZO -srcfolder "$staging_dir" "$release_dir/$dmg_name"
hdiutil verify "$release_dir/$dmg_name"

cd "$release_dir"
shasum -a 256 "$dmg_name" > "$dmg_name.sha256"
printf '\nInstaller: %s\n' "$release_dir/$dmg_name"
