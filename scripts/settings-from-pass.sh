#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
ephemeral pass settings
Pull settings from a Proton Pass item into settings.from-pass.json, and the Control D id
into /persist/etc/controld-resolver. PASS_SETTINGS_VAULT and PASS_SETTINGS_ITEM choose the item.
USAGE
}

case ${1:-} in
  -h | --help)
    usage
    exit 0
    ;;
  "") ;;
  *) usage_error ;;
esac

flake=$(require_flake)
REPO_ROOT=$flake

OUT="$REPO_ROOT/settings.from-pass.json"
SETTINGS=$(settings_json "$REPO_ROOT")
VAULT=${PASS_SETTINGS_VAULT:-$(jq -r '.passSettingsVault // "Personal"' "$SETTINGS")}
ITEM=${PASS_SETTINGS_ITEM:-$(jq -r '.passSettingsItem // "nixos-settings"' "$SETTINGS")}

need() {
  command -v "$1" >/dev/null || {
    echo "need $1 on PATH (rebuild so pass-cli is installed, then: pass-cli login)" >&2
    exit 1
  }
}

need pass-cli

# <field>: its value in val, empty when the item doesn't have it or it's empty there. pass-cli fails
# the same way for a field that isn't there and for a read that went wrong, so then the item itself
# says which it was: taking a failed read for a missing field would drop the setting.
item=
read_field() {
  if val=$(pass-cli item view "pass://$VAULT/$ITEM/$1" 2>/dev/null); then
    val=${val//$'\r'/}
    return
  fi
  val=
  [[ -n $item ]] || item=$(pass-cli item view --vault-name "$VAULT" --item-title "$ITEM" --output json 2>/dev/null) || item=
  jq -e 'type == "object"' <<<"$item" >/dev/null 2>&1 ||
    die "$ITEM in the $VAULT vault couldn't be read, so $OUT is as it was. Check that pass-cli is logged in (pass-cli login) and that the item is there"
  # shellcheck disable=SC2016 # jq's variable
  ! jq -e --arg k "$1" 'any(..; . == $k or (type == "object" and (.[$k] // "") != ""))' <<<"$item" >/dev/null ||
    die "$1 is in $ITEM but couldn't be read, so nothing was changed. Try again"
}

echo "Reading Pass item: vault=${VAULT} item=${ITEM}"
echo "Writing: $OUT"
echo

obj={}
found=0

# pass_keys and setting_re come from modules/settings, by way of modules/packages/_prelude.nix
# shellcheck disable=SC2154
for key in "${pass_keys[@]}"; do
  read_field "$key"
  if [[ -z $val ]]; then
    echo "  · $key (missing, using settings.json / defaults)"
    continue
  fi
  [[ $val =~ ^(${setting_re[$key]})$ && $val != *..* ]] ||
    die "$key in $ITEM isn't a value the rebuild would take, so nothing was changed"
  # shellcheck disable=SC2016 # jq's variables
  obj=$(jq --arg k "$key" --arg v "$val" '.[$k] = $v' <<<"$obj")
  echo "  + $key"
  found=$((found + 1))
done

read_field controldResolver
if [[ -n $val ]]; then
  valid_controld_id "$val" || die "controldResolver in $ITEM has unexpected characters, so nothing was changed"
  obj=$(jq '.useControlD = true' <<<"$obj")
  echo "  + controld-resolver"
  found=$((found + 1))
fi
((found)) || die "$ITEM in the $VAULT vault has none of the fields, so $OUT is as it was"

# only now, with everything read and checked
own_flake "$REPO_ROOT"
[[ -z $val ]] || write_root_file /persist/etc/controld-resolver "$val"
printf '%s\n' "$obj" | write_flake_file "$OUT" 600
echo
echo "Wrote $found field(s) → $OUT"
if [[ $(jq -r '.usePassSettings // false' "$SETTINGS") != true ]]; then
  echo "settings.json doesn't have \"usePassSettings\": true, so the rebuild ignores this file." >&2
fi
echo "Next: ephemeral update"
