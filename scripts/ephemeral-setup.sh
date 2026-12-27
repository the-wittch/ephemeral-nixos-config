#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2034,SC2004 # the menu_ and form_ names come from the prelude

set -euo pipefail

usage() {
  cat <<'USAGE'
ephemeral setup
Switch between the minimal and full profile, pick the desktop, time zone, language and
keyboard, and turn the main options on or off, then rebuild. What isn't changed stays as it
is, and what is changed is shown before it's saved. Run it again any time to change something.
USAGE
}

case ${1:-} in
  -h | --help)
    usage
    exit 0
    ;;
  "" | --form | --check) (($# <= 1)) || usage_error ;;
  *) usage_error ;;
esac

[[ $EUID -ne 0 ]] || die "run ephemeral setup as your user; it asks for sudo when it needs it"
[[ -n ${1:-} ]] || require_tty
flake=$(require_flake)
SETTINGS=$(settings_json "$flake")
if [[ -z ${1:-} ]]; then
  refuse_secret_files "$flake"
  own_flake "$flake"
fi

# what the settings are read from. The screen reads them again for each check, so they have to be
# the same at the end: what's saved is what the review showed.
settings_now() {
  cat "$SETTINGS"
  [[ ! -e $flake/settings.from-pass.json ]] || cat "$flake/settings.from-pass.json"
}
settings_were=$(settings_now)

declare -A was=()
for k in profile desktop server timeZone locale keyboardLayout keyboardVariant extras usePassSshAgent \
  passSshVault useOpenSnitch useTailscale fingerprint encryptedDns useControlD customDns secureBoot \
  tpmUnlock batteryChargeLimit; do
  was[$k]=$(setting "$k")
done
pass_controld=
if [[ ${was[useControlD]} == true ]] && from_pass useControlD; then pass_controld=1; fi

declare -A label=(
  [profile]="Profile"
  [desktop]="Desktop"
  [timeZone]="Time zone"
  [locale]="Language"
  [keyboardLayout]="Keyboard layout"
  [keyboardVariant]="Keyboard variant"
  [extras]="Extra shell tools (atuin, fzf, bat, fastfetch, comma)"
  [usePassSshAgent]="Proton Pass SSH agent at login"
  [passSshVault]="Proton Pass vault with your SSH keys"
  [useOpenSnitch]="OpenSnitch: ask before programs connect out"
  [useTailscale]="Tailscale VPN"
  [fingerprint]="Fingerprint login and sudo (add a finger with fprintd-enroll)"
  [dns]="DNS"
  [customDns]="Servers"
  [controldId]="Control D resolver id"
  [unlock]="Unlocking the disk at boot"
  [battery]="Battery charging"
)
declare -A like=(
  [timeZone]="such as Europe/Berlin"
  [locale]="such as de_DE.UTF-8"
  [keyboardLayout]="such as de, or us,de for two"
  [keyboardVariant]="such as nodeadkeys (empty for the usual one)"
)

# "<setting>/<value>" as the menus in modules/settings/_choices.nix name it, without its line
name_of() {
  local text=${menu_label["$1"]:-${1#*/}}
  printf '%s' "${text%% — *}"
}

# <setting> <value now> <value>...: a menu's options, with one of its own for a value that isn't there
menu_options() {
  local key=$1 now=$2 v text
  local -a out=()
  shift 2
  [[ " $* " == *" $now "* ]] || out=("$now" "$now, as it is now" "")
  for v in "$@"; do
    text=${menu_label["$key/$v"]}
    out+=("$v" "${text%% — *}" "${text#* — }")
  done
  form_options "${out[@]}"
}

# menu_profile, menu_desktop, menu_encryptedDns, vault_re and custom_dns_re come from modules/settings,
# by way of modules/packages/_prelude.nix
desktops_offered() {
  local k
  for k in "${menu_desktop[@]}"; do
    # no desktop is for a server, which needs keys to log in with first
    [[ $k == none && ${was[desktop]} != none && ${was[server]} != true ]] || printf '%s\n' "$k"
  done
}

controld_id_there() { [[ -e ${EPHEMERAL_ROOT:-}$controld_id_file ]]; }

tpm_offered() { tpm_present && [[ ${was[secureBoot]} == true ]] && secure_boot_on; }

# only offered where the firmware lets the kernel set it
battery_offered() {
  local threshold
  for threshold in "${EPHEMERAL_ROOT:-}"/sys/class/power_supply/BAT*/charge_control_end_threshold; do
    [[ ! -e $threshold ]] || return 0
  done
  return 1
}

# shellcheck disable=SC2016 # jq's variables
questions() {
  local k more options
  local -a desktops dns=() rows
  local full='{"when": {"profile": ["full"]}}'

  form_field profile choice "${label[profile]}" "${was[profile]}" \
    "{\"options\": $(menu_options profile "${was[profile]}" "${menu_profile[@]}")}"
  if from_pass desktop; then
    form_note "The desktop, ${was[desktop]}, comes from Proton Pass. Change it there, then: ephemeral pass settings"
  else
    mapfile -t desktops < <(desktops_offered)
    form_field desktop choice "${label[desktop]}" "${was[desktop]}" \
      "{\"options\": $(menu_options desktop "${was[desktop]}" "${desktops[@]}")}"
  fi

  form_heading "Time zone, language and keyboard"
  for k in timeZone locale keyboardLayout keyboardVariant; do
    if from_pass "$k"; then
      form_note "The ${label[$k],,} comes from Proton Pass. Change it there, then: ephemeral pass settings"
    else
      form_field "$k" text "${label[$k]}" "${was[$k]}" "$(jq -nc --arg h "${like[$k]}" '{help: $h}')"
    fi
  done

  form_heading "Options"
  for k in extras usePassSshAgent useOpenSnitch useTailscale fingerprint; do
    more='{}'
    case $k in
      extras | usePassSshAgent) more=$full ;;
      useOpenSnitch)
        # OpenSnitch asks on the screen
        if from_pass desktop && [[ ${was[desktop]} == none ]]; then continue; fi
        more='{"when": {"profile": ["full"]}, "unless": {"desktop": ["none"]}}'
        ;;
    esac
    form_field "$k" tick "${label[$k]}" "$([[ ${was[$k]} == true ]] && echo true || echo false)" "$more"
    [[ $k != usePassSshAgent ]] ||
      form_field passSshVault text "${label[passSshVault]}" "${was[passSshVault]}" '{"when": {"usePassSshAgent": ["true"]}}'
  done

  form_heading "Network"
  # Control D needs the full profile
  for k in "${menu_encryptedDns[@]}"; do [[ $k == controld ]] || dns+=("$k"); done
  if [[ -n $pass_controld ]]; then
    options=$(menu_options encryptedDns "${was[encryptedDns]}" "${dns[@]}")
    form_note "Control D is on through Proton Pass, so the DNS isn't asked about here." "$full"
    form_field dns choice "${label[dns]}" "${was[encryptedDns]}" "{\"options\": $options, \"unless\": {\"profile\": [\"full\"]}}"
  else
    options=$(menu_options encryptedDns "${was[encryptedDns]}" "${menu_encryptedDns[@]}" |
      jq -c 'map(if .value == "controld" then .when = {profile: ["full"]} else . end)')
    k=${was[encryptedDns]}
    [[ ${was[useControlD]} != true ]] || k=controld
    form_field dns choice "${label[dns]}" "$k" \
      "$(jq -nc --argjson o "$options" --arg f "${was[encryptedDns]}" '{options: $o, fallback: $f}')"
  fi
  form_field customDns text "${label[customDns]}" "${was[customDns]}" \
    '{"when": {"dns": ["custom"]}, "help": "address#name, separated by spaces, e.g. 194.242.2.2#dns.mullvad.net"}'
  more='{"when": {"dns": ["controld"]}, "placeholder": "your-resolver-id"}'
  ! controld_id_there || more='{"when": {"dns": ["controld"]}, "placeholder": "empty keeps the one there is"}'
  form_field controldId text "${label[controldId]}" "" "$more"

  form_heading "This machine"
  if tpm_offered; then
    rows=(passphrase "The passphrase" "" tpm "A TPM PIN" "with the passphrase as the fallback")
    k=passphrase
    if [[ ${was[tpmUnlock]} == true ]]; then
      k=tpm
      rows+=(again "A TPM PIN, enrolled again" "after a firmware, key or revocation list change")
    fi
    form_field unlock choice "${label[unlock]}" "$k" "{\"options\": $(form_options "${rows[@]}")}"
  elif [[ ${was[tpmUnlock]} == true ]]; then
    form_note "TPM unlock stays as it is; changing it needs a TPM and Secure Boot on. ephemeral doctor says more."
  fi
  if battery_offered; then
    k=${was[batteryChargeLimit]:-100}
    rows=(100 "Charge to 100%" ""
      80 "Stop at 80%" "which is easier on the battery"
      60 "Stop at 60%" "for a laptop that's nearly always plugged in")
    [[ $k == 100 || $k == 80 || $k == 60 ]] || rows+=("$k" "Keep stopping at $k%" "")
    form_field battery choice "${label[battery]}" "$k" "{\"options\": $(form_options "${rows[@]}")}"
  fi

  form_print setup "$(form_options \
    rebuild "Save and rebuild" "this downloads a lot the first time" \
    save "Save" "rebuild later with: ephemeral update")"
}

# only what's answered differently from what it's now, as JSON, so nothing else in settings.json
# changes: not a default that isn't in it, nor a value this doesn't know
new='{}'
change() { # <setting> <its value as JSON>
  # shellcheck disable=SC2016 # jq's variables
  new=$(jq -c --arg k "$1" --argjson v "$2" '.[$k] = $v' <<<"$new")
}
change_text() { change "$1" "$(jq -Rn --arg v "$2" '$v')"; }

tpm_action=
dns_new=

# what the answers change, or what's wrong with them; the ones that weren't asked stay as they are
weigh() {
  local k v allowed profile=${given[profile]:-${was[profile]}} dns_was=${was[encryptedDns]} both=
  local -a list

  for k in profile desktop; do
    v=${given[$k]:-${was[$k]}}
    [[ $v != "${was[$k]}" ]] || continue
    if [[ $k == desktop ]]; then allowed=$(desktops_offered); else allowed=$(printf '%s\n' "${menu_profile[@]}"); fi
    if from_pass "$k" || ! grep -qxF -- "$v" <<<"$allowed"; then
      form_errors[$k]="'$v' isn't one of the choices here"
      continue
    fi
    change_text "$k" "$v"
    form_change "${label[$k]}" "$(name_of "$k/${was[$k]}")" "$(name_of "$k/$v")"
  done

  for k in timeZone locale keyboardLayout keyboardVariant; do
    v=${given[$k]-${was[$k]}}
    [[ $v != "${was[$k]}" ]] || continue
    if [[ ! $v =~ ^(${setting_re[$k]})$ ]]; then
      form_errors[$k]="'$v' doesn't fit; it's something ${like[$k]}"
    elif [[ $k == timeZone && -d /etc/zoneinfo && ! -f /etc/zoneinfo/$v ]]; then
      form_errors[$k]="there's no time zone $v; timedatectl list-timezones has them all"
    else
      change_text "$k" "$v"
      form_change "${label[$k]}" "${was[$k]:-none}" "${v:-none}"
    fi
  done

  for k in extras usePassSshAgent useOpenSnitch useTailscale fingerprint; do
    v=${given[$k]:-${was[$k]}}
    [[ $v != "${was[$k]}" ]] || continue
    if [[ $v != true && $v != false ]]; then
      form_errors[$k]="it's true or false"
      continue
    fi
    change "$k" "$v"
    if [[ $v == true ]]; then form_change "${label[$k]%% (*}" off on; else form_change "${label[$k]%% (*}" on off; fi
  done

  v=${given[passSshVault]-${was[passSshVault]}}
  if [[ -n ${given[passSshVault]+x} && ! $v =~ ^${vault_re}$ ]]; then
    form_errors[passSshVault]="the vault name can't be empty or have quotes, \$, backticks, backslashes or control characters"
  elif [[ $v != "${was[passSshVault]}" ]]; then
    change_text passSshVault "$v"
    form_change "Vault" "${was[passSshVault]}" "$v"
  fi

  if [[ $profile == full && ${was[useControlD]} == true ]]; then
    # only one of them can have the DNS, so a rebuild refuses both
    [[ $dns_was == none ]] || both=1
    dns_was=controld
  fi
  v=${given[dns]:-}
  if [[ -n $v && $v != "$dns_was" && " ${menu_encryptedDns[*]} " != *" $v "* ]] || [[ $v == controld && $profile != full ]]; then
    form_errors[dns]="'$v' isn't one of the choices here"
  elif [[ -n $v ]]; then
    dns_new=$v
    if [[ $v != "$dns_was" || -n $both ]]; then
      if [[ $v == controld ]]; then
        change_text encryptedDns none
        change useControlD true
      else
        change_text encryptedDns "$v"
        # on the small install Control D is ignored, so it's left alone there
        if [[ ${was[useControlD]} == true && ($profile == full || $v != none) ]]; then change useControlD false; fi
      fi
      if [[ $v != "$dns_was" ]]; then
        form_change DNS "$(name_of "encryptedDns/$dns_was")" "$(name_of "encryptedDns/$v")"
      else
        form_change DNS "Control D and $(name_of "encryptedDns/${was[encryptedDns]}")" "Control D only"
      fi
    fi
  fi

  if [[ $dns_new == custom ]]; then
    read -ra list <<<"${given[customDns]-${was[customDns]}}"
    ((${#list[@]})) || form_errors[customDns]="no servers given"
    for v in "${list[@]}"; do
      # the name is what the certificate is checked against, so it can't be left out
      [[ $v =~ ^${custom_dns_re}$ ]] ||
        form_errors[customDns]="$v isn't address#name, such as 194.242.2.2#dns.mullvad.net"
    done
    if [[ "${list[*]}" != "${was[customDns]}" ]]; then
      # shellcheck disable=SC2016 # jq's variable
      change customDns "$(jq -cn '$ARGS.positional' --args -- "${list[@]}")"
      form_change "${label[customDns]}" "${was[customDns]:-none}" "${list[*]}"
    fi
  elif [[ $dns_new == controld && -n ${given[controldId]+x} ]]; then
    given[controldId]=${given[controldId]//[[:space:]]/}
    if [[ -n ${given[controldId]} ]]; then
      if valid_controld_id "${given[controldId]}"; then
        form_change "${label[controldId]}" "$(controld_id_there && echo "the one there is" || echo none)" "a new one"
      else
        form_errors[controldId]="Id must be letters, digits, _ or -"
      fi
    elif [[ $dns_was != controld ]] && ! controld_id_there; then
      form_errors[controldId]="Control D needs your resolver id"
    fi
  fi

  # The TPM key is bound to Secure Boot being on, with this machine's keys; without that, the PIN
  # alone would guard the disk.
  if [[ -n ${given[unlock]:-} ]]; then
    if ! tpm_offered; then
      form_errors[unlock]="it needs a TPM and Secure Boot on"
    else
      case ${given[unlock]} in
        tpm)
          if [[ ${was[tpmUnlock]} != true ]]; then
            tpm_action=enroll
            form_change "${label[unlock]}" "the passphrase" "a TPM PIN; the disk passphrase and the new PIN are asked for next"
          fi
          ;;
        again)
          tpm_action=enroll
          form_change "${label[unlock]}" "a TPM PIN" "enrolled again; the disk passphrase and the new PIN are asked for next"
          ;;
        passphrase)
          if [[ ${was[tpmUnlock]} != false ]]; then
            tpm_action=remove
            form_change "${label[unlock]}" "a TPM PIN" "the passphrase, which is asked for next"
          fi
          ;;
        *) form_errors[unlock]="'${given[unlock]}' isn't one of the choices here" ;;
      esac
    fi
  fi

  v=${given[battery]:-${was[batteryChargeLimit]:-100}}
  if [[ $v != "${was[batteryChargeLimit]:-100}" ]]; then
    case $v in
      100) change batteryChargeLimit null ;;
      80 | 60) change batteryChargeLimit "$v" ;;
      *) form_errors[battery]="'$v' isn't one of the choices here" ;;
    esac
    form_change "${label[battery]}" "to ${was[batteryChargeLimit]:-100}%" "to $v%"
  fi
}

