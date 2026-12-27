#!/usr/bin/env bash
# shellcheck disable=SC2154 # the colour_ names come from the prelude

set -euo pipefail

usage() {
  cat <<'USAGE'
ephemeral apps [list [--json] | add [--yes] NAME... | remove NAME... | apply]

With nothing: pick apps by category, or search for them; a few are ticked from
the start. The picks are saved to apps.json next to settings.json, and it offers
to rebuild. Run it again to add or remove apps.

  list            every app offered on this desktop, and whether it's picked and
                  installed; --json for scripts
  add NAME...     pick these apps; one with a warning needs --yes
  remove NAME...  untick these apps
  apply           rebuild, so the picks in apps.json are installed or removed
USAGE
}

cmd=${1:-}
case $cmd in
  -h | --help)
    usage
    exit 0
    ;;
  "" | list | add | remove | apply) shift || true ;;
  *) usage_error ;;
esac

[[ $EUID -ne 0 ]] || die "run ephemeral apps as your user; Flatpaks are installed for you"
[[ -n ${CATALOG:-} && -f $CATALOG ]] || die "no app catalog"
[[ -n $cmd ]] || require_tty
flake=$(require_flake)
APPS="$flake/apps.json"

# the one the next rebuild has, as that's what the picks are for
desktop=$(setting desktop)
running=$(cat "${EPHEMERAL_ROOT:-}/etc/ephemeral/desktop" 2>/dev/null) || running=$desktop
[[ $running == "$desktop" ]] ||
  echo "These are the apps for $desktop, which the next rebuild changes to; $running is running now." >&2
[[ $cmd != add && $cmd != remove ]] || lock_flake "$flake"
apps_check "$APPS"
declare -A picked=() before=()
while IFS= read -r id; do
  picked[$id]=1
  before[$id]=1
done < <(apps_picked "$CATALOG" "$APPS" "$desktop")

save() {
  local content
  content=$(printf '%s\n' "${!picked[@]}" | apps_file "$CATALOG" "$desktop")
  printf '%s\n' "$content" | write_flake_file "$APPS" 644
}

rebuild() {
  ephemeral-update
  systemctl --user start ephemeral-flatpaks.service || true
}

