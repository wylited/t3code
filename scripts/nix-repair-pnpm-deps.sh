#!/usr/bin/env bash
# Repairs nix/pnpm-deps-hash.nix after a dependency change.
#
# Nix reports a fixed-output hash mismatch as `got: sha256-...`. This script
# captures that hash, rewrites the entry for the current system, and rebuilds.
# With --commit it commits the repaired hash and pushes, rebasing and retrying if
# the branch moved while the build ran, and treating a repair that landed
# upstream first as success instead of a conflict.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/nix-repair-pnpm-deps.sh [--from-log FILE] [--commit] [--no-push]

  --from-log  Read the got-hash from a build log that already failed on a
              mismatch, instead of rebuilding pnpmDeps to reproduce it.
  --commit    Commit the repaired hash. Pushes unless --no-push is given.
  --no-push   With --commit, stop after committing.

Environment:
  ATTRIBUTE   Flake attribute to build (default: pnpmDeps)
  SYSTEM      System to repair (default: the current Nix system)
EOF
}

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo_root"

hash_file=nix/pnpm-deps-hash.nix
attribute=${ATTRIBUTE:-pnpmDeps}
system=${SYSTEM:-$(nix eval --impure --raw --expr builtins.currentSystem)}
commit=false
push=true
from_log=""

while [ $# -gt 0 ]; do
  case "$1" in
    --from-log)
      if [ $# -lt 2 ]; then
        echo "error: --from-log needs a file" >&2
        exit 2
      fi
      from_log=$2
      shift
      ;;
    --commit) commit=true ;;
    --no-push) push=false ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

log=$(mktemp "${TMPDIR:-/tmp}/nix-repair.XXXXXX")
plain_log=$(mktemp "${TMPDIR:-/tmp}/nix-repair-plain.XXXXXX")
trap 'rm -f "$log" "$plain_log"' EXIT

build() {
  nix build ".#${attribute}" --no-link --print-build-logs 2>&1 | tee "$log"
}

if [ -n "$from_log" ]; then
  if [ ! -f "$from_log" ]; then
    echo "error: $from_log does not exist" >&2
    exit 1
  fi
  cp "$from_log" "$log"
elif build; then
  echo "The pnpm dependency hash for ${system} is already correct."
  exit 0
fi

# Strip ANSI colors before matching; Nix colors the mismatch when stdout is a TTY.
# $'...' embeds a literal ESC so the pattern works with both GNU and BSD sed.
sed $'s/\x1b\\[[0-9;]*m//g' "$log" > "$plain_log"
hash=$(
  sed -n 's/.*got: *\(sha256-[A-Za-z0-9+/=]*\).*/\1/p' "$plain_log" \
    | tail -n 1
)
if [ -z "$hash" ]; then
  echo "error: the build failed for a reason other than a pnpm dependency hash mismatch" >&2
  exit 1
fi

echo "pnpm dependency hash for ${system}: ${hash}"
echo "rewriting ${hash_file}"

if ! awk -v sys="$system" -v hash="$hash" '
  BEGIN { found = 0 }
  $0 ~ "^[[:space:]]*" sys "[[:space:]]*=" {
    sub(/"[^"]*"/, "\"" hash "\"")
    found = 1
  }
  { print }
  END { if (!found) exit 1 }
' "$hash_file" > "$hash_file.tmp"; then
  rm -f "$hash_file.tmp"
  echo "error: no ${system} entry in ${hash_file}" >&2
  exit 1
fi
mv "$hash_file.tmp" "$hash_file"

if ! build; then
  echo "error: the build still fails with the repaired hash; leaving ${hash_file} updated" >&2
  exit 1
fi

if ! $commit; then
  echo "Updated ${hash_file}. Re-run with --commit to commit and push it."
  exit 0
fi

git add "$hash_file"
if git diff --cached --quiet; then
  echo "No hash change to commit."
  exit 0
fi

# CI runners have no git identity; keep a developer's own when one is configured.
if [ -z "$(git config user.email || true)" ]; then
  git config user.name "github-actions[bot]"
  git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
fi

# [skip ci] keeps the repair from queueing a run that would only re-read the file
# it just wrote; the run that pushed it carries on and builds the repaired tree.
git commit -m "chore(nix): update pnpmDeps hash for ${system} [skip ci]" -m \
  "Nix reported a fixed-output hash mismatch after a dependency change; this is the hash it built."

if ! $push; then
  echo "Committed without pushing."
  exit 0
fi

branch=$(git rev-parse --abbrev-ref HEAD)
if [ "$branch" = "HEAD" ]; then
  echo "error: refusing to push a detached HEAD" >&2
  exit 1
fi

# True when the branch already carries this hash for this system, which means
# another run repaired it first and this commit is redundant.
origin_has_repair() {
  git show "origin/${branch}:${hash_file}" 2>/dev/null | awk -v sys="$system" -v hash="$hash" '
    $0 ~ "^[[:space:]]*" sys "[[:space:]]*=" { if (index($0, hash) > 0) found = 1 }
    END { exit !found }
  '
}

for attempt in 1 2 3; do
  if git push origin "HEAD:${branch}"; then
    echo "Pushed the hash repair to ${branch}."
    exit 0
  fi
  echo "push rejected; fetching origin/${branch} (attempt ${attempt})" >&2
  git fetch origin "$branch"
  if origin_has_repair; then
    git reset --hard "origin/${branch}" >/dev/null
    echo "origin/${branch} already carries ${hash} for ${system}; nothing to push."
    exit 0
  fi
  if ! git rebase "origin/${branch}"; then
    git rebase --abort || true
    echo "error: could not rebase the hash repair onto origin/${branch}; set ${system} in ${hash_file} to ${hash} by hand" >&2
    exit 1
  fi
done

echo "error: could not push the hash repair after 3 attempts" >&2
exit 1
