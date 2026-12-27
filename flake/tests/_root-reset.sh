# shellcheck shell=bash
# The reset's own script on a scratch btrfs disk, from every mix of root, root-new and root-prev it
# can find, with each command it runs failing or cut off in turn. root-reset.nix runs it in a VM.
# KEEP and WIPE are the script with keepPreviousRoot on and off, DISK the disk to format. SHARD is
# "0 of 4" for the first of four machines that share the work.
set -uo pipefail

btrfs=$(type -P btrfs) top=/top state=/fault
export FAULT_AT=0 FAULT_KIND=''
boot_id=$(</proc/sys/kernel/random/boot_id)
bad=0 runs=0
read -r shard _ shards <<<"${SHARD:-0 of 1}"
part=0
carry=var/lib/carry
mkdir -p "$top" "$state/bin"
ln -sfn "$DISK" /dev/mapper/cryptroot

# Each command the reset runs is counted. The FAULT_AT-th fails, or takes the whole script down
# with it. What was written until then stays, so this shows nothing about writes a power cut loses.
# A copy gets part of the way first.
for cmd in btrfs cat cp mkdir mv rm sync touch; do
  cat >"$state/bin/$cmd" <<END
#!$BASH
n=\$((\$(<$state/count) + 1))
echo "\$n" >$state/count
if ((n != FAULT_AT)); then exec $(type -P "$cmd") "\$@"; fi
echo "$cmd \$*" >$state/hit
if [[ $cmd == cp ]]; then
  $(type -P cp) "\$@"
  $(type -P find) "\${@: -1}" -name second -delete
fi
[[ \$FAULT_KIND == cut ]] && kill -9 "\$(<$state/pid)"
exit 1
END
  chmod +x "$state/bin/$cmd"
done

# run SCRIPT: one boot's reset; its output and status are kept
run() {
  rm -rf "$state/hit" /run/ephemeral
  echo 0 >"$state/count"
  # shellcheck disable=SC2016
  PATH=$state/bin:$PATH "$BASH" -c 'echo $$ >"$1/pid"; exec "$2"' _ "$state" "$1" >"$state/log" 2>&1
  status=$?
  # what a cut leaves mounted
  while mountpoint -q /btrfs_tmp; do umount /btrfs_tmp || sleep 0.1; done
}

# open and close: look at the whole disk between boots
open() { mount -o subvolid=5 "$DISK" "$top"; }
close() { umount "$top"; }

# filled NAME WHAT: a root that was used, with a path that has been kept since
filled() {
  "$btrfs" -q subvolume create "$top/$1"
  "$btrfs" -q subvolume create "$top/$1/nested"
  echo stale >"$top/$1/.root-reset"
  touch "$top/$1/$2"
  mkdir -p "$top/$1/$carry"
  echo "$2" >"$top/$1/$carry/first"
  echo "$2" >"$top/$1/$carry/second"
  echo "$2" >"$top/$1/$carry.conf"
}

# disk "root new prev noblank": format it with those. The last boot's files are in root, or in
# root-prev when a reset was cut off before the new root was in place.
disk() {
  mkfs.btrfs -q -f "$DISK"
  open
  "$btrfs" -q subvolume create "$top/persist"
  # as the rebuild leaves them
  mkdir -p "$top/persist/$carry"
  : >"$top/persist/$carry.conf"
  if [[ $1 != *noblank* ]]; then
    "$btrfs" -q subvolume create "$top/blank"
    "$btrfs" -q subvolume snapshot -r "$top/blank" "$top/root-blank"
    "$btrfs" -q subvolume delete "$top/blank"
  fi
  [[ $1 != *root* ]] || filled root last
  if [[ $1 == *new* ]]; then
    "$btrfs" -q subvolume create "$top/root-new"
    touch "$top/root-new/stale"
  fi
  if [[ $1 == *prev* ]]; then
    if [[ $1 == *root* ]]; then filled root-prev older; else filled root-prev last; fi
  fi
  close
} >/dev/null

# received SUBVOLUME: give it the received UUID that btrfs receive does, as its owner can
# (BTRFS_IOC_SET_RECEIVED_SUBVOL, any 16 bytes)
received() {
  python3 -c 'import fcntl, os, sys
fcntl.ioctl(os.open(sys.argv[1], os.O_RDONLY), 0xC0C89425, bytearray(b"r" * 16 + bytes(184)))' "$1"
}

# mine: whether the next part of the work is this machine's
mine() { ((part++ % shards == shard)); }

check() { # what it should be, then the test
  local what=$1
  shift
  "$@" && return
  echo "FAILED: $case: $what (status $status, $(tail -n 1 "$state/log"))"
  bad=$((bad + 1))
}
no() { ! "$@"; }
complete() { [[ -s $top/persist/$carry/first && -s $top/persist/$carry/second && -s $top/persist/$carry.conf ]]; }
# a kept path has all of what was in it, or nothing and the old root still has it
whole() {
  [[ -s $top/persist/$carry/first && -s $top/persist/$carry/second ]] || {
    [[ -z $(ls -A "$top/persist/$carry") ]] &&
      [[ -s $top/root/$carry/second || -s $top/root-prev/$carry/second ]]
  }
}
is_new() { [[ -e $top/root && -e $top/root/.root-reset && ! -e $top/root/last && ! -e $top/root/stale ]]; }

