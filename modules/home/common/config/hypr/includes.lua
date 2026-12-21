terminal = "kitty"
browser = "MOZ_ENABLE_WAYLAND=1 firefox"
launcher = "pkill tofi || tofi-drun --drun-launch=true"
filemanager = "yazi_cd_desktop.sh"
editor = "hx"
locker = "loginctl lock-session"
idleDaemon = "hypridle"
sessionApps = { "firefox", "kitty tmux_home.sh" }
sessionServices = { "quickshell.service" }
shellScale = 1
-- A console shell has a home screen in place of a desktop.
shellConsole = false

hl.on("hyprland.start", function()
  -- A console has no keyboard, no bar, no tray and no wallpaper. Its shell
  -- connects to networks and devices without the applets, and none of its
  -- actions asks for a password. The keys that its gamepad sends keep their
  -- meaning.
  if not shellConsole then
    hl.exec_cmd("xremap ~/.config/xremap/config.yml")
    hl.exec_cmd("tailscale-systray")
    hl.exec_cmd("nm-applet --indicator")
    hl.exec_cmd("blueman-applet")
    hl.exec_cmd("awww-daemon")
    hl.exec_cmd("gtk-applet-script-menu")
    hl.exec_cmd("battery_status.py collect")
    hl.exec_cmd("systemctl start --user polkit-gnome-authentication-agent-1")
  end
  hl.exec_cmd("swayosd-server")
  hl.exec_cmd("sh -c 'mkdir -p ~/.local/state && exec auto_refresh >>~/.local/state/auto_refresh.log 2>&1'")
  hl.exec_cmd(idleDaemon .. " &")

  hl.exec_cmd(
    "dbus-update-activation-environment --systemd --all"
      .. " && systemctl --user set-environment QUICKSHELL_SCALE="
      .. shellScale
      .. " QUICKSHELL_CONSOLE="
      .. (shellConsole and 1 or 0)
      .. " && systemctl --user start "
      .. table.concat(sessionServices, " ")
  )
  hl.exec_cmd("systemctl --user import-environment QT_QPA_PLATFORMTHEME")
  hl.exec_cmd("systemctl --user import-environment PATH && systemctl --user restart xdg-desktop-portal.service")

  for _, app in ipairs(sessionApps) do
    hl.exec_cmd(app)
  end
end)

hl.env("EDITOR", editor)
hl.env("TERMINAL", "kitty")
hl.env("OPENER", "xdg-open")
hl.env("XCURSOR_SIZE", "24")

local HOME = os.getenv("HOME")
local XDG_DATA_HOME = os.getenv("XDG_DATA_HOME") or (HOME .. "/.local/share")
local XDG_CONFIG_HOME = os.getenv("XDG_CONFIG_HOME") or (HOME .. "/.config")
local XDG_STATE_HOME = os.getenv("XDG_STATE_HOME") or (HOME .. "/.local/state")
local XDG_CACHE_HOME = os.getenv("XDG_CACHE_HOME") or (HOME .. "/.cache")

local LOCAL_BIN = HOME .. "/.local/bin"
local PATH = os.getenv("PATH")
if not PATH or PATH == "" then
  PATH = LOCAL_BIN
elseif not (":" .. PATH .. ":"):find(":" .. LOCAL_BIN .. ":", 1, true) then
  PATH = LOCAL_BIN .. ":" .. PATH
end

hl.env("XDG_DATA_HOME", XDG_DATA_HOME)
hl.env("XDG_CONFIG_HOME", XDG_CONFIG_HOME)
hl.env("XDG_STATE_HOME", XDG_STATE_HOME)
hl.env("XDG_CACHE_HOME", XDG_CACHE_HOME)
hl.env("PATH", PATH)

