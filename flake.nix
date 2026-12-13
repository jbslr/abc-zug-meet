{
  description = "Jitsi Meet for ABC-Zug: Keycloak login, guests may only join existing rooms";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      sops-nix,
    }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      # Jitsi Meet is flagged insecure in nixpkgs because it bundles libolm
      # (used only for its optional end-to-end encryption). Allowed here so the
      # flake's own package outputs and checks evaluate. A host that imports
      # the module has to allow it as well, see README.md.
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config.allowInsecurePredicate = pkg: lib.getName pkg == "jitsi-meet";
        };

      forAllSystems = f: lib.genAttrs systems (system: f (pkgsFor system));
    in
    {
      nixosModules = {
        abc-zug-jitsi = ./module.nix;
        default = self.nixosModules.abc-zug-jitsi;
      };

      packages = forAllSystems (pkgs: rec {
        jitsi-keycloak-adapter = pkgs.callPackage ./pkgs/jitsi-keycloak-adapter.nix { };
        jitsi-meet-branded = pkgs.callPackage ./pkgs/jitsi-meet-branded.nix {
          inherit jitsi-keycloak-adapter;
        };
        default = jitsi-meet-branded;
      });

      # The production host. Deploy with
      #   nixos-rebuild switch --flake .#meet \
      #     --target-host root@meet.abc-zug.info --build-host root@meet.abc-zug.info
      nixosConfigurations.meet = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit self; }; # for the auto-upgrade source
        modules = [
          ./hosts/meet/configuration.nix
          self.nixosModules.default
          sops-nix.nixosModules.sops
        ];
      };

      checks = lib.recursiveUpdate (forAllSystems (pkgs: {
        vm = pkgs.testers.runNixOSTest (import ./tests/vm.nix { inherit self; });
      })) { x86_64-linux.meet-toplevel = self.nixosConfigurations.meet.config.system.build.toplevel; };

      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);
    };
}