# the apps offered here, with what's picked in apps.json and what this generation was built with
list_json() {
  local installed=${EPHEMERAL_ROOT:-}/etc/ephemeral/apps.json
  # a Flatpak is installed after the rebuild, at login, so being in the system doesn't say it's there
  local flatpaks=null out
  if command -v flatpak >/dev/null && out=$(flatpak list --user --columns=application 2>/dev/null); then
    flatpaks=$(jq -Rn '[inputs]' <<<"$out")
  fi
  # shellcheck disable=SC2016 # jq's variables
  apps_offered "$CATALOG" "$desktop" | jq -R . | jq -s --argjson flatpaks "$flatpaks" \
    --slurpfile c "$CATALOG" \
    --argjson picked "$(printf '%s\n' "${!picked[@]}" | jq -R 'select(. != "")' | jq -s .)" \
    --argjson installed "$(if [[ -f $installed ]]; then cat "$installed"; else echo null; fi)" '
    { version: 1,
      apps: map(. as $id | $c[0][$id] | {
        id: $id, label, category, description,
        unfree: ((.unfree // []) != []),
        flatpak: (.flatpak != null),
        warn,
        default: (.default // false),
        picked: ($picked | index($id) != null),
        installed: (if $installed == null then null else ($installed | index($id) != null) end),
        flatpak_installed: (if .flatpak == null or $flatpaks == null then null
          else (.flatpak as $f | $flatpaks | index($f) != null) end)
      }) }'
}

offered_or_die() {
  local id offered
  offered=$(apps_offered "$CATALOG" "$desktop")
  for id in "$@"; do
    grep -qxF -- "$id" <<<"$offered" ||
      die "$id isn't in the app list here; ephemeral apps list shows what is"
  done
}

case $cmd in
  list)
    case ${1:-} in
      --json) list_json ;;
      "")
        list_json | jq -r '.apps[] |
          (if .picked and (.installed == false or .flatpak_installed == false) then "to add    "
           elif .picked and (.installed == null or (.flatpak and .flatpak_installed == null)) then "unknown   "
           elif .picked then "installed "
           elif .installed then "to remove "
           else "          " end)
          + "\(.id)  \(.label) · \(.category)"'
        ;;
      *) usage_error ;;
    esac
    exit 0
    ;;
  add | remove)
    yes=0
    names=()
    for a in "$@"; do
      case $a in
        --yes)
          [[ $cmd == add ]] || usage_error
          yes=1
          ;;
        -*) usage_error ;;
        *) names+=("$a") ;;
      esac
    done
    ((${#names[@]})) || usage_error
    offered_or_die "${names[@]}"
    changed=0
    for id in "${names[@]}"; do
      if [[ $cmd == add ]]; then
        if [[ -n ${picked[$id]:-} ]]; then
          echo "$id is picked already"
          continue
        fi
        warn=$(jq -r --arg id "$id" '.[$id].warn // empty' "$CATALOG")
        if [[ -n $warn ]] && ((! yes)); then
          echo "$id: $warn" >&2
          die "add it with --yes once you've read that"
        fi
        picked[$id]=1
      else
        if [[ -z ${picked[$id]:-} ]]; then
          echo "$id isn't picked"
          continue
        fi
        unset "picked[$id]"
      fi
      changed=1
    done
    ((changed)) || exit 0
    save
    echo "Saved $APPS. Install with: ephemeral apps apply"
    exit 0
    ;;
  apply)
    (($# == 0)) || usage_error
    require_tty
    rebuild
    exit 0
    ;;
esac

row() {
  jq -r --arg id "$1" '.[$id] |
    "\(.label)  \(.description)"
    + (if .unfree then " · unfree" else "" end)
    + (if .flatpak then " · flatpak" else "" end)
    + (if .warn then " · read the warning" else "" end)' "$CATALOG"
}

ids_in() { apps_offered "$CATALOG" "$desktop" "$1"; }

pick_category() {
  local category=$1 id line out
  local -a ids=() rows=() selected=()
  local -A by_row=()
  while IFS= read -r id; do
    line=$(row "$id")
    ids+=("$id")
    rows+=("$line")
    by_row[$line]=$id
    [[ -z ${picked[$id]:-} ]] || selected+=("$line")
  done < <(ids_in "$category")

  local -a preselect=()
  if ((${#selected[@]})); then
    preselect=(--selected "$(gum_selected "${selected[@]}")")
  fi
  out=$(printf '%s\n' "${rows[@]}" |
    gum choose --no-limit --height 20 --header "$category: x to tick, enter when done" "${preselect[@]}") || return 0

  for id in "${ids[@]}"; do
    unset "picked[$id]"
  done
  while IFS= read -r line; do
    [[ -z $line ]] || picked[${by_row[$line]}]=1
  done <<<"$out"
}

# Every app not ticked yet, across the categories; what's ticked here is added. Unticking stays in
# the categories, where everything that's ticked is shown.
search() {
  local id line out
  local -a rows=()
  local -A by_row=()
  # shellcheck disable=SC2016 # jq's variables
  while IFS=$'\t' read -r id line; do
    [[ -z ${picked[$id]:-} ]] || continue
    rows+=("$line")
    by_row[$line]=$id
  done < <(apps_offered "$CATALOG" "$desktop" | jq -R . | jq -rs --slurpfile c "$CATALOG" \
    '.[] as $id | $c[0][$id] | "\($id)\t\(.label)  \(.description) · \(.category)"')
  if ((${#rows[@]} == 0)); then
    echo "Every app is ticked already."
    return 0
  fi
  out=$(printf '%s\n' "${rows[@]}" |
    gum filter --no-limit --no-fuzzy --height 20 --placeholder "a name, or what it does" \
      --header "Type to search, tab to tick, enter to add them") || return 0
  while IFS= read -r line; do
    [[ -z $line ]] || picked[${by_row[$line]}]=1
  done <<<"$out"
}

mapfile -t categories < <(apps_categories "$CATALOG" "$desktop")

gum style --bold --foreground "$colour_accent" "Apps"
echo

while true; do
  menu=()
  for c in "${categories[@]}"; do
    n=0
    while IFS= read -r id; do
      [[ -z ${picked[$id]:-} ]] || n=$((n + 1))
    done < <(ids_in "$c")
    menu+=("$c ($n)")
  done
  # tall enough for every line: gum shows 10, and Review and Quit would be on a second page
  choice=$(gum choose --height $((${#menu[@]} + 3)) --header "Pick a category" \
    "Search all apps" "${menu[@]}" "Review and save" "Quit without saving") || exit 0
  case $choice in
    "Search all apps") search ;;
    "Review and save") break ;;
    "Quit without saving") exit 0 ;;
    *) pick_category "${choice% (*}" ;;
  esac
done

added=()
removed=()
for id in "${!picked[@]}"; do
  [[ -n ${before[$id]:-} ]] || added+=("$id")
done
for id in "${!before[@]}"; do
  [[ -n ${picked[$id]:-} ]] || removed+=("$id")
done

if ((${#added[@]} == 0 && ${#removed[@]} == 0)); then
  echo "Nothing changed."
  exit 0
fi

name() {
  jq -r --arg id "$1" '.[$id].label // $id' "$CATALOG"
}

{
  for id in "${added[@]}"; do
    printf '+ %s\n' "$(name "$id")"
  done
  for id in "${removed[@]}"; do
    printf -- '- %s\n' "$(name "$id")"
  done
} | gum style --border rounded --padding "0 1" --border-foreground "$colour_line"

for id in "${added[@]}"; do
  warn=$(jq -r --arg id "$id" '.[$id].warn // empty' "$CATALOG")
  [[ -z $warn ]] || gum style --foreground "$colour_warning" "$(name "$id"): $warn"
done

gum confirm "Save these changes?" || exit 0

# only these changes, on what apps.json has by now: another command may have added to it meanwhile
lock_flake "$flake"
apps_check "$APPS"
now=$(apps_picked "$CATALOG" "$APPS" "$desktop")
picked=()
while IFS= read -r id; do
  [[ -z $id ]] || picked[$id]=1
done <<<"$now"
for id in "${added[@]}"; do picked[$id]=1; done
for id in "${removed[@]}"; do unset "picked[$id]"; done
save
unlock_flake
gum style --foreground "$colour_success" "Saved $APPS"

if gum confirm "Rebuild now?"; then
  rebuild
else
  echo "Rebuild later with: ephemeral update"
fi
