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

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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
    local hint; [[ "$def" =~ ^([Tt]rue)$ ]] && hint="Y/n" || hint="y/N"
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

exec "$SCRIPT_DIR/deploy-${DEPLOY_ENV}.sh" "$@"

#!/usr/bin/env bash
# Unified deployment wizard for OrianeVectorDB (Qdrant)
# ----------------------------------------------------
# - Loads env files (.env, .env.eks, .env.k8s)
# - Prompts for environment (prod/dev)
# - Applies sane dev defaults (namespace suffix, domain, cert)
# - Prompts every env var discovered; boolean vars via Y/n
# - Finally calls deploy-prod.sh or deploy-dev.sh
#
set -euo pipefail
IFS=$'\n\t'
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

BLUE='\033[0;34m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info(){ printf "%bℹ️  %s%b\n" "$BLUE" "$1" "$NC"; }
ok(){ printf "%b✅  %s%b\n" "$GREEN" "$1" "$NC"; }
warn(){ printf "%b⚠️  %s%b\n" "$YELLOW" "$1" "$NC"; }
err(){ printf "%b❌  %s%b\n" "$RED" "$1" "$NC"; exit 1; }

load_env(){ local f=$1; [[ -f $f ]] && { source "$f"; ok "Loaded $f"; } || [[ -f ${f}.sample ]] && { source "${f}.sample"; warn "Using ${f}.sample"; }; }
info "Loading env files…"
load_env .env
load_env .env.eks
load_env .env.k8s

collect_keys(){ grep -hE "^[A-Za-z_][A-Za-z0-9_]*=" .env .env.eks .env.k8s 2>/dev/null | sed 's/=.*//' | sort -u; }
BOOL_RE='^(true|false|TRUE|FALSE)$'
ask(){ local var=$1 def=$2 ans; if [[ $def =~ $BOOL_RE ]]; then local hint; [[ $def =~ ^([Tt]rue)$ ]] && hint="Y/n" || hint="y/N"; printf "%b%s (%s): %b" "$BLUE" "$var" "$hint" "$NC"; read -r ans || true; [[ -z $ans ]] && ans=$def; [[ $ans =~ ^([Yy]|yes)$ ]] && ans=true; [[ $ans =~ ^([Nn]|no)$ ]] && ans=false; else printf "%b%s [%s]: %b" "$BLUE" "$var" "$def" "$NC"; read -r ans || true; [[ -z $ans ]] && ans=$def; fi; export "$var"="$ans"; }

printf "%bChoose environment (prod/dev) [prod]: %b" "$BLUE" "$NC"; read -r env_choice || true; env_choice=${env_choice:-prod}; [[ $env_choice =~ ^[Dd] ]] && DEPLOY_ENV=dev || DEPLOY_ENV=prod; ok "Env: $DEPLOY_ENV"

if [[ $DEPLOY_ENV == dev ]]; then
  export QDRANT_NAMESPACE="${QDRANT_NAMESPACE:-qdrant}-dev"
  export INGRESS_HOST="${INGRESS_HOST:-dev.qdrant.db.admin.oriane.xyz}"
  export CERT_NAME="${CERT_NAME:-qdrant-dev-tls}"
  export ISSUER_NAME="${ISSUER_NAME:-letsencrypt-staging}"
  export ENABLE_PROMETHEUS="${ENABLE_PROMETHEUS:-true}"
  export ENABLE_GRAFANA="${ENABLE_GRAFANA:-true}"
fi

info "Interactive configuration (Enter to keep default)"
for k in $(collect_keys); do ask "$k" "${!k:-}"; done

ok "Summary:"; for k in $(collect_keys); do echo "  $k=${!k}"; done
printf "%bProceed? (y/N): %b" "$BLUE" "$NC"; read -r go || true; [[ ! $go =~ ^[Yy]$ ]] && { warn "Cancelled"; exit 0; }
[[ ${1:-} == --no-deploy ]] && { info "--no-deploy flag set, exiting."; exit 0; }
exec "$SCRIPT_DIR/deploy-${DEPLOY_ENV}.sh" "$@"
# cli.sh – Interactive CLI wizard for OrianeVectorDB (Qdrant) deployment
#
# The wizard helps you prepare / customise configuration before deploying to
# AWS EKS.  Every environment variable found in .env, .env.eks, .env.k8s (or
# their *.sample fallbacks) is presented with its current value as the default.
# Additionally it asks about enabling optional components (Prometheus, Grafana)
# and ingress / certificate settings.
#
# Resulting answers are exported as environment variables **for the current
# shell session** and then passed to deploy.sh (unless --no-deploy is given).
#
# Usage: ./cli.sh [--no-deploy]
#--------------------------------------------------------------
set -euo pipefail
IFS=$'\n\t'

readonly REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$REPO_ROOT"

