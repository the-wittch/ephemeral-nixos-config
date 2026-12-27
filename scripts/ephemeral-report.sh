#!/usr/bin/env bash

# shellcheck disable=SC2154 # pass_keys comes from the prelude
set -euo pipefail

usage() {
  echo "ephemeral report: system details for a bug report. Leaves out user and host names, and lists only the settings that help with a bug; read it before posting."
}

case ${1:-} in
  -h | --help)
    usage
    exit 0
    ;;
  "") ;;
  *) usage_error ;;
esac

flake=$(flake_dir)
settings=$flake/settings.json
user=$(id -un)
host=$(</proc/sys/kernel/hostname)

# Everything goes through this, so no line has the user or host name in it, nor what's easy to tell
# apart in a log: a Control D id, a drive's serial number, a MAC address. nixos is the default host
# name, so it says nothing, and it's in many paths.
scrub() {
  local -a names=(-e "s/\\<$user\\>/<user>/g")
  [[ $host == nixos ]] || names+=(-e "s/\\<$host\\>/<host>/g")
  sed -E -e 's/[0-9A-Za-z_-]+\.dns\.controld\.com/<id>.dns.controld.com/g' \
    -e 's#(by-id/[a-z0-9]+)-[^[:space:]"]+#\1-<serial>#g' \
    -e 's/\<([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\>/<mac>/g' "${names[@]}"
}

# for a file that can't be read as JSON, which is what the report may be about
unreadable() { echo "- $1: can't be read as JSON"; }

report() {
  echo "## ephemeral report"
  echo
  echo "User and host names are left out, and only the settings that help with a bug are listed. The logs can still have network addresses, server names and file names in them, so read it before posting."
  echo
  echo "- NixOS: $(nixos-version 2>/dev/null || echo unknown)"
  echo "- kernel: $(uname -r)"
  echo "- config release this system was built from: $(cat /etc/ephemeral/release 2>/dev/null || echo "before v4.1.0")"
  if [[ -f $flake/flake.lock ]]; then
    jq -r '
      .nodes as $n
      | ($n.root.inputs.ephemeral // empty) as $e
      | $n[$e].original.ref // $n[$e].locked.rev // "unknown"
      | "- pinned in the flake: \(.)"
    ' "$flake/flake.lock" || unreadable flake.lock
  fi
  if [[ -f $settings ]]; then
    # only what helps with a bug, by name, so a setting added later stays out until it's listed;
    # SSH keys and DNS servers only as a count, since they can identify a person
    jq -r '
      to_entries
      | map(
          if .key == "sshKeys" or .key == "customDns" then .value |= "\(length) given"
          elif .key | IN("desktop", "profile", "nvidia", "extras", "laptop", "fingerprint",
            "secureBoot", "tpmUnlock", "encryptedDns", "useControlD", "useTailscale", "server",
            "useOpenSnitch", "flatpakUpdates", "usePassSettings", "usePassSshAgent", "locale",
            "keyboardLayout", "keyboardVariant", "diskDevice", "swapSize") then .
          else empty end)
      | map("  - \(.key): \(.value)")
      | "- settings:\n" + join("\n")
    ' "$settings" || unreadable settings.json
  fi
  local running next
  running=$(cat "${EPHEMERAL_ROOT:-}/etc/ephemeral/desktop" 2>/dev/null) || running=unknown
  next=$(setting desktop 2>/dev/null) || next=
  if [[ -z $next || $next == "$running" ]]; then
    echo "- desktop running: $running"
  else
    echo "- desktop running: $running; $next after the next rebuild"
  fi
  # which ones, not what they are
  if [[ -f $flake/settings.from-pass.json && $(setting usePassSettings 2>/dev/null) == true ]]; then
    jq -r '"- settings that come from Proton Pass: " + ([keys[] | select(IN($ARGS.positional[]))] | join(", "))' \
      "$flake/settings.from-pass.json" --args "${pass_keys[@]}" useControlD || unreadable settings.from-pass.json
  fi
  if [[ -f $flake/apps.json ]]; then
    jq -r '"- apps: " + join(", ")' "$flake/apps.json" || unreadable apps.json
  fi
  echo "- session: ${XDG_CURRENT_DESKTOP:-none} on ${XDG_SESSION_TYPE:-unknown}"
  echo "- GPU: $(lspci 2>/dev/null | grep -iE 'vga|3d|display' | cut -d: -f3- | paste -sd ';' | sed 's/^ *//' || echo unknown)"

  if command -v ephemeral-doctor >/dev/null; then
    echo
    echo "### ephemeral doctor"
    echo
    echo '```'
    ephemeral-doctor 2>&1 || true
    echo '```'
  fi

  echo
  echo "### systems to go back to"
  echo
  echo '```'
  for link in /nix/var/nix/profiles/system-*-link; do
    [[ -e $link ]] || continue
    n=${link##*/system-}
    printf '%-4s %s  %s\n' "${n%-link}" "$(date -r "$link" +%F)" "$(cat "$link/etc/ephemeral/release" 2>/dev/null || echo "before v4.1.0")"
  done | sort -n | tail -n 6 || true
  echo '```'

  local failed unit none=none
  failed=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{ print $1 }') || none="systemctl gave no answer"
  echo
  echo "### failed services"
  echo
  if [[ -z $failed ]]; then
    echo "$none"
  fi
  for unit in $failed; do
    echo "#### $unit"
    echo
    echo '```'
    journalctl -b -u "$unit" -n 15 --no-pager -o short-monotonic 2>/dev/null || echo "(no log readable as this user)"
    echo '```'
  done
  echo
  echo "### errors this boot (last 30)"
  echo
  echo '```'
  journalctl -b -p err --no-pager -o short-monotonic 2>/dev/null | tail -n 30 || true
  echo '```'
}

report | scrub
