#!/usr/bin/env bash
# Run behavior tests against this checkout, never the active editor configuration.
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")" && pwd -P)
plugin=${LIVE_PREVIEW_TEST_PLUGIN:-${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy/live-preview.nvim}
[[ -d $plugin ]] || { echo "Missing plugin: $plugin" >&2; exit 1; }
plugin=$(realpath -- "$plugin")
for tool in nvim python3 node timeout; do
  command -v "$tool" >/dev/null || { echo "Missing test dependency: $tool" >&2; exit 1; }
done
sandbox=$(mktemp -d /tmp/nvim-test.XXXXXXXX)
trap 'rm -rf -- "$sandbox"' EXIT
mkdir "$sandbox/bin"
for tool in nvim node python3; do
  ln -s "$(command -v "$tool")" "$sandbox/bin/$tool"
done
cd "$sandbox"

run() {
  local name=$1
  shift
  printf '%s ... ' "$name"
  if ! env -i HOME="$sandbox" TMPDIR="$sandbox" SHELL=/bin/sh LANG=C.UTF-8 TERM=xterm-256color \
      PATH="$sandbox/bin:/usr/bin:/bin" XDG_CONFIG_HOME="$sandbox/config" XDG_DATA_HOME="$sandbox/data" \
      XDG_STATE_HOME="$sandbox/state" XDG_CACHE_HOME="$sandbox/cache" LIVE_PREVIEW_TEST_PLUGIN="$plugin" \
      TEST_FILE="$root/tests/test_$name.lua" timeout -k 5s 120s "$@" >"$sandbox/log" 2>&1; then
    printf 'FAILED\n' >&2
    tail -n 100 "$sandbox/log" >&2
    return 1
  fi
  echo OK
}

run install bash "$root/tests/test_install.sh"
editor=(nvim --headless -u NONE -i NONE)
run terminal_cleanup "${editor[@]}" -l "$root/.config/nvim/tests/terminal_cleanup.lua"
for name in markdown preview attention prompts pi_copy pi_fold pi_fold_copy; do
  run "$name" "${editor[@]}" -l "$root/tests/test_$name.lua"
done
# Terminal mode transitions require a live event loop, not -l.
for name in prompt_view prompt_resize; do
  run "$name" "${editor[@]}" -c "execute 'luafile ' . fnameescape(\$TEST_FILE)"
done
run live_preview_client node "$root/tests/test_live_preview_client.js"
for name in recovery live_preview; do
  run "$name" python3 -B -c '
import sys, unittest
suite = unittest.defaultTestLoader.discover(sys.argv[1], pattern=sys.argv[2])
result = unittest.TextTestRunner(verbosity=2).run(suite)
sys.exit(not (result.testsRun and result.wasSuccessful() and not result.skipped))
' "$root/tests" "test_$name.py"
done
