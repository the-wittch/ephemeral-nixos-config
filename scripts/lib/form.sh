# shellcheck shell=bash
# The commands with a screen of their own show it with `ephemeral --screen`, which runs the command
# again for what the screen needs: with --form it prints the questions, and with --check it reads
# the answers and prints what's wrong with them and what they'd change. Neither saves anything.
# scripts/ephemeral/internal/form/form.go has the JSON. Answers can hold a password, so they only
# go through pipes, never into arguments or the environment.

# shellcheck disable=SC2034 # given is for the commands
declare -A given=() form_errors=()
form_fields=()
form_changes=()

# ask_screen <screen>: what was picked, as JSON; nothing when it was left without picking
# shellcheck disable=SC2329 # not every command calls it
ask_screen() { ephemeral --screen "$1" "$BASH" "$0" 3>&1 >&2; }

# <answers as JSON>: into the array given; the ones that aren't in it weren't asked
# shellcheck disable=SC2329 # not every command calls it
read_answers() {
  local k v
  printf '%s' "$1" | jq -se 'length == 1 and (.[0] | type == "object" and all(.[]; type == "string"))' >/dev/null 2>&1 ||
    die "the answers have to be one JSON object of texts"
  while IFS= read -r -d '' k && IFS= read -r -d '' v; do
    # shellcheck disable=SC2034
    given[$k]=$v
  done < <(printf '%s' "$1" | jq --raw-output0 'to_entries[] | .key, .value')
}

# form_field <id> <type> <label> <value> [more, as JSON]
# shellcheck disable=SC2329 # not every command calls it
form_field() {
  local more=${5:-}
  [[ -n $more ]] || more='{}'
  # shellcheck disable=SC2016 # jq's variables
  form_fields+=("$(jq -nc --arg id "$1" --arg type "$2" --arg label "$3" --arg value "$4" --argjson more "$more" \
    '{$id, $type, $label, $value} + $more')")
}
# shellcheck disable=SC2329 # not every command calls it
form_heading() { form_field "" heading "$1" "" "${2:-}"; }
# shellcheck disable=SC2329 # not every command calls it
form_note() { form_field "" note "$1" "" "${2:-}"; }

# "<value>" "<name>" "<line>", three for each option
# shellcheck disable=SC2329 # not every command calls it
form_options() {
  # shellcheck disable=SC2016
  jq -nc '[$ARGS.positional as $a | range(0; $a | length; 3) | {value: $a[.], label: $a[. + 1], help: $a[. + 2]}]' --args -- "$@"
}

# form_print <title> <actions, from form_options> [note]...
# shellcheck disable=SC2329 # not every command calls it
form_print() {
  local title=$1 actions=$2
  shift 2
  # shellcheck disable=SC2016
  printf '%s\n' "${form_fields[@]}" |
    jq -s --arg title "$title" --argjson actions "$actions" '{$title, notes: $ARGS.positional, fields: ., $actions}' --args -- "$@"
}

# form_change <what> <from> <to>: a line for the review
# shellcheck disable=SC2329 # not every command calls it
form_change() { form_changes+=("$1" "$2" "$3"); }

# what --check prints
# shellcheck disable=SC2329 # not every command calls it
form_result() {
  local k
  local -a errors=()
  for k in "${!form_errors[@]}"; do errors+=("$k" "${form_errors[$k]}"); done
  # shellcheck disable=SC2016
  jq -nc --argjson n "${#errors[@]}" '$ARGS.positional as $a
    | { errors: ([range(0; $n; 2) | {key: $a[.], value: $a[. + 1]}] | from_entries),
        changes: [range($n; $a | length; 3) | {name: $a[.], from: $a[. + 1], to: $a[. + 2]}] }' --args -- "${errors[@]}" "${form_changes[@]}"
}

# the screen only finishes with answers --check took, but what it checked against can have changed
# shellcheck disable=SC2329 # not every command calls it
form_accept() {
  local k
  for k in "${!form_errors[@]}"; do die "${form_errors[$k]%.}, so nothing was changed"; done
}
