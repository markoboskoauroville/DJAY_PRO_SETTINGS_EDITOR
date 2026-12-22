#!/bin/sh
# build.sh: djay Pro Settings Editor (Mantra).app, swiftc straight, no Xcode. Run ONLY by the GitHub workflow (SIGN=- NO_INSTALL=1):
# nothing is compiled on the Mac. On the Mac the release app.zip is unzipped into /Applications and signed "Mantra Apps".
# Nothing of djay Pro is bundled: its menus and names are read at run time from the djay Pro installed on the Mac.
set -e
cd "$(dirname "$0")"
V=$(sed -n 's/^let VERSION = \([0-9]*\)/\1/p' app/App.swift)
NAME="djay Pro Settings Editor (Mantra)"
EXE="DjayProSettingsEditor"
APP="build/$NAME.app"
rm -rf build; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# both chips, compiled side by side: the workflow can then run (and self-test) on GitHub's Intel or Apple Macs
for A in arm64 x86_64; do
  swiftc -O -swift-version 5 -parse-as-library -target $A-apple-macos14.0 -o "build/$A" app/*.swift > "build/$A.log" 2>&1 &
done
wait
cat build/arm64.log
[ -x build/arm64 ] && [ -x build/x86_64 ] || { cat build/x86_64.log; echo "the app did not build"; exit 1; }
lipo -create build/arm64 build/x86_64 -output "$APP/Contents/MacOS/$EXE"
[ -x "$APP/Contents/MacOS/$EXE" ] || { echo "the app did not build"; exit 1; }
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleDisplayName</key><string>$NAME</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>community.auroville.djayprosettingseditor</string>
<key>CFBundleExecutable</key><string>$EXE</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$V</string>
<key>CFBundleVersion</key><string>$V</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
</dict></plist>
PL
plutil -lint "$APP/Contents/Info.plist"
I=build/AppIcon.iconset; rm -rf $I; mkdir -p $I
for s in 16 32 128 256 512; do
  sips -z $s $s icon/icon_1024.png --out $I/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) icon/icon_1024.png --out $I/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns $I -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep -s "${SIGN:-Mantra Apps}" "$APP"
echo "built $APP (v$V)"
