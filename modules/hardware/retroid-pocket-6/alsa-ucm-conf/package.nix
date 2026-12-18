{ alsa-ucm-conf }:
alsa-ucm-conf.overrideAttrs (previous: {
  patches = (previous.patches or [ ]) ++ [
    ./patches/0001-ucm2-RetroidPocket-add-SM8550-Retroid-Pocket-support.patch
  ];
})
