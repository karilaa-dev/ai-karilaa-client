#!/usr/bin/env bash
# Install a pinned signed build on a clean runner. Exercise its own live
# release check, download, signature verification and in-place replacement.
set -euo pipefail
[[ $(uname -s) == Darwin && ${GITHUB_ACTIONS:-} == true && -n ${RUNNER_TEMP:-} ]]
[[ "$INSTALLED" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$DIGEST" =~ ^[a-f0-9]{64}$ ]]
root=$(mktemp -d "$RUNNER_TEMP/update.XXXXXXXX")
export HOME="$root/profile"
mkdir -p "$HOME/Applications" "$root/volume"
cd "$root"
trap 'hdiutil detach "$root/volume" >/dev/null 2>&1 || true' EXIT
repo=karilaa-dev/ai-karilaa-client
asset=ai-karilaa-macos-arm64.dmg
app="$HOME/Applications/AI KaRiLaA.app"
worker="$app/Contents/Resources/core/ka-client"
fetch() {
  /usr/bin/curl -q -fsSL --proto '=https' --proto-redir '=https' --max-redirs 4 \
    --connect-timeout 10 --max-time 90 -A AI-KaRiLaA-Desktop "$@"
}
fetch "https://github.com/$repo/releases/download/v$INSTALLED/$asset" -o old.dmg
echo "$DIGEST  old.dmg" | shasum -a 256 -c -
hdiutil attach -readonly -nobrowse -mountpoint "$root/volume" old.dmg
ditto "volume/AI KaRiLaA.app" "$app"
hdiutil detach "$root/volume"
codesign --verify --deep --strict "$app"
team=$(codesign -dv --verbose=4 "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
[[ "$team" =~ ^[A-Z0-9]{10}$ ]]
requirement="anchor apple generic and identifier \"app.karilaa.ai.client\" and certificate leaf[subject.OU] = \"$team\""
codesign --verify --strict --deep -R="$requirement" "$app"
[[ $(cat "$app/Contents/Resources/core/VERSION") == "$INSTALLED" ]]
if [[ -n ${PUBLISHED_WORKER_SHA256:-} ]]; then
  [[ ${CANDIDATE:-false} == false && $PUBLISHED_WORKER_SHA256 =~ ^[a-f0-9]{64}$ ]]
  fetch "https://github.com/$repo/releases/latest/download/$asset" -o published.dmg
  echo "$PUBLISHED_WORKER_SHA256  published.dmg" | shasum -a 256 -c -
  xcrun stapler validate published.dmg
  hdiutil attach -readonly -nobrowse -mountpoint "$root/volume" published.dmg
  current="volume/AI KaRiLaA.app"
  codesign --verify --deep --strict -R="$requirement" "$current"
  xcrun stapler validate "$current"
  echo "Using the signed updater from $(cat "$current/Contents/Resources/core/VERSION")"
  install -m 755 "$current/Contents/Resources/core/ka-client" "$worker"
  codesign --verify --strict "$worker"
  hdiutil detach "$root/volume"
elif [[ ${CANDIDATE:-false} == true ]]; then
  echo "Using the candidate worker"
  install -m 755 "$RUNNER_TEMP/candidate/ka-client" "$worker"
fi
# Only the worker changes in the test fixture. The installed version and
# reference signing identity still come from the older release.
if [[ ${CANDIDATE:-false} == true || -n ${PUBLISHED_WORKER_SHA256:-} ]]; then
  code=0
  "$worker" check-update || code=$?
  if [[ $code != 10 ]]; then
    echo "Expected an available update, received $code"
    fetch --max-time 10 --output /dev/null --write-out 'Release API status %{response_code}\n' \
      "https://api.github.com/repos/$repo/releases/latest" || true
    exit 1
  fi
fi
# A user can start the old tray before a release goes live. Force a fresh
# watcher here and test the web-triggered update separately in all cases.
python3 - "$worker" <<'PY'
import select, subprocess, sys
with subprocess.Popen([sys.argv[1], "updates"], stdout=subprocess.PIPE) as process:
    try:
        if select.select([process.stdout], [], [], 30)[0]:
            print("Tray reported", {b"1":"update available", b"0":"no update"}.get(process.stdout.read(1),"unexpected reply"))
        else:
            print("Tray lookup timed out")
    finally:
        process.terminate()
PY
echo "Updating signed application from $INSTALLED"
result=0
"$worker" update || result=$?
echo "Updater exit $result"
location=$(fetch --no-location --output /dev/null --write-out '%{redirect_url}' "https://github.com/$repo/releases/latest")
prefix="https://github.com/$repo/releases/tag/v"
[[ $location == "$prefix"* ]]
latest=${location#"$prefix"}
[[ "$latest" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$latest" != "$INSTALLED" ]]
echo "Published version $latest"
if [[ $result != 0 ]]; then
  echo "Checking the currently published package independently"
  fetch "https://github.com/$repo/releases/download/v$latest/SHA256SUMS" --max-filesize 16384 -o SHA256SUMS
  hash=$(awk -v name="$asset" '$2 == name { print $1 }' SHA256SUMS)
  [[ "$hash" =~ ^[a-f0-9]{64}$ ]]
  fetch "https://github.com/$repo/releases/download/v$latest/$asset" --max-filesize 64000000 -o new.dmg
  echo "$hash  new.dmg" | shasum -a 256 -c -
  hdiutil attach -readonly -nobrowse -mountpoint "$root/volume" new.dmg
  codesign --verify --strict --deep -R="$requirement" "volume/AI KaRiLaA.app"
  spctl --assess --type execute "volume/AI KaRiLaA.app"
  echo "The target disk image passed download and signature checks"
  exit "$result"
fi
[[ $(cat "$app/Contents/Resources/core/VERSION") == "$latest" ]]
codesign --verify --strict --deep -R="$requirement" "$app"
if codesign --verify --strict --deep -R='identifier "app.karilaa.ai.different"' "$app" 2>/dev/null; then
  echo "Unexpected success for an incorrect application identity"
  exit 1
fi
spctl --assess --type execute "$app"
"$app/Contents/MacOS/AI KaRiLaA" --verify
if [[ -n ${PUBLISHED_WORKER_SHA256:-} ]]; then
  "$worker" check-update
  code=0
  "$worker" update || code=$?
  [[ $code == 11 ]] || { echo "Expected an already-current result, received $code"; exit 1; }
  echo "Confirmed no further update is offered"
fi
echo "Verified signed update from $INSTALLED to $latest"
