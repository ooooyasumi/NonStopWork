#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/NonStopWork.app
./Scripts/build-app.sh
mkdir -p build
stage=$(mktemp -d "$PWD/build/site.XXXXXX")
trap 'rm -rf "$stage"' EXIT
site="$stage/website"
mkdir -p "$site/assets" "$site/downloads"
cp Website/index.html Website/site.css "$site/"
cp Website/assets/macbook-pro-front-2x.jpg Website/assets/settings.webp "$site/assets/"
cp Brand/AppIcon.svg "$site/assets/app-icon.svg"
swift Scripts/make-icon.swift "$site/assets/icon.png" 160
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$site/downloads/NonStopWork-macOS.zip"
if [[ -d build/website ]]; then mv build/website "$stage/previous"; fi
mv "$site" build/website
echo "$PWD/build/website/index.html"
