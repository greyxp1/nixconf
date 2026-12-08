{
  nixos,
  lib,
  pkgs,
  ...
}: let
  heliumPolicy = pkgs.writeText "helium-policy.json" nixos.programs.helium.finalPolicyJson;
  drivers = pkgs.buildEnv {
    name = "alma-gpu-drivers";
    paths = with pkgs; [mesa libglvnd libvdpau-va-gl intel-media-driver];
  };
in {
  environment.etc = lib.mapAttrs (_: text: {
    inherit text;
    mode = "0644";
    replaceExisting = true;
  }) (
    {
      "polkit-1/rules.d/50-nixconf-udisks2.rules" = ''
        polkit.addRule(function(action, subject) {
          if (subject.isInGroup("wheel") && action.id.startsWith("org.freedesktop.udisks2.")) {
            return polkit.Result.YES;
          }
        });
      '';
      "sysctl.d/90-nixconf.conf" = ''
        vm.swappiness=100
        vm.page-cluster=0
      '';
      "tmpfiles.d/non-nixos-gpu.conf" = ''
        L+ /run/opengl-driver - - - - ${drivers}
      '';
      "systemd/zram-generator.conf" = ''
        [zram0]
        zram-size = ram / 2
        compression-algorithm = zstd
        swap-priority = 5
      '';
      # dbus-broker 36 and older mismatch argN rules, so niri's JobRemoved
      # waits time out. The Nix launcher otherwise reads Alma's empty
      # /etc/dbus-1/session.conf.
      "systemd/user/dbus-broker.service.d/nixconf.conf" = ''
        [Service]
        ExecStart=
        ExecStart=${pkgs.dbus-broker}/bin/dbus-broker-launch --scope user --config-file /usr/share/dbus-1/session.conf
      '';
    }
    // lib.genAttrs (map (service: "systemd/user/${service}.service.d/native-data.conf") [
      "pipewire"
      "pipewire-pulse"
      "wireplumber"
    ]) (_: ''
      [Service]
      Environment=XDG_DATA_DIRS=/usr/local/share:/usr/share
    ''));
  systemd.tmpfiles.rules = ["d /var/log/journal 2755 root systemd-journal -"];
  alma.activation.policy = ''
    install_helium_policy() {
      local target=$1
      /usr/bin/install -d -m 0755 "$(/usr/bin/dirname "$target")"
      if [[ ! -f $target ]] || ! /usr/bin/cmp -s ${heliumPolicy} "$target"; then
        if /usr/bin/pgrep -x helium >/dev/null; then
          echo "Refusing to change Helium policy while Helium is running: $target" >&2
          exit 1
        fi
        /usr/bin/install -m 0644 ${heliumPolicy} "$target"
        if [[ -x /usr/sbin/restorecon ]]; then
          /usr/sbin/restorecon -F "$target"
        fi
      fi
    }
    install_helium_policy /etc/chromium/policies/managed/helium.json
    install_helium_policy /etc/helium/policies/managed/helium.json
  '';
  alma.activation.finish = ''
    if [[ -f /usr/share/applications/onlyoffice-desktopeditors.desktop ]]; then
      /usr/bin/install -d -m 0755 /usr/local/share/applications
      /usr/bin/sed 's|^Exec=/usr/bin/onlyoffice-desktopeditors|& --xdg-desktop-portal|' \
        /usr/share/applications/onlyoffice-desktopeditors.desktop \
        > /usr/local/share/applications/onlyoffice-desktopeditors.desktop
    fi
    /usr/bin/systemctl disable --now home-manager-grey.service 2>/dev/null || true
    if [[ -x /usr/sbin/restorecon ]]; then
      /usr/sbin/restorecon -RF \
        /etc/chromium/policies/managed /etc/helium/policies/managed \
        /etc/polkit-1/rules.d /etc/sudoers.d /etc/systemd/zram-generator.conf
    fi
    /usr/sbin/sysctl --system
    /usr/bin/journalctl --flush
    /usr/bin/systemctl try-restart nix-daemon.service
    /usr/bin/systemctl start dev-zram0.swap
  '';
}
