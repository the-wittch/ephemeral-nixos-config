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
readable only by root, and useControlD is set in settings.json.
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
PASS_SETTINGS="$flake/settings.from-pass.json"
ID_FILE=/persist/etc/controld-resolver

flag_in() {
  local file=$1
  [[ -f $file ]] || return 0
  jq -r 'if has("useControlD") then .useControlD | tostring else empty end' "$file"
}

set_flag() {
  local file=$1 value=$2
  [[ $value == true || $value == false ]] || die "bad flag value"
  # Control D and encryptedDns can't both be on
  # shellcheck disable=SC2016 # $v is jq's
  jq_edit "$file" --argjson v "$value" '.useControlD = $v | if $v then .encryptedDns = "none" else . end'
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
  local flag id pass_flag
  flag=$(flag_in "$SETTINGS")
  id=$(current_id || true)
  pass_flag=$(flag_in "$PASS_SETTINGS")
  {
    printf 'settings.json: useControlD = %s\n' "${flag:-missing}"
    if [[ -n $id ]]; then
      printf 'resolver id: %s\n' "$id"
    else
      printf '%s\n' "resolver id: not set"
    fi
    if [[ -n $pass_flag ]]; then
      printf 'settings.from-pass.json: useControlD = %s\n' "$pass_flag"
    fi
  } | gum style --border rounded --padding "0 1" --border-foreground "$colour_line"
}

set_existing_flag() {
  local file=$1 value=$2
  [[ -n $(flag_in "$file") ]] || return 0
  set_flag "$file" "$value"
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
  gum confirm "Write the id and set useControlD = true?" || return 0
  use_id "$id"
}

use_id() {
  local id=$1
  write_id "$id"
  set_flag "$SETTINGS" true
  set_existing_flag "$PASS_SETTINGS" true
  gum style --foreground "$colour_success" "Wrote $ID_FILE and enabled useControlD"
  # Already on: the resolver reads the id when it starts, so a restart is enough, and it
  # doesn't wait on a rebuild that would itself need working DNS
  if systemctl cat controld-resolver.service >/dev/null 2>&1; then
    sudo systemctl restart controld-resolver.service systemd-resolved.service
    gum style --foreground "$colour_success" "In use now; no rebuild needed"
    rebuild=
  fi
}

disable_controld() {
  # off only takes effect with a rebuild, which needs DNS; the troubleshooting doc has a way
  # round it until the next boot
  gum confirm "Set useControlD = false? The id file stays." || return 0
  set_flag "$SETTINGS" false
  set_existing_flag "$PASS_SETTINGS" false
  gum style --foreground "$colour_success" "useControlD = false"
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
