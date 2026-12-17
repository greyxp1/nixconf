{
  outputs = {self, ...} @ args: let
    tackInputs = (import ./.tack) {overrides = args.tackOverrides or {};};
    inputs = tackInputs // {inherit self;};
    importTree = import ./lib/import-tree.nix;
    system = "x86_64-linux";
  in {
    nixosConfigurations = inputs.nixpkgs.lib.genAttrs ["desktop" "generic" "server"] (hostName:
      inputs.nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {inherit inputs importTree;};
        modules = [
          {networking.hostName = hostName;}
          (./modules/hosts + "/${hostName}/configuration.nix")
        ];
      });
    packages.${system} = {
      disko = inputs.disko.packages.${system}.disko;
      mpv-splice = inputs.mpv-splice.packages.${system}.default;
    };
  };
}
