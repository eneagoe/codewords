#!/bin/sh
set -eu

cd "$(dirname "$0")"

source_app=".build/Build/Products/Release/Codewords.app"
installed_app="/Applications/Codewords.app"

if [ ! -x "$source_app/Contents/MacOS/Codewords" ]; then
    printf '%s\n' 'Release build missing. Run ./build.sh first.' >&2
    exit 1
fi

ditto "$source_app" "$installed_app"
open "$installed_app"