# Colours / emojis -----------------------------------------------------------
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
step() { printf "%b👉  %s%b\n" "$BLUE" "$1" "$NC" ; }
ok()   { printf "%b✅  %s%b\n" "$GREEN" "$1" "$NC" ; }
warn() { printf "%b⚠️  %s%b\n" "$YELLOW" "$1" "$NC" ; }
err()  { printf "%b❌  %s%b\n" "$RED" "$1" "$NC" ; exit 1 ; }

# ---------------------------------------------------------------------------
# Load env variables (with .sample fallback)
load_env_file() {
  local file="$1"
  if [[ -f "$file" ]]; then
    # shellcheck disable=SC1090
    source "$file"
    ok "Loaded $file"
  elif [[ -f "${file}.sample" ]]; then
    warn "$file not found, using ${file}.sample as defaults"
    # shellcheck disable=SC1090
    source "${file}.sample"
  else
    warn "Neither $file nor ${file}.sample found (skipping)"
  fi
}

step "Loading environment files…"
load_env_file .env
load_env_file .env.eks
load_env_file .env.k8s

# Helper to prompt user ------------------------------------------------------
bool_pattern='^(true|false|TRUE|FALSE)$'

prompt_var() {
  local var="$1" default="$2"
  if [[ -z "$default" ]]; then default=""; fi
  if [[ "$default" =~ $bool_pattern ]]; then
    yes_no "$var" "$default"
  else
    ask_var "$var" "$default"
  fi
}
ask_var() {
  local var="$1" default="$2" answer
  printf "%b%s [%s]: %b" "$BLUE" "$var" "$default" "$NC"
  read -r answer || true
  answer=${answer:-$default}
  export "$var"="$answer"
}

# shorthand alias to reuse old calls
ask() { ask_var "$@"; }
  local var="$1" default="$2" answer
  printf "%b%s [%s]: %b" "$BLUE" "$var" "$default" "$NC"
  read -r answer || true
  answer=${answer:-$default}
  export "$var"="$answer"
}

yes_no() {
  local var="$1" default="$2" val prompt
  [[ "$default" == "true" ]] && prompt="Y/n" || prompt="y/N"
  while true; do
    printf "%b%s (%s): %b" "$BLUE" "$var" "$prompt" "$NC"
    read -r val || true
    case "$val" in
      y|Y|yes|YES) export "$var"="true"; break;;
      n|N|no|NO)   export "$var"="false"; break;;
      "")         export "$var"="$default"; break;;
      *) echo "Please answer yes or no.";;
    esac
  done
}

collect_env_keys() {
  # Extract VAR= from env files, ignore comments and empty lines
  grep -hE "^[A-Za-z_][A-Za-z0-9_]*=" .env .env.eks .env.k8s 2>/dev/null | sed -E 's/=.*//' | sort -u
  grep -hE "^[A-Za-z_][A-Za-z0-9_]*=" .env .env.eks .env.k8s 2>/dev/null | \
    sed -E 's/=.*//' | sort -u
}
    printf "%b%s (%s): %b" "$BLUE" "$var" "$prompt" "$NC"
    read -r val
    case "$val" in
      y|Y|yes|YES) export "$var"="true"; break;;
      n|N|no|NO)   export "$var"="false"; break;;
      "")         export "$var"="$default"; break;;
      *) echo "Please answer yes or no.";;
    esac
  done
}

step "Interactive configuration"

# Prompt every collected env var
for var in $(collect_env_keys); do
  prompt_var "$var" "${!var:-}"
done
ask QDRANT_NAMESPACE "${QDRANT_NAMESPACE:-qdrant-prod}"
ask QDRANT_PORT "${QDRANT_PORT:-6333}"
ask AWS_REGION "${AWS_REGION:-eu-west-1}"
ask EKS_CLUSTER "${EKS_CLUSTER:-oriane-cluster}"
ask INGRESS_HOST "${INGRESS_HOST:-qdrant.db.admin.oriane.xyz}"
ask CERT_FILE "${CERT_FILE:-certs/oriane-certificate.conf}"
yes_no ENABLE_PROMETHEUS "${ENABLE_PROMETHEUS:-false}"
yes_no ENABLE_GRAFANA "${ENABLE_GRAFANA:-false}"

ok "Configuration summary:"
for v in $(collect_env_keys); do
  echo "  $v=${!v}"
done

echo
read -rp $'\033[0;34mProceed with deployment? (y/N): \033[0m' confirm
if [[ "$confirm" =~ ^[Yy]$ ]]; then
  if [[ "${1:-}" == "--no-deploy" ]]; then
    step "--no-deploy set; exiting after config"
    exit 0
  fi
  step "Running deploy.sh with configured environment…"
  exec "$REPO_ROOT/deploy.sh"
else
  warn "Deployment aborted by user"
fi