# Whether the next reset has the last boot's files to keep. Once a new root is in place they go at
# the next boot, as they should.
note_last() {
  had_last=0
  if [[ -e $top/root/last || (! -e $top/root && -e $top/root-prev/last) ]]; then had_last=1; fi
}

# after_clean KEEP: what one undisturbed reset leaves
after_clean() {
  check "the reset runs" [ "$status" = 0 ]
  check "there's a new root" is_new
  check "the marker has this boot's id" [ "$(cat "$top/root/.root-reset" 2>&1)" = "$boot_id" ]
  check "root is writable" touch "$top/root/used"
  check "no root-new is left" no test -e "$top/root-new"
  check "nothing is left of a copy" [ -z "$(find "$top/persist" -name .carry-over)" ]
  if [[ $1 == 1 ]]; then
    if [[ $had_last == 1 ]]; then check "root-prev has the last boot's files" test -e "$top/root-prev/last"; fi
    if [[ -e $top/root-prev ]]; then check "the cleanup is told of root-prev" test -e /run/ephemeral/previous-root; fi
  else
    check "no root-prev is left" no test -e "$top/root-prev"
  fi
  check "nothing older is left" no test -e "$top/root-prev/older"
}

scenario() { # KEEP STATE KIND AT
  local keep=$1 start=$2 script=$WIPE
  FAULT_KIND=$3 FAULT_AT=$4
  # shellcheck disable=SC2153 # KEEP is the script, keep the setting
  [[ $keep == 0 ]] || script=$KEEP
  runs=$((runs + 1))
  disk "$start"
  run "$script"
  hit=$(cat "$state/hit" 2>/dev/null)
  case="keep=$keep, from [$start], $FAULT_KIND at $FAULT_AT ($hit)"
  [[ -n $hit ]] || return 1

  open
  if [[ $FAULT_KIND == fail ]]; then
    # The boot goes on. With no root to begin with, nothing helps when putting one there fails.
    if [[ $start == *root* || ! $hit =~ ^(mkdir\ -p\ /btrfs_tmp$|mv\ .*/root$) ]]; then
      check "there's a root to boot" test -e "$top/root"
    fi
    if [[ $status == 0 ]]; then check "a reset that says it worked has" is_new; fi
  fi
  if [[ $start == *root* || $start == *prev* ]]; then
    check "a newly kept path is whole" whole
    if [[ $keep == 1 ]]; then
      check "the last boot's files are still there" [ -e "$top/root/last" -o -e "$top/root-prev/last" ]
    fi
  fi
  note_last
  close

  FAULT_AT=0
  run "$script"
  open
  after_clean "$keep"
  if [[ $start == *root* || $start == *prev* ]]; then check "a newly kept path is complete" complete; fi
  touch "$top/root/last"
  close

  had_last=1
  run "$script"
  open
  after_clean "$keep"
  close
}

