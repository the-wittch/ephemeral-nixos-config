# The Ephemeral app for GNOME and Plasma. `commands` are the ephemeral commands it runs, which come
# with it so the two are always from one release.
{
  lib,
  stdenvNoCC,
  adwaita-icon-theme,
  buildEnv,
  commands,
  dbus,
  gobject-introspection,
  gtk4,
  jq,
  libadwaita,
  makeDesktopItem,
  python3,
  wrapGAppsHook4,
  xvfb-run,
}:
let
  python = python3.withPackages (ps: [ ps.pygobject3 ]);
  id = "io.github.the_wittch.Ephemeral";
  entry = makeDesktopItem {
    name = id;
    desktopName = "Ephemeral";
    comment = "What this machine keeps, wipes and runs, its health, snapshots and backups";
    exec = "ephemeral-desktop";
    icon = "ephemeral";
    startupNotify = true;
    startupWMClass = id;
    categories = [
      "System"
      "Settings"
    ];
    keywords = [
      "apps"
      "update"
      "backup"
      "snapshot"
      "doctor"
      "persistence"
      "nixos"
    ];
    actions = {
      find-app = {
        name = "Find an App";
        exec = "ephemeral-desktop --view=apps --search-apps=";
      };
      terminal = {
        name = "Open in Terminal";
        exec = "ephemeral-desktop-run --open menu";
      };
    };
  };
in
stdenvNoCC.mkDerivation {
  pname = "ephemeral-desktop";
  version = "1";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./ephemeral_desktop
      ./tests
      ./en.json
    ];
  };

  nativeBuildInputs = [
    gobject-introspection
    jq
    wrapGAppsHook4
  ];
  buildInputs = [
    adwaita-icon-theme
    gtk4
    libadwaita
  ];
  strictDeps = true;
  dontConfigure = true;

  # the Ephemeral panel's words, and the few that are only here
  buildPhase = ''
    runHook preBuild
    jq -s '.[0] * .[1]' ${../noctalia-plugin/translations/en.json} en.json >words.json
    # the theme's own colour for a warning is another one, blue, and it has none for what isn't
    # known; it draws the others for a light window on Plasma, whatever this one is
    jq -r '.terminal | {warning, unclear: .brandSecondary, success, error: .critical} | to_entries[] |
      "image.\(.key) { color: \(.value.light); }\n.on-dark image.\(.key) { color: \(.value.dark); }"' \
      ${../../branding/tokens.json} >style.css
    # Breeze doesn't have all of them; the desktop's own theme still goes first
    mkdir -p icons/hicolor/scalable/actions
    for name in $(grep -rhoE '"[a-z-]+-symbolic"' ephemeral_desktop | tr -d '"' | sort -u); do
      file=$(find ${adwaita-icon-theme}/share/icons/Adwaita/symbolic -name "$name.svg" | head -n 1)
      [[ -n $file ]] || { echo "no icon $name" >&2 && exit 1; }
      cp "$file" icons/hicolor/scalable/actions/
    done
    runHook postBuild
  '';

  nativeCheckInputs = [
    dbus
    python3.pkgs.flake8
    xvfb-run
  ];
  doCheck = true;
  # drawn on an X server without a screen, with a runner that writes down what would be run
  checkPhase = ''
    runHook preCheck
    export HOME=$TMPDIR XDG_DATA_DIRS="$GSETTINGS_SCHEMAS_PATH:$XDG_DATA_DIRS"
    flake8 --max-line-length 160 ephemeral_desktop tests
    on_a_screen() {
      EPHEMERAL_DESKTOP_SHARE=$PWD GDK_BACKEND=x11 GSK_RENDERER=cairo GTK_A11Y=test PYTHONPATH=$PWD:$PWD/tests \
        xvfb-run -d -s "-screen 0 1280x1024x24" dbus-run-session --config-file=${dbus}/share/dbus-1/session.conf "$@"
    }
    on_a_screen ${python}/bin/python -W ignore::DeprecationWarning -m unittest discover -v -s tests
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    share=$out/share/ephemeral-desktop
    install -Dm644 -t $share/ephemeral_desktop ephemeral_desktop/*.py
    install -Dm644 -t $share words.json style.css
    cp -r icons $share/
    mkdir -p $out/bin $out/share/applications
    # -P and -s keep other folders and your own packages out of what it loads
    for name in ephemeral-desktop:app ephemeral-desktop-run:actions; do
      cat >$out/bin/''${name%%:*} <<EOF
    #!${python}/bin/python -Ps
    import sys
    sys.path.insert(0, "$share")
    from ephemeral_desktop.''${name#*:} import main
    sys.exit(main())
    EOF
      chmod +x $out/bin/''${name%%:*}
    done
    cp ${entry}/share/applications/* $out/share/applications/
    runHook postInstall
  '';

  dontWrapGApps = true;
  postFixup = ''
    wrapProgram $out/bin/ephemeral-desktop "''${gappsWrapperArgs[@]}" \
      --prefix PATH : ${
        lib.makeBinPath [
          (buildEnv {
            name = "ephemeral-commands";
            paths = commands;
            pathsToLink = [ "/bin" ];
          })
        ]
      }:$out/bin
  '';

  passthru = { inherit python; };

  meta = {
    description = "What an Ephemeral Nix machine keeps and wipes, its health and its apps, in a window";
    mainProgram = "ephemeral-desktop";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
