#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v xcrun >/dev/null 2>&1; then
    echo 'ERROR: Xcode Command Line Tools / iPhoneOS SDK required on macOS.' >&2
    exit 1
fi

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
mkdir -p build

xcrun --sdk iphoneos clang \
    -arch arm64 \
    -isysroot "$SDK" \
    -miphoneos-version-min=14.0 \
    -dynamiclib -fobjc-arc \
    -O2 -Wall \
    -framework Foundation \
    -framework Security \
    -install_name @executable_path/Frameworks/Helper.dylib \
    fishhook.c helper.m -o build/Helper.dylib

file build/Helper.dylib
lipo -archs build/Helper.dylib
otool -hv build/Helper.dylib
otool -D build/Helper.dylib
shasum -a 256 build/Helper.dylib | tee build/SHA256.txt
