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

# The rows a gum menu starts on, for --selected. gum splits that at commas, so one inside a row
# is escaped; without it nothing matches and the menu starts on its first row.
# shellcheck disable=SC2329
gum_selected() {
  local IFS=,
  local -a rows=("${@//,/\\,}")
  printf '%s' "${rows[*]}"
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
