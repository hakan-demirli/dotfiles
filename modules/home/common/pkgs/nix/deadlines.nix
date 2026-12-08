{ pkgs, ... }:
let
  deadlines = pkgs.writeShellApplication {
    name = "deadlines";
    runtimeInputs = [
      (pkgs.python3.withPackages (python: [
        python.icalendar
        python.recurring-ical-events
      ]))
    ];
    text = ''
      exec python3 ${./src/deadlines.py} "$@"
    '';
  };
in
{
  home.packages = [ deadlines ];
}
