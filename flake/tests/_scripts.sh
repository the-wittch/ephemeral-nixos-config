# shellcheck shell=bash
# shellcheck disable=SC2016 # the fakes are written out as they are, expanded when they run
# Runs the helper scripts against fake curl, nh, nix, sudo, systemctl, mkpasswd and chpasswd, and
# checks what they did. Called by flake/tests/scripts.nix with SCRIPTS pointing at scripts/
set -euo pipefail

work=$(mktemp -d)
fakes=$work/bin
mkdir -p "$fakes"
calls=$work/calls
export CALLS=$calls ROOT=$work/root KERNELS=$work/kernels
export PATH=$fakes:$PATH

fake() {
  printf '#!%s\n%s\n' "$(command -v bash)" "$2" >"$fakes/$1"
  chmod +x "$fakes/$1"
}
fake curl '[[ -z ${FAKE_OFFLINE:-} ]] || exit 7; printf "{\"tag_name\": \"%s\"}\n" "$FAKE_LATEST"'
# nh os build -o: with FAKE_NEW_DM set, the built system starts that display manager ("none" for
# no unit), with FAKE_NEW_DESKTOP it records that desktop, with FAKE_NEW_DRIVERS those graphics
# drivers, with FAKE_NEW_BUILD that nixpkgs build and with FAKE_NEW_KERNEL that kernel
fake nh 'echo "nh $*" >>"$CALLS"
if [[ "$1 $2" == "os build" && -n ${FAKE_NEW_DM:-} ]]; then
  args=("$@")
  for ((i = 0; i < ${#args[@]}; i++)); do [[ ${args[i]} == -o ]] && out=${args[i + 1]}; done
  mkdir -p "$out/etc/systemd/system" "$out/etc/ephemeral"
  [[ $FAKE_NEW_DM == none ]] || printf "ExecStart=/nix/store/x-%s/bin/%s --config x\n" "$FAKE_NEW_DM" "$FAKE_NEW_DM" >"$out/etc/systemd/system/display-manager.service"
  [[ -z ${FAKE_NEW_DESKTOP:-} ]] || echo "$FAKE_NEW_DESKTOP" >"$out/etc/ephemeral/desktop"
  [[ -z ${FAKE_NEW_DRIVERS:-} ]] || { mkdir -p "$out/etc/tmpfiles.d"; echo "L+ /run/opengl-driver - - - - $FAKE_NEW_DRIVERS" >"$out/etc/tmpfiles.d/graphics-driver.conf"; }
  [[ -z ${FAKE_NEW_BUILD:-} ]] || printf "BUILD_ID=\"%s\"\n" "$FAKE_NEW_BUILD" >"$out/etc/os-release"
  [[ -z ${FAKE_NEW_KERNEL:-} ]] || { mkdir -p "$KERNELS"; touch "$KERNELS/$FAKE_NEW_KERNEL"; ln -s "$KERNELS/$FAKE_NEW_KERNEL" "$out/kernel"; }
fi
exit 0'
fake nix 'echo "nix $*" >>"$CALLS"'
fake chpasswd 'echo "chpasswd $(cat)" >>"$CALLS"'
# runs the command as the test user, with /persist moved under $ROOT and install's owner dropped
fake sudo '
args=()
skip=0
for a in "$@"; do
  if ((skip)); then skip=0; continue; fi
  case $a in -o | -g) skip=1; continue ;; esac
  args+=("${a//\/persist/$ROOT/persist}")
done
[[ ${args[0]} == env ]] && args=("${args[@]:1}") && [[ ${args[0]} == PATH=* ]] && args=("${args[@]:1}")
exec "${args[@]}"'

failures=0
pass() { echo "ok: $1"; }
fail() {
  echo "FAIL: $1" >&2
  failures=$((failures + 1))
}

# scripts/lib on its own: runs the code with every library loaded, as the commands get them
lib() {
  bash -c "set -euo pipefail; $(cat "$PRELUDE"); $1" >"$work/out" 2>&1 </dev/null
}

tool() {
  {
    cat "$PRELUDE" "$SCRIPTS/$1.sh"
  } >"$work/$1"
  echo "$work/$1"
}
update=$(tool ephemeral-update)
passwd=$(tool ephemeral-passwd)

# answers on a terminal, as the scripts only ask when there is one
on_tty() {
  local input=$1
  shift
  printf '%b' "$input" | script -qec "$(printf '%q ' "$@")" /dev/null >"$work/out" 2>&1
}

flake_at() {
  rm -rf "$work/flake" && mkdir -p "$work/flake"
  printf 'inputs.ephemeral.url = "github:the-wittch/ephemeral-nixos-config/%s";\n' "$1" >"$work/flake/flake.nix"
  : >"$work/flake/flake.lock"
  : >"$calls"
}
pinned() { grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' "$work/flake/flake.nix"; }

export FLAKE_DIR=$work/flake HOME=$work/home

flake_at v4.0.0
FAKE_LATEST=v4.0.1 on_tty 'y\n' bash "$update" || true
if [[ $(pinned) == v4.0.1 ]] && grep -q 'nix flake update ephemeral' "$calls" && grep -q '^nh os switch' "$calls"; then
  pass "update: a newer release is offered, and yes moves the pin, updates the lock and rebuilds"
else fail "update: moving to a newer release"; fi

# a move that fails, in the lock update or the build, leaves the flake as it was and says so
for step in nix nh; do
  flake_at v4.0.0
  printf 'old lock\n' >"$work/flake/flake.lock"
  cp "$fakes/$step" "$work/fake-$step"
  fake "$step" 'echo "$(basename "$0") $*" >>"$CALLS"; [[ $(basename "$0") == nh ]] || { to=${*: -1}; echo new >"${to#path:}/flake.lock"; }; exit 1'
  code=0
  FAKE_LATEST=v4.0.1 on_tty 'y\n' bash "$update" || code=$?
  if ((code)) && [[ $(pinned) == v4.0.0 && $(<"$work/flake/flake.lock") == "old lock" ]] && grep -q 'stays on v4.0.0' "$work/out"; then
    pass "update: a move that fails in $step puts the release and the lock back"
  else fail "update: a move that fails in $step ($code): $(tail -c 300 "$work/out")"; fi
  mv "$work/fake-$step" "$fakes/$step"
done
# The release and the lock always go together: stopped at any point, or edited meanwhile
moving=$HOME/.local/state/ephemeral/moving
cp "$fakes/nix" "$work/fake-nix" && cp "$fakes/nh" "$work/fake-nh"
move() { # <fake nix> <fake nh> [environment]...
  fake nix 'to=${*: -1}; to=${to#path:}; ls -A "$to" >"$WORK/copied"; echo "new lock" >"$to/flake.lock"; '"$1"
  fake nh 'echo "nh $*" >>"$CALLS"; '"$2"
  flake_at v4.0.0
  echo "old lock" >"$work/flake/flake.lock"
  mkdir -p "$work/flake/modules" "$work/flake/.git" && echo mine >"$work/flake/modules/mine.nix"
  chmod 640 "$work/flake/flake.nix"
  code=0
  WORK=$work FAKE_LATEST=v4.0.1 on_tty 'y\n' bash "$update" || code=$?
}
again() { FAKE_OFFLINE=1 on_tty '' bash "$update" || true; }
at() { # <release> <lock>
  [[ $(pinned) == "$1" && $(<"$work/flake/flake.lock") == "$2" && $(<"$work/flake/modules/mine.nix") == mine && ! -e $moving &&
  $(stat -c %a "$work/flake/flake.nix") == 640 && $(find "$work/flake" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort | paste -sd ' ') == ".git flake.lock flake.nix modules" ]]
}
move '' ''
if ((code == 0)) && at v4.0.1 "new lock" && [[ $(paste -sd ' ' "$work/copied") == "flake.lock flake.nix modules" ]]; then
  pass "update: a move locks in a copy, and changes only flake.nix and flake.lock"
else fail "update: a move ($code): $(ls -lA "$work/flake") $(cat "$work/copied")"; fi
move 'exit 1' ''
if ((code)) && ! grep -q '^nh' "$calls" && at v4.0.0 "old lock" && again && grep -q '^nh os switch' "$calls" && at v4.0.0 "old lock"; then
  pass "update: a lock that fails switches nothing, and the old release still rebuilds offline"
else fail "update: a lock that fails ($code): $(tail -c 300 "$work/out")"; fi
move 'kill -INT $PPID $$' ''
if ((code)) && ! grep -q '^nh' "$calls" && at v4.0.0 "old lock"; then
  pass "update: stopped while it locks, nothing has changed"
else fail "update: stopped while it locks ($code): $(tail -c 300 "$work/out")"; fi
# killed between the two files, which is where a power cut would hurt most
fake mv '[[ ${*: -1} != "$FLAKE_DIR/flake.nix" ]] || { kill -KILL $PPID; exit 1; }; exec "$REAL_MV" "$@"'
REAL_MV=$(PATH=${PATH#*:} command -v mv) move '' ''
rm "$fakes/mv"
half="$(pinned) $(<"$work/flake/flake.lock")"
# the file it was about to rename
find "$work/flake" -name 'flake.nix.*' -delete
again
if [[ $half == "v4.0.0 new lock" ]] && at v4.0.0 "old lock" && grep -q "was cut off" "$work/out" && grep -q '^nh os switch' "$calls"; then
  pass "update: killed between the release and the lock, the next one goes back to both"
else fail "update: killed between the two ($half): $(tail -c 300 "$work/out")"; fi
move '' 'kill -KILL $PPID; sleep 1'
half="$(pinned) $(<"$work/flake/flake.lock")"
mv "$work/fake-nh" "$fakes/nh" && cp "$fakes/nh" "$work/fake-nh"
again
if [[ $half == "v4.0.1 new lock" ]] && at v4.0.0 "old lock"; then
  pass "update: killed while it builds, the next one goes back to the release that runs"
else fail "update: killed while it builds ($half): $(tail -c 300 "$work/out")"; fi
move 'echo "# mine" >>"$FLAKE_DIR/flake.nix"' ''
if ((code)) && ! grep -q '^nh' "$calls" && grep -q '^# mine' "$work/flake/flake.nix" && at v4.0.0 "old lock" && grep -q "changed meanwhile" "$work/out"; then
  pass "update: an edit made while it locks is kept, and nothing is moved"
else fail "update: an edit while it locks ($code): $(tail -c 300 "$work/out")"; fi
move '' 'echo "# mine" >>"$FLAKE_DIR/flake.nix"; exit 1'
kept=$(find "${moving%/*}" -name 'moving-*')
if ((code)) && grep -q '^# mine' "$work/flake/flake.nix" && at v4.0.1 "new lock" && [[ $(<"$kept/old/flake.lock") == "old lock" ]]; then
  pass "update: an edit made while a build fails is kept, with the files from before to go back to"
else fail "update: an edit while it builds ($code): $kept $(tail -c 300 "$work/out")"; fi
rm -rf "$kept"
mv "$work/fake-nix" "$fakes/nix" && mv "$work/fake-nh" "$fakes/nh"
# the new system is in, and only something after it failed: the pin has to stay with it
flake_at v4.0.0
rm -rf "$work/moved" && mkdir -p "$work/moved/nix/var/nix/profiles" "$work/moved/run"
mkdir "$work/moved/sys1" "$work/moved/sys2" && ln -s "$work/moved/sys1" "$work/moved/nix/var/nix/profiles/system"
cp "$fakes/nh" "$work/fake-nh"
fake nh '[[ $2 == build ]] || { ln -sfn "$EPHEMERAL_ROOT/sys2" "$EPHEMERAL_ROOT/nix/var/nix/profiles/system"; exit 1; }'
FAKE_LATEST=v4.0.1 EPHEMERAL_ROOT=$work/moved on_tty 'y\n' bash "$update" || true
mv "$work/fake-nh" "$fakes/nh"
if [[ $(pinned) == v4.0.1 ]] && grep -q 'v4.0.1 is installed, but' "$work/out"; then
  pass "update: once the new system is in, a failure after it keeps the new release"
else fail "update: a failure after the switch: $(tail -c 300 "$work/out")"; fi
# nh starts the new system first and only sets the next boot's when that went well
flake_at v4.0.0
ln -sfn "$work/moved/sys1" "$work/moved/nix/var/nix/profiles/system" && ln -sfn "$work/moved/sys1" "$work/moved/run/current-system"
cp "$fakes/nh" "$work/fake-nh"
fake nh '[[ $2 == build ]] || { ln -sfn "$EPHEMERAL_ROOT/sys2" "$EPHEMERAL_ROOT/run/current-system"; exit 1; }'
FAKE_LATEST=v4.0.1 EPHEMERAL_ROOT=$work/moved on_tty 'y\n' bash "$update" || true
mv "$work/fake-nh" "$fakes/nh"
if [[ $(pinned) == v4.0.0 ]] && grep -q 'the next boot starts v4.0.0 again' "$work/out" && ! grep -q -- --previous "$work/out"; then
  pass "update: a live switch that fails halfway goes back to the release the next boot starts"
else fail "update: a live switch that fails halfway: $(pinned) $(tail -c 300 "$work/out")"; fi

flake_at v4.0.0
FAKE_LATEST=v4.0.1 on_tty 'n\n' bash "$update" || true
if [[ $(pinned) == v4.0.0 ]] && ! grep -q 'flake update' "$calls" && grep -q '^nh os switch' "$calls"; then
  pass "update: no keeps the pin and still rebuilds"
else fail "update: saying no"; fi

# the arguments: --now anywhere, nothing it doesn't know, and nothing done before that's said
flake_at v4.0.0
wrong=0
for args in previous "--list junk" "--previous --as-installed" "--check --now" "--print-build-logs" "--now previous"; do
  code=0
  # shellcheck disable=SC2086 # one argument per word
  FAKE_LATEST=v4.0.1 on_tty 'y\n' bash "$update" $args || code=$?
  [[ $code == 2 && ! -s $calls && $(pinned) == v4.0.0 ]] || wrong=$((wrong + 1))
done
if ((wrong == 0)); then
  pass "update: refuses words it doesn't know and options that don't go together, before doing anything"
else fail "update: $wrong wrong arguments went through: $(cat "$calls")"; fi
for args in "--check --print-build-logs" "--check -- --print-build-logs" "-- --print-build-logs"; do
  : >"$calls"
  # shellcheck disable=SC2086
  bash "$update" $args >"$work/out" 2>&1 || true
  if grep -q '^nh os .* --print-build-logs$' "$calls"; then
    pass "update $args: nh gets its option"
  else fail "update $args: $(cat "$calls" "$work/out")"; fi
done

fake notify-send 'echo "notify-send $*" >>"$CALLS"'
flake_at v4.0.0
rm -f "$HOME/.local/state/ephemeral/release-notified"
FAKE_LATEST=v4.0.1 bash "$update" --notify
first=$(grep -c '^notify-send.*Ephemeral v4.0.1 is out' "$calls" || true)
FAKE_LATEST=v4.0.1 bash "$update" --notify
FAKE_LATEST=v4.0.0 bash "$update" --notify
FAKE_OFFLINE=1 bash "$update" --notify
if [[ $first == 1 && $(grep -c '^notify-send' "$calls") == 1 && $(pinned) == v4.0.0 ]] && ! grep -q '^nh' "$calls"; then
  pass "update --notify: says once that a newer release is out, nothing when it's the same or offline, and changes nothing"
else fail "update --notify: $(cat "$calls")"; fi
FAKE_LATEST=v4.0.2 bash "$update" --notify
if grep -q '^notify-send.*Ephemeral v4.0.2 is out' "$calls"; then
  pass "update --notify: the next release is announced again"
else fail "update --notify: v4.0.2 wasn't announced"; fi

for latest in v3.9.0 'v4.0.1; reboot' v4.0; do
  flake_at v4.0.0
  FAKE_LATEST=$latest on_tty 'y\n' bash "$update" || true
  if [[ $(pinned) == v4.0.0 ]] && ! grep -q 'is out' "$work/out"; then
    pass "update: $latest isn't offered"
  else fail "update: $latest was offered"; fi
done

flake_at v4.0.0
FAKE_LATEST=v5.0.0 on_tty 'n\n' bash "$update" || true
if grep -q 'new major version' "$work/out"; then
  pass "update: a new major version says to read its Breaking section"
else fail "update: no warning for a major version"; fi

flake_at v4.0.0
FAKE_OFFLINE=1 on_tty '' bash "$update" || true
if grep -q '^nh os switch' "$calls" && grep -q "Couldn't reach GitHub" "$work/out"; then
  pass "update: offline, it says so and rebuilds what's pinned"
else fail "update: offline"; fi

initrd_key=$ROOT/persist/etc/ssh/initrd/ssh_host_ed25519_key
flake_at v4.0.0
printf '{"server": false}\n' >"$work/flake/settings.json"
FAKE_OFFLINE=1 on_tty '' bash "$update" || true
first=
if [[ ! -e $initrd_key ]]; then
  printf '{"server": true}\n' >"$work/flake/settings.json"
  FAKE_OFFLINE=1 on_tty '' bash "$update" || true
  first=$(cat "$initrd_key.pub" 2>/dev/null) || true
  FAKE_OFFLINE=1 on_tty '' bash "$update" || true
fi
boot_key=$ROOT/persist/etc/ssh/initrd/boot-key
if [[ -n $first && $(stat -c %a "$initrd_key") == 600 && $(cat "$initrd_key.pub") == "$first" ]] &&
  cmp -s "$initrd_key" "$boot_key" && [[ $(stat -c %a "$boot_key") == 600 ]] && grep -q '^nh os switch' "$calls"; then
  pass "update: only a server gets a key for unlocking over SSH, made before the rebuild and kept after"
else fail "update: the key for unlocking a server over SSH"; fi

: >"$initrd_key"
FAKE_OFFLINE=1 on_tty '' bash "$update" || true
if [[ -s $initrd_key ]] && cmp -s "$initrd_key" "$boot_key"; then
  pass "update: an empty key for unlocking over SSH is made again"
else fail "update: an empty key for unlocking over SSH: $(tail -c 300 "$work/out")"; fi
first=$(cat "$initrd_key.pub")

fake systemd-creds 'echo "systemd-creds $*" >>"$CALLS"; printf "sealed %s\n" "${*: -2:1}" >"${*: -1}"'
sealing=$work/sealing
mkdir -p "$sealing/dev" "$sealing/sys/firmware/efi/efivars"
: >"$sealing/dev/tpmrm0"
printf '\x06\x00\x00\x00\x01' >"$sealing/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
EPHEMERAL_ROOT=$sealing FAKE_OFFLINE=1 on_tty '' bash "$update" || true
if grep -q -- '--with-key=tpm2 .*--tpm2-pcrs=7 --name=initrd-ssh-host-key' "$calls" &&
  [[ $(cat "$boot_key") == "sealed $ROOT/persist/etc/ssh/initrd/ssh_host_ed25519_key" ]] &&
  [[ $(cat "$initrd_key.pub") == "$first" ]] && ! grep -q 'PRIVATE KEY' "$boot_key"; then
  pass "update: with Secure Boot and a TPM, the boot copy of a server's key is sealed to PCR 7"
else fail "update: sealing the boot copy of a server's key"; fi

flake_at v4.0.0
mkdir -p "$work/flake/modules" && : >"$work/flake/modules/deploy.key"
if ! FAKE_LATEST=v4.0.0 on_tty '' bash "$update" && ! grep -q '^nh' "$calls" && grep -q 'deploy.key' "$work/out"; then
  pass "update: a key file in the flake stops the rebuild"
else fail "update: a key file in the flake was rebuilt into the store"; fi

flake_at v4.0.0
mkdir -p "$work/flake/.git" && printf '[remote "origin"]\n\turl = git@github.com:me/machine.git\n' >"$work/flake/.git/config"
printf '{ services.openssh.enable = true; }\n' >"$work/flake/plain.nix"
if FAKE_LATEST=v4.0.0 on_tty '' bash "$update" && grep -q '^nh os switch' "$calls"; then
  pass "update: an ssh remote and ordinary modules don't look like secrets"
else fail "update: a flake with nothing secret in it was refused"; fi

flake_at v4.0.0
mkdir -p "$work/flake/.git" && printf '[remote "origin"]\n\turl = https://me:ghp_token@github.com/me/machine.git\n' >"$work/flake/.git/config"
if ! FAKE_LATEST=v4.0.0 on_tty '' bash "$update" && ! grep -q '^nh' "$calls" && grep -q 'remote URL' "$work/out"; then
  pass "update: a token in a git remote URL stops the rebuild"
else fail "update: a git remote with a token in it was rebuilt into the store"; fi

# a built system that starts $2 (gdm through a start script, as NixOS has it) for desktop $3,
# with graphics drivers $4, nixpkgs build $5 and kernel $6
system_at() {
  local s=$1
  mkdir -p "$s/etc/systemd/system" "$s/etc/ephemeral" "$s/bin"
  case $2 in
    gdm)
      printf '#!/bin/sh\nexec /nix/store/x-gdm-51/bin/gdm\n' >"$s/bin/display-manager-start"
      printf 'ExecStart=%s/bin/display-manager-start \n' "$s" >"$s/etc/systemd/system/display-manager.service"
      ;;
    none) ;;
    *) printf 'ExecStart=/nix/store/x-%s/bin/%s --config x\n' "$2" "$2" >"$s/etc/systemd/system/display-manager.service" ;;
  esac
  [[ -z ${3:-} ]] || echo "$3" >"$s/etc/ephemeral/desktop"
  if [[ -n ${4:-} ]]; then
    mkdir -p "$s/etc/tmpfiles.d"
    echo "L+ /run/opengl-driver - - - - $4" >"$s/etc/tmpfiles.d/graphics-driver.conf"
  fi
  [[ -z ${5:-} ]] || printf 'BUILD_ID="%s"\n' "$5" >"$s/etc/os-release"
  if [[ -n ${6:-} ]]; then
    mkdir -p "$KERNELS" && touch "$KERNELS/$6"
    ln -s "$KERNELS/$6" "$s/kernel"
  fi
}
dms=$work/dms
rm -rf "$dms"
system_at "$dms/gdm" gdm gnome
system_at "$dms/greetd" greetd
system_at "$dms/none" none
system_at "$dms/other" lemurs
if bash -c "set -euo pipefail; $(cat "$PRELUDE"); [[ \$(display_manager '$dms/gdm') == gdm && \$(display_manager '$dms/greetd') == greetd && \$(display_manager '$dms/none') == none && \$(display_manager '$dms/other') == unknown ]]" >"$work/out" 2>&1 </dev/null; then
  pass "lib: display_manager reads gdm through its start script, greetd, none and an unknown one"
else fail "lib: display_manager: $(cat "$work/out")"; fi

# the shell commands go by the same light or dark as style.go, whose test has these cases too
shades=ok
while IFS='|' read -r theme fgbg want; do
  accent=$(EPHEMERAL_THEME=$theme COLORFGBG=$fgbg bash -c "$(cat "$PRELUDE"); printf %s \"\$colour_accent\"" 2>/dev/null)
  [[ $accent == "$want" ]] || shades="EPHEMERAL_THEME='$theme' COLORFGBG='$fgbg': accent $accent, not $want"
done <<'CASES'
||183
|15;0|183
|0;15|61
|0;7|61
|7;8|183
|7|61
|12;default;0|183
|nonsense|183
light|15;0|61
dark|0;15|183
auto|0;15|61
CASES
if [[ $shades == ok ]]; then pass "lib: light or dark from EPHEMERAL_THEME and COLORFGBG"; else fail "lib: $shades"; fi

# update from GNOME: to Umbriel's greetd it boots, to GNOME again it switches live
rm -rf "$work/live" && system_at "$work/live/run/current-system" gdm gnome
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=greetd FAKE_NEW_DESKTOP=umbriel EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" &&
  grep -q '^nh os build' "$calls" && grep -q '^nh os boot' "$calls" && ! grep -q '^nh os switch' "$calls" &&
  grep -q 'Reboot to start it' "$work/out"; then
  pass "update: a change of display manager is built for the next boot, not switched to live"
else fail "update to another display manager: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=gdm FAKE_NEW_DESKTOP=gnome EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" &&
  grep -q '^nh os switch' "$calls" && ! grep -q '^nh os boot' "$calls"; then
  pass "update: the same desktop switches live"
else fail "update with the same desktop: $(cat "$calls")"; fi
# niri to Umbriel: both greetd, but the desktop changes
rm -rf "$work/live" && system_at "$work/live/run/current-system" greetd niri
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=greetd FAKE_NEW_DESKTOP=umbriel EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" &&
  grep -q '^nh os boot' "$calls" && ! grep -q '^nh os switch' "$calls"; then
  pass "update: another desktop on the same display manager is built for the next boot too"
else fail "update from niri to Umbriel: $(cat "$calls")"; fi
# Umbriel to Umbriel with new Mesa: apps on the GPU would crash, so it waits for the next boot
rm -rf "$work/live" && system_at "$work/live/run/current-system" greetd umbriel /nix/store/x-graphics-drivers-1
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=greetd FAKE_NEW_DESKTOP=umbriel FAKE_NEW_DRIVERS=/nix/store/x-graphics-drivers-2 EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" &&
  grep -q '^nh os boot' "$calls" && ! grep -q '^nh os switch' "$calls" && grep -q 'graphics drivers' "$work/out"; then
  pass "update: new graphics drivers are built for the next boot"
else fail "update with new graphics drivers: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=greetd FAKE_NEW_DESKTOP=umbriel FAKE_NEW_DRIVERS=/nix/store/x-graphics-drivers-1 EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" &&
  grep -q '^nh os switch' "$calls" && ! grep -q '^nh os boot' "$calls"; then
  pass "update: the same graphics drivers switch live"
else fail "update with the same graphics drivers: $(cat "$calls")"; fi
# a new nixpkgs on a desktop waits for the next boot, unless --now; a server switches live
rm -rf "$work/live" && system_at "$work/live/run/current-system" greetd umbriel "" 26.11.1.aaa
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=greetd FAKE_NEW_DESKTOP=umbriel FAKE_NEW_BUILD=26.11.2.bbb EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" &&
  grep -q '^nh os boot' "$calls" && ! grep -q '^nh os switch' "$calls" && grep -q 'updates nixpkgs' "$work/out" && grep -q 'ephemeral update --now' "$work/out"; then
  pass "update: a new nixpkgs on a desktop is built for the next boot"
else fail "update with a new nixpkgs on a desktop: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=greetd FAKE_NEW_DESKTOP=umbriel FAKE_NEW_BUILD=26.11.2.bbb EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" --now &&
  grep -q '^nh os switch' "$calls" && ! grep -q '^nh os boot' "$calls" && grep -q 'Switching now as asked' "$work/out"; then
  pass "update --now switches live across a new nixpkgs, and says what may break"
else fail "update --now: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=greetd FAKE_NEW_DESKTOP=umbriel FAKE_NEW_BUILD=26.11.1.aaa EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" &&
  grep -q '^nh os switch' "$calls" && ! grep -q '^nh os boot' "$calls"; then
  pass "update: a config change on the same nixpkgs switches live"
else fail "update on the same nixpkgs: $(cat "$calls")"; fi
rm -rf "$work/live" && system_at "$work/live/run/current-system" none none "" 26.11.1.aaa
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=none FAKE_NEW_DESKTOP=none FAKE_NEW_BUILD=26.11.2.bbb EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" &&
  grep -q '^nh os switch' "$calls" && ! grep -q '^nh os boot' "$calls"; then
  pass "update: a new nixpkgs on a server without a desktop switches live"
else fail "update with a new nixpkgs on a server: $(cat "$calls")"; fi
# a path kept from now on: with something in it the switch waits, or an empty folder would cover it
kept_in() { # <system> <kind:path>...
  local s=$1
  shift
  printf '%s\n' "$@" | jq -Rn '{entries: [inputs | split(":") | {kind: .[0], path: .[1]}]}' >"$s/etc/ephemeral/kept.json"
}
newly() { lib "EPHEMERAL_ROOT='$work/keep' needs_reboot '$work/keep/a' '$work/keep/b' && [[ \$reboot_reason == *'$1'* ]]"; }
rm -rf "$work/keep" && system_at "$work/keep/a" none none && system_at "$work/keep/b" none none
mkdir -p "$work/keep/var/lib/"{app,empty,old} "$work/keep/home/alice/x" "$work/keep/etc"
touch "$work/keep/var/lib/app/state.db" "$work/keep/var/lib/old/f" "$work/keep/home/alice/x/f" "$work/keep/etc/none"
echo x >"$work/keep/etc/some"
kept_in "$work/keep/a" directory:/var/lib/old
kept_in "$work/keep/b" directory:/var/lib/old directory:/var/lib/empty directory:/var/lib/gone directory:/home/alice/x file:/etc/none
live=no
newly "" || live=yes
kept_in "$work/keep/b" directory:/var/lib/old directory:/var/lib/app
waits=no
newly /var/lib/app && waits=yes
kept_in "$work/keep/b" directory:/var/lib/old file:/etc/some
newly /etc/some || waits=no
if [[ $live == yes && $waits == yes ]]; then
  pass "update: keeping a path with something in it waits for the next boot; an empty, missing or already kept one doesn't"
else fail "update: newly kept paths (live=$live waits=$waits): $(cat "$work/out")"; fi

# a live switch can't change the running kernel, so it says when a new one waits for a reboot
rm -rf "$work/live" && system_at "$work/live/run/current-system" none none "" "" linux-1
ln -s current-system "$work/live/run/booted-system"
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=none FAKE_NEW_DESKTOP=none FAKE_NEW_KERNEL=linux-2 EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" &&
  grep -q '^nh os switch' "$calls" && grep -q 'new kernel starts at the next reboot' "$work/out"; then
  pass "update: a live switch to a new kernel says it starts at the next reboot"
else fail "update with a new kernel: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
flake_at v4.0.0
if FAKE_OFFLINE=1 FAKE_NEW_DM=none FAKE_NEW_DESKTOP=none FAKE_NEW_KERNEL=linux-1 EPHEMERAL_ROOT=$work/live on_tty '' bash "$update" &&
  ! grep -q 'new kernel' "$work/out"; then
  pass "update: the same kernel isn't mentioned"
else fail "update with the same kernel: $(tail -c 300 "$work/out")"; fi

# --previous across a change of desktop: system 1 had GNOME, 2 (running) has Umbriel
fake nix-env 'echo "nix-env $*" >>"$CALLS"'
prev() { # PREV_BOOT: how switch-to-configuration ends
  rm -rf "$work/gens" && mkdir -p "$work/gens/nix/var/nix/profiles" "$work/gens/run"
  system_at "$work/gens/sys1" "$1" "$2" "${3:-}" "${5:-}"
  system_at "$work/gens/sys2" greetd umbriel "${4:-}" "${6:-}"
  printf '#!%s\necho "switch-to-configuration $*" >>"$CALLS"\nexit %s\n' "$(command -v bash)" "${PREV_BOOT:-0}" >"$work/gens/sys1/bin/switch-to-configuration"
  chmod +x "$work/gens/sys1/bin/switch-to-configuration"
  ln -s "$work/gens/sys1" "$work/gens/nix/var/nix/profiles/system-1-link"
  ln -s "$work/gens/sys2" "$work/gens/nix/var/nix/profiles/system-2-link"
  ln -s system-2-link "$work/gens/nix/var/nix/profiles/system"
  ln -s "$work/gens/sys2" "$work/gens/run/current-system"
  : >"$calls"
  if [[ -n ${PREV_ANSWER:-} ]]; then
    EPHEMERAL_ROOT=$work/gens on_tty "$PREV_ANSWER\n" bash "$update" --previous
  else
    EPHEMERAL_ROOT=$work/gens bash "$update" --previous ${PREV_NOW:+--now} >"$work/out" 2>&1
  fi
}
if prev gdm gnome && grep -q 'nix-env --profile /nix/var/nix/profiles/system --switch-generation 1' "$calls" &&
  grep -q 'switch-to-configuration boot' "$calls" && ! grep -q '^nh os rollback' "$calls"; then
  pass "update --previous to another desktop makes it the system for the next boot"
else fail "update --previous across desktops: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
if PREV_ANSWER=n prev gdm gnome && [[ ! -s $calls ]] && grep -q 'Go back to system 1' "$work/out" &&
  PREV_ANSWER=y prev gdm gnome && grep -q 'switch-to-configuration boot' "$calls"; then
  pass "update --previous asks first in a terminal"
else fail "update --previous in a terminal: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
if ! PREV_BOOT=1 prev gdm gnome && [[ $(grep '^nix-env' "$calls" | tail -n 1) == *"--switch-generation 2" ]] &&
  grep -q 'system 2 still starts' "$work/out"; then
  pass "update --previous: when the boot menu can't be changed, the system it was on stays the current one"
else fail "update --previous with a failing boot menu: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
if prev greetd umbriel && grep -q '^nh os rollback' "$calls" && ! grep -q 'switch-to-configuration' "$calls"; then
  pass "update --previous to the same desktop rolls back live"
else fail "update --previous on the same desktop: $(cat "$calls")"; fi
if prev greetd umbriel /nix/store/x-graphics-drivers-1 /nix/store/x-graphics-drivers-2 &&
  grep -q 'switch-to-configuration boot' "$calls" && ! grep -q '^nh os rollback' "$calls" && grep -q 'graphics drivers' "$work/out"; then
  pass "update --previous to other graphics drivers makes it the system for the next boot"
else fail "update --previous across graphics drivers: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
if prev greetd umbriel "" "" 26.11.1.aaa 26.11.2.bbb && grep -q 'switch-to-configuration boot' "$calls" &&
  ! grep -q '^nh os rollback' "$calls" && grep -q 'updates nixpkgs' "$work/out"; then
  pass "update --previous to another nixpkgs on a desktop makes it the system for the next boot"
else fail "update --previous across nixpkgs: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
if PREV_NOW=1 prev greetd umbriel "" "" 26.11.1.aaa 26.11.2.bbb && grep -q '^nh os rollback' "$calls" &&
  ! grep -q 'switch-to-configuration' "$calls"; then
  pass "update --now --previous rolls back live across nixpkgs"
else fail "update --now --previous: $(cat "$calls")"; fi

flake_at v4.0.0
printf -- '-----BEGIN OPENSSH %s-----\n' 'PRIVATE KEY' >"$work/flake/notes.txt"
printf 'token = "ghp_%s"\n' "$(printf 'a%.0s' {1..36})" >"$work/flake/module.nix"
if ! FAKE_LATEST=v4.0.0 on_tty '' bash "$update" && ! grep -q '^nh' "$calls" &&
  grep -q 'notes.txt' "$work/out" && grep -q 'module.nix' "$work/out"; then
  pass "update: a private key or a token inside an ordinary file stops the rebuild"
else fail "update: a private key or token in a file was rebuilt into the store"; fi

: >"$calls"
EPHEMERAL_ALLOW_SECRET_FILES=1 FAKE_LATEST=v4.0.0 on_tty '' bash "$update" || true
if grep -q '^nh os switch' "$calls"; then
  pass "update: EPHEMERAL_ALLOW_SECRET_FILES=1 rebuilds anyway"
else fail "update: the override"; fi

flake_at v4.0.0
bash "$update" --check >"$work/out" 2>&1 || true
if grep -q '^nh os build path:' "$calls" && ! grep -q 'nh os switch' "$calls"; then
  pass "update --check builds without switching"
else fail "update --check"; fi

flake_at v4.0.0
rm -rf "$work/nogens" && mkdir -p "$work/nogens/nix/var/nix/profiles" && ln -s system-1-link "$work/nogens/nix/var/nix/profiles/system"
if ! EPHEMERAL_ROOT=$work/nogens bash "$update" --previous >"$work/out" 2>&1 && [[ ! -s $calls ]] && grep -q "no earlier system" "$work/out"; then
  pass "update --previous with no earlier system says so and changes nothing"
else fail "update --previous without an earlier system: $(cat "$calls") $(cat "$work/out")"; fi

flake_at v4.0.0
mkdir -p "$work/installed" && : >"$work/installed/flake.nix"
EPHEMERAL_INSTALLED_DIR=$work/installed bash "$update" --as-installed >"$work/out" 2>&1 || true
if grep -q "^nh os switch path:$work/installed " "$calls" && [[ $(pinned) == v4.0.0 ]]; then
  pass "update --as-installed rebuilds the installed copy and leaves the config alone"
else fail "update --as-installed"; fi
: >"$calls"
if ! EPHEMERAL_INSTALLED_DIR=$work/none bash "$update" --as-installed >"$work/out" 2>&1 && ! grep -q '^nh' "$calls"; then
  pass "update --as-installed without a copy says so and builds nothing"
else fail "update --as-installed without a copy"; fi

flake_at v4.0.0
if ! bash "$update" --bogus >/dev/null 2>&1 && ! grep -q '^nh' "$calls"; then
  pass "update with an unknown option builds nothing"
else fail "update with an unknown option"; fi

flake_at v4.0.0
fake curl '
case $* in
  *CHANGELOG.md*) printf "# Changelog\n\n## 5.0.0\n\n### Breaking\n\n- the thing changed\n\n## 4.0.0\n\n- old\n" ;;
  *) printf "{\"tag_name\": \"%s\"}\n" "$FAKE_LATEST" ;;
