{
  lib,
  root,
}:
let
  # Dependency-only source: the pnpm fetcher's hash must not move when product
  # source changes, so it sees manifests, the lockfile, workspace config, and patches.
  dependencySource = lib.fileset.toSource {
    root = root;
    fileset = lib.fileset.difference
      (lib.fileset.unions [
        (root + "/pnpm-lock.yaml")
        (root + "/pnpm-workspace.yaml")
        (root + "/.pnpmfile.cjs")
        (lib.fileset.maybeMissing (root + "/.npmrc"))
        (lib.fileset.maybeMissing (root + "/patches"))
        # pnpm resolves file: dependencies from the store even when their
        # workspace is filtered out, so local tarballs must be in this source.
        (lib.fileset.fileFilter (file: lib.hasSuffix ".tgz" file.name) root)
        (lib.fileset.fileFilter (file: file.name == "package.json") root)
      ])
      # A local install in the source tree must not change the dependency hash.
      (lib.fileset.maybeMissing (root + "/node_modules"));
  };

  # Build source: everything the Node builds read, without local installs or outputs.
  buildSource = lib.cleanSourceWith {
    src = root;
    filter =
      path: _type:
      let
        base = baseNameOf path;
        relative = lib.removePrefix (toString root + "/") (toString path);
      in
      !(builtins.elem base [
        ".git"
        "node_modules"
        "dist"
        "dist-electron"
        ".vite-plus"
        ".repos"
        ".t3"
        "release"
        ".task-cache.json"
      ])
      && !(lib.hasSuffix ".tsbuildinfo" base)
      && !(base == "result" || lib.hasPrefix "result-" base)
      && !(lib.hasPrefix "apps/mobile/" relative)
      && !(lib.hasPrefix "apps/mobile-nitro/" relative);
  };
in
{
  deps = dependencySource;
  build = buildSource;
}
