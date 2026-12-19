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
  mounts = {
    immich-server = [cfg.mediaLocation];
    immich-machine-learning = ["/var/cache/immich"];
    postgresql = ["/var/lib/postgresql"];
    restic-backups-immich = [cfg.mediaLocation "/var/cache/restic-backups-immich"];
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
    paths = map (dir: "${cfg.mediaLocation}/${dir}") ["library" "upload" "profile" "backups"];
    # Runs after Immich's database dump at 2:00.
    timerConfig = {
      OnCalendar = "04:00";
      Persistent = true;
    };
    pruneOpts = ["--keep-daily 7" "--keep-weekly 5" "--keep-monthly 12"];
    checkOpts = ["--with-cache" "--read-data-subset=500M"];
  };

  preservation.preserveAt."/persistent".directories = [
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