esac'
FAKE_LATEST=v5.0.0 on_tty 'n\n' bash "$update" || true
if grep -q 'the thing changed' "$work/out" && ! grep -q '^  - old' "$work/out" && grep -q 'a new major version?' "$work/out"; then
  pass "update shows the changelog since the pinned release, and names a new major version in the question"
else fail "update's changelog"; fi

# further behind than CHANGELOG.md goes: HISTORY.md, after it, has the rest
flake_at v4.0.0
fake curl '
case $* in
  *CHANGELOG.md*) printf "# Changelog\n\n## 6.0.0\n\n- six\n" ;;
  *HISTORY.md*) printf "# History\n\n## 5.0.0\n\n### Breaking\n\n- five\n\n## 4.0.0\n\n- four\n" ;;
  *) printf "{\"tag_name\": \"%s\"}\n" "$FAKE_LATEST" ;;
esac'
FAKE_LATEST=v6.0.0 on_tty 'n\n' bash "$update" || true
if grep -q '^  - six' "$work/out" && grep -q '^  - five' "$work/out" && ! grep -q '^  - four' "$work/out" && ! grep -q 'History' "$work/out"; then
  pass "update reads HISTORY.md after CHANGELOG.md, for a machine further behind"
else fail "update's changelog with HISTORY.md: $(head -c 300 "$work/out")"; fi

user=$(id -un)
password_file() {
  mkdir -p "$ROOT/persist/passwords"
  printf 'old-hash\n' >"$ROOT/persist/passwords/$user"
  : >"$calls"
}
unchanged() { [[ $(cat "$ROOT/persist/passwords/$user") == old-hash ]] && ! grep -q chpasswd "$calls"; }

password_file
on_tty 'one\ntwo\n' bash "$passwd" || true
if unchanged; then pass "passwd: passwords that don't match change nothing"; else fail "passwd: a mismatch changed the file"; fi

password_file
on_tty '\n\n' bash "$passwd" || true
if unchanged; then pass "passwd: an empty password changes nothing"; else fail "passwd: an empty password changed the file"; fi

password_file
fake mkpasswd 'echo oops'
on_tty 'hunter22\nhunter22\n' bash "$passwd" || true
rm "$fakes/mkpasswd"
if unchanged; then pass "passwd: a broken hash changes nothing"; else fail "passwd: a broken hash was written"; fi

password_file
on_tty 'hunter22\nhunter22\n' bash "$passwd" || true
hash=$(cat "$ROOT/persist/passwords/$user")
if [[ $hash == "\$y\$"* ]] && [[ $(stat -c %a "$ROOT/persist/passwords/$user") == 600 ]] && grep -qF "chpasswd $user:$hash" "$calls"; then
  pass "passwd: a matching password is written as a yescrypt hash, 600, and applied"
else fail "passwd: writing a good password"; fi

doctor=$(tool ephemeral-doctor)
fs=$work/fs
mkdir -p "$fs/etc/ephemeral" "$fs/var/lib/private/i2pd" "$fs/var/lib/private/foo" "$fs/var/lib/upower" \
  "$fs/var/lib/bluetooth" "$fs/var/lib/geoclue" "$fs/var/lib/systemd/timers" \
  "$fs/persist/var/lib/bluetooth" "$fs/persist/var/lib/docker" "$fs/persist/var/lib/systemd/timers"
# what's kept, everything set up as it says, so only the service checks speak
jq -n --arg u "$(id -un)" --arg g "$(id -gn)" '{version: 1, persistRoot: "/persist", resetSubvolume: "/root",
  filesystems: [{mountPoint: "/", fsType: "btrfs", subvolume: "/root"}],
  entries: ([["directory", "/var/lib/bluetooth"], ["directory", "/var/lib/systemd/timers"],
             ["directory", "/var/lib/private/i2pd"]]
            | map({kind: .[0], path: .[1], how: "bindmount", inInitrd: false, user: $u, group: $g, mode: "0755", declaredIn: []}))
    + [{kind: "file", path: "/etc/machine-id", how: "symlink", inInitrd: true, user: $u, group: $g, mode: "0644", declaredIn: []}]}' \
  >"$fs/etc/ephemeral/kept.json"
ln -s /persist/etc/machine-id "$fs/etc/machine-id"
mkdir -p "$fs/persist/var/lib/private/i2pd" "$fs/persist/etc"
jq -n '[{target: "/", source: "/dev/mapper/cryptroot[/root]", fsroot: "/root", fstype: "btrfs"},
    {target: "/persist", source: "/dev/mapper/cryptroot[/persist]", fsroot: "/persist", fstype: "btrfs"}]
  + (["/var/lib/bluetooth", "/var/lib/systemd/timers", "/var/lib/private/i2pd"]
     | map({target: ., source: "/dev/mapper/cryptroot[/persist\(.)]", fsroot: "/persist\(.)", fstype: "btrfs"}))
  | {filesystems: .}' >"$work/mounts.json"
fake findmnt '[[ $1 == -J ]] || exit 1; cat "$FAKE_MOUNTS"'
export FAKE_MOUNTS=$work/mounts.json
for f in private/i2pd/router private/foo/db upower/history bluetooth/keys systemd/timers/stamp lastlog; do
  echo x >"$fs/var/lib/$f"
done
ln -s private/i2pd "$fs/var/lib/i2pd"
echo x >"$fs/persist/var/lib/docker/image"
fake systemctl '
case $1 in
  list-units) printf "%s\n" bluetooth.service upower.service geoclue.service i2pd.service foo.service ;;
  show) printf "Id=bluetooth.service\nStateDirectory=bluetooth\nDynamicUser=no\n\nStateDirectory=upower\nId=upower.service\nDynamicUser=no\n\nId=geoclue.service\nDynamicUser=no\nStateDirectory=geoclue\n\nId=i2pd.service\nDynamicUser=yes\nStateDirectory=i2pd\n\nId=foo.service\nDynamicUser=yes\nStateDirectory=foo\n" ;;
esac'
EPHEMERAL_ROOT=$fs bash "$doctor" audit >"$work/out" 2>&1 || true
rm "$fakes/systemctl"
audit_says() { grep -qF -- "$1" "$work/out"; }
if audit_says "upower.service keeps its state in /var/lib/upower" && audit_says "foo.service keeps its state in /var/lib/private/foo"; then
  pass "audit: a service's state that isn't kept is reported, at its DynamicUser path too"
else fail "audit: unkept service state"; fi
if ! audit_says "bluetooth.service" && ! audit_says "i2pd.service" && ! audit_says "geoclue"; then
  pass "audit: kept state, kept DynamicUser state and empty folders aren't reported"
else fail "audit: reported state that's kept or empty"; fi
if audit_says "/var/lib/lastlog (" && audit_says "and the system makes it again" && ! audit_says "/var/lib/systemd " && ! audit_says "/var/lib/i2pd "; then
  pass "audit: other unkept state is listed, folders holding kept ones and symlinks aren't"
else fail "audit: the other state in /var/lib"; fi
if audit_says "/persist/var/lib/docker" && ! audit_says "/persist/var/lib/bluetooth" && ! audit_says "/persist/var/lib/systemd"; then
  pass "audit: a folder on /persist nothing keeps any more is reported, ones in use aren't"
else fail "audit: leftovers on /persist"; fi
# the build runs as its own user, so the folders here aren't root's
if audit_says "{ directory = \"/var/lib/private/foo\"; mode = \"0700\"; configureParent = true; parent.mode = \"0700\"; }" &&
  audit_says "{ directory = \"/var/lib/upower\"; user = \"$(id -un)\"; group = \"$(id -gn)\"; mode = \"0755\"; }"; then
  pass "audit: the advice gives a folder's owner and mode, and /var/lib/private's for DynamicUser"
else fail "audit: advice $(grep -F 'to keep it' "$work/out")"; fi
rm "$fakes/findmnt"

# ephemeral-doctor persistence, on a machine made of files and a fake findmnt: kept /home, a
# bluetooth folder with the wrong mode, a libvirt folder that isn't mounted, a mount nothing
# declares, a kept link and a broken one, a share, firmware storage, and some awkward names
pf=$work/pf
u=$(id -un) g=$(id -gn)
mkdir -p "$pf/etc/ephemeral" "$pf/home/alice/Documents" "$pf/home/alice/.cache" "$pf/home/alice/Videos" \
  "$pf/persist/home/alice" "$pf/persist/etc" "$pf/persist/var/lib/bluetooth" "$pf/persist/var/lib/libvirt" \
  "$pf/persist/var/lib/docker" "$pf/var/lib/bluetooth" "$pf/var/lib/libvirt" "$pf/var/lib/docker" \
  "$pf/var/lib/systemd" "$pf/var/lib/locked/inside" "$pf/tmp" "$pf/mnt/nas" "$pf/srv/my files" \
  "$pf/persist/srv/my files" "$pf/sys/firmware/efi/efivars" "$pf/var/lib/borgmatic/checks/r1" "$pf/home/alice/nas"
ln -s /tmp/scratch "$pf/home/alice/scratch"
ln -s ../home/alice "$pf/srv/alice"
echo x >"$pf/home/alice/Documents/a"
: >"$pf/home/alice/Videos/.nobackup"
echo id >"$pf/persist/etc/machine-id"
ln -s /persist/etc/machine-id "$pf/etc/machine-id"
ln -s /persist/var/lib/systemd/random-seed "$pf/var/lib/systemd/random-seed"
: >"$pf/tmp/new"$'\n'"line"
: >"$pf/var/lib/borgmatic/checks/r1/repository"
chmod 755 "$pf/var/lib/bluetooth"
printf 'P sh\nR /home\nR /persist/etc\n! home/*/.cache\n' >"$pf/etc/ephemeral/backup-patterns.lst"
echo v5.1.0 >"$pf/etc/ephemeral/release"
jq -n --arg u "$u" --arg g "$g" '
  def dir($p; $mode; $from): {kind: "directory", path: $p, how: "bindmount", inInitrd: false, user: $u, group: $g, mode: $mode, declaredIn: [$from]};
  {version: 1, persistRoot: "/persist", resetSubvolume: "/root",
   filesystems: [{mountPoint: "/", fsType: "btrfs", subvolume: "/root"}, {mountPoint: "/persist", fsType: "btrfs", subvolume: "/persist"},
                 {mountPoint: "/nix", fsType: "btrfs", subvolume: "/nix"}, {mountPoint: "/var/log", fsType: "btrfs", subvolume: "/log"},
                 {mountPoint: "/boot", fsType: "vfat", subvolume: null}],
   entries: [dir("/home"; "0755"; "modules/persist.nix"), dir("/var/lib/bluetooth"; "0700"; "modules/hardware.nix"),
             dir("/var/lib/libvirt"; "0755"; "this machine'"'"'s flake: modules/virt.nix"), dir("/srv/my files"; "0755"; "modules/x.nix"),
             dir("/etc/NetworkManager"; "0755"; "modules/net.nix"),
             {kind: "file", path: "/etc/machine-id", how: "symlink", inInitrd: true, user: $u, group: $g, mode: "0644", declaredIn: ["modules/persist.nix"]},
             {kind: "file", path: "/var/lib/systemd/random-seed", how: "symlink", inInitrd: true, user: $u, group: $g, mode: "0644", declaredIn: ["modules/persist.nix"]}]}' \
  >"$pf/etc/ephemeral/kept.json"
mounts() {
  jq -n --arg root "$1" '
    def sub($t; $r): {target: $t, source: "/dev/mapper/cryptroot[\($r)]", fsroot: $r, fstype: "btrfs"};
    {filesystems: [sub("/"; $root), sub("/persist"; "/persist"), sub("/nix"; "/nix"), sub("/var/log"; "/log"),
      {target: "/boot", source: "/dev/vda1", fsroot: "/", fstype: "vfat"},
      sub("/home"; "/persist/home"), sub("/var/lib/bluetooth"; "/persist/var/lib/bluetooth"),
      sub("/var/lib/docker"; "/persist/var/lib/docker"), sub("/srv/my files"; "/persist/srv/my files"),
      {target: "/tmp", source: "tmpfs", fsroot: "/", fstype: "tmpfs"},
      {target: "/mnt/nas", source: "//nas/files", fsroot: "/", fstype: "cifs"},
      {target: "/home/alice/nas", source: "//nas/alice", fsroot: "/", fstype: "cifs"},
      {target: "/sys/firmware/efi/efivars", source: "efivarfs", fsroot: "/", fstype: "efivarfs"}]}' >"$FAKE_MOUNTS"
}
mounts /root
fake findmnt '[[ $1 == -J ]] || exit 1; cat "$FAKE_MOUNTS"'
fake systemctl '[[ $* == "show -p Result --value borgmatic.service" ]] && echo success; exit 0'
fake journalctl 'echo "2026-11-23T10:00:00+0000 host systemd[1]: Finished borgmatic."'
# through .. after a link, the way the kernel goes: jump leads to /tmp/lab, so jump/../note is
# /tmp/note, and not the note next to jump. back goes the other way, into the kept home folder.
mkdir -p "$pf/tmp/lab" "$pf/tmp/sp ace" "$pf/home/alice/deep/er"
ln -s ../../tmp/lab "$pf/home/alice/jump"
ln -s /tmp/lab "$pf/home/alice/jump-abs"
ln -s ../home/alice/deep/er "$pf/tmp/back"
ln -s loop-b "$pf/home/alice/loop-a"
ln -s loop-a "$pf/home/alice/loop-b"
ln -s /tmp/gone "$pf/home/alice/dangling"
ln -s "../../tmp/sp ace" "$pf/home/alice/li
nk"
: >"$pf/tmp/sp ace/x
"
touch "$pf/home/alice/note" "$pf/tmp/note"
chmod 000 "$pf/var/lib/locked"
before=$({ find "$pf" -printf "%p %m %s %T@\n" 2>/dev/null || true; } | sort)
persist() { EPHEMERAL_ROOT=$pf bash "$doctor" persistence "$@"; }
at() { jq -c --arg p "$1" '.paths[] | select(.path == $p)' "$work/p.json"; }
is() { [[ $(at "$1" | jq -r "$2") == "$3" ]]; }
code=0
persist --json --path /home/alice/Documents --path /home/alice/.cache --path /home/alice/Videos --path /tmp \
  --path / --path /var --path /var/lib/libvirt --path /var/lib/libvirt/images --path /mnt/nas \
  --path /sys/firmware/efi/efivars --path /etc/machine-id --path /var/lib/systemd/random-seed \
  --path "/srv/my files" --path "/tmp/new"$'\n'"line" --path /var/lib/locked/inside --path /nope --path /var/lib/locked/inside/deeper/file \
  >"$work/p.json" 2>"$work/err" || code=$?
if ((code == 0)) && jq -e '.version == 1 and (.paths | length) == 17' "$work/p.json" >/dev/null; then
  pass "persistence --json: valid, version 1, a path each, exit 0"
else fail "persistence --json exited $code: $(head -c 300 "$work/err")"; fi
if is /home/alice/Documents .classification persistent && is /home/alice/Documents .inside_declared /home &&
  is /home/alice/Documents .survives_reboot true && is "/srv/my files" .classification persistent &&
  is "/srv/my files" .verified true; then
  pass "persistence: inside a kept bind mount is persistent, a name with a space too"
else fail "persistence: persistent paths $(at /home/alice/Documents)"; fi
if is /tmp .classification ephemeral && is /tmp .survives_reboot false && is /nope .classification ephemeral &&
  is /nope .exists no && is "/tmp/new"$'\n'"line" .classification ephemeral; then
  pass "persistence: tmpfs and the reset root are ephemeral, a missing path and a newline in a name too"
else fail "persistence: ephemeral paths $(at /tmp) $(at /nope)"; fi
if is / .classification mixed && is /var .classification mixed && is /var .own_classification ephemeral &&
  [[ $(at /var | jq '.kept_inside | length') == 3 ]]; then
  pass "persistence: a folder holding kept paths is mixed, and says which"
else fail "persistence: mixed $(at /var)"; fi
if is /var/lib/libvirt .classification unverified && is /var/lib/libvirt .verified false &&
  is /var/lib/libvirt/images .classification unverified && is /var/lib/libvirt .declared_in[0] "this machine's flake: modules/virt.nix"; then
  pass "persistence: declared but not mounted is unverified, inside it too, with the module that declared it"
else fail "persistence: unverified $(at /var/lib/libvirt)"; fi
if is /mnt/nas .classification unknown && is /sys/firmware/efi/efivars .classification unknown &&
  is /mnt/nas .survives_reboot null && is /var/lib/locked/inside .exists unknown &&
  is /var/lib/locked/inside/deeper/file .exists unknown; then
  pass "persistence: a share, firmware storage and an unreadable path are unknown, not guessed"
else fail "persistence: unknown $(at /mnt/nas) $(at /var/lib/locked/inside)"; fi
persist --json --path /home/alice/note/x --path /home/alice/note/x/y >"$work/below.json" 2>/dev/null || true
if jq -e '[.paths[] | [.classification, .exists]] == [["persistent", "no"], ["persistent", "no"]]' "$work/below.json" >/dev/null; then
  pass "persistence: a path below a file doesn't exist, and that isn't put down to sudo"
else fail "persistence: below a file $(jq -c '[.paths[] | [.classification, .exists, .notes]]' "$work/below.json")"; fi
persist --json --path /home/alice/scratch/new --path /srv/alice/Documents/a --path /home/alice/scratch \
  --path /home/alice/nas/photo >"$work/links.json" 2>/dev/null || true
if jq -e '[.paths[] | [.path, .classification]] == [["/tmp/scratch/new", "ephemeral"], ["/home/alice/Documents/a", "persistent"],
    ["/home/alice/scratch", "persistent"], ["/home/alice/nas/photo", "unknown"]]' "$work/links.json" >/dev/null; then
  pass "persistence: a path through a link is where the link leads, and the link itself isn't followed"
else fail "persistence: through a link $(jq -c '[.paths[] | [.path, .classification]]' "$work/links.json")"; fi
if jq -e '.paths[3] | .inside_declared == null and .declared_in == [] and .survives_reboot == null' "$work/links.json" >/dev/null; then
  pass "persistence: a share mounted in the home folder isn't called kept, or lost"
