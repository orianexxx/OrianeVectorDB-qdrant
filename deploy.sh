#!/usr/bin/env bash
# deploy.sh - Production deployment script for OrianeVectorDB (Qdrant)
#
# This script is **idempotent**. It can be safely re-executed – resources that
# already exist will be left untouched.  All the heavy-lifting is delegated to
# Kubernetes (kubectl + kustomize) & cert-manager.  The script mainly adds:
#   • dependency checks & coloured / emoji logging
#   • DRY_RUN guard – show what would happen without doing it (export DRY_RUN=1)
#   • waits for certificates, pods, ingress, collections, … to be ready
#
# Requirements
#   kubectl, kustomize (optional – kubectl -k fallback), jq, curl
#
# Usage examples
#   ./deploy.sh                # normal run
#   DRY_RUN=1 ./deploy.sh      # just show commands
#   LOG_LEVEL=debug ./deploy.sh

set -euo pipefail
IFS=$'\n\t'

readonly REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

########################################
#               Globals                #
########################################
SCRIPT_DIR="${REPO_ROOT}"
# Resolve overlay folder (supports dev/prod)
# Ensure minimal logger available before first use
log() {
  echo "$*"
}

if [[ -z "${DEPLOY_ENV:-}" ]]; then
  DEPLOY_ENV="dev"
fi

# ---------------------------------------------------------------------------
# Resolve all paths based on the new repository layout
# ---------------------------------------------------------------------------
# 1. DEPLOY_ENV_PATH → absolute path to the folder holding *.env files for the
#    current environment (required by downstream scripts such as cli.sh).
# 2. ENV_DIR (legacy name) kept for backwards-compatibility.
# 3. OVERLAY_PATH → absolute path to kustomize overlay for the selected env.
# ---------------------------------------------------------------------------
ENV_DIR="${REPO_ROOT}/.deploy/env/${DEPLOY_ENV}"
# Export canonical variable so that any child processes (or manual invocations
# of deploy.sh) can rely on it even when cli.sh has not been used.
export DEPLOY_ENV_PATH="$(realpath "$ENV_DIR")"
if [[ -z "${CLI_SH_ENV_LOADED:-}" ]]; then
  if [[ -d "$ENV_DIR" ]]; then
    log info "Sourcing env files from $ENV_DIR…"
    shopt -s nullglob
    for f in "$ENV_DIR"/.env*; do
      [[ -f "$f" ]] || continue
      # shellcheck source=/dev/null
      source "$(realpath "$f")"
      log ok "Loaded $(realpath "$f")"
    done
    shopt -u nullglob
  else
    log warn "Environment directory $ENV_DIR not found – proceeding with defaults."
  fi
fi
OVERLAY_PATH="${REPO_ROOT}/.deploy/k8s/overlays/${DEPLOY_ENV}" # absolute path, required for kubectl -k
NAMESPACE="${QDRANT_NAMESPACE:-qdrant-${DEPLOY_ENV}}"
CERT_NAMESPACE="cert-manager"
CERT_NAME="${CERT_NAME:-qdrant-tls}"
ISSUER_NAME="${ISSUER_NAME:-letsencrypt-prod}"
if [[ -z "${INGRESS_HOST:-}" ]]; then
  if [[ "${DEPLOY_ENV}" == "dev" ]]; then
    INGRESS_HOST="dev.qdrant.db.admin.oriane.xyz"
  else
    INGRESS_HOST="qdrant.db.admin.oriane.xyz"
  fi
fi
DOMAIN="${INGRESS_HOST}"
COLLECTION_DIR="${REPO_ROOT}/collections"
INGRESS_NAME="qdrant-ingress"  # adjust if different
TIMEOUT="600s"
LOG_LEVEL="${LOG_LEVEL:-info}"
DRY_RUN="${DRY_RUN:-0}"

########################################
#        Pretty/emoji printing         #
########################################
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log() {
  local level="$1"; shift
  local icon msg colour
  case "$level" in
    info)   icon="ℹ️" ; colour="$BLUE"  ;;
    ok)     icon="✅" ; colour="$GREEN" ;;
    warn)   icon="⚠️" ; colour="$YELLOW";;
    error)  icon="❌" ; colour="$RED"   ;;
    debug)  icon="🐛" ; colour="$NC"    ;;
    *)      icon="🔍" ; colour="$NC"    ;;
  esac
  msg="$*"
  # shellcheck disable=SC2059
  [ "$level" != "debug" ] || [ "$LOG_LEVEL" = "debug" ] && printf "%b%s %s%b\n" "$colour" "$icon" "$msg" "$NC"
}

########################################
#          Command execution           #
########################################
run_cmd() {
  if [[ "$DRY_RUN" == "1" ]]; then
    log debug "DRY_RUN » $*"
  else
    "$@"
  fi
}

cmd_exists() { command -v "$1" >/dev/null 2>&1; }

########################################
#           Helper functions           #
########################################

