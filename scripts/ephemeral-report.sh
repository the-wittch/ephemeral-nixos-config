#!/usr/bin/env bash

set -euo pipefail

usage() {
  echo "ephemeral-report: system details for a bug report. Leaves out user and host names, and lists only the settings that help with a bug; read it before posting."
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

# everything goes through this, so no line has the user or host name in it
scrub() { sed -e "s/\\<$host\\>/<host>/g" -e "s/\\<$user\\>/<user>/g"; }

report() {
  echo "## ephemeral-report"
  echo
  echo "User and host names are left out, and only the settings that help with a bug are listed. Read it before posting anyway."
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
    ' "$flake/flake.lock"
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
    ' "$settings"
  fi
  if [[ -f $flake/apps.json ]]; then
    echo "- apps: $(jq -r 'join(", ")' "$flake/apps.json")"
  fi
  echo "- session: ${XDG_CURRENT_DESKTOP:-none} on ${XDG_SESSION_TYPE:-unknown}"
  echo "- GPU: $(lspci 2>/dev/null | grep -iE 'vga|3d|display' | cut -d: -f3- | paste -sd ';' | sed 's/^ *//' || echo unknown)"

  if command -v ephemeral-doctor >/dev/null; then
    echo
    echo "### ephemeral-doctor"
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
  done | sort -n | tail -n 6
  echo '```'

  local failed unit
  failed=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{ print $1 }')
  echo
  echo "### failed services"
  echo
  if [[ -z $failed ]]; then
    echo "none"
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
