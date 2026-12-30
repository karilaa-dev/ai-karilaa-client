#!/usr/bin/env bash
set +x
set -euo pipefail
# Only the signer receives the release inputs. In particular, do not expose
# them to build tools, dependencies, or the tests run by build-core.sh.
keys=(APPLE_API_KEY APPLE_API_KEY_ID APPLE_API_ISSUER APPLE_CERTIFICATE APPLE_CERTIFICATE_PASSWORD)
export -n "${keys[@]}" SPARKLE_PRIVATE_KEY
sign=false
if [[ $# == 1 && $1 == --sign ]]; then
  sign=true
  for name in "${keys[@]}" SPARKLE_PRIVATE_KEY; do
    [[ -n ${!name:-} ]] || { echo "Missing $name for --sign." >&2; exit 1; }
  done
elif [[ $# != 0 ]]; then
  echo "Usage: package-macos.sh [--sign]" >&2
  exit 2
else
  # A disposable key exercises the full feed signing path in CI. An ad hoc
  # build cannot accept production updates or sign on behalf of a release.
  SPARKLE_PRIVATE_KEY=$(openssl rand -base64 32)
fi
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
[[ "$(uname -s)-$(uname -m)" == Darwin-arm64 ]] || {
  echo "Build on an Apple Silicon Mac." >&2
  exit 1
}
mkdir -p "$root/dist"
work=$(mktemp -d "$root/dist/build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
src="$root/platform/macos"
contents="$work/volume/AI KaRiLaA.app/Contents"
resources="$contents/Resources"
icons="$root/assets"
mkdir -p "$contents/MacOS" "$resources/core" "$work/Logo.iconset"
"$root/scripts/build-core.sh" "$resources/core"
cp "$src/Info.plist" "$contents/"
sparkle="$work/sparkle"
mkdir -p "$sparkle" "$contents/Frameworks"
curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 3 \
  https://github.com/sparkle-project/Sparkle/releases/download/2.11.2/Sparkle-2.11.2.tar.xz -o "$work/sparkle.tar.xz"
(cd "$work" && echo "5bf1bedbee125ed4de7fa2499969976ba5bd8e2a5bd0c2e3a6ad8757178ac528  sparkle.tar.xz" | shasum -a 256 -c -)
tar -xf "$work/sparkle.tar.xz" -C "$sparkle"
ditto "$sparkle/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$resources/Sparkle-LICENSE"
public_key=$(printf '%s\n' "$SPARKLE_PRIVATE_KEY" | xcrun swift "$root/scripts/sparkle-key.swift")
plutil -insert SUPublicEDKey -string "$public_key" "$contents/Info.plist"
version=$(tr -d '\r\n' < "$root/VERSION")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Expected a numeric client version." >&2; exit 1; }
plutil -replace CFBundleVersion -string "$version" "$contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$contents/Info.plist"
cp "$icons/icon-192.png" "$resources/Tray.png"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$icons/icon-512.png" --out "$work/Logo.iconset/icon_${size}x${size}.png" >/dev/null
  if (( size <= 256 )); then
    n=$((size * 2))
    sips -z "$n" "$n" "$icons/icon-512.png" --out "$work/Logo.iconset/icon_${size}x${size}@2x.png" >/dev/null
  fi
done
iconutil -c icns "$work/Logo.iconset" -o "$resources/Logo.icns"
export MACOSX_DEPLOYMENT_TARGET=15.0
(
  cd "$root/platform"
  blood pkg fetch
  blood --frozen load .
  blood --frozen build status.main --release -o "$contents/MacOS/AI KaRiLaA"
)
"$contents/MacOS/AI KaRiLaA" --verify
sign_release() (
  export "${keys[@]}"
  exec python3 -I "$root/scripts/sign-macos.py" "$1"
)
app="$work/volume/AI KaRiLaA.app"
dmg="$work/ai-karilaa-macos-arm64.dmg"
if "$sign"; then
  sign_release "$app"
else
  codesign --force --sign - "$app"
fi
ln -s /Applications "$work/volume/Applications"
hdiutil create -ov -format ULMO -volname "AI KaRiLaA" -srcfolder "$work/volume" "$dmg"
if "$sign"; then sign_release "$dmg"; fi
# Sign the final stapled bytes. sign_update embeds the feed signature in
# appcast.xml. Only the release job publishes the feed, alongside this DMG.
sparkle_sign() {
  printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$sparkle/bin/sign_update" --ed-key-file - "$@"
}
signature=$(sparkle_sign -p "$dmg")
sparkle_sign --verify "$dmg" "$signature"
length=$(stat -f %z "$dmg")
cat > "$work/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>AI KaRiLaA</title>
    <item>
      <title>AI KaRiLaA $version</title>
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/karilaa-dev/ai-karilaa-client/releases/download/v$version/${dmg##*/}"
                 length="$length" type="application/octet-stream" sparkle:edSignature="$signature" />
    </item>
  </channel>
</rss>
XML
sparkle_sign "$work/appcast.xml"
sparkle_sign --verify "$work/appcast.xml"
mv -f -- "$dmg" "$work/appcast.xml" "$root/dist/"
