{
  config,
  importTree,
  lib,
  pkgs,
  ...
}: let
  secrets = config.security.nix-secrets.secrets;
  tailscaleState = "/var/lib/tailscale/tailscaled.state";
in {
  hardware.cpu.amd.updateMicrocode = true;
  powerManagement.cpuFreqGovernor = "performance";
  boot = {
    kernelModules = ["kvm-amd" "ntsync"];
    kernelParams = [
      "amd_pstate=active" # AMD CPU freq scaling driver
      "8250.nr_uarts=0" # suppress legacy COM port probes
    ];

    initrd = {
      systemd.network.wait-online.enable = false;
      availableKernelModules = ["nvme"];
    };
    # The firmware adds its own entry for the removable path, so installer entries would only duplicate it.
    loader.efi.canTouchEfiVariables = lib.mkForce false;

    kernel.sysctl = {
      # 252 = loglevel (4) + state/backtrace dumps (8) + sync (16) + remount-ro (32) + signal (64) + reboot (128).
      "kernel.sysrq" = 252;
      "kernel.softlockup_panic" = 1;
      "kernel.hardlockup_panic" = 1;
      "kernel.panic" = 10;
      # Raise console loglevel to 4 so KERN_ERR messages (e.g. NVIDIA Xid) reach netconsole.
      "kernel.printk" = "4 4 1 4";
    };
  };

  systemd.services.netconsole = {
    description = "Stream kernel logs to server over netconsole";
    after = ["network-online.target"];
    wants = ["network-online.target"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.kmod}/bin/modprobe netconsole netconsole=6665@/enp6s0,6666@192.168.1.2/a8:5e:45:69:65:68";
      ExecStop = "${pkgs.kmod}/bin/modprobe -r netconsole";
    };
  };

  services.lintel.recording = {
    # Dynamic portal streams can initially negotiate a smaller size.
    resolution = "2560x1440";
    codec = "hevc";
    extraArgs = ["-bm" "qp" "-pixfmt" "yuv444" "-ffmpeg-video-opts" "qp=10" "-ffmpeg-opts" "movflags=faststart"];
    replay = {
      quality = "18000";
      resolution = "2560x1440";
    };
  };

  services.scx-loader = {
    enable = true;
    config.default_sched = "scx_cosmos";
  };

  security.nix-secrets.secrets."desktop/tailscale-state" = {};

  services.tailscale = {
    useRoutingFeatures = "server";
    extraSetFlags = ["--advertise-exit-node=true"];
  };

  # The first login works without secrets. Seed client state when it becomes available.
  systemd.tmpfiles.rules = [
    "C- ${tailscaleState} 0600 root root - ${secrets."desktop/tailscale-state".path}"
  ];
  systemd.services.tailscaled.unitConfig.ConditionPathExists = tailscaleState;

  imports = [
    (importTree ../../core)
    (importTree ../../graphical)
    ./_modules/sshfs.nix
    ./_modules/at2005usb.nix
    ./_modules/whisrs.nix
    ./_modules/gaming.nix
    ./_modules/rocket-league.nix
    ./_modules/kovaaks.nix
    ./_modules/sober.nix
    ./_modules/nvidia.nix
    ./_modules/virt.nix
    ./_modules/fortnite.nix
  ];
}
