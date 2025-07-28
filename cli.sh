#!/usr/bin/env bash
# cli.sh 
# -------------------------------------------------------------
# 1. Loads .env, .env.eks, .env.k8s (and .sample fallbacks)
# 2. Prompts for environment (prod/dev) 
# 3. Applies dev defaults (namespace suffix, dev domain/cert, monitoring enabled)
# 4. Prompts every discovered env var with defaults, boolean vars via Y/n
# 5. Calls deploy-prod.sh or deploy-dev.sh, unless --no-deploy flag given
#
set -euo pipefail

# Allow non-interactive mode (e.g. CI) by exporting NONINTERACTIVE=1
INTERACTIVE=1
if [[ "${NONINTERACTIVE:-0}" == "1" ]] || ! [ -t 0 ]; then
  INTERACTIVE=0
fi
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
log "Loading env files 
"
load_env .env
load_env .env.eks
load_env .env.k8s

# -------------------- Certificate Management -------------------
handle_certificate() {
  local cert_choice_raw
  printf "%bDo you wish to (1) Request a new AWS ACM certificate (recommended for production) or (2) Use an existing one? [1]: %b" "$BLUE" "$NC"; read -r cert_choice_raw || true
  local cert_choice="${cert_choice_raw:-1}" # Default to 1 if empty

  # Validate input
  if [[ "$cert_choice" != "1" && "$cert_choice" != "2" ]]; then
    err "Invalid choice. Please enter 1 or 2."
  fi

  if [[ "$cert_choice" == "1" ]]; then
    log "Requesting a new AWS ACM certificate..."
    log "Please ensure your AWS CLI is configured with appropriate credentials and permissions for ACM and Route 53."

    local domain_names=("${INGRESS_HOST}" "api.${INGRESS_HOST}" "grpc.${INGRESS_HOST}")
    local cert_request_output
    cert_request_output=$(aws acm request-certificate \
      --domain-name "${domain_names[0]}" \
      --domain-name "${domain_names[1]}" \
      --domain-name "${domain_names[2]}" \
      --validation-method DNS \
      --idempotency-token $(date +%s) \
      --query 'CertificateArn' --output text)

    if [[ -z "$cert_request_output" ]]; then
      err "Failed to request ACM certificate. Please check AWS CLI configuration and permissions."
    fi
    export ACM_CERTIFICATE_ARN="$cert_request_output"
    ok "ACM Certificate Request initiated. ARN: $ACM_CERTIFICATE_ARN"

    log "Waiting for DNS validation records..."
    sleep 10 # Give ACM some time to create validation records

    local validation_records
    validation_records=$(aws acm describe-certificate --certificate-arn "$ACM_CERTIFICATE_ARN" \
      --query 'Certificate.DomainValidationOptions[*].ResourceRecord' --output json)

    if [[ -z "$validation_records" || "$validation_records" == "[]" ]]; then
      err "Failed to retrieve DNS validation records. Please check ACM console."
    fi

    log "Please add the following CNAME records to your DNS provider (e.g., Route 53):"
    echo "$validation_records" | jq -r '.[] | "Name: \(.Name)\nType: \(.Type)\nValue: \(.Value)\n"'

    log "Waiting for certificate to be issued (this may take some time after DNS propagation)..."
    aws acm wait certificate-validated --certificate-arn "$ACM_CERTIFICATE_ARN"

    ok "ACM Certificate issued successfully! ARN: $ACM_CERTIFICATE_ARN"

  elif [[ "$cert_choice" == "2" ]]; then
    printf "%bPlease enter the existing AWS ACM Certificate ARN: %b" "$BLUE" "$NC"; read -r existing_arn
    if [[ -z "$existing_arn" ]]; then
      err "Certificate ARN cannot be empty."
    fi
    export ACM_CERTIFICATE_ARN="$existing_arn"
    ok "Using existing AWS ACM Certificate ARN: $ACM_CERTIFICATE_ARN"
  else
    err "Invalid choice. Please enter 1 or 2."
  fi
}

# -------------------- Collect keys -------------------------
collect_keys() { grep -hE "^[A-Za-z_][A-Za-z0-9_]*=" .env .env.eks .env.k8s 2>/dev/null | sed 's/=.*//' | sort -u; }
BOOL_RE='^(true|false|TRUE|FALSE)$'
ask() {
  [[ $INTERACTIVE -eq 0 ]] && { export "$1"="$2"; return; }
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
if [[ $INTERACTIVE -eq 1 ]]; then
  printf "%bEnvironment to deploy (prod/dev) [prod]: %b" "$BLUE" "$NC"; read -r ENV_CHOICE || true
  ENV_CHOICE=${ENV_CHOICE:-prod}
else
  ENV_CHOICE="${DEPLOY_ENV:-dev}"
fi
[[ "$ENV_CHOICE" =~ ^[Dd] ]] && export DEPLOY_ENV=dev || export DEPLOY_ENV=prod
ok "Selected env: $DEPLOY_ENV"

# Dev defaults
if [[ "$DEPLOY_ENV" == "dev" ]]; then
  export QDRANT_NAMESPACE="${QDRANT_NAMESPACE:-qdrant}-dev"
  export INGRESS_HOST="dev.qdrant.db.admin.oriane.xyz"
  export CERT_NAME="${CERT_NAME:-qdrant-dev-tls}"
  export ISSUER_NAME="${ISSUER_NAME:-letsencrypt-staging}"
  export ENABLE_PROMETHEUS="${ENABLE_PROMETHEUS:-true}"
  export ENABLE_GRAFANA="${ENABLE_GRAFANA:-true}"
fi

# Call the certificate management function

for k in $(collect_keys); do ask "$k" "${!k:-}"; done

# Skip certificate prompts in non-interactive or dev mode
if [[ $INTERACTIVE -eq 1 && "$DEPLOY_ENV" == "prod" ]]; then
  handle_certificate
else
  warn "Skipping certificate prompt (INTERACTIVE=$INTERACTIVE, DEPLOY_ENV=$DEPLOY_ENV)"
fi

# summary
go="y"
[[ "${1:-}" == "--no-deploy" ]] && { log "--no-deploy flag set, exiting."; exit 0; }

exec "$SCRIPT_DIR/deploy.sh" "$@"
