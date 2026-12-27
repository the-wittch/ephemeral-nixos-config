#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
ephemeral snapshot restore <path>
Bring back a file or folder in your home folder, or anywhere on /persist, as it was in one of
the hourly snapshots. You pick the snapshot. What's there now is moved aside first, to
<path>.before-restore-<time>, so the restore can be undone.
USAGE
}

case ${1:-} in
  -h | --help)
    usage
    exit 0
    ;;
  "" | -*) usage_error ;;
esac
(($# == 1)) || usage_error
require_tty

snapshots=/persist/.snapshots
target=$(realpath -m -- "$1")
# /home is kept as /persist/home, which is where the snapshots have it
case $target in
  "$snapshots" | "$snapshots"/*) die "that's the snapshots themselves" ;;
  /persist/?*) rel=${target#/persist/} ;;
  /home/?*) rel=home/${target#/home/} ;;
  *) die "$target isn't in /home or on /persist. For another kept path, give where it's kept, such as /persist/var/lib/bluetooth" ;;
esac

# the snapshots that have it, newest first, as "<number>  <date>"
found=()
while read -r n; do
  sudo test -e "$snapshots/$n/snapshot/$rel" || continue
  # snapper writes the date in UTC
  when=$(sudo sed -n 's:.*<date>\(.*\)</date>.*:\1:p' "$snapshots/$n/info.xml" 2>/dev/null || true)
  if [[ -n $when ]]; then
    when=$(date -d "$when UTC" '+%a %F %H:%M' 2>/dev/null || echo "$when")
  else
    when="(no date)"
  fi
  found+=("$n  $when")
done < <(sudo find "$snapshots" -mindepth 1 -maxdepth 1 -name '[0-9]*' -printf '%f\n' | sort -rn)
((${#found[@]})) || die "no snapshot has $target; they go back 4 weeks"

choice=$(printf '%s\n' "${found[@]}" | gum choose --header "Bring back $target as it was in which snapshot?") || exit 0
n=${choice%% *}
aside="/persist/$rel.before-restore-$(date +%Y%m%d-%H%M%S)"
partial=$aside.partial
# as you know the path: your home folder through /home
shown=$aside
[[ $rel == home/* ]] && shown=/${aside#/persist/}
there() { sudo test -e "$1" || sudo test -L "$1"; }
if sudo mountpoint -q "/persist/$rel" || { [[ $rel == home/* ]] && sudo mountpoint -q "/$rel"; }; then
  die "something is mounted at $target, so it can't be moved aside; unmount that first"
fi
if there "$aside" || there "$partial"; then die "$shown is already there; try again in a second"; fi
sudo test -d "$(dirname "/persist/$rel")" ||
  die "the folder it was in, $(dirname "$target"), is gone too; restore that instead"

echo "This puts back $target as it was in snapshot $n (${choice#*  })."
if there "/persist/$rel"; then
  echo "What's there now is moved to $shown, not deleted."
fi
ask "Restore it?" || exit 0

# a kept system folder is mounted where it's used, and the mount follows the folder that's moved
mounted=
[[ $rel == home/* ]] || ! findmnt "/$rel" >/dev/null 2>&1 || mounted=1
# Copied under another name first, so what's there now is only moved once the copy is complete. -a
# keeps the owner and permissions it had, so a file in your home folder is still yours.
moved=
put_back() {
  if [[ -n $moved ]] && there "$aside" && ! there "/persist/$rel"; then
    sudo mv -T -- "$aside" "/persist/$rel" ||
      echo "What was there is at $shown; move it back with: sudo mv -T $(printf %q "$shown") $(printf %q "$target")" >&2
  fi
  sudo rm -rf -- "$partial"
}
trap put_back EXIT
trap 'exit 130' INT TERM HUP
sudo cp -a -- "$snapshots/$n/snapshot/$rel" "$partial" ||
  die "it couldn't be copied out of the snapshot, so nothing was changed"
if there "/persist/$rel"; then
  moved=1
  sudo mv -T -- "/persist/$rel" "$aside" || die "$target couldn't be moved aside, so nothing was changed"
fi
sudo mv -T -- "$partial" "/persist/$rel" || die "the copy couldn't be put in place of $target"
trap - EXIT INT TERM HUP
echo "Restored $target from snapshot $n."
if [[ -n $mounted ]]; then
  echo "The system keeps using the old one until you reboot. Do that now, and don't delete $shown before."
fi
