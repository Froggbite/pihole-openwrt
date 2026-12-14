#!/bin/bash
# Find the finished build of main for this commit, and download its packages.
#
#   find-main-build.sh SHA ARTIFACT DEST
#
# Uses gh (GH_TOKEN, GITHUB_REPOSITORY). Exit 0: the packages are in DEST
# and the run id is printed as "run=<id>". Exit 1: nothing reusable was
# found (the reason is printed), and the caller builds instead.
#
# Only a run that this repository's build.yml made for a push to main, for
# exactly this commit, and that succeeded, is accepted: pull-request runs
# (even from a branch called main) and runs of other workflows never are.

set -u
WORKFLOW=".github/workflows/build.yml"
WAIT_MINUTES="${WAIT_MINUTES:-40}"
SHA="${1:-}"

none() { echo "No reusable build: $*"; exit 1; }

# Accept a run only if every field says: push to main, this commit, this repo
run_is_trusted() { # JSON of one run on stdin
	jq -e --arg sha "$SHA" --arg repo "$GITHUB_REPOSITORY" --arg wf "$WORKFLOW" '
		.event == "push" and .head_branch == "main" and .head_sha == $sha
		and .head_repository.full_name == $repo and .repository.full_name == $repo
		and .path == $wf' >/dev/null
}
# Test hook: find-main-build.sh --check-run SHA < run.json
[ "$SHA" = "--check-run" ] && { SHA="$2"; run_is_trusted; exit; }
ARTIFACT="$2" DEST="$3"

newest_run() {
	gh api -X GET "repos/$GITHUB_REPOSITORY/actions/workflows/build.yml/runs" \
		-f head_sha="$SHA" -f event=push -f branch=main -f per_page=5 \
		--jq '.workflow_runs | sort_by(.run_number) | last // empty'
}

run="$(newest_run)" || none "the GitHub API did not answer"
[ -n "$run" ] || none "main has no build for $SHA"

# The tag may be pushed while main is still building: wait for that run
for _ in $(seq "$WAIT_MINUTES"); do
	[ "$(jq -r .status <<<"$run")" = completed ] && break
	echo "Waiting for main's build $(jq -r .id <<<"$run") to finish..."
	sleep 60
	run="$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$(jq -r .id <<<"$run")")" || none "the GitHub API did not answer"
done

id="$(jq -r .id <<<"$run")"
[ "$(jq -r .status <<<"$run")" = completed ] || none "main's build $id did not finish within $WAIT_MINUTES minutes"
[ "$(jq -r .conclusion <<<"$run")" = success ] || none "main's build $id ended with: $(jq -r .conclusion <<<"$run")"
run_is_trusted <<<"$run" || none "run $id is not a push build of main for $SHA"

rm -rf "$DEST"
gh run download "$id" -R "$GITHUB_REPOSITORY" -n "$ARTIFACT" -D "$DEST" ||
	none "the packages of run $id could not be downloaded (expired after 90 days?)"
echo "run=$id"
