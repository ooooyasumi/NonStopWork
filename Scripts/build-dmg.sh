#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/build-app.sh

stage=$(mktemp -d "$PWD/build/dmg.XXXXXX")
trap 'rm -rf "$stage"' EXIT
tools="$PWD/build/dmg-tools"
if [[ ! -x "$tools/bin/python" ]]; then
    python3 -m venv "$tools"
fi
"$tools/bin/python" -m pip --disable-pip-version-check install --quiet 'dmgbuild==1.6.7'

swift Scripts/make-installer-background.swift "$stage"
"$tools/bin/python" -m dmgbuild -s Scripts/dmg-settings.py \
    -D "app=$PWD/build/NonStopWork.app" -D "background=$stage/Installer.png" \
    NonStopWork "$stage/NonStopWork-macOS.dmg"
hdiutil verify "$stage/NonStopWork-macOS.dmg"
mv -f "$stage/NonStopWork-macOS.dmg" build/NonStopWork-macOS.dmg
echo "$PWD/build/NonStopWork-macOS.dmg"
