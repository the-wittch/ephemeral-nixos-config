#!/usr/bin/env bash
# .github/eval-checks.sh              evaluate every check, then build the ones without a VM
# .github/eval-checks.sh --no-build   only evaluate them
# nix flake check evaluates everything in one process and runs out of memory, so this
# does one check per process, a few at a time. VM tests are only evaluated; build them with nix build.
set -euo pipefail

build=1
case ${1:-} in
  --no-build) build=0 ;;
  "") ;;
  *)
    sed -n '2,3s/^# //p' "$0" >&2
    exit 2
    ;;
esac

if [[ ! -f settings.json || ! -f hardware-configuration.nix ]]; then
  echo "error: run it from the repo root, after:" >&2
  echo "  echo '{\"username\": \"nixuser\"}' >settings.json" >&2
  echo "  cp hardware-configuration.example.nix hardware-configuration.nix" >&2
  exit 1
fi

checks=path:.#checks.x86_64-linux
drvs=()
# on its own line: a failure inside the for wouldn't stop the script, and nothing would be checked
names=$(nix eval --raw "$checks" --apply 'c: builtins.concatStringsSep " " (builtins.attrNames c)')
[[ -n $names ]] || {
  echo "error: $checks has no checks in it" >&2
  exit 1
}
results=$(mktemp -d)
trap 'rm -rf "$results"' EXIT
evaluate() {
  local out
  # only NixOS tests have a driver
  # shellcheck disable=SC2016
  out=$(nix eval --raw "$checks.$1" --apply 'd: "${d.drvPath} ${if d ? driver then "vm" else "build"}"')
  printf '%s\n' "$out" >"$results/$1"
  echo "evaluated $1"
}
export -f evaluate
export checks results
# These two take 6 to 8 GB each, the others up to 2, and a runner has 16: one after the other,
# beside two of the rest at a time.
large=(desktops-eval features-eval)
for check in "${large[@]}"; do
  [[ " $names " == *" $check "* ]] || {
    echo "error: there's no check $check; update large in $0" >&2
    exit 1
  }
done
printf '%s\n' "${large[@]}" | xargs -I{} bash -euo pipefail -c 'evaluate {}' &
status=0
# shellcheck disable=SC2086 # a list
printf '%s\n' $names | grep -vxF -f <(printf '%s\n' "${large[@]}") |
  xargs -P 2 -I{} bash -euo pipefail -c 'evaluate {}' || status=1
wait $! || status=1
((status == 0)) || exit 1
for check in $names; do
  out=$(<"$results/$check")
  [[ ${out##* } == vm ]] || drvs+=("${out%% *}^*")
done

if ((build)) && ((${#drvs[@]})); then
  echo "building ${#drvs[@]} checks without a VM"
  nix build --no-link "${drvs[@]}"
fi
