#!/usr/bin/env bash
# Run only against test-platform.sh's fake worker and service manager.
set -euo pipefail
export package=${1:?Expected the staged Linux test package}
[[ "$package" == "$XDG_RUNTIME_DIR/AI KaRiLaA" && $(command -v systemctl) == "$XDG_RUNTIME_DIR/bin/systemctl" &&
   $(command -v sudo) == "$XDG_RUNTIME_DIR/bin/sudo" ]]
export HOME="$XDG_RUNTIME_DIR/prompt tests" SHELL=/bin/bash
export XDG_CONFIG_HOME="$HOME/.config"
mkdir -p "$HOME/read-only"
chmod 500 "$HOME/read-only"
touch "$HOME/file" "$HOME/need-codex"
ln -s / "$HOME/root-link"

# A bad reply followed by EOF may never become a default or trigger setup.
for replies in 'invalid' $'yes\nnot-a-site' $'yes\n\nrelative' $'yes\n\n\nwrong-code' $'yes\n\n\n\nmaybe'; do
  if printf '%s\n' "$replies" | "$package/install.sh" > "$HOME/log" 2>&1; then exit 1; fi
  [[ ! -e "$HOME/attempts" && ! -e "$HOME/.ai-karilaa" && ! -e "$HOME/running" ]]
  if [[ $replies == invalid ]]; then [[ ! -e "$HOME/codex-updates" ]]; fi
  rm -f "$HOME/installed-codex"
done
command -v script >/dev/null || exit 0

# Feed a correction after every invalid field. Each repeated prompt belongs
# to the same step. The real one-time code and sudo are never involved.
printf '%s\n' bad-language en maybe y invalid-website '' relative / "$HOME/../test" \
    "$HOME/file/sub" "$HOME/read-only/sub" "$HOME/root-link" '' wrong-code K2.test.code maybe y maybe n |
  script -qE never -ec '"$package/install.sh"' /dev/null > "$HOME/log"
count() { [[ $(grep -Fo "$1" "$HOME/log" | wc -l) == "$2" ]]; }
count 'English [en]' 2
count 'Website [' 2
count 'Default folder [' 7
count 'K2 code (optional)' 2
count 'Connect and run at login?' 2
count 'Register ai-karilaa for all users' 2
count 'Enter y or n.' 3
if grep -Eq 'wrong-code|K2.test.code' "$HOME/log"; then exit 1; fi
[[ $(<"$HOME/attempts") == manual && -e "$HOME/running" && ! -e "$HOME/elevation" ]]
rm "$HOME/need-codex"
cli=$HOME/.local/bin/ai-karilaa
printf 'maybe\nYES\n' | "$cli" access > "$HOME/log" 2>&1
grep -Fxq 'AI_KARILAA_OPTIONS=--enable-full-access' "$HOME/.local/lib/ai-karilaa/access.env"
printf '0.0.1\n' > "$HOME/.local/lib/ai-karilaa/VERSION"
printf 'wrong\nno\n' | script -qE never -ec '"$package/install.sh" --update' /dev/null > "$HOME/log"
count 'Update to' 2
[[ $(<"$HOME/.local/lib/ai-karilaa/VERSION") == 0.0.1 ]]

"$cli" disconnect >/dev/null
echo 52 > "$HOME/browser-error"
printf '\n\n\ny\nwrong-code\nK2.test.code\n' | "$cli" pair > "$HOME/log" 2>&1
[[ $(<"$HOME/attempts") == $'manual\nbrowser\nmanual' ]]
if grep -Eq 'wrong-code|K2.test.code' "$HOME/log"; then exit 1; fi
