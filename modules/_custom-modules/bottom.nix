{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.programs.bottom;
  format = pkgs.formats.toml {};
  settingsFile = format.generate "bottom.toml" cfg.settings;
  configFile =
    if cfg.themeFile == null
    then settingsFile
    else pkgs.concatText "bottom.toml" [settingsFile cfg.themeFile];
in {
  options.programs.bottom = {
    enable = lib.mkEnableOption "bottom";
    package = lib.mkPackageOption pkgs "bottom" {};
    settings = lib.mkOption {
      type = format.type;
      default = {};
      description = "bottom settings.";
    };
    themeFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "TOML file with `[styles]` tables appended to the generated settings, which must not set `styles` themselves.";
    };
    finalPackage = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      internal = true;
      description = "Configured bottom package.";
    };
  };
  config = lib.mkIf cfg.enable {
    programs.bottom.finalPackage = pkgs.symlinkJoin {
      name = "bottom-configured";
      paths = [cfg.package];
      nativeBuildInputs = [pkgs.makeWrapper];
      postBuild = ''
        rm $out/bin/btm
        makeWrapper ${lib.getExe' cfg.package "btm"} $out/bin/btm --inherit-argv0 --add-flags ${lib.escapeShellArg "--config_location ${configFile}"}
      '';
      meta = cfg.package.meta;
    };
    environment.systemPackages = [cfg.finalPackage];
  };
}
