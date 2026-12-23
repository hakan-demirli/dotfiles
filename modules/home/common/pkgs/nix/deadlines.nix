{ pkgs, ... }:
let
  inherit (import ./python-tool.nix pkgs) mkPythonTool;

  deadlines = mkPythonTool {
    name = "deadlines";
    script = ./src/deadlines.py;
    libraries = python: [
      python.icalendar
      python.recurring-ical-events
    ];
  };
in
{
  home.packages = [ deadlines ];
}
