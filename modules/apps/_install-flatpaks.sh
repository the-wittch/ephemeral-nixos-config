# shellcheck shell=bash
# Installs the Flatpaks picked with ephemeral-apps, and uninstalls the ones it installed itself that
# aren't picked any more. $1 is Flathub's repo file, the rest are the ids wanted.
set -euo pipefail

state=${XDG_STATE_HOME:-$HOME/.local/state}/ephemeral
# what this has installed and not removed yet. An app that was there before it was picked isn't in
# it, so unticking that one leaves it installed.
installed=$state/flatpaks-installed
mkdir -p "$state"
# Up to 6.10.5 the list was of everything picked, installed by this or not. Nothing in it says which,
# so those apps count as the user's own.
rm -f "$state/flatpaks"
repo=$1
shift

declare -A ours=()
if [[ -f $installed ]]; then
  while read -r id; do
    [[ -z $id ]] || ours[$id]=1
  done <"$installed"
fi
# after each change, so being stopped halfway loses nothing
save() {
  : >"$installed.new"
  ((${#ours[@]} == 0)) || printf '%s\n' "${!ours[@]}" | sort >"$installed.new"
  mv "$installed.new" "$installed"
}
there() { flatpak info --user "$1" >/dev/null 2>&1; }

flatpak remote-add --user --if-not-exists flathub "$repo"
status=0
for id in "$@"; do
  ! there "$id" || continue
  if flatpak install --user --noninteractive flathub "$id"; then
    ours[$id]=1
    save
  else
    echo "could not install $id now; it's tried again at the next login" >&2
    status=1
  fi
done
for id in "${!ours[@]}"; do
  [[ " $* " != *" $id "* ]] || continue
  if there "$id" && ! flatpak uninstall --user --noninteractive "$id"; then
    echo "could not uninstall $id now; it's tried again at the next login" >&2
    status=1
    continue
  fi
  unset "ours[$id]"
  save
done
# so ephemeral-doctor lists it as a failed service
exit "$status"
