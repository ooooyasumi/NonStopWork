#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
stage=$(mktemp -d "$PWD/build/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT

app="$stage/NonStopWork.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
for arch in arm64 x86_64; do
    swift build -c release --arch "$arch" --product NonStopWork
    bin=$(swift build -c release --arch "$arch" --show-bin-path)
    cp "$bin/NonStopWork" "$stage/$arch"
done
/usr/bin/lipo -create "$stage/arm64" "$stage/x86_64" -output "$contents/MacOS/NonStopWork"
cp Resources/Info.plist "$contents/"
cp -R Resources/*.lproj "$contents/Resources/"
swift Scripts/make-icon.swift Resources/AppIcon.png "$stage/AppIcon.iconset"
/usr/bin/iconutil -c icns "$stage/AppIcon.iconset" -o "$contents/Resources/AppIcon.icns"
/usr/bin/codesign --force --sign - --identifier local.nonstopwork.NonStopWork "$app"
/usr/bin/codesign --verify --strict "$app"
if [[ -e build/NonStopWork.app ]]; then mv build/NonStopWork.app "$stage/previous.app"; fi
mv "$app" build/NonStopWork.app
echo "$PWD/build/NonStopWork.app"
