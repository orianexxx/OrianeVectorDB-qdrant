#!/usr/bin/env bash
# cli.sh – Unified deployment wizard for OrianeVectorDB (Qdrant)
# -------------------------------------------------------------
# 1. Loads .env, .env.eks, .env.k8s (and .sample fallbacks)
# 2. Prompts for environment (prod/dev) – default prod
# 3. Applies dev defaults (namespace suffix, dev domain/cert, monitoring enabled)
# 4. Prompts every discovered env var with defaults, boolean vars via Y/n
# 5. Calls deploy-prod.sh or deploy-dev.sh, unless --no-deploy flag given
#
set -euo pipefail
IFS=$'\n\t'

export SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# -------------------- Colours & helpers --------------------
BLUE='\033[0;34m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
log() { printf "%b%s%b\n" "$BLUE" "$1" "$NC"; }
ok()  { printf "%b%s%b\n" "$GREEN" "$1" "$NC"; }
warn(){ printf "%b%s%b\n" "$YELLOW" "$1" "$NC"; }
err() { printf "%b%s%b\n" "$RED" "$1" "$NC"; exit 1; }

# -------------------- Load env files -----------------------
load_env() {
  local f="$1"
  if [[ -f $f ]];   then source "$f";   ok "Loaded $f"; return; fi
  if [[ -f $f.sample ]]; then source "$f.sample"; warn "Using $f.sample"; fi
}
log "Loading env files …"
load_env .env
load_env .env.eks
load_env .env.k8s

# -------------------- Collect keys -------------------------
collect_keys() { grep -hE "^[A-Za-z_][A-Za-z0-9_]*=" .env .env.eks .env.k8s 2>/dev/null | sed 's/=.*//' | sort -u; }
BOOL_RE='^(true|false|TRUE|FALSE)$'
ask() {
  local var="$1" def="$2" ans
  if [[ "$def" =~ $BOOL_RE ]]; then
    local hint; [[ "$def" =~ ^([Tt]true)$ ]] && hint="Y/n" || hint="y/N"
    printf "%b%s (%s): %b" "$BLUE" "$var" "$hint" "$NC"; read -r ans || true
    [[ -z "$ans" ]] && ans="$def"
    [[ "$ans" =~ ^([Yy]|yes)$ ]] && ans=true
    [[ "$ans" =~ ^([Nn]|no)$ ]]  && ans=false
  else
    printf "%b%s [%s]: %b" "$BLUE" "$var" "$def" "$NC"; read -r ans || true
    [[ -z "$ans" ]] && ans="$def"
  fi
  export "$var"="$ans"
}

# -------------------- Choose environment -------------------
printf "%bEnvironment to deploy (prod/dev) [prod]: %b" "$BLUE" "$NC"; read -r ENV_CHOICE || true
ENV_CHOICE=${ENV_CHOICE:-prod}
[[ "$ENV_CHOICE" =~ ^[Dd] ]] && DEPLOY_ENV=dev || DEPLOY_ENV=prod
ok "Selected env: $DEPLOY_ENV"

# Dev defaults
if [[ "$DEPLOY_ENV" == "dev" ]]; then
  export QDRANT_NAMESPACE="${QDRANT_NAMESPACE:-qdrant}-dev"
  export INGRESS_HOST="${INGRESS_HOST:-dev.qdrant.db.admin.oriane.xyz}"
  export CERT_NAME="${CERT_NAME:-qdrant-dev-tls}"
  export ISSUER_NAME="${ISSUER_NAME:-letsencrypt-staging}"
  export ENABLE_PROMETHEUS="${ENABLE_PROMETHEUS:-true}"
  export ENABLE_GRAFANA="${ENABLE_GRAFANA:-true}"
fi

log "Interactive configuration (Enter keeps default)"
for k in $(collect_keys); do ask "$k" "${!k:-}"; done

# summary
ok "Summary of variables:"
for k in $(collect_keys); do echo "  $k=${!k}"; done

# confirm
printf "%bProceed with deployment? (y/N): %b" "$BLUE" "$NC"; read -r go || true
[[ ! "$go" =~ ^[Yy]$ ]] && { warn "Cancelled."; exit 0; }
[[ "${1:-}" == "--no-deploy" ]] && { log "--no-deploy flag set, exiting."; exit 0; }

exec "$SCRIPT_DIR/deploy.sh" "$@"