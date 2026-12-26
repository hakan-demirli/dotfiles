{
  vendor = "GL.iNet";
  name = "GL-BE10000";
  board = "glinet,gl-be10000";
  profile = "glinet_gl-be10000";
  touchscreen = true;

  seedConfig = [
    [
      { package = "kmod-spi-dev"; }
      { package = "spi-tools"; }
      { package = "gpiod-tools"; }
      { option = "KERNEL_DYNAMIC_DEBUG"; }
    ]
    [
      { option = "TARGET_ROOTFS_INITRAMFS"; }
    ]
    [
      { package = "video-support"; }
      { package = "kmod-backlight-pwm"; }
      { package = "kmod-drm-panel-mipi-dbi"; }
      { excludedPackage = "glinet-panel-ui"; }
    ]
    [
      { package = "input-support"; }
      { package = "kmod-input-evdev"; }
      { package = "kmod-input-touchscreen-hynitron-cst3530"; }
    ]
  ];

  wifi = {
    path = "soc/11280000.pcie/pci0000:00/0000:00:00.0/0000:01:00.0";
    radios = [
      {
        band = "2g";
        htmode = "EHT40";
      }
      {
        band = "5g";
        htmode = "EHT80";
      }
      {
        band = "6g";
        htmode = "EHT80";
      }
    ];
  };
}
