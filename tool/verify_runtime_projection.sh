#!/usr/bin/env bash
# Check the tracked release tree, then package its pristine checkout just as
# the official publisher does and validate the exact files it would upload.
set -euo pipefail

if [[ $# -ne 4 ]]; then
  echo "Usage: $0 <source-revision> <canonical.tar.gz> <release-worktree> <new-output.tar.gz>" >&2
  exit 2
fi

repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
source_commit=$(git -C "$repo" rev-parse --verify --end-of-options "$1^{commit}")
canonical=$2
release=$3
output=$4
if [[ -e "$output" || -L "$output" ]]; then
  echo "Archive destination already exists: $output" >&2
  exit 1
fi

# Verify data from the commit, including when the caller has a --no-checkout
# worktree. Materialize only the commit whose complete tree passed this check.
release_commit=$(git -C "$release" rev-parse --verify HEAD)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
scratch=$(cd "$scratch" && pwd -P)
git init --quiet "$scratch/release"
git -C "$scratch/release" fetch --quiet --depth=1 "$(cd "$release" && pwd -P)" "$release_commit"
git -C "$scratch/release" update-ref --no-deref HEAD FETCH_HEAD
python3 "$repo/tool/prepare_runtime_release.py" --check "$source_commit" "$canonical" "$scratch/release"
git -C "$scratch/release" read-tree -m -u HEAD
archive="$scratch/package.tar.gz"
(
  cd "$scratch/release"
  dart pub publish --to-archive="$archive" --skip-validation --directory=.
)
python3 "$repo/tool/compare_package_archives.py" "$canonical" "$archive"
(
  cd "$scratch/release"
  dart pub get
  dart pub publish --dry-run
)

mv -n "$archive" "$output"
if [[ -e "$archive" ]]; then
  echo "Archive destination already exists: $output" >&2
  exit 1
fi
echo "Verified $output from release $release_commit against source $source_commit."
