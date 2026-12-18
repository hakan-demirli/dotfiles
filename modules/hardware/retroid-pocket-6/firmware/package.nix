{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchurl,
  linux-firmware,
}:
let
  armadaRev = "5480ee9d8d5882e44a37cb91787e263aebf82187";

  audioFirmware =
    lib.mapAttrs
      (
        name: hash:
        fetchurl {
          url = "https://raw.githubusercontent.com/armada-os/armada/${armadaRev}/system_files/usr/lib/firmware/qcom/sm8550/retroidpocket/rp6/${name}";
          inherit hash;
        }
      )
      {
        "adsp.mbn" = "sha256-x8U0NvNHSJCPnYkQOjg2RgSWDxedgTpxb95XRXqkTeM=";
        "adsp_dtb.mbn" = "sha256-MDswgC6ckYzxAuDghZVF0GOhVRwKivnD3gVmcuiMAvg=";
        "adspr.jsn" = "sha256-Zs6FMe+3l50jTg8Oq74Y0Disl9p3GooZT2E9+PByToE=";
        "adsps.jsn" = "sha256-EqwvOujO0SqksGs6s6AbxNjv4ckuvqUDwALyCabsF28=";
        "adspua.jsn" = "sha256-mCqZhTSV40cmuORGl/360wMzTeCmfL9s3jBsjxcxAAs=";
        "aw883xx_acf.bin" = "sha256-pz7P4iOaVut60Vc/o1l3/VdVfPp8IgulQ3+I0lbJB60=";
      };
in
stdenvNoCC.mkDerivation {
  pname = "retroid-pocket-6-firmware";
  version = "0-unstable-2026-12-17";

  src = fetchFromGitHub {
    owner = "ROCKNIX";
    repo = "extra-firmware";
    rev = "3e94f9e4442618a4d17634095281ebf82482a6d4";
    sparseCheckout = [ "SM8550" ];
    hash = "sha256-udLTJoDBZxRAgsVbc2IhOgY94AHdCwNl0LKMjYLQMHY=";
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    vendor=SM8550/qcom/sm8550/ayn
    upstream=${linux-firmware}/lib/firmware
    out_fw=$out/lib/firmware

    ${lib.concatLines (
      lib.mapAttrsToList (
        name: file: ''install -Dm444 ${file} "$out_fw/qcom/sm8550/retroidpocket/rp6/${name}"''
      ) audioFirmware
    )}
    install -Dm444 -t "$out_fw/qcom/sm8550/ayntec" \
      "$vendor/cdsp.mbn" \
      "$vendor/cdsp_dtb.mbn"
    install -Dm444 -t "$out_fw/ath12k/WCN7850/hw2.0" SM8550/ath12k/WCN7850/hw2.0/*
    install -Dm444 -t "$out_fw/qcom/vpu" SM8550/qcom/vpu/vpu30_p4.mbn

    install -Dm444 -t "$out_fw/qcom" \
      "$upstream/qcom/a740_sqe.fw" \
      "$upstream/qcom/gmu_gen70200.bin"
    install -Dm444 -t "$out_fw/qcom/sm8550" "$upstream/qcom/sm8550/a740_zap.mbn"
    install -Dm444 -t "$out_fw/qca" \
      "$upstream/qca/hmtbtfw20.tlv" \
      "$upstream"/qca/hmtnv20.*

    runHook postInstall
  '';

  meta = {
    description = "Firmware of the Retroid Pocket 6: DSPs, Wi-Fi, Bluetooth, GPU and video";
    longDescription = ''
      The audio DSP firmware, its protection domain maps and the speaker
      tuning come from the Retroid Pocket 6 vendor image, as Armada ships
      them. The compute DSP, Wi-Fi and video firmware are the files that
      ROCKNIX boots the Retroid Pocket 6 with. The GPU and Bluetooth
      firmware come from linux-firmware.
    '';
    homepage = "https://github.com/ROCKNIX/extra-firmware";
    license = with lib.licenses; [
      unfree
      unfreeRedistributableFirmware
    ];
    platforms = [ "aarch64-linux" ];
  };
}
