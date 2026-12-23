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
      { option = "DISPLAY_SUPPORT"; }
      { package = "kmod-backlight"; }
      { package = "kmod-backlight-pwm"; }
      { package = "kmod-drm"; }
      { package = "kmod-drm-st7789p3"; }
      { package = "kmod-fb"; }
    ]
    [
      { package = "kmod-input-evdev"; }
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