hl.env("ANDROID_HOME", XDG_DATA_HOME .. "/android")
hl.env("CARGO_HOME", XDG_DATA_HOME .. "/cargo")
hl.env("CUDA_CACHE_PATH", XDG_CACHE_HOME .. "/nv")
hl.env("GNUPGHOME", XDG_DATA_HOME .. "/gnupg")
hl.env("PASSWORD_STORE_DIR", XDG_DATA_HOME .. "/password-store")
hl.env("RUSTUP_HOME", XDG_DATA_HOME .. "/rustup")
hl.env("NUGET_PACKAGES", XDG_CACHE_HOME .. "/NuGetPackages")
hl.env("NPM_CONFIG_USERCONFIG", XDG_CONFIG_HOME .. "/npm/npmrc")
hl.env("DOTNET_CLI_HOME", "/tmp/DOTNET_CLI_HOME")
hl.env("WGETRC", XDG_CONFIG_HOME .. "/wgetrc")
hl.env("KIVY_HOME", XDG_CONFIG_HOME .. "/kivy")
hl.env("PYTHONPYCACHEPREFIX", XDG_CACHE_HOME .. "/python")
hl.env("PYTHONUSERBASE", XDG_DATA_HOME .. "/python")
hl.env("GOPATH", XDG_CACHE_HOME .. "/go")

hl.config({
  ecosystem = {
    no_update_news = true,
  },

  general = {
    border_size = 2,
    gaps_in = 4,
    gaps_out = 4,
    col = {
      active_border = "rgba(d7baffff)",
      inactive_border = "rgba(44475aaa)",
    },
    layout = "dwindle",
    resize_on_border = true,
    extend_border_grab_area = 4,
    hover_icon_on_border = true,
  },

  decoration = {
    rounding = 4,

    blur = {
      enabled = true,
      size = 2,
      passes = 3,
      noise = 0,
      ignore_opacity = false,
      new_optimizations = true,
    },
  },

  animations = {
    enabled = false,
  },

  cursor = {
    inactive_timeout = 3,
    hide_on_key_press = true,
  },

  binds = {
    hide_special_on_workspace_change = true,
  },

  dwindle = {
    force_split = 0,
    preserve_split = true,
    smart_split = false,
    split_width_multiplier = 1.0,
    use_active_for_splits = true,
    default_split_ratio = 1.0,
  },

  master = {
    allow_small_split = false,
    mfact = 0.55,
    new_status = "master",
    new_on_top = false,
    orientation = "left",
  },

  misc = {
    allow_session_lock_restore = true,
    disable_hyprland_logo = true,
    mouse_move_enables_dpms = false,
    key_press_enables_dpms = true,
    focus_on_activate = true,
    initial_workspace_tracking = false,
    anr_missed_pings = 3,
  },
})

hl.config({
  input = {
    numlock_by_default = true,
    kb_layout = "us",
    repeat_rate = 60,
    repeat_delay = 200,
    follow_mouse = 1,
    mouse_refocus = true,
    float_switch_override_focus = 1,
    kb_options = "caps:escape",
    accel_profile = "flat",

    touchpad = {
      disable_while_typing = true,
      natural_scroll = true,
      scroll_factor = 1.0,
      tap_to_click = true,
    },
  },
})

hl.curve("myBezier", { type = "bezier", points = { { 0.05, 0.9 }, { 0.1, 1.05 } } })

hl.animation({ leaf = "windows", enabled = true, speed = 2, bezier = "myBezier" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 2, bezier = "default", style = "popin 80%" })
hl.animation({ leaf = "border", enabled = true, speed = 2, bezier = "default" })
hl.animation({ leaf = "borderangle", enabled = true, speed = 2, bezier = "default" })
hl.animation({ leaf = "fade", enabled = true, speed = 2, bezier = "default" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 2, bezier = "default" })

hl.gesture({ fingers = 4, direction = "horizontal", action = "workspace" })

hl.config({
  gestures = {
    workspace_swipe_distance = 100,
  },
})

hl.device({
  name = "elan1203:00-04f3:307a-touchpad",
  accel_profile = "adaptive",
})
