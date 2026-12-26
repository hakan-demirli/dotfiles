{ pkgs }:
let
  upstreamRev = "b1a5dd519a2a62de7b2103972f7fe102ef279925";
  upstreamVersion = "r39764-b1a5dd5";
  upstreamDateEpoch = 1798227713;

  src = pkgs.fetchFromGitHub {
    owner = "openwrt";
    repo = "openwrt";
    rev = upstreamRev;
    hash = "sha256-REpwrvIZkYVdh3UB8LkGXnMEkHVFsI/RFi2Zkzk26O4=";
  };
in
pkgs.runCommand "openwrt-source-be10000"
  {
    nativeBuildInputs = [
      pkgs.git
      pkgs.gnupatch
    ];
    passthru = {
      inherit upstreamRev upstreamVersion upstreamDateEpoch;
      patchSet = ../openwrt/patches;
    };
  }
  ''
    cp -r --no-preserve=ownership ${src} $out
    chmod -R u+w $out
    cd $out

    # `git apply` needs a git repo. Initialise an ephemeral one.
    git init -q .
    git config user.name  openwrt-be10000
    git config user.email openwrt-be10000@local
    git config maintenance.auto false
    git add -A
    git commit -q -m "upstream openwrt @ ${upstreamRev}"

    for patch in ${../openwrt/patches}/*.patch; do
      echo "applying $(basename "$patch")"
      git -c user.name=local -c user.email=local@be10000 am --keep-cr "$patch"
    done

    # Strip git internals. The downstream build doesn't need them, and they
    # bloat the closure.
    rm -rf .git
  ''
