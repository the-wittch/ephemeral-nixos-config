#!/usr/bin/env bash

set -euo pipefail

flake=$(flake_dir)
installed=${EPHEMERAL_INSTALLED_DIR:-/persist/etc/nixos-install}
repo=$(release_repo)

usage() {
  cat <<'USAGE'
ephemeral update [--now] [--check | --previous | --as-installed | --list | --notify] [-- NH-OPTION...]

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
  --              what follows goes to nh, such as -- --print-build-logs
USAGE
}

mode=switch
switch_now=0
nh_args=()
while (($#)); do
  case $1 in
    -h | --help)
      usage
      exit 0
      ;;
    --now) switch_now=1 ;;
    --check | --previous | --as-installed | --list | --notify)
      [[ $mode == switch ]] || usage_error
      mode=${1#--}
      ;;
    --)
      nh_args+=("${@:2}")
      break
      ;;
    -*)
      # nh's own options, as in --check --print-build-logs
      [[ $mode == check || $mode == as-installed ]] || usage_error
      nh_args+=("$@")
      break
      ;;
    *) usage_error ;;
  esac
  shift
done
case $mode in
  check | list | notify) ((! switch_now)) || usage_error ;;
esac

# asked on a terminal only, so a script that calls this goes on as before
ask_first() { [[ ! -t 0 ]] || ask "$1" || exit 0; }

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
    ask_first "Go back to system $n, config $(cat "$target/etc/ephemeral/release" 2>/dev/null || echo "from before v4.1.0")?"
    if needs_reboot "${EPHEMERAL_ROOT:-}/run/current-system" "$target" && ((! switch_now)); then
      # nh os rollback switches live, which needs_reboot says would go wrong
      current=$(readlink "${EPHEMERAL_ROOT:-}/nix/var/nix/profiles/system")
      current=${current//[^0-9]/}
      sudo nix-env --profile /nix/var/nix/profiles/system --switch-generation "$n"
      if ! sudo "$target/bin/switch-to-configuration" boot; then
        # or the next --previous would go back one more
        sudo nix-env --profile /nix/var/nix/profiles/system --switch-generation "$current" || true
        die "the boot menu couldn't be changed, so system $current still starts at the next boot. Or pick system $n in the boot menu"
      fi
      # shellcheck disable=SC2154 # set by needs_reboot
      echo "System $n starts at the next boot, since going back to it ${reboot_reason#it }. Reboot to go back to it."
    else
      nh os rollback
      echo "Back on the system from before the last rebuild, config $(cat /etc/ephemeral/release 2>/dev/null || echo "from before v4.1.0")."
    fi
    echo "The next ephemeral update builds /persist/etc/nixos again; fix what broke there first."
    exit 0
    ;;
  as-installed)
    [[ -f $installed/flake.nix ]] || die "there's no copy of the installed system in $installed; it's kept by installs from v3.0.0 on"
    ask_first "Rebuild this machine as it was installed? Your files and $flake stay as they are."
    FLAKE_DIR=$installed make_initrd_ssh_key
    echo "Rebuilding the system as it was installed."
    rebuild_system "path:$installed" "${nh_args[@]}"
    echo "To go back to your own config: ephemeral update"
    exit 0
    ;;
esac

# While it moves to a newer release, the flake.nix and flake.lock from before and the ones it put
# in place are here, with the systems from before. Outside the flake, where a rebuild would copy it.
state=${XDG_STATE_HOME:-$HOME/.local/state}/ephemeral
moving=$state/moving

# <folder>: whether the flake has the pair in it
same_as() { cmp -s "$flake/flake.nix" "$1/flake.nix" && cmp -s "$flake/flake.lock" "$1/flake.lock"; }

put_pair() {
  local f
  for f in flake.lock flake.nix; do
    write_flake_file "$flake/$f" "$(stat -c %a "$flake/$f")" <"$1/$f"
  done
}

# back to the pair from before, unless one of them was edited since
put_back() {
  local f kept
  for f in flake.nix flake.lock; do
    cmp -s "$flake/$f" "$moving/new/$f" || cmp -s "$flake/$f" "$moving/old/$f" || {
      kept=$moving-$(date +%s)
      mv -T "$moving" "$kept"
      echo "The move to a newer release failed, but $flake/$f was edited meanwhile, so it's as you left it." \
        "The flake.nix and flake.lock from before are in $kept/old." >&2
      return 1
    }
  done
  put_pair "$moving/old"
  rm -rf "$moving"
}

