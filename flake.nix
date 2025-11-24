{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
  };
  outputs =
    { self, nixpkgs, ... }:
    let
      system = "x86_64-linux";
    in
    {
      nixosModules = {
        google-compute-repart = ./google-compute-repart.nix;
        image-script = ./image-script.nix;
        bloat = ./bloat.nix;
        debug = ./debug.nix;
      };

      nixosConfigurations.default = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = with self.nixosModules; [
          google-compute-repart
          # bloat
          image-script
          # debug
          (
            { config, ... }:
            {
              system = {
                name = "google-compute-image";
                stateVersion = "25.11";

                image = {
                  id = config.system.name;
                  version = config.system.nixos.version;
                };

              };
              virtualisation.googleComputeImage.efi = true;
            }
          )
        ];
      };
      packages.${system} = {
        inherit
          (self.nixosConfigurations.default.config.system.build)
          image imageScript;
      };
      formatter.${system} = nixpkgs.legacyPackages.${system}.nixfmt-tree;
      devShells.${system} = {
        default =
          with nixpkgs.legacyPackages.${system};
          mkShell {
            packages = [ google-cloud-sdk ];
          };
      };
    };
}
