name: service: {lib, ...}: let
  target = "graphical-session.target";
  file = text: {
    inherit text;
    mode = "0644";
    replaceExisting = true;
  };
in {
  environment.etc = {
    "systemd/user/${name}.service" = file (lib.generators.toINI {} {
      Unit = {
        After = target;
        PartOf = target;
      };
      Service = {Restart = "on-failure";} // service;
      Install.WantedBy = target;
    });
    "systemd/user/${target}.d/nixconf-${name}.conf" = file "[Unit]\nWants=${name}.service\n";
  };
}
