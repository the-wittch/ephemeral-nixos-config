#!/usr/bin/env bash
# changelog-add.sh CHANGELOG.md 3.4.1 "- nixpkgs updated."
# adds the line under Changed in that version's entry, adding the entry if there isn't one yet,
# above the first older version
set -euo pipefail

file=$1
version=$2
line=$3

grep -qxF -- "$line" "$file" && exit 0

awk -v heading="## $version" -v line="$line" '
  function changed() { printf "### Changed\n\n%s\n\n", line; done = 1 }
  # whether heading a is for a newer version than b
  function newer(a, b,   x, y, i) {
    split(substr(a, 4), x, /[. ]/); split(substr(b, 4), y, /[. ]/)
    for (i = 1; i <= 3; i++) if (x[i] + 0 != y[i] + 0) return x[i] + 0 > y[i] + 0
    return 0
  }
  !done && !seen && /^## / && $0 != heading && newer(heading, $0) { print heading "\n"; changed(); print; next }
  $0 == heading { seen = 1; print; next }
  seen && !done && /^## / { changed(); print; next }
  seen && !done && $0 == "### Changed" { print; getline; print; print line; done = 1; next }
  { print }
  END { if (seen && !done) { print ""; changed() } }
' "$file" >"$file.new"
mv "$file.new" "$file"
