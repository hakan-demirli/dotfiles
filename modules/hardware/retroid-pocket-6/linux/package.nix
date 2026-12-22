{
  lib,
  linux_testing,
  ...
}@args:
let
  branch = "7.4";

  patches = map (name: {
    name = lib.removeSuffix ".patch" name;
    patch = ./patches + "/${name}";
  }) (lib.attrNames (builtins.readDir ./patches));

  otherPlatforms = [
    "ACTIONS"
    "AIROHA"
    "SUNXI"
    "ALPINE"
    "APPLE"
    "ARTPEC"
    "ASPEED"
    "AXIADO"
    "BCM2835"
    "BCM_IPROC"
    "BCMBCA"
    "BRCMSTB"
    "BERLIN"
    "BITMAIN"
    "BLAIZE"
    "BST"
    "CIX"
    "EXYNOS"
    "GOOGLE"
    "K3"
    "LG1K"
    "HISI"
    "KEEMBAY"
    "MEDIATEK"
    "MESON"
    "LAN969X"
    "SPARX5"
    "MMP"
    "MVEBU"
    "LAYERSCAPE"
    "MXC"
    "S32"
    "MA35"
    "NPCM"
    "PENSANDO"
    "REALTEK"
    "RENESAS"
    "ROCKCHIP"
    "SEATTLE"
    "INTEL_SOCFPGA"
    "SOPHGO"
    "STM32"
    "SYNQUACER"
    "TEGRA"
    "TESLA_FSD"
    "SPRD"
    "THUNDER"
    "THUNDER2"
    "UNIPHIER"
    "VEXPRESS"
    "VISCONTI"
    "XGENE"
    "ZYNQMP"
  ];

  ethernetVendors = [
    "ALIBABA"
    "AMAZON"
    "AMD"
    "ATHEROS"
    "BROADCOM"
    "CADENCE"
    "CAVIUM"
    "HISILICON"
    "I825XX"
    "INTEL"
    "MARVELL"
    "MELLANOX"
    "MICROSEMI"
    "NEBULA_MATRIX"
    "PENSANDO"
    "QUALCOMM"
    "REALTEK"
    "RENESAS"
    "SMSC"
    "SOCIONEXT"
    "STMICRO"
    "TI"
    "XILINX"
    "ZTE"
  ];

  otherWirelessVendors = [
    "ADMTEK"
    "ATMEL"
    "BROADCOM"
    "INTEL"
    "INTERSIL"
    "MARVELL"
    "MEDIATEK"
    "MICROCHIP"
    "MORSEMICRO"
    "NXP"
    "PURELIFI"
    "QUANTENNA"
    "RALINK"
    "REALTEK"
    "RSI"
    "SILABS"
    "ST"
    "TI"
    "ZYDAS"
  ];

  config =
    with lib.kernel;
    lib.genAttrs (
      map (platform: "ARCH_${platform}") otherPlatforms
      ++ map (vendor: "NET_VENDOR_${vendor}") ethernetVendors
      ++ map (vendor: "WLAN_VENDOR_${vendor}") otherWirelessVendors
    ) (_: no)
    // {
      ARCH_QCOM = yes;

      ACPI = no;
      VIRTUALIZATION = no;
      XEN = no;
      HYPERV = no;
      PCI_HOST_THUNDER_ECAM = no;
      CHROME_PLATFORMS = no;
      SURFACE_PLATFORMS = no;
      STAGING = no;
      FPGA = no;
      INFINIBAND = no;
      CAN = no;
      MTD = no;
      ATA = no;
      BLK_DEV_NVME = no;
      USB_MUSB_HDRC = no;
      USB_CHIPIDEA = no;
      USB_CDNS_SUPPORT = no;
      MEDIA_ANALOG_TV_SUPPORT = no;
      MEDIA_DIGITAL_TV_SUPPORT = no;
      MEDIA_SDR_SUPPORT = no;
      DRM_NOUVEAU = no;
      DRM_ETNAVIV = no;
      DRM_LIMA = no;
      DRM_PANFROST = no;
      DRM_PANTHOR = no;
      DRM_V3D = no;
      DRM_MALI_DISPLAY = no;

      DRM_MSM = module;
      DRM_PANEL_VISIONOX_VTDR6130 = module;

      JOYSTICK_RSINPUT = module;
      INPUT_QCOM_HV_HAPTICS = module;
      KEYBOARD_GPIO = yes;
      TOUCHSCREEN_EDT_FT5X06 = module;
      INPUT_UINPUT = module;
      UHID = module;
      INPUT_JOYDEV = module;
      JOYSTICK_XPAD = module;
      HID_PLAYSTATION = module;
      HID_NINTENDO = module;
      HID_MICROSOFT = module;

      LEDS_HTR3212 = module;
      LEDS_GROUP_MULTICOLOR = module;
      LEDS_CLASS_MULTICOLOR = module;

      SND_SOC_AW88166 = module;
      SND_SOC_SC8280XP = module;
      SND_SOC_WCD938X_SDW = module;
      SND_SOC_LPASS_TX_MACRO = module;
      SND_SOC_LPASS_VA_MACRO = module;
      SND_SOC_LPASS_RX_MACRO = module;
      SOUNDWIRE_QCOM = module;

      QCOM_Q6V5_PAS = module;
      QCOM_PD_MAPPER = module;
      QCOM_FASTRPC = module;
      QRTR = module;
      QRTR_SMD = module;
      QCOM_PMIC_GLINK = module;
      BATTERY_QCOM_BATTMGR = module;
      UCSI_PMIC_GLINK = module;
      SENSORS_PWM_FAN = module;

      ATH12K = module;
      BT_HCIUART_QCA = yes;
      BT_LE = yes;
      BT_RFCOMM = module;
      BT_BNEP = module;
      POWER_SEQUENCING_QCOM_WCN = module;

      MMC_SDHCI_MSM = yes;
      QCOM_QSEECOM = yes;
      QCOM_QSEECOM_UEFISECAPP = yes;
      VIDEO_QCOM_IRIS = module;

      SUSPEND = yes;
      PM_DEBUG = yes;
      ARM_PSCI_CPUIDLE = yes;
      ARM_PSCI_CPUIDLE_DOMAIN = yes;
      QCOM_STATS = module;

      NTSYNC = yes;
      SCHED_CLASS_EXT = yes;

      PREEMPT = yes;
      PREEMPT_LAZY = no;
      PREEMPT_VOLUNTARY = no;

      MEM_ALLOC_PROFILING = no;
      INIT_ON_ALLOC_DEFAULT_ON = no;

      MODULE_COMPRESS_ZSTD = yes;
      MODULE_COMPRESS_XZ = no;
      RAID6_PQ_BENCHMARK = no;

      BTRFS_FS = module;
      EXFAT_FS = module;
      NTFS3_FS = module;
      ISO9660_FS = module;
      UDF_FS = module;
      BLK_DEV_LOOP = yes;
      EROFS_FS = module;

      NF_NAT = module;
      NF_TABLES = module;
      NF_TABLES_INET = yes;
      NF_TABLES_IPV4 = yes;
      NF_TABLES_IPV6 = yes;
      NETFILTER_XT_NAT = module;
      NETFILTER_XT_MATCH_ADDRTYPE = module;
      NETFILTER_XT_MATCH_MULTIPORT = module;
      NETFILTER_XT_CONNMARK = module;
      IP_NF_TARGET_REJECT = module;
      IP6_NF_TARGET_REJECT = module;
      IP_NF_MATCH_RPFILTER = module;
      IP6_NF_MATCH_RPFILTER = module;
      NETFILTER_XT_MATCH_PKTTYPE = module;
      NETFILTER_XT_MATCH_STATE = module;
      NETFILTER_XT_MATCH_CONNTRACK = module;
      NETFILTER_XT_MATCH_COMMENT = module;
      NETFILTER_XT_MARK = module;
      NETFILTER_XT_TARGET_LOG = module;
      NETFILTER_XT_TARGET_MASQUERADE = module;
      NFT_CT = module;
      NFT_LOG = module;
      NFT_LIMIT = module;
      NFT_REJECT = module;
      NFT_FIB_INET = module;
      NFT_FIB_IPV4 = module;
      NFT_FIB_IPV6 = module;
      NFT_COMPAT = module;
      NFT_NAT = module;
      NFT_MASQ = module;
    };

  expected = lib.mapAttrsToList (name: value: "${name}=${value.tristate}") config;
