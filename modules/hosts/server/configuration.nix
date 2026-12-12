{importTree, ...}: {
  boot.initrd.availableKernelModules = ["ahci" "xhci_pci" "usb_storage" "sd_mod"];
  users.users.grey.homeMode = "0710";
  systemd.tmpfiles.rules = ["a+ /home/grey - - - - u:jellyfin:--x,m::--x"];
  # Exposes OpenSSH's sftp-server at a stable path for the desktop's sshfs mount.
  environment.pathsToLink = ["/libexec"];

  # The hardware watchdog reboots the server if it freezes.
  systemd.settings.Manager.RuntimeWatchdogSec = "30s";

  hardware = {
    cpu.intel.updateMicrocode = true;
    graphics.enable = true;
  };

  services.tailscale = {
    useRoutingFeatures = "server";
    extraSetFlags = ["--advertise-exit-node=true"];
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
    ./_modules/vaultwarden.nix
    ./_modules/quire.nix
    # Drop with alma/laptop:
    ./_modules/harmonia.nix
  ];
}