else fail "persistence: a share in /home $(jq -c '.paths[3]' "$work/links.json")"; fi
way() { # <path as asked>...: where each really is, what's said of it, and whether it's backed up
  local -a args=()
  for p in "$@"; do args+=(--path "$p"); done
  persist --json "${args[@]}" 2>/dev/null | jq -c '.paths[] | [.path, .classification, .survives_reboot, .backup_coverage, .exists]'
}
same_way() { # <name> <what's wanted, a line for each path> <path>...
  local name=$1 want=$2 got
  shift 2
  got=$(way "$@") || true
  if [[ $got == "$want" ]]; then pass "persistence: $name"; else fail "persistence: $name: $got"; fi
}
if [[ $(realpath -e "$pf/home/alice/jump/../note") == "$pf/tmp/note" ]]; then
  same_way ".. after a link goes up from where the link leads" \
    '["/tmp/note","ephemeral",false,"excluded","yes"]
["/tmp/note","ephemeral",false,"excluded","yes"]
["/tmp/note","ephemeral",false,"excluded","yes"]' \
    /home/alice/jump/../note /tmp/note /home/alice/jump-abs/../note
else fail "persistence: the fixture's links don't lead to /tmp/note"; fi
same_way "and from a temporary place into a kept one" \
  '["/home/alice/deep/note","persistent",true,"included","no"]
["/home/alice/note","persistent",true,"included","yes"]' \
  /tmp/back/../note /tmp/back/../../note
same_way "a link at the end is judged itself, and with a / or /. after it where it leads" \
  '["/home/alice/jump","persistent",true,"included","yes"]
["/tmp/lab","ephemeral",false,"excluded","yes"]
["/tmp/lab","ephemeral",false,"excluded","yes"]
["/tmp","ephemeral",false,"excluded","yes"]
["/tmp/gone","ephemeral",false,"excluded","no"]' \
  /home/alice/jump /home/alice/jump/ /home/alice/jump/. /home/alice/jump/.. /home/alice/dangling/
same_way "/, .. above it, doubled slashes, spaces and newlines" \
  '["/","mixed",null,"partial","yes"]
["/","mixed",null,"partial","yes"]
["/tmp/note","ephemeral",false,"excluded","yes"]
["/tmp/sp ace/x\n","ephemeral",false,"excluded","yes"]' \
  / /../.. //tmp//./note $'/home/alice/li\nnk/x\n'
same_way "a way that can't be followed gets no promise: a loop, .. after nothing or after a file, a folder that can't be read" \
  '["/home/alice/loop-a/x","unknown",null,"unknown","unknown"]
["/home/alice/loop-a/","unknown",null,"unknown","unknown"]
["/home/alice/nothing/../note","unknown",null,"unknown","unknown"]
["/home/alice/note/../note","unknown",null,"unknown","unknown"]
["/var/lib/locked/inside/../x","unknown",null,"unknown","unknown"]
["/var/lib/locked/inside/deeper","unknown",null,"unknown","unknown"]' \
  /home/alice/loop-a/x /home/alice/loop-a/ /home/alice/nothing/../note /home/alice/note/../note \
  /var/lib/locked/inside/../x /var/lib/locked/inside/deeper
same_way "a missing name without a .. is judged by its place, and so is a link to itself" \
  '["/home/alice/nothing/at/all","persistent",true,"included","no"]
["/home/alice/loop-a","persistent",true,"included","yes"]
["/var/lib/locked/inside","ephemeral",false,"excluded","unknown"]' \
  /home/alice/nothing/at/all /home/alice/loop-a /var/lib/locked/inside
# a kept folder in one that can't be read: findmnt has it, so it's no link, but what's in it could be
jq '.filesystems += [{target: "/var/lib/locked/kept", source: "/dev/mapper/cryptroot[/persist/var/lib/locked/kept]", fsroot: "/persist/var/lib/locked/kept", fstype: "btrfs"}]' \
  "$FAKE_MOUNTS" >"$work/mounts.locked" && mv "$work/mounts.locked" "$FAKE_MOUNTS"
same_way "a kept folder inside one that can't be read is known from its mount, and not what a name in it leads to" \
  '["/var/lib/locked/kept/x","persistent",true,"excluded","unknown"]
["/var/lib/locked/kept/x/y","unknown",null,"unknown","unknown"]' \
  /var/lib/locked/kept/x /var/lib/locked/kept/x/y
mounts /root
if persist --path /home/alice/nothing/../note >"$work/out" 2>/dev/null && audit_says "doesn't exist, so the .. after it leads nowhere" &&
  audit_says "after a reboot can't tell"; then
  pass "persistence: and says why it can't tell"
else fail "persistence: the reason it can't tell: $(cat "$work/out")"; fi
if persist --children /home/alice/jump/.. 2>/dev/null | jq -e '.paths | .[0].path == "/tmp" and any(.[]; .path == "/tmp/note")' >/dev/null &&
  persist --children /home/alice/nothing/.. 2>/dev/null | jq -e '.paths | length == 1 and .[0].classification == "unknown"' >/dev/null; then
  pass "persistence --children: the folder a .. after a link leads to, and nothing when that can't be told"
else fail "persistence --children through a link: $(persist --children /home/alice/jump/.. 2>&1 | jq -c '[.paths[].path]')"; fi
# the keep.nix entry a client can offer, or why there's none
{
  bash -c "$(cat "$PRELUDE"); keep_jq"
  # each is what differs from a plain wiped file, and what's wanted
  cat <<'JQ'
  {path: "/etc/a", exists: "yes", type: "file", owner: "root", group: "root", mode: "644", class: "ephemeral"} as $plain
  | [ [{}, null, "\"/etc/a\""],
      [{type: "directory", mode: "755"}, null, "\"/etc/a\""],
      [{path: "/etc/\"${x}"}, null, "\"/etc/\\\"\\${x}\""],
      [{path: "/var/lib/db/data", owner: "db", group: "db", mode: "640"}, null,
        "{\n  file = \"/var/lib/db/data\";\n  user = \"db\";\n  group = \"db\";\n  mode = \"0640\";\n}"],
      [{path: "/var/lib/db", type: "directory", owner: "db", group: "db", mode: "2750"}, null,
        "{\n  directory = \"/var/lib/db\";\n  user = \"db\";\n  group = \"db\";\n  mode = \"2750\";\n}"],
      [{exists: "no"}, "gone"], [{exists: "unknown"}, "unreadable"], [{exists: null}, "unreadable"],
      [{type: "link"}, "link"], [{type: "other"}, "special"], [{type: null}, "special"],
      [{class: "persistent"}, "already"], [{class: "unverified"}, "already"], [{class: "unknown"}, "unknown"], [{class: "sideways"}, "unknown"],
      [{path: "/etc/it's"}, "name"], [{path: "/etc/50%"}, "name"], [{path: "/etc/a\\b"}, "name"], [{path: "/etc/a\nb"}, "name"], [{path: "/etc/a\ufffdb"}, "name"],
      [{path: "/var/lib/private/x"}, "private"],
      [{path: "/var/lib", type: "directory", class: "mixed"}, "broad"], [{path: "/srv", type: "directory"}, "broad"], [{path: "/"}, "broad"],
      [{path: "/etc/NetworkManager", type: "directory", class: "mixed"}, "mixed"],
      [{owner: "1234"}, "owner"], [{group: "1234"}, "owner"], [{owner: null}, "unreadable"], [{group: ""}, "unreadable"],
      [{mode: null}, "unreadable"], [{mode: "rw-r--r--"}, "unreadable"], [{mode: "100644"}, "unreadable"] ]
  | map(. as [$differs, $refusal, $entry] | ($plain + $differs | keep) as $got
      | select([$got.refusal, $got.entry] != [$refusal, $entry] or ($got.list == null) != ($refusal != null)) | [$differs, $got]),
    ([["/var/lib/db/a", "/var/lib/db"], ["/etc/a/b", "/etc/a"], ["/etc/a", null], ["/var/lib/x", null], ["/srv", null], ["/", null]]
      | map(select(. as [$path, $folder] | ($plain + {$path} | keep.folder) != $folder)))
JQ
} >"$work/keep.jq"
if [[ $(jq -nc -f "$work/keep.jq" 2>&1) == $'[]\n[]' ]]; then
  pass "persistence: a keep.nix entry only for what's wiped and can be kept as it is, with its owner and mode"
else fail "persistence: keep.nix entries: $(jq -nc -f "$work/keep.jq" 2>&1)"; fi
if is /etc/machine-id .classification persistent && is /etc/machine-id .verified true &&
  is /var/lib/systemd/random-seed .classification persistent && is /var/lib/systemd/random-seed .type link; then
  pass "persistence: a kept link is persistent, a broken one too, without following it"
else fail "persistence: links $(at /etc/machine-id) $(at /var/lib/systemd/random-seed)"; fi
if is /home/alice/Documents .backup_coverage included && is /home/alice/.cache .backup_coverage excluded &&
  is /home/alice/Videos .backup_coverage excluded && is /tmp .backup_coverage excluded &&
  is /etc/machine-id .backup_coverage included && is /etc/machine-id .backup_via /persist/etc/machine-id &&
  is /home/alice/.cache .classification persistent; then
  pass "persistence: backups are told apart from persistence: a ! line, a .nobackup, and a link's target"
else fail "persistence: backups $(at /home/alice/.cache) $(at /home/alice/Videos) $(at /etc/machine-id)"; fi
if jq -e '.backup == {configured: true, last_result: "success", last_success: "2026-11-23T10:00:00+0000", last_check: (.backup.last_check)}
    and (.backup.last_check | test("repository"))' "$work/p.json" >/dev/null; then
  pass "persistence: the last backup and check come from systemd and borgmatic"
else fail "persistence: backup status $(jq -c .backup "$work/p.json")"; fi
persist --json --path /etc/NetworkManager/x >"$work/unset.json" 2>/dev/null || true
if jq -e '.paths[0] | .classification == "unverified" and .backup_coverage == "partial" and (.backup_reason | test("isn.t backed up"))' "$work/unset.json" >/dev/null; then
  pass "persistence: where a kept folder isn't mounted, a backup of the copy on /persist isn't one of what's written now"
else fail "persistence: backup of an unmounted kept folder $(jq -c '.paths[0]' "$work/unset.json")"; fi
# the fields other tools can count on; a change here is a new version
if [[ $(jq -c 'keys' "$work/p.json") == '["as_root","backup","generated_at","paths","summary","system","truncated","version"]' ]] &&
  [[ $(jq -c '.paths[0] | keys' "$work/p.json") == '["backing","backup_coverage","backup_reason","backup_via","classification","declaration","declared","declared_in","exists","group","inside_declared","keep","kept_inside","link","mechanism","mode","notes","own_classification","owner","path","survives_reboot","type","unknown_inside","verified"]' ]] &&
  jq -e '.summary | .persistent + .ephemeral + .mixed + .unknown + .unverified == .paths' "$work/p.json" >/dev/null; then
  pass "persistence --json: the documented fields, and a summary that adds up"
else fail "persistence --json fields: $(jq -c 'keys, (.paths[0] | keys)' "$work/p.json")"; fi
code=0
persist --audit >"$work/out" 2>&1 || code=$?
if ((code == 1)) && audit_says "✗ /var/lib/libvirt is declared, but isn't set up" &&
  audit_says "! /var/lib/bluetooth's owner or mode isn't what the config says" &&
  audit_says "! /var/lib/docker is kept, but the config doesn't say so" &&
  ! audit_says "random-seed's owner"; then
  pass "persistence --audit: critical, warnings and exit 1; a link's mode isn't compared"
else fail "persistence --audit exited $code: $(cat "$work/out")"; fi
persist --audit --json >"$work/a.json" 2>/dev/null || true
if jq -e '[.findings[].severity] | unique - ["critical", "warning", "informational", "unknown"] == []' "$work/a.json" >/dev/null &&
  jq -e '[.findings[] | select(.path == "/var/lib/libvirt" and .severity == "critical") | .evidence] | length == 1 and all(test("no mount"))' "$work/a.json" >/dev/null &&
  jq -e '[.findings[].severity] | . == (sort_by({critical: 0, warning: 1, informational: 2, unknown: 3}[.]))' "$work/a.json" >/dev/null &&
  jq -e '.findings[] | select(.path == "/var/lib/libvirt" and .severity == "informational") | .remediation | test("/persist/var/lib/libvirt")' "$work/a.json" >/dev/null &&
  jq -e '.findings[0] | keys == ["evidence", "explanation", "finding", "path", "remediation", "severity"]' "$work/a.json" >/dev/null; then
  pass "persistence --audit --json: each finding has its severity, evidence and fix"
else fail "persistence --audit --json: $(jq -c '.findings' "$work/a.json")"; fi
mounts /root-old
code=0
persist --audit >"$work/out" 2>&1 || code=$?
if ((code == 1)) && audit_says "✗ / is mounted from /root-old, not /root" && audit_says "--fix-root-reset"; then
  pass "persistence --audit: / from the wrong subvolume is critical"
else fail "persistence --audit with / moved: $(cat "$work/out")"; fi
# as test machines have it: / in memory, and /persist a disk of its own, mounted from its root
jq -n 'def bind($t): {target: $t, source: "/dev/vdb[\($t)]", fsroot: $t, fstype: "btrfs"};
  {filesystems: [{target: "/", source: "tmpfs", fsroot: "/", fstype: "tmpfs"},
    {target: "/persist", source: "/dev/vdb", fsroot: "/", fstype: "btrfs"},
    bind("/home"), bind("/var/lib/bluetooth")]}' >"$FAKE_MOUNTS"
persist --json --path /home/alice/Documents --path /var/lib/bluetooth --path / --path /tmp \
  --path /persist/home/alice >"$work/p.json" 2>/dev/null || true
if is /home/alice/Documents .classification persistent && is /var/lib/bluetooth .verified true &&
  is / .classification mixed && is /tmp .classification ephemeral &&
  is /persist/home/alice .backup_via /home/alice; then
  pass "persistence: /persist on a disk of its own is read from what's mounted there"
else fail "persistence with /persist on its own disk: $(at /var/lib/bluetooth) $(at /persist/home/alice)"; fi
mounts /root
persist --summary >"$work/out" 2>&1 || true
if audit_says "declared       7 (5 folders, 2 files)" && audit_says "set up now     5 of them; not: /etc/NetworkManager, /var/lib/libvirt" &&
  audit_says "◐ MIXED       var/" && audit_says "  ● PERSISTENT  home/"; then
  pass "persistence: the summary counts what's declared and set up, and draws the tree"
else fail "persistence --summary: $(cat "$work/out")"; fi
# as the app stops one nobody waits for any more, while it reads the mounts
fake findmnt '[[ $1 == -J ]] || exit 1; kill -TERM 0; sleep 5'
mkdir "$work/stopped"
TMPDIR=$work/stopped EPHEMERAL_ROOT=$pf setsid -w bash "$doctor" persistence --json --path /tmp >/dev/null 2>&1 || true
if [[ -z $(ls -A "$work/stopped") ]]; then
  pass "persistence: a reading that's stopped leaves no folder behind"
else fail "persistence: a stopped reading left $(ls -A "$work/stopped")"; fi
fake findmnt '[[ $1 == -J ]] || exit 1; cat "$FAKE_MOUNTS"'
if [[ $({ find "$pf" -printf "%p %m %s %T@\n" 2>/dev/null || true; } | sort) == "$before" ]]; then
  pass "persistence: nothing was changed by any of it"
else fail "persistence changed the files it read"; fi
chmod 755 "$pf/var/lib/locked"
rm "$fakes/findmnt" "$fakes/systemctl" "$fakes/journalctl"

sb=$work/sb
vars=$sb/sys/firmware/efi/efivars
mkdir -p "$sb/etc/ephemeral" "$vars"
: >"$sb/etc/ephemeral/secure-boot"
printf '\x06\x00\x00\x00\x01' >"$vars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
flake_at v1.0.0
fake systemctl '[[ $1 == is-active ]] && exit 1; exit 0'
doctor_sb() { USER=alice EPHEMERAL_ROOT=$sb FLAKE_DIR=$work/flake FAKE_OFFLINE=1 bash "$doctor" >"$work/out" 2>&1 || true; }
doctor_sb
if grep -qF "Secure Boot is on" "$work/out" && grep -qF "no list of revoked bootloaders" "$work/out"; then
  pass "doctor: Secure Boot on with no dbx is a warning"
else fail "doctor: missed an empty dbx"; fi
head -c 4000 /dev/zero >"$vars/dbx-d719b2cb-3d3a-4596-a3bc-dad00e67656f"
doctor_sb
if grep -qF "Secure Boot is on" "$work/out" && ! grep -qF "no list of revoked bootloaders" "$work/out"; then
  pass "doctor: a dbx with entries isn't reported"
else fail "doctor: warned about a dbx that has entries"; fi
: >"$sb/etc/ephemeral/tpm-unlock"
printf '\x06\x00\x00\x00\x00' >"$vars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
doctor_sb
if grep -qF "unlock with the TPM, but Secure Boot is off" "$work/out"; then
  pass "doctor: TPM unlock with Secure Boot off is reported"
else fail "doctor: missed TPM unlock with Secure Boot off"; fi
fake fwupdmgr '[[ -n ${FAKE_FW:-} ]] || exit 2; printf "%s\n" "$FAKE_FW"'
FAKE_FW='{"Devices": [{"Name": "System Firmware", "Plugin": "uefi_capsule", "Version": "2.16.0", "Releases": [{"Version": "2.19.0"}, {"Version": "2.18.0"}]}]}' doctor_sb
if grep -qF "firmware updates are waiting" "$work/out" && grep -qF "System Firmware 2.16.0 → 2.19.0" "$work/out" &&
  grep -qF "fwupdmgr update" "$work/out" && grep -qF "enroll the PIN again" "$work/out"; then
  pass "doctor: a waiting firmware update is listed with how to install it, and what it means for the TPM PIN"
else fail "doctor: a waiting firmware update"; fi
status=0
FAKE_FW='{"Devices": [{"Name": "System Firmware", "Plugin": "uefi_capsule", "Version": "2.16.0", "Releases": [{"Version": "2.19.0"}]}]}' \
  USER=alice EPHEMERAL_ROOT=$sb FLAKE_DIR=$work/flake FAKE_OFFLINE=1 bash "$doctor" --json >"$work/out" 2>/dev/null || status=$?
if ((status == 1)) && jq -e '.version == 1 and .healthy == false and .previous_root_until == null and
  any(.checks[]; .status == "failure" and (.message | contains("Secure Boot is off"))) and
  any(.checks[]; .status == "warning" and .details == ["System Firmware 2.16.0 → 2.19.0"] and
    (.hint | split("\n") | length) == 2) and
  all(.checks[]; .status == "ok" or .status == "warning" or .status == "failure")' "$work/out" >/dev/null; then
  pass "doctor --json: only JSON on stdout, with each check's status, hint and details, and exit 1 on a failure"
else fail "doctor --json (exit $status): $(head -c 300 "$work/out")"; fi
# --offline: a newer release out there isn't looked up; the pin is said without comparing
status=0
FAKE_LATEST=v99.0.0 USER=alice EPHEMERAL_ROOT=$sb FLAKE_DIR=$work/flake bash "$doctor" --json --offline >"$work/out" 2>/dev/null || status=$?
code=0
bash "$doctor" --offline >/dev/null 2>&1 || code=$?
if ((status <= 1)) && jq -e 'any(.checks[]; .message | contains("not compared with the newest")) and
  all(.checks[]; .message | contains("v99.0.0") | not)' "$work/out" >/dev/null && ((code == 2)); then
  pass "doctor --json --offline: doesn't look up the newest release, and --offline alone is refused"
else fail "doctor --json --offline (exit $status, $code): $(head -c 300 "$work/out")"; fi

# doctor: online but no names, so updates can't download; offline is only said so
mkdir -p "$sb/proc/net"
printf 'Iface\tDestination\tGateway\nwlan0\t00000000\t0102A8C0\n' >"$sb/proc/net/route"
fake getent 'exit 2'
doctor_sb
says_broken=no
grep -qF "names don't resolve" "$work/out" && says_broken=yes
printf 'Iface\tDestination\tGateway\n' >"$sb/proc/net/route"
doctor_sb
if [[ $says_broken == yes ]] && ! grep -qF "names don't resolve" "$work/out" && grep -qF "offline, so not compared" "$work/out"; then
  pass "doctor: names that don't resolve with a network there are a failure, with no network it's only offline"
else fail "doctor: DNS check (with a route: $says_broken)"; fi
fake getent 'exit 0'
printf 'Iface\tDestination\tGateway\nwlan0\t00000000\t0102A8C0\n' >"$sb/proc/net/route"
doctor_sb
if ! grep -qF "names don't resolve" "$work/out" && grep -qF "offline, so not compared" "$work/out"; then
  pass "doctor: names that resolve while GitHub doesn't answer is only offline"
else fail "doctor: DNS check with names resolving: $(head -c 600 "$work/out")"; fi
rm "$fakes/getent" "$sb/proc/net/route"
doctor_sb
if grep -qF "no firmware updates waiting" "$work/out" && ! grep -qF "firmware updates are waiting" "$work/out"; then
  pass "doctor: no firmware updates is said so"
else fail "doctor: no firmware updates"; fi
printf '{"desktop": "niri",\n' >"$work/flake/settings.json"
doctor_sb
rm "$work/flake/settings.json"
if grep -qF "settings.json isn't valid JSON" "$work/out"; then
  pass "doctor: a settings.json that can't be read is reported"
else fail "doctor: missed a broken settings.json"; fi
TERM=linux doctor_sb
if grep -q '^ok  ' "$work/out" && ! grep -q '[✓✗]' "$work/out" && TERM=linux lib 'echo "✗ ● ○ ◐ ✓ → …" | console_symbols' &&
  [[ $(<"$work/out") == "x ■ · + ok -> ..." ]]; then
  pass "doctor: on the text console, whose font has no ✓ or ✗, it uses words"
else fail "doctor on the text console: $(cat "$work/out")"; fi
echo 80 >"$sb/etc/ephemeral/battery-charge-limit"
doctor_sb
if grep -qF "doesn't let the kernel limit charging" "$work/out"; then
  pass "doctor: a charge limit the firmware can't do is reported"
else fail "doctor: missed a charge limit with no threshold to set"; fi
mkdir -p "$sb/sys/class/power_supply/BAT0"
echo 100 >"$sb/sys/class/power_supply/BAT0/charge_control_end_threshold"
doctor_sb
if grep -qF "but the battery stops at 100%" "$work/out"; then
  pass "doctor: a charge limit the battery didn't take is reported"
else fail "doctor: missed a threshold that doesn't match"; fi
echo 80 >"$sb/sys/class/power_supply/BAT0/charge_control_end_threshold"
doctor_sb
if grep -qF "the battery stops charging at 80%" "$work/out"; then
  pass "doctor: a charge limit that took is fine"
else fail "doctor: a working charge limit"; fi
# doctor: the timer remembers its last run across a reboot, the service doesn't
fake systemctl '[[ $1 == is-active ]] && exit 1; [[ $* == "show snapper-timeline.timer -p LastTriggerUSec --value" ]] && echo "$FAKE_SNAPSHOT"; exit 0'
mkdir -p "$sb/proc"
booted() { echo "btime $(date -d "$1" +%s)" >"$sb/proc/stat"; }
booted '1 day ago'
snapshot_said() { FAKE_SNAPSHOT=$1 doctor_sb && grep -q "$2" "$work/out"; }
if snapshot_said "$(date -d '50 minutes ago')" '✓ the last snapshot of /persist is 5[01] minutes old' &&
  snapshot_said "$(date -d '5 hours ago')" '✗ the last snapshot of /persist was taken 30[01] minutes ago' &&
  snapshot_said "$(date -d '150 minutes ago')" '✓ the last snapshot of /persist is 15[01] minutes old' &&
  booted '10 minutes ago' &&
  snapshot_said "$(date -d '5 hours ago')" '✓ the last snapshot of /persist is 30[01] minutes old' &&
  snapshot_said "" '! no snapshot of /persist yet; the first comes within the hour'; then
  pass "doctor: a snapshot from before the reboot counts, an old one is a failure once the machine has been up for an hour, and none yet is a warning"
else fail "doctor: the last snapshot's age: $(grep snapshot "$work/out")"; fi
FAKE_SNAPSHOT="" USER=alice EPHEMERAL_ROOT=$sb FLAKE_DIR=$work/flake bash "$doctor" --json --offline >"$work/out" 2>/dev/null || true
if jq -e '[.checks[] | select(.waiting) | .message] | length == 2 and (.[0] | test("hasn.t been reset")) and (.[1] | test("no snapshot of /persist yet"))' "$work/out" >/dev/null; then
  pass "doctor --json: the first reset and the first snapshot are marked as waiting, and nothing else is"
else fail "doctor --json: waiting: $(jq -c '[.checks[] | select(.waiting)]' "$work/out")"; fi
rm "$fakes/fwupdmgr" "$fakes/systemctl"

pubs=$(tool ssh-pubs-from-pass)
fake pass-cli 'echo "pass-cli $*" >>"$CALLS"; echo "[]"'
mkdir -p "$work/pubs"
printf '{"username": "alice", "passSshVault": "ossecrets"}\n' >"$work/pubs/settings.json"
: >"$calls"
FLAKE_DIR=$work/pubs bash "$pubs" --list >"$work/out" 2>&1 || true
if grep -q -- '--vault-name ossecrets ' "$calls"; then
  pass "ssh-pubs-from-pass: reads the vault the SSH agent uses from settings.json"
else fail "ssh-pubs-from-pass: ignored passSshVault"; fi
: >"$calls"
PASS_SSH_VAULT=other FLAKE_DIR=$work/pubs bash "$pubs" --list >"$work/out" 2>&1 || true
if grep -q -- '--vault-name other ' "$calls"; then
  pass "ssh-pubs-from-pass: PASS_SSH_VAULT still wins"
else fail "ssh-pubs-from-pass: PASS_SSH_VAULT"; fi

mkdir -p "$work/pubout/github.pub"
fake pass-cli 'case $2 in list) echo "[{\"title\": \"github\"}]" ;; *) echo "ssh-ed25519 AAAAC3Nza a" ;; esac'
code=0
FLAKE_DIR=$work/pubs bash "$pubs" --outdir "$work/pubout" >"$work/out" 2>&1 || code=$?
rmdir "$work/pubout/github.pub"
if ((code == 1)) && ! grep -q '^OK' "$work/out" && FLAKE_DIR=$work/pubs bash "$pubs" --outdir "$work/pubout" >"$work/out" 2>&1 &&
  [[ $(<"$work/pubout/github.pub") == "ssh-ed25519 AAAAC3Nza a" ]]; then
  pass "ssh-pubs-from-pass: a key it can't write isn't called OK"
else fail "ssh-pubs-from-pass to a folder exited $code: $(cat "$work/out")"; fi

