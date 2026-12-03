{
  lib,
  nixos,
  pkgs,
  ...
}: let
  sunshine = nixos.services.sunshine.package;
  display = import ../../../graphical/_sunshine-display.nix {inherit pkgs;};
  prepCommands = builtins.toJSON [
    {
      do = "${lib.getExe display} start";
      undo = "${lib.getExe display} restore";
    }
  ];
in {
  environment.etc."modules-load.d/uinput.conf".text = "uinput\nuhid\n";
  environment.etc."udev/rules.d/85-sunshine-input.rules".text = ''
    KERNEL=="uinput", SUBSYSTEM=="misc", MODE="0660", GROUP="input", TAG+="seat", TAG+="uaccess", OPTIONS+="static_node=uinput"
    KERNEL=="uhid", SUBSYSTEM=="misc", MODE="0660", GROUP="input", TAG+="seat", TAG+="uaccess", OPTIONS+="static_node=uhid"
  '';
  imports = [
    (import ./_session-service.nix "app-dev.lizardbyte.app.Sunshine" {
      ExecStart = lib.escapeShellArgs [
        "${sunshine}/bin/sunshine"
        "hevc_mode=1"
        "csrf_allowed_origins=https://alma.tail1785c.ts.net:47990"
        "vaapi_quality=balanced"
        "qp=20"
        "global_prep_cmd=${prepCommands}"
      ];
      ExecStopPost = "-${lib.getExe display} restore";
    })
  ];
  environment.systemPackages = [sunshine];
}
