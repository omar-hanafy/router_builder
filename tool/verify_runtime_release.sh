#!/usr/bin/env bash
# Verify a release Git tree using a full-history checkout of trusted main.
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || ( $# -eq 2 && $2 != --current-main ) ]]; then
  echo "Usage: $0 <release-worktree> [--current-main]" >&2
  exit 2
fi
candidate=$(cd "$1" && pwd -P)
trusted=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
marker=HEAD:.github/runtime-source
if [[ $(git -C "$candidate" cat-file -t "$marker") != blob ||
      $(git -C "$candidate" cat-file -s "$marker") != 41 ]]; then
  echo "Expected the runtime source marker to contain a full main commit and newline." >&2
  exit 1
fi
source_sha=$(git -C "$candidate" cat-file blob "$marker")
if [[ ! $source_sha =~ ^[0-9a-f]{40}$ ]] ||
   ! cmp -s <(printf '%s\n' "$source_sha") <(git -C "$candidate" cat-file blob "$marker"); then
  echo "Invalid runtime source marker." >&2
  exit 1
fi

main_sha=$(git -C "$trusted" rev-parse --verify 'refs/remotes/origin/main^{commit}')
if ! git -C "$trusted" rev-list --first-parent "$main_sha" | grep -Fx "$source_sha" >/dev/null; then
  echo "Runtime source $source_sha is outside the first-parent history of main." >&2
  exit 1
fi
if [[ ${2:-} == --current-main && $source_sha != "$main_sha" ]]; then
  echo "Update the release PR to main $main_sha (source marker is $source_sha)." >&2
  exit 1
fi
: "${GITHUB_REPOSITORY:?Set GITHUB_REPOSITORY to the source repository}"
gh api --paginate "repos/$GITHUB_REPOSITORY/commits/$source_sha/pulls" |
  jq -e -s --arg repo "$GITHUB_REPOSITORY" --arg sha "$source_sha" '
    any(.[][]; .base.repo.full_name == $repo and .base.ref == "main"
        and .merged_at != null and .merge_commit_sha == $sha)
  ' >/dev/null || { echo "No merged main PR has merge SHA $source_sha." >&2; exit 1; }

# Only release the source after Pana has read the corrected public default.
main_run=$(gh api --paginate --slurp \
  "repos/$GITHUB_REPOSITORY/actions/workflows/ci.yaml/runs?event=push&branch=main&head_sha=$source_sha" |
  jq -er --arg sha "$source_sha" '[.[].workflow_runs[] | select(.head_sha == $sha and .event == "push" and .head_branch == "main")] | max_by(.id) | select(.conclusion == "success") | .id') ||
  { echo "Missing successful main CI for $source_sha." >&2; exit 1; }
gh api --paginate --slurp "repos/$GITHUB_REPOSITORY/actions/runs/$main_run/jobs?per_page=100" |
  jq -e '[.[].jobs[] | select(.conclusion == "success") | .name] |
    contains(["router_builder (runtime)", "router_builder_generator (latest)"])' >/dev/null ||
  { echo "Runtime and generator package checks must pass on main." >&2; exit 1; }

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
# Run the tools that were reviewed with this particular source revision.
git clone --quiet --local --shared --no-checkout "$trusted" "$scratch/source"
git -C "$scratch/source" switch --quiet --detach "$source_sha"
"$scratch/source/tool/stage_runtime_archive.sh" "$source_sha" "$scratch/canonical.tar.gz"
"$scratch/source/tool/verify_runtime_projection.sh" "$source_sha" "$scratch/canonical.tar.gz" \
  "$candidate" "$scratch/release.tar.gz"

# Detect main advancing while the PR's hosted example was running.
if [[ ${2:-} == --current-main ]]; then
  current_main=$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/main" --jq '.object.sha')
  if [[ $source_sha != "$current_main" ]]; then
    echo "Main advanced to $current_main during verification. Update the release PR." >&2
    exit 1
  fi
fi
echo "Verified runtime release $(git -C "$candidate" rev-parse HEAD) from main $source_sha."
