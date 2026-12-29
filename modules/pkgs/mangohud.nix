# MangoHud 0.8.4 can end a game when its settings change, and it ends a game that
# plays a video through Vulkan. The first release with the fixes is 0.8.5: this
# file goes away when nixpkgs has it.
{ lib, pkgs }:
package:
let
  imgui = pkgs.fetchFromGitHub {
    owner = "ocornut";
    repo = "imgui";
    tag = "v1.92.5";
    hash = "sha256-9A+qRsrsFxLAeDeV60qFTiBmg2XBKgERAxKZgD8AwTM=";
  };
  implot = pkgs.fetchFromGitHub {
    owner = "epezent";
    repo = "implot";
    tag = "v0.17";
    hash = "sha256-HNzNRHPLr352EDkAci4nx5qQnPI308rGH8yHkF+n5OY=";
  };
in
package.overrideAttrs (old: {
  version = "0.8.5-rc2";

  src = old.src.override {
    tag = "v0.8.5-rc2";
    hash = "sha256-44SJQta4pJyLus7eZ7dLP5FNRzpYc8V9wOBxQyeFsAA=";
  };

  postUnpack = old.postUnpack + ''
    (
      cd "$sourceRoot/subprojects"
      cp -R --no-preserve=mode,ownership ${imgui} imgui-1.92.5
      cp -R --no-preserve=mode,ownership ${implot} implot-0.17
      cp -R packagefiles/imgui-1.92.5/. imgui-1.92.5
      cp -R packagefiles/implot-0.17/. implot-0.17
    )
  '';

  # The patch of nixpkgs for the start script is for 0.8.4. The lines below do the same.
  patches = lib.filter (patch: !lib.hasSuffix "preload-nix-workaround.patch" "${patch}") old.patches;
  postPatch = ''
    substituteInPlace bin/mangohud.in \
      --replace-fail 'MANGOHUD_LIB_NAME="@ld_libdir_mangohud@@mangohud_lib_name@"' \
        'LD_LIBRARY_PATH="@libraryPath@''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    XDG_DATA_DIRS="@dataDir@''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
    MANGOHUD_LIB_NAME="@mangohud_lib_name@"' \
      --replace-fail 'exec env @mangohud_env@=1' \
        'exec env LD_LIBRARY_PATH="$LD_LIBRARY_PATH" XDG_DATA_DIRS="$XDG_DATA_DIRS" @mangohud_env@=1'
  ''
  + old.postPatch;

  buildInputs = old.buildInputs ++ [
    pkgs.libdrm
    pkgs.libxi
    pkgs.vulkan-loader
  ];

  mesonFlags = old.mesonFlags ++ [ (lib.mesonBool "with_mangohud_next" false) ];
})