case ${1:-} in
  --form)
    questions
    exit 0
    ;;
  --check)
    read_answers "$(cat)"
    weigh
    form_result
    exit 0
    ;;
esac

answers=$(ask_screen form)
[[ -n $answers ]] || exit 0
[[ $(settings_now) == "$settings_were" ]] ||
  die "$SETTINGS was changed while the questions were open, so nothing was saved. Run ephemeral setup again"
read_answers "$answers"
weigh
form_accept

controld_id=
[[ $dns_new != controld ]] || controld_id=${given[controldId]:-}
[[ -z $tpm_action ]] || luks=$(luks_device)

# The id first, then the disk, then the settings: an id that's written but not in use does nothing,
# and a disk that isn't changed leaves the settings as they were.
if [[ -n $controld_id ]]; then
  write_root_file "$controld_id_file" "$controld_id" ||
    die "couldn't write $controld_id_file, so nothing else was changed"
  echo "Wrote $controld_id_file"
fi

# for whatever stops it between changing the disk and saving that in the settings
tpm_unsaved() {
  if [[ $tpm_action == enroll ]]; then
    echo "The TPM PIN is enrolled on the disk, but $SETTINGS doesn't have it. Run ephemeral setup and pick the TPM PIN again." >&2
  else
    echo "The TPM slot is gone from the disk, but $SETTINGS still has it. Run ephemeral setup and pick the passphrase again." >&2
  fi
}
if [[ -n $tpm_action ]]; then
  if [[ $tpm_action == enroll ]]; then
    echo "systemd-cryptenroll asks for the disk passphrase, then the new PIN twice."
    tpm_enroll "$luks" || die "the TPM wasn't enrolled; nothing changed${controld_id:+ but $controld_id_file}"
    [[ ${was[tpmUnlock]} == true ]] || change tpmUnlock true
  else
    echo "systemd-cryptenroll asks for the disk passphrase to remove the TPM slot."
    tpm_remove "$luks" || die "the TPM slot wasn't removed; nothing changed${controld_id:+ but $controld_id_file}"
    change tpmUnlock false
  fi
  # enrolled again, it's in the settings already
  if [[ $(jq 'has("tpmUnlock")' <<<"$new") == true ]]; then trap tpm_unsaved EXIT; fi
