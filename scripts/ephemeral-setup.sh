#!/usr/bin/env bash
# shellcheck disable=SC2154 # the colour_ names come from the prelude

set -euo pipefail

usage() {
  cat <<'USAGE'
ephemeral setup
Switch between the minimal and full profile, pick the desktop, time zone, language and
keyboard, and turn the main options on or off, then rebuild. Enter at a question keeps
what's there. Run it again any time to change something.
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

[[ $EUID -ne 0 ]] || die "run ephemeral setup as your user; it asks for sudo when it needs it"
require_tty
flake=$(require_flake)
refuse_secret_files "$flake"

SETTINGS=$(settings_json "$flake")
own_flake "$flake"

# only what's answered differently from what it's now, as JSON, so nothing else in settings.json
# changes: not a default that isn't in it, nor a value this doesn't know
new='{}'
change() { # <setting> <its value as JSON>
  # shellcheck disable=SC2016 # jq's variables
  new=$(jq -c --arg k "$1" --argjson v "$2" '.[$k] = $v' <<<"$new")
}
change_text() { change "$1" "$(jq -Rn --arg v "$2" '$v')"; }

gum style --bold --foreground "$colour_accent" "Ephemeral Nix setup"
echo

# menu_profile, menu_desktop, menu_encryptedDns, vault_re and custom_dns_re come from modules/settings,
# by way of modules/packages/_prelude.nix
was=$(setting profile)
# shellcheck disable=SC2154
profile=$(pick_setting profile "Profile" "$was" "${menu_profile[@]}") || exit 0
[[ $profile == "$was" ]] || change_text profile "$profile"

desktop=$(setting desktop)
if from_pass desktop; then
  echo "The desktop, $desktop, comes from Proton Pass. Change it there, then: ephemeral pass settings"
else
  desktops=()
  # shellcheck disable=SC2154
  for k in "${menu_desktop[@]}"; do
    # no desktop is for a server, which needs keys to log in with first
    [[ $k == none && $desktop != none && $(setting server) != true ]] || desktops+=("$k")
  done
  picked=$(pick_setting desktop "Desktop" "$desktop" "${desktops[@]}") || exit 0
  [[ $picked == "$desktop" ]] || change_text desktop "$picked"
  desktop=$picked
fi

declare -A place=(
  [timeZone]="Time zone, such as Europe/Berlin"
  [locale]="Language, such as de_DE.UTF-8"
  [keyboardLayout]="Keyboard layout, such as de, or us,de for two"
  [keyboardVariant]="Keyboard variant, such as nodeadkeys (empty for the usual one)"
)
layout=$(setting keyboardLayout)
variant=$(setting keyboardVariant)
keep="Keep $(setting timeZone), $(setting locale), $layout${variant:+ ($variant)}"
picked=$(printf '%s\n' "$keep" "Change them" |
  gum choose --header "Time zone, language and keyboard" --selected "$(gum_selected "$keep")") || exit 0
if [[ $picked == "Change them" ]]; then
  for k in timeZone locale keyboardLayout keyboardVariant; do
    if from_pass "$k"; then
      echo "The time zone comes from Proton Pass. Change it there, then: ephemeral pass settings"
      continue
    fi
    was=$(setting "$k")
    value=$(gum input --header "${place[$k]}" --value "$was") || exit 0
    [[ $value != "$was" ]] || continue
    # shellcheck disable=SC2154
    [[ $value =~ ^(${setting_re[$k]})$ ]] || die "'$value' doesn't fit, so nothing was changed. ${place[$k]}"
    if [[ $k == timeZone && -d /etc/zoneinfo && ! -f /etc/zoneinfo/$value ]]; then
      die "there's no time zone $value, so nothing was changed; timedatectl list-timezones has them all"
    fi
    change_text "$k" "$value"
  done
fi

declare -A opt=(
  [extras]="Extra shell tools (atuin, fzf, bat, fastfetch, comma)"
  [useOpenSnitch]="OpenSnitch: ask before programs connect out"
  [usePassSshAgent]="Proton Pass SSH agent at login"
  [useTailscale]="Tailscale VPN"
  [fingerprint]="Fingerprint login and sudo (add a finger with fprintd-enroll)"
)
order=(useTailscale fingerprint)
if [[ $profile == full ]]; then
  # OpenSnitch asks on the screen
  [[ $desktop == none ]] || order=(useOpenSnitch "${order[@]}")
  order=(extras usePassSshAgent "${order[@]}")
fi
declare -A on=()
rows=()
selected=()
for k in "${order[@]}"; do
  rows+=("${opt[$k]}")
  [[ $(setting "$k") != true ]] || selected+=("${opt[$k]}")
done
preselect=()
if ((${#selected[@]})); then
  preselect=(--selected "$(gum_selected "${selected[@]}")")
fi
out=$(printf '%s\n' "${rows[@]}" |
  gum choose --no-limit --header "Options: x to tick, enter when done" "${preselect[@]}") || exit 0
for k in "${order[@]}"; do
  if grep -qxF "${opt[$k]}" <<<"$out"; then on[$k]=true; else on[$k]=false; fi
  [[ ${on[$k]} == "$(setting "$k")" ]] || change "$k" "${on[$k]}"
done

if [[ ${on[usePassSshAgent]:-false} == true ]]; then
  was=$(setting passSshVault)
  vault=$(gum input --header "Proton Pass vault with your SSH keys" --value "$was") || exit 0
  # shellcheck disable=SC2154
  [[ $vault =~ ^${vault_re}$ ]] ||
    die "the vault name can't be empty or have quotes, \$, backticks, backslashes or control characters"
  [[ $vault == "$was" ]] || change_text passSshVault "$vault"
fi

dns=$(setting encryptedDns)
controld=$(setting useControlD)
# Control D needs the full profile
dns_order=()
# shellcheck disable=SC2154
for k in "${menu_encryptedDns[@]}"; do
  [[ $k == controld && $profile != full ]] || dns_order+=("$k")
done
both=
if [[ $profile == full && $controld == true ]]; then
  # only one of them can have the DNS, so a rebuild refuses both
  [[ $dns == none ]] || both=1
  dns=controld
fi
if [[ $dns == controld ]] && from_pass useControlD; then
  echo "Control D is on through Proton Pass, so the DNS isn't asked about here."
  both=
else
  was=$dns
  dns=$(pick_setting encryptedDns "DNS" "$was" "${dns_order[@]}") || exit 0
  if [[ $dns != "$was" || -n $both ]]; then
    if [[ $dns == controld ]]; then
      change_text encryptedDns none
      change useControlD true
    else
      change_text encryptedDns "$dns"
      # on the small install Control D is ignored, so it's left alone there
      if [[ $controld == true && ($profile == full || $dns != none) ]]; then change useControlD false; fi
    fi
  fi
fi

if [[ $dns == custom ]]; then
  was=$(setting customDns)
  servers=$(gum input --width 0 --header "Servers as address#name, separated by spaces, e.g. 194.242.2.2#dns.mullvad.net" \
    --value "$was") || exit 0
  [[ -n ${servers// /} ]] || die "no servers given"
  read -ra list <<<"$servers"
  for s in "${list[@]}"; do
    # the name is what the certificate is checked against, so it can't be left out
    # shellcheck disable=SC2154
    [[ $s =~ ^${custom_dns_re}$ ]] ||
      die "$s isn't address#name, such as 194.242.2.2#dns.mullvad.net"
  done
  # shellcheck disable=SC2016 # jq's variable
  [[ "${list[*]}" == "$was" ]] || change customDns "$(jq -cn '$ARGS.positional' --args "${list[@]}")"
fi

# The TPM key is bound to Secure Boot being on, with this machine's keys; without that, the PIN
# alone would guard the disk.
tpm=$(setting tpmUnlock)
tpm_action=
if tpm_present && [[ $(setting secureBoot) == true ]] && secure_boot_on; then
  unlock_pass="The passphrase"
  unlock_tpm="A TPM PIN, with the passphrase as the fallback"
  unlock_again="A TPM PIN, enrolled again after a firmware, key or revocation list change"
  choices=("$unlock_pass" "$unlock_tpm")
  current=$unlock_pass
  if [[ $tpm == true ]]; then
    choices+=("$unlock_again")
    current=$unlock_tpm
  fi
  picked=$(printf '%s\n' "${choices[@]}" |
    gum choose --header "Unlocking the disk at boot" --selected "$(gum_selected "$current")") || exit 0
  case $picked in
    "$unlock_tpm")
      [[ $tpm == true ]] || tpm_action=enroll
      ;;
    "$unlock_again")
      tpm_action=enroll
      ;;
    *)
      [[ $tpm == false ]] || tpm_action=remove
      ;;
  esac
elif [[ $tpm == true ]]; then
  echo "TPM unlock stays as it is; changing it needs a TPM and Secure Boot on. ephemeral doctor says more."
fi

# only offered where the firmware lets the kernel set it
limit=$(setting batteryChargeLimit)
limit_set=false
for threshold in "${EPHEMERAL_ROOT:-}"/sys/class/power_supply/BAT*/charge_control_end_threshold; do
  if [[ -e $threshold ]]; then limit_set=true; fi
done
if [[ $limit_set == true ]]; then
  full_charge="Charge to 100%"
  at80="Stop at 80%, which is easier on the battery"
  at60="Stop at 60%, for a laptop that's nearly always plugged in"
  choices=("$full_charge" "$at80" "$at60")
  case $limit in
    "") current=$full_charge ;;
    80) current=$at80 ;;
    60) current=$at60 ;;
    *)
      current="Keep stopping at $limit%"
      choices+=("$current")
      ;;
  esac
  picked=$(printf '%s\n' "${choices[@]}" |
    gum choose --header "Battery charging" --selected "$(gum_selected "$current")") || exit 0
  case $picked in
    "$current") ;;
    "$full_charge") change batteryChargeLimit null ;;
    "$at80") change batteryChargeLimit 80 ;;
    "$at60") change batteryChargeLimit 60 ;;
  esac
