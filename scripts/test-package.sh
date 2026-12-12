set -euo pipefail
script="$PWD/scripts/package.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p Helios.app/Contents/MacOS
echo 'int main(void) { return 0; }' | clang -arch arm64 -x c - -o Helios.app/Contents/MacOS/Helios
plist=Helios.app/Contents/Info.plist
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string Helios "$plist"
plutil -insert CFBundleIdentifier -string dev.ch55secake.helios.fixture "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
bash "$script" Helios.app 0.1.0
cd dist
shasum -a 256 -c checksums.txt
