#!/usr/bin/env bash
# Standalone, unsigned chat DMG. No Developer ID, notary service, worker or
# login item is used. Apple Silicon still needs ad-hoc signatures on Mach-O.
set +x
set -euo pipefail
[[ $# == 0 ]] || { echo "Usage: package-chat-macos.sh" >&2; exit 2; }
[[ "$(uname -s)-$(uname -m)" == Darwin-arm64 ]] || {
  echo "Build Chat on an Apple Silicon Mac running macOS 15 or later." >&2
  exit 1
}
unset APPLE_API_KEY APPLE_API_KEY_ID APPLE_API_ISSUER APPLE_CERTIFICATE APPLE_CERTIFICATE_PASSWORD
export MACOSX_DEPLOYMENT_TARGET=15.0 CGO_ENABLED=1 GOTOOLCHAIN=local
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
version=$(tr -d '\r\n' < "$root/VERSION")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid VERSION" >&2; exit 1; }
name="AI KaRiLaA Chat"
output="ai-karilaa-chat-$version-macos-arm64-unsigned.dmg"
mkdir -p "$root/dist"
work=$(mktemp -d "$root/dist/chat-build.XXXXXXXX")
volume="$work/volume"
app="$volume/$name.app"
contents="$app/Contents"
resources="$contents/Resources"
mounted=false
cleanup() {
  if "$mounted"; then
    hdiutil detach "$work/mounted" || { echo "Build files retained in $work" >&2; return; }
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
mkdir -p "$contents/MacOS" "$resources/Chat" "$work/Logo.iconset" "$work/mounted"
cp "$root/platform/chat/Info.plist" "$contents/"
plutil -replace CFBundleShortVersionString -string "$version" "$contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
for file in standard.rgba burgundy.rgba kashka.rgba icons.alpha icons.txt Tabler-LICENSE.txt; do
  cp "$root/platform/chat/assets/$file" "$resources/Chat/"
done
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$root/assets/icon-512.png" --out "$work/Logo.iconset/icon_${size}x${size}.png" >/dev/null
  if ((size <= 256)); then
    n=$((2 * size))
    sips -z "$n" "$n" "$root/assets/icon-512.png" --out "$work/Logo.iconset/icon_${size}x${size}@2x.png" >/dev/null
  fi
done
iconutil -c icns "$work/Logo.iconset" -o "$resources/Logo.icns"

# Build just the private transport and the native Blood UI executable.
(
  cd "$root/platform/chat/transport"
  go version
  go vet ./...
  go test -count=1 -timeout 60s ./...
  go build -buildvcs=false -trimpath -ldflags='-s -w' -o "$contents/MacOS/chat-transport" .
)
(
  cd "$root/platform"
  blood --version
  blood pkg fetch
  blood --frozen load .
  blood --frozen test chat
  blood --frozen build chat.main --release -o "$contents/MacOS/$name"
)

codesign --force --sign - --timestamp=none "$contents/MacOS/chat-transport"
codesign --force --sign - --timestamp=none "$app"
check_app() {
  local bundle="$1" macos="$1/Contents/MacOS" binary deps
  codesign --verify --deep --strict --verbose=2 "$bundle"
  [[ -s "$bundle/Contents/Resources/Chat/icons.alpha" && ! -e "$bundle/Contents/Resources/core" ]]
  for binary in "$macos/chat-transport" "$macos/$name"; do
    [[ -x $binary && "$(lipo -archs "$binary")" == arm64 ]]
    codesign -dv --verbose=4 "$binary" >"$work/signature.txt" 2>&1
    grep -q '^Signature=adhoc' "$work/signature.txt"
    deps=$(otool -L "$binary")
    if grep -Eiq 'WebKit\.framework|WebView|WebAssembly|wasmtime|mono-2\.0|coreclr' <<< "$deps"; then
      echo "Unexpected dependency in $binary" >&2
      exit 1
    fi
  done
  "$macos/chat-transport" --verify
  "$macos/$name" --verify "$work/login.png"
  [[ -s "$work/login.png" ]]
  sips -g pixelWidth -g pixelHeight "$work/login.png"
}
check_app "$app"
ln -s /Applications "$volume/Applications"
hdiutil create -format ULMO -volname "$name" -srcfolder "$volume" "$work/$output"
hdiutil verify "$work/$output"
if codesign --display "$work/$output" >/dev/null 2>&1; then
  echo "Expected an unsigned disk image." >&2
  exit 1
fi
hdiutil attach -readonly -nobrowse -mountpoint "$work/mounted" "$work/$output"
mounted=true
[[ "$(readlink "$work/mounted/Applications")" == /Applications ]]
rm -f -- "$work/login.png"
check_app "$work/mounted/$name.app"
"$work/mounted/$name.app/Contents/MacOS/$name" --verify-window
hdiutil detach "$work/mounted"
mounted=false
mv -f -- "$work/$output" "$root/dist/$output"
shasum -a 256 "$root/dist/$output"
