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
          # nixpkgs may lag the pnpm the repo pins in packageManager, and pnpm
          # compares catalog specifiers literally across versions. The tarball
          # is the JS distribution; no Rust side is needed to install a lockfile.
          pnpmNative =
            if pkgs.stdenv.hostPlatform.isLinux then
              {
                package = "@pnpm/exe.linux-x64";
                src = pkgs.fetchurl {
                  url = "https://registry.npmjs.org/@pnpm/exe.linux-x64/-/exe.linux-x64-12.26.0.tgz";
                  hash = "sha256-Zy9oQsxn8hQbHUUvRW2NyyYtCR5Gca+qPGEmZ4BuVM4=";
                };
              }
            else
              {
                package = "@pnpm/exe.darwin-arm64";
                src = pkgs.fetchurl {
                  url = "https://registry.npmjs.org/@pnpm/exe.darwin-arm64/-/exe.darwin-arm64-12.26.0.tgz";
                  hash = "sha256-5M85mVHWFm6YQ79QwHqROcW1968CPfzxgbaJgJwPjDo=";
                };
              };
          pnpm = pkgs.stdenvNoCC.mkDerivation {
            pname = "pnpm";
            version = "12.26.0";
            src = pkgs.fetchurl {
              url = "https://registry.npmjs.org/pnpm/-/pnpm-12.26.0.tgz";
              hash = "sha256-Tv9O5LFESX8N+Z2CLnqg06VG/ViAutFVqHNlvHYX7WQ=";
            };
            nativeBuildInputs = [
              pkgs.makeWrapper
            ] ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.autoPatchelfHook ];
            buildInputs = pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [
              pkgs.stdenv.cc.cc.lib
            ];
            installPhase = ''
              runHook preInstall
              mkdir -p $out/libexec/pnpm $out/bin
              cp -R . $out/libexec/pnpm
              chmod -R u+w $out/libexec/pnpm
              mkdir -p $out/libexec/pnpm/node_modules/${pnpmNative.package}
              tar -xzf ${pnpmNative.src} \
                -C $out/libexec/pnpm/node_modules/${pnpmNative.package} \
                --strip-components=1
              makeWrapper ${pkgs.nodejs}/bin/node $out/bin/pnpm \
                --add-flags $out/libexec/pnpm/bin/pnpm.mjs
              if [ -f $out/libexec/pnpm/bin/pnpx.mjs ]; then
                ln -s pnpm $out/bin/pnpx
              fi
              runHook postInstall
            '';
            passthru = { nodejs-slim = pkgs.nodejs-slim; };
          };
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
              "@t3tools/scripts..."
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
