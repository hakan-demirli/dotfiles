{ libssc, fetchFromCodeberg }:
libssc.overrideAttrs (previous: {
  version = "0.4.4";

  src = fetchFromCodeberg {
    owner = "DylanVanAssche";
    repo = "libssc";
    rev = "0cf77b93b55752da34dca2dcecc06fca8665184b";
    hash = "sha256-C9A0NtkGztSJQIkv4diGAPhZMUiIUszRNYif2yZL8nI=";
  };

  patches = (previous.patches or [ ]) ++ [
    ./patches/0001-sensor-allow-sample-rate-override.patch
    ./patches/0002-sensor-release-the-client-reference-taken-in-open-and-close.patch
    ./patches/0003-sensor-fail-an-open-that-is-never-confirmed.patch
    ./patches/0004-sensor-log-a-failed-disable-before-handing-its-error-to-the-task.patch
  ];
})
