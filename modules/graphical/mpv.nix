{
  config,
  inputs,
  pkgs,
  ...
}: {
  imports = [../_custom-modules/mpv.nix];
  environment.systemPackages = [(pkgs.mpv-handler.override {mpv = config.programs.mpv.finalPackage;})];
  xdg.mime.defaultApplications."x-scheme-handler/mpv-handler" = "mpv-handler.desktop";
  programs.mpv.enable = true;
  programs.mpv.settings = {
    vo = "gpu";
    gpu-context = "wayland";
    hwdec = "auto-safe";
    vd-queue-enable = true;
    vd-queue-max-samples = 1;
    profile = "gpu-hq";
    video-sync = "display-resample";
    af = "scaletempo2";
    volume-max = 100;
    cache = "yes";
    demuxer-max-bytes = "512MiB";
    demuxer-max-back-bytes = "256MiB";
    osc = "no";
    osd-bar = "no";
    border = "no";
    screenshot-format = "png";
    screenshot-directory = "~/Pictures/Screenshots";
    screenshot-template = ''"%F-%P"'';
    sub-scale = "0.8";
    watch-later-options-remove = "sid";
    ytdl-format = "bestvideo+bestaudio";
    ytdl-raw-options = "check-formats=";
  };
  programs.mpv.profiles.discord = {
    force-window = "immediate";
    hwdec = "no";
    loop-file = "inf";
    keep-open = "yes";
    wayland-app-id = "mpv-discord";
  };
  programs.mpv.scripts = [
    pkgs.mpvScripts.thumbfast
    pkgs.mpvScripts.mpris
    pkgs.mpvScripts.visualizer
    inputs.mpv-auto-sub-sync.packages.${pkgs.stdenv.hostPlatform.system}.default
    inputs.mpv-splice.packages.${pkgs.stdenv.hostPlatform.system}.default
    ((pkgs.writeTextDir "share/mpv/scripts/short-loop.lua" ''
      if mp.get_property("loop-file") ~= "no" then return end

      local function has_real_video()
        local tracks = mp.get_property_native("track-list")
        if not tracks then return false end
        for _, track in ipairs(tracks) do
          if track.type == "video" and not track.image then
            return true
          end
        end
        return false
      end

      local function maybe_loop()
        local duration = mp.get_property_number("duration")
        local loop = duration and duration > 0 and duration <= 130 and has_real_video()
        mp.set_property("loop-file", loop and "inf" or "no")
        mp.set_property_bool("save-position-on-quit", not loop)
      end

      mp.register_event("file-loaded", maybe_loop)
    '').overrideAttrs (_: {passthru.scriptName = "short-loop.lua";}))
  ];
}
