{ hexagonrpc, fetchFromGitHub }:
hexagonrpc.overrideAttrs (previous: {
  version = "0.5.0";

  src = fetchFromGitHub {
    owner = "linux-msm";
    repo = "hexagonrpc";
    rev = "435ed1cd68e20f8a9fe4871233ed1f8ce7ccf9e8";
    hash = "sha256-njhDLpkEuA2PSPe9rpYvlDN4JLgkYCfgZ5oX/NFx2Ho=";
  };

  patches = (previous.patches or [ ]) ++ [
    ./patches/0001-hexagonrpcd-add-sns_registry-reverse-interface.patch
    ./patches/0002-hexagonrpcd-add-writable-mapped-file-operations.patch
    ./patches/0003-hexagonrpcd-support-writable-sensor-registry-callbac.patch
    ./patches/0004-hexagonrpcd-support-large-and-extended-callbacks.patch
    ./patches/0005-hexagonrpcd-answer-a-request-it-cannot-serve-and-kee.patch
  ];
})
