#!/usr/bin/env bash

set -euo pipefail

flake=$(flake_dir)
installed=${EPHEMERAL_INSTALLED_DIR:-/persist/etc/nixos-install}
repo=$(release_repo)

usage() {
  cat <<'USAGE'
ephemeral-update [--now] [--check | --previous | --as-installed | --list | --notify]

With no option: offer a newer release if there is one, then rebuild from
/persist/etc/nixos and switch to it.

  --check         build it without switching, to see whether a change works
  --previous      go back to the system before the last rebuild
  --as-installed  rebuild the system as it was installed; your files stay
  --list          the systems you can go back to, with their dates and releases
  --notify        show a desktop notification when a newer release is out, once per release;
                  a daily timer runs it
  --now           switch straight away even when it would wait for the next boot, such as
                  after a nixpkgs update on a desktop; apps that are open may crash
USAGE
}

mode=switch
switch_now=0
if [[ ${1:-} == --now ]]; then
  switch_now=1
  shift
fi
case ${1:-} in
  -h | --help)
    usage
    exit 0
    ;;
  --check) mode=check ;;
  --previous) mode=previous ;;
  --as-installed) mode=installed ;;
  --list) mode=list ;;
  --notify) mode=notify ;;
  -*) usage_error ;;
esac
[[ $mode == switch ]] || shift

case $mode in
  notify)
    pinned=$(pinned_release "$flake")
    latest=$(latest_release)
    if [[ -z $pinned || -z $latest ]] || ! is_newer "$latest" "$pinned"; then
      exit 0
    fi
    told=${XDG_STATE_HOME:-$HOME/.local/state}/ephemeral/release-notified
    [[ $(cat "$told" 2>/dev/null) != "$latest" ]] || exit 0
    notify-send --app-name="Ephemeral Nix" --icon=ephemeral "Ephemeral $latest is out" \
      "This machine is on $pinned. Run ephemeral update to see what changed and install it."
    mkdir -p "${told%/*}" && printf '%s\n' "$latest" >"$told"
    exit 0
    ;;
  list)
    nh os info
    echo
    echo "Config release of each:"
    for link in /nix/var/nix/profiles/system-*-link; do
      [[ -e $link ]] || continue
      n=${link##*/system-}
      printf '  %-4s %s\n' "${n%-link}" "$(cat "$link/etc/ephemeral/release" 2>/dev/null || echo "before v4.1.0")"
    done | sort -n
    exit 0
    ;;
  previous)
    n=$(previous_generation) || die "there's no earlier system to go back to"
    target=${EPHEMERAL_ROOT:-}/nix/var/nix/profiles/system-$n-link
    if needs_reboot "${EPHEMERAL_ROOT:-}/run/current-system" "$target" && ((! switch_now)); then
      # nh os rollback switches live, which needs_reboot says would go wrong
      sudo nix-env --profile /nix/var/nix/profiles/system --switch-generation "$n"
      sudo "$target/bin/switch-to-configuration" boot
      # shellcheck disable=SC2154 # set by needs_reboot
      echo "System $n starts at the next boot, since going back to it ${reboot_reason#it }. Reboot to go back to it."
    else
      nh os rollback
      echo "Back on the system from before the last rebuild, config $(cat /etc/ephemeral/release 2>/dev/null || echo "from before v4.1.0")."
    fi
    echo "The next ephemeral-update builds /persist/etc/nixos again; fix what broke there first."
    exit 0
    ;;
  installed)
    [[ -f $installed/flake.nix ]] || die "there's no copy of the installed system in $installed; it's kept by installs from v3.0.0 on"
    FLAKE_DIR=$installed make_initrd_ssh_key
    echo "Rebuilding the system as it was installed. Your files and $flake stay as they are."
    rebuild_system "path:$installed" "$@"
    echo "To go back to your own config: ephemeral-update"
    exit 0
    ;;
esac

flake=$(require_flake)
refuse_secret_files "$flake"

