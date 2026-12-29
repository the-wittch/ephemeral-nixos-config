#!/usr/bin/env bash

set -euo pipefail

flake=$(flake_dir)
header_marker=/persist/etc/ephemeral/luks-header-backup

usage() {
  cat <<'USAGE'
ephemeral doctor [--json [--offline] | persistence | kept | lost | previous | audit | --fix-root-reset]

With nothing: check this machine, and say how to fix whatever isn't right.

  --json [--offline]
                    the same checks, as JSON (/etc/ephemeral/docs/troubleshooting.md describes the fields);
                    --offline doesn't look up the newest release
  persistence       what survives a reboot and what's backed up; --help for more
  kept              the folders and files kept across reboots
  lost [--json [--limit N]]
                    files written on / since this boot, which the next reboot removes
  previous          what the previous boot wrote on /, kept until the next boot or for a day
  previous copy PATH DEST
                    copy PATH from the previous boot's / to DEST, which mustn't exist
  audit             the same as persistence --audit
  --fix-root-reset  make / reset at every boot again, when the check says it doesn't
USAGE
}

failures=0
# when the previous boot's / goes at the latest, as seconds; set by its check
previous_until=
# --offline: no asking GitHub for the newest release, for the panel, which runs it at every open
offline=
json=
# with --json, each check is a line of status, message, hint and details for the end; details
# are extra lines, such as the firmware updates waiting, set by the check just before
findings=()
details=()
# set before a warning that only needs time, such as the first snapshot, so the panel can tell it
# from something to fix
waiting=
# mark COLOUR SYMBOL: in colour only on a terminal, so a log or a pipe gets the plain symbol
colour=
[[ ! -t 1 || -n ${NO_COLOR:-} || ${TERM:-dumb} == dumb ]] || colour=1
mark() {
  if [[ -n $colour ]]; then printf '\e[1;38;5;%sm%s\e[0m' "$1" "$2"; else printf %s "$2"; fi
}
report() {
  if [[ -n $json ]]; then
    findings+=("$(jq -cn --arg s "$1" --arg m "$2" --arg h "${3:-}" --arg w "$waiting" '$ARGS.positional as $d |
      {status: $s, waiting: ($w != ""), message: $m, hint: (if $h == "" then null else $h end), details: $d}' --args "${details[@]}")")
  else
    # words on the text console, whose font has neither
    if [[ ${TERM:-} == linux ]]; then
      printf '%-4s %s\n' "$(case $1 in ok) echo ok ;; warning) echo ! ;; *) echo FAIL ;; esac)" "$2"
    else
      # shellcheck disable=SC2154 # the colours come from the prelude
      printf '%s %s\n' "$(case $1 in ok) mark "$colour_success" ✓ ;; warning) mark "$colour_warning" ! ;; *) mark "$colour_critical" ✗ ;; esac)" "$2"
    fi
    [[ ${#details[@]} -eq 0 ]] || printf '      %s\n' "${details[@]}"
    [[ -z ${3:-} ]] || while IFS= read -r line; do printf '    %s\n' "$line"; done <<<"$3"
  fi
  details=()
  waiting=
}
ok() { report ok "$1"; }
warn() { report warning "$1" "${2:-}"; }
bad() {
  report failure "$1" "${2:-}"
  failures=$((failures + 1))
}

percent_used() { df --output=pcent "$1" | tail -n 1 | tr -dc 0-9; }

boot_time() {
  local stat=${EPHEMERAL_ROOT:-}/proc/stat
  [[ -r $stat ]] || stat=/proc/stat
  awk '/^btime/ { print $2 }' "$stat"
}

# a default route, IPv4 or IPv6, other than the kernel's unreachable one on lo
has_route() {
  local root=${EPHEMERAL_ROOT:-}
  awk '$2 == "00000000" { found = 1 } END { exit !found }' "$root/proc/net/route" 2>/dev/null ||
    awk '$1 == "00000000000000000000000000000000" && $2 == "00" && $10 != "lo" { found = 1 } END { exit !found }' \
      "$root/proc/net/ipv6_route" 2>/dev/null
}

names_resolve() { timeout 6 getent ahosts api.github.com >/dev/null 2>&1; }

# <text or json>: files written on / since boot that the config doesn't keep. With "all" and a list of
# what's kept, every one, for the previous boot's /, which only holds what that boot wrote. Text has one per line; a name that
# wouldn't be is written as $'...', which the shell reads back. For jq it's a string each, or
# {"lossy": ...} for a name that isn't UTF-8, and then {"end": ...}: null when everything was read,
# "permission" when some folders couldn't be, and "error" when it failed and there may be more. Without
# that last one it failed before it found anything, which stderr says.
lost() {
  local root=${EPHEMERAL_ROOT:-} kept rc=0 why since=(-newermt "@$(boot_time)")
  [[ ${2:-} != all ]] || since=()
  kept=$(kept_json "${3:-}") || exit 1
  # Three parts, NUL-separated: what's kept, up to an empty record; what find lists, up to one that
  # ends in //, which no file's does, and that holds a name find was stopped in; and how find ended.
  {
    kept_records <<<"$kept"
    printf '\0'
    # kept files are mounted onto / one by one, so -xdev doesn't leave them out by itself
    # /.root-reset is the reset's own marker, written at every boot
    {
      why=$(LC_ALL=C find "$root/" -ignore_readdir_race -xdev -type f "${since[@]}" -not -path "$root/tmp/*" -not -path "$root/.root-reset" -print0 2>&1 >&3 |
        # find looks at what's mounted on / but not into it, so a share that's away hides nothing here
        LC_ALL=C awk 'FILENAME != "-" { mounted["find: \047" $5 "\047"]; next }
          { at = $0; sub(/: [^:]*$/, "", at) }
          at in mounted || /: No such file or directory$/ { next }
          /: Permission denied$/ { some = 1; next }
          !why { why = $0 }
          END { print why ? why : some ? "permission" : "" }' /proc/self/mountinfo -) || rc=$?
    } 3>&1
    ((rc <= 1)) || [[ -n $why && $why != permission ]] || why="find ended early ($rc)"
    printf '//\0%s\0' "$why"
  } | LC_ALL=C awk -v as="$1" -v root="${#root}" -v sudo="$((EUID != 0))" '
    # each byte that matches unsafe, written as format says
    function escaped(name, unsafe, format, out, i) {
      while (match(name, unsafe)) {
        out = out substr(name, 1, RSTART - 1)
        for (i = 0; i < RLENGTH; i++) out = out sprintf(format, byte[substr(name, RSTART + i, 1)])
        name = substr(name, RSTART + RLENGTH)
      }
      return out name
    }
    BEGIN {
      RS = "\0"
      for (i = 1; i < 256; i++) byte[sprintf("%c", i)] = i
      many = "[\200-\277]"
      utf8 = "^([\001-\177]|[\302-\337]" many "|\340[\240-\277]" many "|[\341-\354\356\357]" many many "|\355[\200-\237]" many \
        "|\360[\220-\277]" many many "|[\361-\363]" many many many "|\364[\200-\217]" many many ")*$"
      # control characters, and the marks that turn the text around them
      hidden = "[\001-\037\177]|\302[\200-\237]|\330\234|\342\200[\216\217\250-\256]|\342\201[\246-\251]"
    }
    part == 0 { if ($0 == "") part = 1; else kept[n++] = $0; next }
    part == 1 && /\/\/$/ { part = 2; cut = $0 != "//"; next }
    part == 2 { why = cut && ($0 == "" || $0 == "permission") ? "find ended in the middle of a name" : $0; part = 3; next }
    {
      seen = 1
      name = substr($0, root + 1)
      for (i = 0; i < n; i++) if (name == kept[i] || (kept[i] ~ /\/$/ && index(name, kept[i]) == 1)) next
      text = name !~ /[\200-\377]/ || name ~ utf8
      if (as == "json") {
        if (!text) gsub(/[\200-\377]/, "?", name)
        gsub(/["\\]/, "\\\\&", name)
        name = "\"" escaped(name, "[\001-\037]", "\\u%04x") "\""
        print text ? name : "{\"lossy\": " name "}"
      } else if (!text || name ~ hidden || name ~ / $/) {
        gsub(/[\\\047]/, "\\\\&", name)
        print "$\047" escaped(name, text ? hidden : "[\001-\037\177-\377]", "\\%03o") "\047"
      } else print name
    }
    END {
      if (part != 3) exit 1
      failed = why != "" && why != "permission"
      if (failed && (as != "json" || !seen))
        print "error: looking through the files failed, so there may be more: " why >"/dev/stderr"
      if (why == "permission" && as != "json")
        print "Some folders couldn\047t be read, so what\047s in them isn\047t listed." (sudo ? " Run it with sudo to see files only root can read." : "") >"/dev/stderr"
      if (as == "json" && (seen || !failed)) print "{\"end\": " (failed ? "\"error\"" : why ? "\"permission\"" : "null") "}"
      exit failed && (as != "json" || !seen)
    }'
}

# the attributes and a list header, but not one entry; or no variable at all
dbx_empty() {
  local dbx=${EPHEMERAL_ROOT:-}/sys/firmware/efi/efivars/dbx-d719b2cb-3d3a-4596-a3bc-dad00e67656f
  [[ ! -e $dbx ]] || (($(stat -c %s "$dbx") < 76))
}

# The previous boot's /, kept by the reset until the next boot and never more than a day.
# Mounted read-only, and only that subvolume.
previous() {
  # EPHEMERAL_ROOT is for the tests, where sudo is a fake that stays the same user
  [[ $EUID -eq 0 || -n ${EPHEMERAL_ROOT:-} ]] || exec sudo "$0" previous "$@"
  case ${1:-} in
    "") [[ $# -le 1 ]] || usage_error ;;
    copy) [[ $# -eq 3 ]] || usage_error ;;
    *) usage_error ;;
  esac
  local top
  top=$(mktemp -d -t ephemeral-previous.XXXXXX)
  if ! mount -o ro,subvol=root-prev /dev/mapper/cryptroot "$top" 2>/dev/null; then
    rmdir "$top"
    die "there's no previous / to look in. It goes at the next boot, or about a day after this one, and isn't kept at all with ephemeral.keepPreviousRoot = false."
  fi
  # expanded now: top is local, and the trap runs after the function has returned
  # shellcheck disable=SC2064
  trap "umount $(printf %q "$top"); rmdir $(printf %q "$top")" EXIT
  if [[ -z ${1:-} ]]; then
    # What that boot kept. Its /etc/ephemeral/kept.json can't be opened from here: that's a link
    # through /etc/static, which would lead to the running system's.
    local kept
    kept=$(readlink "$top/etc/static" || true)/ephemeral/kept.json
    if [[ $kept != /nix/store/* || ! -r $kept ]]; then
      kept=${EPHEMERAL_ROOT:-}/etc/ephemeral/kept.json
      echo "What that boot kept isn't known, so this leaves out what the running system keeps." >&2
    fi
    EPHEMERAL_ROOT=$top lost text all "$kept"
    return
  fi
  local from=$2 to=$3
  [[ $from == /* && /$from/ != */../* ]] || die "give the path as it was on /, starting with / and without .."
  [[ -e $top$from || -L $top$from ]] || die "$from isn't in the previous /"
  [[ ! -e $to && ! -L $to ]] || die "$to is already there; give a place that isn't"
  if ! cp -a --reflink=auto "$top$from" "$to"; then
    rm -rf -- "$to"
    die "$from couldn't be copied, so nothing is left at $to"
  fi
  echo "Copied $from to $to, with its owner and mode."
}

fix_root_reset() {
  require_tty
  # EPHEMERAL_ROOT is for the tests, as in previous
  [[ $EUID -eq 0 || -n ${EPHEMERAL_ROOT:-} ]] || exec sudo "$0" --fix-root-reset
  local top
  top=$(mktemp -d -t ephemeral-btrfs.XXXXXX)
  mount -o subvolid=5 /dev/mapper/cryptroot "$top"
  # expanded now: top is local, and the trap runs after the function has returned
  # shellcheck disable=SC2064
  trap "umount $(printf %q "$top"); rmdir $(printf %q "$top")" EXIT
  if [[ -e $top/root-blank ]]; then
    echo "root-blank is there, so that isn't what stopped the reset. journalctl -b -u rollback says what did."
    exit 1
  fi
  ask "Make an empty root-blank, so / is reset again from the next boot?" || exit 0
  # left behind when this was stopped halfway
  [[ ! -e $top/blank ]] || btrfs subvolume delete "$top/blank"
  btrfs subvolume create "$top/blank"
  btrfs subvolume snapshot -r "$top/blank" "$top/root-blank"
  btrfs subvolume delete "$top/blank"
  echo "Done. / is reset at the next boot; reboot when it suits you."
}

# The service state the engine can't see from mounts: what services tell systemd they keep in
# /var/lib, and what's left on /persist that nothing keeps. Prints findings as a JSON array.
# EPHEMERAL_ROOT is for the tests.
service_findings() {
  local root=${EPHEMERAL_ROOT:-} p unit dyn rest dir dirs entry owner group mode d keeps
  local -a kept
  local -A seen=()
  keeps=$(kept_json) || exit 1
  mapfile -d '' -t kept < <(kept_records <<<"$keeps")

  is_kept() {
    local k
    for k in "${kept[@]}"; do
      [[ $1 == "${k%/}" || ($k == */ && $1 == "$k"*) ]] && return 0
    done
    return 1
  }
  holds_kept() {
    local k
    for k in "${kept[@]}"; do [[ $k == "$1"/* ]] && return 0; done
    return 1
  }
  has_content() {
    if [[ -d $1 ]]; then [[ -n $(find "$1" -mindepth 1 -not -type d -print -quit 2>/dev/null) ]]; else [[ -s $1 ]]; fi
  }
  size() {
    local s
    s=$(du -sh "$1" 2>/dev/null | cut -f1) || true
    echo "${s:-?}"
  }
  found() {
    jq -n --arg severity "$1" --arg path "$2" --arg finding "$3" --arg explanation "$4" \
      --arg evidence "$5" --arg remediation "$6" \
      '{severity: $severity, path: $path, finding: $finding, explanation: $explanation,
        evidence: $evidence, remediation: $remediation}'
  }

  {
    # "<unit> <DynamicUser> <state dirs...>" per service
    dirs=$(systemctl list-units --type=service --all --no-legend --plain 2>/dev/null | awk '{ print $1 }' |
      xargs -r systemctl show -p Id,DynamicUser,StateDirectory -- 2>/dev/null |
      awk -F= '/^Id=/ { id = $2 } /^DynamicUser=/ { dyn = $2 } /^StateDirectory=/ { sd = $2 }
        /^$/ { if (sd != "") print id, dyn, sd; id = dyn = sd = "" }
        END { if (sd != "") print id, dyn, sd }') || dirs=
    while read -r unit dyn rest; do
      [[ -n ${unit:-} ]] || continue
      for dir in $rest; do
        dir=${dir%%:*}
        p=/var/lib/$dir
        [[ $dyn == yes ]] && p=/var/lib/private/$dir
        [[ -z ${seen[$p]:-} ]] || continue
        seen[$p]=1
        if ! is_kept "$p" && ! is_kept "/var/lib/$dir" && [[ -e $root$p ]] && has_content "$root$p"; then
          # preservation sets a kept folder's owner and mode at every boot, so they're spelled out
          # unless they're its defaults; systemd refuses DynamicUser unless /var/lib/private is 0700
          read -r owner group mode < <(stat -c '%U %G %a' "$root$p")
          entry="\"$p\""
          if [[ $dyn == yes ]]; then
            entry="{ directory = \"$p\"; mode = \"0700\"; configureParent = true; parent.mode = \"0700\"; }"
          elif [[ "$owner $group $mode" != "root root 755" ]]; then
            entry="{ directory = \"$p\"; user = \"$owner\"; group = \"$group\"; mode = \"0$mode\"; }"
          fi
          found warning "$p" "$unit keeps its state in $p ($(size "$root$p")), which isn't kept, so it starts over at every boot" \
            "the service tells systemd this is its state, and it has files in it now" \
            "StateDirectory=$dir in $unit; it's on / and not in /etc/ephemeral/kept.json" \
            "to keep it, add $entry to preservation.preserveAt.\"/persist\".directories, as in /etc/ephemeral/docs/persistence.md"
        fi
      done
    done <<<"$dirs"

    for d in "$root"/var/lib/* "$root"/var/lib/private/*; do
      p=${d#"$root"}
      [[ -e $d && ! -L $d && $p != /var/lib/private ]] || continue
      [[ -z ${seen[$p]:-} ]] || continue
      if is_kept "$p" || holds_kept "$p" || ! has_content "$d"; then continue; fi
      if jq -ne --arg p "$p" --argjson copied '[]' "$(rebuilt_jq)"' $p | rebuilt' >/dev/null; then
        found informational "$p" "$p ($(size "$d")) isn't kept, and the system makes it again" \
          "it's a cache, a log or something else that's only of use on this boot" \
          "nothing in /etc/ephemeral/kept.json covers it" "nothing to do"
        continue
      fi
      found informational "$p" "$p ($(size "$d")) isn't kept, so it's gone at the next boot, which is usually fine" \
        "no service says it's its state, so it's most likely made again when needed" \
        "it has files, and nothing in /etc/ephemeral/kept.json covers it" \
        "nothing to do, unless you know it matters; then keep it as in /etc/ephemeral/docs/persistence.md"
    done

    for d in "$root"/persist/var/lib/* "$root"/persist/var/lib/private/*; do
      p=${d#"$root"/persist}
      [[ -e $d && $p != /var/lib/private ]] || continue
      is_kept "$p" || holds_kept "$p" && continue
      found warning "/persist$p" "/persist$p ($(size "$d")) is still on disk, but this system doesn't keep $p any more, so nothing sees it" \
        "it was kept by a feature that's off now, or by an entry that's gone" \
        "nothing in /etc/ephemeral/kept.json is $p or in it" \
        "if you won't turn it back on: sudo rm -rf /persist$p"
    done
  } | jq -s .
}

persistence_usage() {
  cat <<'USAGE'
ephemeral doctor persistence [--summary | --path PATH... | --audit] [--json]

In a terminal, with nothing: an explorer of what survives a reboot. Otherwise, or with
--summary: what the config keeps, and how this machine has it now.

  --path PATH      what happens to PATH at a reboot, and whether it's backed up
  --audit          what isn't set up as the config says, or isn't kept and may matter;
                   exits 1 when something is wrong (CRITICAL)
  --json           the same, as JSON (/etc/ephemeral/docs/persistence.md describes the fields)
  --children DIR   DIR and what's directly in it, as JSON; what the explorer reads

PERSISTENT  on /persist, mounted or linked from it, or on /nix, /var/log or /boot
EPHEMERAL   reset at every boot, or held in memory
MIXED       a folder that holds both kept and reset things
UNKNOWN     another disk, a network share, firmware storage, or something it can't read
UNVERIFIED  declared as kept, but not set up that way now

It only reads. Run it with sudo to see into folders only root can read.
USAGE
}

# the paths the summary and the audit look at: what's declared, the folders that hold it and
# the configured file systems, and for the audit the copies on /persist too
persist_overview_paths() {
  jq -j --argjson audit "$2" '
    ([.entries[].path] + [.filesystems[].mountPoint] + ["/"]) as $p
    | ($p | map(. as $x | ($x | split("/")) as $s | range(1; $s | length) | $s[0:.] | join("/")
        | if . == "" then "/" else . end)) as $up
    | ($p + $up + (if $audit then [.entries[] | .path as $x | "/persist" + $x] else [] end))
    | unique | .[] | . + "\u0000"' "$1/kept.json"
}

# DIR and up to 2000 of the paths directly in it, sorted; says in meta.json when there are more
persist_children() {
  local root=${EPHEMERAL_ROOT:-} dir=$1 work=$2 n
  local -a kids=()
  mapfile -d '' -t kids < <(find "$root$dir" -mindepth 1 -maxdepth 1 -print0 2>/dev/null | sort -z | head -z -n 2001)
  n=${#kids[@]}
  ((n <= 2000)) || kids=("${kids[@]:0:2000}")
  jq --argjson t "$((n > 2000))" '.truncated = ($t == 1)' "$work/meta.json" >"$work/meta.new" &&
    mv "$work/meta.new" "$work/meta.json"
  printf '%s\0' "$dir"
  ((${#kids[@]} == 0)) || printf '%s\0' "${kids[@]#"$root"}"
}

persistence() {
  local root=${EPHEMERAL_ROOT:-} json=0 audit=0 summary=0 children="" work code
  local -a paths=()
  while (($#)); do
    case $1 in
      --audit) audit=1 ;;
      --json) json=1 ;;
      --summary) summary=1 ;;
      --path)
        [[ -n ${2:-} ]] || usage_error
        paths+=("$2")
        shift
        ;;
      --children)
        [[ -n ${2:-} ]] || usage_error
        children=$2
        shift
        ;;
      -h | --help)
        persistence_usage
        exit 0
        ;;
      *) usage_error ;;
    esac
    shift
  done
  if ((! json && ! audit && ! summary)) && [[ -z $children && ${#paths[@]} -eq 0 && -t 0 && -t 1 ]] &&
    command -v ephemeral >/dev/null; then
    exec ephemeral persistence --engine "$0"
  fi
  [[ $EUID -eq 0 || $json -eq 1 || -n $children ]] || echo "Run it with sudo to see into folders only root can read." >&2

  work=$(mktemp -d)
  # before anything's read: a client that no longer wants the answer stops this at any moment
  # shellcheck disable=SC2064 # the folder is known now
  trap "rm -rf -- '$work'" EXIT
  persist_open "$work"
  jq --arg now "$(date -Is)" --arg release "$(cat "$root/etc/ephemeral/release" 2>/dev/null || echo unknown)" \
    --argjson audit "$audit" '. + {now: $now, release: $release, audit: ($audit == 1)}' \
    "$work/meta.json" >"$work/meta.new" && mv "$work/meta.new" "$work/meta.json"
  ((! audit)) || service_findings >"$work/extra.json"

  # to where they really are, and which can't be told
  local real_path real_path_why i
  local -a unresolved=()
  for i in "${!paths[@]}"; do
    real_path "${paths[i]}" "$work"
    paths[i]=$real_path
    [[ -z $real_path_why ]] || unresolved+=("$real_path" "$real_path_why")
  done
  if [[ -n $children ]]; then
    real_path "$children" "$work"
    children=$real_path
    if [[ -n $real_path_why ]]; then
      # nor can what is in it, so it goes alone
      unresolved+=("$real_path" "$real_path_why")
      paths=("$children") children="" json=1
    fi
  fi
  ((${#unresolved[@]} == 0)) ||
    printf '%s\0' "${unresolved[@]}" | jq -Rs 'split("\u0000") | [range(0; length - 1; 2) as $i | {(.[$i]): .[$i + 1]}] | add' >"$work/unresolved.json"

  if [[ -n $children ]]; then
    persist_children "$children" "$work"
  elif ((${#paths[@]})); then
    printf '%s\0' "${paths[@]}"
  else
    persist_overview_paths "$work" "$( ((audit)) && echo true || echo false)"
  fi | persist_classify "$work"

  if ((json)) || [[ -n $children ]]; then
    persist_run json "$work"
    ((! audit)) || (($(persist_run critical "$work") == 0)) || exit 1
  elif ((audit)); then
    echo "✗ CRITICAL  ! WARNING  · INFORMATIONAL  ? UNKNOWN" | console_symbols
    echo
    persist_run audit "$work" | console_symbols
    code=$(persist_run critical "$work")
    ((code == 0)) || exit 1
  elif ((${#paths[@]})); then
    persist_run details "$work" | console_symbols
  else
    persist_run summary "$work" | console_symbols
    echo
    persist_run tree "$work" | console_symbols
  fi
}

case ${1:-} in
  -h | --help)
    usage
    exit 0
    ;;
  audit)
    shift
    persistence --audit "$@"
    exit 0
    ;;
  persistence)
    shift
    persistence "$@"
    exit 0
    ;;
  kept)
    keeps=$(kept_json) || exit 1
    kept_records <<<"$keeps" | tr '\0' '\n'
    exit 0
    ;;
  lost)
    shift
    case ${1:-} in
      "") lost text ;;
      --json)
        limit=null
        if (($# > 1)); then
          [[ $# -eq 3 && $2 == --limit && $3 =~ ^[1-9][0-9]*$ ]] || usage_error
          limit=$3
        fi
        # with a limit, the ones worth a look come first
        lost json | jq -n --arg since "$(date -Is -d "@$(boot_time)")" --argjson limit "$limit" --argjson copied "$(etc_copied)" \
          "$(rebuilt_jq)"' def made: (.lossy? // .) | rebuilt;
          [inputs] | select(.[-1] | type == "object" and has("end")) | .[-1].end as $end | .[:-1] as $all
          | ($all | map(strings)) as $named | ($named | map(select(rebuilt))) as $rebuilt
          | (if $limit then (($named | map(select(rebuilt | not))) + $rebuilt)[:$limit] else $named end) as $paths
          | {version: 1, since: $since, complete: ($end == null), incomplete: $end, total: ($all | length),
             rebuilt_total: ($all | map(select(made)) | length), unlisted: (($all | length) - ($named | length)),
             $paths, rebuilt: ($paths | map(select(rebuilt)))}'
        ;;
      *) usage_error ;;
    esac
    exit 0
    ;;
  previous)
    shift
    previous "$@"
    exit 0
    ;;
  --fix-root-reset)
    fix_root_reset
    exit 0
    ;;
  --json)
    [[ $# -eq 1 || ($# -eq 2 && $2 == --offline) ]] || usage_error
    json=1
    [[ $# -eq 1 ]] || offline=1
    # only the JSON goes to stdout; a check's stray output would break it
    exec 3>&1 >/dev/null
    ;;
  "") ;;
  *) usage_error ;;
esac

# / is reset in the initrd; the check after boot says whether it happened
if systemctl cat root-reset-check.service >/dev/null 2>&1; then
  case $(systemctl is-active root-reset-check.service 2>/dev/null || true) in
    active) ok "/ was wiped at this boot" ;;
    failed) bad "/ wasn't wiped at this boot, so files outside the kept ones stay" "sudo ephemeral doctor --fix-root-reset" ;;
    *)
      waiting=1
      warn "/ hasn't been reset since this system was installed; it starts at the next boot"
      ;;
  esac
  if [[ -e /run/ephemeral/previous-root ]]; then
    previous_until=$(($(boot_time) + 86400))
    ok "the previous boot's / is kept until the next boot, or about $(date -d "@$previous_until" '+%a %H:%M'); sudo ephemeral doctor previous lists it"
  fi
fi

if findmnt /persist >/dev/null 2>&1; then
  used=$(percent_used /persist)
  if ((used >= 90)); then
    bad "/persist is $used% full" "sudo du -xsh /persist/home/* /persist/var/lib/* shows what's using it
snapshots hold deleted files for up to 4 weeks: /etc/ephemeral/docs/troubleshooting.md, under \"The disk is full\", has how to free them"
  else
    ok "/persist is mounted, $used% used"
  fi
else
  bad "/persist isn't mounted, so nothing is being kept" "journalctl -b -u persist.mount"
fi

used=$(percent_used /nix)
generations=$(find /nix/var/nix/profiles -maxdepth 1 -name 'system-*-link' 2>/dev/null | wc -l || true)
if ((used >= 90)); then
  warn "/nix is $used% full, holding $generations systems" "sudo nix-collect-garbage --delete-older-than 14d"
else
  ok "/nix is $used% used; it holds $generations systems, and the boot menu offers the newest five"
fi

failed=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{ print $1 }' | paste -sd ' ')
# run with sudo there's no user session to ask, and systemctl --user failing would stop the script
user_failed=
if [[ $EUID -ne 0 ]]; then
  user_failed=$(systemctl --user --failed --no-legend --plain 2>/dev/null | awk '{ print $1 }' | paste -sd ' ') || user_failed=
fi
if [[ -n $failed$user_failed ]]; then
  for unit in $failed; do bad "$unit failed" "journalctl -b -u $unit"; done
  for unit in $user_failed; do bad "$unit failed (yours)" "journalctl --user -b -u $unit"; done
else
  ok "no service has failed"
fi

if systemctl cat snapper-timeline.timer >/dev/null 2>&1; then
  # the timer's, since the service forgets its last run at a reboot
  last=$(systemctl show snapper-timeline.timer -p LastTriggerUSec --value)
  if [[ -z $last ]]; then
    waiting=1
    warn "no snapshot of /persist yet; the first comes within the hour"
  else
    age=$((($(date +%s) - $(date -d "$last" +%s)) / 60))
    # as in the panel: not in the first hour after a boot, before snapper has caught up
    if ((age > 180 && $(date +%s) - $(boot_time) > 3600)); then
      bad "the last snapshot of /persist was taken $age minutes ago; they're hourly" "systemctl status snapper-timeline.service"
    else
      ok "the last snapshot of /persist is $age minutes old"
    fi
  fi
fi

for file in settings.json apps.json smb-shares.json backup.json; do
  [[ -r $flake/$file ]] || continue
  # jq's message has the line
  why=$(jq empty "$flake/$file" 2>&1) ||
    bad "$flake/$file isn't valid JSON, so nothing can be rebuilt: $why" \
      "fix it, or bring back an older one: ephemeral snapshot restore $flake/$file"
done

if [[ -r $flake/flake.nix ]]; then
  pinned=$(pinned_release "$flake")
  latest=
  [[ -n $offline ]] || latest=$(latest_release)
  if [[ -z $pinned ]]; then
    ok "the config pins its own release of $(release_repo)"
  elif [[ -z $latest && -z $offline ]] && has_route && ! names_resolve; then
    # only looked at when GitHub didn't answer, so a working machine asks nothing more
    bad "the config is on $pinned, but names don't resolve though there's a network, so updates can't download anything" \
      "ephemeral dns sets a new Control D id or turns it off, and ephemeral setup picks other DNS
/etc/ephemeral/docs/troubleshooting.md has a way round it until the next boot"
  elif [[ -z $latest ]]; then
    ok "the config is on $pinned (offline, so not compared with the newest)"
  elif is_newer "$latest" "$pinned"; then
    warn "the config is on $pinned; $latest is out" "ephemeral update"
  else
    ok "the config is on $pinned, the newest release"
  fi
  # whatever the newest release is: if releases stop, this is what notices
  built=$(nixpkgs_build "${EPHEMERAL_ROOT:-}/run/current-system" | sed -nE 's/^[0-9]+\.[0-9]+\.([0-9]{8})\..*/\1/p')
  if [[ -n $built ]]; then
    age=$((($(date +%s) - $(date -d "$built" +%s)) / 86400))
    if ((age > 30)); then
      warn "the running system's packages are from $(date -d "$built" +%F), $age days ago, so newer security fixes are missing" \
        "ephemeral update, and a reboot if it asks for one"
    fi
  fi
  secrets=$(secret_files "$flake")
  if [[ -n $secrets ]]; then
    bad "files that look like secrets are in $flake, and a rebuild copies them where any user can read them" \
      "move them out: $(printf '%s' "$secrets" | paste -sd ' ')"
  else
    ok "no secret files in $flake"
  fi
else
  bad "can't read $flake" "sudo chmod 755 $flake"
fi

if [[ -s $header_marker ]]; then
  made=$(cut -d' ' -f1 "$header_marker")
  # a backup holds the keys as they were: after a new passphrase or TPM PIN it no longer matches
  # the disk, and it still opens with the old passphrase
  if [[ $EUID -ne 0 ]]; then
    ok "LUKS header backed up $made (sudo ephemeral doctor checks it still matches the disk)"
  elif [[ ! -s $header_marker.keys ]]; then
    ok "LUKS header backed up $made, before ephemeral doctor could tell whether it still matches the disk"
  elif [[ $(luks_keys_fingerprint "$(luks_device)" 2>/dev/null) == "$(<"$header_marker.keys")" ]]; then
    ok "LUKS header backed up $made, and it still matches the disk"
  else
    warn "the disk's passphrase or TPM PIN changed after the LUKS header backup of $made, which still opens with the old passphrase" \
      "ephemeral backup header to a stick for a new one, then destroy the old copies"
  fi
else
  warn "no LUKS header backup made on this machine; without one, a damaged header loses the whole disk" \
    "ephemeral backup header /run/media/$USER/<stick>/luks-header.img"
fi

if [[ -e ${EPHEMERAL_ROOT:-}/etc/ephemeral/secure-boot ]]; then
  if secure_boot_on; then
    # only this machine's key signs Limine, so a boot with it on means that key is trusted
    ok "Secure Boot is on, with this machine's keys"
    if [[ -z $(efi_flag SecureBoot) ]]; then
      warn "the firmware hides its Secure Boot variables from Linux at this boot, so the revocation list (dbx) can't be checked" \
        "nothing to fix for Secure Boot itself; bootctl says \"unsupported\" for the same reason (/etc/ephemeral/docs/troubleshooting.md)"
    elif dbx_empty; then
      warn "the firmware has no list of revoked bootloaders (dbx), so ones Microsoft has revoked still start" \
        "fwupdmgr refresh && fwupdmgr update"
    fi
  elif [[ $(efi_flag SetupMode) == 1 ]]; then
    warn "the firmware is in Setup Mode, waiting for this machine's keys" \
      "ephemeral update puts them in; then turn Secure Boot on in the firmware (/etc/ephemeral/docs/security.md)"
  elif [[ -z $(efi_flag SetupMode) ]]; then
    warn "the firmware doesn't report Secure Boot at all, so the keys can't be enrolled" \
      "look in its Secure Boot settings for Secure Boot being turned off or hidden altogether (/etc/ephemeral/docs/troubleshooting.md)"
  else
    warn "secureBoot is on in settings.json, but Secure Boot is off in the firmware" \
      "if the keys are enrolled, turn it on in the firmware; if not, see /etc/ephemeral/docs/security.md"
  fi
fi

if [[ -s ${EPHEMERAL_ROOT:-}/etc/ephemeral/battery-charge-limit ]]; then
  limit=$(<"${EPHEMERAL_ROOT:-}/etc/ephemeral/battery-charge-limit")
  thresholds=$(cat "${EPHEMERAL_ROOT:-}"/sys/class/power_supply/BAT*/charge_control_end_threshold 2>/dev/null) || thresholds=
  if [[ -z $thresholds ]]; then
    warn "batteryChargeLimit is $limit, but this machine's firmware doesn't let the kernel limit charging, so it charges to 100%" \
      "remove batteryChargeLimit from settings.json, or look for a charging setting in the firmware"
  elif grep -qvx "$limit" <<<"$thresholds"; then
    warn "batteryChargeLimit is $limit, but the battery stops at $(paste -sd ' ' <<<"$thresholds")%; some firmware only takes certain values" \
      "sudo udevadm trigger -s power_supply, or try 80 or 60"
  else
    ok "the battery stops charging at $limit%"
  fi
fi

if [[ -e ${EPHEMERAL_ROOT:-}/etc/ephemeral/tpm-unlock ]]; then
  if ! secure_boot_on; then
    # the TPM key is bound to Secure Boot being on, so it can't match
    bad "the disk is set to unlock with the TPM, but Secure Boot is off, so the PIN can't unlock it and every boot asks for the passphrase after it" \
      "turn Secure Boot on in the firmware (/etc/ephemeral/docs/security.md)"
  elif [[ $EUID -ne 0 ]]; then
    ok "the disk unlocks with the TPM and a PIN (sudo ephemeral doctor checks the disk's TPM slot)"
  # read whole first: grep -q stopping early would fail luksDump, which pipefail counts
  elif grep -q systemd-tpm2 <<<"$(sudo cryptsetup luksDump "$(luks_device)" 2>/dev/null)"; then
    ok "the disk unlocks with the TPM and a PIN, with the passphrase as the fallback"
  else
    bad "the disk is set to unlock with the TPM, but it has no TPM slot, so every boot asks for the passphrase" \
      "ephemeral setup, and pick the TPM PIN"
  fi
fi

if [[ -e ${EPHEMERAL_ROOT:-}/etc/ephemeral/server ]]; then
  # shellcheck disable=SC2154 # initrd_ssh_boot_key comes from the prelude
  boot_key=${EPHEMERAL_ROOT:-}$initrd_ssh_boot_key
  start=
  if [[ ! -x $(dirname "$boot_key") ]]; then
    ok "this server can be unlocked over SSH at boot (sudo ephemeral doctor checks its key)"
  elif [[ ! -s $boot_key ]]; then
    bad "there's no key for unlocking this server over SSH at boot, so it only unlocks at the keyboard" "ephemeral update"
  else
    IFS= read -r -n 10 start <"$boot_key" || true
    if [[ $start != -----BEGIN ]]; then
      ok "this server can be unlocked over SSH at boot, with its key sealed to the TPM"
    elif secure_boot_on && tpm_present; then
      warn "the key for unlocking this server over SSH at boot isn't sealed to the TPM, so anyone with the disk can read it from the boot partition" \
        "ephemeral update"
    else
      ok "this server can be unlocked over SSH at boot (its key isn't sealed: that needs Secure Boot and a TPM)"
    fi
  fi
fi

# backups.nix writes borgmatic's config only when backup.json has a repository
if [[ -e ${EPHEMERAL_ROOT:-}/etc/borgmatic/config.yaml ]]; then
  # shellcheck disable=SC2154 # backup_dir comes from the prelude
  borg_dir=${EPHEMERAL_ROOT:-}$backup_dir
  last=$(last_backup)
  if [[ -x $borg_dir ]] && [[ ! -s $borg_dir/passphrase || ! -s $borg_dir/ssh_key ]]; then
    bad "scheduled backups are on, but their passphrase or SSH key is missing, so they can't run" "ephemeral backup setup"
  elif systemctl is-failed --quiet borgmatic.service 2>/dev/null; then
    warn "the last scheduled backup failed" "journalctl -u borgmatic"
  elif [[ -z $last ]]; then
    warn "scheduled backups are on, but none has finished yet" "sudo systemctl start borgmatic, plugged in; journalctl -u borgmatic says how it went"
  else
    age=$((($(date +%s) - $(date -d "$last" +%s)) / 86400))
    if ((age >= 3)); then
      warn "the last scheduled backup finished $age days ago; they're skipped on battery" "sudo systemctl start borgmatic, plugged in"
    else
      ok "scheduled backups are on, and the last one finished $(date -d "$last" '+%a %F %H:%M')"
    fi
  fi
fi

# picked.nix adds the timer on a full system with a desktop, unless flatpakUpdates is off
if [[ -e ${EPHEMERAL_ROOT:-}/etc/systemd/user/flatpak-update.timer ]]; then
  if systemctl is-failed --user --quiet flatpak-update.service 2>/dev/null; then
    warn "the last weekly Flatpak update failed" "journalctl --user -u flatpak-update"
  else
    ok "Flatpak apps are updated once a week"
  fi
fi

# only reads the list fwupd-refresh.timer downloads; installing stays a choice, since a firmware
# update must not be cut off, and can change what the TPM PIN is bound to
if command -v fwupdmgr >/dev/null; then
  status=0
  updates=$(timeout 30 fwupdmgr get-updates --json --no-unreported-check --no-metadata-check 2>/dev/null) || status=$?
  if ((status == 2)); then
    ok "no firmware updates waiting"
  elif ((status == 0)); then
    pending=$(jq -r '.Devices[]? | select((.Releases // []) != []) | "\(.Name) \(.Version) → \(.Releases[0].Version)"' <<<"$updates" 2>/dev/null || true)
    if [[ -n $pending ]]; then
      hint="fwupdmgr update, with the charger in and your work saved; most install while the machine restarts"
      if [[ -e ${EPHEMERAL_ROOT:-}/etc/ephemeral/tpm-unlock ]] &&
        jq -e '[.Devices[]? | select(.Plugin == "uefi_capsule" or .Plugin == "uefi_dbx")] != []' <<<"$updates" >/dev/null 2>&1; then
        hint+=$'\n'"after the system firmware or dbx update, the boot may ask for the passphrase instead of the PIN; then run ephemeral setup to enroll the PIN again"
      fi
      mapfile -t details <<<"$pending"
      warn "firmware updates are waiting:" "$hint"
    else
      ok "no firmware updates waiting"
    fi
  fi
fi

if systemctl is-active --quiet opensnitchd.service 2>/dev/null; then
  ok "OpenSnitch is on: a program has to be allowed before it connects out"
fi

if [[ -n $json ]]; then
  printf '%s\n' "${findings[@]}" |
    jq -s --argjson root "$((EUID == 0))" --arg until "${previous_until:+$(date -Is -d "@$previous_until")}" \
      '{version: 1, complete: ($root == 1), healthy: (map(select(.status == "failure")) == []),
        previous_root_until: (if $until == "" then null else $until end), checks: .}' >&3
fi
exit $((failures > 0))
