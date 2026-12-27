#!/usr/bin/env bash
# .github/vm-tests.sh TEST:MINUTES...
# Runs each VM test, with its own time limit. All of them run, so one that fails doesn't hide what
# the others say. A VM that never gives the test a shell is started once more: now and then one
# hangs on GitHub's runners while it loads its drivers. A config that can't boot fails both times.
set -uo pipefail

(($#)) || {
  sed -n '2,5s/^# //p' "$0" >&2
  exit 2
}

log=$(mktemp)
trap 'rm -f "$log"' EXIT
failed=()

attempt() {
  timeout "$2m" nix build "path:.#checks.x86_64-linux.$1" -L --no-link 2>&1 | tee "$log"
}

for arg; do
  test=${arg%%:*} minutes=${arg##*:}
  echo "::group::$test"
  attempt "$test" "$minutes"
  status=$?
  if ((status)) && grep -q 'Shell did not start in time' "$log"; then
    echo "::warning::a VM in $test never started, so it runs once more"
    attempt "$test" "$minutes"
    status=$?
  fi
  echo "::endgroup::"
  if ((status)); then
    why="failed"
    ((status != 124)) || why="took over $minutes minutes"
    echo "::error::$test $why"
    failed+=("$test")
  fi
done

((${#failed[@]} == 0)) || {
  echo "failed: ${failed[*]}"
  exit 1
}
