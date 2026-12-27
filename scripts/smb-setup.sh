#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2034,SC2004 # the form_ names come from the prelude

set -euo pipefail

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
  "" | --form | --check) (($# <= 1)) || usage_error ;;
  *) usage_error ;;
esac

[[ -n ${1:-} ]] || require_tty
flake=$(require_flake)
SHARES_JSON="$flake/smb-shares.json"
CREDS_DIR=/persist/etc/smb
# up to 6.10.5 the shares were kept here too, and smb-shares.json was written from it
OLD_LIST="$CREDS_DIR/shares.list"
[[ -n ${1:-} ]] || own_flake "$flake"

shares() {
  if [[ -f $SHARES_JSON ]]; then cat "$SHARES_JSON"; else echo '[]'; fi
}

# the options and values are jq's; its output is complete before the file is touched
save() {
  local out
  lock_flake "$flake"
  # what's saved is what the review showed
  [[ -z ${shares_were+x} || $(shares) == "$shares_were" ]] ||
    die "$SHARES_JSON was changed while the questions were open, so nothing was changed. Run ephemeral shares again"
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

# the shares as "<label>", "//<server>/<share> → <mount point>" and the entry itself, a line each
rows() {
  shares | jq -r '.[] | (.credentials | split("/") | last | rtrimstr(".creds")),
    "//\(.server)/\(.share) → \(.mountPoint)", tojson'
}

questions() {
  local label where entry add='{"when": {"what": ["add"]}}'
  local -a list=() notes=() actions=(add "Add / update share" "")
  while IFS= read -r label && IFS= read -r where && IFS= read -r entry; do
    list+=("$entry" "$(printf '%-12s %s' "$label" "$where")" "")
    notes+=("$(printf '%-12s %s' "$label" "$where")")
  done < <(rows)
  if ((${#list[@]})); then
    actions+=(remove "Remove share" "")
  else
    notes=("No SMB shares configured yet.")
  fi

  form_field what choice "What do you want to do?" add "{\"options\": $(form_options "${actions[@]}")}"
  form_field label text "Share label (creds filename)" "" \
    "$(jq -c '. + {placeholder: "such as files", help: "the label of a share that is there replaces that one"}' <<<"$add")"
  form_field server text "Server hostname or IP" "" "$(jq -c '. + {placeholder: "such as nas.local"}' <<<"$add")"
  form_field share text "Share name" "" "$(jq -c '. + {placeholder: "such as files"}' <<<"$add")"
  form_field mount text "Mount point" "" \
    "$(jq -c '. + {placeholder: "such as /mnt/files", follow: {id: "share", prefix: "/mnt/"}}' <<<"$add")"
  form_field user text "Username" "" "$(jq -c '. + {placeholder: "such as shareuser"}' <<<"$add")"
  form_field password password "Password" "" "$add"
  if ((${#list[@]})); then
    form_field which choice "Remove which share?" "${list[0]}" \
      "{\"options\": $(form_options "${list[@]}"), \"when\": {\"what\": [\"remove\"]}}"
  fi
  form_print "SMB shares" "$(form_options save "Save" "then rebuild with: ephemeral update")" "${notes[@]}"
}

# what the answers do, or what's wrong with them. Nothing in here may print the password or give
# it to another program.
weigh() {
  local k label where entry was=none used=0
  case ${given[what]:-} in
    add)
      for k in label server share mount user password; do
        [[ -n ${given[$k]:-} ]] || form_errors[$k]="This can't be empty."
      done
      if [[ -n ${given[label]:-} && ! ${given[label]} =~ ^[A-Za-z0-9_-]+$ ]]; then
        form_errors[label]="Label must be alphanumeric / _ / -"
      fi
      if [[ -n ${given[server]:-} && ! ${given[server]} =~ ^[A-Za-z0-9._:-]+$ ]]; then
        form_errors[server]="Server must be a hostname or IP."
      fi
      if [[ -n ${given[share]:-} && ! ${given[share]} =~ ^[A-Za-z0-9._\$\ -]+$ ]]; then
        form_errors[share]="Share name: letters, digits, space, . _ - \$ only."
      fi
      if [[ -n ${given[mount]:-} ]] &&
        { [[ ! ${given[mount]} =~ ^/[A-Za-z0-9._/-]+$ || ${given[mount]} == *..* ]] ||
          [[ ${given[mount]} != /mnt/?* && ${given[mount]} != /media/?* && ${given[mount]} != "$HOME"/?* ]]; }; then
        form_errors[mount]="Mount point must be under /mnt, /media, or $HOME."
      fi
      for k in user password; do
        [[ ${given[$k]:-} != *$'\n'* ]] || form_errors[$k]="Username and password must be one line."
      done
      ((${#form_errors[@]} == 0)) || return 0
      while IFS= read -r label && IFS= read -r where && IFS= read -r entry; do
        [[ $(jq -r .credentials <<<"$entry") == "$CREDS_DIR/${given[label]}.creds" ]] || continue
        used=$((used + 1))
        was=$where
      done < <(rows)
      if ((used > 1)); then
        form_errors[label]="$used shares use the login '${given[label]}', so pick another label."
        return 0
      fi
      form_change "${given[label]}" "${was/ → / on }" "//${given[server]}/${given[share]} on ${given[mount]}, as ${given[user]}"
      ;;
    remove)
      while IFS= read -r label && IFS= read -r where && IFS= read -r entry; do
        [[ $entry == "${given[which]:-}" ]] || continue
        form_change "$label" "${where/ → / on }" removed
        return 0
      done < <(rows)
      form_errors[which]="That share isn't in $SHARES_JSON."
      ;;
    *) form_errors[what]="It's add or remove." ;;
  esac
}

add_share() {
  local creds="$CREDS_DIR/${given[label]}.creds"
  # the login goes in place last: when the list can't be saved, a share that's replaced keeps its own
  if ! printf 'username=%s\npassword=%s\n' "${given[user]}" "${given[password]}" |
    sudo install -D -m 600 -o root -g root /dev/stdin "$creds.new"; then
    sudo rm -f "$creds.new"
    die "could not write $creds, so nothing was changed"
  fi
  # shellcheck disable=SC2016 # jq's variables
  if ! (save --arg server "${given[server]}" --arg share "${given[share]}" --arg mountPoint "${given[mount]}" --arg credentials "$creds" \
    'map(select(.credentials != $credentials)) + [{$server, $share, $mountPoint, $credentials}]'); then
    sudo rm -f "$creds.new"
    exit 1
  fi
  sudo mv -f "$creds.new" "$creds" ||
    die "$SHARES_JSON has the share, but its login is still in $creds.new; move it to $creds"
  echo "Wrote $creds and $SHARES_JSON"
}

remove_share() {
  local entry=${given[which]}
  # shellcheck disable=SC2016 # jq's variables
  save --argjson e "$entry" 'map(. == $e) as $same | del(.[$same | index(true) // empty])'
  # two shares can have the same login
  # shellcheck disable=SC2016
  shares | jq -e --argjson e "$entry" 'any(.credentials == $e.credentials)' >/dev/null ||
    sudo rm -f "$(jq -r .credentials <<<"$entry")"
  echo "Removed ${form_changes[0]}"
}

if [[ -e $SHARES_JSON || -L $SHARES_JSON ]] && ! one_json "$SHARES_JSON" 'type == "array" and all(type == "object" and
    ([.server, .share, .mountPoint, .credentials] | all(type == "string")))'; then
  die "$SHARES_JSON isn't a list of shares, so nothing was changed. Fix it, or delete it to start again"
fi

case ${1:-} in
  --form)
    questions
    exit 0
    ;;
  --check)
    read_answers "$(cat)"
    weigh
    form_result
    exit 0
    ;;
esac
take_old_list
shares_were=$(shares)

answers=$(ask_screen form)
[[ -n $answers ]] || exit 0
[[ $(shares) == "$shares_were" ]] ||
  die "$SHARES_JSON was changed while the questions were open, so nothing was changed. Run ephemeral shares again"
read_answers "$answers"
weigh
form_accept
if [[ ${given[what]} == add ]]; then add_share; else remove_share; fi

echo
echo "Next:"
echo "  ephemeral update"
echo "  findmnt /mnt/<share>"
