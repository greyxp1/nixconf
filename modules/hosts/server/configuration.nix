{
  importTree,
  pkgs,
  ...
}: {
  boot.initrd.availableKernelModules = ["ahci" "xhci_pci" "usb_storage" "sd_mod"];
  users.users.grey.homeMode = "0710";
  systemd.tmpfiles.rules = ["a+ /home/grey - - - - u:jellyfin:--x,m::--x"];
  # Exposes OpenSSH's sftp-server at a stable path for the desktop's sshfs mount.
  environment.pathsToLink = ["/libexec"];

  # The hardware watchdog reboots the server if it freezes.
  systemd.settings.Manager.RuntimeWatchdogSec = "30s";

  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -i eno1 -s 192.168.1.3 -p udp --dport 6666 -j nixos-fw-accept
  '';
  networking.firewall.extraStopCommands = ''
    iptables -D nixos-fw -i eno1 -s 192.168.1.3 -p udp --dport 6666 -j nixos-fw-accept || true
  '';
  systemd.services.netconsole-receiver = {
    description = "Record desktop netconsole kernel logs to journal";
    after = ["network.target"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      DynamicUser = true;
      CapabilityBoundingSet = "";
      RestrictAddressFamilies = ["AF_INET"];
      IPAddressDeny = "any";
      IPAddressAllow = ["192.168.1.3"];
      LogRateLimitIntervalSec = "10s";
      LogRateLimitBurst = 500;
      ExecStart = "${pkgs.socat}/bin/socat -u UDP4-RECV:6666 STDOUT";
      Restart = "always";
      RestartSec = "5s";
    };
  };

  hardware = {
    cpu.intel.updateMicrocode = true;
    graphics.enable = true;
  };

  services.tailscale = {
    useRoutingFeatures = "server";
    extraSetFlags = ["--advertise-exit-node=true" "--accept-dns=true"];
  };

  imports = [
    (importTree ../../core)
    ./_modules/jellyfin.nix
    ./_modules/adguardhome.nix
    ./_modules/docker/docker.nix
    ./_modules/freedns.nix
    ./_modules/website.nix
    ./_modules/derper.nix
    ./_modules/cliproxyapi.nix
    ./_modules/quire.nix
    ./_modules/phone-backup.nix
    ./_modules/jukebox.nix
  ];
}
