# shellcheck shell=bash

# shellcheck disable=SC2329 # not every command calls it
flake_dir() {
  printf '%s\n' "${FLAKE_DIR:-/persist/etc/nixos}"
}

# flake=$(require_flake): the flake folder, or the reason there isn't a usable one
# shellcheck disable=SC2329 # not every command calls it
require_flake() {
  local flake
  flake=$(flake_dir)
  if [[ ! -f $flake/flake.nix ]]; then
    [[ -d $flake && ! -r $flake ]] && die "can't read $flake; fix it with: sudo chmod 755 $flake"
    die "no flake at $flake (set FLAKE_DIR to use another)"
  fi
  printf '%s\n' "$flake"
}

# shellcheck disable=SC2329 # not every command calls it
settings_json() {
  local dir=$1
  if [[ -f $dir/settings.json ]]; then
    printf '%s\n' "$dir/settings.json"
    return 0
  fi
  if [[ -f $dir/settings.nix ]]; then
    die "$dir/settings.nix has to be converted to settings.json first:
  cd $dir && nix eval --json --file settings.nix | jq . > settings.json && rm settings.nix"
  fi
  die "missing $dir/settings.json"
}

# shellcheck disable=SC2329 # not every command calls it
setting() {
  local file
  file=$(settings_json "$(flake_dir)") || exit 1
  jq -r --arg k "$1" '.[$k] // empty' "$file"
}

# the installer leaves the flake to root
# shellcheck disable=SC2329 # not every command calls it
flake_needs_owner() {
  local dir=$1 f
  [[ -w $dir ]] || return 0
  for f in flake.nix flake.lock settings.json; do
    [[ ! -e $dir/$f || -w $dir/$f ]] || return 0
  done
  return 1
}

# Replaces <dest> with standard input, as one rename, so it's never half written. With sudo only
# when the folder or file still belongs to root.
# shellcheck disable=SC2329 # not every command calls it
write_flake_file() {
  local dest=$1 mode=$2 tmp
  if [[ -w $(dirname "$dest") && (! -e $dest || -w $dest) ]]; then
    tmp=$(mktemp "$dest.XXXXXX")
    trap 'rm -f "$tmp"' INT TERM
    if ! cat >"$tmp" || ! chmod "$mode" "$tmp" || ! mv -f "$tmp" "$dest"; then
      rm -f "$tmp"
      trap - INT TERM
      die "could not write $dest"
    fi
    trap - INT TERM
  else
    if ! sudo install -m "$mode" /dev/stdin "$dest.new" || ! sudo mv -f "$dest.new" "$dest"; then
      die "could not write $dest"
    fi
  fi
}

# jq's output is complete before anything is written, so a failed filter leaves the file as it was
# shellcheck disable=SC2329 # not every command calls it
jq_edit() {
  local file=$1 out
  shift
  [[ -w $file ]] || die "$file is not writable"
  out=$(jq "$@" "$file") || die "could not update $file"
  printf '%s\n' "$out" | write_flake_file "$file" "$(stat -c %a "$file")"
}

# shellcheck disable=SC2329 # not every command calls it
secret_files() {
  local dir=$1
  find "$dir" -name .git -prune -o \( -name '*.key' -o -name '*.pem' -o -name '*.p12' -o -name '*.pfx' \
    -o -name '*.creds' -o -name '*.kdbx' -o -name 'id_rsa' -o -name 'id_ecdsa' -o -name 'id_ed25519' \
    -o -name '.env' -o -name '.env.*' -o -name 'secrets.nix' -o -name passwords -o -name .git-credentials \) \
    -print 2>/dev/null || true
  # .git goes into the store too; a token in a remote URL ends up there
  if grep -qsE '^[[:space:]]*(push)?url[[:space:]]*=[[:space:]]*[a-z+]+://[^/@[:space:]]+@' "$dir/.git/config"; then
    printf '%s (a remote URL with a token or password in it)\n' "$dir/.git/config"
  fi
  grep -rlIE --exclude-dir=.git \
    -e 'BEGIN (RSA |OPENSSH |EC |DSA |ENCRYPTED )?PRIVATE KEY' -e 'AGE-SECRET-KEY-1[0-9A-Z]{50,}' \
    -e 'gh[pousr]_[A-Za-z0-9]{30,}' -e 'github_pat_[A-Za-z0-9_]{20,}' -e 'glpat-[A-Za-z0-9_-]{20,}' \
    -e 'tskey-[a-z]+-[A-Za-z0-9-]{10,}' -e 'AKIA[0-9A-Z]{16}' -e 'xox[abprs]-[A-Za-z0-9-]{10,}' \
    "$dir" 2>/dev/null || true
}

# shellcheck disable=SC2329 # not every command calls it
refuse_secret_files() {
  local dir=$1 found
  [[ ${EPHEMERAL_ALLOW_SECRET_FILES:-} == 1 ]] && return 0
  # a path: flake copies the whole folder into the Nix store, .gitignore or not
  found=$(secret_files "$dir")
  [[ -n $found ]] || return 0
  printf '%s\n' "$found" | sed 's/^/  /' >&2
  die "these look like secrets. A rebuild copies everything in $dir into the Nix store, where any user can read it.
Move them out, for example to /persist/etc/<name> owned by root with mode 600, then run this again.
To rebuild with them anyway: EPHEMERAL_ALLOW_SECRET_FILES=1"
}

