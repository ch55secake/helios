set -euo pipefail
app=build/Helios.app
plist="$app/Contents/Info.plist"
if [[ -n "${GITHUB_ACTIONS:-}" ]] || xcodebuild -version >/dev/null 2>&1; then
  xcodebuild -project Helios.xcodeproj -scheme Helios -configuration Release \
    -destination 'platform=macOS,arch=arm64' \
    CONFIGURATION_BUILD_DIR="$PWD/build" ARCHS=arm64 \
    MARKETING_VERSION="$1" CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}" \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build
else
  # Local development with only the macOS Command Line Tools installed.
  swift build -c release --product Helios
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp .build/release/Helios "$app/Contents/MacOS/"
  cp Resources/AppIcon.icns "$app/Contents/Resources/"
  cp Resources/Info.plist "$plist"
  plutil -replace CFBundleShortVersionString -string "$1" "$plist"
  plutil -replace CFBundleVersion -string 1 "$plist"
  codesign --force --sign - "$app"
fi
test "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "$1"
test "$(plutil -extract LSUIElement raw "$plist")" = true
test -s "$app/Contents/Resources/AppIcon.icns"
codesign --verify --deep --strict "$app"
