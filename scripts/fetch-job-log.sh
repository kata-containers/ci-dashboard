#!/usr/bin/env bash
# Fetch the log for a job and write it to <output-file>.
#
# Usage: fetch-job-log.sh <owner/repo> <job_id> <output-file>
#
# - Retries on transient failures.
# - Uses curl --fail so an HTTP error body (e.g. a 502 from the logs API) is
#   never saved as the log content.
# - On persistent failure (e.g. logs expired past retention and 404), emits a
#   workflow warning and leaves no file behind; the data processing already
#   tolerates missing logs and falls back to cached failure details.
set -uo pipefail

repo="$1"
job_id="$2"
out="$3"

for attempt in 1 2 3; do
  if curl -sfL \
      -H "Authorization: token ${GH_TOKEN:-}" \
      -H "Accept: application/vnd.github+json" \
      "https://api.github.com/repos/${repo}/actions/jobs/${job_id}/logs" \
      -o "$out"; then
    exit 0
  fi
  rm -f "$out"
  echo "::warning::Fetching log for ${repo} job ${job_id} failed (attempt ${attempt}/3)" >&2
  if [ "$attempt" -lt 3 ]; then
    sleep $((attempt * 5))
  fi
done

echo "::warning::Giving up fetching log for ${repo} job ${job_id}; its failure details will be missing" >&2
exit 0