in
lib.throwIfNot (lib.versions.majorMinor linux_testing.version == branch)
  "linux_testing is ${linux_testing.version}, but modules/hardware/retroid-pocket-6/linux/patches are for Linux ${branch}. Rebase the patches and change the branch in modules/hardware/retroid-pocket-6/linux/package.nix."
  (
    (linux_testing.override (
      previous:
      removeAttrs args [
        "lib"
        "linux_testing"
      ]
      // {
        kernelPatches = previous.kernelPatches ++ patches ++ args.kernelPatches or [ ];
        autoModules = false;
        ignoreConfigErrors = true;
        structuredExtraConfig = lib.mapAttrs (_: lib.mkForce) config;
      }
    )).overrideAttrs
      (previous: {
        postConfigure = (previous.postConfigure or "") + ''
          mismatched=0
          for entry in ${lib.escapeShellArgs expected}; do
            name=''${entry%%=*}
            want=''${entry#*=}
            got=$(sed -n "s/^CONFIG_$name=//p" "$buildRoot/.config")
            if [[ ''${got:-n} != "$want" ]]; then
              echo "CONFIG_$name is ''${got:-n}, the Retroid Pocket 6 needs $want" >&2
              mismatched=1
            fi
          done
          ((mismatched == 0))
        '';
      })
  )
