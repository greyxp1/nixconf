{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  source = inputs.lintel;
  shell = lib.getExe config.services.lintel.package;
  storedMailPassword = config.security.nix-secrets.enable && builtins.pathExists ../../../secrets/mail-password.enc;
in {
  imports = [(source + "/nix/module.nix")];

  config = lib.mkMerge [
    {services.lintel.enable = lib.mkDefault true;}
    (lib.mkIf config.services.lintel.enable {
    security.nix-secrets.secrets."mail-password" = lib.mkIf storedMailPassword {
      owner = "grey";
      group = "users";
    };
    services.lintel.package = pkgs.callPackage (source + "/nix/shell.nix") {};
    services.lintel.mail = "greyxp999@gmail.com";
    services.lintel.mailPasswordFile = lib.mkIf storedMailPassword config.security.nix-secrets.secrets."mail-password".path;

    programs.niri.settings = {
      layer-rules = [
        {
          matches = [{namespace = "^(top-bar|desktop-notification)$";}];
          background-effect = {
            blur = true;
            xray = false;
          };
        }
        {
          matches = [{namespace = "^lintel-picker$";}];
          background-effect = {
            blur = true;
            xray = false;
          };
        }
      ];
      binds = {
        "Mod+C".action.spawn = [shell "toggle-audio"];
        XF86AudioRaiseVolume.action.spawn = lib.mkForce [shell "volume" "up"];
        XF86AudioLowerVolume.action.spawn = lib.mkForce [shell "volume" "down"];
        "Alt+Space".action.spawn = lib.mkForce [shell "picker" "apps"];
        "Mod+Shift+Escape".action.spawn = lib.mkForce [shell "picker" "apps" "--search" "Session"];
      };
    };

    systemd.user.slices.lintel.description = "Lintel services";
    systemd.user.services =
      lib.genAttrs [
        "desktop-polkit"
        "clipboard-history-text"
        "clipboard-history-image"
        "swaylock"
      ] (_: {serviceConfig.Slice = "lintel.slice";})
      // {
        lintel = {
          environment.LINTEL_LOGIN_BROWSER = lib.getExe config.programs.helium.package;
          environment.TERMINAL = config.environment.sessionVariables.TERMINAL;
          environment.LINTEL_OPACITY = toString config.programs.monstar.settings.background-opacity;
          serviceConfig.Slice = "lintel.slice";
        };
      };
    })
  ];
}
