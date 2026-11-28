{config, lib, pkgs, ...}: {
  security.nix-secrets.secrets."server/vaultwarden-smtp" = {
    owner = "vaultwarden";
    group = "vaultwarden";
  };

  services.vaultwarden = {
    enable = true;
    backupDir = "/var/backup/vaultwarden";
    environmentFile = config.security.nix-secrets.secrets."server/vaultwarden-smtp".path;
    config = {
      DOMAIN = "https://greyxp1.root.sx/vault";
      ROCKET_ADDRESS = "127.0.0.1";
      ROCKET_PORT = 8222;
      SIGNUPS_ALLOWED = false;
      SMTP_HOST = "smtp.gmail.com";
      SMTP_PORT = 465;
      SMTP_SECURITY = "force_tls";
      SMTP_FROM = "greyxp999@gmail.com";
      SMTP_USERNAME = "greyxp999@gmail.com";
    };
  };

  services.caddy.virtualHosts."greyxp1.root.sx".extraConfig = ''
    redir /vault /vault/ permanent
    handle /vault/* {
      respond /vault/admin* 404
      reverse_proxy 127.0.0.1:8222
    }
  '';

  preservation.preserveAt."/persistent".directories = map (directory: {
    inherit directory;
    user = "vaultwarden";
    group = "vaultwarden";
    mode = "0700";
  }) ["/var/lib/vaultwarden" "/var/backup/vaultwarden"];

  systemd.tmpfiles.rules = [
    "d /var/backup/vaultwarden/.stfolder 0700 vaultwarden vaultwarden -"
    "A+ /var/backup/vaultwarden - - - - u:grey:r-X,d:u:grey:r-X"
  ];

  systemd.services = {
    vaultwarden = {
      requires = ["preservation.target"];
      after = ["preservation.target"];
      unitConfig.RequiresMountsFor = ["/var/lib/vaultwarden"];
    };
    backup-vaultwarden = {
      requires = ["preservation.target"];
      after = ["preservation.target"];
      unitConfig.RequiresMountsFor = ["/var/lib/vaultwarden" "/var/backup/vaultwarden"];
      serviceConfig.ExecStart = lib.mkForce (pkgs.writeShellScript "backup-vaultwarden" ''
        set -e
        if [[ -f "$DATA_FOLDER/db.sqlite3" ]]; then
          ${pkgs.sqlite}/bin/sqlite3 "$DATA_FOLDER/db.sqlite3" ".backup '$BACKUP_FOLDER/db.sqlite3'"
        fi
        shopt -s nullglob extglob
        files=("$DATA_FOLDER"/!(db.*))
        if (( ''${#files[@]} )); then
          cp -r "''${files[@]}" "$BACKUP_FOLDER/"
        fi
        ${pkgs.acl}/bin/setfacl -R -m u:grey:rX,d:u:grey:rX "$BACKUP_FOLDER"
      '');
    };
  };
}
