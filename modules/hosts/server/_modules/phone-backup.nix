{
  config,
  lib,
  ...
}: let
  secrets = config.security.nix-secrets;
  # Holds the Google Drive OAuth token, so it is stored by hand after signing in and
  # the backup stays inactive until then.
  rclone = "server/restic-rclone";
  phone = "/home/grey/Sync/Phone";
  mounts = {
    restic-backups-immich = [phone "/var/cache/restic-backups-immich"];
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
    paths = [phone];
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
    {restic-backups-immich.unitConfig.ConditionPathExists = secrets.secrets.${rclone}.path;}
  ];
}