fi

if [[ $new == '{}' ]]; then
  [[ -n $controld_id ]] || echo "Nothing to change in $SETTINGS."
else
  [[ -w $SETTINGS ]] || die "$SETTINGS is not writable"
  lock_flake "$flake"
  # the disk's passphrase can take a while to be typed
  [[ $(settings_now) == "$settings_were" ]] ||
    die "$SETTINGS was changed meanwhile, so the settings weren't saved"
  # shellcheck disable=SC2016 # jq's variable
  jq_edit_locked "$SETTINGS" --argjson new "$new" '. + $new
    | if ($new | has("batteryChargeLimit")) and .batteryChargeLimit == null then del(.batteryChargeLimit) else . end'
  unlock_flake
  echo "Saved $SETTINGS"
fi
trap - EXIT
if [[ -n $controld_id ]] && controld_running; then
  restart_controld
  echo "The new resolver id is in use now."
fi
echo

if [[ ${given[action]:-} != rebuild ]]; then
  echo "Rebuild later with: ephemeral update"
  exit 0
fi
ephemeral-update

on() { [[ ${given[$1]:-${was[$1]}} == true ]]; }
profile=${given[profile]:-${was[profile]}}
echo
echo "Next:"
echo "- Log out and back in, so the desktop picks up the new setup."
if [[ $profile == full ]]; then
  echo "- Run ephemeral apps to pick extra apps."
  if on usePassSshAgent; then
    echo "- Run pass-cli login if you haven't, then log out and back in once more."
  fi
  if [[ $dns_new == controld || -n $pass_controld ]] && ! controld_id_there; then
    echo "- Run ephemeral dns to enter your Control D resolver id."
  fi
fi
if on fingerprint; then
  echo "- Run fprintd-enroll to add a finger, if you haven't."
fi
if on useTailscale; then
  echo "- Run sudo tailscale up to join your network, if you haven't."
fi
if [[ $tpm_action == enroll ]]; then
  echo "- At the next boot the disk asks for the TPM PIN. A wrong one is asked for again until the TPM stops taking guesses; then it asks for the passphrase."
  echo "- Keep the passphrase: a firmware update can make the boot ask for it. For a recovery key to write down, see /etc/ephemeral/docs/security.md."
elif [[ $tpm_action == remove ]]; then
  echo "- From the next boot the disk asks for the passphrase again."
fi
