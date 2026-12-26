{
  facts,
  lib,
  pkgs,
  ...
}:
let
  v4l2Screenrec = pkgs.writeShellApplication {
    name = "v4l2-screenrec";
    runtimeInputs = [
      (pkgs.python3.withPackages (packages: [ packages.pygobject3 ]))
      pkgs.grim
      pkgs.hyprland
    ];
    runtimeEnv = {
      GI_TYPELIB_PATH = lib.makeSearchPathOutput "out" "lib/girepository-1.0" [
        pkgs.glib
        pkgs.gobject-introspection-unwrapped
        pkgs.gst_all_1.gstreamer
      ];
      GST_PLUGIN_SYSTEM_PATH_1_0 = lib.makeSearchPathOutput "out" "lib/gstreamer-1.0" [
        pkgs.gst_all_1.gstreamer
        pkgs.gst_all_1.gst-plugins-base
        pkgs.gst_all_1.gst-plugins-good
        pkgs.gst_all_1.gst-plugins-bad
        pkgs.pipewire
      ];
      GST_GL_API = "gles2";
      GST_GL_PLATFORM = "egl";
      GST_GL_WINDOW = "wayland";
    };
    text = ''
      exec python3 ${../bin/v4l2_screenrec.py} "$@"
    '';
  };

  # wl-screenrec needs VAAPI, which has no driver for the video encoder of the
  # Retroid Pocket 6.
  recorder = if facts.mainboard == "retroid-pocket-6" then v4l2Screenrec else pkgs.wl-screenrec;

  screenRecord = pkgs.writeShellApplication {
    name = "screen-record";
    runtimeInputs = with pkgs; [
      coreutils
      jq
      libnotify
      procps
      pulseaudio
      slurp
      systemd
      util-linux
      wl-clipboard
      recorder
    ];
    runtimeEnv.SCREEN_RECORDER = recorder.meta.mainProgram;
    text = builtins.readFile ../bin/screen-record.sh;
  };
in
{
  home.packages = [
    screenRecord
    recorder
  ];

  systemd.user.services.screen-record = {
    Unit.Description = "Wayland screen recording";
    Service = {
      Type = "exec";
      ExecStart = "${screenRecord}/bin/screen-record run";
      ExecStopPost = "${screenRecord}/bin/screen-record finish";
      KillSignal = "SIGINT";
      TimeoutStopSec = "30s";
    };
  };
}