if [[ $mode == check ]]; then
  echo "Building $flake without switching to it."
  nh os build "path:$flake" --hostname nixos "$@"
  echo "It builds. Run ephemeral-update to switch to it."
  exit 0
fi

if flake_needs_owner "$flake" &&
  ask "$flake belongs to root. Make it yours, so it can be updated and edited?"; then
  sudo chown -R "$USER": "$flake"
fi

as_owner() {
  if [[ -w $flake/flake.nix && -w $flake/flake.lock ]]; then
    "$@"
  else
    sudo env PATH="$PATH" "$@"
  fi
}

# the CHANGELOG.md entries newer than $1, up to $2, for showing before moving. HISTORY.md
# follows it, with the releases before 6.0.0, for a machine that's further behind; a release
# without one has nothing there.
changes_between() {
  local file
  for file in CHANGELOG.md HISTORY.md; do
    curl -fsS --max-time 5 "https://raw.githubusercontent.com/$repo/$2/$file" 2>/dev/null || true
  done |
    awk -v stop="## ${1#v}" '/^# / { on = 0; next } /^## [0-9]/ { if ($0 == stop) exit; on = 1 } on' || true
}

# the running system and the one the next boot starts
system_now() {
  readlink -f "${EPHEMERAL_ROOT:-}/run/current-system" "${EPHEMERAL_ROOT:-}/nix/var/nix/profiles/system" || true
}

# A move that fails puts the flake back on the release the machine still runs, or it would say it's
# on the newest one. Not once the new system is in: then only something after it failed.
undo_move() {
  if [[ $(system_now) == "$before" ]]; then
    write_flake_file "$flake/flake.nix" "$(stat -c %a "$flake/flake.nix")" <"$saved/flake.nix"
    write_flake_file "$flake/flake.lock" "$(stat -c %a "$flake/flake.lock")" <"$saved/flake.lock"
    echo "The move to $latest failed, so this machine stays on $pinned. To try again: ephemeral-update" >&2
  else
    echo "$latest is installed, but something failed while switching to it; see above. To go back: ephemeral-update --previous" >&2
  fi
  rm -rf "$saved"
}

pinned=$(pinned_release "$flake")
latest=
# offline, or GitHub slow to answer: latest is empty, and the release already pinned is rebuilt
if [[ -n $pinned && -t 0 ]]; then
  latest=$(latest_release)
fi

if is_newer "$latest" "$pinned"; then
  echo "$latest is out; this machine is on $pinned. What changed since:"
  echo
  changes=$(changes_between "$pinned" "$latest")
  if [[ -n $changes ]]; then
    printf '%s\n' "$changes" | sed 's/^/  /'
  else
    echo "  https://github.com/$repo/blob/main/CHANGELOG.md"
  fi
  echo
  question="Move to $latest?"
  if [[ ${latest%%.*} != "${pinned%%.*}" ]]; then
    echo "It's a new major version. Its Breaking section above says what you may have to change first."
    question="Move to $latest, a new major version?"
  fi
  if ask "$question"; then
    before=$(system_now)
    saved=$(mktemp -d)
    cp "$flake/flake.nix" "$flake/flake.lock" "$saved"
    trap undo_move EXIT
    as_owner sed -i "s#\"github:$repo/$pinned\"#\"github:$repo/$latest\"#" "$flake/flake.nix"
    as_owner nix flake update ephemeral --flake "path:$flake"
  fi
fi

make_initrd_ssh_key
rebuild_system "path:${flake}" "$@"
trap - EXIT
[[ -z ${saved:-} ]] || rm -rf "$saved"
echo "If something's wrong now: ephemeral-update --previous, or pick the previous entry in the boot menu."

asked=${XDG_STATE_HOME:-$HOME/.local/state}/ephemeral/apps-asked
if [[ -t 0 && ! -e $flake/apps.json && ! -e $asked ]] && command -v ephemeral-apps >/dev/null; then
  mkdir -p "$(dirname "$asked")"
  touch "$asked"
  if ask "Pick apps now? You can run ephemeral-apps any time."; then
    exec ephemeral-apps
  fi
fi
