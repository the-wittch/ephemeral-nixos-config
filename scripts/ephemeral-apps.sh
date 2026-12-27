#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
ephemeral apps [list [--json] | add [--yes] NAME... | remove NAME... | apply]

With nothing: pick apps by category, or search for them; a few are ticked from
the start. What's added and removed is shown before it's saved to apps.json,
next to settings.json, and it offers to rebuild. Run it again to add or remove
apps.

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
  "" | list | add | remove | apply | --form) shift || true ;;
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
note=
if [[ $running != "$desktop" ]]; then
  note="These are the apps for $desktop, which the next rebuild changes to; $running is running now."
  [[ $cmd == --form ]] || echo "$note" >&2
fi
[[ $cmd != add && $cmd != remove ]] || lock_flake "$flake"
apps_check "$APPS"
declare -A picked=()
while IFS= read -r id; do
  picked[$id]=1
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
  --form)
    (($# == 0)) || usage_error
    # shellcheck disable=SC2016 # jq's variables
    list_json | jq --arg note "$note" --argjson categories "$(apps_categories "$CATALOG" "$desktop" | jq -Rn '[inputs]')" \
      --argjson actions "$(form_options rebuild "Save and rebuild" "" save "Save" "rebuild later with: ephemeral update")" \
      '. + {$categories, $actions, notes: [$note | select(. != "")]}'
    exit 0
    ;;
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

answer=$(ask_screen apps)
[[ -n $answer ]] || exit 0
# what's offered and what's ticked by default depend on it, and it can have changed meanwhile
desktop=$(setting desktop)
mapfile -t added < <(jq -r '.add[]' <<<"$answer")
mapfile -t removed < <(jq -r '.remove[]' <<<"$answer")
if ((${#added[@]} + ${#removed[@]} == 0)); then
  echo "Nothing changed."
  exit 0
fi
offered_or_die "${added[@]}" "${removed[@]}"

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
echo "Saved $APPS"

if [[ $(jq -r .action <<<"$answer") == rebuild ]]; then
  rebuild
else
  echo "Rebuild later with: ephemeral update"
fi
