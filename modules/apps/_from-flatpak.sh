# shellcheck shell=bash
# Copies an app's settings and data from where its Flatpak kept them to where the native app looks,
# once per app, for apps that moved from Flathub to nixpkgs. $1 lists "<flathub id> <path>" lines,
# paths as the catalog's fromFlatpak.paths. Nothing that's already there is overwritten, and the
# Flatpak's copy is left in ~/.var/app.
set -euo pipefail

state=${XDG_STATE_HOME:-$HOME/.local/state}/ephemeral/from-flatpak
mkdir -p "$state"

target() {
  case $1 in
    config/*) echo "${XDG_CONFIG_HOME:-$HOME/.config}/${1#config/}" ;;
    data/*) echo "${XDG_DATA_HOME:-$HOME/.local/share}/${1#data/}" ;;
    .*) echo "$HOME/$1" ;;
  esac
}

# profiles.ini ties the profile to the Flatpak's install, so native Thunderbird, a different install,
# would make a new empty one. Without the tie, the profile marked Default=1 is the one it takes.
thunderbird_profile() {
  local dir=$1 ini=$1/profiles.ini
  [[ -f $ini ]] || return 0
  awk '
    FNR == NR {
      if (/^\[Install/) inst = 1; else if (/^\[/) inst = 0
      if (inst && !want && sub(/^Default=/, "")) want = $0
      next
    }
    /^\[/ { drop = /^\[Install/; profile = /^\[Profile/; if (!drop) print; next }
    drop { next }
    profile && /^Default=/ { next }
    { print }
    profile && want != "" && $0 == "Path=" want { print "Default=1" }
  ' "$ini" "$ini" >"$ini.new"
  mv "$ini.new" "$ini"
  rm -f "$dir/installs.ini"
}

declare -A done_ids=()
status=0
while read -r id path; do
  [[ -n $id ]] || continue
  [[ -e $state/$id ]] && continue
  src=$HOME/.var/app/$id/$path
  dst=$(target "$path")
  [[ -e $src ]] || continue
  if [[ ! -e $dst ]]; then
    mkdir -p "$(dirname "$dst")"
    # under another name until it's complete, or a copy that was cut off would look like data the
    # native app already had
    rm -rf "$dst.partial"
    if cp -a --reflink=auto "$src" "$dst.partial"; then
      [[ $path != .thunderbird ]] || thunderbird_profile "$dst.partial"
      mv -T "$dst.partial" "$dst"
      echo "copied ~/.var/app/$id/$path to $dst"
    else
      echo "couldn't copy ~/.var/app/$id/$path; it's tried again at the next login" >&2
      done_ids[$id]=failed
      status=1
    fi
  elif [[ -d $src && -d $dst ]]; then
    # what's already there wins; only what's missing is added
    if cp -a --reflink=auto --update=none "$src/." "$dst/"; then
      echo "added what was missing in $dst from ~/.var/app/$id/$path"
    else
      done_ids[$id]=failed
      status=1
    fi
  else
    echo "left ~/.var/app/$id/$path, since $dst is already there"
  fi
  [[ ${done_ids[$id]:-} == failed ]] || done_ids[$id]=ok
done <"$1"

# an app is done once all its paths are, so a failed copy is tried again rather than forgotten
while read -r id _; do
  [[ -n $id && ${done_ids[$id]:-ok} == ok ]] && touch "$state/$id"
done <"$1"
exit "$status"
