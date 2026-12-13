{
  config,
  lib,
  pkgs,
  ...
}: {
  environment.systemPackages = import ./legendary-game.nix {inherit config lib pkgs;} {
    name = "rocket-league";
    desktopName = "Rocket League";
    app = "Sugar";
    gameId = "umu-252950";
    icon = toString (pkgs.fetchurl {
      name = "rocket-league.png";
      url = "https://user-images.githubusercontent.com/36706276/203341314-eaaa0659-9b79-4f40-8b4a-9bc1f2b17e45.png";
      hash = "sha256-a3rynUBLOQfF5gq1mjmJRC4NWXwcuduOl7Rqvkf2Kik=";
    });
    categories = ["Game" "SportsGame"];
  };
}
