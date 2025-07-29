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

# -------------------- Early DEPLOY_ENV detection -----------
# Parse --env flag from command line arguments before any sourcing
DEPLOY_ENV=""
for arg in "$@"; do
  case $arg in
    --env=*)
      DEPLOY_ENV="${arg#*=}"
      break
      ;;
    --env)
      # Next argument should be the environment
      shift
      DEPLOY_ENV="$1"
      break
      ;;
  esac
done

# If not provided via CLI, prompt interactively or use default
if [[ -z "$DEPLOY_ENV" ]]; then
  if [[ $INTERACTIVE -eq 1 ]]; then
    printf "%bEnvironment to deploy (prod/dev) [prod]: %b" "$BLUE" "$NC"; read -r ENV_CHOICE || true
    ENV_CHOICE=${ENV_CHOICE:-prod}
  else
    ENV_CHOICE="dev"
  fi
  [[ "$ENV_CHOICE" =~ ^[Dd] ]] && DEPLOY_ENV=dev || DEPLOY_ENV=prod
fi

# Export DEPLOY_ENV and resolve absolute path with rule k2jdbMmuARe5Fw0rlSs84S
export DEPLOY_ENV
export DEPLOY_ENV_PATH=$(realpath "$SCRIPT_DIR/.deploy/env/$DEPLOY_ENV")


