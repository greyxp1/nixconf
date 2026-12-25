{pkgs, ...}: let
  # Falls back to the phone's pinned debugging port on Tailscale without USB.
  pixel9 = pkgs.writeShellScript "pixel9" ''
    export SDL_APP_ID=pixel9
    options=(
      "--window-title=Pixel 9"
      --window-width=440
      --video-codec=h264
      --max-size=2020
      --max-fps=120
      --video-bit-rate=16M
      --keyboard=uhid
      --keep-active
    )
    scrcpy --select-usb "''${options[@]}" || exec scrcpy --tcpip=100.114.106.77:5555 "''${options[@]}"
  '';
in {
  # Unlocks the Pixel 9 over adb.
  security.nix-secrets.secrets."desktop/phone-password" = {};

  environment.systemPackages = [
    pkgs.scrcpy
    pkgs.android-tools
    (pkgs.makeDesktopItem {
      name = "pixel9";
      desktopName = "Pixel 9";
      icon = "scrcpy";
      exec = "${pixel9}";
      terminal = false;
      categories = ["Utility"];
    })
    (pkgs.lib.hiPrio (pkgs.runCommand "scrcpy-hidden-desktop-entries" {} ''
      mkdir -p "$out/share/applications"
      for name in scrcpy scrcpy-console; do
        printf '[Desktop Entry]\nHidden=true\n' > "$out/share/applications/$name.desktop"
      done
    ''))
  ];
}
