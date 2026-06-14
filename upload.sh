#!/usr/bin/env bash

set -euo pipefail

BASE_URL="http://localhost:3721"
UPLOAD_URL="${BASE_URL}/api/hatchet/v1.0/upload"
STATUS_URL="${BASE_URL}/api/hatchet/v1.0/upload/status"
LOG_FILE="./upload_$(date +%Y%m%d_%H%M%S).log"

POLL_INTERVAL=15   # Polling interval (seconds)
MAX_WAIT=7200      # Maximum wait time (seconds, default 2 hours)

# Use prefix filter if provided, otherwise upload all .log.gz files
# Usage:
#   ./upload.sh
#   ./upload.sh app
FILE_PREFIX="${1:-}"

# Extract the name field from the upload response JSON
# Example: {"status":"processing","name":"mongod_20240101"} → mongod_20240101
extract_name() {
  sed 's/.*"name":"\([^"]*\)".*/\1/'
}

# Wait until the processing of the uploaded file is complete
# Usage: wait_until_complete <hatchet_name>
wait_until_complete() {
  local name="$1"
  local elapsed=0

  echo "[$(date '+%F %T')] Waiting for processing: $name" | tee -a "$LOG_FILE"

  while true; do
    local response
    response=$(curl --silent --show-error "${STATUS_URL}/${name}" 2>/dev/null || echo '{"status":"error"}')
    local status
    status=$(echo "$response" | sed 's/.*"status":"\([^"]*\)".*/\1/')

    if [[ "$status" == "complete" ]]; then
      echo "[$(date '+%F %T')] Processing complete: $name" | tee -a "$LOG_FILE"
      return 0
    fi

    if (( elapsed >= MAX_WAIT )); then
      echo "[$(date '+%F %T')] Timeout waiting for: $name (${MAX_WAIT}s)" | tee -a "$LOG_FILE"
      return 1
    fi

    echo "[$(date '+%F %T')] Status: ${status}, elapsed: ${elapsed}s, next check in ${POLL_INTERVAL}s..." | tee -a "$LOG_FILE"
    sleep "$POLL_INTERVAL"
    (( elapsed += POLL_INTERVAL ))
  done
}

# Upload a single file and wait for processing to complete
upload_and_wait() {
  local file="$1"
  echo "[$(date '+%F %T')] Uploading: $file" | tee -a "$LOG_FILE"

  local http_code
  http_code=$(curl --silent --show-error \
    --location "$UPLOAD_URL" \
    --form "logfile=@${file}" \
    --write-out "%{http_code}" \
    --output /tmp/upload_response.txt)

  echo "[$(date '+%F %T')] HTTP Status: $http_code" | tee -a "$LOG_FILE"

  if [[ "$http_code" == "200" ]]; then
    echo "[$(date '+%F %T')] Upload success: $file" | tee -a "$LOG_FILE"
    local hatchet_name
    hatchet_name=$(extract_name < /tmp/upload_response.txt)
    if [[ -n "$hatchet_name" ]]; then
      wait_until_complete "$hatchet_name"
    else
      echo "[$(date '+%F %T')] Warning: could not parse hatchet name from response" | tee -a "$LOG_FILE"
      cat /tmp/upload_response.txt | tee -a "$LOG_FILE"
    fi
  else
    echo "[$(date '+%F %T')] Upload failed: $file" | tee -a "$LOG_FILE"
    cat /tmp/upload_response.txt | tee -a "$LOG_FILE"
  fi
}

echo "[$(date '+%F %T')] Start upload task" | tee -a "$LOG_FILE"

if [[ -n "$FILE_PREFIX" ]]; then
  echo "[$(date '+%F %T')] Filter prefix: $FILE_PREFIX" | tee -a "$LOG_FILE"
  find . -maxdepth 1 -type f -name "${FILE_PREFIX}*.log.gz" -print | sort | while read -r file; do
    upload_and_wait "$file"
  done
else
  find . -maxdepth 1 -type f -name "*.log.gz" -print | sort | while read -r file; do
    upload_and_wait "$file"
  done
fi

echo "[$(date '+%F %T')] Upload task finished" | tee -a "$LOG_FILE"