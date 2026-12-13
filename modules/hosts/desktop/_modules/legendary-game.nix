{
  config,
  lib,
  pkgs,
}: {
  name,
  desktopName,
  app,
  gameId,
  icon,
  categories,
  env ? {},
  wrapper ? [],
}: let
  openUrl = pkgs.writeShellScript "legendary-open-url" ''
    unset BROWSER
    ${lib.getExe' pkgs.xdg-utils "xdg-open"} "$1" </dev/null >/dev/null 2>&1 &
  '';
  launcher = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = [pkgs.coreutils pkgs.jq pkgs.legendary-gl pkgs.util-linux];
    runtimeEnv =
      {
        GAMEID = gameId;
        STORE = "egs";
        PROTONPATH = pkgs.proton-ge-bin.steamcompattool;
        PROTON_ENABLE_WAYLAND = "1";
      }
      // import ./frame-limit.nix
      // env;
    text = ''
      umask 077
      exec 9>"''${XDG_RUNTIME_DIR:?}/${name}.lock"
      flock -n 9 || { echo "${desktopName} is already running." >&2; exit 1; }

      logFile="''${XDG_STATE_HOME:-$HOME/.local/state}/${name}/launch.log"
      mkdir -p "''${logFile%/*}"

      launch() {
        (trap "" HUP; exec legendary launch ${app} --no-wine --wrapper "setsid ${lib.concatStringsSep " " (wrapper ++ [(lib.getExe' pkgs.umu-launcher "umu-run")])}" </dev/null >"$logFile" 2>&1)
      }
      on_exit() {
        local rc=$?
        [ "$rc" -eq 0 ] || { printf '\nPress Enter to close...'; read -r _ || :; }
        exit "$rc"
      }

      if [ "''${1:-}" != "--setup" ] \
        && ! { legendary list-installed --json 2>/dev/null | jq -e 'any(.[]; .app_name == "${app}" and .needs_verification)' >/dev/null; } \
        && launch; then
        exit 0
      fi

      if [ ! -t 0 ] || [ ! -t 1 ]; then
        exec 9>&-
        exec ${lib.getExe' config.programs.monstar.finalPackage "monstar"} --title "${desktopName}" -e "$0" --setup
      fi

      if [ "''${1:-}" = "--setup" ]; then trap on_exit EXIT; fi
      echo "If prompted to sign in, you can copy the entire JSON page (Ctrl+A, Ctrl+C) and paste it below."
      BROWSER=${openUrl} legendary auth
      legendary --yes install ${app} --skip-sdl --skip-dlcs

      printf 'Starting ${desktopName}. Launch log: %s\n' "$logFile"
      launch || { cat "$logFile" >&2; exit 1; }
    '';
  };
in [
  launcher
  (pkgs.makeDesktopItem {
    inherit name desktopName icon categories;
    exec = lib.getExe launcher;
  })
  pkgs.legendary-gl
]
