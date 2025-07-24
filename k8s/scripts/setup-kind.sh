#!/bin/bash

# Setup Kind cluster for OrianeVectorDB development
# This script creates a Kind cluster with 3 nodes, installs NGINX ingress controller, and deploys metrics-server

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
CLUSTER_NAME="oriane-vectordb-cluster"
KIND_CONFIG_FILE="kind-config.yaml"
NGINX_VERSION="v1.9.4"
METRICS_SERVER_VERSION="v0.7.0"

# Load environment variables
if [ -f ".env.k8s" ]; then
    source .env.k8s
    echo -e "${GREEN}✓${NC} Loaded configuration from .env.k8s"
else
    echo -e "${YELLOW}⚠${NC} .env.k8s not found, using default values"
fi

# Function to print status messages
print_status() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

# Function to check if command exists
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Check prerequisites
check_prerequisites() {
    print_status "Checking prerequisites..."
    
    if ! command_exists kind; then
        print_error "Kind is not installed. Please install Kind first."
        print_status "Install with: curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.20.0/kind-linux-amd64 && chmod +x ./kind && sudo mv ./kind /usr/local/bin/kind"
        exit 1
    fi
    
    if ! command_exists kubectl; then
        print_error "kubectl is not installed. Please install kubectl first."
        exit 1
    fi
    
    if ! command_exists docker; then
        print_error "Docker is not installed or not running. Please install and start Docker first."
        exit 1
    fi
    
    # Check if Docker daemon is running
    if ! docker info >/dev/null 2>&1; then
        print_error "Docker daemon is not running. Please start Docker first."
        exit 1
    fi
    
    if [ ! -f "$KIND_CONFIG_FILE" ]; then
        print_error "Kind configuration file '$KIND_CONFIG_FILE' not found."
        exit 1
    fi
    
    print_success "All prerequisites met"
}

# Create data directories
create_data_directories() {
    print_status "Creating data directories..."
    
    mkdir -p data/worker1
    mkdir -p data/worker2
    mkdir -p data/monitoring
    
    # Set proper permissions
    chmod 755 data/worker1 data/worker2 data/monitoring
    
    print_success "Data directories created"
}

# Create Kind cluster
create_cluster() {
    print_status "Creating Kind cluster '$CLUSTER_NAME'..."
    
    # Check if cluster already exists
    if kind get clusters | grep -q "^$CLUSTER_NAME$"; then
        print_warning "Cluster '$CLUSTER_NAME' already exists"
        read -p "Do you want to delete and recreate it? (y/N): " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            print_status "Deleting existing cluster..."
            kind delete cluster --name "$CLUSTER_NAME"
        else
            print_status "Using existing cluster"
            return 0
        fi
    fi
    
    # Create the cluster
    kind create cluster --config "$KIND_CONFIG_FILE" --name "$CLUSTER_NAME"
    
    # Wait for cluster to be ready
    print_status "Waiting for cluster to be ready..."
    kubectl cluster-info --context "kind-$CLUSTER_NAME"
    kubectl wait --for=condition=Ready nodes --all --timeout=300s
    
    print_success "Kind cluster created and ready"
}

# Install NGINX Ingress controller
install_nginx_ingress() {
    print_status "Installing NGINX Ingress controller..."
    
    # Apply NGINX ingress controller
    kubectl apply -f "https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-$NGINX_VERSION/deploy/static/provider/kind/deploy.yaml"
    
    # Wait for NGINX ingress controller to be ready
    print_status "Waiting for NGINX ingress controller to be ready..."
    kubectl wait --namespace ingress-nginx \
        --for=condition=ready pod \
        --selector=app.kubernetes.io/component=controller \
        --timeout=300s
    
    # Verify installation
    if kubectl get pods -n ingress-nginx | grep -q "controller.*Running"; then
        print_success "NGINX Ingress controller installed and running"
    else
        print_error "NGINX Ingress controller installation failed"
        exit 1
    fi
}

# Install metrics-server
install_metrics_server() {
    print_status "Installing metrics-server..."
    
    # Download and modify metrics-server manifest for Kind
    kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/$METRICS_SERVER_VERSION/components.yaml"
    
    # Patch metrics-server for Kind (disable TLS verification)
    kubectl patch deployment metrics-server -n kube-system --type='json' -p='[
        {
            "op": "add",
            "path": "/spec/template/spec/containers/0/args/-",
            "value": "--kubelet-insecure-tls"
        },
        {
            "op": "add",
            "path": "/spec/template/spec/containers/0/args/-",
            "value": "--kubelet-preferred-address-types=InternalIP"
        }
    ]'
    
    # Wait for metrics-server to be ready
    print_status "Waiting for metrics-server to be ready..."
    kubectl wait --namespace kube-system \
        --for=condition=ready pod \
        --selector=k8s-app=metrics-server \
        --timeout=300s
    
    # Verify metrics-server is working
    sleep 10  # Give it a moment to collect initial metrics
    if kubectl top nodes >/dev/null 2>&1; then
        print_success "Metrics-server installed and working"
    else
        print_warning "Metrics-server installed but may need more time to collect metrics"
    fi
}

# Create necessary namespaces
create_namespaces() {
    print_status "Creating namespaces..."
    
    # Create development namespace
    kubectl create namespace oriane-dev --dry-run=client -o yaml | kubectl apply -f -
    
    # Create system namespace if needed
    kubectl create namespace oriane-system --dry-run=client -o yaml | kubectl apply -f -
    
    print_success "Namespaces created"
}

# Display cluster information
display_cluster_info() {
    print_success "Kind cluster setup complete!"
    echo
    echo "Cluster Information:"
    echo "==================="
    echo "Cluster Name: $CLUSTER_NAME"
    echo "Kubernetes Version: $(kubectl version --short --client | grep Client | awk '{print $3}')"
    echo "Context: kind-$CLUSTER_NAME"
    echo
    echo "Nodes:"
    kubectl get nodes -o wide
    echo
    echo "Ingress Controller:"
    kubectl get pods -n ingress-nginx
    echo
    echo "Metrics Server:"
    kubectl get pods -n kube-system -l k8s-app=metrics-server
    echo
    echo "Namespaces:"
    kubectl get namespaces | grep oriane
    echo
    echo "Port Mappings (from kind-config.yaml):"
    echo "- Qdrant HTTP API: localhost:6333"
    echo "- Qdrant gRPC API: localhost:6334"
    echo "- Grafana: localhost:3000"
    echo "- Prometheus: localhost:9090"
    echo "- HTTP Ingress: localhost:80"
    echo "- HTTPS Ingress: localhost:443"
    echo
    print_status "Next steps:"
    echo "1. Run './k8s/scripts/deploy-local.sh' to deploy OrianeVectorDB"
    echo "2. Run './k8s/scripts/test-qdrant.sh' to run health checks and tests"
}

# Main execution
main() {
    echo "======================================"
    echo "OrianeVectorDB Kind Cluster Setup"
    echo "======================================"
    echo
    
    check_prerequisites
    create_data_directories
    create_cluster
    install_nginx_ingress
    install_metrics_server
    create_namespaces
    display_cluster_info
}

# Handle script interruption
trap 'print_error "Script interrupted"; exit 1' INT TERM

# Run main function
main "$@"
