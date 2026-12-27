# shellcheck shell=bash

# jq's `moved`: settings.json as a rebuild takes it, with the settings of older releases where they are now.
# - useControlD, until 7.0.0: it did nothing on the small install, so another DNS keeps its place
#   there; on the full one a rebuild refuses both, and ephemeral setup shows Control D and offers to
#   settle it.
# - usePassSshAgent, until 7.2.0: an sshAgent next to it is newer, and wins.
# shellcheck disable=SC2329 # not every command calls it
moved_jq() {
  cat <<'JQ'
def moved:
  (if .useControlD == true and ((.encryptedDns // "none") == "none" or (.profile // "full") != "minimal")
   then .encryptedDns = "controld" else . end)
  | (if .usePassSshAgent == true and (has("sshAgent") | not) then .sshAgent = "proton-pass" else . end)
  | del(.useControlD, .usePassSshAgent);
JQ
}
