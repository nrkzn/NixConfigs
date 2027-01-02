{
  description = "Nathan's NixOS flake — desktop (Hyprland) + mediaserver (Nixarr) + NAS + homeserver, Vimjoyer-style layout";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pin to a tagged release. 0.57 dropped hyprlang (hyprland.conf); the HM
    # module writes hyprland.lua. Bump to recent releases only: hyprland.cachix
    # keeps just the current release line, older pins build from source.
    hyprland.url = "github:hyprwm/Hyprland?ref=v0.57.2";

    nixarr.url = "github:rasmus-kirk/nixarr";

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative partitioning (used by the NAS, for nixos-anywhere installs)
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs @ {
    self,
    nixpkgs,
    home-manager,
    hyprland,
    nixarr,
    sops-nix,
    disko,
    ...
  }: let
    system = "x86_64-linux";
    pkgs = nixpkgs.legacyPackages.${system};

    # Vimjoyer's helper: recursively import every .nix file in a directory
    # as a list of modules. Skips default.nix to avoid double-imports.
    importModules = dir:
      let
        entries = builtins.readDir dir;
        toPath = name: dir + "/${name}";
        isNixFile = name: type:
          type == "regular"
          && nixpkgs.lib.hasSuffix ".nix" name
          && name != "default.nix";
        isDir = name: type: type == "directory";
        nixFiles = builtins.attrNames (nixpkgs.lib.filterAttrs isNixFile entries);
        subdirs = builtins.attrNames (nixpkgs.lib.filterAttrs isDir entries);
      in
        (map toPath nixFiles)
        ++ (builtins.concatLists (map (d: importModules (toPath d)) subdirs));

    nixosModules = importModules ./nixos-modules;
    homeManagerModules = importModules ./home-manager-modules;
  in {
    # Expose modules so other flakes (or `nix flake show`) can see them
    nixosModules.default = {
      imports = nixosModules;
    };
    homeManagerModules.default = {
      imports = homeManagerModules;
    };

    nixosConfigurations = {
      desktop = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {inherit inputs;};
        modules =
          nixosModules
          ++ [
            ./hosts/desktop/configuration.nix
            # Unused here, but nixos-modules/nixarr.nix sets `nixarr.*` and the
            # option has to exist for the desktop to evaluate.
            nixarr.nixosModules.default
            home-manager.nixosModules.home-manager
            ({config, ...}: {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = {inherit inputs;};
              home-manager.users.${config.myNixOS.users.name} = {
                imports =
                  homeManagerModules
                  ++ [./hosts/desktop/home.nix];
              };
            })
          ];
      };

      mediaserver = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {inherit inputs;};
        modules =
          nixosModules
          ++ [
            ./hosts/mediaserver/configuration.nix
            nixarr.nixosModules.default
            sops-nix.nixosModules.sops
            home-manager.nixosModules.home-manager
            ({config, ...}: {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = {inherit inputs;};
              home-manager.users.${config.myNixOS.users.name} = {
                imports =
                  homeManagerModules
                  ++ [./hosts/mediaserver/home.nix];
              };
            })
          ];
      };

      nas = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {inherit inputs;};
        modules =
          nixosModules
          ++ [
            ./hosts/nas/configuration.nix
            disko.nixosModules.disko
            # Unused, but needed for nixos-modules/nixarr.nix to evaluate
            # (same as on the desktop).
            nixarr.nixosModules.default
            home-manager.nixosModules.home-manager
            ({config, ...}: {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = {inherit inputs;};
              home-manager.users.${config.myNixOS.users.name} = {
                imports =
                  homeManagerModules
                  ++ [./hosts/nas/home.nix];
              };
            })
          ];
      };

      # ThinkCentre homeserver: media stack (replaces holodeck), Home
      # Assistant, Vaultwarden, Authelia; the latter three in NixOS containers.
      homeserver = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {inherit inputs;};
        modules =
          nixosModules
          ++ [
            ./hosts/homeserver/configuration.nix
            disko.nixosModules.disko
            nixarr.nixosModules.default
            sops-nix.nixosModules.sops
            home-manager.nixosModules.home-manager
            ({config, ...}: {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = {inherit inputs;};
              home-manager.users.${config.myNixOS.users.name} = {
                imports =
                  homeManagerModules
                  ++ [./hosts/homeserver/home.nix];
              };
            })
          ];
      };

      # RAM-only netboot installer with root SSH, for remote installs with
      # nixos-anywhere on machines that can't kexec (see README.md).
      installer = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [./hosts/installer/configuration.nix];
      };

      # Hostname aliases, so `nixos-rebuild --flake .` (no #name) picks the
      # right config on each machine — it looks up the current hostname.
      blackeye = self.nixosConfigurations.desktop;
      holodeck = self.nixosConfigurations.mediaserver;
      cargo = self.nixosConfigurations.nas;
      bridge = self.nixosConfigurations.homeserver;
    };

    # Standalone home configs (optional, for `home-manager switch --flake .#user@host`)
    homeConfigurations = {
      "nako@desktop" = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = {inherit inputs;};
        modules =
          homeManagerModules
          ++ [./hosts/desktop/home.nix];
      };
      "nathan@mediaserver" = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = {inherit inputs;};
        modules =
          homeManagerModules
          ++ [./hosts/mediaserver/home.nix];
      };
      "admin@nas" = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = {inherit inputs;};
        modules =
          homeManagerModules
          ++ [./hosts/nas/home.nix];
      };
      "admin@homeserver" = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = {inherit inputs;};
        modules =
          homeManagerModules
          ++ [./hosts/homeserver/home.nix];
      };
    };

    formatter.${system} = pkgs.alejandra;
  };
}
