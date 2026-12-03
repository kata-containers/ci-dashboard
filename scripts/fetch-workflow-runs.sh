#!/usr/bin/env bash
# Fetch all runs of a workflow and print them as a JSON array.
#
# Usage: fetch-workflow-runs.sh <owner/repo> <workflow-file> [query-string]
#   e.g. fetch-workflow-runs.sh kata-containers/kata-containers ci-nightly.yaml \
#          "?created=>2026-11-23"
#
# - Retries on failure so a transient error cannot silently truncate the data
#   (an unguarded 'gh api --paginate | jq' pipeline exits with jq's status and
#   happily emits a partial list).
# - Drops anything without an "id" (e.g. an error body printed by gh).
# - Exits non-zero on persistent failure so incomplete data is never committed;
#   the next scheduled run refetches the full window and heals the dashboard.
set -uo pipefail

repo="$1"
workflow="$2"
query="${3:-}"

tmp="$(mktemp)"
out="$(mktemp)"
trap 'rm -f "$tmp" "$out"' EXIT

for attempt in 1 2 3; do
  if gh api \
      -H "Accept: application/vnd.github+json" \
      --paginate \
      "repos/${repo}/actions/workflows/${workflow}/runs${query}" \
      --jq '.workflow_runs[] | select(.id != null)' > "$tmp" \
     && jq -s '.' "$tmp" > "$out"; then
    cat "$out"
    exit 0
  fi
  echo "::warning::Fetching runs for ${repo} workflow ${workflow} failed (attempt ${attempt}/3)" >&2
  if [ "$attempt" -lt 3 ]; then
    sleep $((attempt * 5))
  fi
done

echo "::error::Giving up fetching runs for ${repo} workflow ${workflow}; failing so incomplete data is not committed" >&2
exit 1
