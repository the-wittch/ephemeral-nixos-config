# The scripts in .github/ that decide something: which checks a change gets, where the weekly
# release's changelog line goes, and whether the VM tests passed.
{
  perSystem =
    { pkgs, ... }:
    {
      checks.ci-scripts =
        pkgs.runCommand "ci-scripts"
          {
            nativeBuildInputs = [ pkgs.gitMinimal ];
            changed = ../../.github/changed.sh;
            changelogAdd = ../../.github/changelog-add.sh;
            vmTests = ../../.github/vm-tests.sh;
          }
          ''
            fail() {
              echo "$1" >&2
              exit 1
            }
            export HOME=$PWD GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t
            git init -q repo && cd repo
            mkdir docs modules
            printf 'text\n\n```nix\n{ }\n```\n' >docs/a.md
            touch README.md SECURITY.md modules/a.nix
            git add . && git commit -qm base
            base=$(git rev-parse HEAD)

            # its answers go to a file, as in a workflow
            export GITHUB_OUTPUT=$PWD/../output
            run_changed() {
              : >"$GITHUB_OUTPUT"
              GITHUB_EVENT_NAME=pull_request PR_BASE=$base bash "$changed" >/dev/null
            }
            # <file changed> <line added at its top> <expected>
            decides() {
              git checkout -q "$base"
              sed -i "1i $2" "$1" 2>/dev/null
              [[ -s $1 ]] || echo "$2" >"$1"
              git commit -qam change
              run_changed
              got=$(paste -sd ' ' "$GITHUB_OUTPUT")
              [[ $got == "$3" ]] || fail "a change to $1 gave '$got', not '$3'"
            }
            decides docs/a.md 'run `ephemeral no-such-command`' "code=false docs=true"
            decides README.md 'run `ephemeral no-such-command`' "code=false docs=true"
            decides SECURITY.md 'text' "code=false docs=false"
            decides modules/a.nix '{ }' "code=true docs=false"
            # inside the nix block
            git checkout -q "$base"
            sed -i 's/{ }/{ a = 1; }/' docs/a.md && git commit -qam change
            run_changed
            grep -qx code=true "$GITHUB_OUTPUT" ||
              fail "a change in a nix block isn't code"

            adds() {
              printf '%b' "$2" >log.md
              bash "$changelogAdd" log.md "$1" "- new"
              got=$(grep -E '^(## |- )' log.md | paste -sd ' ')
              [[ $got == "$3" ]] || fail "adding $1 gave: $got"
            }
            adds 6.10.6 '# Log\n\n## 6.11.0\n\n- next\n\n## 6.10.5\n\n- old\n' "## 6.11.0 - next ## 6.10.6 - new ## 6.10.5 - old"
            adds 6.10.10 '# Log\n\n## 6.10.9\n\n- old\n' "## 6.10.10 - new ## 6.10.9 - old"
            adds 6.10.6 '# Log\n\n## 6.10.6\n\n### Changed\n\n- a\n\n## 6.10.5\n\n- old\n' "## 6.10.6 - new - a ## 6.10.5 - old"

            # a nix whose tests end as their names say, noting each start
            mkdir bin
            cat >bin/nix <<'END'
            #!${pkgs.runtimeShell}
            test=''${2##*.}
            echo "$test" >>started
            case $test in
              good) ;;
              bad) echo "assertion failed"; exit 1 ;;
              hangs-once) [[ $(grep -cx "$test" started) == 2 ]] || { echo "RuntimeError: Shell did not start in time"; exit 1; } ;;
              hangs) echo "RuntimeError: Shell did not start in time"; exit 1 ;;
            esac
            END
            chmod +x bin/nix
            # <tests> <exit status> <the tests it started>
            vm_tests() {
              rm -f started
              status=0
              PATH=$PWD/bin:$PATH bash "$vmTests" $1 >log 2>&1 || status=$?
              got="$status $(paste -sd ' ' started)"
              [[ $got == "$2 $3" ]] || fail "vm-tests.sh $1 gave: $got"
            }
            vm_tests "good:1" 0 "good"
            vm_tests "bad:1 good:1" 1 "bad good"
            vm_tests "hangs-once:1 good:1" 0 "hangs-once hangs-once good"
            vm_tests "hangs:1 good:1" 1 "hangs hangs good"
            grep -qx 'failed: hangs' log || fail "vm-tests.sh doesn't name what failed"
            touch "$out"
          '';
    };
}