fi

# before saving, so a failure here leaves the settings as they were
if [[ -n $tpm_action ]]; then
  luks=$(luks_device)
  if [[ $tpm_action == enroll ]]; then
    echo "systemd-cryptenroll asks for the disk passphrase, then the new PIN twice."
    tpm_enroll "$luks" || die "the TPM wasn't enrolled; nothing changed"
    [[ $tpm == true ]] || change tpmUnlock true
  else
    echo "systemd-cryptenroll asks for the disk passphrase to remove the TPM slot."
    tpm_remove "$luks" || die "the TPM slot wasn't removed; nothing changed"
    change tpmUnlock false
  fi
fi

if [[ $new == '{}' ]]; then
  echo "Nothing to change in $SETTINGS."
else
  # shellcheck disable=SC2016 # jq's variable
  jq_edit "$SETTINGS" --argjson new "$new" '. + $new
    | if ($new | has("batteryChargeLimit")) and .batteryChargeLimit == null then del(.batteryChargeLimit) else . end'
  echo "Saved $SETTINGS"
fi
echo

gum confirm "Rebuild now? This downloads a lot the first time." || {
  echo "Rebuild later with: ephemeral update"
  exit 0
}
ephemeral-update

echo
gum style --bold "Next"
echo "- Log out and back in, so the desktop picks up the new setup."
if [[ $profile == full ]]; then
  echo "- Run ephemeral apps to pick extra apps."
  if [[ ${on[usePassSshAgent]} == true ]]; then
    echo "- Run pass-cli login if you haven't, then log out and back in once more."
  fi
  if [[ $dns == controld ]]; then
    echo "- Run ephemeral dns if you haven't entered your Control D resolver id yet."
  fi
fi
if [[ ${on[fingerprint]} == true ]]; then
  echo "- Run fprintd-enroll to add a finger, if you haven't."
fi
if [[ ${on[useTailscale]} == true ]]; then
  echo "- Run sudo tailscale up to join your network, if you haven't."
fi
if [[ $tpm_action == enroll ]]; then
  echo "- At the next boot the disk asks for the TPM PIN. A wrong one is asked for again until the TPM stops taking guesses; then it asks for the passphrase."
  echo "- Keep the passphrase: a firmware update can make the boot ask for it. For a recovery key to write down, see /etc/ephemeral/docs/security.md."
elif [[ $tpm_action == remove ]]; then
  echo "- From the next boot the disk asks for the passphrase again."
fi
