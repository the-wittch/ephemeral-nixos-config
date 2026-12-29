{
  perSystem =
    { lib, pkgs, ... }:
    {
      # Noctalia skips a plugin whose plugin_api it no longer supports, with a line in its log
      # and nothing in the bar, and the lint doesn't look at that. So this reads the range from
      # the Noctalia this nixpkgs builds. It also type-checks the scripts, past the names
      # Noctalia gives them, and runs them against a Noctalia made of tables.
      checks.noctalia-plugin =
        pkgs.runCommand "noctalia-plugin"
          {
            nativeBuildInputs = [
              # what the commands run with, for what they print
              pkgs.bashNonInteractive
              pkgs.gawk
              pkgs.jq
              pkgs.noctalia
              pkgs.luau
            ];
            plugin = ../../modules/desktop/noctalia-plugin;
            tokens = ../../modules/branding/tokens.json;
            SCRIPTS = ../../scripts;
            PRELUDE = pkgs.writeText "prelude.sh" (import ../../modules/packages/_prelude.nix { inherit lib; });
            api = "${pkgs.noctalia.src}/src/scripting/plugin_api.h";
          }
          ''
            constant() {
              sed -n "s/.*inline constexpr std::uint32_t $1 = \([0-9A-Za-z]*\);.*/\1/p" "$api"
            }
            oldest=$(constant kOldestSupportedPluginApiVersion)
            current=$(constant kCurrentPluginApiVersion)
            [[ $current =~ ^[0-9]+$ ]] || current=$(constant "$current")
            ours=$(sed -n 's/^plugin_api = \([0-9]*\)$/\1/p' "$plugin/plugin.toml")
            if [[ ! $oldest =~ ^[0-9]+$ || ! $current =~ ^[0-9]+$ || ! $ours =~ ^[0-9]+$ ]]; then
              echo "couldn't read the plugin API levels (Noctalia's: '$oldest'-'$current', ours: '$ours')" >&2
              exit 1
            fi
            if ((ours < oldest || ours > current)); then
              echo "plugin_api = $ours, but this Noctalia loads $oldest to $current" >&2
              exit 1
            fi
            echo "plugin_api $ours, Noctalia loads $oldest to $current"

            for name in warning success; do
              colours=$(jq -r --arg name "$name" '.terminal[$name] | "\"\(.dark)\" or \"\(.light)\""' "$tokens")
              if ! grep -A1 -F "color == \"$name\"" "$plugin/panel.luau" | grep -qF "isDarkMode() and $colours"; then
                echo "the panel's colour for $name isn't $colours, as in tokens.json" >&2
                exit 1
              fi
            done

            mkdir plugins
            cp -r "$plugin" plugins/ephemeral
            HOME=$TMPDIR noctalia plugins lint plugins

            cd plugins/ephemeral
            if ! luau-analyze *.luau >"$TMPDIR/analyze.txt" 2>&1; then
              grep -vE "Unknown global '(noctalia|ui|panel|barWidget|launcher)'|FunctionUnused" "$TMPDIR/analyze.txt" >"$TMPDIR/errors.txt" || true
              if [[ -s $TMPDIR/errors.txt ]]; then
                cat "$TMPDIR/errors.txt" >&2
                exit 1
              fi
            fi
            cd "$TMPDIR"

            bash ${./_small-machine.sh} >real.luau

            # one file, since the luau command gives a script no way to read another
            {
              echo "local english = {"
              jq -r 'paths(strings) as $p | "[\($p | join(".") | @json)] = \(getpath($p) | @json),"' "$plugin/translations/en.json"
              echo "}"
              echo "local sources = {}"
              echo "function sources.lib(noctalia)"
              cat "$plugin/lib.luau"
              echo "end"
              echo "function sources.panel(noctalia, ui, panel, launcher, require)"
              cat "$plugin/panel.luau"
              echo "return { onOpen = onOpen, onClose = onClose } end"
              echo "function sources.launcher(noctalia, ui, panel, launcher, require)"
              cat "$plugin/launcher.luau"
              echo "return { onQuery = onQuery, onActivate = onActivate } end"
              cat real.luau ${./_noctalia-plugin.luau}
            } >tests.luau
            luau tests.luau | tee tests.txt

            # what the panel hands a terminal, through the shell Noctalia starts there
            n=0
            while IFS=$'\t' read -r word line; do
              n=$((n + 1))
              said=$(sh -c "$line" </dev/null || true)
              if [[ $said != "$word"$'\n\n'"That's all; \$(echo no)" ]]; then
                echo "FAIL: sh made of <$word>: $said" >&2
                exit 1
              fi
            done < <(sed -n 's/^sh: //p' tests.txt)
            if ((n != 9)); then
              echo "FAIL: $n lines for sh, not 9" >&2
              exit 1
            fi
            touch $out
          '';
    };
}
