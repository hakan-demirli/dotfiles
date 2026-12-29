{
  config,
  lib,
  pkgs,
  owner,
  ...
}:
let
  button = name: { gamepad.button = name; };
  key = name: { keyboard = name; };
  mouseButton = name: { mouse.button = name; };
  bind = name: source: targets: {
    inherit name;
    source_event = source;
    target_events = targets;
  };
  stick = name: direction: {
    gamepad.axis = {
      inherit name direction;
      deadzone = 0.3;
    };
  };
  trigger = name: {
    gamepad.trigger = {
      inherit name;
      deadzone = 0.2;
    };
  };

  gamepadTargets = [
    "xbox-elite"
    "keyboard"
    "mouse"
  ];

  profiles = [
    {
      id = "gamepad";
      name = "Gamepad";
      description = "The buttons as the gamepad reports them";
      target_devices = gamepadTargets;
      mapping = [ ];
    }
    {
      id = "swapped";
      name = "Swapped";
      description = "The gamepad with A and B, and X and Y swapped, for Nintendo layouts";
      target_devices = gamepadTargets;
      mapping = [
        (bind "A to B" (button "South") [ (button "East") ])
        (bind "B to A" (button "East") [ (button "South") ])
        (bind "X to Y" (button "West") [ (button "North") ])
        (bind "Y to X" (button "North") [ (button "West") ])
      ];
    }
    {
      id = "motion";
      name = "Motion";
      description = "The gamepad as a DualSense Edge with the gyroscope and accelerometer, for games that read motion";
      target_devices = [
        "ds5-edge"
        "keyboard"
        "mouse"
      ];
      mapping = [ ];
    }
    {
      id = "xbox360";
      name = "Xbox 360";
      description = "The gamepad as an Xbox 360 pad, for older games that know only that pad";
      target_devices = [
        "xb360"
        "keyboard"
        "mouse"
      ];
      mapping = [ ];
    }
    {
      id = "desktop";
      name = "Desktop";
      description = "Mouse and keyboard: the right stick moves the pointer, the triggers click and Start opens the keyboard";
      target_devices = gamepadTargets;
      mapping = [
        (bind "Pointer" { gamepad.axis.name = "RightStick"; } [ { mouse.motion.speed_pps = 800; } ])
        (bind "Left click" (trigger "RightTrigger") [ (mouseButton "Left") ])
        (bind "Right click" (trigger "LeftTrigger") [ (mouseButton "Right") ])
        (bind "Middle click" (button "RightStick") [ (mouseButton "Middle") ])
        (bind "Scroll up" (button "RightBumper") [ (mouseButton "WheelUp") ])
        (bind "Scroll down" (button "LeftBumper") [ (mouseButton "WheelDown") ])
        (bind "W" (stick "LeftStick" "up") [ (key "KeyW") ])
        (bind "A" (stick "LeftStick" "left") [ (key "KeyA") ])
        (bind "S" (stick "LeftStick" "down") [ (key "KeyS") ])
        (bind "D" (stick "LeftStick" "right") [ (key "KeyD") ])
        (bind "Up" (button "DPadUp") [ (key "KeyUp") ])
        (bind "Down" (button "DPadDown") [ (key "KeyDown") ])
        (bind "Left" (button "DPadLeft") [ (key "KeyLeft") ])
        (bind "Right" (button "DPadRight") [ (key "KeyRight") ])
        (bind "Enter" (button "South") [ (key "KeyEnter") ])
        (bind "Escape" (button "East") [ (key "KeyEsc") ])
        (bind "Backspace" (button "West") [ (key "KeyBackspace") ])
        (bind "Space" (button "North") [ (key "KeySpace") ])
        (bind "On-screen keyboard" (button "Start") [ (key "KeyF18") ])
        (bind "Tab" (button "Select") [ (key "KeyTab") ])
        (bind "Launcher" (button "Guide") [ (key "KeyLeftMeta") ])
        (bind "Shift" (button "LeftPaddle1") [ (key "KeyLeftShift") ])
        (bind "Control" (button "RightPaddle1") [ (key "KeyLeftCtrl") ])
      ];
    }
    {
      id = "navigate";
      name = "Navigate";
      description = "Moves through the shell while a panel is open, and keeps the gameplay input from the game";
      selectable = false;
      mapping = [
        (bind "Up" (button "DPadUp") [ (key "KeyUp") ])
        (bind "Down" (button "DPadDown") [ (key "KeyDown") ])
        (bind "Left" (button "DPadLeft") [ (key "KeyLeft") ])
        (bind "Right" (button "DPadRight") [ (key "KeyRight") ])
        (bind "Stick up" (stick "LeftStick" "up") [ (key "KeyUp") ])
        (bind "Stick down" (stick "LeftStick" "down") [ (key "KeyDown") ])
        (bind "Stick left" (stick "LeftStick" "left") [ (key "KeyLeft") ])
        (bind "Stick right" (stick "LeftStick" "right") [ (key "KeyRight") ])
        (bind "Activate" (button "South") [ (key "KeyEnter") ])
        (bind "Close" (button "East") [ (key "KeyEsc") ])
        (bind "Hold the right stick" { gamepad.axis.name = "RightStick"; } [ ])
        (bind "Hold the left trigger" (trigger "LeftTrigger") [ ])
        (bind "Hold the right trigger" (trigger "RightTrigger") [ ])
      ]
      ++ map (name: bind "Hold ${name}" (button name) [ ]) [
        "North"
        "West"
        "LeftBumper"
        "RightBumper"
        "Start"
        "Select"
        "Guide"
        "LeftStick"
        "RightStick"
        "LeftPaddle1"
        "RightPaddle1"
      ];
    }
    {
      id = "lock";
      name = "Lock";
      description = "Unlocks the screen with any button, and keeps the sticks and the triggers from the game";
      selectable = false;
      mapping = [
        (bind "Hold the left stick" { gamepad.axis.name = "LeftStick"; } [ ])
        (bind "Hold the right stick" { gamepad.axis.name = "RightStick"; } [ ])
        (bind "Hold the left trigger" (trigger "LeftTrigger") [ ])
        (bind "Hold the right trigger" (trigger "RightTrigger") [ ])
      ]
      ++ map (name: bind "Unlock with ${name}" (button name) [ (key "KeyEnter") ]) [
        "DPadUp"
        "DPadDown"
        "DPadLeft"
        "DPadRight"
        "South"
        "East"
        "North"
        "West"
        "LeftBumper"
        "RightBumper"
        "Start"
        "Select"
        "Guide"
        "LeftStick"
        "RightStick"
        "LeftPaddle1"
        "RightPaddle1"
      ];
    }
  ];

  yaml = pkgs.formats.yaml { };
  profileFile =
    profile:
    yaml.generate "${profile.id}.yaml" (
      {
        version = 1;
        kind = "DeviceProfile";
        inherit (profile) name description mapping;
      }
      // lib.optionalAttrs (profile ? target_devices) { inherit (profile) target_devices; }
    );
  index = pkgs.writeText "index.json" (
    builtins.toJSON (
      map (profile: {
        inherit (profile) id name description;
        selectable = profile.selectable or true;
      }) profiles
    )
  );

  directory =
    pkgs.runCommand "inputplumber-profiles" { nativeBuildInputs = [ pkgs.check-jsonschema ]; }
      ''
        mkdir "$out"
        ${lib.concatMapStrings (profile: ''
          cp ${profileFile profile} "$out/${profile.id}.yaml"
        '') profiles}
        check-jsonschema \
          --schemafile ${config.services.inputplumber.package}/share/inputplumber/schema/device_profile_v1.json \
          "$out"/*.yaml
        cp ${index} "$out/index.json"
      '';
in
{
  assertions = [
    {
      assertion = lib.allUnique (map (profile: profile.id) profiles);
      message = "input profile ids must be unique";
    }
    {
      assertion = lib.any (profile: profile.selectable or true) profiles;
      message = "at least one input profile must be selectable";
    }
  ];

  environment.etc."inputplumber/profiles.d".source = directory;

  services.udev.packages = [ config.services.inputplumber.package ];

  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if ((action.id == "org.shadowblip.Input.CompositeDevice.LoadProfilePath" ||
           action.id == "org.shadowblip.Input.CompositeDevice.SendButtonChord" ||
           action.id == "org.shadowblip.InputPlumber.SetLowLatency") &&
          subject.user == "${owner.username}") {
        return polkit.Result.YES;
      }
    });
  '';
}
