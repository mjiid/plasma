#!/bin/sh
# Builds Plasma.app (menu-bar only, ad-hoc signed, Apple silicon and Intel) in the project folder.
# --dmg also makes .build/Plasma.dmg, the file to attach to a GitHub release.
set -eu
cd "$(dirname "$0")/.."
VERSION=1.0.1
APP=Plasma.app

swift build -c release --product Plasma --arch arm64 --arch x86_64
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --product Plasma --arch arm64 --arch x86_64 --show-bin-path)/Plasma" "$APP/Contents/MacOS/Plasma"

if [ ! -f assets/AppIcon.icns ] || [ assets/icon.swift -nt assets/AppIcon.icns ]; then
    swift assets/icon.swift .build/AppIcon.iconset
    iconutil -c icns .build/AppIcon.iconset -o assets/AppIcon.icns
fi
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleName</key><string>Plasma</string>
    <key>CFBundleDisplayName</key><string>Plasma</string>
    <key>CFBundleIdentifier</key><string>app.plasma.clipboard</string>
    <key>CFBundleExecutable</key><string>Plasma</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
    <!-- Loading a big history goes through large buffers once; macOS would keep them cached for
         reuse (about 180 MB at 100,000 clips). Plasma doesn't reuse them, so give them back. -->
    <key>LSEnvironment</key><dict><key>MallocLargeCache</key><string>0</string></dict>
    <key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF

codesign --force --sign - "$APP"
echo "Built $APP $VERSION. Drag it to /Applications and open it."
if [ "${1:-}" = "--dmg" ]; then
    # The app next to a link to Applications, to drag it onto. No version in the name, so
    # releases/latest/download/Plasma.dmg always points at the newest one.
    STAGE=.build/dmg-$VERSION
    mkdir -p "$STAGE"
    ditto "$APP" "$STAGE/Plasma.app"
    ln -sfn /Applications "$STAGE/Applications"
    hdiutil create -quiet -ov -volname Plasma -srcfolder "$STAGE" -format UDZO .build/Plasma.dmg
    echo "Release file: .build/Plasma.dmg"
fi
