#!/bin/zsh
# Builds Sweep.app (Apple Silicon) and packs it into build/Sweep-<version>-arm64.dmg.
# Usage: zsh scripts/make_dmg.sh
set -e
cd "${0:A:h}/.."
zsh scripts/build_app.sh
VER=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' build/Sweep.app/Contents/Info.plist)
STAGE=build/dmg
rm -rf $STAGE && mkdir -p $STAGE
cp -R build/Sweep.app $STAGE/
ln -s /Applications $STAGE/Applications
OUT=build/Sweep-$VER-arm64.dmg
rm -f $OUT
hdiutil create -volname "Sweep" -srcfolder $STAGE -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov $OUT >/dev/null
rm -rf $STAGE
shasum -a 256 $OUT
echo "Created $OUT"