dependency_checks() {
  log info "Checking dependencies…"
  local missing=()
  for bin in kubectl jq curl kustomize; do
    cmd_exists "$bin" || missing+=("$bin")
  done
  if (( ${#missing[@]} > 0 )); then
    log error "Missing dependencies: ${missing[*]}"
    exit 1
  fi
  log ok "All required CLIs available"
}

apply_manifests() {
  log info "Applying ${DEPLOY_ENV} overlay (${OVERLAY_PATH})…"
  # Use kustomize binary with relaxed load restrictor to allow env file inclusion outside overlay dir
  run_cmd kustomize build --load-restrictor=LoadRestrictionsNone "$OVERLAY_PATH" | run_cmd kubectl apply -f -
  # extra manifests (yaml/ yml) passed as CLI args
  for extra in "$@"; do
    log info "Applying extra manifest $extra…"
    run_cmd kubectl apply -f "$extra"
  done
  log ok "Kubernetes manifests applied"
}

update_ingress_with_arn() {
  if [[ -z "${ACM_CERTIFICATE_ARN:-}" ]]; then
    log warn "ACM_CERTIFICATE_ARN not set. Skipping Ingress certificate ARN update."
    return
  fi
  log info "Updating Ingress with ACM Certificate ARN: ${ACM_CERTIFICATE_ARN}"
local ingress_file="${REPO_ROOT}/.deploy/k8s/overlays/${DEPLOY_ENV}/alb-production-ingress.yaml"
  if [[ -f "$ingress_file" ]]; then
    sed -i "/alb.ingress.kubernetes.io\/certificate-arn:/c\    alb.ingress.kubernetes.io/certificate-arn: ${ACM_CERTIFICATE_ARN}" "$ingress_file"
    log ok "Ingress certificate ARN updated in ${ingress_file}"
  else
    log error "Ingress file not found: ${ingress_file}"
  fi
}

wait_for_resources() {
  log info "Waiting for StatefulSet to be ready…"
  # In dev, statefulset has dev- prefix
  local ss_name="qdrant"
  [[ "$DEPLOY_ENV" == "dev" ]] && ss_name="dev-qdrant"
  kubectl rollout status statefulset/$ss_name -n "$NAMESPACE" --timeout="$TIMEOUT"
  log ok "StatefulSet ready"

  log info "Waiting for all pods in $NAMESPACE…"
  kubectl wait --for=condition=Ready pods --all -n "$NAMESPACE" --timeout="$TIMEOUT"
  log ok "Pods are Ready"

  log info "Waiting for Ingress $INGRESS_NAME address…"
  local host=""
  for i in {1..60}; do
    host=$(kubectl get ingress "$INGRESS_NAME" -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
    [[ -n "$host" ]] && break
    sleep 5
  done
  if [[ -z "$host" ]]; then
    log warn "Ingress hostname not found after timeout"
  else
    log ok "Ingress available at https://$host"
  fi
}

bootstrap_collections() {
  local api_url="https://${DOMAIN}"
  log info "Bootstrapping collections to Qdrant ($api_url)…"
  for file in "$COLLECTION_DIR"/*.json; do
    [[ -e "$file" ]] || { log warn "No collection files found"; return; }
    local cname
    cname="$(basename "$file" .json)"

    if curl -s -f "$api_url/collections/$cname" >/dev/null 2>&1; then
      log ok "Collection $cname already exists – skipping"
      continue
    fi
    log info "Creating collection $cname from $file…"
    run_cmd curl -s -X POST "$api_url/collections" \
      -H "Content-Type: application/json" \
      --data-binary "@$file" && log ok "Created $cname"
  done
}

cleanup() {
  log info "Cleanup trap fired"
}
trap cleanup EXIT

########################################
#                 Main                 #
########################################
main() {
  log info "🚀 Starting ${DEPLOY_ENV} deployment (namespace: $NAMESPACE)"
  # Create namespace if it doesn't exist
  if ! kubectl get namespace "$NAMESPACE" &> /dev/null; then
    log info "Creating namespace $NAMESPACE…"
    run_cmd kubectl create namespace "$NAMESPACE"
  fi
  dependency_checks
  update_ingress_with_arn
  apply_manifests "$@"
  wait_for_resources
  bootstrap_collections
  log ok "🎉 Deployment finished successfully"

  log info "Verifying Qdrant endpoint..."
  local qdrant_url="https://${DOMAIN}"
  if curl -s -o /dev/null -w "%{\http_code}" "$qdrant_url" | grep -q "200"; then
    log ok "Qdrant endpoint $qdrant_url is reachable and returns 200 OK."
  else
    log error "Qdrant endpoint $qdrant_url is not reachable or did not return 200 OK."
  fi

  # ---------------------------------------------------------------------------
  # Automated smoke tests (non-interactive dev deployments)
  # ---------------------------------------------------------------------------
  if [[ "${NONINTERACTIVE:-0}" == "1" && "${DEPLOY_ENV}" == "dev" ]]; then
    log info "Running dev smoke tests…"
    "${REPO_ROOT}/k8s/scripts/dev-smoke-test.sh"
    local smoke_status=$?
    if [[ $smoke_status -ne 0 ]]; then
      log error "Smoke tests failed (exit code $smoke_status). Failing pipeline."
      exit $smoke_status
    else
      log ok "Smoke tests passed ✅"
    fi
  fi
}

main "$@"
