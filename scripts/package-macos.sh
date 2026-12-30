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
  [[ -s ${WINDOWS_INSTALLER:-} && ${WINDOWS_INSTALLER##*/} == ai-karilaa-windows-x64-setup.exe ]] || {
    echo "Supply the final signed Windows installer via WINDOWS_INSTALLER." >&2
    exit 1
  }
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
if "$sign" && ! grep -Fqx "#define KA_SPARKLE_PUBLIC_KEY \"$public_key\"" "$root/src/sparkle-key.h"; then
  echo "The signing key does not match the Windows client." >&2
  exit 1
fi
plutil -insert SUPublicEDKey -string "$public_key" "$contents/Info.plist"
version=$(tr -d '\r\n' < "$root/VERSION")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Expected a numeric client version." >&2; exit 1; }
plutil -replace CFBundleVersion -string "$version" "$contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$contents/Info.plist"
cp "$icons/logo.rgba" "$resources/"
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
  clang -fobjc-arc -F "$sparkle" -framework AppKit "$root/scripts/test-sparkle.m" -o "$work/test-sparkle"
  "$work/test-sparkle"
  codesign --force --sign - "$app"
fi
cp "$resources/Logo.icns" "$work/volume/.VolumeIcon.icns"
ln -s /Applications "$work/volume/Applications"
# Finder reads the custom-icon flag from the mounted volume root. Creating
# an image from a folder does not preserve that flag on the root itself.
writable="$work/volume.dmg"
hdiutil create -format UDRW -volname "AI KaRiLaA" -srcfolder "$work/volume" "$writable"
(
  mountpoint="$work/mounted"
  hdiutil attach -nobrowse -noautoopen -mountpoint "$mountpoint" "$writable"
  trap 'hdiutil detach "$mountpoint"' EXIT
  cmp "$resources/Logo.icns" "$mountpoint/.VolumeIcon.icns"
  xcrun SetFile -a C "$mountpoint"
  [[ $(xcrun GetFileInfo -a "$mountpoint") == *C* ]]
)
hdiutil convert "$writable" -format ULMO -o "$dmg"
if "$sign"; then sign_release "$dmg"; fi
# Sign only final installer bytes, after notarization or Authenticode. The
# private key stays in the protected Mac job and reaches sign_update on stdin.
sparkle_sign() {
  printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$sparkle/bin/sign_update" --ed-key-file - "$@"
}
write_feed() {
  local file=$1 feed=$2 requirements=$3 signature length
  signature=$(sparkle_sign -p "$file")
  sparkle_sign --verify "$file" "$signature"
  length=$(stat -f %z "$file")
  cat > "$feed" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>AI KaRiLaA</title>
    <item>
      <title>AI KaRiLaA $version</title>
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      $requirements
      <enclosure url="https://github.com/karilaa-dev/ai-karilaa-client/releases/download/v$version/${file##*/}"
                 length="$length" type="application/octet-stream" sparkle:edSignature="$signature" />
    </item>
  </channel>
</rss>
XML
  sparkle_sign "$feed"
  sparkle_sign --verify "$feed"
}
write_feed "$dmg" "$work/appcast.xml" '<sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>'
if "$sign"; then
  write_feed "$WINDOWS_INSTALLER" "$work/appcast-windows.xml" ""
  mv -f -- "$work/appcast-windows.xml" "$root/dist/"
else
  # Exercise the Windows signing path with disposable bytes and key in CI.
  printf 'test installer' > "$work/ai-karilaa-windows-x64-setup.exe"
  write_feed "$work/ai-karilaa-windows-x64-setup.exe" "$work/appcast-windows.xml" ""
fi
mv -f -- "$dmg" "$work/appcast.xml" "$root/dist/"
