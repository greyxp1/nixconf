{
  lib,
  nixos,
  pkgs,
  ...
}: let
  cache = import ../_cache.nix;
  tailscale = "${pkgs.tailscale}/bin/tailscale";
  jq = "${pkgs.jq}/bin/jq";
  schoolExitNode = pkgs.writeShellScript "alma-school-exit-node" ''
    set -euo pipefail
    status=$(${tailscale} status --json)
    current=$(${jq} -r '.ExitNodeStatus.TailscaleIPs[0] // "" | split("/")[0]' <<< "$status")
    exit_node=""
    # Classrooms advertise either the school domain or a DNS search subdomain.
    if /usr/bin/nmcli -g IP4.DOMAIN,IP4.SEARCHES device show | ${jq} -Rse '
      [splits("[[:space:],:]+")]
      | any(. == "cmontmorency.qc.ca" or endswith(".cmontmorency.qc.ca"))
    ' >/dev/null; then
      candidates=$(${jq} -r '
        ["server", "desktop"][] as $host
        | .Peer[]?
        | select(.HostName == $host and .Online and .ExitNodeOption)
        | .TailscaleIPs[0] // empty
      ' <<< "$status")
      while IFS= read -r candidate; do
        if [[ -n "$candidate" ]] &&
          ${tailscale} ping --until-direct=false -c 1 --timeout=3s "$candidate" >/dev/null 2>&1; then
          exit_node=$candidate
          break
        fi
      done <<< "$candidates"
    fi
    if [[ -z "$current" && -z "$exit_node" ]]; then
      # A disappeared peer can leave an exit node configured with no status IP.
      current=$(${tailscale} debug prefs | ${jq} -r '
        first(.ExitNodeID, .ExitNodeIP, .AutoExitNode | select(. != null and . != "")) // ""
      ')
    fi
    [[ "$current" == "$exit_node" ]] ||
      ${tailscale} set --exit-node="$exit_node" --exit-node-allow-lan-access
  '';
in {
  imports = [
    ./system
    ./system/packages.nix
    ./system/boot.nix
    ./system/login.nix
    ./system/services.nix
    ./system/backup.nix
    ./system/virtualisation.nix
    ./system/desktop.nix
  ];

  nixpkgs = {
    hostPlatform = "x86_64-linux";
    config.allowUnfree = true;
  };

  alma = {
    hostName = "alma";
    timeZone = "America/Montreal";
    defaultTarget = "multi-user.target";
    packages = [
      "NetworkManager"
      "alsa-ucm"
      "alsa-utils"
      "dconf"
      "dracut-config-generic"
      "git"
      "grubby"
      "irqbalance"
      "libatomic"
      "kernel"
      "kernel-modules-extra"
      "linux-firmware"
      "mailcap"
      "mesa-dri-drivers"
      "microcode_ctl"
      "openssh-clients"
      "pipewire"
      "pipewire-alsa"
      "pipewire-pulseaudio"
      "polkit"
      "rtkit"
      "sudo"
      "udisks2"
      "wireplumber"
      "xdg-desktop-portal"
      "xdg-desktop-portal-gtk"
      "zram-generator"
    ];
    # Alma 10 splits firmware that Alma 9 bundles in linux-firmware.
    extraPackagesByMajor = {
      # VMware's bundled OVF Tool needs the legacy libnsl.so.1 library.
      "9" = ["libnsl"];
      "10" = [
        "amd-gpu-firmware"
        "amd-ucode-firmware"
        "intel-audio-firmware"
        "intel-gpu-firmware"
        "nvidia-gpu-firmware"
      ];
    };
    packageGroups = {
      server-product-environment = "Server";
      development = "Development Tools";
    };
    services = [
      "NetworkManager.service"
      "getty@tty1.service"
      "getty@tty2.service"
      "irqbalance.service"
      "tailscaled.service"
      "alma-school-exit-node.service"
    ];

    userGroups = [
      "docker"
      "input"
      "libvirt"
      "render"
      "video"
      "wheel"
    ];

    kernelArguments = [
      "selinux=0"
    ];

    removedKernelArguments = [
      "crashkernel"
    ];
  };

  nix = {
    enable = true;
    settings = {
      experimental-features = ["nix-command" "flakes"];
      auto-optimise-store = true;
      min-free = 5 * 1024 * 1024 * 1024;
      max-free = 10 * 1024 * 1024 * 1024;
      build-dir = "/home/.nix-build";
      trusted-users = ["@wheel"];
      max-jobs = 1;
      cores = 0;
      warn-dirty = false;
      http2 = false;
      download-attempts = 10;
      extra-substituters = cache.substituters;
      extra-trusted-public-keys = cache.trusted-public-keys;
    };
  };
  systemd.tmpfiles.rules = ["d /home/.nix-build 0711 root root -"];
  environment.etc."nix/nix.conf".mode = "0644";
  environment.etc."sysctl.d/90-ipv4-only.conf".text = ''
    net.ipv6.conf.all.disable_ipv6 = 1
    net.ipv6.conf.default.disable_ipv6 = 1
  '';
  environment.etc."udev/rules.d/98-block-io-scheduler.rules".text = ''
    SUBSYSTEM=="block", ACTION=="add|change", TEST=="queue/scheduler", KERNEL!="loop[0-9]*", ATTR{queue/scheduler}="mq-deadline"
  '';
  environment.etc."NetworkManager/dispatcher.d/90-school-exit-node" = {
    mode = "0755";
    source = pkgs.writeShellScript "school-exit-node-dispatcher" ''
      [[ ''${1:-} = tailscale0 ]] && exit 0
      case ''${2:-} in
        up|down|dhcp4-change)
          /usr/bin/systemctl start alma-school-exit-node.service
          ;;
      esac
    '';
  };

  environment.pathsToLink = [
    "/share/applications"
    "/share/xdg-desktop-portal"
  ];
  environment.systemPackages = [pkgs.tailscale];

  systemd.maskedUnits = [
    "sshd.service"
    "NetworkManager-wait-online.service"
    "firewalld.service"
    "kdump.service"
    "packagekit-offline-update.service"
    "packagekit.service"
  ];

  # Reconcile explicitly after switching; boot only needs the immutable profile.
  systemd = {
    timers.alma-school-exit-node = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "30s";
        OnUnitActiveSec = "15s";
        AccuracySec = "1s";
      };
    };
    services.alma-school-exit-node = {
      description = "Select a reachable Tailscale exit node on the school network";
      wantedBy = ["multi-user.target"];
      unitConfig.StartLimitIntervalSec = 0;
      after = ["NetworkManager.service" "tailscaled.service"];
      requires = ["tailscaled.service"];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = schoolExitNode;
        Restart = "on-failure";
        RestartSec = 10;
      };
    };
    services.tailscaled = {
      wantedBy = ["multi-user.target"];
      serviceConfig = {
        Type = "notify";
        ExecStart = "${pkgs.tailscale}/bin/tailscaled --state=/var/lib/tailscale/tailscaled.state --socket=/run/tailscale/tailscaled.sock --port=41641";
        StateDirectory = "tailscale";
        RuntimeDirectory = "tailscale";
        Restart = "on-failure";
      };
    };
    services.tailscaled-set = {
      wantedBy = ["tailscaled.service"];
      after = ["tailscaled.service"];
      requires = ["tailscaled.service"];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.tailscale}/bin/tailscale set ${lib.escapeShellArgs nixos.services.tailscale.extraSetFlags}";
      };
    };
    targets.system-manager.wants = ["system-manager-path.service"];
  };
  environment.etc."systemd/system/nix-daemon.service.d/nixconf.conf" = {
    mode = "0644";
    replaceExisting = true;
    text = ''
      [Service]
      Slice=nixbuild.slice
      Nice=19
      CPUSchedulingPolicy=idle
      IOSchedulingClass=idle
      OOMScoreAdjust=500
    '';
  };
  environment.etc."systemd/system/nixbuild.slice".text = ''
    [Slice]
    CPUWeight=idle
    MemoryHigh=50%
    MemoryMax=60%
    MemorySwapMax=0
  '';
}
