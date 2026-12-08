{
  pkgs,
  lib,
  src,
  pnpmDeps,
  version,
}:
pkgs.stdenv.mkDerivation (finalAttrs: {
  pname = "t3";
  inherit version src;

  pnpmDeps = pnpmDeps;
  pnpmWorkspaces = [
    "t3..."
    "@t3tools/web..."
  ];

  # The lockfile may carry a catalog specifier nixpkgs' pnpm reads literally.
  prePnpmInstall = ''
    pnpmInstallFlags+=(--fix-lockfile)
  '';

  nativeBuildInputs = [
    pkgs.nodejs_26
    pkgs.pnpm
    pkgs.pnpmConfigHook
    pkgs.makeWrapper
  ];

  buildPhase = ''
    runHook preBuild
    export APP_VERSION=${lib.escapeShellArg version}
    export T3CODE_TELEMETRY_CHANNEL=dev
    export CI=true
    pnpm exec vp run --filter @t3tools/web build
    pnpm exec vp run --filter t3 build
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib
    pnpm --filter t3 --prod --offline deploy --legacy $out/lib/t3
    mkdir -p $out/bin
    makeWrapper ${pkgs.nodejs_26}/bin/node $out/bin/t3 \
      --add-flags "$out/lib/t3/dist/bin.mjs" \
      --set-default T3CODE_TELEMETRY_CHANNEL dev
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    $out/bin/t3 --version
    runHook postInstallCheck
  '';

  meta = {
    description = "T3 Code CLI and server";
    homepage = "https://t3code.org";
    license = lib.licenses.mit;
    mainProgram = "t3";
    platforms = [
      "x86_64-linux"
      "aarch64-darwin"
    ];
  };
})
