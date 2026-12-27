# shellcheck shell=bash

# shellcheck disable=SC2329 # not every command calls it
die() {
  echo "error: $*" >&2
  exit 1
}

# for an option the command doesn't know; each command defines its own usage
# shellcheck disable=SC2329 # not every command calls it
usage_error() {
  usage >&2
  exit 2
}

# gum and read both need one; without it they fail, and the command would carry on or stop
# quietly with exit 0
# shellcheck disable=SC2329 # not every command calls it
require_tty() {
  [[ -t 0 ]] || die "$(basename "$0") asks its questions in a terminal, so run it in one"
}

# without a terminal the answer is no
# shellcheck disable=SC2329 # not every command calls it
ask() {
  local answer
  [[ -t 0 ]] || return 1
  read -r -p "$1 [y/N] " answer
  [[ ${answer:-n} =~ ^[Yy] ]]
}

# controld_id_re comes from modules/settings/_rules.nix, by way of modules/packages/_prelude.nix
# shellcheck disable=SC2154,SC2329
valid_controld_id() {
  [[ $1 =~ ^${controld_id_re}$ ]]
}

# The rows a gum menu starts on, for --selected. gum splits that at commas, so one inside a row
# is escaped; without it nothing matches and the menu starts on its first row.
# shellcheck disable=SC2329
gum_selected() {
  local IFS=,
  local -a rows=("${@//,/\\,}")
  printf '%s' "${rows[*]}"
}

# A gum menu of the values given for a setting, shown as they're named in
# modules/settings/_choices.nix; prints the value picked. Args: setting, header, current value,
# then the values in order. A current value that isn't one of them gets a row of its own.
# shellcheck disable=SC2154,SC2329
pick_setting() {
  local key=$1 header=$2 current=$3 v picked row=
  shift 3
  for v in "$@"; do
    [[ $v != "$current" ]] || row=${menu_label["$key/$v"]}
  done
  [[ -n $row ]] || set -- "$current" "$@"
  picked=$(for v in "$@"; do printf '%s\n' "${menu_label["$key/$v"]:-$v, as it is now}"; done |
    gum choose --header "$header" --selected "$(gum_selected "${row:-$current, as it is now}")") || return 1
  for v in "$@"; do
    [[ $picked == "${menu_label["$key/$v"]:-$v, as it is now}" ]] && printf '%s\n' "$v"
  done
  return 0
}

# The text console's font has none of the symbols used elsewhere; these are the ones the ephemeral
# command shows there.
# shellcheck disable=SC2329 # only ephemeral-doctor calls it
console_symbols() {
  if [[ ${TERM:-} == linux ]]; then
    sed -e 's/●/■/g; s/○/·/g; s/◐/+/g; s/✗/x/g; s/✓/ok/g; s/→/->/g; s/…/.../g'
  else
    cat
  fi
}
