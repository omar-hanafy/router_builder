#!/usr/bin/env bash
# Run Pana against the public repository or a prospective default-branch commit.
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 <package-directory> [candidate-git-revision]" >&2
  exit 2
fi

repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
cd "$1"
if [[ -n "${2:-}" ]]; then
  revision=$(git -C "$repo" rev-parse --verify --end-of-options "$2^{commit}")
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  git init --bare --quiet --initial-branch=main "$scratch/repository.git"
  git -C "$scratch/repository.git" fetch --quiet --depth=1 "$repo" "$revision:refs/heads/main"

  # Pana creates its own clone and reads every pubspec from its default branch
  # with git show. Give that clone the PR merge result as its default branch.
  url=https://github.com/omar-hanafy/router_builder
  git config --file "$scratch/pana.gitconfig" "url.file://$scratch/repository.git.insteadOf" "$url"
  export GIT_CONFIG_COUNT=1
  export GIT_CONFIG_KEY_0="includeIf.hasconfig:remote.*.url:$url.path"
  export GIT_CONFIG_VALUE_0="$scratch/pana.gitconfig"
  echo "Checking Pana repository metadata with $revision as main."
fi

"${PUB_CACHE:-$HOME/.pub-cache}/bin/pana" --exit-code-threshold 0 .
