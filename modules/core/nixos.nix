{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  daemonResources = {
    Slice = "nixbuild.slice";
    Nice = 19;
    OOMScoreAdjust = 500;
  };
in {
  imports = [inputs.iets.nixosModules.default];

  iets.classic.enable = true;

  nixpkgs.config.allowUnfree = true;
  documentation.nixos.enable = false;
  hardware.block.defaultScheduler = "mq-deadline";
  security.sudo.extraConfig = "Defaults secure_path=\"/run/wrappers/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin\"";

  security.nix-secrets = lib.mkIf config.security.nix-secrets.enable {
    secrets = {
      "git/github-token" = {};
      "git/codeberg-token" = {};
    };
    templates."nix-access-tokens" = {
      group = "wheel";
      mode = "0440";
      content = "access-tokens = github.com=${config.security.nix-secrets.secrets."git/github-token"} codeberg.org=${config.security.nix-secrets.secrets."git/codeberg-token"}\n";
    };
  };

  nix = {
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";
    extraOptions = lib.mkIf config.security.nix-secrets.enable ''
      !include ${config.security.nix-secrets.templates."nix-access-tokens".path}
    '';
    settings =
      (import ./_cache.nix)
      // {
        trusted-users = ["@wheel"];
        experimental-features = ["nix-command" "flakes"];
        warn-dirty = false;
        http2 = false;
        download-attempts = 10;
        max-jobs = 1;
        cores = 0;
      };
  };

  systemd = {
    user.tmpfiles.rules = [
      "e %C/iets/roots - - - 1d"
    ];

    services = {
      systemd-udevd.postStart = "${pkgs.systemd}/bin/udevadm trigger --subsystem-match=block --action=change";
      nix-daemon.serviceConfig = daemonResources;
      "nix-daemon@".serviceConfig = daemonResources;
    };

    slices.nixbuild.sliceConfig = {
      CPUWeight = "idle";
      MemoryHigh = "45%";
      MemoryMax = "50%";
      MemorySwapMax = "10%";
      ManagedOOMSwap = "kill";
      ManagedOOMMemoryPressure = "kill";
    };
  };

  system = {
    nixos.label = config.networking.hostName;
    stateVersion = "26.11";
  };
}
