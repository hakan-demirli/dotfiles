pkgs: {
  mkPythonTool =
    {
      name,
      script,
      libraries ? null,
      runtimeInputs ? [ ],
    }:
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [
        (if libraries == null then pkgs.python3 else pkgs.python3.withPackages libraries)
      ]
      ++ runtimeInputs;
      text = ''
        exec python3 ${script} "$@"
      '';
    };

  mkDaemon = description: command: {
    Unit = {
      Description = description;
      PartOf = [ "default.target" ];
    };
    Service = {
      Type = "exec";
      ExecStart = command;
      Restart = "always";
      RestartSec = "5";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
