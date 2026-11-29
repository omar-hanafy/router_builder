#!/usr/bin/env bash
# Run from a checked-out release merge. --before-tag applies the same admission
# checks before a maintainer creates the annotated tag.
set -euo pipefail

die() {
  echo "$*" >&2
  exit 1
}

commit=$(git rev-parse HEAD)
grep -Fx 'name: router_builder' pubspec.yaml
version=$(sed -n 's/^version: //p' pubspec.yaml)
[[ -n "$version" ]] || die "Missing runtime version."
tag="router_builder-v$version"
case "${1-}" in
  --before-tag) ;;
  '')
    [[ "$GITHUB_REF" == "refs/tags/$tag" ]] || die "Expected tag $tag."
    [[ $(git cat-file -t "$GITHUB_REF") == tag ]] || die "An annotated tag is required."
    [[ $(git rev-parse "$GITHUB_REF^{commit}") == "$commit" ]] || die "Tag does not identify HEAD."
    ;;
  *) die "Usage: $0 [--before-tag]" ;;
esac

lane=release/runtime
git rev-list --first-parent "origin/$lane" | grep -Fx "$commit" ||
  die "$commit is outside the first-parent history of $lane."
api="repos/${GITHUB_REPOSITORY:?Set the GitHub owner/repository}"
gh api "$api/branches/release%2Fruntime" | jq -e '.protected == true' >/dev/null ||
  die "The runtime release branch must be protected."

pull=$(gh api --paginate --slurp "$api/pulls?state=closed&base=release%2Fruntime&per_page=100" |
  jq -ce --arg sha "$commit" --arg lane "$lane" --arg repo "$GITHUB_REPOSITORY" '
    [ .[][] | select(.merge_commit_sha == $sha and .merged_at != null and
                     .base.ref == $lane and .base.repo.full_name == $repo) ]
    | select(length == 1) | first') ||
  die "Expected one merged release PR for $commit."
number=$(jq -r '.number' <<< "$pull")
head=$(jq -r '.head.sha' <<< "$pull")
merged=$(jq -r '.merged_at' <<< "$pull")

# A solo repository owner cannot approve their own PR. Accept a written review
# in that case, tied to the exact final head and submitted before the merge.
gh api --paginate --slurp "$api/pulls/$number/reviews?per_page=100" |
  jq -e --arg head "$head" --arg merged "$merged" --arg owner "${GITHUB_REPOSITORY%%/*}" '
    [ .[][] | select(.commit_id == $head and .user.login == $owner and
                     .submitted_at != null and .submitted_at <= $merged) ]
    | sort_by(.submitted_at, .id) | last
    | .state == "APPROVED" or (.state == "COMMENTED" and (.body | test("\\S")))' >/dev/null ||
  die "Release PR #$number needs a final-head maintainer review before merge."

workflow=verify-runtime-release.yaml
run=$(gh api --paginate --slurp \
  "$api/actions/workflows/$workflow/runs?event=push&branch=release%2Fruntime&head_sha=$commit&per_page=100" |
  jq -er --arg sha "$commit" --arg lane "$lane" '
    [ .[].workflow_runs[] | select(.head_sha == $sha and .head_branch == $lane and
                                  .event == "push") ]
    | max_by(.id) | select(.conclusion == "success") | .id') ||
  die "No successful $workflow push run for $commit on $lane."
gh api --paginate --slurp "$api/actions/runs/$run/jobs?per_page=100" |
  jq -e '[.[].jobs[] | select(.conclusion == "success") | .name] |
         contains(["Verify the runtime release tree", "Record release verification"])' >/dev/null ||
  die "Run $run did not complete the verification and status reporting jobs."
echo "Verified $tag release merge $commit, reviewed PR #$number ($head), projection run $run."
