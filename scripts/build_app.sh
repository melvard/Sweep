#!/bin/zsh
# Builds Sweep.app and installs it in ~/Applications.  Usage: zsh scripts/build_app.sh
set -e
cd "${0:A:h}/.."
swift build -c release
APP=build/Sweep.app
rm -rf $APP
mkdir -p $APP/Contents/{MacOS,Resources}
cp .build/release/Sweep $APP/Contents/MacOS/Sweep

if [ ! -f build/AppIcon.icns ]; then
  T=build/icon.iconset; mkdir -p $T
  swift scripts/make_icon.swift build/icon.png
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon.png --out $T/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) build/icon.png --out $T/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns $T -o build/AppIcon.icns
fi
cp build/AppIcon.icns $APP/Contents/Resources/

cat > $APP/Contents/Info.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Sweep</string>
  <key>CFBundleDisplayName</key><string>Sweep</string>
  <key>CFBundleIdentifier</key><string>local.melvard.sweep</string>
  <key>CFBundleExecutable</key><string>Sweep</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
codesign --force --deep -s - $APP
mkdir -p ~/Applications
rm -rf ~/Applications/Sweep.app
cp -R $APP ~/Applications/
echo "Installed ~/Applications/Sweep.app"
