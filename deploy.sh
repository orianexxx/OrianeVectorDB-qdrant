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
OVERLAY_PATH="${REPO_ROOT}/.deploy/k8s/overlays/${DEPLOY_ENV}"
NAMESPACE="${QDRANT_NAMESPACE:-qdrant-prod}"
CERT_NAMESPACE="cert-manager"
CERT_NAME="${CERT_NAME:-qdrant-tls}"
ISSUER_NAME="${ISSUER_NAME:-letsencrypt-prod}"
DOMAIN="${INGRESS_HOST:-qdrant.db.admin.oriane.xyz}"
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
# Removed source_env_files as per previous step.
# source_env_files() {
#   for f in .env .env.eks .env.k8s; do
#     if [[ -f "$REPO_ROOT/$f" ]]; then
#       # shellcheck disable=SC1090
#       source "$REPO_ROOT/$f"
#       log ok "Loaded environment file $f"
#     # fi
#   done
# }

dependency_checks() {
  log info "Checking dependencies…"
  local missing=()
  for bin in kubectl jq curl; do
    cmd_exists "$bin" || missing+=("$bin")
  done
  if ! cmd_exists kustomize; then
    log warn "kustomize not found – will use 'kubectl apply -k' fallback"
  fi
  if (( ${#missing[@]} > 0 )); then
    log error "Missing dependencies: ${missing[*]}"
    exit 1
  fi
  log ok "All required CLIs available"
}

apply_manifests() {
  log info "Applying ${DEPLOY_ENV} overlay (${OVERLAY_PATH})…"
  if cmd_exists kustomize; then
    run_cmd kustomize build "$OVERLAY_PATH" | run_cmd kubectl apply -f -
  else
    run_cmd kubectl apply -k "$OVERLAY_PATH"
  fi
  # extra manifests (yaml/ yml) passed as CLI args
  for extra in "$@"; do
    log info "Applying extra manifest $extra…"
    run_cmd kubectl apply -f "$extra"
  done
  log ok "Kubernetes manifests applied"
}

ensure_issuer_certificate() {
  log info "Ensuring ClusterIssuer $ISSUER_NAME & Certificate $CERT_NAME exist…"
  if ! kubectl get clusterissuer "$ISSUER_NAME" >/dev/null 2>&1; then
    run_cmd kubectl apply -f "${REPO_ROOT}/.deploy/k8s/base/cluster-issuer.yaml"
  fi
  if ! kubectl get certificate "$CERT_NAME" -n "$CERT_NAMESPACE" >/dev/null 2>&1; then
    run_cmd kubectl apply -f "${REPO_ROOT}/.deploy/k8s/base/certificate.yaml"
  fi
  log info "Waiting for Certificate to be Ready…"
  kubectl wait --for=condition=Ready "certificate/$CERT_NAME" -n "$CERT_NAMESPACE" --timeout=300s
  log ok "Certificate is Ready ✅"
}

wait_for_resources() {
  log info "Waiting for StatefulSet qdrant to be ready…"
  kubectl rollout status statefulset/qdrant -n "$NAMESPACE" --timeout="$TIMEOUT"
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
  apply_manifests "$@"
  ensure_issuer_certificate
  wait_for_resources
  bootstrap_collections
  log ok "🎉 Deployment finished successfully"
}

main "$@"
