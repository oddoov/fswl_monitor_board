#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
app="${PUBLISHER_TEST_APP:-$PWD/dist/FUTSU 发布台.app}"
if [[ ! -d "$app" ]]; then bash build.sh; fi
codesign --verify --deep --strict "$app"
fixture="$PWD/.build/移动前 发布台.app/Contents"
mkdir -p "$fixture/Resources" "$fixture/MacOS"
cp "$app/Contents/Info.plist" "$fixture/"
plutil -replace CFBundleIdentifier -string top.itfswl.publisher.relocationtest "$fixture/Info.plist"
plutil -replace CFBundleDisplayName -string "发布台移动测试" "$fixture/Info.plist"
cp "$app/Contents/Resources/"{package,remote}.sh "$fixture/Resources/"
cp "$app/Contents/MacOS/AskPass" "$fixture/MacOS/"
clang -Wall -Werror -c Sources/Prompt.c -o .build/Prompt.o
swiftc -module-cache-path .build/modules -import-objc-header Sources/Bridge.h Sources/{Engine,Site,Probe}.swift Tests/Core.swift .build/Prompt.o -o "$fixture/MacOS/Publisher"
"$fixture/MacOS/Publisher" "$@"
