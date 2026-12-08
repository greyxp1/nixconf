{
  inputs,
  lib,
  pkgs,
  uid,
  ...
}: let
  base = inputs.nixpkgs.lib.nixosSystem {
    inherit pkgs;
    specialArgs = {inherit inputs;};
    modules = [
      inputs.preservation.nixosModules.preservation
      {
        system.stateVersion = "26.11";
        networking.hostName = "alma";
        users.users.grey = {
          inherit uid;
          isNormalUser = true;
        };
        xdg.mime.defaultApplications."inode/directory" = "yazi.desktop";
      }
    ];
  };
  extended = base.extendModules {
    modules = [
      # Alma selects shared modules here, independently of the NixOS layout.
      ../../../core/bottom.nix
      ../../../core/cli.nix
      ../../../core/git.nix
      ../../../core/helix.nix
      ../../../core/fish.nix
      ../../../core/ssh.nix
      ../../../core/yazi.nix
      ../../../graphical/helium.nix
      ../../../graphical/monstar.nix
      ../../../graphical/mpv.nix
      ../../../graphical/niri.nix
      ../../../graphical/wallpaper.nix
      ../../../graphical/lintel.nix
      ../../../graphical/remote-client.nix
      ../../../graphical/scrcpy.nix
      ../../../graphical/sunshine.nix
      ../../../core/secrets.nix
      ../../../core/syncthing.nix
      ../../../core/t3code.nix
      ../../../graphical/termfilechooser.nix
      ../../../graphical/theme.nix
      ({config, ...}: let
        resizeDisk = widget: widget // lib.optionalAttrs ((widget.type or "") == "disk") {ratio = 2;} // lib.optionalAttrs (widget ? child) {child = map resizeDisk widget.child;};
      in {
        options.programs.bottom.settings = lib.mkOption {
          apply = settings:
            lib.recursiveUpdate settings {
              row = map resizeDisk settings.row;
              disk.mount_filter.is_list_ignored = true;
            };
        };
        config = {
          # Alma activates its secrets through the native System Manager module.
          security.nix-secrets.enable = lib.mkForce false;
          services.syncthing.settings.folders.vaultwarden = {
            path = "/home/grey/Sync/Backups/vaultwarden";
            devices = ["desktop" "laptop" "server"];
          };
          environment.variables.LOCALE_ARCHIVE = lib.mkForce "${pkgs.glibcLocales}/lib/locale/locale-archive";
          # Alma's systemd does not support this newer slice setting.
          systemd.user.slices.app-t3code.sliceConfig.ManagedOOMMemoryPressureDurationSec = lib.mkForce [];
          # The school network blocks QUIC.
          programs.t3code.server.connect.protocol = "http2";
          systemd.user.services.t3code.environment.NIX_SSL_CERT_FILE = "/etc/pki/tls/certs/ca-bundle.crt";
          programs.niri.settings.binds = {
            "Mod+Shift+O" = {
              action.spawn = "niri-swap-outputs";
            };
          };
          programs.niri.settings.window-rules = [
            {
              matches = [{"app-id" = "^ONLYOFFICE$";}];
              # xwayland-satellite reports its saved output-sized geometry as a fullscreen request.
              open-fullscreen = false;
              open-maximized-to-edges = true;
            }
          ];
          services.lintel.recording.replay.codec = lib.mkForce "h264";
          services.lintel.recording.codec = lib.mkForce "h264";
          systemd.user.services.systemd-lock-handler.serviceConfig = {
            ExecStart = "${pkgs.systemd-lock-handler}/lib/systemd-lock-handler";
            Type = "notify";
            Restart = "on-failure";
          };
          systemd.user.targets = {
            lock.conflicts = ["unlock.target"];
            unlock.conflicts = ["lock.target"];
            sleep = {
              requires = ["lock.target"];
              after = ["lock.target"];
            };
          };
          programs.helix.languages.language-server.nixd.config = {
            nixpkgs.expr = "import ${pkgs.path} {}";
            options.nixos.expr =
              lib.mkForce "(builtins.getFlake \"path:${config.programs.nh.flake}\").systemConfigs.alma.options";
          };
        };
      })
    ];
  };
  nixos = extended.config;
  baseSources = map (definition: definition.file) base.options.environment.systemPackages.definitionsWithLocations;
  packages = lib.concatMap (definition: definition.value) (builtins.filter
    (definition: !(builtins.elem definition.file baseSources))
    extended.options.environment.systemPackages.definitionsWithLocations);
in {
  _module.args.nixos = nixos;
  # Install program additions without replacing Alma's native system tools.
  environment.systemPackages = builtins.filter (package: toString package != toString nixos.services.sunshine.package) packages;
}
