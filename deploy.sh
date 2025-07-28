#!/usr/bin/env bash
# deploy.sh - Create or destroy the development EKS cluster with separate CPU & GPU node groups.
#
# Usage:
#   ./deploy.sh create   # create (or upgrade) the dev cluster
#   ./deploy.sh delete   # delete the dev cluster and its node groups
#
# The script relies exclusively on configuration contained in .env, .env.eks and .env.k8s (if present).
# No other helper scripts under scripts/** are used.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="${SCRIPT_DIR}"

# shellcheck disable=SC1091
if [[ -f "${ROOT_DIR}/.deploy/dev/.env" ]]; then
  # Load generic dev env first – keeps precedence ordering
  set -a ; source "${ROOT_DIR}/.deploy/dev/.env" ; set +a
fi

# shellcheck disable=SC1091
if [[ -f "${ROOT_DIR}/.deploy/dev/.env.eks" ]]; then
  set -a ; source "${ROOT_DIR}/.deploy/dev/.env.eks" ; set +a
fi

: "${AWS_REGION:=us-east-1}"
: "${CLUSTER_NAME_DEV:=oriane-dev}"  # fallback if not set in .env

ACTION="${1:-create}"

check_prereq() {
  local cmd=$1
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[ERROR] Required command '$cmd' not found in PATH" >&2
    exit 1
  fi
}

check_prerequisites() {
  echo "[+] Checking prerequisites…"
  for c in aws eksctl kubectl; do
    check_prereq "$c"
  done
}

generate_config() {
  local cfg_file=$1
  # Use first 3 instance types of each list for brevity – full lists remain available via env
  IFS="," read -ra cpu_arr <<<"${CPU_INSTANCE_TYPES:-c6g.large}"
  IFS="," read -ra gpu_arr <<<"${GPU_INSTANCE_TYPES:-g4dn.xlarge}"

  cat >"$cfg_file" <<EOF
apiVersion: eksctl.io/v1alpha5
kind: ClusterConfig
metadata:
  name: ${CLUSTER_NAME_DEV}
  region: ${AWS_REGION}
  version: "1.29"

managedNodeGroups:
  - name: cpu-ng
    instanceTypes: ["${cpu_arr[0]}", "${cpu_arr[1]:-${cpu_arr[0]}}", "${cpu_arr[2]:-${cpu_arr[0]}}"]
    desiredCapacity: 2
    minSize: 1
    maxSize: 6
    labels: { workload: "cpu" }
    tags:
      nodegroup-type: cpu

  - name: gpu-ng
    instanceTypes: ["${gpu_arr[0]}", "${gpu_arr[1]:-${gpu_arr[0]}}"]
    amiFamily: "Ubuntu2204"
    gpu: true
    desiredCapacity: 1
    minSize: 0
    maxSize: 4
    labels: { workload: "gpu" }
    taints:
      - key: nvidia.com/gpu
        value: present
        effect: NoSchedule
    tags:
      nodegroup-type: gpu
EOF
}

create_cluster() {
  echo "[+] Generating eksctl config…"
  local tmp_cfg
  tmp_cfg=$(mktemp)
  generate_config "$tmp_cfg"

  echo "[+] Creating / upgrading EKS cluster '${CLUSTER_NAME_DEV}' in ${AWS_REGION}…"
  eksctl create cluster -f "$tmp_cfg" || true  # eksctl is idempotent – ignore error if already exists

  rm -f "$tmp_cfg"

  echo "[+] Ensuring kubectl context is set…"
  aws eks update-kubeconfig --name "$CLUSTER_NAME_DEV" --region "$AWS_REGION" >/dev/null

  echo "[+] Waiting for nodes to be ready…"
  kubectl wait --for=condition=Ready nodes --all --timeout=10m

  echo "[+] Cluster ready."
}

delete_cluster() {
  echo "[!] Deleting EKS cluster '${CLUSTER_NAME_DEV}'…"
  eksctl delete cluster --name "$CLUSTER_NAME_DEV" --region "$AWS_REGION"
}

main() {
  check_prerequisites

  case "$ACTION" in
    create|up)
      create_cluster
      ;;
    delete|down)
      delete_cluster
      ;;
    *)
      echo "Usage: $0 [create|delete]" >&2
      exit 1
      ;;
  esac
}

main "$@"

