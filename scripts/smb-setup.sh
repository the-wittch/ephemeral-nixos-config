#!/usr/bin/env bash
# shellcheck disable=SC2154 # the colour_ names come from the prelude

set -euo pipefail

if ! command -v gum >/dev/null; then
  echo "Need gum on PATH (rebuild so ephemeral shares is installed)." >&2
  exit 1
fi

usage() {
  cat <<'USAGE'
ephemeral shares
Add or remove SMB shares. Passwords go to /persist/etc/smb/<label>.creds, readable only by
root; the mounts go to smb-shares.json next to settings.json.
USAGE
}

case ${1:-} in
  -h | --help)
    usage
    exit 0
    ;;
  "") ;;
  *) usage_error ;;
esac

require_tty
flake=$(require_flake)
SHARES_JSON="$flake/smb-shares.json"
CREDS_DIR=/persist/etc/smb
# up to 6.10.5 the shares were kept here too, and smb-shares.json was written from it
OLD_LIST="$CREDS_DIR/shares.list"
own_flake "$flake"

shares() {
  if [[ -f $SHARES_JSON ]]; then cat "$SHARES_JSON"; else echo '[]'; fi
}

# the options and values are jq's; its output is complete before the file is touched
save() {
  local out
  lock_flake "$flake"
  out=$(shares | jq "$@") || die "could not update $SHARES_JSON"
  printf '%s\n' "$out" | write_flake_file "$SHARES_JSON" 644 || exit 1
  unlock_flake
}

