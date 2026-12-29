#!/usr/bin/env bash
# Offline checks. Stub the user service manager, executor and pairing endpoint.
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
testdir=$(mktemp -d)
trap 'rm -rf -- "$testdir"' EXIT
export HOME="$testdir/Home with spaces"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_RUNTIME_DIR="$testdir"
export PATH="$testdir/bin:$PATH"
package="$testdir/AI KaRiLaA"
mkdir -p "$HOME" "$testdir/bin" "$package/core"
cp "$root/platform/linux/"{install.sh,ai-karilaa.service,access.sh} "$package/"
cat > "$testdir/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
set -eu
[[ $1 == --user ]]
echo "$*" >> "$HOME/calls"
[[ $2 != is-active ]]
STUB
cat > "$package/core/ka-client" <<'STUB'
#!/usr/bin/env bash
set -eu
if [[ $1 == check ]]; then exit 0; fi
[[ $# == 1 && $1 == setup ]]
mapfile -t input
[[ ${#input[@]} == 4 && ${input[0]} == https://aitg.karilaa.dev && ${input[1]} == fake-code &&
   ${input[2]} == "$(uname -n)" && ${input[3]} == "$HOME/.ai-karilaa" && -w "${input[3]}" ]]
STUB
chmod +x "$testdir/bin/systemctl" "$package/core/ka-client"
install_test() {
  printf '%s\n' "" "" "$1" "$2" | "$package/install.sh" > /dev/null
}
if install_test fake-code n; then echo 'Installed without consent' >&2; exit 1; fi
if install_test wrong-code y 2>/dev/null; then echo 'Installed with invalid code' >&2; exit 1; fi
[[ ! -e "$XDG_CONFIG_HOME/systemd/user/ai-karilaa.service" ]]
install_test fake-code y
service="$XDG_CONFIG_HOME/systemd/user/ai-karilaa.service"
cmp "$package/ai-karilaa.service" "$service"
[[ -x "$HOME/.local/lib/ai-karilaa/core/ka-client" ]]
grep -Fxq -- '--user enable --now ai-karilaa.service' "$HOME/calls"
if command -v systemd-analyze >/dev/null; then
  systemd-analyze --user verify "$service"
fi
access="$HOME/.local/lib/ai-karilaa/access.sh"
flags="${access%/*}/access.env"
[[ -x "$access" && ! -s "$flags" ]]
printf 'y\n' | AI_KARILAA_LANGUAGE=uk "$access" >/dev/null
grep -Fxq 'AI_KARILAA_OPTIONS=--enable-full-access' "$flags"
printf 'y\n' | AI_KARILAA_LANGUAGE=ru "$access" >/dev/null
grep -Fxq 'AI_KARILAA_OPTIONS=' "$flags"
