{
  description = "Shared workflows and tools of asakura/actions: the bump-sentinel sweep as a package and a Home Manager module";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forEachSystem = nixpkgs.lib.genAttrs systems;
    in
    {
      packages = forEachSystem (system: {
        bump-sentinel-sweep = nixpkgs.legacyPackages.${system}.callPackage ./nix/package.nix { };
      });

      homeModules.bump-sentinel-sweep = ./nix/home-manager.nix;
    };
}