# -------------------- Load env files -----------------------
# This helper guarantees that environment-specific copies (.deploy/$DEPLOY_ENV)
# always win over any stray root-level files while keeping Git history clean.
# Responsibilities
#   1. Source every .env* file already present in the env directory (absolute path)
#   2. For each counterpart **missing** in that folder but found at repo root,
#      `git mv` it into the env directory, then source it there.
#   3. If still missing afterwards, remember it for a later mandatory-check step.
#   4. Ordering ensures that files located inside the env directory are loaded
#      last so that they override variables coming from root-level files.
load_env_files() {
  local env_dir="$SCRIPT_DIR/.deploy/env/$DEPLOY_ENV"
  local repo_root="$SCRIPT_DIR"
  local -a expected=(".env" ".env.eks" ".env.k8s")
  local -a missing=()

  log "Loading env files for environment '$DEPLOY_ENV' (dir: $env_dir)"

  # First, source any *.env files that already live at the repo root. They will
  # be overridden later if an env-specific copy exists.
  for base in "${expected[@]}"; do
    local root_file="$repo_root/$base"
    if [[ -f "$root_file" ]]; then
      source "$root_file"
      warn "Sourced root-level $root_file (will be overridden if env copy exists)"
    fi
  done

  # Ensure the environment directory exists
  mkdir -p "$env_dir"

  # Move missing root files into env directory (keeps Git history)
  for base in "${expected[@]}"; do
    local env_file="$env_dir/$base"
    if [[ ! -f "$env_file" && -f "$repo_root/$base" ]]; then
      git mv -f "$repo_root/$base" "$env_file" 2>/dev/null || mv "$repo_root/$base" "$env_file"
      ok "Moved $base to $env_dir via git mv"
    fi
  done

  # Finally, source every .env* file in the env directory so they take precedence
  shopt -s nullglob
  for f in "$env_dir"/.env*; do
    [[ -f "$f" ]] || continue
    source "$f"
    ok "Loaded $(realpath "$f")"
  done
  shopt -u nullglob

  # Track any still-missing expected files for a future mandatory-check step
  for base in "${expected[@]}"; do
    [[ -f "$env_dir/$base" ]] || missing+=("$base")
  done
  export MISSING_ENV_FILES=("${missing[@]}")
  if (( ${#missing[@]} > 0 )); then
    warn "The following env files were not found: ${missing[*]} (optional for now)"
  fi
}

# -------------------- Mandatory variable enforcement -------------------
ensure_mandatory_vars() {
  # Skip strict prod variable parity when deploying dev environment non-interactively
  [[ "$DEPLOY_ENV" == "dev" ]] && return
  local prod_dir="$SCRIPT_DIR/.deploy/env/prod"
  shopt -s nullglob
  local prod_files=("$prod_dir"/.env*)
  shopt -u nullglob
  [[ ${#prod_files[@]} -eq 0 ]] && return

  # Build superset of keys from production env files
mapfile -t mandatory_keys < <(grep -h -E '^[A-Z0-9_]+=' "${prod_files[@]}" | sed 's/=.*//' | tr -d '[:space:]' | grep -v '^$' | sort -u)

  local -a missing=()
  for key in "${mandatory_keys[@]}"; do
[[ -z ${!key+x} ]] && missing+=("$key")
  done

  (( ${#missing[@]} == 0 )) && return

  if [[ $INTERACTIVE -eq 1 ]]; then
    # Interactive session: prompt for each missing variable
    for key in "${missing[@]}"; do
      printf "%b%s (required - enter value): %b" "$BLUE" "$key" "$NC"
      read -r val || true
      export "$key"="$val"
    done
  else
err "Missing mandatory env vars: ${missing[*]}. Please add them to .deploy/env/dev/.env* before retrying."
  fi
}

# Invoke immediately after DEPLOY_ENV is resolved so that subsequent logic sees
# the final variables.
load_env_files
ensure_mandatory_vars

# -------------------- EKS Cluster Creation -------------------
create_new_eks_cluster() {
  log "Creating a new EKS cluster..."
  
  # Prompt for cluster name
  printf "%bEnter cluster name [eksctl-oriane-vectordb-${DEPLOY_ENV}]: %b" "$BLUE" "$NC"
  read -r cluster_name_input || true
  local cluster_name="${cluster_name_input:-eksctl-oriane-vectordb-${DEPLOY_ENV}}"
  
  # Check if eksctl is available for easier cluster creation
  if command -v eksctl &>/dev/null; then
    log "Using eksctl to create cluster..."
    eksctl create cluster \
      --name "$cluster_name" \
      --region "${AWS_DEFAULT_REGION:-us-east-1}" \
      --nodegroup-name standard-workers \
      --node-type t3.medium \
      --nodes 2 \
      --nodes-min 1 \
      --nodes-max 4 \
      --managed
  else
    warn "eksctl not found. Please install eksctl for easier cluster creation."
    warn "Visit: https://eksctl.io/introduction/#installation"
    err "Cannot create cluster without eksctl. Please install it and try again."
  fi
  
  export EKS_CLUSTER_NAME="$cluster_name"
  ok "EKS cluster created: $EKS_CLUSTER_NAME"
}

# -------------------- EKS Cluster Selection -------------------
handle_eks_cluster() {
  log "Checking available EKS clusters..."
  
  # Get list of EKS clusters
  local clusters_json
  clusters_json=$(aws eks list-clusters --query 'clusters' --output json 2>/dev/null || echo '[]')
  
  if [[ "$clusters_json" == "[]" || -z "$clusters_json" ]]; then
    warn "No EKS clusters found in the current AWS account/region."
    if [[ $INTERACTIVE -eq 1 ]]; then
      printf "%bWould you like to create a new EKS cluster? (y/N): %b" "$BLUE" "$NC"
      read -r create_choice || true
      if [[ "$create_choice" =~ ^[Yy] ]]; then
        create_new_eks_cluster
      else
        err "No EKS cluster available. Please create one before proceeding."
      fi
    else
      err "No EKS clusters found. Please create one before proceeding."
    fi
  fi
  
  # Parse clusters into array  
  mapfile -t clusters < <(echo "$clusters_json" | jq -r '.[]')
  
  if [[ ${#clusters[@]} -gt 0 ]]; then
    # Clusters exist - let user choose or create new
    if [[ $INTERACTIVE -eq 1 ]]; then
      log "Found ${#clusters[@]} EKS cluster(s):"
      for i in "${!clusters[@]}"; do
        printf "  %d) %s\n" $((i+1)) "${clusters[$i]}"
      done
      printf "  %d) Create new cluster\n" $((${#clusters[@]}+1))
      printf "%bSelect option (1-$((${#clusters[@]}+1))): %b" "$BLUE" "$NC"
      read -r cluster_choice || true
      
      # Validate choice
      if [[ ! "$cluster_choice" =~ ^[0-9]+$ ]] || (( cluster_choice < 1 || cluster_choice > $((${#clusters[@]}+1)) )); then
        err "Invalid selection. Please choose a number between 1 and $((${#clusters[@]}+1))."
      fi
      
      if (( cluster_choice <= ${#clusters[@]} )); then
        export EKS_CLUSTER_NAME="${clusters[$((cluster_choice-1))]}"
        ok "Selected EKS cluster: $EKS_CLUSTER_NAME"
      else
        create_new_eks_cluster
      fi
    else
      # Non-interactive - use first cluster or from env
      if [[ -n "${EKS_CLUSTER_NAME:-}" ]]; then
        # Verify the cluster exists
        if printf '%s\n' "${clusters[@]}" | grep -q "^${EKS_CLUSTER_NAME}$"; then
          ok "Using EKS cluster from environment: $EKS_CLUSTER_NAME"
        else
          err "EKS cluster '$EKS_CLUSTER_NAME' not found. Available: ${clusters[*]}"
        fi
      else
        export EKS_CLUSTER_NAME="${clusters[0]}"
        warn "Multiple clusters found. Using first: $EKS_CLUSTER_NAME"
      fi
    fi
  fi
  
  # Update kubeconfig for selected cluster
  log "Updating kubeconfig for cluster: $EKS_CLUSTER_NAME"
  if ! aws eks update-kubeconfig --name "$EKS_CLUSTER_NAME" --alias "$EKS_CLUSTER_NAME"; then
    err "Failed to update kubeconfig for cluster $EKS_CLUSTER_NAME"
  fi
  ok "Kubeconfig updated successfully"
  
  # Verify connection
  log "Verifying cluster connection..."
  if kubectl cluster-info &>/dev/null; then
    ok "Successfully connected to EKS cluster"
  else
    err "Failed to connect to EKS cluster. Please check your AWS credentials and permissions."
  fi
}

# Call EKS cluster handler early, right after env loading
handle_eks_cluster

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
collect_keys() { grep -hE "^[A-Za-z_][A-Za-z0-9_]*=" "$DEPLOY_ENV_PATH/.env" "$DEPLOY_ENV_PATH/.env.eks" "$DEPLOY_ENV_PATH/.env.k8s" 2>/dev/null | sed 's/=.*//' | sort -u; }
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

# -------------------- Confirm selected environment ------------
ok "Selected env: $DEPLOY_ENV"


# Call the certificate management function

for k in $(collect_keys); do ask "$k" "${!k:-}"; done

# Only prompt for certificate management in interactive *production* deployments
if [[ $INTERACTIVE -eq 1 && "$DEPLOY_ENV" == "prod" ]]; then
  handle_certificate
else
  warn "Skipping certificate prompt (INTERACTIVE=$INTERACTIVE, DEPLOY_ENV=$DEPLOY_ENV)"
fi

# summary
go="y"
[[ "${1:-}" == "--no-deploy" ]] && { log "--no-deploy flag set, exiting."; exit 0; }

export CLI_SH_ENV_LOADED=1
# Filter out arguments consumed by cli.sh so they are not treated as manifest paths by deploy.sh
clean_args=()
for arg in "$@"; do
  # Exclude any double-dash flag (e.g., --env=dev, --apply, --no-deploy, etc.)
  if [[ "$arg" == --* ]]; then
    continue
  fi
  clean_args+=("$arg")
done
exec "$SCRIPT_DIR/deploy.sh" "${clean_args[@]}"
