{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  source = inputs.lintel;
  shell = lib.getExe config.services.lintel.package;
  clipboard = lib.getExe pkgs.cliphist;
  wlPaste = lib.getExe' pkgs.wl-clipboard "wl-paste";
  systemctl = lib.getExe' pkgs.systemd "systemctl";
  niri = lib.getExe config.programs.niri.package;
  wallpaper = ./_assets/wallpaper.jpg;
  hasSecrets = config.security.nix-secrets.enable;
  graphical = {
    after = ["graphical-session.target"];
    partOf = ["graphical-session.target"];
    wantedBy = ["graphical-session.target"];
  };
  clipboardHistory = type:
    graphical
    // {
      description = "Clipboard history for ${type}";
      serviceConfig = {
        ExecStart = "${wlPaste} --type ${type} --watch ${clipboard} store";
        Restart = "on-failure";
        Slice = "lintel.slice";
      };
    };
  lockAndSuspend = pkgs.writeShellScript "desktop-lock-and-suspend" ''
    ${systemctl} --user start lock.target && exec ${systemctl} suspend
  '';
  powerIcon = path:
    pkgs.runCommandLocal "${baseNameOf path}.svg" {} ''
      sed -E 's/fill="#[[:xdigit:]]{3,8}"/fill="#cdd6f4"/g' \
        ${pkgs.adwaita-icon-theme}/share/icons/Adwaita/symbolic/${path}-symbolic.svg > "$out"
    '';
  sessionAction = action: desktopName: icon: exec:
    pkgs.makeDesktopItem {
      name = "desktop-session-${action}";
      genericName = "Session";
      inherit desktopName exec;
      icon = toString (powerIcon icon);
    };
in {
  imports = [(source + "/nix/module.nix")];

  services.lintel = {
    enable = true;
    package = pkgs.callPackage (source + "/nix/shell.nix") {};
    recording = {
      enable = lib.mkDefault true;
      extraArgs = lib.mkDefault ["-bm" "qp" "-ffmpeg-video-opts" "qp=10" "-ffmpeg-opts" "movflags=faststart"];
      replay = {
        enable = lib.mkDefault true;
        extraArgs = lib.mkDefault ["-ffmpeg-opts" "movflags=faststart"];
      };
    };
    mail = "greyxp999@gmail.com";
    mailPasswordFile = lib.mkIf hasSecrets config.security.nix-secrets.secrets."lintel/mail-password".path;
  };

  security.nix-secrets.secrets = lib.mkIf hasSecrets {
    "lintel/mail-password" = {
      owner = "grey";
      group = "users";
    };
    "lintel/rbw-pin" = {
      owner = "grey";
      group = "users";
    };
  };

  environment.systemPackages =
    [
      pkgs.cliphist
      pkgs.rbw
      pkgs.wtype
      (sessionAction "lock" "Lock" "status/system-lock-screen" "${systemctl} --user start lock.target")
      (sessionAction "suspend" "Lock and suspend" "status/weather-clear-night" "${lockAndSuspend}")
      (sessionAction "logout" "Log out" "actions/system-log-out" "${niri} msg action quit")
      (sessionAction "reboot" "Reboot" "actions/system-reboot" "${systemctl} reboot")
      (sessionAction "shutdown" "Shut down" "actions/system-shutdown" "${systemctl} poweroff")
    ]
    ++ lib.optional config.programs.yazi.enable (pkgs.linkFarm "yazi-icon" {
      "share/icons/hicolor/scalable/apps/yazi.png" = "${config.programs.yazi.package}/share/pixmaps/yazi.png";
    });
  systemd.tmpfiles.rules =
    [
      "d /home/grey/.config/rbw 0700 grey users -"
      "L+ /home/grey/.config/rbw/config.json - - - - ${pkgs.writeText "rbw-config.json" (builtins.toJSON {
        base_url = "https://greyxp1.root.sx/vault";
        email = "greyxp999@gmail.com";
        pinentry = "lintel-pinentry";
        sync_interval = 300;
      })}"
    ]
    ++ lib.optionals hasSecrets [
      "d /home/grey/.local/share/lintel 0700 grey users -"
      "L+ /home/grey/.local/share/lintel/rbw-pin - - - - ${config.security.nix-secrets.secrets."lintel/rbw-pin".path}"
    ];

  programs.niri.settings = {
    layer-rules = [
      {
        matches = [{namespace = "^desktop-notification$";}];
        block-out-from = {
          target = "screencast";
          kind = "hide";
        };
      }
      {
        matches = [{namespace = "^(top-bar|desktop-notification|lintel-picker)$";}];
        background-effect = {
          blur = true;
          xray = false;
        };
      }
    ];
    binds =
      {
        "Mod+C".action.spawn = [shell "toggle-bar"];
        "Mod+P".action.spawn = [shell "picker" "passwords"];
        "Mod+V".action.spawn = [shell "picker" "clipboard"];
        XF86AudioRaiseVolume.action.spawn = lib.mkForce [shell "volume" "up"];
        XF86AudioLowerVolume.action.spawn = lib.mkForce [shell "volume" "down"];
        XF86AudioMute.action.spawn = [(lib.getExe pkgs.playerctl) "play-pause"];
        "Alt+Space".action.spawn = lib.mkForce [shell "picker" "apps"];
        "Mod+Shift+Escape".action.spawn = lib.mkForce [shell "picker" "apps" "--search" "Session"];
      }
      // lib.optionalAttrs config.services.lintel.recording.enable {
        "Mod+Shift+Print".action.spawn = lib.mkDefault [shell "record" "toggle"];
      }
      // lib.optionalAttrs config.services.lintel.recording.replay.enable {
        "Mod+Print".action.spawn = lib.mkDefault [shell "record" "replay"];
      };
  };

  services.systemd-lock-handler.enable = true;
  security.pam.services.swaylock = {};
  systemd.user.slices.lintel.description = "Lintel services";
  systemd.user.services = {
    clipboard-history-text = clipboardHistory "text";
    clipboard-history-image = clipboardHistory "image";

    desktop-polkit =
      graphical
      // {
        description = "Desktop polkit authentication agent";
        serviceConfig = {
          ExecStart = "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
          Restart = "on-failure";
          Slice = "lintel.slice";
        };
      };

    swaylock = {
      description = "Lock the Wayland session";
      before = ["lock.target" "sleep.target"];
      partOf = ["graphical-session.target" "lock.target"];
      wantedBy = ["graphical-session.target" "lock.target" "sleep.target"];
      onSuccess = ["unlock.target"];
      requisite = ["graphical-session.target"];
      after = ["graphical-session.target"];
      serviceConfig = {
        Type = "forking";
        ExecStart = "${lib.getExe pkgs.swaylock} --daemonize --image ${wallpaper} --color 1e1e2e";
        Restart = "on-failure";
        Slice = "lintel.slice";
      };
    };

    desktop-unlock-portals = {
      description = "Restore desktop portals after unlocking";
      wantedBy = ["unlock.target"];
      wants = ["xdg-desktop-portal.service" "niri-screenshare.service"];
      serviceConfig.Type = "oneshot";
      script = "true";
    };

    lintel = {
      environment.LINTEL_LOGIN_BROWSER = lib.getExe config.programs.helium.package;
      environment.TERMINAL = config.environment.sessionVariables.TERMINAL;
      environment.LINTEL_OPACITY = toString config.programs.monstar.settings.background-opacity;
      serviceConfig.Slice = "lintel.slice";
    };
  };
}
