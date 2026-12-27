# shellcheck shell=bash

# shellcheck disable=SC2034 # not every command uses it
controld_id_file=/persist/etc/controld-resolver

# controld_id_re comes from modules/settings/_rules.nix, by way of modules/packages/_prelude.nix
# shellcheck disable=SC2154,SC2329
valid_controld_id() {
  [[ $1 =~ ^${controld_id_re}$ ]]
}

# whether this system has Control D on. A new id is then in use after restart_controld, since the
# resolver reads it when it starts; a rebuild would itself need working DNS.
# shellcheck disable=SC2329 # not every command calls it
controld_running() { systemctl cat controld-resolver.service >/dev/null 2>&1; }
# shellcheck disable=SC2329 # not every command calls it
restart_controld() { sudo systemctl restart controld-resolver.service systemd-resolved.service; }

# jq's `dns_moved`: settings.json as a rebuild takes it since 7.0.0, with Control D in encryptedDns.
# useControlD did nothing on the small install, so another DNS keeps its place there; on the full one
# a rebuild refuses both, and ephemeral setup shows Control D and offers to settle it.
# shellcheck disable=SC2329 # not every command calls it
dns_moved_jq() {
  cat <<'JQ'
def dns_moved:
  (if .useControlD == true and ((.encryptedDns // "none") == "none" or (.profile // "full") != "minimal")
   then .encryptedDns = "controld" else . end)
  | del(.useControlD);
JQ
}
