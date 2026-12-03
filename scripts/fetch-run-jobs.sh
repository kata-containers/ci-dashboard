#!/usr/bin/env bash
# Fetch all jobs (all attempts) for a workflow run and print them as a JSON array.
#
# Usage: fetch-run-jobs.sh <owner/repo> <run_id> [extra-json-object]
#
# - Uses per_page=50: the GitHub API consistently returns HTTP 502 for some
#   large runs (e.g. 250+ jobs) when per_page=100 is used.
# - Retries on failure so a transient error cannot silently truncate the data.
# - Drops anything without an "id" (e.g. an error body printed by gh).
# - On persistent failure, emits a workflow warning and prints an empty array.
set -uo pipefail

repo="$1"
run_id="$2"
extra="${3:-}"
[ -z "$extra" ] && extra='{}'

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

for attempt in 1 2 3; do
  if gh api \
      -H "Accept: application/vnd.github+json" \
      --paginate \
      "repos/${repo}/actions/runs/${run_id}/jobs?per_page=50&filter=all" \
      --jq '.jobs[]' > "$tmp"; then
    jq -s --arg run_id "$run_id" --argjson extra "$extra" \
      '[.[] | select(.id != null) | . + {workflow_run_id: $run_id} + $extra]' "$tmp"
    exit 0
  fi
  echo "::warning::Fetching jobs for ${repo} run ${run_id} failed (attempt ${attempt}/3)" >&2
  sleep $((attempt * 5))
done

echo "::warning::Giving up fetching jobs for ${repo} run ${run_id}; its data will be missing" >&2
echo '[]'
