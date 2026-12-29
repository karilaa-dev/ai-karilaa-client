#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
mkdir -p -- "${1:?Supply an output directory}"
out=$(cd -- "$1" && pwd -P)
cd "$root"
blood pkg fetch
blood load .
blood test
blood build --release -o "$out/ka-client"
if [[ ${TEST_INSTALLED_CODEX:-} == 1 ]]; then
  python3 -I scripts/test-codex.py "$out/ka-client"
  bun --no-env-file scripts/test-sessions.mjs "$out/ka-client"
fi
if [[ "$(uname -s)" == Darwin ]]; then cp "$root/VERSION" "$out/VERSION"; fi
