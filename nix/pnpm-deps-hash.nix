# `fetchPnpmDeps` installs every platform recorded in the lockfile, so the tree it
# produces does not depend on the system that built it: both entries carry the same
# hash. Keep them in step rather than assuming the systems diverge.
{
  x86_64-linux = "sha256-QiENwK+hDzO843NAd61/QI0McieEg/82MBmgXPJ5riM=";
  aarch64-darwin = "sha256-QiENwK+hDzO843NAd61/QI0McieEg/82MBmgXPJ5riM=";
}
