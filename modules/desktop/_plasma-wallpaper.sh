# shellcheck shell=bash
# Makes Plasma's colours from the desktop's picture. plasma-home.nix sets SCHEMES, the folder they go
# in, MATUGEN_CONFIG, and DEFAULT_WALLPAPER, which Plasma shows until one is picked.

config=${XDG_CONFIG_HOME:-$HOME/.config}
state=${XDG_STATE_HOME:-$HOME/.local/state}/ephemeral/plasma-wallpaper

# The picture Plasma's own files say the desktop shows. With several, it's the one on the
# lowest-numbered screen in the current activity, then on any other; the lowest containment number
# settles a tie. Panels and the lock screen have an Image too, and so can other sections. Prints
# "picture" and its value, which is empty until one's picked, "other" when the desktops show
# something else, such as a plain colour, or nothing without a desktop.
desktop_picture() {
  local activity=""
  [[ ! -f $config/kactivitymanagerdrc ]] ||
    activity=$(awk '/^\[/ { main = ($0 == "[main]") } main && sub(/^currentActivity=/, "") { print; exit }' "$config/kactivitymanagerdrc")
  [[ -f $config/plasma-org.kde.plasma.desktop-appletsrc ]] || return 0
  ACTIVITY=$activity awk '
    /^\[/ {
      id = ""; part = ""
      if (match($0, /^\[Containments\]\[[0-9]+\]/)) {
        id = substr($0, 15, RLENGTH - 15)
        part = substr($0, RLENGTH + 1)
        if (part == "") seen[id] = 1
      }
      next
    }
    id != "" && (eq = index($0, "=")) {
      key = substr($0, 1, eq - 1); value = substr($0, eq + 1)
      if (part == "") have[id, key] = value
      else if (part == "[Wallpaper][org.kde.image][General]" && key == "Image") image[id] = value
    }
    END {
      for (id in seen) {
        # a panel has a form factor and an edge; a desktop has neither
        if (have[id, "formfactor"] + 0 != 0 || have[id, "location"] + 0 != 0) continue
        if (have[id, "plugin"] == "" || have[id, "plugin"] == "org.kde.panel") continue
        desktops++
        if (have[id, "wallpaperplugin"] != "" && have[id, "wallpaperplugin"] != "org.kde.image") continue
        screen = have[id, "lastScreen"]
        # one that is on no screen now comes after all that are
        if (screen == "" || screen < 0) screen = 99999
        rank = sprintf("%d %05d %09d", have[id, "activityId"] != ENVIRON["ACTIVITY"], screen, id)
        if (best == "" || rank < best) { best = rank; pick = image[id] }
      }
      if (best != "") print "picture\t" pick
      else if (desktops) print "other"
    }' "$config/plasma-org.kde.plasma.desktop-appletsrc"
}

# a value as KConfig wrote it, then the path in a file: address. Nothing for another kind of address.
local_path() {
  local in=$1 out="" hex
  while [[ $in == *\\* ]]; do
    out+=${in%%\\*}
    in=${in#*\\}
    case $in in
      s*) out+=" " in=${in:1} ;;
      t*) out+=$'\t' in=${in:1} ;;
      n*) out+=$'\n' in=${in:1} ;;
      x[0-9a-fA-F][0-9a-fA-F]*)
        printf -v hex '%b' "\\x${in:1:2}"
        out+=$hex in=${in:3}
        ;;
      *) out+=${in:0:1} in=${in:1} ;;
    esac
  done
  in=$out$in
  case $in in
    /*)
      printf '%s\n' "$in"
      return 0
      ;;
    file:///*) in=${in#file://} ;;
    file://localhost/*) in=${in#file://localhost} ;;
    file:/*) in=${in#file:} ;;
    *) return 0 ;;
  esac
  out=
  while [[ $in == *%* ]]; do
    out+=${in%%\%*}
    in=${in#*%}
    if [[ $in == [0-9a-fA-F][0-9a-fA-F]* ]]; then
      printf -v hex '%b' "\\x${in:0:2}"
      out+=$hex in=${in:2}
    else out+=%; fi
  done
  printf '%s\n' "$out$in"
}

# The picture itself. A wallpaper can be a folder with one picture in several sizes, each named
# <width>x<height>: the one with the most pixels, and by name among equals.
picture() {
  local image=$1 file size best="" most=-1
  if [[ -d $image ]]; then
    while IFS= read -r file; do
      size=0
      [[ ! ${file##*/} =~ ^([0-9]{1,6})x([0-9]{1,6})\. ]] || size=$((10#${BASH_REMATCH[1]} * 10#${BASH_REMATCH[2]}))
      if ((size > most)); then most=$size best=$file; fi
    done < <(find -L "$image" -path '*/contents/images/*' -type f | LC_ALL=C sort)
    image=$best
  fi
  [[ ! -f $image ]] || printf '%s\n' "$image"
}

made=
for _ in 1 2 3; do
  found=$(desktop_picture)
  case $found in
    picture$'\t'?*) image=$(local_path "${found#*$'\t'}") ;;
    # nothing to take colours from, so they stay as they are
    other) if [[ -f $SCHEMES/Wallpaper.colors ]]; then exit 0; else image=$DEFAULT_WALLPAPER; fi ;;
    *) image=$DEFAULT_WALLPAPER ;;
  esac
  [[ -n $image ]] && image=$(picture "$image")
  [[ -n $image && $image != "$made" ]] || exit 0
  if [[ $image == "$(cat "$state" 2>/dev/null)" && -f $SCHEMES/Wallpaper.colors ]]; then
    exit 0
  fi
  mkdir -p "$SCHEMES" "${state%/*}"
  matugen image --config "$MATUGEN_CONFIG" --mode dark --source-color-index 0 --quiet "$image"
  printf '%s\n' "$image" >"$state"
  # one picked while this ran didn't start it again
  made=$image
done
