#!/usr/bin/env bash
# The merge gate (docs/cadence.toml `precheck`): install, then analyze and test side by side.
# A missing tool is a failure, never a skip.
set -uo pipefail
cd "$(dirname "$0")/.."
command -v flutter >/dev/null 2>&1 || { echo "precheck: no flutter on PATH; run it in this repo's container (.devcontainer/)"; exit 1; }
flutter pub get --enforce-lockfile || { echo "precheck: FAILED: flutter pub get"; exit 1; }
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
flutter analyze --no-pub >"$out/analyze" 2>&1 & a=$!
flutter test --no-pub >"$out/test" 2>&1 & t=$!
rc=0
wait "$a" || { rc=1; echo "precheck: FAILED: flutter analyze"; }
wait "$t" || { rc=1; echo "precheck: FAILED: flutter test"; }
if [ "$rc" = 0 ]; then tail -n 1 "$out/analyze"; tail -n 1 "$out/test"; echo; else cat "$out/analyze" "$out/test"; fi
exit "$rc"