# What's only in the old list goes into smb-shares.json, once. For a label or mount point in both,
# the file has what's mounted, so that stays. The list is kept under another name.
take_old_list() {
  local old new
  sudo test -e "$OLD_LIST" || return 0
  old=$(sudo cat "$OLD_LIST") || die "can't read $OLD_LIST, so nothing was changed"
  # shellcheck disable=SC2016 # jq's variables
  new=$(shares | jq -c --arg old "$old" --arg dir "$CREDS_DIR" '. as $have
    | $old | split("\n") | map(select(test("^\\s*(#|$)") | not) | split("|"))
    | if all(length == 4 and all(. != "")) then . else error("a line that is not name|server|share|mountPoint") end
    | map({server: .[1], share: .[2], mountPoint: .[3], credentials: "\($dir)/\(.[0]).creds"})
    | map(select(. as $s | $have | any(.credentials == $s.credentials or .mountPoint == $s.mountPoint) | not))') ||
    die "can't read $OLD_LIST, so nothing was changed"
  if [[ $new != "[]" ]]; then
    # shellcheck disable=SC2016
    save --argjson new "$new" '. + $new'
    echo "Added to $SHARES_JSON from the old list in $OLD_LIST:"
    jq -r '.[] | "  //\(.server)/\(.share) → \(.mountPoint)"' <<<"$new"
  fi
  sudo mv -f "$OLD_LIST" "$OLD_LIST.old"
}

# "<label>  //<server>/<share> → <mount point>", one per share, in the file's order
rows() {
  shares | jq -r '.[] | (.credentials | split("/") | last | rtrimstr(".creds")) as $l
    | "\($l + " " * ([0, 12 - ($l | length)] | max)) //\(.server)/\(.share) → \(.mountPoint)"'
}

list_shares() {
  local rows
  rows=$(rows)
  if [[ -z $rows ]]; then
    gum style --foreground "$colour_muted" "No SMB shares configured yet."
    return
  fi
  gum style --border rounded --padding "0 1" --border-foreground "$colour_line" <<<"$rows"
}

add_share() {
  local name server share mount user pass creds used

  name=$(gum input --header "Share label (creds filename)" --placeholder "files") || return 0
  [[ -z $name ]] && return 0
  if [[ ! $name =~ ^[A-Za-z0-9_-]+$ ]]; then
    gum style --foreground "$colour_critical" "Label must be alphanumeric / _ / -"
    return 1
  fi

  server=$(gum input --header "Server hostname or IP" --placeholder "nas.local") || return 0
  share=$(gum input --header "Share name" --placeholder "files") || return 0
  mount=$(gum input --header "Mount point" --placeholder "/mnt/files" --value "/mnt/${share}") || return 0
  user=$(gum input --header "Username" --placeholder "shareuser") || return 0
  pass=$(gum input --header "Password" --placeholder "••••••••" --password) || return 0

  if [[ -z $server || -z $share || -z $mount || -z $user || -z $pass ]]; then
    gum style --foreground "$colour_critical" "All fields are required."
    return 1
  fi
  if [[ ! $server =~ ^[A-Za-z0-9._:-]+$ ]]; then
    gum style --foreground "$colour_critical" "Server must be a hostname or IP."
    return 1
  fi
  if [[ ! $share =~ ^[A-Za-z0-9._\$\ -]+$ ]]; then
    gum style --foreground "$colour_critical" "Share name: letters, digits, space, . _ - \$ only."
    return 1
  fi
  if [[ ! $mount =~ ^/[A-Za-z0-9._/-]+$ || $mount == *..* ]] ||
    [[ $mount != /mnt/?* && $mount != /media/?* && $mount != "$HOME"/?* ]]; then
    gum style --foreground "$colour_critical" "Mount point must be under /mnt, /media, or $HOME."
    return 1
  fi
  if [[ $user == *$'\n'* || $pass == *$'\n'* ]]; then
    gum style --foreground "$colour_critical" "Username and password must be one line."
    return 1
  fi

  creds="$CREDS_DIR/${name}.creds"
  used=$(shares | jq --arg c "$creds" 'map(select(.credentials == $c)) | length')
  if ((used > 1)); then
    gum style --foreground "$colour_critical" "$used shares use the login '$name', so pick another label."
    return 1
  elif ((used)); then
    gum confirm "Label '$name' exists. Replace it?" || return 0
  fi

  # the login goes in place last: when the list can't be saved, a share that's replaced keeps its own
  if ! printf 'username=%s\npassword=%s\n' "$user" "$pass" |
    sudo install -D -m 600 -o root -g root /dev/stdin "$creds.new"; then
    sudo rm -f "$creds.new"
    die "could not write $creds, so nothing was changed"
  fi
  # shellcheck disable=SC2016 # jq's variables
  if ! (save --arg server "$server" --arg share "$share" --arg mountPoint "$mount" --arg credentials "$creds" \
    'map(select(.credentials != $credentials)) + [{$server, $share, $mountPoint, $credentials}]'); then
    sudo rm -f "$creds.new"
    exit 1
  fi
  sudo mv -f "$creds.new" "$creds" ||
    die "$SHARES_JSON has the share, but its login is still in $creds.new; move it to $creds"
  gum style --foreground "$colour_success" "Wrote $creds and $SHARES_JSON"
}

remove_share() {
  local choice entry='' n
  local -a all
  mapfile -t all < <(rows)
  if ((${#all[@]} == 0)); then
    gum style --foreground "$colour_muted" "Nothing to remove."
    return 0
  fi
  choice=$(printf '%s\n' "${all[@]}" | gum choose --header "Remove which share?") || return 0
  for n in "${!all[@]}"; do
    [[ ${all[n]} != "$choice" ]] || entry=$(shares | jq -c ".[$n]")
  done
  [[ -n $entry ]] || return 0
  gum confirm "Remove '${choice%% *}'?" || return 0
  # shellcheck disable=SC2016 # jq's variables
  save --argjson e "$entry" 'map(. == $e) as $same | del(.[$same | index(true) // empty])'
  # two shares can have the same login
  # shellcheck disable=SC2016
  shares | jq -e --argjson e "$entry" 'any(.credentials == $e.credentials)' >/dev/null ||
    sudo rm -f "$(jq -r .credentials <<<"$entry")"
  gum style --foreground "$colour_success" "Removed ${choice%% *}"
}

if [[ -e $SHARES_JSON || -L $SHARES_JSON ]] && ! one_json "$SHARES_JSON" 'type == "array" and all(type == "object" and
    ([.server, .share, .mountPoint, .credentials] | all(type == "string")))'; then
  die "$SHARES_JSON isn't a list of shares, so nothing was changed. Fix it, or delete it to start again"
fi
take_old_list

gum style --bold --foreground "$colour_accent" "SMB share setup"
echo
list_shares
echo

action=$(gum choose --header "What do you want to do?" \
  "Add / update share" \
  "Remove share" \
  "Quit") || exit 0

case $action in
  "Add / update share") add_share ;;
  "Remove share") remove_share ;;
  *) exit 0 ;;
esac

echo
gum style --bold "Next:"
gum style "  ephemeral update"
gum style "  findmnt /mnt/<share>"
