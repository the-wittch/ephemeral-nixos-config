# shellcheck shell=bash
# shellcheck disable=SC2016 # the fakes and jq's variables
# A small machine made of files, for the commands to read: a kept /home, a /tmp that isn't, links from
# each into the other, and a config with four apps to pick. With a command, that runs there. Without
# one, what the commands the panel reads really print, as a Luau table for _noctalia-plugin.luau:
# `real`, by name. Called by noctalia-plugin.nix and ephemeral-desktop.nix.
set -euo pipefail

work=$(mktemp -d)
root=$work/root
mkdir -p "$work/bin" "$root/etc/ephemeral" "$root/home/alice/deep" "$root/persist/home" "$root/tmp/lab" "$root/var/lib/app"
export PATH=$work/bin:$PATH
fake() {
  printf '#!%s\n%s\n' "$(command -v bash)" "$2" >"$work/bin/$1"
  chmod +x "$work/bin/$1"
}
export MOUNTS=$work/mounts.json
fake findmnt '[[ $1 == -J ]] || exit 1; cat "$MOUNTS"'
fake systemctl 'exit 1'
fake journalctl 'exit 1'
jq -n 'def sub($t; $r): {target: $t, source: "/dev/mapper/cryptroot[\($r)]", fsroot: $r, fstype: "btrfs"};
  {filesystems: [sub("/"; "/root"), sub("/persist"; "/persist"), sub("/home"; "/persist/home"),
    {target: "/tmp", source: "tmpfs", fsroot: "/", fstype: "tmpfs"}]}' >"$MOUNTS"
jq -n --arg u "$(id -un)" --arg g "$(id -gn)" '{version: 1, persistRoot: "/persist", resetSubvolume: "/root",
  filesystems: [{mountPoint: "/", fsType: "btrfs", subvolume: "/root"}, {mountPoint: "/persist", fsType: "btrfs", subvolume: "/persist"}],
  entries: [{kind: "directory", path: "/home", how: "bindmount", inInitrd: false, user: $u, group: $g, mode: "0755", declaredIn: ["modules/persist.nix"]}]}' \
  >"$root/etc/ephemeral/kept.json"
printf 'P sh\nR /home\n' >"$root/etc/ephemeral/backup-patterns.lst"
echo v1.0.0 >"$root/etc/ephemeral/release"
ln -s /tmp/lab "$root/home/alice/jump"
ln -s ../home/alice/deep "$root/tmp/back"
ln -s loop "$root/home/alice/loop"
touch "$root/tmp/note" "$root/home/alice/note" "$root/var/lib/app/data"
# next to a file with half its name, and one whose name isn't text
touch "$root/etc/foo" "$root/etc/foo"$'\n'"bar" "$root/etc/caf"$'\xe9'

command() { # <name>: the script as it's packaged
  { echo "#!$(type -P bash)" && cat "$PRELUDE" "$SCRIPTS/$1.sh"; } >"$work/bin/$1"
  chmod +x "$work/bin/$1"
}
command ephemeral-doctor
command ephemeral-apps

mkdir "$work/flake"
: >"$work/flake/flake.nix"
echo '{"desktop": "niri"}' >"$work/flake/settings.json"
echo '["two"]' >"$work/flake/apps.json"
echo niri >"$root/etc/ephemeral/desktop"
echo '["one"]' >"$root/etc/ephemeral/apps.json"
jq -n '{one: {}, two: {}, three: {warn: "careful", unfree: ["x"]}, four: {flatpak: "org.example.Four"}}
  | with_entries(.key as $k | .value = {label: ($k | ascii_upcase), category: "Terminal", description: "about \($k)", desktops: [], cli: false, default: false} + .value)' >"$work/catalog.json"
export CATALOG=$work/catalog.json FLAKE_DIR=$work/flake EPHEMERAL_ROOT=$root

if (($#)); then
  "$@"
  rm -rf "$work"
  exit
fi

out=$work/out
mkdir "$out"
for path in /home/alice/jump/../note /tmp/back/../note /home/alice/loop/note /home/alice/none/../note /home/alice/jump /var/lib/app /var/lib/app/data $'/etc/foo\nbar'; do
  ephemeral-doctor persistence --json --path "$path" >"$out/$(jq -rn --arg p "$path" '$p | @uri')"
done
ephemeral-doctor lost --json >"$out/lost"

ephemeral-apps list --json >"$out/apps"

echo "local real = {"
for file in "$out"/*; do
  # Luau has no \u0000 in a string, and a null is a field that isn't there
  jq -r --arg name "$(basename "$file" | jq -Rr '@urid')" '
    def lua: if type == "object" then "{" + (to_entries | map("[\(.key | lua)] = \(.value | lua)") | join(", ")) + "}"
      elif type == "array" then "{" + (map(lua) | join(", ")) + "}"
      elif type == "string" then @json | gsub("\\\\u(?<h>[0-9a-f]{4})"; "\\u{\(.h)}")
      elif . == null then "nil"
      else tostring end;
    "[\($name | lua)] = \(lua),"' "$file"
done
echo "}"
rm -rf "$work"
