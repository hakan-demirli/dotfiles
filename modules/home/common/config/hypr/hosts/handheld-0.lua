hl.monitor({
  output = "DSI-1",
  mode = "1080x1920@120.0",
  position = "0x0",
  scale = 1.5,
  transform = 1,
})

shellScale = 4 / 3
shellConsole = true
idleDaemon = "hypridle --config ~/.config/hypr/hypridle-console.conf"
sessionApps = {}
sessionServices = { "quickshell.service", "desktop-agent.service", "game-library.service", "auto-refresh.service" }

hl.config({
  ecosystem = {
    no_donation_nag = true,
  },
  decoration = {
    blur = {
      enabled = false,
    },
  },
  input = {
    touchdevice = {
      output = "DSI-1",
      transform = 1,
    },
  },
  misc = {
    enable_anr_dialog = false,
    exit_window_retains_fullscreen = true,
    -- A key press on the dark screen only wakes the screen. It does not
    -- also start the selected game or change the volume. The touchscreen
    -- is off while the screen is dark.
    dpms_wake_consumes_input = true,
  },
})

-- Apps fill the screen like on a console, and closing one gives the
-- screen back to the launcher.
hl.window_rule({ name = "fullscreen", match = { class = "negative:firefox" }, fullscreen = true })
-- Firefox hides its tabs and its address bar when it knows that it is fullscreen.
hl.window_rule({ name = "browser", match = { class = "firefox" }, fullscreen_state = "2 0" })

-- Start is this key in the controls of a mouse and a keyboard.
hl.bind("XF86Launch9", hl.dsp.exec_cmd("qs ipc --any-display call osk toggle"))
hl.bind("Pause", hl.dsp.exec_cmd("game_pause.py toggle"))
-- The Home button opens the control center when tapped, and presses the
-- Guide button of the game when held.
local homeHeld = false
local homeHold = hl.timer(function()
  homeHeld = true
  hl.exec_cmd("input-profile guide")
end, { timeout = 500, type = "oneshot" })
homeHold:set_enabled(false)

hl.bind("XF86Launch1", function()
  homeHeld = false
  homeHold:set_enabled(true)
end)
hl.bind("XF86Launch1", function()
  homeHold:set_enabled(false)
  if not homeHeld then
    hl.exec_cmd("qs ipc --any-display call shell navigate control")
  end
end, { release = true })
hl.bind(mainMod .. " + SHIFT + K", hl.dsp.exec_cmd("qs ipc --any-display call osk toggle"))
