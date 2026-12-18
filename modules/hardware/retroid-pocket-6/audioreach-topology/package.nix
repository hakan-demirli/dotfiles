{ audioreach-topology }:
audioreach-topology.overrideAttrs (previous: {
  patches = (previous.patches or [ ]) ++ [
    ./patches/0001-topology-qcom-add-topology-for-SM8550-Retroid-Pocket.patch
  ];
})