# setup with nothing changed in its form saves what was there. This stands in for `ephemeral
# --screen form`: it asks the command for its questions, fills in $ANSWERS, checks them as the screen
# does, and gives them back unless they're refused. $ANSWERS has "<start of the label>=<answer>" for the
# fields to change: part of a choice's name for one of those, on or off for a tick. Fields that aren't
# shown aren't answered. The rows of the choices and ticks that are shown go to $ROWS.
fake_form=$(
  cat <<'FORM'
[[ $1 == --screen && $2 == form ]] || exit 1
shift 2
form=$("$@" --form </dev/null) || exit 1
[[ ${ACTION:-} != quit ]] || exit 0
# <file in the flake>=<what another program writes there while the questions are open>
[[ -z ${MEANWHILE:-} ]] || printf '%s' "${MEANWHILE#*=}" >"$FLAKE_DIR/${MEANWHILE%%=*}"
jq -r '(.notes[], (.fields[] | select(.type == "note") | .label))' <<<"$form"
filled=$(jq -c '
  def meets($v): to_entries | map(.key as $k | .value | index($v[$k]) != null);
  (env.ANSWERS // "" | split("\n") | map(select(. != "") | index("=") as $i | {k: .[:$i], v: .[$i + 1:]})) as $a
  | reduce .fields[] as $f ({v: {}, rows: []};
      .v as $v
      | if $f.id == "" or ($f.when // {} | meets($v) | all | not) or ($f.unless // {} | meets($v) | any) then .
        else
          ([$a[] | select(.k as $k | $f.label | startswith($k)) | .v] | last) as $new
          | ($f.options // [] | map(select(.when // {} | meets($v) | all))) as $o
          | if $f.type == "choice" then
              .rows += ($o | map(.label))
              | .v[$f.id] = (if $new then ($o | map(select(.label | test($new))) | .[0].value)
                  elif $o | any(.value == $f.value) then $f.value
                  else $f.fallback end)
            elif $f.type == "tick" then
              .rows += [$f.label]
              | .v[$f.id] = (if $new then ($new == "on" | tostring) else $f.value end)
            elif $f.type != "password" and $new == null and $f.follow then
              .v[$f.id] = $f.follow.prefix + .v[$f.follow.id]
            else .v[$f.id] = ($new // $f.value) end
        end)' <<<"$form") || exit 1
jq -r '.rows[]' <<<"$filled" >>"${ROWS:-/dev/null}"
answers=$(jq -c .v <<<"$filled")
result=$("$@" --check <<<"$answers") || exit 1
printf '%s\n' "$result" >"${RESULT:-/dev/null}"
if jq -e '.errors == {}' <<<"$result" >/dev/null; then
  jq -c --arg action "${ACTION:-save}" '. + {$action}' <<<"$answers" >&3
else jq -r '.errors[]' <<<"$result"; fi
FORM
)
fake ephemeral "$fake_form"
setup=$(tool ephemeral-setup)
battery=$work/battery/sys/class/power_supply/BAT1
mkdir -p "$battery" && : >"$battery/charge_control_end_threshold"
setup_at() { # <settings.json> [answers]
  flake_at v6.0.0
  printf '%s' "$1" >"$work/flake/settings.json"
  : >"$work/rows"
  ANSWERS=${2:-} ROWS=$work/rows RESULT=$work/result EPHEMERAL_ROOT=$work/battery on_tty '' bash "$setup" || true
}
kept_as_is() { [[ $(<"$work/flake/settings.json") == "$1" ]] && grep -q '^Nothing to change' "$work/out"; }
while IFS= read -r conf; do
  setup_at "$conf"
  if kept_as_is "$conf"; then
    pass "setup: a form that's left as it is changes nothing in $conf"
  else fail "setup changed $conf to $(cat "$work/flake/settings.json") $(tail -c 300 "$work/out")"; fi
done <<'CONFS'
{"username": "alice"}
{"username": "alice", "profile": "minimal"}
{"username": "alice", "profile": "minimal", "extras": true, "useOpenSnitch": false, "useControlD": true}
{"username": "alice", "useOpenSnitch": true, "encryptedDns": "quad9", "batteryChargeLimit": 80}
{"username": "alice", "useOpenSnitch": false, "encryptedDns": "none", "batteryChargeLimit": null}
{"username": "alice", "encryptedDns": "controld", "batteryChargeLimit": 72}
{"username": "alice", "profile": "minimal", "encryptedDns": "controld"}
{"username": "alice", "useControlD": true, "batteryChargeLimit": 72, "extras": false, "laptop": true}
{"username": "alice", "encryptedDns": "custom", "customDns": ["194.242.2.2#dns.mullvad.net", "2a07:e340::2#dns.mullvad.net"]}
{"username": "alice", "keyboardLayout": "us,de", "keyboardVariant": ",nodeadkeys", "timeZone": "Europe/Berlin", "locale": "de_DE.UTF-8"}
{"username": "alice", "desktop": "none", "server": true, "sshKeys": ["ssh-ed25519 AAAA a"], "useTailscale": true, "fingerprint": true}
{"username": "alice", "desktop": "none", "profile": "something", "encryptedDns": "elsewhere"}
{"username": "alice", "usePassSshAgent": true, "passSshVault": "SSH, and more", "my own": {"a": [1, null]}}
{"username": "alice", "sshAgent": "proton-pass", "passSshVault": "SSH, and more"}
{"username": "alice", "sshAgent": "custom", "sshAgentSocket": "~/.ssh/agent.sock"}
{"username": "alice", "profile": "minimal", "sshAgent": "bitwarden"}
CONFS
# only what's answered differently is written, whatever the profile
setup_says() { # <settings.json> <answers> <what it becomes> <what the test is of>
  setup_at "$1" "$2"
  if [[ $(jq -c . "$work/flake/settings.json") == "$3" ]]; then
    pass "setup: $4"
  else fail "setup: $4: $(jq -c . "$work/flake/settings.json") $(tail -c 300 "$work/out")"; fi
}
setup_says '{"username": "alice", "useOpenSnitch": false}' 'Profile=^Small' \
  '{"username":"alice","useOpenSnitch":false,"profile":"minimal"}' "going to the small install keeps OpenSnitch off"
setup_says '{"username": "alice", "useOpenSnitch": false, "profile": "minimal"}' 'Profile=^Full' \
  '{"username":"alice","useOpenSnitch":false,"profile":"full"}' "and back to the full one still does"
setup_says '{"username": "alice", "profile": "minimal"}' $'Desktop=^niri\nTime zone=Europe/Oslo\nKeyboard layout=no\nTailscale=on\nFingerprint=on' \
  '{"username":"alice","profile":"minimal","desktop":"niri","timeZone":"Europe/Oslo","keyboardLayout":"no","useTailscale":true,"fingerprint":true}' \
  "the desktop, the place, Tailscale and fingerprints, on the small install"
setup_says '{"username": "alice", "keyboardVariant": "nodeadkeys"}' 'Keyboard variant=' \
  '{"username":"alice","keyboardVariant":""}' "a keyboard variant can be emptied"
setup_says '{"username": "alice", "useControlD": true}' 'DNS=^Quad9' \
  '{"username":"alice","encryptedDns":"quad9"}' "another DNS turns Control D off"
setup_says '{"username": "alice", "encryptedDns": "controld"}' 'DNS=^The network' \
  '{"username":"alice","encryptedDns":"none"}' "and so does the network's"
# useControlD is from before 7.0.0: whatever is saved puts it where it is now, and the DNS stays the same
setup_says '{"username": "alice", "useControlD": true}' 'Tailscale=on' \
  '{"username":"alice","encryptedDns":"controld","useTailscale":true}' "saving moves an old useControlD"
setup_says '{"username": "alice", "useControlD": false, "encryptedDns": "quad9"}' 'Tailscale=on' \
  '{"username":"alice","encryptedDns":"quad9","useTailscale":true}' "and one that's off goes"
setup_says '{"username": "alice", "profile": "minimal", "useControlD": true, "encryptedDns": "quad9"}' 'Tailscale=on' \
  '{"username":"alice","profile":"minimal","encryptedDns":"quad9","useTailscale":true}' "the small install keeps the DNS it used"
setup_says '{"username": "alice", "encryptedDns": "controld"}' 'Profile=^Small' \
  '{"username":"alice","encryptedDns":"controld","profile":"minimal"}' "Control D is kept for when the full system is back"
# a rebuild refuses both, so leaving the form as it is settles it
setup_says '{"username": "alice", "useControlD": true, "encryptedDns": "quad9"}' '' \
  '{"username":"alice","encryptedDns":"controld"}' "Control D next to another DNS becomes Control D only"
setup_says '{"username": "alice", "useControlD": true, "encryptedDns": "quad9"}' 'Profile=^Small' \
  '{"username":"alice","encryptedDns":"quad9","profile":"minimal"}' "and the other one on the small install, which has no Control D"
# usePassSshAgent, from before 7.2.0, moves the same way
setup_says '{"username": "alice", "usePassSshAgent": true}' 'Tailscale=on' \
  '{"username":"alice","sshAgent":"proton-pass","useTailscale":true}' "saving moves an old usePassSshAgent"
setup_says '{"username": "alice", "usePassSshAgent": false}' 'Tailscale=on' \
  '{"username":"alice","useTailscale":true}' "and one that's off goes, too"
setup_says '{"username": "alice", "usePassSshAgent": true}' "SSH agent=^The desktop's own" \
  '{"username":"alice","sshAgent":"desktop"}' "the desktop's own agent turns Proton Pass's off"
setup_says '{"username": "alice"}' $'SSH agent=^Proton Pass\nProton Pass vault=Work' \
  '{"username":"alice","sshAgent":"proton-pass","passSshVault":"Work"}' "Proton Pass's agent, with its vault"
setup_says '{"username": "alice"}' $'SSH agent=^Other\nThe agent\'s socket=~/.ssh/agent.sock' \
  '{"username":"alice","sshAgent":"custom","sshAgentSocket":"~/.ssh/agent.sock"}' "an agent of your own, at its socket"
setup_says '{"username": "alice", "batteryChargeLimit": 80}' 'Battery=100%' '{"username":"alice"}' "charging to 100% takes the limit out"
setup_says '{"username": "alice"}' 'Language=german' '{"username":"alice"}' "a language that isn't one is refused"
setup_at '{"username": "alice", "desktop": "none", "server": true}'
none=$(grep -c "^OpenSnitch" "$work/rows" || true)
setup_at '{"username": "alice"}'
if [[ $none == 0 ]] && grep -q "^OpenSnitch" "$work/rows" && ! grep -q '^None' "$work/rows"; then
  pass "setup: OpenSnitch isn't offered without a desktop, nor no desktop without a server"
else fail "setup offered: $(cat "$work/rows")"; fi
flake_at v6.0.0
echo '{"username": "alice", "desktop": "niri", "hostname": "box"}' >"$work/flake/settings.json"
echo '{"desktop": "gnome", "useOpenSnitch": false}' >"$work/flake/settings.from-pass.json"
if lib '[[ $(setting desktop) == niri && $(setting hostname) == box && $(setting useOpenSnitch) == true && $(setting server) == false && -z $(setting batteryChargeLimit) ]]'; then
  pass "lib: a setting is what settings.json has, or its default"
else fail "lib: setting: $(cat "$work/out")"; fi

# what the screen asks setup for: the questions, and what's wrong with a set of answers or what it
# would change, with nothing saved by either
flake_at v6.0.0
echo '{"username": "alice"}' >"$work/flake/settings.json"
setup_check() { # <answers> <jq test> <what the test is of>
  code=0
  printf '%s' "$1" | FLAKE_DIR=$work/flake EPHEMERAL_ROOT=$work/battery bash "$setup" --check >"$work/out" 2>&1 || code=$?
  if ((code == 0)) && jq -e "$2" "$work/out" >/dev/null && [[ $(<"$work/flake/settings.json") == '{"username": "alice"}' ]]; then
    pass "setup --check: $3"
  else fail "setup --check: $3: exit $code $(head -c 400 "$work/out")"; fi
}
setup_check '{}' '. == {errors: {}, changes: []}' "nothing answered changes nothing"
setup_check '{"desktop": "niri", "useTailscale": "true", "battery": "80"}' \
  '.errors == {} and [.changes[] | .name + ": " + .from + " > " + .to] == ["Desktop: Plasma > niri", "Tailscale VPN: off > on", "Battery charging: to 100% > to 80%"]' \
  "says what the answers change"
setup_check '{"locale": "german", "desktop": "none", "dns": "custom", "customDns": "9.9.9.9", "sshAgent": "proton-pass", "passSshVault": "", "battery": "12", "unlock": "tpm"}' \
  '.errors | keys == ["battery", "customDns", "desktop", "locale", "passSshVault", "unlock"]' "names every field that's wrong, at once"
setup_check '{"profile": "minimal", "dns": "controld", "controldId": "abc"}' '.errors | keys == ["dns"]' "Control D isn't there on the small install"
setup_check '{"sshAgent": "keychain"}' '.errors | keys == ["sshAgent"]' "an SSH agent that isn't on the menu is refused"
setup_check '{"sshAgent": "custom", "sshAgentSocket": ""}' '.errors | keys == ["sshAgentSocket"]' "an agent of your own needs a socket"
setup_check '{"sshAgent": "custom", "sshAgentSocket": "~/a b"}' '.errors | keys == ["sshAgentSocket"]' "a socket that can't be one is refused"
setup_check '{"dns": "controld", "controldId": ""}' '.errors | keys == ["controldId"]' "Control D needs an id"
setup_check '{"dns": "controld", "controldId": "a;b"}' '.errors | keys == ["controldId"]' "a resolver id that can't be one is refused"
code=0
printf '["profile"]' | FLAKE_DIR=$work/flake bash "$setup" --check >"$work/out" 2>&1 || code=$?
if ((code == 1)) && grep -q "one JSON object" "$work/out"; then
  pass "setup --check: answers it can't read are refused"
else fail "setup --check with a list exited $code: $(cat "$work/out")"; fi

# the resolver id: written root-only when Control D is picked, put in use when it's running already,
# and kept when the field is left empty
resolver=$ROOT/persist/etc/controld-resolver
rm -f "$resolver"
fake systemctl '[[ $1 == cat ]] && exit "${FAKE_CONTROLD:-1}"; echo "systemctl $*" >>"$CALLS"'
: >"$calls"
setup_at '{"username": "alice", "encryptedDns": "quad9"}' $'DNS=^Control D\nControl D resolver id= my-id '
if [[ $(cat "$resolver") == my-id && $(stat -c %a "$resolver") == 600 && ! -s $calls ]] &&
  [[ $(jq -c . "$work/flake/settings.json") == '{"username":"alice","encryptedDns":"controld"}' ]] &&
  ! grep -q my-id "$work/result"; then
  pass "setup: picking Control D saves its id, root-only, and turns the other DNS off"
else fail "setup with Control D: $(jq -c . "$work/flake/settings.json") $(tail -c 300 "$work/out")"; fi
FAKE_CONTROLD=0 setup_at '{"username": "alice", "useControlD": true}' 'Control D resolver id=other'
if [[ $(cat "$resolver") == other && $(<"$work/flake/settings.json") == '{"username": "alice", "useControlD": true}' ]] &&
  grep -q "systemctl restart controld-resolver.service systemd-resolved.service" "$calls"; then
  pass "setup: a new id for a Control D that's running is put in use"
else fail "setup with a new id: $(cat "$calls") $(tail -c 300 "$work/out")"; fi
setup_at '{"username": "alice", "useControlD": true}' 'Tailscale=on'
if [[ $(cat "$resolver") == other && $(jq .useTailscale "$work/flake/settings.json") == true ]]; then
  pass "setup: an id that's left empty stays as it was"
else fail "setup without an id: $(tail -c 300 "$work/out")"; fi
rm "$fakes/systemctl" "$resolver"

# settings.json changed by something else while the questions are open: the review was of the new one
# and the answers are for the old one, so neither is saved
setup_meanwhile() { # <settings.json> <what it becomes meanwhile> <what the test is of>
  flake_at v6.0.0
  printf '%s' "$1" >"$work/flake/settings.json"
  code=0
  MEANWHILE="settings.json=$2" ANSWERS=$'DNS=^Control D\nControl D resolver id=my-id' EPHEMERAL_ROOT=$work/battery \
    on_tty '' bash "$setup" || code=$?
  if ((code == 1)) && [[ $(<"$work/flake/settings.json") == "$2" && ! -e $resolver ]] &&
    grep -q "settings.json was changed while the questions were open" "$work/out"; then
    pass "setup: $3 while the questions are open stops it"
  else fail "setup: $3 meanwhile exited $code: $(<"$work/flake/settings.json") $(tail -c 300 "$work/out")"; fi
}
setup_meanwhile '{"username": "alice"}' '{"username": "alice", "encryptedDns": "quad9"}' "a setting that's added"
setup_meanwhile '{"username": "alice", "encryptedDns": "quad9"}' '{"username": "alice"}' "a setting that's removed"

# a TPM PIN is enrolled before anything is saved, so when that fails the settings stay
tpmr=$work/setuptpm
mkdir -p "$tpmr/dev" "$tpmr/sys/firmware/efi/efivars"
: >"$tpmr/dev/tpmrm0"
printf '\x06\x00\x00\x00\x01' >"$tpmr/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
fake cryptsetup 'echo "  device:  /dev/null"'
fake systemd-cryptenroll 'echo "systemd-cryptenroll $*" >>"$CALLS"
[[ -z ${FAKE_EDIT:-} ]] || printf "%s" "$FAKE_EDIT" >"$FLAKE_DIR/settings.json"
exit "${FAKE_ENROLL:-0}"'
sed -i 's/\[\[ -b \$dev \]\]/[[ -e $dev ]]/' "$setup"
setup_tpm() {
  flake_at v6.0.0
  echo '{"username": "alice", "secureBoot": true}' >"$work/flake/settings.json"
  ANSWERS=$'Unlocking the disk=^A TPM PIN$\nTailscale=on' EPHEMERAL_ROOT=$tpmr on_tty '' bash "$setup" || true
  jq -c '[.tpmUnlock, .useTailscale]' "$work/flake/settings.json"
}
failed=$(FAKE_ENROLL=1 setup_tpm)
if [[ $failed == '[null,null]' ]] && grep -q "the TPM wasn't enrolled; nothing changed" "$work/out" && [[ $(setup_tpm) == '[true,true]' ]]; then
  pass "setup: a TPM PIN that isn't enrolled changes nothing, and one that is turns tpmUnlock on"
else fail "setup with a TPM PIN: $failed $(tail -c 300 "$work/out")"; fi
tpm_setup() { # <settings.json> <answers>: with its exit code in $code
  flake_at v6.0.0
  printf '%s' "$1" >"$work/flake/settings.json"
  code=0
  ANSWERS=$2 EPHEMERAL_ROOT=$tpmr on_tty '' bash "$setup" || code=$?
}
off='{"username": "alice", "secureBoot": true}'
on='{"username": "alice", "secureBoot": true, "tpmUnlock": true}'
to_pin='Unlocking the disk=^A TPM PIN$'
to_passphrase='Unlocking the disk=^The passphrase$'
tpm_setup "$on" "$to_passphrase"
if ((code == 0)) && [[ $(jq .tpmUnlock "$work/flake/settings.json") == false ]] && grep -q -- '--wipe-slot=tpm2' "$calls" && ! grep -q -- --tpm2-device "$calls"; then
  pass "setup: going back to the passphrase removes the TPM slot and turns tpmUnlock off"
else fail "setup back to the passphrase exited $code: $(<"$calls") $(tail -c 300 "$work/out")"; fi
tpm_setup "$on" 'Unlocking the disk=enrolled again'
if ((code == 0)) && [[ $(<"$work/flake/settings.json") == "$on" ]] && grep -q -- --tpm2-device "$calls"; then
  pass "setup: a TPM PIN can be enrolled again with the settings as they are"
else fail "setup enrolling again exited $code: $(<"$calls") $(tail -c 300 "$work/out")"; fi
# the Control D id goes first, so when that can't be written the disk isn't touched
cp "$fakes/sudo" "$work/fake-sudo"
fake sudo '[[ $1 != install ]] || { cat >/dev/null; exit 1; }; exec "$FAKE_SUDO" "$@"'
for from in "$off" "$on"; do
  to=$to_pin
  [[ $from == "$off" ]] || to=$to_passphrase
  FAKE_SUDO=$work/fake-sudo tpm_setup "$from" "$to"$'\nDNS=^Control D\nControl D resolver id=my-id'
  if ((code == 1)) && [[ $(<"$work/flake/settings.json") == "$from" ]] && ! grep -q cryptenroll "$calls" &&
    grep -q "nothing else was changed" "$work/out"; then
    pass "setup: a Control D id that can't be written leaves the TPM as it was (${to#*=^})"
  else fail "setup with an id that can't be written exited $code: $(<"$calls") $(tail -c 300 "$work/out")"; fi
done
mv "$work/fake-sudo" "$fakes/sudo"
# the settings can't be saved once the disk is changed: it says what's on the disk now
FAKE_EDIT='{"username": "alice", "secureBoot": true, "extras": true}' tpm_setup "$off" "$to_pin"
if ((code == 1)) && [[ $(jq -c 'keys' "$work/flake/settings.json") == '["extras","secureBoot","username"]' ]] &&
  grep -q "settings.json was changed meanwhile" "$work/out" && grep -q "The TPM PIN is enrolled on the disk, but" "$work/out"; then
  pass "setup: a settings.json changed while the PIN was typed stays, and it says the PIN is enrolled"
else fail "setup with an edit during the TPM step exited $code: $(<"$work/flake/settings.json") $(tail -c 400 "$work/out")"; fi
fake mv '[[ ${*: -1} != */settings.json ]] || exit 1; exec "$REAL_MV" "$@"'
REAL_MV=$(PATH=${PATH#*:} command -v mv) tpm_setup "$on" "$to_passphrase"
rm "$fakes/mv"
if ((code == 1)) && [[ $(<"$work/flake/settings.json") == "$on" ]] && grep -q "could not write" "$work/out" &&
  grep -q "The TPM slot is gone from the disk, but" "$work/out"; then
  pass "setup: when the settings can't be saved after the TPM slot is removed, it says so"
else fail "setup with a failing save after the TPM exited $code: $(tail -c 400 "$work/out")"; fi
rm "$fakes/cryptsetup" "$fakes/systemd-cryptenroll"
setup=$(tool ephemeral-setup)

# rebuilding is its own choice at the end
fake ephemeral-update 'echo "ephemeral-update $*" >>"$CALLS"'
: >"$calls"
setup_at '{"username": "alice"}' 'Tailscale=on'
quiet=$(<"$calls")
ACTION=rebuild setup_at '{"username": "alice"}' 'Tailscale=on'
if [[ -z $quiet && $(<"$calls") == "ephemeral-update " ]] && grep -q "tailscale up" "$work/out"; then
  pass "setup: saves without a rebuild, or rebuilds and says what's next"
else fail "setup and a rebuild: '$quiet' '$(<"$calls")' $(tail -c 300 "$work/out")"; fi
rm "$fakes/ephemeral" "$fakes/ephemeral-update"

flake_at v4.2.0
if lib "[[ \$(pinned_release '$work/flake') == v4.2.0 ]]"; then
  pass "lib: pinned_release reads the tag flake.nix pins"
else fail "lib: pinned_release"; fi
for tag in v4.3.0 'v4.3.0; reboot' v4.3 latest ''; do
  want=""
  [[ $tag == v4.3.0 ]] && want=v4.3.0
  if FAKE_LATEST=$tag lib "[[ \$(latest_release) == '$want' ]]"; then
    pass "lib: latest_release gives '${want}' for a release tagged '$tag'"
  else fail "lib: latest_release with '$tag'"; fi
done
if FAKE_OFFLINE=1 lib '[[ -z $(latest_release) ]]'; then
  pass "lib: latest_release is empty offline"
else fail "lib: latest_release offline"; fi
newer=0
lib 'is_newer v4.10.0 v4.9.0 && is_newer v5.0.0 v4.9.9' || newer=1
lib '! is_newer v4.9.0 v4.10.0 && ! is_newer v4.9.0 v4.9.0 && ! is_newer "v5.0.0; x" v4.0.0 && ! is_newer "" v4.0.0 && ! is_newer v4.1.0 ""' || newer=1
if ((newer == 0)); then
  pass "lib: is_newer orders versions as numbers, and refuses anything that isn't vX.Y.Z"
else fail "lib: is_newer"; fi

fake systemd-cryptenroll 'echo "systemd-cryptenroll $*" >>"$CALLS"'
: >"$calls"
if lib 'tpm_enroll /dev/vda2' &&
  grep -qxF "systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 --tpm2-with-pin=yes --wipe-slot=tpm2 /dev/vda2" "$calls"; then
  pass "lib: tpm_enroll binds to PCR 7 with a PIN, and replaces only an older TPM slot"
else fail "lib: tpm_enroll"; fi
: >"$calls"
if lib 'tpm_remove /dev/vda2' && grep -qxF "systemd-cryptenroll --wipe-slot=tpm2 /dev/vda2" "$calls"; then
  pass "lib: tpm_remove wipes the TPM slot and no other"
else fail "lib: tpm_remove"; fi
rm "$fakes/systemd-cryptenroll"
tr=$work/tpmroot
mkdir -p "$tr/dev" "$tr/sys/firmware/efi/efivars"
absent=0
EPHEMERAL_ROOT=$tr lib '! tpm_present && [[ -z $(efi_flag SecureBoot) ]]' || absent=1
: >"$tr/dev/tpmrm0"
printf '\x06\x00\x00\x00\x01' >"$tr/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
if ((absent == 0)) && EPHEMERAL_ROOT=$tr lib 'tpm_present && [[ $(efi_flag SecureBoot) == 1 ]]'; then
  pass "lib: tpm_present and efi_flag see the TPM and the firmware's Secure Boot state, and their absence"
else fail "lib: tpm_present or efi_flag"; fi
hidden=$work/hidden
mkdir -p "$hidden/sys/kernel/boot_params" "$hidden/sys/firmware/efi/efivars"
boot_params() { {
  head -c 492 /dev/zero
  printf '%b' "$1"
  head -c 100 /dev/zero
} >"$hidden/sys/kernel/boot_params/data"; }
boot_params '\x03'
if EPHEMERAL_ROOT=$hidden lib 'secure_boot_on' && boot_params '\x02' && ! EPHEMERAL_ROOT=$hidden lib 'secure_boot_on' &&
  EPHEMERAL_ROOT=$tr lib 'secure_boot_on'; then
  pass "lib: secure_boot_on reads the firmware, and the kernel's record when the firmware hides its variables"
else fail "lib: secure_boot_on"; fi
boot_params '\x03'
mkdir -p "$hidden/etc/ephemeral"
: >"$hidden/etc/ephemeral/secure-boot"
fake systemctl '[[ $1 == is-active ]] && exit 1; exit 0'
USER=alice EPHEMERAL_ROOT=$hidden FLAKE_DIR=$work/flake FAKE_OFFLINE=1 bash "$doctor" >"$work/out" 2>&1 || true
rm "$fakes/systemctl"
if grep -qF "Secure Boot is on" "$work/out" && grep -qF "can't be checked" "$work/out" && ! grep -qF "no list of revoked" "$work/out"; then
  pass "doctor: Secure Boot hidden from Linux but on is reported as on, and the dbx as unknown, not missing"
else fail "doctor: Secure Boot with hidden variables"; fi

srv=$work/server-root
mkdir -p "$srv/etc/ephemeral" "$srv/dev" "$srv/sys/firmware/efi/efivars" "$srv/persist/etc/ssh/initrd"
: >"$srv/etc/ephemeral/server"
: >"$srv/dev/tpmrm0"
printf '\x06\x00\x00\x00\x01' >"$srv/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
doctor_srv() {
  USER=alice EPHEMERAL_ROOT=$srv FLAKE_DIR=$work/flake FAKE_OFFLINE=1 bash "$doctor" >"$work/out" 2>&1 || true
  grep -c "$1" "$work/out" || true
}
fake systemctl '[[ $1 == is-active ]] && exit 1; exit 0'
missing=$(doctor_srv "no key for unlocking")
printf -- '-----BEGIN a plain key\n' >"$srv/persist/etc/ssh/initrd/boot-key"
unsealed=$(doctor_srv "isn't sealed to the TPM, so")
printf 'sealed\n' >"$srv/persist/etc/ssh/initrd/boot-key"
sealed=$(doctor_srv "with its key sealed to the TPM")
rm "$fakes/systemctl"
if ((missing == 1 && unsealed == 1 && sealed == 1)); then
  pass "doctor: a server's key for unlocking over SSH: missing, unsealed with a TPM to seal it, and sealed"
else fail "doctor: a server's key for unlocking over SSH ($missing $unsealed $sealed)"; fi
backup=$(tool backup-setup)
fake findmnt 'case "$2 $FAKE_FSTYPE" in FSTYPE*) echo "$FAKE_FSTYPE" ;; SOURCE*) echo "$FAKE_SOURCE" ;; esac'
fake cryptsetup 'exit 1'
flake_at v4.17.0
bjson=$work/flake/backup.json
box=ssh://u1@u1.your-storagebox.de:23/./borg
if bash "$backup" add storagebox "$box" >"$work/out" 2>&1 &&
  [[ $(jq -c . "$bjson") == "[{\"label\":\"storagebox\",\"path\":\"$box\"}]" ]] &&
  mkdir "$work/disk" && FAKE_FSTYPE=ext4 FAKE_SOURCE=/dev/sdb1 bash "$backup" add usb "$work/disk/borg" >"$work/out" 2>&1 && [[ $(jq length "$bjson") == 2 ]]; then
  pass "backup-setup: adds repositories to backup.json"
else fail "backup-setup add: $(cat "$work/out")"; fi
refused=0
FAKE_FSTYPE=tmpfs FAKE_SOURCE=tmpfs bash "$backup" add ram "$work/disk/ram" >"$work/out" 2>&1 || refused=1
if ((refused)) && grep -q "in memory" "$work/out" && ! bash "$backup" add gone /run/media/alice/none/borg >"$work/out" 2>&1 &&
  grep -q "plug the disk in" "$work/out" && [[ $(jq length "$bjson") == 2 ]]; then
  pass "backup-setup: refuses a folder that's gone at the next boot, or isn't there"
else fail "backup-setup with a folder in memory: $(cat "$work/out")"; fi
refused=0
for args in "storagebox $box" "x ssh://host/;reboot" "x relative/folder" "a.b /mnt/borg" "x https://example.com/borg"; do
  # shellcheck disable=SC2086 # one argument per word
  if ! bash "$backup" add $args >"$work/out" 2>&1; then refused=$((refused + 1)); fi
done
if ((refused == 5)) && [[ $(jq length "$bjson") == 2 ]]; then
  pass "backup-setup: refuses a label that's taken, and labels and repositories that don't fit the rules"
else fail "backup-setup refused $refused of 5"; fi
cp "$bjson" "$bjson.good"
# only a file that isn't there starts a new list
while IFS='|' read -r what content; do
  printf '%b' "$content" >"$bjson.bad"
  cp "$bjson.bad" "$bjson"
  refused=0
  for args in "add other $box" "remove storagebox"; do
    # shellcheck disable=SC2086 # one argument per word
    if ! bash "$backup" $args >"$work/out" 2>&1 && grep -q "isn't a list of repositories" "$work/out"; then refused=$((refused + 1)); fi
  done
  if ((refused == 2)) && cmp -s "$bjson" "$bjson.bad"; then
    pass "backup-setup: a backup.json that's $what is left as it is"
  else fail "backup-setup with a backup.json that's $what: refused $refused of 2, $(cat "$work/out" "$bjson")"; fi
done <<LISTS
not JSON|[{"label": "storagebox", "path": "$box"},]\n
cut off|[{"label": "storagebox", "path": "ssh://u1
empty|
two lists|[{"label": "storagebox", "path": "$box"}]\n[]\n
an object|{"label": "storagebox", "path": "$box"}\n
missing a path|[{"label": "storagebox"}]\n
LISTS
cp "$bjson.good" "$bjson"
chmod 000 "$bjson"
refused=0
for args in "add other $box" "remove storagebox"; do
  # shellcheck disable=SC2086
  if ! bash "$backup" $args >"$work/out" 2>&1 && grep -q "can't read" "$work/out"; then refused=$((refused + 1)); fi
done
chmod 644 "$bjson"
if ((refused == 2)) && cmp -s "$bjson" "$bjson.good"; then
  pass "backup-setup: a backup.json that can't be opened is left as it is"
else fail "backup-setup with an unreadable backup.json: refused $refused of 2, $(cat "$work/out")"; fi
jq --arg p "$box" '. + [{label: "usb", path: $p}]' "$bjson.good" >"$bjson.bad" && cp "$bjson.bad" "$bjson"
if ! bash "$backup" remove usb >"$work/out" 2>&1 && cmp -s "$bjson" "$bjson.bad" && grep -q "2 repositories called usb" "$work/out"; then
  pass "backup-setup: two repositories of one name aren't both removed"
else fail "backup-setup remove with two of that name: $(cat "$work/out")"; fi
cp "$bjson.good" "$bjson"
fake mv 'exit 1'
refused=0
for args in "add other $box" "remove storagebox"; do
  # shellcheck disable=SC2086
  if ! bash "$backup" $args >"$work/out" 2>&1 && ! grep -qE '^(Added|Removed)' "$work/out"; then refused=$((refused + 1)); fi
done
rm "$fakes/mv"
if ((refused == 2)) && cmp -s "$bjson" "$bjson.good" && [[ -z $(find "$work/flake" -name 'backup.json.??????') ]]; then
  pass "backup-setup: when backup.json can't be written, it says so and nothing is left behind"
else fail "backup-setup with a failing write: refused $refused of 2, $(ls "$work/flake") $(cat "$work/out")"; fi
rm -f "$bjson".*
if bash "$backup" remove usb >"$work/out" 2>&1 && [[ $(jq -r '.[].label' "$bjson") == storagebox ]] &&
  ! bash "$backup" remove usb >"$work/out" 2>&1; then
  pass "backup-setup: removes a repository, and says when there's none of that name"
else fail "backup-setup remove: $(cat "$work/out")"; fi
rm "$fakes/findmnt" "$fakes/cryptsetup"
borg=$ROOT/persist/etc/borg
fake pass-cli 'exit 1'
code=0
bash "$backup" --from-pass >"$work/out" 2>&1 </dev/null || code=$?
if ((code == 1)) && grep -q 'is pass-cli logged in' "$work/out" && [[ ! -e $borg/passphrase && ! -e $borg/passphrase.new ]]; then
  pass "backup-setup --from-pass: says why there's no passphrase and leaves no empty file"
else fail "backup-setup --from-pass logged out exited $code: $(cat "$work/out")"; fi
rm "$fakes/pass-cli"
if on_tty 'correct horse\ncorrect horse\n' bash "$backup" && [[ $(cat "$borg/passphrase") == "correct horse" ]] &&
  [[ $(stat -c %a "$borg/passphrase") == 600 && $(stat -c %a "$borg") == 700 ]] &&
  grep -qF "$(cat "$borg/ssh_key.pub")" "$work/out"; then
  pass "backup-setup: makes root's key and keeps the typed passphrase root-only, and shows the key to add"
else fail "backup-setup: $(cat "$work/out")"; fi
key=$(cat "$borg/ssh_key.pub")
if on_tty '' bash "$backup" && [[ $(cat "$borg/ssh_key.pub") == "$key" ]] && grep -q "already in" "$work/out"; then
  pass "backup-setup: run again, it keeps the key and the passphrase"
else fail "backup-setup again: $(cat "$work/out")"; fi

bk=$work/backup-root
mkdir -p "$bk/etc/borgmatic" "$bk/persist/etc/borg"
: >"$bk/etc/borgmatic/config.yaml"
doctor_bk() {
  USER=alice EPHEMERAL_ROOT=$bk FLAKE_DIR=$work/flake FAKE_OFFLINE=1 bash "$doctor" >"$work/out" 2>&1 || true
  grep -c "$1" "$work/out" || true
}
fake systemctl '[[ $1 == is-failed ]] && exit "${FAKE_FAILED:-1}"; [[ $1 == is-active ]] && exit 1; exit 0'
nokey=$(doctor_bk "passphrase or SSH key is missing")
echo x >"$bk/persist/etc/borg/ssh_key"
echo x >"$bk/persist/etc/borg/passphrase"
failed=$(FAKE_FAILED=0 doctor_bk "the last scheduled backup failed")
fake journalctl '[[ $* == *MESSAGE_ID=7ad2d189f7e94e70a38c781354912448* && -n ${FAKE_LAST:-} ]] || exit 0
echo "$(date -d "$FAKE_LAST" +%Y-%m-%dT%H:%M:%S%z) host systemd[1]: borgmatic.service: Deactivated successfully."'
never=$(doctor_bk "none has finished yet")
fine=$(FAKE_LAST="5 hours ago" doctor_bk "scheduled backups are on, and the last one finished")
old=$(FAKE_LAST="9 days ago" doctor_bk "the last scheduled backup finished 9 days ago")
if ((nokey == 1 && failed == 1 && never == 1 && fine == 1 && old == 1)); then
  pass "doctor: scheduled backups without their passphrase, failed, never run, working, and too long ago"
else fail "doctor: scheduled backups ($nokey $failed $never $fine $old)"; fi
mkdir -p "$bk/run/current-system/etc"
printf 'BUILD_ID="26.11.%s.abc"
' "$(date -d '40 days ago' +%Y%m%d)" >"$bk/run/current-system/etc/os-release"
old=$(doctor_bk "packages are from .* 40 days ago")
printf 'BUILD_ID="26.11.%s.abc"
' "$(date -d '10 days ago' +%Y%m%d)" >"$bk/run/current-system/etc/os-release"
new=$(doctor_bk "packages are from")
if ((old == 1 && new == 0)); then
  pass "doctor: packages older than a month are pointed out, whatever the newest release is"
else fail "doctor: old packages ($old $new)"; fi
off=$(doctor_bk "Flatpak")
mkdir -p "$bk/etc/systemd/user"
: >"$bk/etc/systemd/user/flatpak-update.timer"
fine=$(doctor_bk "Flatpak apps are updated once a week")
failed=$(FAKE_FAILED=0 doctor_bk "the last weekly Flatpak update failed")
rm "$fakes/systemctl"
if ((off == 0 && fine == 1 && failed == 1)); then
  pass "doctor: weekly Flatpak updates, off, working, and after a failed run"
else fail "doctor: Flatpak updates ($off $fine $failed)"; fi

if lib 'valid_controld_id abc-1_2 && ! valid_controld_id "a b" && ! valid_controld_id "x;y" && ! valid_controld_id ""'; then
  pass "lib: valid_controld_id takes the rule from the settings rules"
else fail "lib: valid_controld_id"; fi

if lib 'ask "go on?"'; then fail "lib: ask said yes without a terminal"; else
  pass "lib: ask is a no without a terminal"
fi
if ! lib require_tty && grep -q 'in a terminal' "$work/out"; then
  pass "lib: require_tty stops without a terminal and says why"
else fail "lib: require_tty"; fi

mkdir -p "$work/wf" && printf 'old\n' >"$work/wf/f.json" && chmod 640 "$work/wf/f.json"
if lib "printf 'new\n' | write_flake_file '$work/wf/f.json' 640" && [[ $(<"$work/wf/f.json") == new ]] &&
  [[ $(stat -c %a "$work/wf/f.json") == 640 ]] && [[ $(find "$work/wf" -type f | wc -l) == 1 ]]; then
  pass "lib: write_flake_file replaces the file, keeps the mode it's given and leaves nothing beside it"
else fail "lib: write_flake_file"; fi
if ! lib "printf 'newer\n' | write_flake_file '$work/wf/f.json' 999" && [[ $(<"$work/wf/f.json") == new ]] &&
  [[ $(find "$work/wf" -type f | wc -l) == 1 ]]; then
  pass "lib: a write_flake_file that fails leaves the file as it was, with no temp file"
else fail "lib: a failed write_flake_file"; fi
printf '{"a": 1}\n' >"$work/wf/s.json"
if ! lib "jq_edit '$work/wf/s.json' '.a |'" && [[ $(jq -c . "$work/wf/s.json") == '{"a":1}' ]]; then
  pass "lib: jq_edit with a broken filter leaves the file as it was"
else fail "lib: jq_edit with a broken filter"; fi
if lib "jq_edit '$work/wf/s.json' '.a = 2'" && [[ $(jq -c . "$work/wf/s.json") == '{"a":2}' ]]; then
  pass "lib: jq_edit edits the file"
else fail "lib: jq_edit"; fi

rm -rf "$work/sf" && mkdir -p "$work/sf"
if ! FLAKE_DIR=$work/sf lib 'flake=$(require_flake)' && grep -q "no flake at $work/sf" "$work/out"; then
  pass "lib: require_flake stops when there's no flake.nix"
else fail "lib: require_flake"; fi
: >"$work/sf/flake.nix"
printf '{"desktop": "gnome"}\n' >"$work/sf/settings.json"
if FLAKE_DIR=$work/sf lib '[[ $(require_flake) == '"$work/sf"' && $(setting desktop) == gnome && -z $(setting nothing) ]]'; then
  pass "lib: require_flake gives the folder, and setting reads settings.json"
else fail "lib: require_flake and setting"; fi
rm "$work/sf/settings.json" && : >"$work/sf/settings.nix"
if ! FLAKE_DIR=$work/sf lib 'd=$(setting desktop)' && grep -q 'settings.nix has to be converted' "$work/out"; then
  pass "lib: setting stops on a leftover settings.nix, as a rebuild does"
else fail "lib: setting with settings.nix"; fi

# a small catalog: three defaults, one of them for GNOME only and one a terminal app, one app for
# Plasma only, and Passwords, which the config's order puts before Gaming and the alphabet after it
cat >"$work/catalog.json" <<'JSON'
{
  "firefox": {"label": "Firefox", "category": "Browsers", "default": true, "desktops": []},
  "tweaks": {"label": "GNOME Tweaks", "category": "Utilities", "default": true, "desktops": ["gnome"]},
  "discover": {"label": "Discover", "category": "Utilities", "default": false, "desktops": ["plasma"]},
  "steam": {"label": "Steam", "category": "Gaming", "default": false, "desktops": []},
  "htop": {"label": "htop", "category": "Terminal", "default": true, "desktops": []},
  "keepassxc": {"label": "KeePassXC", "category": "Passwords", "default": false, "desktops": []}
}
JSON
printf '["-firefox", "discover", "steam"]\n' >"$work/apps.json"
if lib "[[ \$(apps_picked '$work/catalog.json' '$work/apps.json' | paste -sd ' ') == 'discover htop steam tweaks' ]]"; then
  pass "lib: apps_picked has what apps.json lists and the defaults it doesn't untick"
else fail "lib: apps_picked: $(cat "$work/out")"; fi
if lib "[[ \$(apps_picked '$work/catalog.json' '$work/none.json' | paste -sd ' ') == 'firefox htop tweaks' ]]"; then
  pass "lib: apps_picked with no apps.json is the defaults"
else fail "lib: apps_picked without apps.json"; fi
if lib "[[ \$(apps_offered '$work/catalog.json' gnome Utilities) == tweaks && \$(apps_offered '$work/catalog.json' plasma Utilities) == discover && \$(apps_categories '$work/catalog.json' plasma | paste -sd ' ') == 'Browsers Passwords Gaming Terminal Utilities' ]]"; then
  pass "lib: an app for one desktop is only offered on that one, and the categories come in the config's order"
else fail "lib: apps_offered and apps_categories"; fi
if lib "[[ \$(printf 'steam\ntweaks\n' | apps_file '$work/catalog.json' | jq -c .) == '[\"-firefox\",\"-htop\",\"steam\",\"tweaks\"]' ]]"; then
  pass "lib: apps_file writes the picks, and -<name> for an unticked default"
else fail "lib: apps_file: $(cat "$work/out")"; fi
# without a desktop: only the terminal apps, and only those among the defaults
if lib "[[ \$(apps_picked '$work/catalog.json' '$work/none.json' none) == htop && \$(apps_categories '$work/catalog.json' none) == Terminal && \$(apps_offered '$work/catalog.json' none) == htop && \$(printf 'htop\n' | apps_file '$work/catalog.json' none | jq -c .) == '[\"htop\"]' && \$(printf '' | apps_file '$work/catalog.json' none | jq -c .) == '[\"-htop\"]' ]]"; then
  pass "lib: without a desktop, only terminal apps are offered, and only the terminal defaults are picked"
else fail "lib: apps without a desktop: $(cat "$work/out")"; fi
# the cases host-builder.nix is checked with too, so the command and a rebuild pick the same apps
jq .catalog "$APP_RULE" >"$work/rule-catalog.json"
while read -r case; do
  jq .apps <<<"$case" >"$work/rule-apps.json"
  desktop=$(jq -r .desktop <<<"$case")
  # apps_picked keeps the ones for other desktops, which a rebuild leaves out
  lib "apps_picked '$work/rule-catalog.json' '$work/rule-apps.json' $desktop" || true
  if [[ $(jq -Rnc --slurpfile c "$work/rule-catalog.json" --arg d "$desktop" \
    '[inputs | . as $id | select($c[0][$id].desktops | . == [] or index($d))]' "$work/out") == "$(jq -c .picked <<<"$case")" ]]; then
    pass "lib: apps_picked agrees with a rebuild for $case"
  else fail "lib: apps_picked for $case: $(paste -sd ' ' "$work/out")"; fi
done < <(jq -c '.cases[]' "$APP_RULE")
printf '{"not": "a list"}\n' >"$work/bad-apps.json"
if ! lib "apps_check '$work/bad-apps.json'" && grep -q 'has to be a list' "$work/out"; then
  pass "lib: apps_check stops on an apps.json that isn't a list"
else fail "lib: apps_check"; fi

# ephemeral-apps without its screens, as the Noctalia plugin uses it: on GNOME, Firefox unticked
# but still installed until a rebuild, Steam picked but not built yet, and KeePassXC with a warning
apps=$(tool ephemeral-apps)
rm -rf "$work/af" "$work/aroot" && mkdir -p "$work/af" "$work/aroot/etc/ephemeral"
: >"$work/af/flake.nix"
printf '{"desktop": "gnome"}\n' >"$work/af/settings.json"
printf '["-firefox", "steam"]\n' >"$work/af/apps.json"
printf '["firefox", "tweaks", "htop"]\n' >"$work/aroot/etc/ephemeral/apps.json"
jq '.keepassxc.warn = "it keeps a database of passwords"' "$work/catalog.json" >"$work/catalog-warn.json"
apps_cli() { CATALOG=$work/catalog-warn.json FLAKE_DIR=$work/af EPHEMERAL_ROOT=$work/aroot bash "$apps" "$@" >"$work/out" 2>&1 </dev/null; }
if apps_cli list --json && jq -e '[.apps[] | {id, picked, installed}] == [
    {id: "firefox", picked: false, installed: true}, {id: "tweaks", picked: true, installed: true},
    {id: "htop", picked: true, installed: true}, {id: "keepassxc", picked: false, installed: false},
    {id: "steam", picked: true, installed: false}]' "$work/out" >/dev/null &&
  jq -e '.apps[] | select(.id == "keepassxc") | .warn == "it keeps a database of passwords"' "$work/out" >/dev/null; then
  pass "apps list --json: what's offered here, picked in apps.json, and built into this system"
else fail "apps list --json: $(head -c 400 "$work/out")"; fi
if jq -e '.version == 1 and .desktop == "gnome" and .running_desktop == "gnome" and .needs_sudo == false
    and ([.apps[] | {(.id): .state}] | add) == {firefox: "remove", tweaks: "installed", htop: "installed", keepassxc: "available", steam: "add"}' \
  "$work/out" >/dev/null; then
  pass "apps list --json: each app's state, the desktop it's for, and that saving needs no sudo"
else fail "apps list --json state: $(head -c 400 "$work/out")"; fi
if apps_cli list && grep -qx 'to add    steam  Steam · Gaming' "$work/out" && grep -qx 'to remove firefox  Firefox · Browsers' "$work/out" &&
  grep -qx 'installed htop  htop · Terminal' "$work/out"; then
  pass "apps list: says what's waiting for a rebuild"
else fail "apps list: $(head -c 400 "$work/out")"; fi
if ! apps_cli add keepassxc && grep -q 'it keeps a database of passwords' "$work/out" &&
  [[ $(jq -c . "$work/af/apps.json") == '["-firefox","steam"]' ]]; then
  pass "apps add shows an app's warning and saves nothing without --yes"
else fail "apps add with a warning: $(head -c 300 "$work/out")"; fi
if apps_cli add --yes keepassxc && apps_cli remove htop &&
  [[ $(jq -c . "$work/af/apps.json") == '["-firefox","-htop","keepassxc","steam","tweaks"]' ]]; then
  pass "apps add --yes and remove save apps.json, with -<name> for an unticked default"
else fail "apps add and remove: $(jq -c . "$work/af/apps.json") $(head -c 300 "$work/out")"; fi
# in a terminal it asks instead, and only a yes adds it
cp "$work/af/apps.json" "$work/apps.asked"
printf '["steam"]\n' >"$work/af/apps.json"
asked() { CATALOG=$work/catalog-warn.json FLAKE_DIR=$work/af EPHEMERAL_ROOT=$work/aroot on_tty "$1" bash "$apps" add keepassxc; }
code=0
asked $'n\n' || code=$?
if ((code == 1)) && grep -q 'it keeps a database of passwords' "$work/out" && [[ $(<"$work/af/apps.json") == '["steam"]' ]] &&
  asked $'y\n' && jq -e 'index("keepassxc") != null' "$work/af/apps.json" >/dev/null; then
  pass "apps add in a terminal: shows the warning, asks, and adds it only on a yes"
else fail "apps add on a terminal (exit $code): $(jq -c . "$work/af/apps.json") $(tail -c 300 "$work/out")"; fi
# without a list of what's built or of the Flatpaks, nothing is said to be there or on its way
jq '.steam.flatpak = "com.valvesoftware.Steam"' "$work/catalog.json" >"$work/catalog-flatpak.json"
printf '["-firefox", "steam"]\n' >"$work/af/apps.json"
states() { # <root> <the Flatpaks, or nothing when they can't be listed>
  fake flatpak "${2:-exit 1}"
  CATALOG=$work/catalog-flatpak.json FLAKE_DIR=$work/af EPHEMERAL_ROOT=$1 bash "$apps" list --json 2>/dev/null </dev/null |
    jq -r '[.apps[] | select(.id == ("steam", "firefox", "htop", "keepassxc")) | "\(.id)=\(.state)"] | sort | join(" ")'
}
mkdir -p "$work/aroot-steam/etc/ephemeral" "$work/aroot-none"
printf '["firefox", "htop", "steam", "tweaks"]\n' >"$work/aroot-steam/etc/ephemeral/apps.json"
got="$(states "$work/aroot-steam" 'echo org.other.App')|$(states "$work/aroot-steam" 'echo com.valvesoftware.Steam')|$(states "$work/aroot-steam")|$(states "$work/aroot-none" 'echo com.valvesoftware.Steam')"
if [[ $got == "firefox=remove htop=installed keepassxc=available steam=download|firefox=remove htop=installed keepassxc=available steam=installed|firefox=remove htop=installed keepassxc=available steam=unknown|firefox=unknown htop=unknown keepassxc=unknown steam=unknown" ]]; then
  pass "apps list --json: a Flatpak that didn't download, and unknown for what can't be read"
else fail "apps list --json states: $got"; fi
rm "$fakes/flatpak"
# apps.json that only root can write, and a desktop that changes with the next rebuild
chmod 444 "$work/af/apps.json"
printf '{"desktop": "plasma"}\n' >"$work/af/settings.json"
printf 'gnome\n' >"$work/aroot/etc/ephemeral/desktop"
if CATALOG=$work/catalog.json FLAKE_DIR=$work/af EPHEMERAL_ROOT=$work/aroot bash "$apps" list --json 2>/dev/null </dev/null |
  jq -e '.needs_sudo == true and .desktop == "plasma" and .running_desktop == "gnome"' >/dev/null; then
  pass "apps list --json: says when saving needs sudo, and when the next rebuild changes the desktop"
else fail "apps list --json: needs_sudo or the desktops"; fi
rm "$work/aroot/etc/ephemeral/desktop"
printf '{"desktop": "gnome"}\n' >"$work/af/settings.json"
mv -f "$work/apps.asked" "$work/af/apps.json"
# two at once, as the panel starts them when two apps are ticked quickly
cp "$work/af/apps.json" "$work/apps.before"
lost=0
for _ in 1 2 3 4 5; do
  printf '[]\n' >"$work/af/apps.json"
  for id in steam keepassxc; do
    CATALOG=$work/catalog.json FLAKE_DIR=$work/af EPHEMERAL_ROOT=$work/aroot bash "$apps" add "$id" >/dev/null 2>&1 </dev/null &
  done
  wait
  jq -e 'contains(["steam", "keepassxc"])' "$work/af/apps.json" >/dev/null || lost=$((lost + 1))
done
if ((lost == 0)); then
  pass "apps add: two started together both keep their app"
else fail "apps add: an app was lost in $lost of 5 pairs"; fi
# the picker, with an app added by another command while it's open: both changes are kept
printf '["-firefox"]\n' >"$work/af/apps.json"
fake ephemeral '[[ "$1 $2" == "--screen apps" ]] || exit 1
shift 2
"$@" --form >"$FORM" </dev/null || exit 1
[[ -z ${MEANWHILE:-} ]] || printf "%s\n" "$MEANWHILE" >"$FLAKE_DIR/apps.json"
[[ -z ${DESKTOP:-} ]] || printf "{\"desktop\": \"%s\"}\n" "$DESKTOP" >"$FLAKE_DIR/settings.json"
printf "%s" "$PICKED" >&3'
picker() { # <what the screen hands over> [apps.json as another command saves it meanwhile]
  FORM=$work/form PICKED=$1 MEANWHILE=${2:-} CATALOG=$work/catalog.json FLAKE_DIR=$work/af EPHEMERAL_ROOT=$work/aroot \
    on_tty '' bash "$apps"
}
picker '{"add": ["steam"], "remove": [], "action": "save"}' '["-firefox", "keepassxc"]' || true
if [[ $(jq -c . "$work/af/apps.json") == '["-firefox","htop","keepassxc","steam","tweaks"]' ]]; then
  pass "apps: saving the picker keeps what another command added while it was open"
else fail "apps: the picker saved $(jq -c . "$work/af/apps.json"): $(tail -c 300 "$work/out")"; fi
if apps_cli list --json && jq -e --slurpfile list "$work/out" '.version == 1 and (.apps | map(.id)) == ($list[0].apps | map(.id))
    and .categories == ["Browsers", "Passwords", "Gaming", "Terminal", "Utilities"] and .notes == []
    and (.actions | map(.value)) == ["rebuild", "save"]' "$work/form" >/dev/null; then
  pass "apps --form: the list, with the categories in their order"
else fail "apps --form: $(head -c 400 "$work/form")"; fi
fake ephemeral-update 'echo "ephemeral-update $*" >>"$CALLS"'
fake systemctl :
saved=$(<"$work/af/apps.json")
: >"$calls"
picker '' || true
picker '{"add": [], "remove": [], "action": "rebuild"}' || true
code=0
picker '{"add": ["discover"], "remove": ["steam"], "action": "rebuild"}' || code=$?
if ((code == 1)) && [[ $(<"$work/af/apps.json") == "$saved" && ! -s $calls ]] && grep -q "isn't in the app list here" "$work/out"; then
  pass "apps: leaving the picker, picking nothing, or an app that isn't offered changes nothing"
else fail "apps: a picker with nothing to save exited $code: $(jq -c . "$work/af/apps.json") $(<"$calls") $(tail -c 300 "$work/out")"; fi
# the desktop changed while the picker was open, so that has other apps
cp "$work/af/settings.json" "$work/af-settings"
code=0
DESKTOP=none picker '{"add": ["firefox"], "remove": [], "action": "save"}' || code=$?
mv "$work/af-settings" "$work/af/settings.json"
if ((code == 1)) && [[ $(<"$work/af/apps.json") == "$saved" ]] && grep -q "isn't in the app list here" "$work/out"; then
  pass "apps: an app the desktop doesn't have any more, once the picker is done, isn't saved"
else fail "apps: a desktop changed meanwhile exited $code: $(jq -c . "$work/af/apps.json") $(tail -c 300 "$work/out")"; fi
# A jq that fails on the Nth read of the picks, after half of them when HALF is set. Whichever read
# it is, the command has to fail and leave apps.json as it was, byte for byte.
real_jq=$(command -v jq)
export REAL_JQ=$real_jq READS=$work/reads
fake jq '
case "$1 $2 $3" in
  "-rn --argjson e") kind=read ;;
  "-Rn --slurpfile c") kind=write ;;
  *) kind= ;;
esac
if [[ -n $kind && $kind == "${FAIL_KIND:-}" ]]; then
  echo x >>"$READS"
  if (($(wc -l <"$READS") == FAIL_ON)); then
    [[ -z ${HALF:-} ]] || "$REAL_JQ" "$@" | head -n 1
    exit 5
  fi
fi
exec "$REAL_JQ" "$@"'
broken() { # <which read fails> <a command>...: whether it failed, said so, and changed nothing
  local code=0
  export FAIL_ON=$1
  shift
  printf '%s' "$odd" >"$work/af/apps.json"
  : >"$READS"
  : >"$calls"
  "$@" || code=$?
  ((code != 0)) && [[ $(<"$work/af/apps.json") == "$odd" ]] && ! grep -q 'Saved' "$work/out" && [[ ! -s $calls ]] &&
    grep -q "nothing was changed\|is as it was" "$work/out" && ! compgen -G "$work/af/apps.json.*" >/dev/null
}
# as someone would write it by hand, which saving would tidy: another desktop's app and a default left out
odd='["steam",  "discover", "-firefox"]'
bad=
export FAIL_KIND=read
for HALF in "" 1; do
  export HALF
  for n in 1 2; do
    broken "$n" apps_cli add keepassxc --yes || bad+=" add/$n/$HALF"
    broken "$n" apps_cli remove steam || bad+=" remove/$n/$HALF"
    broken "$n" apps_cli add steam || bad+=" nothing-to-add/$n/$HALF"
  done
  # the picker reads once itself, once for its list, and again with the lock
  broken 3 picker '{"add": ["keepassxc"], "remove": ["steam"], "action": "rebuild"}' || bad+=" picker/3/$HALF"
  # and that one may be another command's file by then
  broken 1 picker '{"add": ["keepassxc"], "remove": [], "action": "rebuild"}' || bad+=" picker/1/$HALF"
done
export FAIL_KIND=write HALF=
broken 1 apps_cli add keepassxc --yes || bad+=" save"
if [[ -z $bad ]]; then
  pass "apps: a read of the picks that fails, at once or half way, saves nothing, says so and rebuilds nothing"
else fail "apps: a failed read went wrong for:$bad: $(tail -c 300 "$work/out")"; fi
broken 99 picker '{"add": "keepassxc", "remove": [], "action": "rebuild"}' || true
if [[ $(<"$work/af/apps.json") == "$odd" && ! -s $calls ]] && grep -q "couldn't read what was picked" "$work/out"; then
  pass "apps: an answer from the picker that isn't one is refused"
else fail "apps: a broken answer: $(tail -c 300 "$work/out")"; fi
rm "$fakes/jq"
unset FAIL_KIND FAIL_ON HALF REAL_JQ READS
# no picks at all is an answer, not a failed read, and other desktops' apps stay
printf '["-firefox", "-tweaks", "-htop", "discover"]' >"$work/af/apps.json"
if apps_cli add steam && apps_cli remove steam && [[ $(jq -c . "$work/af/apps.json") == '["-firefox","-htop","-tweaks","discover"]' ]] &&
  printf '["-firefox", "-tweaks", "-htop"]' >"$work/af/apps.json" && apps_cli add steam &&
  [[ $(jq -c . "$work/af/apps.json") == '["-firefox","-htop","-tweaks","steam"]' ]] &&
  apps_cli remove steam && [[ $(jq -c . "$work/af/apps.json") == '["-firefox","-htop","-tweaks"]' ]]; then
  pass "apps: nothing picked, defaults left out and another desktop's app are read and saved as they are"
else fail "apps: an empty selection became $(jq -c . "$work/af/apps.json"): $(tail -c 200 "$work/out")"; fi
printf '%s\n' "$saved" >"$work/af/apps.json"
: >"$calls"
picker '{"add": ["firefox"], "remove": ["steam", "htop"], "action": "rebuild"}' || true
if [[ $(jq -c . "$work/af/apps.json") == '["-htop","firefox","keepassxc","tweaks"]' && $(<"$calls") == "ephemeral-update " ]]; then
  pass "apps: what was ticked and unticked is saved at once, then it rebuilds"
else fail "apps: adding and removing gave $(jq -c . "$work/af/apps.json") $(<"$calls") $(tail -c 300 "$work/out")"; fi
rm "$fakes/ephemeral" "$fakes/ephemeral-update" "$fakes/systemctl"
mv "$work/apps.before" "$work/af/apps.json"
code=0
apps_cli add discover || code=$?
if ((code == 1)) && grep -q "isn't in the app list here" "$work/out" && ! grep -q discover "$work/af/apps.json"; then
  pass "apps add refuses an app that isn't offered on this desktop"
else fail "apps add of another desktop's app exited $code: $(head -c 300 "$work/out")"; fi
if apps_cli add steam && grep -q 'picked already' "$work/out" &&
  [[ $(jq -c . "$work/af/apps.json") == '["-firefox","-htop","keepassxc","steam","tweaks"]' ]]; then
  pass "apps add of an app that's picked already changes nothing"
else fail "apps add again: $(head -c 300 "$work/out")"; fi
code=0
apps_cli remove --yes steam || code=$?
if ((code == 2)) && grep -q steam "$work/af/apps.json"; then
  pass "apps remove has no --yes"
else fail "apps remove --yes exited $code"; fi

# lost --json: a file written in /etc since boot, one in a kept folder, one in /tmp, and the reset marker
rm -rf "$work/lroot" && mkdir -p "$work/lroot/etc/ephemeral" "$work/lroot/var/lib/kept" "$work/lroot/tmp"
echo '{"entries": [{"kind": "directory", "path": "/etc/ephemeral"}, {"kind": "directory", "path": "/var/lib/kept"}]}' >"$work/lroot/etc/ephemeral/kept.json"
: >"$work/lroot/etc/new.conf"
mkdir -p "$work/lroot/var/cache/man" && : >"$work/lroot/var/cache/man/index.db" && : >"$work/lroot/etc/passwd"
: >"$work/lroot/var/lib/kept/db"
# NixOS copies an /etc file with a mode of its own, and says so next to it in /etc/static
mkdir -p "$work/lroot-static/fwupd" "$work/lroot/etc/fwupd"
printf 0640 >"$work/lroot-static/fwupd/fwupd.conf.mode"
touch -d 2000-01-01 "$work/lroot-static/fwupd/fwupd.conf.mode"
ln -s "$work/lroot-static" "$work/lroot/etc/static"
: >"$work/lroot/etc/fwupd/fwupd.conf"
: >"$work/lroot/etc/resolv.conf"
: >"$work/lroot/tmp/scratch"
: >"$work/lroot/.root-reset"
if EPHEMERAL_ROOT=$work/lroot bash "$doctor" lost --json >"$work/out" 2>&1 &&
  jq -e '.version == 1 and (.paths | sort) == ["/etc/fwupd/fwupd.conf", "/etc/new.conf", "/etc/passwd", "/etc/resolv.conf", "/var/cache/man/index.db"] and
    (.rebuilt | sort) == ["/etc/fwupd/fwupd.conf", "/etc/passwd", "/etc/resolv.conf", "/var/cache/man/index.db"] and (.complete | type == "boolean") and (.since | length > 0)' "$work/out" >/dev/null; then
  pass "doctor lost --json: what's written outside the kept folders and /tmp since boot, without the reset marker, and which of it the system makes again"
else fail "doctor lost --json: $(head -c 300 "$work/out")"; fi
code=0
EPHEMERAL_ROOT=$work/lroot bash "$doctor" lost --json --limit 1 >"$work/limited" 2>&1 || code=$?
if ((code == 0)) && jq -e --slurpfile all "$work/out" '($all[0].paths - $all[0].rebuilt)[:1] == .paths and .rebuilt == []
    and .total == ($all[0].paths | length) and .rebuilt_total == ($all[0].rebuilt | length) and $all[0].total == .total' "$work/limited" >/dev/null; then
  pass "doctor lost --json --limit: only so many paths, the ones worth a look first, and how many there are"
else fail "doctor lost --json --limit (exit $code): $(head -c 300 "$work/limited")"; fi
code=0
EPHEMERAL_ROOT=$work/lroot bash "$doctor" lost --json --limit 0 >/dev/null 2>&1 || code=$?
if ((code == 2)); then
  pass "doctor lost --json --limit: not a number of paths is refused"
else fail "doctor lost --json --limit 0 exited $code"; fi

# without the list of what's kept, a kept file would look like one the next boot removes
oroot=$work/oroot
rm -rf "$oroot" && mkdir -p "$oroot/etc/ephemeral" "$oroot/home/alice" "$oroot/tmp"
: >"$oroot/home/alice/kept"
kept=$oroot/etc/ephemeral/kept.json
echo '{"entries": [{"kind": "directory", "path": "/home/"}, {"kind": "directory", "path": "/etc/ephemeral"}]}' >"$kept"
: >"$oroot/etc/new.conf"
if [[ $(EPHEMERAL_ROOT=$oroot bash "$doctor" lost 2>/dev/null) == /etc/new.conf ]] &&
  EPHEMERAL_ROOT=$oroot bash "$doctor" lost --json 2>/dev/null | jq -e '.paths == ["/etc/new.conf"]' >/dev/null; then
  pass "doctor lost: a file in the kept home folder isn't in it"
else fail "doctor lost lists a kept file: $(EPHEMERAL_ROOT=$oroot bash "$doctor" lost 2>&1 | head -c 300)"; fi
cp "$kept" "$work/kept.good"
wrong=
for bad in gone '' '{"entries": [' '{}' '{"entries": null}' '{"entries": {}}' '{"entries": ["/home"]}' '{"entries": [{"kind": "directory"}]}' \
  '{"entries": [{"kind": "directory", "path": "home"}]}' '{"entries": [{"path": "/home"}]}' '{"entries": []} {"entries": []}'; do
  if [[ $bad == gone ]]; then rm "$kept"; else printf '%s' "$bad" >"$kept"; fi
  for args in "lost" "lost --json" "lost --json --limit 5" "kept" "persistence --audit" "persistence --audit --json" "persistence --json --path /home"; do
    code=0
    # shellcheck disable=SC2086 # the words of a command
    EPHEMERAL_ROOT=$oroot bash "$doctor" $args >"$work/out" 2>"$work/err" </dev/null || code=$?
    ((code != 0)) && [[ ! -s $work/out ]] && grep -q "kept.json" "$work/err" || wrong+="$args with <$bad>: $code $(head -c 80 "$work/out") $(head -c 120 "$work/err")"$'\n'
  done
done
if [[ -z $wrong ]]; then
  pass "doctor: a kept.json that's missing or not as expected is an error, not a list of what's kept as lost"
else fail "doctor with a bad kept.json: $(head -c 900 <<<"$wrong")"; fi
echo '{"entries": []}' >"$kept"
code=0
EPHEMERAL_ROOT=$oroot bash "$doctor" kept >"$work/out" 2>&1 || code=$?
if ((code == 0)) && [[ ! -s $work/out ]] &&
  EPHEMERAL_ROOT=$oroot bash "$doctor" lost --json 2>/dev/null | jq -e '.paths | index("/home/alice/kept") and index("/etc/new.conf")' >/dev/null; then
  pass "doctor lost: a config that keeps nothing is one, not an error"
else fail "doctor lost with no kept paths ($code)"; fi
cp "$work/kept.good" "$kept"

# names with anything in them but /: each file is listed once, by its own name or as one that can't be
rm "$oroot/etc/new.conf"
odd=($'/etc/foo\nbar' /etc/foo '/etc/end ' $'/etc/end\n' $'/etc/a\tb' $'/etc/\x1b[31mred' '/etc/ünï' '/etc/back\slash"quote' $'/etc/\nfiles' '/etc/$(x)')
for name in "${odd[@]}"; do : >"$oroot$name"; done
mkdir -p "$oroot/var/cache"
: >"$oroot"$'/etc/caf\xe9' && : >"$oroot"$'/etc/caf\xef\xbf\xbd' && : >"$oroot"$'/var/cache/\xff' && : >"$oroot"$'/var/cache/a\nb'
printf '%s\0' "${odd[@]}" $'/etc/caf\xef\xbf\xbd' $'/var/cache/a\nb' | jq -Rsc 'split("\u0000")[:-1] | sort' >"$work/names"
if EPHEMERAL_ROOT=$oroot bash "$doctor" lost --json --limit 2000 >"$work/out" 2>&1 &&
  jq -e --slurpfile names "$work/names" '(.paths | sort) == $names[0] and .rebuilt == ["/var/cache/a\nb"]
    and .total == ($names[0] | length) + 2 and .rebuilt_total == 2 and .unlisted == 2 and .version == 1' "$work/out" >/dev/null; then
  pass "doctor lost --json: a name with a line break, a space at its end or a quote stays one name, and one that isn't text is only counted"
else fail "doctor lost --json with odd names: $(head -c 900 "$work/out")"; fi
wrong=
n=${#odd[@]}
for limit in 1 $((n)) $((n + 1)) $((n + 2)) $((n + 3)); do
  EPHEMERAL_ROOT=$oroot bash "$doctor" lost --json --limit "$limit" 2>&1 | jq -e --slurpfile names "$work/names" --argjson limit "$limit" '
    (.paths | length) == ([$limit, ($names[0] | length)] | min) and .total == ($names[0] | length) + 2 and .unlisted == 2 and .rebuilt_total == 2
    and (.paths - $names[0]) == [] and .rebuilt == (.paths | map(select(startswith("/var/cache"))))
    and (.rebuilt == [] or $limit == ($names[0] | length) or $limit > ($names[0] | length))' >/dev/null || wrong+=" $limit"
done
if [[ -z $wrong ]]; then
  pass "doctor lost --json --limit: counts files rather than lines, with the ones made again last"
else fail "doctor lost --json --limit with odd names, at$wrong"; fi
# in text one line is one file: a name that wouldn't be is written as bash reads it
EPHEMERAL_ROOT=$oroot bash "$doctor" lost >"$work/out" 2>/dev/null
back=()
eval "back=($(grep -F "\$'" "$work/out"))"
printf '%s\0' "${back[@]}" | sort -z >"$work/back"
printf '%s\0' $'/etc/foo\nbar' '/etc/end ' $'/etc/end\n' $'/etc/a\tb' $'/etc/\x1b[31mred' $'/etc/\nfiles' $'/etc/caf\xe9' $'/var/cache/\xff' $'/var/cache/a\nb' | sort -z >"$work/want"
if cmp -s "$work/back" "$work/want" && [[ $(wc -l <"$work/out") == 14 ]] && grep -qx /etc/foo "$work/out" && grep -qx '/etc/ünï' "$work/out" &&
  grep -qxF '/etc/back\slash"quote' "$work/out" && grep -qxF '/etc/$(x)' "$work/out"; then
  pass "doctor lost: a name that isn't plain on one line is written the way bash reads it back"
else fail "doctor lost with odd names: $(cat -v "$work/out" | head -c 900)"; fi

# what couldn't be looked through is said, whoever runs it, and what was found stays
rm -rf "$oroot/etc/"foo* "$oroot/etc/"end* "$oroot/var/cache" && find "$oroot/etc" -maxdepth 1 -type f -delete
: >"$oroot/etc/new.conf"
real_find=$(PATH=${PATH#*:} command -v find)
look() { # <what find says after it's done> <how it ends>
  printf '#!%s\n%q "$@"\n%s\n%s\n' "$(command -v bash)" "$real_find" "$1" "$2" >"$fakes/find" && chmod +x "$fakes/find"
  code=0
  EPHEMERAL_ROOT=$oroot bash "$doctor" lost --json >"$work/out" 2>"$work/err" || code=$?
  code2=0
  EPHEMERAL_ROOT=$oroot bash "$doctor" lost >"$work/out2" 2>"$work/err2" || code2=$?
  rm "$fakes/find"
}
look : 'exit 0'
if ((code == 0 && code2 == 0)) && jq -e '.complete and .incomplete == null and .paths == ["/etc/new.conf"]' "$work/out" >/dev/null; then
  pass "doctor lost --json: complete when everything was read, whoever runs it"
else fail "doctor lost --json complete: $code $(cat "$work/out" "$work/err")"; fi
look "echo \"find: '/x/root': Permission denied\" >&2" 'exit 1'
if ((code == 0 && code2 == 0)) && jq -e '(.complete | not) and .incomplete == "permission" and .paths == ["/etc/new.conf"]' "$work/out" >/dev/null &&
  [[ $(<"$work/out2") == /etc/new.conf ]] && grep -q "couldn't be read" "$work/err2"; then
  pass "doctor lost: folders it may not read leave the rest listed, and it says so, root or not"
else fail "doctor lost with an unreadable folder: $code $code2 $(cat "$work/out" "$work/err" "$work/err2")"; fi
look "echo \"find: '/proc': Host is down\" >&2" 'exit 1'
if ((code == 0 && code2 == 0)) && jq -e '.complete and .paths == ["/etc/new.conf"]' "$work/out" >/dev/null && [[ ! -s $work/err2 ]]; then
  pass "doctor lost: a share that's away isn't part of /, so the scan is still complete"
else fail "doctor lost with a mount that's away: $code $code2 $(cat "$work/out" "$work/err2")"; fi
wrong=
for end in "echo \"find: '/x/var': Input/output error\" >&2|exit 1" "printf %s '$oroot/etc/hal'|exit 1" ":|kill -9 \$\$" "echo \"find: '/x/root': Permission denied\" >&2; echo \"find: '/x/var': Input/output error\" >&2|exit 1"; do
  look "${end%|*}" "${end##*|}"
  ((code == 0 && code2 == 1)) && jq -e '(.complete | not) and .incomplete == "error" and .paths == ["/etc/new.conf"] and .total == 1' "$work/out" >/dev/null &&
    [[ $(<"$work/out2") == /etc/new.conf ]] && grep -q "there may be more" "$work/err2" || wrong+="$end: $code $code2 $(cat "$work/out" "$work/err2") "
done
if [[ -z $wrong ]]; then
  pass "doctor lost: a scan that fails halfway keeps what it found and says it isn't all"
else fail "doctor lost failing halfway: $(head -c 900 <<<"$wrong")"; fi
printf '#!%s\necho "find: broken" >&2\nexit 1\n' "$(command -v bash)" >"$fakes/find" && chmod +x "$fakes/find"
code=0
EPHEMERAL_ROOT=$oroot bash "$doctor" lost --json >"$work/out" 2>"$work/err" || code=$?
rm "$fakes/find"
if ((code != 0)) && [[ ! -s $work/out ]] && grep -q "find: broken" "$work/err"; then
  pass "doctor lost --json: a scan that found nothing because it failed is an error, not nothing"
else fail "doctor lost --json with a broken find: $code $(cat "$work/out" "$work/err")"; fi

# previous: the reset's kept root, mounted by a fake mount that copies $FAKE_PREV in; only what that
# boot wrote outside the kept folders is listed, and copy won't overwrite or leave the root
rm -rf "$work/prev" && mkdir -p "$work/prev/etc/ephemeral" "$work/prev/var/lib/kept" "$work/prev/var/lib/app"
# as on a real one: a link that leads to the running system's list, which keeps other folders
ln -s /etc/static/ephemeral/kept.json "$work/prev/etc/ephemeral/kept.json"
ln -s "$PREV_STATIC" "$work/prev/etc/static"
mkdir -p "$work/unused/etc/ephemeral"
echo '{"entries": [{"kind": "directory", "path": "/var/lib/app/"}]}' >"$work/unused/etc/ephemeral/kept.json"
echo lost-state >"$work/prev/var/lib/app/state"
: >"$work/prev/var/lib/kept/db"
: >"$work/prev/.root-reset"
touch -d '2001-01-01' "$work/prev/var/lib/app/state"
fake mount '[[ "$1 $2 $3" == "-o ro,subvol=root-prev /dev/mapper/cryptroot" && -n ${FAKE_PREV:-} ]] || exit 32; cp -a "$FAKE_PREV/." "$4"'
fake umount 'find "$1" -mindepth 1 -delete'
cp "$doctor" "$work/doctor-x" && chmod +x "$work/doctor-x"
if [[ $(EPHEMERAL_ROOT=$work/lroot bash "$doctor" kept | paste -sd ' ') == "/etc/ephemeral/ /var/lib/kept/" ]]; then
  pass "doctor kept lists the kept paths, folders with a / at the end"
else fail "doctor kept"; fi
if EPHEMERAL_ROOT=$work/unused FAKE_PREV=$work/prev "$work/doctor-x" previous >"$work/out" 2>&1 && [[ $(<"$work/out") == /var/lib/app/state ]]; then
  pass "doctor previous: lists every file the previous boot wrote outside the kept folders, however old"
else fail "doctor previous: $(head -c 300 "$work/out")"; fi
rm -rf "$work/prev-bad" && cp -a "$work/prev" "$work/prev-bad" && rm -r "$work/prev-bad/etc"
: >"$work/prev/var/lib/app/two"$'\n'"lines"
code=0
EPHEMERAL_ROOT=$work/unused FAKE_PREV=$work/prev-bad "$work/doctor-x" previous >"$work/out" 2>"$work/err" || code=$?
if ((code == 0)) && [[ $(<"$work/out") == /var/lib/kept/db ]] && grep -q "isn't known" "$work/err"; then
  pass "doctor previous: a / without a list of what it kept goes by the running system's, and says so"
else fail "doctor previous without a list ($code): $(cat "$work/out" "$work/err")"; fi
code=0
EPHEMERAL_ROOT=$work/nothing FAKE_PREV=$work/prev-bad "$work/doctor-x" previous >"$work/out" 2>"$work/err" || code=$?
if ((code != 0)) && [[ ! -s $work/out ]] && grep -q "kept.json is missing" "$work/err" &&
  EPHEMERAL_ROOT=$work/unused FAKE_PREV=$work/prev "$work/doctor-x" previous 2>&1 | grep -qxF "\$'/var/lib/app/two\\012lines'"; then
  pass "doctor previous: with neither list it's an error, and a line break in a name stays in it"
else fail "doctor previous with no list at all or an odd name ($code): $(cat "$work/out" "$work/err")"; fi
rm "$work/prev/var/lib/app/two"*
rm -f "$work/got"
if EPHEMERAL_ROOT=$work/unused FAKE_PREV=$work/prev "$work/doctor-x" previous copy /var/lib/app/state "$work/got" >"$work/out" 2>&1 &&
  [[ $(<"$work/got") == lost-state ]]; then
  pass "doctor previous copy: copies a file out of the previous /"
else fail "doctor previous copy: $(head -c 300 "$work/out")"; fi
code=0
EPHEMERAL_ROOT=$work/unused FAKE_PREV=$work/prev "$work/doctor-x" previous copy /var/lib/app/state "$work/got" >"$work/out" 2>&1 || code=$?
code2=0
EPHEMERAL_ROOT=$work/unused FAKE_PREV=$work/prev "$work/doctor-x" previous copy /var/lib/../../../etc/passwd "$work/got2" >"$work/out2" 2>&1 || code2=$?
code3=0
EPHEMERAL_ROOT=$work/unused "$work/doctor-x" previous >"$work/out3" 2>&1 || code3=$?
code4=0
EPHEMERAL_ROOT=$work/unused "$work/doctor-x" previous copy /x >"$work/out4" 2>&1 || code4=$?
if ((code == 1)) && grep -q "already there" "$work/out" && ((code2 == 1)) && [[ ! -e $work/got2 ]] &&
  ((code3 == 1)) && grep -q "no previous /" "$work/out3" && ((code4 == 2)); then
  pass "doctor previous: won't overwrite, won't leave the previous /, says when there's none, and wants both paths"
else fail "doctor previous refusals: $code $code2 $code3 $code4 $(head -c 200 "$work/out3")"; fi
fake cp '[[ $2 == --reflink* ]] || exec "$REAL_CP" "$@"
{ echo half >"${*: -1}"; exit 1; }'
code=0
REAL_CP=$(PATH=${PATH#*:} command -v cp) EPHEMERAL_ROOT=$work/unused FAKE_PREV=$work/prev \
  bash "$work/doctor-x" previous copy /var/lib/app/state "$work/got3" >"$work/out" 2>&1 || code=$?
rm "$fakes/cp"
if ((code == 1)) && [[ ! -e $work/got3 ]] && grep -q "couldn't be copied" "$work/out"; then
  pass "doctor previous copy: a copy that fails leaves nothing, so it can be tried again"
else fail "doctor previous copy, failing ($code): $(head -c 300 "$work/out")"; fi

# --fix-root-reset after one that was stopped halfway left its empty subvolume behind
mkdir -p "$work/top/blank"
fake mount 'cp -a "$TOP/." "${*: -1}"'
fake umount 'find "$TOP" "$1" -mindepth 1 -maxdepth 1 -exec rm -rf {} +'
fake btrfs 'echo "btrfs $2" >>"$CALLS"; case $2 in
  create) mkdir "$3" ;;
  snapshot) cp -a "$4" "$5" ;;
  delete) rmdir "$3" ;;
esac'
: >"$calls"
if TOP=$work/top EPHEMERAL_ROOT=$work/unused on_tty 'y\n' "$work/doctor-x" --fix-root-reset &&
  [[ $(paste -sd ' ' "$calls") == "btrfs delete btrfs create btrfs snapshot btrfs delete" ]]; then
  pass "doctor --fix-root-reset: goes on from where it was stopped before"
else fail "doctor --fix-root-reset again: $(cat "$calls" "$work/out")"; fi
rm "$fakes/mount" "$fakes/umount" "$fakes/btrfs"

fake findmnt 'case "$2 $FAKE_FSTYPE" in FSTYPE*) echo "$FAKE_FSTYPE" ;; SOURCE*) echo "$FAKE_SOURCE" ;; esac'
fake cryptsetup 'echo "  device:  /dev/fake-luks"'
if ! FAKE_FSTYPE=tmpfs FAKE_SOURCE=tmpfs lib "check_offline_destination '$work'" && grep -q 'in memory' "$work/out"; then
  pass "lib: check_offline_destination refuses a folder in memory"
else fail "lib: check_offline_destination with tmpfs"; fi
if FAKE_FSTYPE=fuse FAKE_SOURCE=remote: lib "check_offline_destination '$work'" && grep -q "make sure that's not this disk" "$work/out"; then
  pass "lib: check_offline_destination warns when it can't tell which disk a folder is on"
else fail "lib: check_offline_destination with an unknown source"; fi

restore=$(tool ephemeral-restore)
snaps=$ROOT/persist/.snapshots
live=$ROOT/persist/home/alice/notes.txt
mkdir -p "$snaps/1/snapshot/home/alice" "$snaps/2/snapshot/home/alice" "$snaps/3/snapshot/home/alice" "${live%/*}"
printf 'from 1\n' >"$snaps/1/snapshot/home/alice/notes.txt"
printf 'from 2\n' >"$snaps/2/snapshot/home/alice/notes.txt"
printf '<snapshot><num>2</num><date>2026-11-20 10:00:00</date></snapshot>\n' >"$snaps/2/info.xml"
printf 'now\n' >"$live"
fake gum 'cat >"$FAKE_MENU"; sed -n "${FAKE_LINE:-1}p" "$FAKE_MENU"'
FAKE_MENU=$work/menu on_tty 'y\n' bash "$restore" /home/alice/notes.txt || true
aside=$(find "${live%/*}" -name 'notes.txt.before-restore-*')
if [[ $(<"$live") == "from 2" && -n $aside && $(<"$aside") == now ]] &&
  [[ $(wc -l <"$work/menu") == 2 ]] && grep -q '^2  ' "$work/menu" && ! grep -q '^3' "$work/menu"; then
  pass "restore: offers only the snapshots that have it, newest first, and keeps what was there aside"
else fail "restore: $(cat "$work/out")"; fi
# whatever stops it, what was there is still there, and nothing half done is
mkdir -p "${live%/*}/docs" "$snaps/2/snapshot/home/alice/docs"
echo now >"${live%/*}/docs/a" && echo old >"$snaps/2/snapshot/home/alice/docs/a"
rm "$aside"
real_mv=$(command -v mv)
restore_fails() { # <what> <in the output> <fake> <body>
  local target code
  fake "$3" "$4"
  for target in notes.txt docs; do
    code=0
    find "${live%/*}" -printf '%P %m %T@\n' | sort >"$work/before"
    REAL_MV=$real_mv FAKE_MENU=$work/menu on_tty 'y\n' bash "$restore" "/home/alice/$target" || code=$?
    find "${live%/*}" -printf '%P %m %T@\n' | sort >"$work/after"
    # the folder's own time changes when something in it is moved and moved back
    if ((code)) && ! grep -q '^Restored' "$work/out" && grep -q "$2" "$work/out" && diff <(sed 1d "$work/before") <(sed 1d "$work/after") &&
      [[ $(<"$live") == "from 2" && $(<"${live%/*}/docs/a") == now ]]; then
      pass "restore: $1 changes nothing ($target)"
    else fail "restore: $1 ($target, exit $code): $(cat "$work/after" "$work/out")"; fi
  done
  rm "$fakes/$3"
}
restore_fails "a copy that fails" 'nothing was changed' cp '[[ $1 != -a ]] || { mkdir "${*: -1}"; echo half >"${*: -1}/x"; exit 1; }'
restore_fails "being stopped while it copies" '' cp '[[ $1 != -a ]] || { echo half >"${*: -1}"; kill -INT $PPID; sleep 1; exit 0; }'
restore_fails "something mounted there" 'is mounted at' mountpoint 'exit 0'
restore_fails "a move aside that fails" 'nothing was changed' mv '[[ ${*: -1} != *.before-restore-* ]] || exit 1; exec "$REAL_MV" "$@"'
restore_fails "a last move that fails" "couldn't be put in place" mv '[[ $3 != *.partial ]] || exit 1; exec "$REAL_MV" "$@"'
restore_fails "a snapshot that's gone by then" 'nothing was changed' mountpoint 'rm -rf "$ROOT/persist/.snapshots/2/snapshot/home/alice/${2##*/}"; exit 1'
printf 'from 2\n' >"$snaps/2/snapshot/home/alice/notes.txt"
mkdir "$snaps/2/snapshot/home/alice/docs"
touch "${live%/*}"/{notes.txt,docs}.before-restore-20260101-000000
restore_fails "a name that's taken" 'already there' date 'echo 20260101-000000'
rm "${live%/*}"/*.before-restore-*
echo old >"$snaps/1/snapshot/home/alice/gone.txt"
FAKE_MENU=$work/menu on_tty 'y\n' bash "$restore" /home/alice/gone.txt || true
if [[ $(<"${live%/*}/gone.txt") == old && -z $(find "${live%/*}" -name 'gone.txt.*') ]] && ! grep -q "What's there now" "$work/out"; then
  pass "restore: brings back a file that was deleted"
else fail "restore of a deleted file: $(cat "$work/out")"; fi
FAKE_MENU=$work/menu FAKE_LINE=2 on_tty 'n\n' bash "$restore" /home/alice/notes.txt || true
if [[ $(<"$live") == "from 2" && $(find "${live%/*}" -name 'notes.txt.before-restore-*' | wc -l) == 0 ]]; then
  pass "restore: saying no changes nothing"
else fail "restore after no: $(cat "$work/out")"; fi
if ! on_tty 'y\n' bash "$restore" /etc/passwd && grep -q "isn't in /home or on /persist" "$work/out"; then
  pass "restore: refuses a path that isn't kept"
else fail "restore outside /persist: $(cat "$work/out")"; fi
# a kept system folder is a mount, so putting it back only shows after a reboot
mkdir -p "$snaps/2/snapshot/var/lib/bluetooth" "$ROOT/persist/var/lib/bluetooth"
FAKE_MENU=$work/menu FAKE_FSTYPE=btrfs on_tty 'y
' bash "$restore" /persist/var/lib/bluetooth || true
if grep -q 'until you reboot' "$work/out"; then
  pass "restore: a kept system folder says it's used after a reboot"
else fail "restore of a mounted folder: $(cat "$work/out")"; fi
rm "$fakes/gum"

# every command: --help works, an unknown option is refused before anything runs, and the ones
# with questions stop without a terminal instead of doing nothing and exiting 0
fake gum 'exit 0'
export CATALOG=$work/catalog.json
for name in ephemeral-update ephemeral-doctor ephemeral-setup ephemeral-apps ephemeral-backup ephemeral-passwd \
  ephemeral-report ephemeral-restore controld-setup smb-setup backup-setup luks-header-backup ssh-pubs-from-pass; do
  cmd=$(tool "$name")
  if bash "$cmd" --help >"$work/out" 2>&1 </dev/null && [[ -s $work/out ]]; then
    pass "$name --help"
  else fail "$name --help"; fi
  : >"$calls"
  code=0
  bash "$cmd" --bogus >"$work/out" 2>&1 </dev/null || code=$?
  if ((code == 2)) && [[ ! -s $calls ]]; then
    pass "$name refuses an unknown option with exit 2, and runs nothing"
  else fail "$name with an unknown option exited $code"; fi
done

: >"$calls"
for args in "ephemeral-backup $work extra" "luks-header-backup $work/x extra" "backup-setup --from-pass pass://a/b/c extra"; do
  read -ra words <<<"$args"
  code=0
  bash "$(tool "${words[0]}")" "${words[@]:1}" >"$work/out" 2>&1 </dev/null || code=$?
  if ((code == 2)) && [[ ! -s $calls ]]; then
    pass "${words[0]} refuses an argument too many"
  else fail "${words[0]} with an argument too many exited $code"; fi
done
# what's shown uses the names ephemeral --help lists
old=$(grep -nE '(echo|die|warn|bad|ok|usage|style|ask) .*(ephemeral-(update|doctor|setup|apps|passwd|report|restore)|(backup|smb|controld)-setup|ssh-pubs-from-pass)' \
  "$SCRIPTS"/*.sh "$SCRIPTS"/lib/*.sh | grep -vE ':[0-9]+: *#' || true)
if [[ -z $old ]]; then
  pass "messages name the commands as ephemeral lists them"
else fail "messages with a command's older name: $old"; fi

# the report lists only the settings that help with a bug; keys and DNS servers as a count
mkdir -p "$work/rflake"
cat >"$work/rflake/settings.json" <<'EOF'
{"username": "someone", "hostname": "somewhere", "desktop": "niri", "server": true,
 "sshKeys": ["ssh-ed25519 AAAAC3Nza someone@laptop", "ssh-ed25519 AAAAC3Nzb other"],
 "customDns": ["9.9.9.9#dns.quad9.net"], "passSshVault": "Private vault", "timeZone": "Europe/Oslo",
 "newSettingNobodyListed": "secret-ish"}
EOF
FLAKE_DIR=$work/rflake bash "$(tool ephemeral-report)" >"$work/out" 2>&1 </dev/null || true
if grep -qx '  - desktop: niri' "$work/out" && grep -qx '  - sshKeys: 2 given' "$work/out" &&
  grep -qx '  - customDns: 1 given' "$work/out" &&
  ! grep -qE 'someone|somewhere|AAAAC3|quad9|Private vault|Oslo|secret-ish' "$work/out"; then
  pass "report: only the listed settings, with SSH keys and DNS servers as counts"
else fail "report settings: $(grep -A12 -- '- settings' "$work/out")"; fi
fake journalctl 'echo "resolved: abc123xyz-box.dns.controld.com unreachable"; echo "wlan0: aa:bb:cc:12:34:5F left"
echo "I/O error on /dev/disk/by-id/nvme-Samsung_SSD_990_S6XYZ-part2 at 12:34:56"'
printf '{"desktop": "niri",\n' >"$work/rflake/settings.json"
printf '["steam",]\n' >"$work/rflake/apps.json"
FLAKE_DIR=$work/rflake bash "$(tool ephemeral-report)" >"$work/out" 2>/dev/null </dev/null || true
rm "$fakes/journalctl" "$work/rflake/apps.json"
if grep -q "settings.json: can't be read" "$work/out" && grep -q "apps.json: can't be read" "$work/out" &&
  grep -q '### errors this boot' "$work/out"; then
  pass "report: a settings.json that can't be read is said so, and the rest is still there"
else fail "report with a broken settings.json: $(cat "$work/out")"; fi
if ! grep -qiE 'abc123xyz|aa:bb:cc|S6XYZ' "$work/out" && grep -q 'by-id/nvme-<serial> at 12:34:56' "$work/out"; then
  pass "report: a Control D id, a MAC address and a drive's serial number in the logs are left out"
else fail "report's logs: $(tail -n 5 "$work/out")"; fi
# the desktop: running now, and after the next rebuild, from settings.json or the default
mkdir -p "$work/dflake" "$work/droot/etc/ephemeral"
: >"$work/dflake/flake.nix"
echo gnome >"$work/droot/etc/ephemeral/desktop"
cat >"$work/dcatalog.json" <<'EOF'
{"k": {"label": "K", "category": "System", "desktops": ["plasma"]}, "n": {"label": "N", "category": "System", "desktops": ["niri"]},
 "g": {"label": "G", "category": "System", "desktops": ["gnome"]}}
EOF
desktops() { # <settings.json>
  echo "$1" >"$work/dflake/settings.json"
  offered=$(CATALOG=$work/dcatalog.json FLAKE_DIR=$work/dflake EPHEMERAL_ROOT=$work/droot bash "$(tool ephemeral-apps)" list --json 2>"$work/err" </dev/null | jq -r '.apps[].id' | paste -sd ' ')
  FLAKE_DIR=$work/dflake EPHEMERAL_ROOT=$work/droot bash "$(tool ephemeral-report)" >"$work/out" 2>/dev/null </dev/null || true
}
desktops '{"username": "alice"}'
if [[ $offered == k ]] && grep -q 'for plasma, .*gnome is running now' "$work/err" && grep -qx -- '- desktop running: gnome; plasma after the next rebuild' "$work/out"; then
  pass "apps and report: without a desktop in settings.json, it's the default"
else fail "apps and report without a desktop: $offered $(cat "$work/err") $(grep desktop "$work/out")"; fi
desktops '{"username": "alice", "desktop": "gnome"}'
if [[ $offered == g && ! -s $work/err ]] && grep -qx -- '- desktop running: gnome' "$work/out"; then
  pass "apps and report: the desktop that's running is said once"
else fail "apps and report with the same desktop: $offered $(cat "$work/err") $(grep desktop "$work/out")"; fi
mkdir -p "$work/stick"
for name in ephemeral-setup ephemeral-apps ephemeral-passwd controld-setup smb-setup ephemeral-backup ephemeral-restore backup-setup; do
  args=()
  # an empty /persist, without the passphrase the test above left
  root=$ROOT
  [[ $name == backup-setup ]] && root=$work/no-backup-yet
  [[ $name == ephemeral-backup ]] && args=("$work/stick")
  [[ $name == ephemeral-restore ]] && args=(/home/alice/notes.txt)
  code=0
  FAKE_FSTYPE=ext4 FAKE_SOURCE=/dev/sdb1 ROOT=$root bash "$(tool "$name")" "${args[@]}" >"$work/out" 2>&1 </dev/null || code=$?
  if ((code == 1)) && grep -q 'in a terminal' "$work/out"; then
    pass "$name stops without a terminal"
  else fail "$name without a terminal exited $code: $(head -c 200 "$work/out")"; fi
done
rm "$fakes/findmnt" "$fakes/cryptsetup" "$fakes/gum"
unset CATALOG

# backup save: the whole config folder without .git, so your own modules are in it
flake_at v6.0.0
mkdir -p "$work/flake/modules" "$work/flake/.git" "$work/stick2" "$work/noroot"
echo '{}' >"$work/flake/modules/mine.nix"
echo big >"$work/flake/.git/pack"
fake findmnt 'case "$2" in FSTYPE) echo ext4 ;; *) echo remote: ;; esac'
fake cryptsetup 'exit 1'
fake age 'while (($#)); do [[ $1 == -o ]] && out=$2; shift; done; cat >"$out"'
ROOT=$work/noroot on_tty '' bash "$(tool ephemeral-backup)" "$work/stick2" || true
rm "$fakes/findmnt" "$fakes/cryptsetup" "$fakes/age"
saved=$(find "$work/stick2" -name '*.tar.age' -exec tar -tf {} +)
if grep -q 'flake/modules/mine.nix$' <<<"$saved" && grep -q 'flake/flake.lock$' <<<"$saved" && ! grep -q '\.git/' <<<"$saved"; then
  pass "backup save: your own modules and flake.lock are in it, and .git isn't"
else fail "backup save: $saved $(tail -c 300 "$work/out")"; fi

# What the scheduled backups take, by borg itself, with the lines docs/backup.md gives for a Podman
# volume and a game's saves in front. The patterns' folders are moved to a made-up one.
top=$work/borgtop
saves=.local/share/Steam/steamapps/compatdata/123/pfx/drive_c/users/steamuser
for f in home/alice/notes.txt home/alice/exports/db.sql persist/etc/nixos/smb-shares.json persist/etc/borg/passphrase \
  home/alice/.local/share/{Steam/userdata/1/save,containers/storage/volumes/db/_data/f,containers/storage/overlay/layer} \
  "home/alice/$saves/save.dat"; do
  mkdir -p "$top/${f%/*}" && echo x >"$top/$f"
done
mkdir -p "$top/persist/var/lib/sbctl"
export BORG_BASE_DIR=$work/borgbase BORG_UNKNOWN_UNENCRYPTED_REPO_ACCESS_IS_OK=yes BORG_RELOCATED_REPO_ACCESS_IS_OK=yes
borg init -e none "$work/borgrepo" >"$work/out" 2>&1
taken() { # <archive> [a machine's own lines]...
  local archive=$1
  shift
  {
    (($# == 0)) || printf '%s\n' "$@"
    cat "$BACKUP_PATTERNS"
  } |
    sed -E "s#^(R) /#\1 $top/#; s#^([!+-]) (home|persist)#\1 ${top#/}/\2#" >"$work/patterns"
  borg create --patterns-from "$work/patterns" "$work/borgrepo::$archive" >"$work/out" 2>&1
  borg list --format '{type}{path}{NL}' "$work/borgrepo::$archive" | sed -n "s#^-${top#/}/##p" | sort | paste -sd ' '
}
plain=$(taken plain)
own=$(taken own "R /home/alice/.local/share/containers/storage/volumes" "+ home/alice/.local/share/containers/storage/volumes" \
  "R /home/alice/$saves" "+ home/alice/$saves")
if [[ $plain == "home/alice/exports/db.sql home/alice/notes.txt persist/etc/nixos/smb-shares.json" ]]; then
  pass "backups: Steam's folder and Podman's volumes aren't in them, exports and the config are"
else fail "backups took: $plain $(cat "$work/out")"; fi
if [[ $own == "home/alice/.local/share/Steam/steamapps/compatdata/123/pfx/drive_c/users/steamuser/save.dat home/alice/.local/share/containers/storage/volumes/db/_data/f $plain" ]]; then
  pass "backups: the documented lines add a Podman volume and a game's saves, and nothing around them"
else fail "backups with own lines took: $own $(cat "$work/out")"; fi

# check-no-secrets has nothing to say OK about when git can't list the commits
git init -q "$work/repo" && cd "$work/repo"
git -c user.name=a -c user.email=a@example.com commit -q --allow-empty -m one
code=0
bash "$SCRIPTS/check-no-secrets.sh" --range "$(printf 'a%.0s' {1..40})..HEAD" >"$work/out" 2>&1 || code=$?
if ((code)) && ! grep -q OK "$work/out" && bash "$SCRIPTS/check-no-secrets.sh" --range HEAD >"$work/out" 2>&1; then
  pass "check-no-secrets: a range git can't read fails"
else fail "check-no-secrets with a bad range exited $code: $(cat "$work/out")"; fi
# in two parts, or this file would be refused itself
printf 'x = "github_%s"\n' pat_abcdefghij0123456789 >notes && git add notes
if ! bash "$SCRIPTS/check-no-secrets.sh" --staged >"$work/out" 2>&1 && grep -q 'blocked content in notes' "$work/out"; then
  pass "check-no-secrets: a token in a staged file is refused"
else fail "check-no-secrets --staged: $(cat "$work/out")"; fi
cd "$work"

# The Flatpaks picked, against a flatpak whose installed apps are files in $FAKE_FLATPAKS; an id with
# "bad" in it can't be installed, and one with "stuck" can't be removed while FAKE_STUCK is set.
# shellcheck disable=SC2016 # the fake's own variables
fake flatpak 'id=${*: -1}
case $1 in
  info) [[ -e $FAKE_FLATPAKS/$id ]] ;;
  install) [[ $id != *bad* ]] && : >"$FAKE_FLATPAKS/$id" ;;
  uninstall) [[ -z ${FAKE_STUCK:-} || $id != *stuck* ]] && rm "$FAKE_FLATPAKS/$id" ;;
  list) ls "$FAKE_FLATPAKS" ;;
esac'
export FAKE_FLATPAKS=$work/flatpaks
mkdir -p "$FAKE_FLATPAKS" "$work/fstate/ephemeral"
flatpaks() {
  code=0
  XDG_STATE_HOME=$work/fstate bash "$INSTALL_FLATPAKS" repo "$@" >"$work/out" 2>&1 || code=$?
  got=$(find "$FAKE_FLATPAKS" -type f -printf '%f\n' | sort | paste -sd ' ')
}
: >"$FAKE_FLATPAKS/org.mine"
flatpaks org.mine org.bad org.new org.stuck
if ((code == 1)) && [[ $got == "org.mine org.new org.stuck" ]]; then
  pass "Flatpaks: one that can't be installed fails the service, after the others"
else fail "Flatpaks exited $code with $got: $(cat "$work/out")"; fi
FAKE_STUCK=1 flatpaks
if ((code == 1)) && [[ $got == "org.mine org.stuck" ]]; then
  pass "Flatpaks: unticking removes what this installed, not an app that was there before"
else fail "Flatpaks after unticking: exited $code with $got"; fi
flatpaks
if ((code == 0)) && [[ $got == org.mine ]]; then
  pass "Flatpaks: one that couldn't be removed is tried again at the next login"
else fail "Flatpaks, removing again: exited $code with $got"; fi
# the list up to 6.10.5 has every app picked, so it can't say whose they are
rm -r "$work/fstate/ephemeral" && mkdir "$work/fstate/ephemeral"
printf 'org.mine\norg.ticked\norg.failed\n' >"$work/fstate/ephemeral/flatpaks"
: >"$FAKE_FLATPAKS/org.ticked"
flatpaks org.failed
both=$got
flatpaks
if [[ $both == "org.failed org.mine org.ticked" && $got == "org.mine org.ticked" && ! -e $work/fstate/ephemeral/flatpaks ]]; then
  pass "Flatpaks: apps from the old list stay, and one it installs from then on is removed when unticked"
else fail "Flatpaks from the old list: $both, then $got"; fi

# apps list: a Flatpak that's in the system but didn't download isn't installed
jq '. + {seal: {label: "Seal", category: "Utilities", flatpak: "org.seal", default: false, desktops: []}}' \
  "$work/catalog.json" >"$work/catalog-flatpak.json"
mkdir -p "$work/sf" "$work/sroot/etc/ephemeral"
printf '{"username": "alice", "desktop": "gnome"}\n' >"$work/sf/settings.json"
printf '["seal", "steam"]\n' >"$work/sf/apps.json"
cp "$work/sf/apps.json" "$work/sroot/etc/ephemeral/"
listed() { CATALOG=$work/catalog-flatpak.json FLAKE_DIR=$work/sf EPHEMERAL_ROOT=$work/sroot bash "$apps" list "$@"; }
before=$(listed | grep -E 'seal|steam' | awk '{ print $1 }' | paste -sd ' ')
: >"$FAKE_FLATPAKS/org.seal"
after=$(listed | grep seal)
field=$(listed --json | jq -c '[.version, (.apps[] | select(.id == "seal" or .id == "steam") | .installed, .flatpak_installed)]')
rm "$work/sroot/etc/ephemeral/apps.json" "$fakes/flatpak"
unknown=$(listed | grep -cE '^unknown +(seal|steam)')
if [[ $before == "to installed" && $after == "installed "* && $field == '[1,true,true,true,null]' && $unknown == 2 ]]; then
  pass "apps list: a Flatpak is installed once it's there, and unknown is said when it can't tell"
else fail "apps list with a Flatpak: $before / $after / $field / $unknown"; fi

# the SSH agent's logged-in check, against a pass-cli that reads as logged out until its
# FAKE_PASS_OK-th call
printf '#!%s\nn=$(($(cat "$COUNT") + 1)); echo $n >"$COUNT"; echo "alice@example.com"; ((n >= FAKE_PASS_OK))\n' \
  "$(command -v bash)" >"$work/pass-cli"
chmod +x "$work/pass-cli"
export COUNT=$work/pass-count
logged_in() {
  echo 0 >"$COUNT"
  FAKE_PASS_OK=$1 PASS_LOGIN_TRIES=4 PASS_LOGIN_DELAY=0 bash "$PASS_LOGGED_IN" "$work/pass-cli" >"$work/out" 2>&1
}
if logged_in 1 && [[ $(<"$COUNT") == 1 && ! -s $work/out ]]; then
  pass "the agent starts at once when pass-cli is logged in, printing nothing"
else fail "logged in, the check asked $(<"$COUNT") times and printed: $(head -c 200 "$work/out")"; fi
if logged_in 3 && [[ $(<"$COUNT") == 3 ]]; then
  pass "the agent still starts when pass-cli reads as logged out for a moment, as during a switch"
else fail "pass-cli back on its third call, the check asked $(<"$COUNT") times and didn't pass"; fi
if ! logged_in 99 && [[ $(<"$COUNT") == 4 ]]; then
  pass "the agent is skipped when pass-cli stays logged out, after asking 4 times"
else fail "logged out, the check asked $(<"$COUNT") times and didn't refuse"; fi

# apps that were Flatpaks: their data copied once to where the native app looks
fh=$work/fhome
mkdir -p "$fh/.var/app/org.example.Notes/config/notes" "$fh/.var/app/org.example.Notes/data/notes" \
  "$fh/.var/app/org.mozilla.thunderbird/.thunderbird/abc.default-release" "$fh/.config/notes"
echo old >"$fh/.var/app/org.example.Notes/config/notes/a.conf"
echo flatpak >"$fh/.var/app/org.example.Notes/config/notes/b.conf"
echo kept >"$fh/.config/notes/b.conf"
echo db >"$fh/.var/app/org.example.Notes/data/notes/notes.db"
echo flatpak >"$fh/.var/app/org.example.Notes/config/notesrc"
mkdir -p "$fh/.config" && echo native >"$fh/.config/notesrc"
tbird=$fh/.var/app/org.mozilla.thunderbird/.thunderbird
printf '[General]\nStartWithLastProfile=1\nVersion=2\n\n[Profile1]\nName=old\nIsRelative=1\nPath=old.default\nDefault=1\n\n[Profile0]\nName=default-release\nIsRelative=1\nPath=abc.default-release\n\n[InstallBD520B11F73A6B64]\nDefault=abc.default-release\nLocked=1\n' >"$tbird/profiles.ini"
printf '[BD520B11F73A6B64]\nDefault=abc.default-release\nLocked=1\n' >"$tbird/installs.ini"
printf '%s\n' "org.example.Notes config/notes" "org.example.Notes data/notes" "org.example.Notes config/notesrc" \
  "org.example.Notes config/missing" "org.mozilla.thunderbird .thunderbird" >"$work/moves"
from_flatpak() { HOME=$fh XDG_STATE_HOME=$fh/.local/state XDG_CONFIG_HOME='' XDG_DATA_HOME='' bash "$FROM_FLATPAK" "$work/moves" >"$work/out" 2>&1; }
if from_flatpak && [[ $(<"$fh/.local/share/notes/notes.db") == db ]]; then
  pass "from Flatpak: a folder the native app hasn't got is copied over"
else fail "from Flatpak: the data folder wasn't copied: $(head -c 300 "$work/out")"; fi
if [[ $(<"$fh/.config/notes/a.conf") == old && $(<"$fh/.config/notes/b.conf") == kept ]]; then
  pass "from Flatpak: into a folder that's there, only what's missing is added"
else fail "from Flatpak: merging into ~/.config/notes went wrong"; fi
if [[ $(<"$fh/.config/notesrc") == native ]] && grep -q 'left .*config/notesrc' "$work/out"; then
  pass "from Flatpak: a file that's there is left as it is, and it says so"
else fail "from Flatpak: ~/.config/notesrc was overwritten or not reported"; fi
ini=$fh/.thunderbird/profiles.ini
if ! grep -q '^\[Install' "$ini" && [[ ! -e $fh/.thunderbird/installs.ini ]] &&
  [[ $(awk '/^\[/{s=$0} /^Default=1/{print s}' "$ini") == "[Profile0]" ]] &&
  [[ -d $fh/.thunderbird/abc.default-release ]]; then
  pass "from Flatpak: Thunderbird's profile is the default, no longer tied to the Flatpak's install"
else fail "from Flatpak: Thunderbird's profiles.ini came out as: $(tr '\n' ' ' <"$ini")"; fi
if [[ -e $tbird/installs.ini && -d $fh/.var/app/org.example.Notes/config/notes ]]; then
  pass "from Flatpak: the Flatpak's own copy is left in ~/.var/app"
else fail "from Flatpak: something in ~/.var/app was changed"; fi
rm -rf "$fh/.local/share/notes"
if from_flatpak && [[ ! -e $fh/.local/share/notes ]]; then
  pass "from Flatpak: an app's data is copied once, not again at every login"
else fail "from Flatpak: the second run copied again: $(head -c 300 "$work/out")"; fi

# a copy cut off at the first login, by a full disk or a logout, is made again at the next one
rm -rf "$fh/.local/state" "$fh/.thunderbird"
fake cp 'mkdir -p "${*: -1}"; echo "[Install1]" >"${*: -1}/profiles.ini"; exit 1'
cut=0
from_flatpak || cut=$?
rm "$fakes/cp"
if ((cut)) && [[ ! -e $fh/.thunderbird ]] && from_flatpak && [[ -d $fh/.thunderbird/abc.default-release ]] &&
  ! grep -q '^\[Install' "$fh/.thunderbird/profiles.ini" && [[ ! -e $fh/.thunderbird.partial ]]; then
  pass "from Flatpak: a copy that was cut off is made again, Thunderbird's profile included"
else fail "from Flatpak: a copy cut off ($cut): $(head -c 300 "$work/out")"; fi

# shares: smb-shares.json is the only list, and what's only in the old shares.list goes into it
fake ephemeral "$fake_form"
smb=$(tool smb-setup)
smbdir=$ROOT/persist/etc/smb
sj=$work/flake/smb-shares.json
one() { # <label> <share>: an entry as smb-shares.json has it
  jq -nc --arg l "$1" --arg s "$2" '{server: "nas", share: $s, mountPoint: "/mnt/\($s)", credentials: "/persist/etc/smb/\($l).creds"}'
}
shares_run() { # <"start of a question=answer">...
  ANSWERS=$(printf '%s\n' "$@") RESULT=$work/result on_tty '' bash "$smb"
}
shares_at() { # <old list, or nothing> <entries>...
  flake_at v6.0.0
  rm -rf "$smbdir" && mkdir -p "$smbdir"
  [[ -z $1 ]] || printf '# name|server|share|mountPoint\n%b' "$1" >"$smbdir/shares.list"
  shift
  (($# == 0)) || printf '%s\n' "$@" | jq -s . >"$sj"
}
has() { [[ $(jq -c 'map(.share) | sort' "$sj") == "$1" ]]; }
adding="What do you want=^Add"
removing="What do you want=^Remove"
new=("Share label=files2" Server=nas "Share name=new" "Mount point=/mnt/new" Username=bob Password=secret)
shares_at '' "$(one a one)" "$(one b two)"
shares_run "$adding" "${new[@]}" || true
if has '["new","one","two"]' && [[ $(jq -r '.[2].credentials' "$sj") == /persist/etc/smb/files2.creds ]] &&
  grep -qx 'password=secret' "$smbdir/files2.creds"; then
  pass "shares: adding one keeps the ones that are only in smb-shares.json"
else fail "shares only in the file: $(cat "$sj") $(tail -c 300 "$work/out")"; fi
shares_at 'a|nas|one|/mnt/one\nb|nas|two|/mnt/two\n'
shares_run "$adding" "${new[@]}" || true
if has '["new","one","two"]' && [[ $(jq -c '.[0]' "$sj") == "$(one a one)" && ! -e $smbdir/shares.list && -s $smbdir/shares.list.old ]]; then
  pass "shares: the ones only in the old shares.list go into smb-shares.json, and the list is put aside"
else fail "shares only in the old list: $(cat "$sj") $(tail -c 300 "$work/out")"; fi
shares_at 'a|nas|one|/mnt/one\nb|nas|two|/mnt/two\n' "$(one a one)" "$(one c three)"
ACTION=quit shares_run || true
if has '["one","three","two"]'; then
  pass "shares: with some in each, all of them are kept, and the ones in both once"
else fail "shares in both: $(cat "$sj") $(tail -c 300 "$work/out")"; fi
shares_run "$removing" "Remove which=^b " || true
ACTION=quit shares_run || true
if has '["one","three"]'; then
  pass "shares: one that's removed doesn't come back from the old list"
else fail "shares remove: $(cat "$sj") $(tail -c 300 "$work/out")"; fi
shares_at 'a|nas|one|/mnt/one\n' "$(one b two)"
cp "$fakes/sudo" "$work/fake-sudo"
fake sudo '[[ $1 != cat ]] || exit 1; exec "$FAKE_SUDO" "$@"'
code=0
FAKE_SUDO=$work/fake-sudo shares_run "$adding" "${new[@]}" || code=$?
mv "$work/fake-sudo" "$fakes/sudo"
if ((code == 1)) && has '["two"]' && [[ -e $smbdir/shares.list ]] && grep -q "can't read" "$work/out"; then
  pass "shares: an old list that can't be read stops it, with both files as they were"
else fail "shares with an unreadable list exited $code: $(cat "$sj") $(tail -c 300 "$work/out")"; fi
shares_at ''
printf '[{"server": "nas",}]\n' >"$sj"
code=0
shares_run "$adding" "${new[@]}" || code=$?
if ((code == 1)) && [[ $(<"$sj") == '[{"server": "nas",}]' && ! -e $smbdir/files2.creds ]]; then
  pass "shares: a smb-shares.json it can't read is left as it is"
else fail "shares with a broken file exited $code: $(cat "$sj")"; fi
# a password that can't be saved, a list that can't be, and a folder that's root's
shares_at '' "$(one files2 one)"
printf 'username=old\npassword=old\n' >"$smbdir/files2.creds"
cp "$sj" "$work/sj" && cp "$smbdir/files2.creds" "$work/creds"
same() { cmp -s "$sj" "$work/sj" && cmp -s "$smbdir/files2.creds" "$work/creds" && [[ $(ls "$smbdir") == files2.creds ]]; }
cp "$fakes/sudo" "$work/fake-sudo"
fake sudo '[[ $1 != install ]] || { cat >/dev/null; exit 1; }; exec "$FAKE_SUDO" "$@"'
code=0
FAKE_SUDO=$work/fake-sudo shares_run "$adding" "${new[@]}" || code=$?
mv "$work/fake-sudo" "$fakes/sudo"
if ((code == 1)) && same && grep -q "nothing was changed" "$work/out"; then
  pass "shares: when the password can't be saved, nothing is changed"
else fail "shares with a failing password exited $code: $(cat "$sj") $(tail -c 300 "$work/out")"; fi
fake mv '[[ ${*: -1} != */smb-shares.json ]] || exit 1; exec "$REAL_MV" "$@"'
code=0
REAL_MV=$(PATH=${PATH#*:} command -v mv) shares_run "$adding" "${new[@]}" || code=$?
rm "$fakes/mv"
if ((code == 1)) && same && ! grep -q Wrote "$work/out"; then
  pass "shares: when the list can't be saved, the share it would replace keeps its password"
else fail "shares with a failing list exited $code: $(ls "$smbdir") $(cat "$smbdir"/*) $(tail -c 300 "$work/out")"; fi
chmod 555 "$work/flake"
code=0
USER=$(id -un) ANSWERS=$(printf '%s\n' "$adding" "${new[@]}") on_tty 'n\n' bash "$smb" || code=$?
chmod 755 "$work/flake"
if ((code == 1)) && same && grep -q "belongs to root" "$work/out"; then
  pass "shares: a config folder that's root's and stays root's changes nothing"
else fail "shares in root's folder exited $code: $(tail -c 300 "$work/out")"; fi
# two shares on one login, as someone editing the file by hand would have them
shares_at '' "$(one nas one)" "$(one nas two)"
: >"$smbdir/nas.creds"
shares_run "$removing" "Remove which=^nas  *//nas/one" || true
kept=$(jq -c 'map(.share)' "$sj")
still=no
[[ -e $smbdir/nas.creds ]] && still=yes
shares_run "$removing" "Remove which=^nas" || true
if [[ $kept == '["two"]' && $still == yes && $(jq -c . "$sj") == '[]' ]]; then
  pass "shares: removing one keeps the login another share uses"
else fail "shares with one login: $kept $still $(cat "$sj") $(tail -c 300 "$work/out")"; fi
# smb-shares.json changed by something else while the questions are open, or after them
for when in open saving; do
  shares_at '' "$(one a one)"
  other=$(jq -sc . <<<"$(one a one) $(one files2 two)")
  code=0
  if [[ $when == open ]]; then
    MEANWHILE="smb-shares.json=$other" shares_run "$adding" "${new[@]}" || code=$?
  else
    cp "$fakes/sudo" "$work/fake-sudo"
    fake sudo '[[ $1 != install ]] || printf "%s" "$OTHER" >"$FLAKE_DIR/smb-shares.json"; exec "$FAKE_SUDO" "$@"'
    OTHER=$other FAKE_SUDO=$work/fake-sudo shares_run "$adding" "${new[@]}" || code=$?
    mv "$work/fake-sudo" "$fakes/sudo"
  fi
  if ((code == 1)) && [[ $(<"$sj") == "$other" && -z $(ls "$smbdir") ]] && grep -q "smb-shares.json was changed while" "$work/out"; then
    pass "shares: a share someone else adds meanwhile ($when) isn't replaced"
  else fail "shares changed meanwhile ($when) exited $code: $(<"$sj") $(ls "$smbdir") $(tail -c 300 "$work/out")"; fi
done

# what the screen asks shares for: neither saves anything, uses sudo or repeats the password
shares_at '' "$(one files2 one)" "$(one nas two)" "$(one nas three)"
cp "$sj" "$work/sj"
cp "$fakes/sudo" "$work/fake-sudo"
fake sudo 'echo "sudo $*" >>"$CALLS"; exit 1'
shares_check() { # <answers> <jq test> <what the test is of>
  code=0
  printf '%s' "$1" | bash "$smb" --check >"$work/out" 2>&1 || code=$?
  if ((code == 0)) && jq -e "$2" "$work/out" >/dev/null && cmp -s "$sj" "$work/sj" && [[ ! -s $calls ]] && ! grep -q hunter2 "$work/out"; then
    pass "shares --check: $3"
  else fail "shares --check: $3: exit $code $(<"$calls") $(head -c 400 "$work/out")"; fi
}
full='{"what": "add", "label": "new", "server": "nas", "share": "a b$", "mount": "/mnt/x", "user": "bob", "password": "hunter2"}'
shares_check "$full" '. == {errors: {}, changes: [{name: "new", from: "none", to: "//nas/a b$ on /mnt/x, as bob"}]}' "a new share, without its password"
shares_check "$(jq '.label = "files2"' <<<"$full")" '.errors == {} and .changes[0].from == "//nas/one on /mnt/one"' "says which share a label replaces"
shares_check "$(jq '.label = "nas"' <<<"$full")" '.errors | keys == ["label"]' "a login two shares use isn't replaced"
shares_check '{"what": "add"}' '.errors | keys == ["label", "mount", "password", "server", "share", "user"]' "every field has to be filled in"
shares_check '{"what": "add", "label": "a b", "server": "nas/x", "share": "a/b", "mount": "/mnt/../etc", "user": "a\nb", "password": "hunter2\nb"}' \
  '.errors | keys == ["label", "mount", "password", "server", "share", "user"]' "names every field that's wrong, at once"
shares_check "$(jq '.mount = "/etc/x"' <<<"$full")" '.errors | keys == ["mount"]' "a mount point outside the usual places is refused"
shares_check "$(jq -nc --arg e "$(one files2 one)" '{what: "remove", which: $e}')" \
  '. == {errors: {}, changes: [{name: "files2", from: "//nas/one on /mnt/one", to: "removed"}]}' "removing one"
shares_check '{"what": "remove", "which": "{}"}' '.errors | keys == ["which"]' "a share that isn't there can't be removed"
code=0
bash "$smb" --form >"$work/out" 2>&1 </dev/null || code=$?
if ((code == 0)) && jq -e '(.notes | length) == 3 and ([.fields[] | select(.type == "password") | .id, .value] == ["password", ""])' "$work/out" >/dev/null && [[ ! -s $calls ]]; then
  pass "shares --form: the shares there are, and a password field that's a password's"
else fail "shares --form exited $code: $(<"$calls") $(head -c 400 "$work/out")"; fi
mv "$work/fake-sudo" "$fakes/sudo"
# the password, all the way: into the file and nowhere else
shares_at ''
fake jq 'echo "jq $*" >>"$CALLS"; exec "$REAL_JQ" "$@"'
: >"$calls"
REAL_JQ=$(PATH=${PATH#*:} command -v jq) shares_run "$adding" "${new[@]/%=secret/=hunter2 \"x\' \$y}" || true
rm "$fakes/jq"
if grep -qxF "password=hunter2 \"x' \$y" "$smbdir/files2.creds" && grep -q "^jq" "$calls" &&
  ! grep -q hunter2 "$calls" "$work/out" "$work/result" "$sj"; then
  pass "shares: the password only goes into its file, as it was typed"
else fail "shares: the password: $(cat "$smbdir/files2.creds") $(grep hunter2 "$calls") $(tail -c 300 "$work/out")"; fi
rm "$fakes/ephemeral"

# The real screens with the real commands, in a terminal with keys pressed: that they understand each
# other, that an enter that's held down doesn't save, and that no key press ends up in TEA_TRACE's file
fake ephemeral 'echo $$ >"$SCREEN_PID"; exec "$EPHEMERAL_PROGRAM" "$@"'
fake ephemeral-update 'echo "ephemeral-update $*" >>"$CALLS"'
export SCREEN_PID=$work/screen-pid TEA_TRACE=$work/trace
mkfifo "$work/keys"
at_screen() { # <command> then <text to wait for> <keys>..., with "stop" for a SIGTERM; its exit code in
  # $code, and what was in the flake before the last keys in $waiting
  local command=$1 job to
  shift
  : >"$work/out"
  TERM=xterm-256color timeout 60 script -qefc "stty rows 40 cols 100; bash $(printf %q "$command")" /dev/null <"$work/keys" >"$work/out" 2>&1 &
  job=$!
  exec {to}>"$work/keys"
  while (($#)); do
    for _ in {1..200}; do
      ! grep -qF -- "$1" "$work/out" || break
      sleep 0.1
    done
    # long enough before the last ones for a save that shouldn't have started to be seen
    if (($# == 2)); then sleep 2; else sleep 0.3; fi
    waiting=$(cat "$work"/flake/*.json)
    if [[ $2 == stop ]]; then
      kill -TERM "$(<"$SCREEN_PID")" || true
    else
      # nothing reads them when the screen is gone already
      (trap '' PIPE && printf '%b' "$2" >&"$to") 2>/dev/null || true
    fi
    shift 2
  done
  code=0
  wait "$job" || code=$?
  exec {to}>&-
}
down='\e[B'
flake_at v6.0.0
echo '{"username": "alice"}' >"$work/flake/settings.json"
at_screen "$setup" "Review the changes" "$down$down\x15Europe/Oslo$(printf "$down%.0s" {1..30})\r\r\r\r" REVIEW '\r\r\r' REVIEW "$down$down\r"
if ((code == 0)) && [[ $(jq -c . "$work/flake/settings.json") == '{"username":"alice","timeZone":"Europe/Oslo"}' && $waiting == '{"username": "alice"}' && ! -s $calls ]]; then
  pass "setup: its screen changes a setting, and waits for a choice in the review"
else fail "setup in its screen exited $code: $(jq -c . "$work/flake/settings.json") $(<"$calls") $(tail -c 300 "$work/out")"; fi
code=0
echo '{"username": "alice"}' >"$work/flake/settings.json"
at_screen "$setup" "Review the changes" "$down$down\x15Europe/Oslo" Oslo stop
if ((code)) && [[ $(<"$work/flake/settings.json") == '{"username": "alice"}' ]] && grep -q SIGTERM "$work/out"; then
  pass "setup: a screen that's told to stop is a failure, and nothing is saved"
else fail "setup with its screen stopped exited $code: $(<"$work/flake/settings.json") $(tail -c 300 "$work/out")"; fi
shares_at '' "$(one a one)"
at_screen "$smb" "Review the changes" "${down}files2${down}nas${down}new${down}${down}bob${down}hunter2$down\r\r\r\r" REVIEW '\r\r\r' REVIEW "$down\r"
if ((code == 0)) && has '["new","one"]' && [[ $(jq -r '.[1].mountPoint' "$sj") == /mnt/new ]] &&
  [[ $(<"$smbdir/files2.creds") == $'username=bob\npassword=hunter2' ]] && ! grep -q hunter2 "$work/out" && [[ $waiting != *files2* ]]; then
  pass "shares: its screen adds one, without the password on it, and waits for a choice in the review"
else fail "shares in its screen exited $code: $(cat "$sj") $(tail -c 300 "$work/out")"; fi
at_screen "$smb" "Review the changes" "\r$down\r$down$down\r" REVIEW '\r\r\r' REVIEW "$down\r"
if ((code == 0)) && has '["new"]' && [[ $waiting == *one* ]]; then
  pass "shares: its screen removes one"
else fail "shares removing in its screen exited $code: $(cat "$sj") $(tail -c 300 "$work/out")"; fi
echo '{"desktop": "gnome"}' >"$work/flake/settings.json"
CATALOG=$work/catalog.json at_screen "$apps" "Search all apps" '/steam\t\r\e[F\e[A\r\r\r' REVIEW '\r\r\r' REVIEW "$down$down\r"
if ((code == 0)) && jq -e 'index("steam")' "$work/flake/apps.json" >/dev/null && [[ $waiting != *steam* && ! -s $calls ]]; then
  pass "apps: its screen adds one, and waits for a choice in the review"
else fail "apps in its screen exited $code: $(cat "$work/flake/apps.json") $(<"$calls") $(tail -c 300 "$work/out")"; fi
if [[ ! -e $TEA_TRACE ]]; then
  pass "the screens leave no trace of what's typed"
else fail "the screens wrote key presses to TEA_TRACE's file"; fi
unset SCREEN_PID TEA_TRACE
rm "$fakes/ephemeral" "$fakes/ephemeral-update" "$work/keys"

# dns: a new id for Control D that's already running is put in use by restarting the resolver,
# since a rebuild would need the DNS that's broken; when it isn't running yet, it says to rebuild
dns=$(tool controld-setup)
fake gum 'case $1 in
  choose) echo "Set resolver id" ;;
  input) echo newid ;;
  confirm) exit 0 ;;
  style) shift; [[ -t 0 ]] || cat; printf "%s\n" "$*" ;;
esac'
for running in yes no; do
  mkdir -p "$ROOT/persist/etc" && echo oldid >"$ROOT/persist/etc/controld-resolver"
  flake_at v6.0.0
  echo '{"useControlD": true}' >"$work/flake/settings.json"
  if [[ $running == yes ]]; then
    fake systemctl 'echo "systemctl $*" >>"$CALLS"'
  else
    fake systemctl '[[ $1 == cat ]] && exit 1; echo "systemctl $*" >>"$CALLS"'
  fi
  FLAKE_DIR=$work/flake on_tty '' bash "$dns" || true
  restarted=no
  grep -q "systemctl restart controld-resolver.service systemd-resolved.service" "$calls" && restarted=yes
  told=no
  if [[ $running == yes ]]; then
    grep -q "no rebuild needed" "$work/out" && ! grep -q "ephemeral update" "$work/out" && told=yes
  else
    grep -q "ephemeral update" "$work/out" && told=yes
  fi
  if [[ $(<"$ROOT/persist/etc/controld-resolver") == newid && $restarted == "$running" && $told == yes ]]; then
    pass "dns: a new id with Control D $([[ $running == yes ]] && echo "running is used at once" || echo "not running yet waits for a rebuild")"
  else fail "dns, running=$running (restarted=$restarted): $(head -c 400 "$work/out")"; fi
done

# turning it off leaves another DNS alone, whichever way it was on
fake gum '[[ $1 != choose ]] || echo Disable; [[ $1 != style ]] || [[ -t 0 ]] || cat'
while read -r had has; do
  echo "$had" >"$work/flake/settings.json"
  FLAKE_DIR=$work/flake on_tty '' bash "$dns" || true
  if [[ $(jq -c . "$work/flake/settings.json") == "$has" ]]; then
    pass "dns: turning Control D off makes $had $has"
  else fail "dns, off, with $had: $(jq -c . "$work/flake/settings.json") $(head -c 400 "$work/out")"; fi
done <<'OFF'
{"encryptedDns":"controld"} {"encryptedDns":"none"}
{"useControlD":true} {}
{"useControlD":true,"encryptedDns":"quad9"} {"encryptedDns":"quad9"}
OFF

# --from-pass asks nothing, so it runs without a terminal, and changes nothing when Pass can't be read
fake systemctl '[[ $1 == cat ]] && exit 1; echo "systemctl $*" >>"$CALLS"'
fake pass-cli '[[ $3 == pass://Personal/nixos-settings/controldResolver ]] && echo passid'
echo oldid >"$ROOT/persist/etc/controld-resolver"
flake_at v6.0.0
echo '{"useControlD": false, "encryptedDns": "quad9"}' >"$work/flake/settings.json"
FLAKE_DIR=$work/flake bash "$dns" --from-pass >"$work/out" 2>&1 </dev/null || true
if [[ $(<"$ROOT/persist/etc/controld-resolver") == passid ]] &&
  [[ $(jq -c . "$work/flake/settings.json") == '{"encryptedDns":"controld"}' ]]; then
  pass "dns --from-pass: writes the id from Proton Pass and turns Control D on"
else fail "dns --from-pass: $(head -c 400 "$work/out")"; fi
echo '{"useControlD": false}' >"$work/flake/settings.json"
for answer in 'exit 1' 'echo "a;b"'; do
  fake pass-cli "$answer"
  code=0
  FLAKE_DIR=$work/flake bash "$dns" --from-pass >"$work/out" 2>&1 </dev/null || code=$?
  if ((code == 1)) && [[ $(<"$ROOT/persist/etc/controld-resolver") == passid ]] &&
    [[ $(<"$work/flake/settings.json") == '{"useControlD": false}' ]]; then
    pass "dns --from-pass: changes nothing when pass-cli gives nothing usable ($answer)"
  else fail "dns --from-pass, $answer: exit $code: $(head -c 400 "$work/out")"; fi
done
rm "$fakes/systemctl" "$fakes/gum" "$fakes/pass-cli"

# Plasma's colours from the wallpaper, on a home folder of its own with a fake matugen
ph=$work/plasma
mkdir -p "$ph/config" "$ph/pics/Next/contents/images" "$ph/pics/Other/contents/images"
appletsrc=$ph/config/plasma-org.kde.plasma.desktop-appletsrc
: >"$ph/pics/a.png" && : >"$ph/pics/b.png" && : >"$ph/pics/two words ü 100%.png"
for size in 1440x2960 5120x2880 7680x2160 640x480; do : >"$ph/pics/Next/contents/images/$size.png"; done
# 5120x2880 has more pixels than 5200x1000, though it comes first by name
for size in 5120x2880 5200x1000 10x10; do : >"$ph/pics/Other/contents/images/$size.jpg"; done
ln -s "$ph/pics/Next" "$ph/pics/Default"
fake matugen 'echo "matugen ${!#}" >>"$CALLS"; mkdir -p "$SCHEMES"; echo "${!#}" >"$SCHEMES/Wallpaper.colors"
[[ -z ${PICK_MEANWHILE:-} || -e $PICK_MEANWHILE.done ]] || { : >"$PICK_MEANWHILE.done"; cp "$PICK_MEANWHILE" "$XDG_CONFIG_HOME/plasma-org.kde.plasma.desktop-appletsrc"; }'
plasma_colors() {
  SCHEMES=$ph/schemes MATUGEN_CONFIG=none DEFAULT_WALLPAPER=$ph/pics/Default XDG_CONFIG_HOME=$ph/config XDG_STATE_HOME=$ph/state \
    bash -euo pipefail "$PLASMA_WALLPAPER" >"$work/out" 2>&1
}
desk() { # <number> <screen> <activity> <image or -> [plugin]: a desktop as Plasma writes one
  printf '[Containments][%s]\nactivityId=%s\nformfactor=0\nimmutability=1\nlastScreen=%s\nlocation=0\nplugin=org.kde.plasma.folder\nwallpaperplugin=%s\n\n' \
    "$1" "$3" "$2" "${5:-org.kde.image}"
  [[ $4 == - ]] || printf '[Containments][%s][Wallpaper][org.kde.image][General]\nImage=%s\nSlidePaths=/x\n\n' "$1" "$4"
}
colors_from() { # <name> <picture wanted, "same" for none made> <file of sections>
  local want=$2 code=0
  rm -rf "$ph/schemes" "$ph/state"
  [[ $want != same ]] || { mkdir -p "$ph/schemes" && echo before >"$ph/schemes/Wallpaper.colors"; }
  [[ $3 == - ]] || cp "$3" "$appletsrc"
  : >"$calls"
  plasma_colors || code=$?
  if [[ $want == same ]]; then want=; else want="matugen $want"; fi
  if ((code == 0)) && [[ $(<"$calls") == "$want" ]]; then
    pass "plasma colours: $1"
  else fail "plasma colours: $1 (exit $code): $(<"$calls") $(head -c 300 "$work/out")"; fi
}
printf '[main]\ncurrentActivity=act-1\n' >"$ph/config/kactivitymanagerdrc"
{
  printf '[Test]\nImage=file://%s/a.png\n\n' "$ph/pics"
  printf '[Containments][2]\nactivityId=\nformfactor=2\nlastScreen=0\nlocation=4\nplugin=org.kde.panel\nwallpaperplugin=org.kde.image\n\n'
  printf '[Containments][2][Wallpaper][org.kde.image][General]\nImage=file://%s/a.png\n\n' "$ph/pics"
  printf '[Containments][5][Applets][6][Configuration][General]\nImage=file://%s/a.png\n\n' "$ph/pics"
  desk 9 0 act-1 "file://$ph/pics/b.png"
} >"$work/rc"
colors_from "the desktop's picture, not an Image in a panel, a widget or another section" "$ph/pics/b.png" "$work/rc"
{
  desk 1 0 act-2 "$ph/pics/a.png"
  desk 7 1 act-1 "$ph/pics/a.png"
  desk 12 0 act-1 "$ph/pics/b.png"
  desk 3 -1 act-1 "$ph/pics/a.png"
} >"$work/rc"
colors_from "the first screen of the current activity" "$ph/pics/b.png" "$work/rc"
{ desk 10 0 act-1 "$ph/pics/a.png" && desk 9 0 act-1 "$ph/pics/b.png"; } >"$work/rc"
colors_from "the lowest containment when two are on one screen" "$ph/pics/b.png" "$work/rc"
{ desk 1 0 act-1 "$ph/pics/a.png" org.kde.color && desk 2 1 act-1 "$ph/pics/b.png"; } >"$work/rc"
colors_from "a screen with a plain colour is passed over for one with a picture" "$ph/pics/b.png" "$work/rc"
desk 1 0 act-1 "$ph/pics/a.png" org.kde.color >"$work/rc"
colors_from "with only a plain colour they stay as they are" same "$work/rc"
desk 1 0 act-1 "file://$ph/pics/two%20words%20%C3%BC%20100%25.png" >"$work/rc"
colors_from "a file: address with a space, a ü and a %" "$ph/pics/two words ü 100%.png" "$work/rc"
desk 1 0 act-1 "$ph/pics/two\\swords ü 100%.png" >"$work/rc"
colors_from "a plain path, as KConfig escapes it, with its % left alone" "$ph/pics/two words ü 100%.png" "$work/rc"
desk 1 0 act-1 "https://example.com/a.png" >"$work/rc"
colors_from "an address that isn't a file here changes nothing" same "$work/rc"
desk 1 0 act-1 "file://$ph/pics/gone.png" >"$work/rc"
colors_from "a picture that's gone changes nothing" same "$work/rc"
desk 1 0 act-1 "$ph/pics/Other/" >"$work/rc"
colors_from "a wallpaper folder's picture with the most pixels" "$ph/pics/Other/contents/images/5120x2880.jpg" "$work/rc"
desk 1 0 act-1 - >"$work/rc"
colors_from "the default, through its link, until one's picked" "$ph/pics/Default/contents/images/7680x2160.png" "$work/rc"
: >"$calls"
if plasma_colors && [[ ! -s $calls ]]; then
  pass "plasma colours: the same picture again makes nothing"
else fail "plasma colours: made again: $(<"$calls")"; fi
desk 1 0 act-1 "$ph/pics/b.png" >"$work/rc2"
export PICK_MEANWHILE=$work/rc2
desk 1 0 act-1 "$ph/pics/a.png" >"$work/rc"
rm -rf "$ph/schemes" "$ph/state" && cp "$work/rc" "$appletsrc" && : >"$calls"
if plasma_colors && [[ $(<"$calls") == "matugen $ph/pics/a.png"$'\n'"matugen $ph/pics/b.png" ]]; then
  pass "plasma colours: one picked while they're made is taken next"
else fail "plasma colours: picked meanwhile: $(<"$calls")"; fi
unset PICK_MEANWHILE
rm -f "$fakes/matugen" "$appletsrc"
rm -rf "$ph/schemes"
if ! plasma_colors && [[ ! -e $ph/state/ephemeral/plasma-wallpaper || $(<"$ph/state/ephemeral/plasma-wallpaper") != "$ph/pics/Default"* ]]; then
  pass "plasma colours: a picture matugen can't read is tried again next time"
else fail "plasma colours: a failure was written down as done"; fi

if ((failures)); then
  echo "$failures failed" >&2
  exit 1
fi
