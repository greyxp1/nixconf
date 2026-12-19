{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.immich;
  secrets = config.security.nix-secrets;
  # Holds the Google Drive OAuth token, so it is stored by hand after signing in and
  # the backup stays inactive until then.
  rclone = "server/restic-rclone";
  # The ld user's external library, kept out of the main timeline. Syncthing receives the
  # phone's ld folder into phone/ and keeps files after the phone deletes them, while
  # takeout/ holds older ones only Google Takeout had.
  ld = "/var/lib/ld";
  mounts = {
    immich-server = [cfg.mediaLocation ld];
    immich-machine-learning = ["/var/cache/immich"];
    postgresql = ["/var/lib/postgresql"];
    restic-backups-immich = [cfg.mediaLocation ld "/var/cache/restic-backups-immich"];
    syncthing = [ld];
  };
in {
  services.immich.enable = true;

  # Only restic's encrypted repository leaves the server.
  security.nix-secrets.secrets = {
    "server/restic-password".generator.alphanumeric.length = 64;
    ${rclone}.enable = builtins.pathExists (secrets.storage + "/${rclone}.enc");
  };

  services.restic.backups.immich = {
    repository = "rclone:gdrive:immich";
    passwordFile = secrets.secrets."server/restic-password".path;
    rcloneConfigFile = secrets.secrets.${rclone}.path;
    initialize = true;
    # Thumbnails and encoded videos are regenerated from these.
    paths = map (dir: "${cfg.mediaLocation}/${dir}") ["library" "upload" "profile" "backups"] ++ [ld];
    # Runs after Immich's database dump at 2:00.
    timerConfig = {
      OnCalendar = "04:00";
      Persistent = true;
    };
    pruneOpts = ["--keep-daily 7" "--keep-weekly 5" "--keep-monthly 12"];
    checkOpts = ["--with-cache" "--read-data-subset=500M"];
  };

  services.syncthing.settings.folders.ld = {
    path = "${ld}/phone";
    devices = ["pixel-9"];
    type = "receiveonly";
    ignoreDelete = true;
  };

  systemd.tmpfiles.settings.ld = {
    "${ld}/phone".d = {
      user = "grey";
      group = "users";
    };
    "${ld}/takeout".d = {
      user = "grey";
      group = "users";
    };
    # Recursive, so Immich also reads files that predate the default ACL.
    ${ld}."A+".argument = "u:${cfg.user}:r-X,d:u:${cfg.user}:r-X";
  };

  preservation.preserveAt."/persistent".directories = [
    {
      directory = ld;
      user = "grey";
      group = "users";
      mode = "0750";
    }
    {
      directory = cfg.mediaLocation;
      user = cfg.user;
      group = cfg.group;
      mode = "0700";
    }
    {
      directory = "/var/cache/immich";
      user = cfg.user;
      group = cfg.group;
    }
    {
      directory = "/var/lib/postgresql";
      user = "postgres";
      group = "postgres";
      mode = "0750";
    }
    {
      directory = "/var/cache/restic-backups-immich";
      mode = "0700";
    }
  ];

  systemd.services = lib.mkMerge [
    (lib.mapAttrs (_: paths: {
        requires = ["preservation.target"];
        after = ["preservation.target"];
        unitConfig.RequiresMountsFor = paths;
      })
      mounts)
    {
      restic-backups-immich.unitConfig.ConditionPathExists = secrets.secrets.${rclone}.path;
      immich-access = {
        description = "Immich HTTPS access over Tailscale";
        wantedBy = ["multi-user.target"];
        requires = ["tailscaled.service"];
        wants = ["network-online.target" "immich-server.service"];
        after = ["tailscaled.service" "network-online.target" "immich-server.service"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          Restart = "on-failure";
          RestartSec = 5;
          ExecStart = "${pkgs.tailscale}/bin/tailscale serve --bg --https=${toString cfg.port} http://localhost:${toString cfg.port}";
          ExecStop = "${pkgs.tailscale}/bin/tailscale serve --https=${toString cfg.port} off";
        };
      };
    }
  ];
}
