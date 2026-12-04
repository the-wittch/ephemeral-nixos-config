# shellcheck shell=bash
# Whether pass-cli ($1) is logged in, for the SSH agent's ExecCondition: logged out, the agent is
# skipped rather than failed. While a switch restarts the keyring, pass-cli can't read its session
# for a few seconds and reads as logged out, and a skipped unit is never retried, so ask again a
# few times before giving up. info prints the account's email, so its output goes nowhere.
tries=${PASS_LOGIN_TRIES:-10}
delay=${PASS_LOGIN_DELAY:-3}
for ((i = 1; i <= tries; i++)); do
  "$1" info >/dev/null 2>&1 && exit 0
  ((i < tries)) && sleep "$delay"
done
exit 1
