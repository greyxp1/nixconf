{
  config,
  lib,
  pkgs,
  ...
}: let
  audio = "default_output|default_input";
  # The dynamic portal stream can initially negotiate a smaller size.
  resolution = "2560x1440";
  saved = pkgs.writeShellScript "recording-saved" ''
    exec ${pkgs.libnotify}/bin/notify-send "Video saved" "$1"
  '';
in {
  programs.gpu-screen-recorder.replay = {
    settings = {
      QUALITY = "18000";
      OUTPUT_RESOLUTION = resolution;
      ADDITIONAL_ARGS = "-sc ${saved}";
    };
  };

  programs.gpu-screen-recorder.recording = {
    extraArgs = [
      "-s" resolution "-a" audio
      "-k" "hevc" "-bm" "qp"
      "-pixfmt" "yuv444" "-ffmpeg-video-opts" "qp=10"
    ];
    onSave = saved;
  };
}
