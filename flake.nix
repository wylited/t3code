{
  description = "T3 Code CLI, server and desktop app";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];
      eachSystem =
        f: nixpkgs.lib.genAttrs systems (system: f (import nixpkgs { inherit system; }));
      # One version for every package, taken from the server package that ships it.
      version = (builtins.fromJSON (builtins.readFile ./apps/server/package.json)).version;
      pnpmDepsHashes = import ./nix/pnpm-deps-hash.nix;
    in
    {
      packages = eachSystem (
        pkgs:
        let
          system = pkgs.stdenv.hostPlatform.system;
          # The repo pins pnpm in packageManager; nixpkgs may lag a patch release,
          # and pnpm compares catalog specifiers differently across versions.
          pnpm = pkgs.pnpm.overrideAttrs (old: {
            version = "12.26.0";
            src = pkgs.fetchurl {
              url = "https://registry.npmjs.org/pnpm/-/pnpm-12.26.0.tgz";
              hash = "sha256-Tv9O5LFESX8N+Z2CLnqg06VG/ViAutFVqHNlvHYX7WQ=";
            };
          });
          sources = import ./nix/source.nix {
            lib = pkgs.lib;
            root = ./.;
          };
          pnpmDeps = pkgs.fetchPnpmDeps {
            pname = "t3code";
            inherit pnpm version;
            src = sources.deps;
            hash = pnpmDepsHashes.${system};
            fetcherVersion = 5;
            # A superset of what either derivation installs, so the shared store
            # has every workspace the CLI and desktop offline installs link.
            pnpmWorkspaces = [
              "t3..."
              "@t3tools/web..."
              "@t3tools/desktop..."
            ];
          };
          t3 = pkgs.callPackage ./nix/t3.nix {
            src = sources.build;
            inherit pnpm pnpmDeps version;
          };
          t3code-desktop = pkgs.callPackage ./nix/desktop.nix {
            src = sources.build;
            inherit pnpm pnpmDeps version;
          };
        in
        { inherit t3 pnpmDeps; } // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin { inherit t3code-desktop; }
      );

      checks = eachSystem (
        pkgs:
        let
          system = pkgs.stdenv.hostPlatform.system;
          packages = self.packages.${system};
        in
        {
          build =
            if pkgs.stdenv.hostPlatform.isDarwin then
              pkgs.runCommand "t3code-build-check" { } ''
                test -x ${packages.t3}/bin/t3
                test -d ${packages.t3code-desktop}/Applications
                touch $out
              ''
            else
              packages.t3;
        }
      );

      devShells = eachSystem (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.nix
            pkgs.git
            pkgs.jq
          ];
        };
      });
    };
}
