#!/bin/sh
set -eu

cd "$(dirname "$0")"

xcodebuild \
    -project Codewords.xcodeproj \
    -scheme Codewords \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath .build \
    build
