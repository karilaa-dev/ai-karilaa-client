#!/usr/bin/env bash
# Offline checks. Stub the user service manager, executor and pairing endpoint.
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
testdir=$(mktemp -d)
trap 'rm -rf -- "$testdir"' EXIT
export AI_KARILAA_LANGUAGE=en
export HOME="$testdir/Home with spaces"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_RUNTIME_DIR="$testdir"
export PATH="$testdir/bin:$PATH"
package="$testdir/AI KaRiLaA"
mkdir -p "$HOME" "$testdir/bin" "$package/core"
cp "$root/install.sh" "$package/update.sh"
echo 0.0.4 > "$package/VERSION"
cp "$root/platform/linux/"{install.sh,ai-karilaa.service} "$package/"
# Test the launchers in an isolated prefix, never call real sudo.
mkdir -p "$testdir/shared"
sed "s|/usr/local/bin/ai-karilaa|$testdir/shared/ai-karilaa|g" "$root/platform/linux/ai-karilaa" > "$package/access.sh"
cat > "$testdir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
set -eu
echo "sudo $*" >> "$HOME/elevation"
[[ ! -f "$HOME/deny-elevation" ]]
[[ $# == 9 && $* == "-- /usr/bin/install -D -T -m 0755 -- /dev/stdin $XDG_RUNTIME_DIR/shared/ai-karilaa" ]]
exec "${@:2}"
STUB
chmod +x "$testdir/bin/sudo" "$package/access.sh"
cat > "$testdir/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
set -eu
[[ $1 == --user ]]
echo "$*" >> "$HOME/calls"
case "$2" in
  is-active) [[ -e "$HOME/running" ]] ;;
  is-enabled) [[ -e "$HOME/enabled" ]] ;;
  enable) touch "$HOME/enabled" "$HOME/running" ;;
  disable) rm -f "$HOME/enabled" ;;
  stop) rm -f "$HOME/running" ;;
  try-restart) [[ ! -e "$HOME/running" ]] || touch "$HOME/restarted" ;;
  start|restart)
    if [[ -e "$HOME/fail-once" ]]; then rm "$HOME/fail-once"; exit 1; fi
    touch "$HOME/running" ;;
