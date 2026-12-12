{config, ...}: {
  security.nix-secrets.secrets."server/freedns-password" = {};
  services.ddclient = {
    enable = true;
    interval = "1min";
    protocol = "freedns";
    server = "freedns.afraid.org";
    username = "greyxp1";
    domains = ["greyxp1.root.sx"];
    usev6 = "";
    # ddclient trusts its cache, so an update that reached FreeDNS but lost its reply is never repeated without this.
    extraConfig = "max-interval=10m";
    passwordFile = config.security.nix-secrets.secrets."server/freedns-password".path;
  };

  systemd.services.ddclient = {
    after = ["network-online.target" "preservation.target"];
    wants = ["network-online.target"];
    requires = ["preservation.target"];
    unitConfig.ConditionPathExists = config.services.ddclient.passwordFile;
  };
}
