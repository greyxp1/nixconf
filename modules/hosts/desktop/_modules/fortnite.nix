{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  service = "/usr/local/bin/easyanticheat_eos";
  # EAC's setup runs inside umu's container and checks the service from the host through Steam's launcher service.
  hostLauncher = pkgs.writeShellScript "steam-runtime-launcher-service" ''
    for launcher in "''${XDG_DATA_HOME:-$HOME/.local/share}"/umu/steamrt*/pressure-vessel/bin/steam-runtime-launcher-service; do
      # --alongside-steam would stop the service as soon as Legendary exits.
      [ -x "$launcher" ] && exec "$launcher" --alongside-steam --no-stop-on-parent-exit --no-replace --exec-fallback -- "$@"
    done
    exec "$@"
  '';
  sbctlKeys = "/var/lib/sbctl/keys";
  # sbctl only reads keys from its keydir and enrolls its own db key plus the regular files under custom/db.
  # Landlock would confine it to this store path and block the links to the keys.
  sbctlConfig = pkgs.writeText "sbctl.conf" (builtins.toJSON {
    landlock = false;
    keydir = pkgs.runCommand "sbctl-keydir" {nativeBuildInputs = [pkgs.openssl];} ''
      mkdir -p $out/custom/db
      ln -s ${sbctlKeys}/{PK,KEK,db} $out
      # Signs the GPU's option ROM, which provides the display before the kernel loads.
      cp ${pkgs.sbctl.src}/certs/microsoft/db/MicCorUEFCA2011_2011-06-27.der $out/custom/db
      openssl x509 -in ${pkgs.systemd-boot-cachyos-signed.certificate} -outform DER -out $out/custom/db/cachyos-eac-ca.der
    '';
  });
in {
  imports = with inputs.chaotic.nixosModules; [nyx-cache nyx-overlay];

  boot = {
    # The CachyOS-signed kernel boots under Secure Boot.
    kernelPackages = pkgs.linuxPackages_cachyos-eac-bin;
    # EAC reads these from the command line, including intel_iommu=on on AMD.
    kernelParams = ["lockdown=integrity" "module.sig_enforce=1" "iommu.passthrough=0" "intel_iommu=on" "sysctl.kernel.kexec_load_disabled=1"];
    # Each generation can add a 43 MiB kernel and initrd to the 511 MiB ESP.
    loader.systemd-boot.configurationLimit = 8;
  };
  # Provides the CachyOS-signed systemd-boot.
  systemd.package = pkgs.systemd_cachyos-eac;
  security.lsm = lib.mkForce ["landlock" "lockdown" "yama" "integrity" "bpf"];

  # EAC rejects boots where Microsoft's 2023 option ROM CA verified anything, so db holds only sbctl's key and the CAs above.
  # After the Secure Boot keys are cleared in the firmware setup, this enrolls sbctl's PK and KEK, creating them when missing.
  systemd.services.secure-boot-db = {
    description = "Secure Boot db enrollment";
    wantedBy = ["multi-user.target"];
    path = [pkgs.diffutils pkgs.sbctl];
    serviceConfig = {
      Type = "oneshot";
      RuntimeDirectory = "secure-boot-db";
    };
    # sbctl refuses without a TPM event log or when it lists an option ROM, which the 2011 CA covers.
    script = ''
      enroll() { sbctl --config ${sbctlConfig} enroll-keys --custom --ignore-immutable --yes-this-might-brick-my-machine "$@"; }
      if sbctl status --json | grep -q '"setup_mode": true'; then
        sbctl create-keys
        enroll
      elif [ -e ${sbctlKeys}/KEK/KEK.key ]; then
        cd "$RUNTIME_DIRECTORY"
        enroll --export esl
        tail -c +5 /sys/firmware/efi/efivars/db-d719b2cb-3d3a-4596-a3bc-dad00e67656f | cmp -s - db.esl || enroll --partial db
      else
        echo "No sbctl keys and not in Setup Mode, so db is left unchanged."
      fi
    '';
  };

  # Runs EAC's unpatched setup on the host and the newer service it installs when it updates itself.
  programs.nix-ld.enable = true;

  systemd.sockets.easyanticheat_eos = {
    wantedBy = ["sockets.target"];
    socketConfig.ListenSequentialPacket = "@easyanticheat_eos";
  };
  systemd.services.easyanticheat_eos = {
    description = "Easy Anti-Cheat (Epic Online Services)";
    requires = ["easyanticheat_eos.socket"];
    environment.EAC_MODE_SERVICE = "1";
    serviceConfig = {
      ExecStart = service;
      Type = "notify";
      NonBlocking = true;
    };
  };
  # The game's setup treats this binary and marker as an installed service and only asks for root when either is missing.
  # EAC updates the binary by renaming a new file into its directory, so all of /usr/local/bin persists.
  preservation.preserveAt."/persistent".directories = ["/var/lib/sbctl" "/usr/local/bin" "/var/lib/easyanticheat_eos"];
  systemd.tmpfiles.rules = [
    "C ${service} 0755 - - - ${inputs.easyanticheat-eos}"
    "f /var/lib/easyanticheat_eos/authorizedusers/${toString config.users.users.grey.uid}"
  ];

  environment.systemPackages = import ./legendary-game.nix {inherit config lib pkgs;} {
    name = "fortnite";
    desktopName = "Fortnite";
    app = "Fortnite";
    gameId = "umu-fortnite";
    icon = toString (pkgs.fetchurl {
      name = "fortnite.png";
      url = "https://upload.wikimedia.org/wikipedia/commons/7/7c/Fortnite_F_lettermark_logo.png";
      hash = "sha256-eBP35VPygopgZzVm7lTal1k0d/Vhxa3lf1ovdrSsPPs=";
    });
    categories = ["Game" "ActionGame"];
    env = {
      PROTONPATH = pkgs.proton-cachyos-bin_x86_64_v3.steamcompattool;
      DISPLAY = "";
      PROTON_EAC_RUNTIME = inputs.eac-runtime;
      PROTON_DISABLE_NVAPI = "1";
      # NVIDIA Xid 109 in Performance Mode (NVIDIA/open-gpu-kernel-modules#1628).
      VKD3D_DISABLE_EXTENSIONS = "VK_NV_raw_access_chains";
    };
    wrapper = [hostLauncher];
  };
}