# The display manager a built system starts: gdm, greetd, plasmalogin or sddm, none without one,
# or unknown. GDM's unit runs a start script, so the files its ExecStart lines name are read too;
# -I skips the binaries.
# shellcheck disable=SC2329 # not every command calls it
display_manager() {
  local unit=$1/etc/systemd/system/display-manager.service dm
  local -a files=()
  if [[ ! -e $unit ]]; then
    echo none
    return 0
  fi
  mapfile -t files < <(sed -n 's/^ExecStart[A-Za-z]*=[-@+!:]*\([^ ]*\).*/\1/p' "$unit")
  for dm in gdm greetd plasmalogin sddm; do
    if grep -IqE "/bin/$dm( |\$)" "$unit" "${files[@]}" 2>/dev/null; then
      echo "$dm"
      return 0
    fi
  done
  echo unknown
}

# <from> <to>: whether moving between two built systems needs a reboot, with the reason in
# reboot_reason. Switching to another display manager live leaves the running one going without
# its user and state, and the screen goes blank. Another desktop counts too, and so does a system
# it can't tell. So do new graphics drivers: apps on the GPU crash when /run/opengl-driver
# changes under them (VS Code, Brave and Steam, Mesa 26.3.1 to 26.3.2). With a desktop, so does
# a new nixpkgs: it brings glibc, PAM, Qt and Mesa together, and apps already open crash on
# them, or a locked screen can't check the password.
# shellcheck disable=SC2329 # not every command calls it
needs_reboot() {
  local from to a b desktop
  reboot_reason="it changes the login screen or the desktop"
  from=$(display_manager "$1")
  to=$(display_manager "$2")
  [[ $from != "$to" || $from == unknown ]] && return 0
  a=$(cat "$1/etc/ephemeral/desktop" 2>/dev/null) || a=
  b=$(cat "$2/etc/ephemeral/desktop" 2>/dev/null) || b=
  [[ -n $a && -n $b && $a != "$b" ]] && return 0
  [[ $b == none ]] && desktop=0 || desktop=1
  a=$(cat "$1/etc/tmpfiles.d/graphics-driver.conf" 2>/dev/null) || a=
  b=$(cat "$2/etc/tmpfiles.d/graphics-driver.conf" 2>/dev/null) || b=
  reboot_reason="it changes the graphics drivers, and apps using the GPU crash when that happens live"
  [[ $a != "$b" ]] && return 0
  ((desktop)) || return 1
  a=$(nixpkgs_build "$1")
  b=$(nixpkgs_build "$2")
  reboot_reason="it updates nixpkgs, and apps already open can crash, or a locked screen fail to unlock, when the libraries under them change"
  [[ $a != "$b" ]]
}

# nixpkgs' version and commit a built system came from, as in 26.11.20261213.93e159b
# shellcheck disable=SC2329 # not every command calls it
nixpkgs_build() {
  sed -n 's/^BUILD_ID="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$1/etc/os-release" 2>/dev/null || true
}

# <flake ref> [nh options]: build the machine flake, then switch to it, or make it the system for
# the next boot when needs_reboot says switching live would go wrong. switch_now=1 (--now)
# switches anyway.
# shellcheck disable=SC2329 # not every command calls it
rebuild_system() {
  local ref=$1 work kernel booted
  shift
  work=$(mktemp -d)
  nh os build "$ref" --hostname nixos -o "$work/system" "$@"
  kernel=$(readlink -f "$work/system/kernel" 2>/dev/null) || kernel=
  if needs_reboot "${EPHEMERAL_ROOT:-}/run/current-system" "$work/system"; then
    if [[ ${switch_now:-} == 1 ]]; then
      echo "Switching now as asked, though $reboot_reason. If something stops working, reboot."
    else
      rm -rf "$work"
      echo "This one starts at the next boot rather than now, since $reboot_reason."
      echo "To switch now anyway: ephemeral-update --now"
      nh os boot "$ref" --hostname nixos "$@"
      echo "Reboot to start it."
      return 0
    fi
  fi
  rm -rf "$work"
  nh os switch "$ref" --hostname nixos "$@"
  # a switch never changes the running kernel
  booted=$(readlink -f "${EPHEMERAL_ROOT:-}/run/booted-system/kernel" 2>/dev/null) || booted=
  if [[ -n $kernel && -n $booted && $kernel != "$booted" ]]; then
    echo "The new kernel starts at the next reboot; until then this one keeps running."
  fi
}

# the newest system generation older than the running one's, by number
# shellcheck disable=SC2329 # not every command calls it
previous_generation() {
  local profiles=${EPHEMERAL_ROOT:-}/nix/var/nix/profiles link n current best=0
  current=$(readlink "$profiles/system") || return 1
  current=${current#system-}
  current=${current%-link}
  for link in "$profiles"/system-*-link; do
    n=${link##*/system-}
    n=${n%-link}
    if ((n < current && n > best)); then best=$n; fi
  done
  ((best > 0)) && echo "$best"
}
