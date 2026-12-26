# The emulated systems. Each has a folder of games with its id as the name.
[
  {
    id = "switch";
    title = "Nintendo Switch";
    extensions = [
      "nsp"
      "xci"
      "nca"
      "nro"
      "nso"
    ];
    emulator = [
      "eden"
      "-f"
      "-g"
    ];
  }
  {
    id = "ps2";
    title = "PlayStation 2";
    extensions = [
      "iso"
      "chd"
      "cso"
      "zso"
      "gz"
      "bin"
      "elf"
    ];
    # Batch mode quits the emulator with the game.
    emulator = [
      "armsx2"
      "-batch"
      "-fullscreen"
      "--"
    ];
  }
]
