{
  description = "Jitsi Meet for ABC-Zug: Keycloak login, guests may only join existing rooms";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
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

      checks = forAllSystems (pkgs: {
        vm = pkgs.testers.runNixOSTest (import ./tests/vm.nix { inherit self; });
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);
    };
}
