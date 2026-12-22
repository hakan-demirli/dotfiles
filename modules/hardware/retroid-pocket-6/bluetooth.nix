{
  config,
  lib,
  pkgs,
  host,
  ...
}:
let
  # The WCN7850 has no address of its own and no bootloader here fills
  # local-bd-address, so each host gets a locally administered one.
  digest = builtins.hashString "sha256" "bluetooth:${host.id}";
  octets = map (index: lib.fromHexString (builtins.substring (index * 2) 2 digest)) (lib.range 0 5);
  address = [ (builtins.bitOr (builtins.bitAnd (lib.head octets) 252) 2) ] ++ lib.tail octets;
  propertyBytes = lib.reverseList address;

  hex = octet: lib.fixedWidthString 2 "0" (lib.toLower (lib.toHexString octet));
  addressText = lib.concatMapStringsSep ":" hex address;
  propertyText = lib.concatMapStringsSep " " toString propertyBytes;
  node = "/soc@0/geniqup@8c0000/serial@898000/bluetooth";
  deviceTree = "${config.hardware.deviceTree.package}/${config.hardware.deviceTree.name}";
in
{
  hardware.deviceTree.overlays = [
    {
      name = "retroid-pocket-6-bluetooth-address";
      filter = config.hardware.deviceTree.name;
      dtsText = ''
        /dts-v1/;
        /plugin/;

        / {
          compatible = "retroidpocket,rp6";

          fragment@0 {
            target-path = "${node}";

            __overlay__ {
              local-bd-address = [ ${lib.concatMapStringsSep " " hex propertyBytes} ];
            };
          };
        };
      '';
    }
  ];

  system.checks = [
    (pkgs.runCommand "retroid-pocket-6-bluetooth-address" { nativeBuildInputs = [ pkgs.dtc ]; } ''
      actual=$(fdtget -t bi ${deviceTree} ${node} local-bd-address)
      if [[ $actual != "${propertyText}" ]]; then
        echo "${deviceTree} has local-bd-address '$actual', not ${addressText}" >&2
        exit 1
      fi
      touch "$out"
    '')
  ];
}
