{
  description = "Shared workflows and tools of asakura/actions, packaged for Nix and Home Manager";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  # One file per tool: nix/packages/<name>.nix is the package <name> and
  # nix/modules/home-manager/<name>.nix is the Home Manager module <name>.
  # homeModules.default imports every module; each stays off until its own
  # enable option is set. checks is every package, so `nix flake check` builds
  # them for the host system and evaluates them for the others.
  outputs =
    { self, nixpkgs, ... }:
    let
      lib = nixpkgs.lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forEachSystem = lib.genAttrs systems;

      # { "<name>" = ./dir/<name>.nix; } for every .nix file in dir.
      byName =
        dir:
        lib.mapAttrs' (file: _: lib.nameValuePair (lib.removeSuffix ".nix" file) (dir + "/${file}")) (
          builtins.readDir dir
        );

      packageFiles = byName ./nix/packages;
      moduleFiles = byName ./nix/modules/home-manager;
    in
    {
      packages = forEachSystem (
        system: lib.mapAttrs (_: file: nixpkgs.legacyPackages.${system}.callPackage file { }) packageFiles
      );

      checks = forEachSystem (system: self.packages.${system});

      homeModules = moduleFiles // {
        default.imports = lib.attrValues moduleFiles;
      };
    };
}
