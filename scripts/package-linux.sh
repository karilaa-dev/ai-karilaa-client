#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
[[ "$(uname -s)" == Linux ]] || { echo "Build on Linux." >&2; exit 1; }
case "$(uname -m)" in
  x86_64|amd64) name=ai-karilaa-linux-x86_64 ;;
  aarch64|arm64) name=ai-karilaa-linux-aarch64 ;;
  *) echo "Unsupported Linux architecture." >&2; exit 1 ;;
esac
mkdir -p "$root/dist"
work=$(mktemp -d "$root/dist/build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/$name/core"
"$root/scripts/build-core.sh" "$work/$name/core"
cp "$root/platform/linux/"{ai-karilaa.service,install.sh} "$work/$name/"
# v0.0.2's updater extracts a fixed set of filenames. Keep it able to upgrade.
install -m 755 "$root/platform/linux/ai-karilaa" "$work/$name/access.sh"
cp "$root/VERSION" "$work/$name/"
install -m 755 "$root/install.sh" "$work/$name/update.sh"
tar -C "$work" -czf "$root/dist/$name.tar.gz" "$name"
printf '%s\n' "$root/dist/$name.tar.gz"
