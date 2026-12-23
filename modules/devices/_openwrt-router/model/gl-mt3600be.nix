{
  vendor = "GL.iNet";
  name = "GL-MT3600BE";
  board = "glinet,gl-mt3600be";
  profile = "glinet_gl-mt3600be";
  touchscreen = false;

  seedConfig = [ ];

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
    ];
  };
}
