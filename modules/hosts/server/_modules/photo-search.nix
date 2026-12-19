{
  config,
  lib,
  pkgs,
  ...
}: let
  secrets = config.security.nix-secrets;
  # Holds the Google Drive OAuth token, so it is stored by hand after signing in and
  # the backup stays inactive until then.
  rclone = "server/restic-rclone";
  phone = "/home/grey/Sync/Phone";
  stateDir = "/var/lib/photo-search";
  port = 2283;
  python = pkgs.python3.withPackages (ps: [
    ps.numpy
    ps.onnxruntime
    ps.pillow
    ps.pillow-heif
    ps.rapidocr-onnxruntime
    ps.tokenizers
    ps.watchdog
  ]);
  mounts = {
    photo-search = [phone stateDir];
    restic-backups-immich = [phone stateDir "/var/cache/restic-backups-immich"];
    syncthing = [phone];
  };
in {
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
    paths = [phone "${stateDir}/index.db"];
    timerConfig = {
      OnCalendar = "04:00";
      Persistent = true;
    };
    pruneOpts = ["--keep-daily 7" "--keep-weekly 5" "--keep-monthly 12"];
    checkOpts = ["--with-cache" "--read-data-subset=500M"];
  };

  services.syncthing.settings.folders.phone = {
    path = phone;
    devices = ["pixel-9"];
    type = "receiveonly";
    # Keep files deleted or moved on the phone recoverable in .stversions for a month.
    versioning = {
      type = "trashcan";
      params.cleanoutDays = "30";
    };
  };

  preservation.preserveAt."/persistent".directories = [
    {
      directory = stateDir;
      user = "grey";
      group = "users";
      mode = "0700";
    }
    {
      directory = "/var/cache/restic-backups-immich";
      mode = "0700";
    }
  ];

  systemd.tmpfiles.rules = ["d ${phone} 0750 grey users -"];

  systemd.services = lib.mkMerge [
    (lib.mapAttrs (_: paths: {
        requires = ["preservation.target"];
        after = ["preservation.target"];
        unitConfig.RequiresMountsFor = paths;
      })
      mounts)
    {
      photo-search = {
        description = "CLIP and OCR photo search service for Veil";
        wantedBy = ["multi-user.target"];
        after = ["local-fs.target"];
        path = [pkgs.ffmpeg-headless];
        serviceConfig = {
          User = "grey";
          Group = "users";
          ExecStart = "${python}/bin/python3 ${./photo-search.py} --media-dir ${phone} --state-dir ${stateDir} --model-dir ${stateDir}/models/ViT-B-32__openai --api-key-file ${stateDir}/api-key --port ${toString port} --threads 2";
          Restart = "on-failure";
          RestartSec = 5;
          Nice = 10;
          IOSchedulingClass = "idle";
        };
      };
      restic-backups-immich.unitConfig.ConditionPathExists = secrets.secrets.${rclone}.path;
      photo-search-access = {
        description = "Photo search HTTPS access over Tailscale";
        wantedBy = ["multi-user.target"];
        requires = ["tailscaled.service"];
        wants = ["network-online.target" "photo-search.service"];
        after = ["tailscaled.service" "network-online.target" "photo-search.service"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          Restart = "on-failure";
          RestartSec = 5;
          ExecStart = "${pkgs.tailscale}/bin/tailscale serve --bg --https=${toString port} http://localhost:${toString port}";
          ExecStop = "${pkgs.tailscale}/bin/tailscale serve --https=${toString port} off";
        };
      };
    }
  ];
}
