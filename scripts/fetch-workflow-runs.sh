#!/usr/bin/env bash
# Fetch all runs of a workflow and print them as a JSON array.
#
# Usage: fetch-workflow-runs.sh <owner/repo> <workflow-file> [query-string]
#   e.g. fetch-workflow-runs.sh kata-containers/kata-containers ci-nightly.yaml \
#          "?created=>2026-11-23"
#
# - Paginates manually and retries each page individually with backoff:
#   transient API errors come in minutes-long spells, and 'gh api --paginate'
#   aborts the whole fetch when any single page fails (see fetch-run-jobs.sh
#   for the gory details). Before per-page retries existed, an unguarded
#   'gh api --paginate | jq' pipeline also exited with jq's status and
#   happily emitted a partial list.
# - Drops anything without an "id" (e.g. an error body printed by gh).
# - Exits non-zero on persistent failure so incomplete data is never committed;
#   the next scheduled run refetches the full window and heals the dashboard.
set -uo pipefail

repo="$1"
workflow="$2"
query="${3:-}"
if [ -n "$query" ]; then
  query="${query}&"
else
  query="?"
fi

runs="$(mktemp)"
page_json="$(mktemp)"
trap 'rm -f "$runs" "$page_json"' EXIT

# Fetch one page of runs (retrying with backoff) and append them to $runs.
fetch_page() {
  local page="$1" delay
  for delay in 3 12 27 48; do
    if gh api \
        -H "Accept: application/vnd.github+json" \
        "repos/${repo}/actions/workflows/${workflow}/runs${query}per_page=100&page=${page}" \
        > "$page_json"; then
      jq '(.workflow_runs // [])[] | select(.id != null)' "$page_json" >> "$runs"
      return 0
    fi
    echo "::warning::Fetching runs page ${page} for ${repo} workflow ${workflow} failed; retrying in ${delay}s" >&2
    sleep "$delay"
  done
  return 1
}

give_up() {
  echo "::error::Giving up fetching runs for ${repo} workflow ${workflow}; failing so incomplete data is not committed" >&2
  exit 1
}

# Stop at the first short page: no reliance on total_count, and it self-heals
# if the API ever returns fewer rows than per_page.
page=1
while :; do
  fetch_page "$page" || give_up
  [ "$(jq '.workflow_runs | length' "$page_json")" -lt 100 ] && break
  page=$((page + 1))
done

jq -s '.' "$runs"
