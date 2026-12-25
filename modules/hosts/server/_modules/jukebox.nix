{
  config,
  inputs,
  ...
}: {
  imports = [inputs.jukebox.nixosModules.default];

  security.nix-secrets.secrets."server/jukebox-token" = {};

  services.jukebox = {
    enable = true;
    tokenFile = config.security.nix-secrets.secrets."server/jukebox-token".path;
    url = "https://greyxp1.root.sx/jukebox";
  };

  preservation.preserveAt."/persistent".directories = [
    {
      directory = "/var/lib/jukebox";
      user = "jukebox";
      group = "jukebox";
      mode = "0700";
    }
  ];

  systemd.services.jukebox = {
    requires = ["preservation.target"];
    after = ["preservation.target"];
  };

  services.caddy.virtualHosts."greyxp1.root.sx".extraConfig = ''
    handle_path /jukebox/* {
      reverse_proxy ${config.services.jukebox.listenAddress}
    }
  '';
}
