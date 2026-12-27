# nixpkgs master's package (NixOS/nixpkgs@466de99), as 26.11 doesn't have Luciole yet. It's
# built from source until it's in NixOS's cache; noctalia.nix takes pkgs.luciole once 26.11 has it,
# and this file can go.
# Luciole's own flake would rebuild gdk-pixbuf and librsvg as well.
# Adapted from upstream packaging: https://github.com/noctalia-dev/luciole/blob/v1.0.0/nix/package.nix
{
  lib,
  stdenv,
  fetchFromGitHub,
  meson,
  ninja,
  pkg-config,
  python3Minimal,
  wayland-scanner,
  wayland,
  wayland-protocols,
  libglvnd,
  libxkbcommon,
  freetype,
  fontconfig,
  cairo,
  glib,
  glib-networking,
  gsettings-desktop-schemas,
  shared-mime-info,
  curl,
  libxml2,
  pango,
  harfbuzz,
  libpng,
  libarchive,
  xz,
  acl,
  libwebp,
  librsvg,
  gdk-pixbuf,
  stb,
  ffmpeg,
  ffmpegthumbnailer,
  poppler-utils,
  _7zz,
  bat,
  nlohmann_json,
  tomlplusplus,
  autoAddDriverRunpath,
  wrapGAppsHook4,
  xdg-terminal-exec,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "luciole";
  version = "1.1.0";
  strictDeps = true;
  __structuredAttrs = true;

  src = fetchFromGitHub {
    owner = "noctalia-dev";
    repo = "luciole";
    tag = "v${finalAttrs.version}";
    hash = "sha256-xAcx7kw0XKDF33/76PbunuN19CEMWNm08Wsde/cvU48=";
  };

  nativeBuildInputs = [
    meson
    ninja
    pkg-config
    python3Minimal
    wayland-scanner
    autoAddDriverRunpath
    wrapGAppsHook4
  ];

  buildInputs = [
    wayland
    wayland-protocols
    libglvnd
    libxkbcommon
    freetype
    fontconfig
    cairo
    glib
    curl
    libxml2
    pango
    harfbuzz
    libpng
    libarchive
    xz
    acl
    libwebp
    gdk-pixbuf
    librsvg
    stb
    nlohmann_json
    tomlplusplus
    glib-networking
    gsettings-desktop-schemas
    shared-mime-info
  ];

  mesonBuildType = "release";

  mesonFlags = [
    (lib.mesonBool "b_lto" false)
    (lib.mesonOption "tests" "disabled")
  ];

  preFixup = ''
    gappsWrapperArgs+=(
      --suffix PATH : "${
        lib.makeBinPath [
          xdg-terminal-exec
          ffmpeg
          ffmpegthumbnailer
          poppler-utils
          _7zz
          bat
        ]
      }"
    )
  '';

  meta = {
    description = "Native Wayland file manager using Noctalia rendering and controls";
    homepage = "https://github.com/noctalia-dev/luciole";
    changelog = "https://noctalia.dev/changelogs/luciole/v${finalAttrs.version}";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [
      cleboost
      pyrox0
    ];
    platforms = lib.platforms.linux;
    mainProgram = "luciole";
  };
})