# A move that was cut off, by a power cut or a kill. Only one that hadn't set the next boot's system.
finish_move() {
  local lock
  [[ -d $moving ]] || return 0
  exec {lock}<"$moving"
  flock -n "$lock" || die "another ephemeral update is moving to a newer release; try again when it's done"
  if [[ $(system_now | tail -n 1) != "$(tail -n 1 "$moving/before")" ]]; then
    rm -rf "$moving"
  elif put_back; then
    echo "The last move to a newer release was cut off, so the flake is back on the one before."
  fi
  exec {lock}<&-
}

# the running system and the one the next boot starts
system_now() {
  readlink -f "${EPHEMERAL_ROOT:-}/run/current-system" "${EPHEMERAL_ROOT:-}/nix/var/nix/profiles/system" || true
}

flake=$(require_flake)
finish_move
refuse_secret_files "$flake"

if [[ $mode == check ]]; then
  echo "Building $flake without switching to it."
  nh os build "path:$flake" --hostname nixos "${nh_args[@]}"
  echo "It builds. Run ephemeral update to switch to it."
  exit 0
fi

if flake_needs_owner "$flake" &&
  ask "$flake belongs to root. Make it yours, so it can be updated and edited?"; then
  sudo chown -R "$USER": "$flake"
fi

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

# Called on exit: a move that fails puts the flake back on the release the machine still runs, or it
# would say it's on the newest one. Not once the next boot starts the new system: then only something
# after it failed. A live switch that fails halfway runs the new one, but it's gone after a reboot,
# and --previous would go back one too many.
undo_move() {
  local before now
  before=$(<"$moving/before") now=$(system_now)
  if [[ ${now##*$'\n'} != "${before##*$'\n'}" ]]; then
    rm -rf "$moving"
    echo "$latest is installed, but something failed while switching to it; see above. To go back: ephemeral update --previous" >&2
  elif put_back; then
    if [[ $now != "$before" ]]; then
      echo "Something failed while switching to $latest; see above. It runs until you reboot, and the next boot starts $pinned again. To try again after that: ephemeral update" >&2
    else
      echo "The move to $latest failed, so this machine stays on $pinned. To try again: ephemeral update" >&2
    fi
  fi
}

pinned=$(pinned_release "$flake")
latest=
# offline, or GitHub slow to answer: latest is empty, and the release already pinned is rebuilt
if [[ -n $pinned && -t 0 ]]; then
  latest=$(latest_release)
  [[ -n $latest ]] || echo "Couldn't reach GitHub to look for a newer release; rebuilding $pinned."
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
    # in a copy, so the flake keeps a release and a lock that belong together whatever happens here
    copy=$(mktemp -d)
    trap 'rm -rf "$copy" "$moving.new"' EXIT
    find "$flake" -mindepth 1 -maxdepth 1 ! -name .git -exec cp -a -t "$copy" {} +
    mkdir -p "$state" && rm -rf "$moving.new" && mkdir "$moving.new" "$moving.new"/{old,new}
    cp "$copy"/flake.{nix,lock} "$moving.new/old"
    sed -i "s#\"github:$repo/$pinned\"#\"github:$repo/$latest\"#" "$copy/flake.nix"
    nix flake update ephemeral --flake "path:$copy" ||
      die "$latest couldn't be locked, so nothing was changed and this machine stays on $pinned. To try again: ephemeral update"
    cp "$copy"/flake.{nix,lock} "$moving.new/new"
    system_now >"$moving.new/before"
    lock_flake "$flake"
    same_as "$moving.new/old" || die "the flake.nix or flake.lock in $flake changed meanwhile, so nothing was done. Run ephemeral update again"
    exec {move_lock}<"$moving.new"
    flock -n "$move_lock"
    sync -f "$moving.new"
    mv -T "$moving.new" "$moving"
    trap 'rm -rf "$copy"; undo_move' EXIT
    put_pair "$moving/new"
    unlock_flake
  fi
fi

make_initrd_ssh_key
rebuild_system "path:${flake}" "${nh_args[@]}"
trap - EXIT
if [[ -n ${copy:-} ]]; then
  rm -rf "$copy" "$moving"
  exec {move_lock}<&-
fi
echo "If something's wrong now: ephemeral update --previous, or pick the previous entry in the boot menu."

asked=${XDG_STATE_HOME:-$HOME/.local/state}/ephemeral/apps-asked
if [[ -t 0 && ! -e $flake/apps.json && ! -e $asked ]] && command -v ephemeral-apps >/dev/null; then
  mkdir -p "$(dirname "$asked")"
  touch "$asked"
  if ask "Pick apps now? You can run ephemeral apps any time."; then
    exec ephemeral-apps
  fi
fi
