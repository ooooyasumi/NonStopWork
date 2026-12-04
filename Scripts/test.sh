#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
developer=$(xcode-select -p)
frameworks="$developer/Library/Developer/Frameworks"
if [[ -d "$frameworks/Testing.framework" ]]; then
    # Standalone Command Line Tools place Swift Testing outside SwiftPM's search paths.
    exec swift test --enable-swift-testing --disable-xctest \
        -Xswiftc "-F$frameworks" \
        -Xswiftc -load-plugin-library \
        -Xswiftc "$developer/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib" \
        -Xlinker "-F$frameworks" -Xlinker -rpath -Xlinker "$frameworks" \
        -Xlinker -rpath -Xlinker "$developer/Library/Developer/usr/lib"
fi
exec swift test
