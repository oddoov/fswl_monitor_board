#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/dist/FUTSU 发布台.app"
if [[ -L "$PWD/dist" || -L "$app" ]]; then
    echo "请使用独立的 dist 构建目录，不能通过链接覆盖运行中的应用。" >&2
    exit 1
fi
for script in Resources/package.sh Resources/remote.sh; do
    test -s "$script"
    bash -n "$script"
done
bin="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$bin" "$res" .build/AppIcon.iconset
export MACOSX_DEPLOYMENT_TARGET=14.0
clang -Wall -Werror -DASKPASS Sources/Prompt.c -o "$bin/AskPass"
clang -Wall -Werror -c Sources/Prompt.c -o .build/Prompt.o
swiftc -module-cache-path .build/modules -import-objc-header Sources/Bridge.h Sources/*.swift .build/Prompt.o -o "$bin/Publisher"
swift -module-cache-path .build/modules Icon.swift
iconutil -c icns .build/AppIcon.iconset -o "$res/AppIcon.icns"
cp Resources/package.sh Resources/remote.sh ../LICENSE "$res/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>top.itfswl.publisher</string>
<key>CFBundleDisplayName</key><string>FUTSU 发布台</string>
<key>CFBundleName</key><string>FUTSU 发布台</string>
<key>CFBundleExecutable</key><string>Publisher</string>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleShortVersionString</key><string>1.0.1</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
plutil -insert InitialProject -string "$(dirname "$PWD")" "$app/Contents/Info.plist"
python3 -B ../deploy/site_config.py publisher "$app/Contents/Info.plist"
codesign --force --sign - --options runtime "$bin/AskPass"
codesign --force --sign - --options runtime "$app"
codesign --verify --deep --strict "$app"
cmp Resources/package.sh "$res/package.sh"
cmp Resources/remote.sh "$res/remote.sh"
test -x "$bin/AskPass"
echo "$app"
