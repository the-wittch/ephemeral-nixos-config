# shellcheck shell=bash

# What a key or token looks like, as grep -E and [[ =~ ]] take it: for the files a rebuild would copy
# into the store, and for check-no-secrets, which looks for a few more things.
# shellcheck disable=SC2034 # not every command uses it
secret_text=(
  'BEGIN (RSA |OPENSSH |EC |DSA |ENCRYPTED )?PRIVATE KEY'
  'AGE-SECRET-KEY-1[0-9A-Z]{50,}'
  'gh[pousr]_[A-Za-z0-9]{20,}'
  'github_pat_[A-Za-z0-9_]{20,}'
  'glpat-[A-Za-z0-9_-]{20,}'
  'tskey-[a-z]+-[A-Za-z0-9-]{10,}'
  'AKIA[0-9A-Z]{16}'
  'xox[abprs]-[A-Za-z0-9-]{10,}'
)
