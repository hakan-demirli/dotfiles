hl.monitor({
  output = "DSI-1",
  mode = "1080x1920@120.0",
  position = "0x0",
  scale = 1.5,
  transform = 1,
})

shellScale = 4 / 3
idleDaemon = "hypridle --config ~/.config/hypr/hypridle-no-lock.conf"
sessionApps = {}
sessionServices = { "quickshell.service", "pegasus.service" }

hl.config({
  input = {
    touchdevice = {
      output = "DSI-1",
      transform = 1,
    },
  },
  misc = {
    enable_anr_dialog = false,
  },
})

hl.bind("Pause", hl.dsp.exec_cmd("game_pause.py toggle"))
hl.bind("XF86Launch1", hl.dsp.exec_cmd("qs ipc --any-display call shell navigate control"))
hl.bind(mainMod .. " + SHIFT + K", hl.dsp.exec_cmd("qs ipc --any-display call osk toggle"))
