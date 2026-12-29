# What every command starts with: the values it shares with the settings schema, then all of
# scripts/lib. A function no command calls costs nothing. flake/tests/_scripts.sh runs the
# scripts with the same text.
{ lib }:
let
  rules = import ../settings/_rules.nix;
  choices = import ../settings/_choices.nix;
  initrdKey = import ../_initrd-ssh-key.nix;
  backup = import ../_backup.nix;
  categories = import ../apps/_categories.nix;
  libDir = ../../scripts/lib;
  defaults = lib.mapAttrs (_: option: option.default) (
    lib.filterAttrs (_: option: option ? default)
      (lib.evalModules { modules = [ ../settings/_schema.nix ]; }).options.ephemeral.settings
  );
  array = name: list: "${name}=(${lib.escapeShellArgs list})\n";
in
# in one group, so the one directive covers them: no command uses them all
"# shellcheck disable=SC2034\n{\n"
+ "controld_id_re=${lib.escapeShellArg rules.controldResolver}\n"
+ "vault_re=${lib.escapeShellArg rules.passSshVault}\n"
+ "custom_dns_re=${lib.escapeShellArg rules.customDns}\n"
+ "initrd_ssh_key=${lib.escapeShellArg initrdKey.key}\n"
+ "initrd_ssh_boot_key=${lib.escapeShellArg initrdKey.boot}\n"
+ "initrd_ssh_key_name=${lib.escapeShellArg initrdKey.name}\n"
+ "backup_dir=${lib.escapeShellArg backup.dir}\n"
+ "backup_label_re=${lib.escapeShellArg backup.label}\n"
+ "backup_repo_re=${lib.escapeShellArg backup.repository}\n"
+ array "app_categories" categories
# what each setting may be, as a rebuild checks it
+ "declare -A setting_re=(\n"
+ lib.concatStrings (
  lib.mapAttrsToList (
    key: rule:
    "  [${key}]=${
        lib.escapeShellArg (if lib.isList rule then lib.concatStringsSep "|" rule else rule)
      }\n"
  ) rules
)
+ ")\n"
+ "settings_defaults=${lib.escapeShellArg (builtins.toJSON defaults)}\n"
# menu_<setting> lists a menu's values in order; menu_label has "<setting>/<value>"
+ lib.concatStrings (
  lib.mapAttrsToList (key: entries: array "menu_${key}" (map (c: c.value) entries)) choices
)
+ "declare -A menu_label=(\n"
+ lib.concatStrings (
  lib.mapAttrsToList (
    key: entries:
    lib.concatMapStrings (
      c:
      "  [${lib.escapeShellArg "${key}/${c.value}"}]=${lib.escapeShellArg "${c.label} — ${c.description}"}\n"
    ) entries
  ) choices
)
+ ")\n}\n"
# gum's menus in the site's colours instead of its own pink, from the token file the desktop and
# the ephemeral command use; colour_* are for gum style. The 256-colour slots, as the installer's.
+ (
  let
    t = (lib.importJSON ../branding/tokens.json).terminal;
    ink = (lib.importJSON ../branding/tokens.json).surfaces.ink.ansi256;
    vars = c: onAccent: onLine: {
      colour_accent = c "brandPrimary";
      colour_muted = c "muted";
      colour_line = c "line";
      colour_success = c "success";
      colour_warning = c "warning";
      colour_critical = c "critical";
      GUM_CHOOSE_CURSOR_FOREGROUND = c "brandPrimary";
      GUM_CHOOSE_SELECTED_FOREGROUND = c "brandPrimary";
      GUM_CHOOSE_HEADER_FOREGROUND = c "muted";
      GUM_CONFIRM_PROMPT_FOREGROUND = c "brandPrimary";
      GUM_CONFIRM_SELECTED_BACKGROUND = c "brandPrimary";
      GUM_CONFIRM_SELECTED_FOREGROUND = onAccent;
      GUM_CONFIRM_UNSELECTED_BACKGROUND = c "line";
      GUM_CONFIRM_UNSELECTED_FOREGROUND = onLine;
      GUM_INPUT_CURSOR_FOREGROUND = c "brandPrimary";
      GUM_INPUT_PROMPT_FOREGROUND = c "brandPrimary";
      GUM_INPUT_HEADER_FOREGROUND = c "muted";
      GUM_INPUT_PLACEHOLDER_FOREGROUND = c "faint";
      GUM_FILTER_INDICATOR_FOREGROUND = c "brandPrimary";
      GUM_FILTER_MATCH_FOREGROUND = c "brandPrimary";
      GUM_FILTER_SELECTED_PREFIX_FOREGROUND = c "brandPrimary";
      GUM_FILTER_PROMPT_FOREGROUND = c "muted";
      GUM_FILTER_HEADER_FOREGROUND = c "muted";
      GUM_SPIN_SPINNER_FOREGROUND = c "brandPrimary";
    };
    set = lib.flip lib.pipe [
      (lib.mapAttrsToList (k: v: if lib.hasPrefix "GUM_" k then "export ${k}=${v}\n" else "${k}=${v}\n"))
      lib.concatStrings
    ];
  in
  # light or dark as the ephemeral command decides it (dark in style.go)
  "# shellcheck disable=SC2034\nif [[ \${EPHEMERAL_THEME-} == light || \${EPHEMERAL_THEME-} != dark && \${COLORFGBG-} =~ (^|\\;)(7|9|1[0-5])$ ]]; then\n"
  + set (vars (name: t.${name}.ansi256Light) "231" "236")
  + "else\n"
  + set (vars (name: t.${name}.ansi256) ink "254")
  + "fi\n"
)
+ lib.concatMapStrings (name: builtins.readFile (libDir + "/${name}")) (
  lib.filter (lib.hasSuffix ".sh") (lib.attrNames (builtins.readDir libDir))
)
