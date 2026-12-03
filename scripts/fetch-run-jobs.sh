#!/usr/bin/env bash
# Fetch all jobs (all attempts) for a workflow run and print them as a JSON array.
#
# Usage: fetch-run-jobs.sh <owner/repo> <run_id> [extra-json-object]
#
# - Uses per_page=50: the GitHub API consistently returns HTTP 502 for some
#   large runs (e.g. 250+ jobs) when per_page=100 is used.
# - Retries on failure so a transient error cannot silently truncate the data.
# - Drops anything without an "id" (e.g. an error body printed by gh).
# - Exits non-zero on persistent failure so incomplete data is never committed;
#   the next scheduled run refetches the full window and heals the dashboard.
set -uo pipefail

repo="$1"
run_id="$2"
extra="${3:-}"
[ -z "$extra" ] && extra='{}'

tmp="$(mktemp)"
out="$(mktemp)"
trap 'rm -f "$tmp" "$out"' EXIT

for attempt in 1 2 3; do
  if gh api \
      -H "Accept: application/vnd.github+json" \
      --paginate \
      "repos/${repo}/actions/runs/${run_id}/jobs?per_page=50&filter=all" \
      --jq '.jobs[]' > "$tmp" \
     && jq -s --arg run_id "$run_id" --argjson extra "$extra" \
          '[.[] | select(.id != null) | . + {workflow_run_id: $run_id} + $extra]' \
          "$tmp" > "$out"; then
    cat "$out"
    exit 0
  fi
  echo "::warning::Fetching jobs for ${repo} run ${run_id} failed (attempt ${attempt}/3)" >&2
  if [ "$attempt" -lt 3 ]; then
    sleep $((attempt * 5))
  fi
done

echo "::error::Giving up fetching jobs for ${repo} run ${run_id}; failing so incomplete data is not committed" >&2
exit 1
