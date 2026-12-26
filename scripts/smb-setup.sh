#!/usr/bin/env bash
# shellcheck disable=SC2154 # the colour_ names come from the prelude

set -euo pipefail

if ! command -v gum >/dev/null; then
  echo "Need gum on PATH (rebuild so smb-setup is installed)." >&2
  exit 1
fi

usage() {
  cat <<'USAGE'
smb-setup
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
LIST_FILE="$CREDS_DIR/shares.list"
own_flake "$flake"

ensure_dirs() {
  sudo mkdir -p "$CREDS_DIR"
  sudo chmod 700 "$CREDS_DIR"
  if ! sudo test -f "$LIST_FILE"; then
    printf '%s\n' '# name|server|share|mountPoint' | sudo tee "$LIST_FILE" >/dev/null
    sudo chmod 600 "$LIST_FILE"
  fi
}

read_list() {
  sudo cat "$LIST_FILE" 2>/dev/null | grep -v '^#' | grep -v '^[[:space:]]*$' || true
}

write_shares_json() {
  local tmp name server share mount
  tmp=$(mktemp)
  while IFS="|" read -r name server share mount; do
    [[ -z ${name:-} ]] && continue
    jq -n \
      --arg server "$server" \
      --arg share "$share" \
      --arg mountPoint "$mount" \
      --arg credentials "$CREDS_DIR/${name}.creds" \
      '{ $server, $share, $mountPoint, $credentials }'
  done < <(read_list) | jq -s . >"$tmp"
  install -m 644 "$tmp" "$SHARES_JSON"
  rm -f "$tmp"
}

list_shares() {
  local rows
  rows=$(read_list)
  if [[ -z $rows ]]; then
    gum style --foreground "$colour_muted" "No SMB shares configured yet."
    return
  fi
  printf '%s\n' "$rows" | while IFS='|' read -r name server share mount; do
    printf '%-12s //%s/%s → %s\n' "$name" "$server" "$share" "$mount"
  done | gum style --border rounded --padding "0 1" --border-foreground "$colour_line"
}

add_share() {
  local name server share mount user pass creds line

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

  if grep -q "^${name}|" <<<"$(read_list)"; then
    gum confirm "Label '$name' exists. Replace it?" || return 0
    sudo sed -i "/^${name}|/d" "$LIST_FILE"
  fi

  creds="$CREDS_DIR/${name}.creds"
  printf 'username=%s\npassword=%s\n' "$user" "$pass" |
    sudo install -m 600 -o root -g root /dev/stdin "$creds"

  line="${name}|${server}|${share}|${mount}"
  printf '%s\n' "$line" | sudo tee -a "$LIST_FILE" >/dev/null
  sudo chmod 600 "$LIST_FILE"

  write_shares_json
  gum style --foreground "$colour_success" "Wrote $creds and $SHARES_JSON"
}

remove_share() {
  local rows choice name
  rows=$(read_list)
  [[ -z $rows ]] && {
    gum style --foreground "$colour_muted" "Nothing to remove."
    return 0
  }
  choice=$(printf '%s\n' "$rows" | gum choose --header "Remove which share?") || return 0
  name=${choice%%|*}
  gum confirm "Remove '$name'?" || return 0
  sudo sed -i "/^${name}|/d" "$LIST_FILE"
  sudo rm -f "$CREDS_DIR/${name}.creds"
  write_shares_json
  gum style --foreground "$colour_success" "Removed $name"
}

ensure_dirs

gum style --bold --foreground "$colour_accent" "SMB share setup"
echo
list_shares
echo

action=$(gum choose --header "What do you want to do?" \
  "Add / update share" \
  "Remove share" \
  "Regenerate smb-shares.json" \
  "Quit") || exit 0

case $action in
  "Add / update share") add_share ;;
  "Remove share") remove_share ;;
  "Regenerate smb-shares.json")
    write_shares_json
    gum style --foreground "$colour_success" "Regenerated $SHARES_JSON"
    ;;
  *) exit 0 ;;
esac

echo
gum style --bold "Next:"
gum style "  ephemeral-update"
gum style "  findmnt /mnt/<share>"
