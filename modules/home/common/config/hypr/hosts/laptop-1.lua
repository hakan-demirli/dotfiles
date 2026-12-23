hl.config({
  input = {
    touchdevice = {
      output = "eDP-1",
      transform = 0,
    },
    tablet = {
      output = "eDP-1",
      transform = 0,
    },
  },
})

table.insert(sessionServices, "tablet-mode-watcher.service")
table.insert(sessionServices, "orientation-watcher.service")

hl.bind(
  mainMod .. " + SHIFT + T",
  hl.dsp.exec_cmd("systemctl --user kill --kill-whom=main --signal=USR1 tablet-mode-watcher.service")
)
hl.bind(mainMod .. " + SHIFT + K", hl.dsp.exec_cmd("qs ipc --any-display call osk toggle"))
