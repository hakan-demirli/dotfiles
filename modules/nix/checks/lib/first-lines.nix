{ lib }:
let
  root = ../../../..;

  # The contents of a binary file cannot be a Nix string. These formats start
  # with a magic number, so their first line is never a shebang.
  binaryExtensions = [
    "gz"
    "xz"
    "zst"
    "zip"
    "png"
    "jpg"
    "jpeg"
    "webp"
    "ico"
    "pdf"
    "ttf"
    "otf"
    "woff2"
  ];

  textFiles = lib.fileset.fileFilter (
    file: file.type == "regular" && !lib.any file.hasExt binaryExtensions
  ) root;
in
{
  inherit root;

  # The first line of each text file of the repository.
  files = map (path: {
    inherit path;
    line = lib.head (lib.splitString "\n" (builtins.substring 0 256 (builtins.readFile path)));
  }) (lib.fileset.toList textFiles);
}