esac
STUB
cat > "$package/core/ka-client" <<'STUB'
#!/usr/bin/env bash
set -eu
case $1 in
  validate-setup)
    [[ $# == 2 ]]
    field=$(cat)
    case $2 in
      website) [[ $field == https://aitg.karilaa.dev || $field == https://example.invalid ]] || exit 44 ;;
      folder) [[ $field == /* && $field != / && "/$field/" != */../* ]] || exit 46 ;;
      code) [[ $field == K2.test.code ]] || exit 45 ;;
      *) exit 1 ;;
    esac
    exit 0 ;;
  setup-defaults) [[ -f "$XDG_CONFIG_HOME/AI Karilaa/connection.json" ]] || exit 42
    printf '%s\n' 'https://aitg.karilaa.dev' "$HOME/.ai-karilaa"; exit 0 ;;
  disconnect) [[ ! -e "$HOME/running" ]]; rm -f "$XDG_CONFIG_HOME/AI Karilaa/connection.json"
    if [[ -e "$HOME/offline" ]]; then echo offline; fi
    exit 0 ;;
  status) [[ ! -e "$HOME/status-failure" ]] || exit 1; [[ -f "$XDG_CONFIG_HOME/AI Karilaa/connection.json" ]] || exit 42; exit 0 ;;
  codex-version) echo '0.180.0'; exit 0 ;;
  install-codex)
    [[ $# == 2 && $2 == --progress ]]
    if IFS= read -r _; then exit 77; fi
    echo updated >> "$HOME/codex-updates"
    printf 'S1\nV0.180.0 private-path\nX2-private-path\nH404-private-path\nprivate-path\nX999\nH999\n'
    echo private-path >&2
    if [[ -e "$HOME/codex-failure" ]]; then
      printf 'H403\nX22\n'
      exit "$(<"$HOME/codex-failure")"
    fi
    printf 'S2\nV0.180.0\nS3\nS4\nS5\nS6\n'
    touch "$HOME/installed-codex"
    exit 0 ;;
esac
if [[ $1 == check ]]; then
  echo check >> "$HOME/checks"
  if [[ -e "$HOME/need-codex" ]]; then
    [[ -e "$HOME/installed-codex" && $PATH == "$HOME/.local/bin:"* && ! -e "$HOME/broken-codex" ]] || exit 43
  fi
  exit 0
fi
[[ $# == 1 && $1 == setup ]]
mapfile -t input
settings=(https://aitg.karilaa.dev "$HOME/.ai-karilaa")
if [[ -e "$HOME/saved-settings" ]]; then mapfile -t settings < "$HOME/saved-settings"; fi
[[ ${#input[@]} == 4 && ${input[0]} == "${settings[0]}" &&
   ${input[2]} == "$(uname -n)" && ${input[3]} == "${settings[1]}" && -w "${input[3]}" ]]
if [[ -z ${input[1]} ]]; then
  echo browser >> "$HOME/attempts"
  if [[ -e "$HOME/browser-error" ]]; then
    echo 'Browser pairing failed' >&2
    exit "$(<"$HOME/browser-error")"
  fi
else
  echo manual >> "$HOME/attempts"
  [[ ${input[1]} == K2.test.code ]] || exit 45
fi
mkdir -p "$XDG_CONFIG_HOME/AI Karilaa"
echo setup >> "$HOME/pairings"
printf 'fake token and %s\n' "${input[3]}" > "$XDG_CONFIG_HOME/AI Karilaa/connection.json"
STUB
cat > "$testdir/bin/curl" <<'STUB'
#!/usr/bin/env bash
set -eu
[[ $1 == -q ]]
while (( $# > 1 )); do
  if [[ $1 == --output ]]; then out=$2; shift; fi
  shift
done
echo "$1" >> "$HOME/downloads"
releases=https://github.com/karilaa-dev/ai-karilaa-client/releases
case "$1" in
  "$releases/latest") printf '%s' "$releases/tag/v$LATEST" ;;
  "$releases/download/v$LATEST/"*) cp "$HOME/assets/${1##*/}" "$out" ;;
  *) exit 1 ;;
esac
STUB
cat > "$testdir/bin/uname" <<'STUB'
#!/usr/bin/env bash
if [[ ${1:-} == -m ]]; then echo "${ARCH:-x86_64}"; else /usr/bin/uname "$@"; fi
STUB
chmod +x "$testdir/bin/"{curl,uname}
chmod +x "$testdir/bin/systemctl" "$package/core/ka-client"
bash "$root/scripts/test-linux-prompts.sh" "$package"
install_test() {
  printf '%s\n' "" "" "$1" "$2" | "$package/install.sh" > /dev/null
}
if install_test "" n; then echo 'Installed without consent' >&2; exit 1; fi
[[ ! -e "$HOME/attempts" ]]
if install_test wrong-code y 2>/dev/null; then echo 'Installed with invalid code' >&2; exit 1; fi
[[ ! -e "$HOME/attempts" && ! -e "$XDG_CONFIG_HOME/systemd/user/ai-karilaa.service" ]]
# The official standalone installer can run only after a failed check and consent.
touch "$HOME/need-codex"
if printf 'n\n' | "$package/install.sh" > /dev/null; then exit 1; fi
[[ ! -e "$HOME/downloads" && ! -e "$HOME/codex-updates" ]]
echo 46 > "$HOME/codex-failure"
status=0
printf 'yes\n' | "$package/install.sh" > "$HOME/install-log" 2>&1 || status=$?
[[ $status == 46 && ! -e "$HOME/installed-codex" ]]
grep -Eq '^\[1/6 · [0-9]+:[0-9]{2}\] Downloading the OpenAI installer$' "$HOME/install-log"
grep -Fxq 'HTTP 403' "$HOME/install-log"
grep -Fxq 'Installer exit code 22' "$HOME/install-log"
grep -Fq 'Codex error 46' "$HOME/install-log"
# Both official sources are disclosed before consent, even when the download fails.
grep -Fxq 'https://chatgpt.com/codex/install.sh' "$HOME/install-log"
grep -Fxq 'https://raw.githubusercontent.com/openai/codex/main/scripts/install/install.sh' "$HOME/install-log"
if grep -Eq 'private-path|999' "$HOME/install-log"; then exit 1; fi
rm "$HOME/codex-failure"
touch "$HOME/broken-codex"
status=0
printf 'yes\n' | "$package/install.sh" > "$HOME/install-log" 2>&1 || status=$?
[[ $status == 43 && -e "$HOME/installed-codex" && ! -e "$HOME/pairings" ]]
grep -Fq 'Codex error 43' "$HOME/install-log"
rm "$HOME/broken-codex" "$HOME/installed-codex"
: > "$HOME/checks"
printf 'yes\n\n\n\ny\n' | "$package/install.sh" > "$HOME/install-log"
grep -Fq 'Downloading the Codex package' "$HOME/install-log"
grep -Fq 'Checking that Codex runs' "$HOME/install-log"
grep -Fq 'Saving the Codex location' "$HOME/install-log"
grep -Fxq 'Codex 0.180.0' "$HOME/install-log"
grep -Fxq 'Codex 0.180.0 · Ready' "$HOME/install-log"
if grep -Fq private-path "$HOME/install-log"; then exit 1; fi
grep -Fq 'Press Enter to connect in your browser' "$HOME/install-log"
[[ $(<"$HOME/attempts") == browser ]]
[[ $(wc -l < "$HOME/checks") == 2 && -e "$HOME/installed-codex" ]]
rm "$HOME/need-codex" "$HOME/codex-updates"
service="$XDG_CONFIG_HOME/systemd/user/ai-karilaa.service"
cmp "$package/ai-karilaa.service" "$service"
[[ -x "$HOME/.local/lib/ai-karilaa/core/ka-client" ]]
grep -Fxq -- '--user enable --now ai-karilaa.service' "$HOME/calls"
cli="$HOME/.local/bin/ai-karilaa"
[[ -x "$cli" && ! -e "$HOME/elevation" ]]
# Verify user-only registration and full command parsing from outside the install tree.
export PATH="$HOME/.local/bin:$PATH"
[[ $(command -v ai-karilaa) == "$cli" ]]
[[ $(ai-karilaa --version) == "AI KaRiLaA 0.0.4" && $(ai-karilaa codex version) == '0.180.0' ]]
status=$(ai-karilaa status)
[[ $status == *"Paired · https://aitg.karilaa.dev"* && $status == *Running* && $status == *'Full access disabled'* && $status == *'Codex 0.180.0'* ]]
ai-karilaa stop
[[ ! -f "$HOME/running" ]]
if ai-karilaa apply-update codex </dev/null; then exit 1; fi
ai-karilaa start
[[ -f "$HOME/running" ]]
if ai-karilaa apply-update access >/dev/null 2>&1; then exit 1; fi
if ai-karilaa apply-update codex https://invalid.example >/dev/null 2>&1; then exit 1; fi
printf 'n\n' | ai-karilaa codex update >/dev/null
[[ ! -f "$HOME/codex-updates" ]]
echo 65 > "$HOME/codex-failure"
status=0
printf 'так\n' | AI_KARILAA_LANGUAGE=uk ai-karilaa codex update > "$HOME/install-log" 2>&1 || status=$?
[[ $status == 65 && ! -f "$HOME/restarted" ]]
grep -Fq 'Помилка Codex 65. Звільніть місце на диску' "$HOME/install-log"
rm "$HOME/codex-failure" "$HOME/codex-updates"
printf 'да\n' | AI_KARILAA_LANGUAGE=ru ai-karilaa codex update > "$HOME/install-log" 2>&1
grep -Fq 'Установка Codex CLI' "$HOME/install-log"
if grep -Fq private-path "$HOME/install-log"; then exit 1; fi
[[ -f "$HOME/restarted" ]]
ai-karilaa apply-update codex </dev/null >/dev/null
[[ $(wc -l < "$HOME/codex-updates") == 2 ]]

if command -v systemd-analyze >/dev/null; then
  systemd-analyze --user verify "$service"
fi
flags="$HOME/.local/lib/ai-karilaa/access.env"
[[ -f "$flags" && ! -s "$flags" ]]
# Keep the warning and require an explicit opt-in, without a timer.
printf '#!/bin/bash\nexit 1\n' > "$testdir/bin/sleep"
chmod +x "$testdir/bin/sleep"
calls=$(wc -l < "$HOME/calls")
warning=$(printf '\n' | ai-karilaa access)
[[ $warning == *"Full access lets the website"* && $warning == *"Enable Full access"* ]]
[[ ! -s "$flags" && $(wc -l < "$HOME/calls") == "$calls" ]]
printf 'y\n' | AI_KARILAA_LANGUAGE=uk ai-karilaa access >/dev/null
grep -Fxq 'AI_KARILAA_OPTIONS=--enable-full-access' "$flags"
printf 'y\n' | AI_KARILAA_LANGUAGE=ru ai-karilaa access >/dev/null
grep -Fxq 'AI_KARILAA_OPTIONS=' "$flags"
rm "$testdir/bin/sleep"

target=$HOME/.local/lib/ai-karilaa
updater=$target/update.sh
pairing=$XDG_CONFIG_HOME/AI\ Karilaa/connection.json
[[ -x $updater && $(<"$target/VERSION") == 0.0.4 ]]
cmp "$updater" "$root/install.sh"
cp "$pairing" "$testdir/original-pairing"
printf 'AI_KARILAA_OPTIONS=--enable-full-access\n' > "$flags"
cp "$flags" "$testdir/original-access"
mkdir -p "$HOME/assets"
make_release() {
  export LATEST=$1
  local name=ai-karilaa-linux-${2:-x86_64}
  echo "$LATEST" > "$package/VERSION"
  printf '# build %s\n' "$LATEST" >> "$package/core/ka-client"
  printf '# build %s\n' "$LATEST" >> "$package/ai-karilaa.service"
  cp -R "$package" "$testdir/$name"
  tar -czf "$HOME/assets/$name.tar.gz" -C "$testdir" "$name"
  rm -rf -- "$testdir/$name"
  (cd "$HOME/assets" && sha256sum "$name.tar.gz" > SHA256SUMS)
}
check_state() {
  [[ $(<"$target/VERSION") == "$1" && $(wc -l < "$HOME/pairings") == 1 ]]
  cmp "$pairing" "$testdir/original-pairing"
  cmp "$flags" "$testdir/original-access"
}
: > "$HOME/calls"
export LATEST=0.0.4
"$updater" | grep -q 'No newer release'
LATEST=0.0.3 "$updater" | grep -q 'No newer release'
if LATEST=0.0.5-beta "$updater" >/dev/null 2>&1; then exit 1; fi
if ARCH=mips "$updater" >/dev/null 2>&1; then exit 1; fi
make_release 0.0.10
ai-karilaa update --check | grep -Fq '0.0.10'
echo corrupt >> "$HOME/assets/ai-karilaa-linux-x86_64.tar.gz"
if ai-karilaa apply-update client </dev/null >/dev/null 2>&1; then echo "Accepted invalid checksum" >&2; exit 1; fi
check_state 0.0.4
[[ $(<"$HOME/calls") == "--user is-active --quiet ai-karilaa.service" && -f "$HOME/running" ]]
make_release 0.0.10
printf 'n\n' | ai-karilaa update > /dev/null
check_state 0.0.4
cp "$target/core/ka-client" "$testdir/previous-client"
cp "$service" "$testdir/previous-service"
touch "$HOME/fail-once"
if printf 'y\n' | "$updater" >/dev/null 2>&1; then echo "Missed service failure" >&2; exit 1; fi
[[ -f "$HOME/running" && ! -f "$HOME/fail-once" ]]
cmp "$testdir/previous-client" "$target/core/ka-client"
cmp "$testdir/previous-service" "$service"
check_state 0.0.4
touch "$HOME/need-codex" "$HOME/broken-codex"
if ai-karilaa apply-update client </dev/null > /dev/null; then exit 1; fi
rm "$HOME/need-codex" "$HOME/broken-codex"
check_state 0.0.4
ai-karilaa apply-update client </dev/null > /dev/null
[[ ! -e "$HOME/elevation" ]]
cmp "$target/core/ka-client" "$package/core/ka-client"
cmp "$service" "$package/ai-karilaa.service"
check_state 0.0.10
[[ -f "$HOME/running" ]]
rm "$HOME/running" "$HOME/enabled"
make_release 0.1.0 aarch64
printf 'y\n' | ARCH=arm64 "$updater" > /dev/null
check_state 0.1.0
[[ ! -e "$HOME/running" && ! -e "$HOME/enabled" ]]

# If the new worker cannot verify the saved connection, keep the running
# client in place. A manual update of an unpaired machine stays stopped.
touch "$HOME/status-failure" "$HOME/running"
make_release 0.2.0
if printf 'y\n' | ai-karilaa update >/dev/null; then exit 1; fi
[[ -f "$HOME/running" && $(ai-karilaa version) == 'AI KaRiLaA 0.1.0' ]]
rm "$HOME/status-failure"
rm "$pairing"
if ai-karilaa apply-update client </dev/null >/dev/null; then exit 1; fi
[[ -f "$HOME/running" && $(ai-karilaa version) == 'AI KaRiLaA 0.1.0' ]]
printf 'y\n' | ai-karilaa update > "$HOME/pairing-instructions"
grep -Fq 'ai-karilaa pair' "$HOME/pairing-instructions"
[[ ! -f "$HOME/running" ]]
cmp "$flags" "$testdir/original-access"
printf '%s\n' 'https://example.invalid' "$HOME/Saved project" > "$HOME/saved-settings"
printf 'AI_KARILAA_OPTIONS=--enable-full-access\n' > "$flags"
# Cancellation, browser failures and invalid manual codes leave Full access
# and the service untouched. The manual fallback uses the same origin and folder.
for result in 52 53 54 55 56 57 58 59 60; do
  echo "$result" > "$HOME/browser-error"
  status=0
  printf '%s\n%s\n\ny\n\n' 'https://example.invalid' "$HOME/Saved project" | ai-karilaa pair > /dev/null 2>"$HOME/error" || status=$?
  [[ $status == "$result" && $(<"$HOME/error") == 'Browser pairing failed' ]]
  [[ ! -e "$HOME/running" && -s "$flags" && ! -e "$pairing" ]]
done
echo 52 > "$HOME/browser-error"
status=0
printf '%s\n%s\n\ny\nbad-code\n' 'https://example.invalid' "$HOME/Saved project" | ai-karilaa pair >/dev/null 2>&1 || status=$?
[[ $status == 45 && ! -e "$HOME/running" && ! -e "$pairing" && -s "$flags" ]]
: > "$HOME/attempts"
printf '%s\n%s\n\ny\nK2.test.code\n' 'https://example.invalid' "$HOME/Saved project" | ai-karilaa pair > "$HOME/fallback-log" 2>&1
[[ $(<"$HOME/attempts") == $'browser\nmanual' ]]
if grep -Fq K2.test.code "$HOME/fallback-log"; then echo 'Displayed a manual code' >&2; exit 1; fi
[[ -f "$HOME/running" && $(wc -l < "$HOME/pairings") == 2 ]]
cmp "$flags" "$testdir/original-access"
grep -Fq 'Full access is enabled for this app' "$HOME/fallback-log"

grep -Fq "$HOME/Saved project" "$pairing"
# A linked client must be explicitly disconnected before any second enrollment.
status=0
ai-karilaa pair < /dev/null 2> "$HOME/error" || status=$?
[[ $status == 75 && -f "$HOME/running" && -f "$pairing" ]]
grep -Fq 'ai-karilaa disconnect' "$HOME/error"
touch "$HOME/offline"
ai-karilaa disconnect > "$HOME/disconnect-log"
[[ ! -e "$HOME/running" && ! -e "$HOME/enabled" && ! -e "$pairing" && -d "$HOME/Saved project" ]]
grep -Fq 'Remove this computer in Settings' "$HOME/disconnect-log"
cmp "$flags" "$testdir/original-access"
rm "$HOME/offline"
# Explicit code bypasses browser startup even on a headless system.
: > "$HOME/attempts"
printf '%s\n%s\nK2.test.code\ny\n' 'https://example.invalid' "$HOME/Saved project" | env -u DISPLAY -u WAYLAND_DISPLAY ai-karilaa pair >/dev/null
[[ $(<"$HOME/attempts") == manual && $(wc -l < "$HOME/pairings") == 3 ]]
[[ -f "$HOME/running" && -f "$HOME/enabled" ]]
cmp "$flags" "$testdir/original-access"
ai-karilaa disconnect > "$HOME/disconnect-log"
[[ ! -f "$pairing" && ! -e "$HOME/running" && ! -e "$HOME/enabled" ]]
if grep -Fq 'Remove this computer in Settings' "$HOME/disconnect-log"; then exit 1; fi
printf 'y\n' | ai-karilaa access >/dev/null
grep -Fxq 'AI_KARILAA_OPTIONS=' "$flags"
[[ ! -e "$HOME/running" ]]
rm "$HOME/saved-settings" "$HOME/browser-error"

# Registration must never overwrite existing system or user commands.
rm "$cli"
printf 'custom\n' > "$cli"
printf 'custom\n' > "$testdir/shared/ai-karilaa"
"$target/ai-karilaa" register > /dev/null 2>&1
[[ $(<"$cli") == custom && $(<"$testdir/shared/ai-karilaa") == custom ]]
rm "$cli" "$testdir/shared/ai-karilaa"

# Smoke-test the documented curl | bash method with a real pseudo-terminal.
rm -rf -- "$target" "$XDG_CONFIG_HOME"
if command -v script >/dev/null; then
  make_release 0.3.0 aarch64
  export BOOTSTRAP="$root/install.sh" ARCH=arm64
  touch "$HOME/deny-elevation"
  touch "$HOME/need-codex"
  rm "$HOME/installed-codex"
  echo 67 > "$HOME/codex-failure"
  status=0
  printf 'en\ny\n' | script -qec 'cat "$BOOTSTRAP" | bash' /dev/null > "$HOME/install-log" || status=$?
  [[ $status == 67 && ! -e "$target/core" ]]
  grep -Fq 'Checksum mismatch' "$HOME/install-log"
  rm "$HOME/codex-failure"
  printf 'en\ny\n\n\nK2.test.code\ny\ny\n' | script -qec 'cat "$BOOTSTRAP" | bash' /dev/null > "$HOME/install-log"
  grep -Fq 'Checking that Codex runs' "$HOME/install-log"
  [[ -x $updater && -f "$HOME/running" && $(<"$target/VERSION") == 0.3.0 ]]
  [[ -x "$cli" && ! -e "$testdir/shared/ai-karilaa" && -f "$HOME/elevation" ]]
  rm "$HOME/deny-elevation" "$cli"
  export PATH="$testdir/shared:$PATH"
  printf 'y\n' | script -qec '"$HOME/.local/lib/ai-karilaa/ai-karilaa" register' /dev/null > /dev/null
  [[ -x "$testdir/shared/ai-karilaa" && ! -e "$cli" && $(wc -l < "$HOME/elevation") == 2 ]]
  hash -r
  [[ $(ai-karilaa version) == 'AI KaRiLaA 0.3.0' ]]
  other="$testdir/another user"
  if HOME="$other" ai-karilaa status 2>/dev/null; then exit 1; fi
  mkdir -p "$other/.local/lib/ai-karilaa"
  cp "$target/ai-karilaa" "$other/.local/lib/ai-karilaa"
  echo 2.0.0 > "$other/.local/lib/ai-karilaa/VERSION"
  [[ $(HOME="$other" ai-karilaa version) == 'AI KaRiLaA 2.0.0' ]]
fi
echo 'Offline Linux installation, CLI, consent, pairing, upgrade and rollback checks passed.'
