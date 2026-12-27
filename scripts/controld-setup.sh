#!/usr/bin/env bash
# shellcheck disable=SC2154 # the colour_ names come from the prelude

set -euo pipefail

if ! command -v gum >/dev/null; then
  echo "Need gum on PATH (rebuild so ephemeral dns is installed)." >&2
  exit 1
fi

usage() {
  cat <<'USAGE'
ephemeral dns [--from-pass [pass://VAULT/ITEM/FIELD]]
Set or turn off the Control D resolver id. It's kept in /persist/etc/controld-resolver,
readable only by root, and encryptedDns is set to controld in settings.json.
--from-pass takes the id from Proton Pass and turns Control D on, by default from the
controldResolver field of the nixos-settings item in the Personal vault.
USAGE
}

from_pass=
case ${1:-} in
  -h | --help)
    usage
    exit 0
    ;;
  "") require_tty ;;
  --from-pass)
    (($# <= 2)) || usage_error
    from_pass=${2:-pass://Personal/nixos-settings/controldResolver}
    [[ $from_pass == pass://*/*/* ]] || die "--from-pass takes pass://VAULT/ITEM/FIELD"
    command -v pass-cli >/dev/null || die "pass-cli isn't installed"
    ;;
  *) usage_error ;;
esac

flake=$(require_flake)
SETTINGS=$(settings_json "$flake")
ID_FILE=$controld_id_file

# "controld", or "none" to turn it off, which leaves another DNS as it is
set_dns() {
  # shellcheck disable=SC2016 # $v is jq's
  jq_edit "$SETTINGS" --arg v "$1" 'del(.useControlD)
    | if $v == "controld" or .encryptedDns == "controld" then .encryptedDns = $v else . end'
}
current_id() {
  local id
  if ! sudo test -f "$ID_FILE"; then
    return 0
  fi
  id=$(sudo cat "$ID_FILE")
  id=${id//[$' \t\r\n']/}
  printf '%s' "$id"
}

write_id() {
  local id=$1
  valid_controld_id "$id" || die "resolver id must be letters, digits, _ or -"
  write_root_file "$ID_FILE" "$id"
}

show_status() {
  local id
  id=$(current_id || true)
  {
    printf 'settings.json: encryptedDns = %s\n' "$(setting encryptedDns)"
    if [[ -n $id ]]; then
      printf 'resolver id: %s\n' "$id"
    else
      printf '%s\n' "resolver id: not set"
    fi
  } | gum style --border rounded --padding "0 1" --border-foreground "$colour_line"
}

set_id() {
  local id current
  current=$(current_id || true)
  id=$(gum input --header "Control D resolver id" --value "$current" --placeholder "your-resolver-id") || return 0
  id=$(printf '%s' "$id" | tr -d '[:space:]')
  [[ -z $id ]] && return 0
  if ! valid_controld_id "$id"; then
    gum style --foreground "$colour_critical" "Id must be letters, digits, _ or -"
    return 1
  fi
  gum confirm "Write the id and set encryptedDns to controld?" || return 0
  use_id "$id"
}

use_id() {
  local id=$1
  write_id "$id"
  set_dns controld
  gum style --foreground "$colour_success" "Wrote $ID_FILE and turned Control D on"
  if controld_running; then
    restart_controld
    gum style --foreground "$colour_success" "In use now; no rebuild needed"
    rebuild=
  fi
}

disable_controld() {
  # off only takes effect with a rebuild, which needs DNS; the troubleshooting doc has a way
  # round it until the next boot
  gum confirm "Turn Control D off in settings.json? The id file stays." || return 0
  set_dns none
  gum style --foreground "$colour_success" "Control D is off, and encryptedDns is $(setting encryptedDns)"
}

rebuild=1

own_flake "$flake"
if [[ -n $from_pass ]]; then
  id=$(pass-cli item view "$from_pass" | tr -d '[:space:]') || id=
  [[ -n $id ]] || die "nothing came from $from_pass; is pass-cli logged in?"
  use_id "$id"
else
  show_status
  echo

  action=$(gum choose --header "Control D" \
    "Set resolver id" \
    "Disable" \
    "Quit") || exit 0

  case $action in
    "Set resolver id") set_id ;;
    "Disable") disable_controld ;;
    *) exit 0 ;;
  esac
fi

[[ -n $rebuild ]] || exit 0
echo
gum style --bold "Next:"
gum style "  ephemeral update"
gum style "  (if names don't resolve now, so it can't download, /etc/ephemeral/docs/troubleshooting.md has a way round it)"
