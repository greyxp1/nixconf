{
  config,
  lib,
  pkgs,
  ...
}: let
  clipboard = lib.getExe pkgs.cliphist;
  wlPaste = lib.getExe' pkgs.wl-clipboard "wl-paste";
  wpctl = lib.getExe' pkgs.wireplumber "wpctl";
  systemctl = lib.getExe' pkgs.systemd "systemctl";
  niri = lib.getExe config.programs.niri.package;
  wallpaper = ../_assets/wallpaper.jpg;
  audio = "default_output|default_input";
  storedRbwPin = config.security.nix-secrets.enable && builtins.pathExists ../../../secrets/rbw-pin.enc;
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
  imports = [../../_custom-modules/gpu-screen-recorder.nix];

  security.nix-secrets.secrets."rbw-pin" = lib.mkIf storedRbwPin {
    owner = "grey";
    group = "users";
  };

  environment.systemPackages = [
    pkgs.cliphist
    pkgs.rbw
    pkgs.wtype
    (sessionAction "lock" "Lock" "status/system-lock-screen" "${systemctl} --user start lock.target")
    (sessionAction "suspend" "Lock and suspend" "status/weather-clear-night" "${lockAndSuspend}")
    (sessionAction "logout" "Log out" "actions/system-log-out" "${niri} msg action quit")
    (sessionAction "reboot" "Reboot" "actions/system-reboot" "${systemctl} reboot")
    (sessionAction "shutdown" "Shut down" "actions/system-shutdown" "${systemctl} poweroff")
  ] ++ lib.optional config.programs.yazi.enable (pkgs.linkFarm "yazi-icon" {
    "share/icons/hicolor/scalable/apps/yazi.png" = "${config.programs.yazi.package}/share/pixmaps/yazi.png";
  });
  systemd.tmpfiles.rules = [
    "d /home/grey/.config/rbw 0700 grey users -"
    "L+ /home/grey/.config/rbw/config.json - - - - ${pkgs.writeText "rbw-config.json" (builtins.toJSON {
      base_url = "https://greyxp1.root.sx/vault";
      email = "greyxp999@gmail.com";
      pinentry = "lintel-pinentry";
      sync_interval = 300;
    })}"
  ] ++ lib.optionals storedRbwPin [
    "d /home/grey/.local/share/lintel 0700 grey users -"
    "L /home/grey/.local/share/lintel/rbw-pin - - - - ${config.security.nix-secrets.secrets."rbw-pin".path}"
  ];
  programs.niri.settings.binds = {
    "Mod+P".action.spawn = [(lib.getExe config.services.lintel.package) "picker" "passwords"];
    "Mod+V".action.spawn = [(lib.getExe config.services.lintel.package) "picker" "clipboard"];
    XF86AudioRaiseVolume = {
      repeat = true;
      action.spawn = [wpctl "set-volume" "-l" "1" "@DEFAULT_AUDIO_SINK@" "5%+"];
    };
    XF86AudioLowerVolume = {
      repeat = true;
      action.spawn = [wpctl "set-volume" "@DEFAULT_AUDIO_SINK@" "5%-"];
    };
    XF86AudioMute.action.spawn = [(lib.getExe pkgs.playerctl) "play-pause"];
    "Mod+Shift+Print".action.spawn-sh = lib.mkDefault config.programs.gpu-screen-recorder.recording.toggleCommand;
  } // lib.optionalAttrs config.programs.gpu-screen-recorder.replay.enable {
    "Mod+Print".action.spawn = lib.mkDefault [
      "systemctl"
      "--user"
      "kill"
      "--kill-whom=main"
      "--signal=USR1"
      "gpu-screen-recorder.service"
    ];
  };

  programs.gpu-screen-recorder = {
    replay = {
      enable = lib.mkDefault true;
      settings = {
        CODEC = lib.mkDefault "av1";
        REPLAYDURATION = lib.mkDefault "120";
        AUDIO_DEVICE = lib.mkDefault audio;
        OUTPUTDIR = lib.mkDefault "%h/Videos";
      };
    };
    recording = {
      enable = lib.mkDefault true;
      extraArgs = lib.mkDefault ["-a" audio "-bm" "qp" "-ffmpeg-video-opts" "qp=10"];
    };
  };

  services.systemd-lock-handler.enable = true;
  security.pam.services.swaylock = {};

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
        };
      };

    swaylock = {
      description = "Lock the Wayland session";
      before = ["lock.target" "sleep.target"];
      partOf = ["graphical-session.target" "lock.target"];
      wantedBy = ["lock.target" "sleep.target"];
      onSuccess = ["unlock.target"];
      requisite = ["graphical-session.target"];
      after = ["graphical-session.target"];
      serviceConfig = {
        Type = "forking";
        ExecStart = "${lib.getExe pkgs.swaylock} --daemonize --image ${wallpaper} --color 1e1e2e";
        Restart = "on-failure";
      };
    };

    desktop-unlock-portals = {
      description = "Restore desktop portals after unlocking";
      wantedBy = ["unlock.target"];
      wants = ["xdg-desktop-portal.service" "niri-screenshare.service"];
      serviceConfig.Type = "oneshot";
      script = "true";
    };
  };
}
