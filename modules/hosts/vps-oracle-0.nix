{
  config,
  lib,
  host,
  ...
}:
{
  assertions = [
    {
      assertion = lib.any (
        range: range.from <= 22 && 22 <= range.to
      ) config.cluster.firewall.openOutsideTailnet.TCP;
      message = "${host.id} must keep TCP 22 open outside the tailnet. Public SSH is the way in when the tailnet is down.";
    }
  ];

  time.timeZone = "Europe/Zurich";

  services = {
    qemuGuest.enable = true;
    udev.extraRules = ''
      KERNEL=="sd*", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", ENV{ID_VENDOR}=="ORACLE", ENV{ID_MODEL}=="BlockVolume", ENV{ID_PATH}=="*:1", SYMLINK+="oracleoci/oraclevda"
      KERNEL=="sd*", SUBSYSTEM=="block", ENV{DEVTYPE}=="partition", ENV{ID_VENDOR}=="ORACLE", ENV{ID_MODEL}=="BlockVolume", ENV{ID_PATH}=="*:1", SYMLINK+="oracleoci/oraclevda%n"
    '';
  };

  boot = {
    initrd.availableKernelModules = [
      "xhci_pci"
      "virtio_pci"
      "virtio_scsi"
      "usbhid"
    ];
    initrd.kernelModules = [ "dm-snapshot" ];
    binfmt.emulatedSystems = [
      "x86_64-linux"
      "riscv64-linux"
    ];
  };

  networking.useDHCP = lib.mkDefault true;

}
