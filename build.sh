#!/bin/zsh
# Baut Bildfang.app als Universal-App (Apple Silicon + Intel, ab macOS 14).
#   ./build.sh           bauen + Bildfang.dmg zum Weitergeben
#   ./build.sh install   zusätzlich nach /Applications kopieren und starten
set -euo pipefail
cd "${0:A:h}"
APP=build/Bildfang.app
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
  swiftc -O -whole-module-optimization -target $arch-apple-macos14.0 Sources/*.swift -o build/Bildfang-$arch 2>&1 | grep -v "warning:" | grep -E "error" && exit 1 || true
done
lipo -create build/Bildfang-arm64 build/Bildfang-x86_64 -output "$APP/Contents/MacOS/Bildfang"
rm build/Bildfang-arm64 build/Bildfang-x86_64
strip -x "$APP/Contents/MacOS/Bildfang"
cp Info.plist "$APP/Contents/Info.plist"
cp Icon/AppIcon.icns "$APP/Contents/Resources/"
ID=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/{print $2; exit}')
codesign --force --sign "${ID:--}" --identifier local.bildfang "$APP"   # festes Zertifikat: Freigaben bleiben nach Neubau erhalten
echo "Signiert mit: ${ID:-ad-hoc}"

# DMG: App + Verknüpfung zum Programme-Ordner + Anleitung
STAGE=build/dmg
mkdir -p $STAGE
cp -R "$APP" $STAGE/
ln -s /Applications $STAGE/Programme
cp "Bitte zuerst lesen.txt" $STAGE/
hdiutil create -quiet -volname "Bildfang" -srcfolder $STAGE -fs HFS+ -format UDZO -ov build/Bildfang.dmg
rm -rf $STAGE
echo "Gebaut: $APP"
echo "Zum Weitergeben: build/Bildfang.dmg ($(du -h build/Bildfang.dmg | cut -f1))"

if [[ "${1:-}" == "install" ]]; then
  pkill -x Bildfang || true
  sleep 1
  rm -rf /Applications/Bildfang.app
  cp -R "$APP" /Applications/
  open /Applications/Bildfang.app
  echo "Installiert: /Applications/Bildfang.app"
fi
