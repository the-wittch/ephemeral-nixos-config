{
  perSystem =
    { pkgs, ... }:
    {
      # Noctalia skips a plugin whose plugin_api it no longer supports, with a line in its log
      # and nothing in the bar, and the lint doesn't look at that. So this reads the range from
      # the Noctalia this nixpkgs builds. It also type-checks the scripts, past the names
      # Noctalia gives them.
      checks.noctalia-plugin =
        pkgs.runCommand "noctalia-plugin"
          {
            nativeBuildInputs = [
              pkgs.noctalia
              pkgs.luau
            ];
            plugin = ../../modules/desktop/noctalia-plugin;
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
            touch $out
          '';
    };
}