for keep in 1 0; do
  for start in "root" "root prev" "root new" "root new prev" "new prev" "new" "prev"; do
    mine || continue
    for kind in fail cut; do
      at=1
      while scenario "$keep" "$start" "$kind" "$at"; do at=$((at + 1)); done
    done
    # the last one ran to its end with no fault
    case="keep=$keep, from [$start], undisturbed"
    had_last=1
    [[ $start != new ]] || had_last=0
    open
    after_clean "$keep"
    if [[ $start != new ]]; then check "a newly kept path is complete" complete; fi
    close
  done

  script=$WIPE
  # shellcheck disable=SC2153 # KEEP is the script, keep the setting
  [[ $keep == 0 ]] || script=$KEEP

  # Subvolumes made by hand under /persist: the kept path itself, the folder it's in, or both. The
  # path has to stay what it was, whether or not a step fails.
  for made in "$carry" "${carry%/*}" "${carry%/*} $carry"; do
    mine || continue
    for kind in fail cut; do
      at=1
      while :; do
        disk "root"
        open
        rm -rf "$top/persist/var"
        for path in $made; do
          mkdir -p "$top/persist/${path%/*}"
          "$btrfs" -q subvolume create "$top/persist/$path"
        done
        mkdir -p "$top/persist/$carry"
        inode=$(stat -c %i "$top/persist/$carry")
        close
        runs=$((runs + 1))
        FAULT_KIND=$kind FAULT_AT=$at
        run "$script"
        hit=$(cat "$state/hit" 2>/dev/null)
        case="keep=$keep, subvolumes [$made], $kind at $at ($hit)"
        FAULT_AT=0
        open
        check "there's a root to boot" test -e "$top/root"
        check "a newly kept path is whole" whole
        note_last
        close
        [[ -z $hit ]] || run "$script"
        open
        after_clean "$keep"
        check "a newly kept path is complete" complete
        if [[ $inode == 256 ]]; then
          check "it's still a subvolume" [ "$(stat -c %i "$top/persist/$carry")" = 256 ]
        fi
        close
        [[ -n $hit ]] || break
        at=$((at + 1))
      done
    done
  done

  mine || continue
  FAULT_AT=0

  case="keep=$keep, from nothing" had_last=0
  disk ""
  run "$script"
  open
  after_clean "$keep"
  close

  for start in "root" "root new prev" "new prev" "new" "prev"; do
    case="keep=$keep, from [$start], no root-blank"
    disk "$start noblank"
    run "$script"
    check "the reset fails" [ "$status" != 0 ]
    open
    check "there's a root to boot" test -e "$top/root"
    if [[ $start != new ]]; then check "it's the last boot's" test -e "$top/root/last"; fi
    close
  done

  # Read-only subvolumes with others inside them, in the last boot's root and the one before, with
  # names made to look like another line of btrfs's list, and links that lead out of the root
  case="keep=$keep, read-only subvolumes"
  disk "root prev"
  open
  for left in root root-prev; do
    "$btrfs" -q subvolume create "$top/$left/nested/a b"
    "$btrfs" -q subvolume create "$top/$left/nested/a b/deeper"
    "$btrfs" property set -ts "$top/$left/nested/a b" ro true
    "$btrfs" property set -ts "$top/$left/nested" ro true
    for name in $'line\nID 256 gen 1 top level 5 path root-prev' 'space ' received; do
      mkdir -p "$top/$left/$name"
      "$btrfs" -q subvolume create "$top/$left/$name/outer"
      "$btrfs" -q subvolume create "$top/$left/$name/outer/inner"
      "$btrfs" -q subvolume create "$top/$left/$name/outer/inner "
      "$btrfs" property set -ts "$top/$left/$name/outer" ro true
    done
    # what btrfs receive leaves, which needs -f
    "$btrfs" -q subvolume create "$top/$left/sent"
    "$btrfs" -q subvolume create "$top/$left/sent/inner"
    received "$top/$left/sent"
    "$btrfs" property set -ts "$top/$left/sent" ro true
    ln -s ../root-blank "$top/$left/link"
    ln -s ../../root-blank "$top/$left/space /link"
    mkdir "$top/$left/"$'x\nID 999 gen 1 top level 5 path root-prev'
    "$btrfs" -q subvolume create "$top/$left/"$'x\nID 999 gen 1 top level 5 path root-prev/link'
  done
  had_last=1
  close
  for _ in 1 2; do
    run "$script"
    open
    after_clean "$keep"
    check "root-blank is still read-only" [ "$("$btrfs" property get -ts "$top/root-blank" ro)" = ro=true ]
    touch "$top/root/last"
    close
  done

  # A real copy that runs out of space, 40M with 20M free: a file made without copy-on-write can't
  # be reflinked into one with it.
  case="keep=$keep, disk full"
  disk "root prev"
  open
  touch "$top/root/$carry/second.big"
  chattr +C "$top/root/$carry/second.big"
  dd if=/dev/zero of="$top/root/$carry/second.big" bs=1M count=40 status=none
  sync -f "$top"
  free=$(df --output=avail -BM "$top" | tail -n 1 | tr -dc 0-9)
  dd if=/dev/zero of="$top/persist/var/filler" bs=1M count=$((free - 20)) status=none
  sync -f "$top"
  close
  run "$script"
  open
  echo "disk full, keep=$keep: status $status: $(tail -n 2 "$state/log" | paste -sd ' ')"
  check "the copy didn't fit" [ ! -e "$top/persist/$carry/second.big" -o "$status" != 0 ]
  check "there's a root to boot" test -e "$top/root"
  check "what didn't fit is still there" [ -e "$top/root/$carry/second.big" -o -e "$top/root-prev/$carry/second.big" ]
  check "none of it is under the kept path" [ -z "$(ls -A "$top/persist/$carry")" ]
  rm -f "$top/persist/var/filler"
  sync -f "$top"
  note_last
  close
  run "$script"
  open
  after_clean "$keep"
  check "with space again, the copy is complete" cmp -n 41943040 "$top/persist/$carry/second.big" /dev/zero
  close

  # Small files fill the metadata too, so even a rename can fail. With no root to begin with, there's
  # none until something is deleted, with the USB stick, but the last boot's files have to be there.
  for start in "root prev" "new prev"; do
    case="keep=$keep, from [$start], no room for metadata"
    disk "$start"
    open
    mkdir "$top/persist/var/filler"
    (cd "$top/persist/var/filler" && head -c 1G /dev/zero | split -b 2000 -a 5 - 2>/dev/null)
    sync -f "$top"
    close
    run "$script"
    open
    echo "$case: status $status: $(tail -n 2 "$state/log" | paste -sd ' ')"
    if [[ $start == *root* ]]; then check "there's a root to boot" test -e "$top/root"; fi
    check "the last boot's files are still there" [ -e "$top/root/last" -o -e "$top/root-prev/last" ]
    check "a newly kept path is whole" whole
    close
  done
done

echo "$runs interrupted resets, $bad checks failed"
# a machine with nothing to do would pass without having tested anything
((bad == 0 && runs > 0))
