set -euo pipefail
xcodebuild -project Helios.xcodeproj -scheme Helios -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  CONFIGURATION_BUILD_DIR="$PWD/build" ARCHS=arm64 \
  MARKETING_VERSION="$1" CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build
test "$(plutil -extract CFBundleShortVersionString raw build/Helios.app/Contents/Info.plist)" = "$1"
