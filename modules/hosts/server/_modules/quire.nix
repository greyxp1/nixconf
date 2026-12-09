{
  config,
  inputs,
  ...
}: let
  booksDir = "/home/grey/Sync/Books/Server";
in {
  imports = [inputs.quire.nixosModules.quire-server];

  services.quire-server = {
    enable = true;
    user = "grey";
    group = "users";
    inherit booksDir;
  };

  environment.systemPackages = [config.services.quire-server.package];

  preservation.preserveAt."/persistent".directories = [
    {
      directory = "/var/lib/quire";
      user = "grey";
      group = "users";
      mode = "0700";
    }
  ];

  systemd.tmpfiles.rules = ["d ${booksDir} 0750 grey users -"];

  systemd.services.quire-server = {
    requires = ["preservation.target"];
    after = ["preservation.target"];
    unitConfig.RequiresMountsFor = ["/var/lib/quire" booksDir];
  };

  services.caddy.virtualHosts."greyxp1.root.sx".extraConfig = ''
    handle_path /quire/* {
      reverse_proxy 127.0.0.1:8080
    }
  '';
}
