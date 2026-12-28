{
  description = "demiurge-hv NixOS host with declarative MicroVMs";

  nixConfig = {
    extra-substituters = [ "https://microvm.cachix.org" ];
    extra-trusted-public-keys = [
      "microvm.cachix.org-1:oXnBc6hRE3eX5rSYdRyMYXnfzcCxC7yKPTbZXALsqys="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    microvm = {
      url = "github:astro/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, microvm, sops-nix, ... }@inputs:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };

      host = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {
          inherit inputs;
          disks = import ./hosts/demiurge-hv/disks.nix;
        };
        modules = [
          ./configuration.nix
          microvm.nixosModules.host
          sops-nix.nixosModules.sops
        ];
      };

      vmNames = [ "nextcloud" "immich" "open-webui" "open-terminal" ];
      guestToplevel = name:
        host.config.microvm.vms.${name}.config.config.system.build.toplevel;
      guestPackages = nixpkgs.lib.listToAttrs (map (name: {
        name = "${name}-guest";
        value = guestToplevel name;
      }) vmNames);
    in
    {
      nixosConfigurations.demiurge-hv = host;

      packages.${system} = {
        default = host.config.system.build.toplevel;
        host = host.config.system.build.toplevel;
        yq = pkgs.yq-go;
        risk-versions = pkgs.writeText "risk-versions.json" (builtins.toJSON {
          nextcloud = pkgs.nextcloud35.version;
          immich = pkgs.immich.version;
          postgresql = pkgs.postgresql.version;
        });
      } // guestPackages;

      checks.${system} = {
        host = host.config.system.build.toplevel;
      } // guestPackages;
    };
}
