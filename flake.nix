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
          phoenix = linuxPkgs.callPackage ./pkgs/phoenix.nix { sources = linuxSources.${linuxSystem}; };
          sunbird-loader = linuxPkgs.callPackage ./pkgs/sunbird-loader.nix {
            loaderSource = linuxPkgs.callPackage ./pkgs/loader-source.nix { inherit loader; };
          };
          sunbird = linuxPkgs.callPackage ./pkgs/sunbird.nix { inherit phoenix sunbird-loader; };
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
        sunbird-loader-android = androidPkgs.callPackage ./pkgs/sunbird-loader-android.nix {
          loaderSource = androidPkgs.callPackage ./pkgs/loader-source.nix { inherit loader; };
          fenix = fenix.packages.${system};
        };
      };

      packages.aarch64-linux = linuxPackages "aarch64-linux";

      packages.${darwinSystem} = rec {
        phoenix = darwinPkgs.callPackage ./pkgs/phoenix-darwin.nix { sources = darwinSources; };
        sunbird-loader = darwinPkgs.callPackage ./pkgs/sunbird-loader-darwin.nix {
          loaderSource = darwinPkgs.callPackage ./pkgs/loader-source.nix { inherit loader; };
        };
        sunbird = darwinPkgs.callPackage ./pkgs/sunbird-darwin.nix { inherit phoenix sunbird-loader; };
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
        else
          { };

      nixosModules.default =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          cfg = config.programs.sunbird;
        in
        {
          options.programs.sunbird = {
            enable = lib.mkEnableOption "Phoenix with the Sunbird loader";
            package = lib.mkOption {
              type = lib.types.package;
              default = self.packages.${pkgs.stdenv.hostPlatform.system}.sunbird;
              defaultText = lib.literalExpression "inputs.phoenix.packages.\${pkgs.stdenv.hostPlatform.system}.sunbird";
              description = "Sunbird package (set to phoenix for the plain client).";
            };
          };
          config = lib.mkIf cfg.enable {
            environment.systemPackages = [ cfg.package ];
            # Stop the client from registering its bare binary as the discord:// handler
            # (see pkgs/sunbird.nix): put our entry at that path in every user's home.
            systemd.user.tmpfiles.rules = [
              "L+ %h/.local/share/applications/${cfg.package.urlHandler} - - - - ${cfg.package}/share/applications/${cfg.package.urlHandler}"
            ];
          };
        };

      homeManagerModules.default =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          cfg = config.programs.sunbird;
          targetSystem = pkgs.stdenv.hostPlatform.system;
          isLinux = pkgs.stdenv.hostPlatform.isLinux;
        in
        {
          options.programs.sunbird = {
            enable = lib.mkEnableOption "Phoenix with the Sunbird loader";
            package = lib.mkOption {
              type = lib.types.package;
              default = self.packages.${targetSystem}.sunbird;
              defaultText = lib.literalExpression "inputs.phoenix.packages.\${pkgs.stdenv.hostPlatform.system}.sunbird";
              description = "Sunbird package (sunbird-mutable for a self-updating loader, phoenix for the plain client).";
            };
            defaultLinkHandler = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Open discord:// links with Sunbird on Linux. Needs xdg.mimeApps.enable,
                which makes Home Manager manage ~/.config/mimeapps.list.
              '';
            };
          };
          config = lib.mkIf cfg.enable (
            lib.mkMerge [
              {
                home.packages = [ cfg.package ];
              }
              (lib.mkIf isLinux {
                # Stop the client from registering its bare binary as the discord:// handler
                # (see pkgs/sunbird.nix). force: replaces the copy the client already wrote.
                xdg.dataFile."applications/${cfg.package.urlHandler}" = {
                  source = "${cfg.package}/share/applications/${cfg.package.urlHandler}";
                  force = true;
                };
                xdg.mimeApps.defaultApplications = lib.mkIf cfg.defaultLinkHandler {
                  "x-scheme-handler/discord" = [ "sunbird.desktop" ];
                };
                assertions = [
                  {
                    assertion = cfg.defaultLinkHandler -> config.xdg.mimeApps.enable;
                    message = "programs.sunbird.defaultLinkHandler needs xdg.mimeApps.enable = true.";
                  }
                ];
              })
            ]
          );
        };
      homeModules.default = self.homeManagerModules.default; # newer HM naming

      formatter.${system} = pkgs.nixfmt;
      formatter.aarch64-linux = nixpkgs.legacyPackages.aarch64-linux.nixfmt;
      formatter.${darwinSystem} = darwinPkgs.nixfmt;
    };
}
