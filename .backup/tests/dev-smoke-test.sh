#!/usr/bin/env bash
# Absolute path to the curl binary (rule: use absolute routes)
CURL_BIN="/usr/bin/curl"

# Fail fast on any error, unset variables, or pipeline error
set -euo pipefail

# Base URL for the Qdrant HTTP API.
# Can be overridden by setting QDRANT_BASE_URL, e.g.
#   QDRANT_BASE_URL="http://qdrant.dev.svc.cluster.local:6333" ./dev-smoke-test.sh
QDRANT_BASE_URL="${QDRANT_BASE_URL:-http://localhost:6333}"

# Health-check endpoints to probe
readonly ENDPOINTS=(
  "/"            # Root should answer 200 or 308 (redirect)
  "/collections" # Basic functionality
  "/cluster"     # Cluster status
  "/metrics"     # Prometheus metrics
  "/telemetry"   # Telemetry data
)

# Coloured output helpers (green/red) for readability when run locally
GREEN="\033[0;32m"
RED="\033[0;31m"
NC="\033[0m" # No Colour

error_count=0

for ep in "${ENDPOINTS[@]}"; do
  # Use silent mode, discard body, capture HTTP status code
status_code="$($CURL_BIN -s -o /dev/null -w '%{http_code}' "${QDRANT_BASE_URL}${ep}")"  # will fail if curl exits non-zero

  # Determine expected status for root endpoint
  if [[ "$ep" == "/" ]]; then
    if [[ "$status_code" == "200" || "$status_code" == "308" ]]; then
      printf "${GREEN}[OK]${NC} %s -> %s\n" "$ep" "$status_code"
    else
      printf "${RED}[FAIL]${NC} %s -> %s (expected 200 or 308)\n" "$ep" "$status_code"
      error_count=$((error_count+1))
    fi
  else
    if [[ "$status_code" == "200" ]]; then
      printf "${GREEN}[OK]${NC} %s -> %s\n" "$ep" "$status_code"
    else
      printf "${RED}[FAIL]${NC} %s -> %s (expected 200)\n" "$ep" "$status_code"
      error_count=$((error_count+1))
    fi
  fi
done

if [[ $error_count -eq 0 ]]; then
  echo -e "${GREEN}All endpoints healthy${NC}"
  exit 0
else
  echo -e "${RED}$error_count endpoint(s) failed health check${NC}"
  exit 1
fi

