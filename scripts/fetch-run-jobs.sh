#!/usr/bin/env bash
# Fetch all jobs (all attempts) for a workflow run and print them as a JSON array.
#
# Usage: fetch-run-jobs.sh <owner/repo> <run_id> [extra-json-object]
#
# - Uses per_page=50: the GitHub API consistently returns HTTP 502 for some
#   large runs (e.g. 250+ jobs) when per_page=100 is used.
# - Paginates manually and retries each page individually with backoff. The
#   jobs endpoint throws transient 502s in minutes-long spells, and 'gh api
#   --paginate' aborts the whole fetch when any single page fails - so a run
#   with 15+ pages (large nightlies have ~750 jobs) failed far more often
#   than any single request did.
# - Drops anything without an "id" (e.g. an error body printed by gh).
# - Exits non-zero on persistent failure so incomplete data is never committed;
#   the next scheduled run refetches the full window and heals the dashboard.
set -uo pipefail

repo="$1"
run_id="$2"
extra="${3:-}"
[ -z "$extra" ] && extra='{}'

jobs="$(mktemp)"
page_json="$(mktemp)"
trap 'rm -f "$jobs" "$page_json"' EXIT

# Fetch one page of jobs (retrying with backoff) and append them to $jobs.
fetch_page() {
  local page="$1" delay
  for delay in 3 12 27 48; do
    if gh api \
        -H "Accept: application/vnd.github+json" \
        "repos/${repo}/actions/runs/${run_id}/jobs?per_page=50&filter=all&page=${page}" \
        > "$page_json"; then
      jq '(.jobs // [])[] | select(.id != null)' "$page_json" >> "$jobs"
      return 0
    fi
    echo "::warning::Fetching jobs page ${page} for ${repo} run ${run_id} failed; retrying in ${delay}s" >&2
    sleep "$delay"
  done
  return 1
}

give_up() {
  echo "::error::Giving up fetching jobs for ${repo} run ${run_id}; failing so incomplete data is not committed" >&2
  exit 1
}

# Stop at the first short page: no reliance on total_count, and it self-heals
# if the API ever returns fewer rows than per_page.
page=1
while :; do
  fetch_page "$page" || give_up
  [ "$(jq '.jobs | length' "$page_json")" -lt 50 ] && break
  page=$((page + 1))
done

jq -s --arg run_id "$run_id" --argjson extra "$extra" \
  '[.[] | . + {workflow_run_id: $run_id} + $extra]' "$jobs"
