{
  pkgs,
  lib,
  src,
  pnpmDeps,
  version,
  pnpm,
}:
pkgs.stdenv.mkDerivation (finalAttrs: {
  pname = "t3code-desktop";
  inherit version src;

  pnpmDeps = pnpmDeps;
  pnpmWorkspaces = [
    "@t3tools/desktop..."
    "t3..."
    "@t3tools/web..."
  ];

  nativeBuildInputs = [
    pkgs.nodejs_26
    pkgs.pnpm
    pkgs.pnpmConfigHook
  ];

  buildInputs = [ pkgs.electron ];

  # The lockfile records resolved versions for some catalog specifiers, which a
  # frozen install rejects; the pnpm fetcher installs with --force for the same
  # reason.
  prePnpmInstall = ''
    pnpmInstallFlags+=(--force)
  '';

  buildPhase = ''
    runHook preBuild
    export APP_VERSION=${lib.escapeShellArg version}
    export T3CODE_TELEMETRY_CHANNEL=dev
    export CI=true
    pnpm exec vp run --filter @t3tools/desktop build:bundle
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    app="$out/Applications/T3 Code.app"
    mkdir -p "$out/Applications"

    electronApp="${pkgs.electron}/Applications/Electron.app"
    if [ ! -d "$electronApp" ]; then electronApp="${pkgs.electron}/Electron.app"; fi
    cp -R "$electronApp" "$app"
    chmod -R u+w "$app"
    rm -rf "$app/Contents/Resources/app" "$app/Contents/Resources/default_app.asar"

    mkdir -p "$app/Contents/Resources/app"
    cat > "$app/Contents/Resources/app/package.json" <<EOF
    {
      "name": "t3code",
      "productName": "T3 Code",
      "version": "${version}",
      "main": "apps/desktop/dist-electron/boot.cjs"
    }
    EOF

    # The desktop main process treats Resources/app as the repo root: the server
    # entry and its web client sit under apps/server/dist, and each package keeps
    # its own production node_modules beside it.
    pnpm --filter @t3tools/desktop --prod --offline deploy --legacy "$app/apps/desktop"
    pnpm --filter t3 --prod --offline deploy --legacy "$app/apps/server"

    plutil -replace CFBundleName -string "T3 Code" "$app/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "T3 Code" "$app/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string "com.t3tools.t3code" "$app/Contents/Info.plist"

    if [ -f apps/desktop/prod-resources/icon.icns ]; then
      cp apps/desktop/prod-resources/icon.icns "$app/Contents/Resources/icon.icns"
      plutil -replace CFBundleIconFile -string "icon.icns" "$app/Contents/Info.plist"
    fi

    # A packaged electron-updater feed would let the app replace its Nix store
    # closure. The package manager owns the version, so the app ships without one.
    rm -f "$app/Contents/Resources/app-update.yml"

    runHook postInstall
  '';

  meta = {
    description = "T3 Code desktop app";
    homepage = "https://t3code.org";
    license = lib.licenses.mit;
    platforms = [ "aarch64-darwin" ];
  };
})
