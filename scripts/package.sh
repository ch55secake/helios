set -euo pipefail
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/Helios.app"
ditto "$1" "$app"
lipo -verify_arch arm64 "$app/Contents/MacOS/Helios"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
ln -s /Applications "$stage/Applications"
mkdir -p dist
cd dist
dmg="Helios-v$2-aarch64.dmg"
hdiutil create -ov -volname Helios -srcfolder "$stage" -format UDZO "$dmg"
hdiutil verify "$dmg"
shasum -a 256 "$dmg" > checksums.txt
