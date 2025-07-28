#!/bin/bash

# install.sh - Installs system dependencies for OrianeVectorDB deployment
# This script should be run with sudo.

set -euo pipefail

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log() { printf "%b[INFO] %s%b\n" "$BLUE" "$1" "$NC"; }
success() { printf "%b[SUCCESS] %s%b\n" "$GREEN" "$1" "$NC"; }
warn() { printf "%b[WARN] %s%b\n" "$YELLOW" "$1" "$NC"; }
error() { printf "%b[ERROR] %s%b\n" "$RED" "$1" "$NC"; exit 1; }

# Check for root privileges
if [[ "$EUID" -ne 0 ]]; then
  error "Please run this script with sudo: sudo ./install.sh"
fi

log "Starting dependency installation..."

# Determine OS
OS="$(uname -s)"
case "$OS" in
  Linux)
    if command -v apt &> /dev/null; then
      PKG_MANAGER="apt"
      log "Detected Debian/Ubuntu. Using apt."
      apt update
      apt install -y curl jq
    elif command -v yum &> /dev/null; then
      PKG_MANAGER="yum"
      log "Detected RHEL/CentOS. Using yum."
      yum install -y curl jq
    else
      error "Unsupported Linux distribution. Please install curl and jq manually."
    fi
    ;;
  Darwin)
    PKG_MANAGER="brew"
    log "Detected macOS. Using Homebrew."
    if ! command -v brew &> /dev/null; then
      log "Homebrew not found. Installing Homebrew..."
      /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    fi
    brew install curl jq
    ;;
  *)
    error "Unsupported operating system: $OS"
    ;;
esac

success "curl and jq installed."

# Install kubectl
log "Installing kubectl..."
if ! command -v kubectl &> /dev/null; then
  case "$OS" in
    Linux)
      curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
      install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
      rm kubectl
      ;;
    Darwin)
      brew install kubectl
      ;;
  esac
else
  warn "kubectl is already installed. Skipping."
fi
success "kubectl installed."

# Install AWS CLI v2
log "Installing AWS CLI v2..."
if ! command -v aws &> /dev/null; then
  case "$OS" in
    Linux)
      curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
      unzip awscliv2.zip
      ./aws/install
      rm -rf awscliv2.zip aws
      ;;
    Darwin)
      curl "https://awscli.amazonaws.com/AWSCLIV2.pkg" -o "AWSCLIV2.pkg"
      sudo installer -pkg AWSCLIV2.pkg -target /
      rm AWSCLIV2.pkg
      ;;
  esac
else
  warn "AWS CLI is already installed. Skipping."
fi
success "AWS CLI v2 installed."

# Install cert-manager (Kubernetes manifests)
log "Installing cert-manager..."

# Set KUBECONFIG and AWS credentials for sudo environment
KUBECONFIG_PATH="${KUBECONFIG:-${HOME}/.kube/config}"
AWS_SHARED_CREDENTIALS_FILE_PATH="${AWS_SHARED_CREDENTIALS_FILE:-${HOME}/.aws/credentials}"
AWS_CONFIG_FILE_PATH="${AWS_CONFIG_FILE:-${HOME}/.aws/config}"

if [[ -n "${SUDO_USER}" ]]; then
  KUBECONFIG_PATH="/home/${SUDO_USER}/.kube/config"
  AWS_SHARED_CREDENTIALS_FILE_PATH="/home/${SUDO_USER}/.aws/credentials"
  AWS_CONFIG_FILE_PATH="/home/${SUDO_USER}/.aws/config"
fi

export KUBECONFIG="$KUBECONFIG_PATH"
export AWS_SHARED_CREDENTIALS_FILE="$AWS_SHARED_CREDENTIALS_FILE_PATH"
export AWS_CONFIG_FILE="$AWS_CONFIG_FILE_PATH"

if ! kubectl get namespace cert-manager --kubeconfig="$KUBECONFIG_PATH" &> /dev/null; then
  kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.15.0/cert-manager.yaml --kubeconfig="$KUBECONFIG_PATH"
  log "Waiting for cert-manager to be ready..."
  kubectl wait --for=condition=Available deployment/cert-manager-webhook -n cert-manager --timeout=300s --kubeconfig="$KUBECONFIG_PATH"
  kubectl wait --for=condition=Available deployment/cert-manager-cainjector -n cert-manager --timeout=300s --kubeconfig="$KUBECONFIG_PATH"
  kubectl wait --for=condition=Available deployment/cert-manager -n cert-manager --timeout=300s --kubeconfig="$KUBECONFIG_PATH"
else
  warn "cert-manager namespace already exists. Skipping installation."
fi
success "cert-manager installed and ready."

log "All required dependencies are installed."
log "You can now run ./cli.sh to deploy OrianeVectorDB."
