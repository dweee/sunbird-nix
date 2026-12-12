{
  description = "Phoenix with the Sunbird loader built from source, packaged for NixOS (x86_64 and aarch64) and Apple Silicon macOS";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Only the Android loader uses it: nixpkgs has no prebuilt Android Rust std.
    fenix = {
      url = "github:nix-community/fenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      fenix,
    }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true; # Phoenix is an unfree binary
      };
      # Phoenix is pinned per architecture; the loader source is shared.
      linuxSources = {
        x86_64-linux = builtins.fromJSON (builtins.readFile ./sources.json);
        aarch64-linux = builtins.fromJSON (builtins.readFile ./sources-linux-aarch64.json);
      };
      linuxPackages =
        linuxSystem:
        let
          linuxPkgs = import nixpkgs {
            system = linuxSystem;
            config.allowUnfree = true;
          };
        in
        rec {
          phoenix = linuxPkgs.callPackage ./packages/phoenix.nix { sources = linuxSources.${linuxSystem}; };
          sunbird-loader = linuxPkgs.callPackage ./packages/sunbird-loader.nix {
            loaderSource = linuxPkgs.callPackage ./packages/loader-source.nix { inherit loader; };
          };
          sunbird = linuxPkgs.callPackage ./packages/sunbird.nix { inherit phoenix sunbird-loader; };
          sunbird-mutable = sunbird.override { loaderMode = "mutable"; };
          default = sunbird;
        };
      linuxApps = linuxSystem: {
        default = {
          type = "app";
          program = "${self.packages.${linuxSystem}.sunbird}/bin/sunbird";
        };
        gate-only = {
          type = "app";
          program = "${self.packages.${linuxSystem}.sunbird}/bin/sunbird-gate-only";
        };
        phoenix = {
          type = "app";
          program = "${self.packages.${linuxSystem}.phoenix}/bin/phoenix";
        };
      };
      loader = builtins.fromJSON (builtins.readFile ./sources-loader.json);
      # The Android NDK is distributed under the Android SDK license, which
      # nixpkgs requires accepting explicitly (as upstream's flake does).
      androidPkgs = import nixpkgs {
        inherit system;
        config = {
          allowUnfree = true;
          android_sdk.accept_license = true;
        };
      };

      darwinSystem = "aarch64-darwin";
      darwinPkgs = import nixpkgs {
        system = darwinSystem;
        config.allowUnfree = true;
      };
      darwinSources = builtins.fromJSON (builtins.readFile ./sources-darwin.json);
    in
    {
      packages.${system} = linuxPackages system // {
        # A static release binary that only exists for x86_64-linux.
        phoenix-overlay-toggler = pkgs.callPackage ./packages/phoenix-overlay-toggler.nix {
          sources = builtins.fromJSON (builtins.readFile ./sources-toggler.json);
        };
        sunbird-loader-android = androidPkgs.callPackage ./packages/sunbird-loader-android.nix {
          loaderSource = androidPkgs.callPackage ./packages/loader-source.nix { inherit loader; };
          fenix = fenix.packages.${system};
        };
      };

      packages.aarch64-linux = linuxPackages "aarch64-linux";

      packages.${darwinSystem} = rec {
        phoenix = darwinPkgs.callPackage ./packages/phoenix-darwin.nix { sources = darwinSources; };
        sunbird-loader = darwinPkgs.callPackage ./packages/sunbird-loader-darwin.nix {
          loaderSource = darwinPkgs.callPackage ./packages/loader-source.nix { inherit loader; };
        };
        sunbird = darwinPkgs.callPackage ./packages/sunbird-darwin.nix { inherit phoenix sunbird-loader; };
        sunbird-mutable = sunbird.override { loaderMode = "mutable"; };
        default = sunbird;
      };

      apps.${system} = linuxApps system;
      apps.aarch64-linux = linuxApps "aarch64-linux";

      apps.${darwinSystem} = {
        default = {
          type = "app";
          program = "${self.packages.${darwinSystem}.sunbird}/bin/sunbird";
        };
        gate-only = {
          type = "app";
          program = "${self.packages.${darwinSystem}.sunbird}/bin/sunbird-gate-only";
        };
        phoenix = {
          type = "app";
          program = "${self.packages.${darwinSystem}.phoenix}/bin/phoenix";
        };
      };

      overlays.default =
        final: prev:
        let
          targetSystem = prev.stdenv.hostPlatform.system;
        in
        if self.packages ? ${targetSystem} then
          {
            inherit (self.packages.${targetSystem})
              phoenix
              sunbird-loader
              sunbird
              sunbird-mutable
              ;
          }
          // prev.lib.optionalAttrs (self.packages.${targetSystem} ? phoenix-overlay-toggler) {
            inherit (self.packages.${targetSystem}) phoenix-overlay-toggler;
          }
        else
          { };

      nixosModules.default = import ./nix/nixos/sunbird.nix self;

      homeManagerModules.default = import ./nix/home-manager/sunbird.nix self;
      homeModules.default = self.homeManagerModules.default; # newer HM naming

      formatter.${system} = pkgs.nixfmt;
      formatter.aarch64-linux = nixpkgs.legacyPackages.aarch64-linux.nixfmt;
      formatter.${darwinSystem} = darwinPkgs.nixfmt;
    };
}
