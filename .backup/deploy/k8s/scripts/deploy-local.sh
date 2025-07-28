#!/bin/bash

# Deploy OrianeVectorDB to local Kind cluster
# This script applies the development overlay, waits for pods to be ready, and sets up port forwarding

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
CLUSTER_NAME="oriane-vectordb-cluster"
NAMESPACE="oriane-dev"
OVERLAY_PATH="k8s/overlays/dev"
TIMEOUT="600s"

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
    
    if ! command_exists kubectl; then
        print_error "kubectl is not installed. Please install kubectl first."
        exit 1
    fi
    
    if ! command_exists kustomize; then
        print_warning "kustomize not found, using kubectl's built-in kustomize"
    fi
    
    # Check if Kind cluster is running
    if ! kubectl cluster-info --context "kind-$CLUSTER_NAME" >/dev/null 2>&1; then
        print_error "Kind cluster '$CLUSTER_NAME' is not running or accessible."
        print_status "Please run './k8s/scripts/setup-kind.sh' first to create the cluster."
        exit 1
    fi
    
    # Check if overlay exists
    if [ ! -d "$OVERLAY_PATH" ]; then
        print_error "Development overlay directory '$OVERLAY_PATH' not found."
        exit 1
    fi
    
    print_success "All prerequisites met"
}

# Check cluster status
check_cluster_status() {
    print_status "Checking cluster status..."
    
    # Set context to Kind cluster
    kubectl config use-context "kind-$CLUSTER_NAME"
    
    # Check if nodes are ready
    if ! kubectl get nodes | grep -q "Ready"; then
        print_error "Cluster nodes are not ready"
        exit 1
    fi
    
    # Check if NGINX ingress is running
    if ! kubectl get pods -n ingress-nginx | grep -q "controller.*Running"; then
        print_warning "NGINX ingress controller is not running"
        print_status "Attempting to install NGINX ingress..."
        ./k8s/scripts/setup-kind.sh
    fi
    
    print_success "Cluster is ready"
}

# Create namespace if it doesn't exist
ensure_namespace() {
    print_status "Ensuring namespace '$NAMESPACE' exists..."
    
    kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
    
    print_success "Namespace '$NAMESPACE' ready"
}

# Apply development overlay
apply_overlay() {
    print_status "Applying development overlay..."
    
    # Apply the overlay using kustomize
    if command_exists kustomize; then
        kustomize build "$OVERLAY_PATH" | kubectl apply -f -
    else
        kubectl apply -k "$OVERLAY_PATH"
    fi
    
    print_success "Development overlay applied"
}

# Wait for pods to be ready
wait_for_pods() {
    print_status "Waiting for pods to be ready..."
    
    # Wait for StatefulSet to be ready
    print_status "Waiting for StatefulSet 'dev-qdrant' to be ready..."
    kubectl rollout status statefulset/dev-qdrant -n "$NAMESPACE" --timeout="$TIMEOUT"
    
    # Wait for all pods in namespace to be ready
    print_status "Waiting for all pods to be ready..."
    kubectl wait --for=condition=Ready pods --all -n "$NAMESPACE" --timeout="$TIMEOUT"
    
    # Check pod status
    print_status "Pod status:"
    kubectl get pods -n "$NAMESPACE" -o wide
    
    print_success "All pods are ready"
}

# Setup port forwarding
setup_port_forwarding() {
    print_status "Setting up port forwarding..."
    
    # Kill any existing port-forward processes
    pkill -f "kubectl.*port-forward" || true
    
    # Give it a moment to clean up
    sleep 2
    
    # Get the pod name
    POD_NAME=$(kubectl get pods -n "$NAMESPACE" -l app=qdrant -o jsonpath='{.items[0].metadata.name}')
    
    if [ -z "$POD_NAME" ]; then
        print_error "No Qdrant pod found"
        exit 1
    fi
    
    print_status "Setting up port forwarding for pod: $POD_NAME"
    
    # Start port forwarding in background
    kubectl port-forward -n "$NAMESPACE" pod/"$POD_NAME" 6333:6333 > /tmp/qdrant-http-port-forward.log 2>&1 &
    QDRANT_HTTP_PF_PID=$!
    
    kubectl port-forward -n "$NAMESPACE" pod/"$POD_NAME" 6334:6334 > /tmp/qdrant-grpc-port-forward.log 2>&1 &
    QDRANT_GRPC_PF_PID=$!
    
    # Wait a moment for port forwarding to establish
    sleep 3
    
    # Check if port forwarding is working
    if ps -p $QDRANT_HTTP_PF_PID > /dev/null && ps -p $QDRANT_GRPC_PF_PID > /dev/null; then
        print_success "Port forwarding established"
        echo "  - HTTP API: localhost:6333"
        echo "  - gRPC API: localhost:6334"
        
        # Save PIDs for cleanup
        echo $QDRANT_HTTP_PF_PID > /tmp/qdrant-http-pf.pid
        echo $QDRANT_GRPC_PF_PID > /tmp/qdrant-grpc-pf.pid
    else
        print_error "Port forwarding failed to establish"
        exit 1
    fi
}

# Setup service port forwarding for additional services
setup_service_port_forwarding() {
    print_status "Setting up service port forwarding..."
    
    # Port forward to the service (alternative access method)
    kubectl port-forward -n "$NAMESPACE" svc/dev-qdrant-service 16333:6333 > /tmp/qdrant-service-port-forward.log 2>&1 &
    SERVICE_PF_PID=$!
    
    sleep 2
    
    if ps -p $SERVICE_PF_PID > /dev/null; then
        print_success "Service port forwarding established on localhost:16333"
        echo $SERVICE_PF_PID > /tmp/qdrant-service-pf.pid
    else
        print_warning "Service port forwarding failed (this is optional)"
    fi
}

# Test basic connectivity
test_connectivity() {
    print_status "Testing connectivity..."
    
    # Wait a moment for services to be fully ready
    sleep 5
    
    # Test HTTP API
    if curl -s -f http://localhost:6333/readiness >/dev/null 2>&1; then
        print_success "HTTP API is accessible at http://localhost:6333"
    else
        print_warning "HTTP API may not be ready yet, please wait a moment and try again"
    fi
    
    # Test health endpoint
    if curl -s -f http://localhost:6333/health >/dev/null 2>&1; then
        print_success "Health check endpoint is responding"
    else
        print_warning "Health check endpoint may not be ready yet"
    fi
}

# Display deployment information
display_deployment_info() {
    print_success "OrianeVectorDB deployment complete!"
    echo
    echo "Deployment Information:"
    echo "======================"
    echo "Namespace: $NAMESPACE"
    echo "Cluster: $CLUSTER_NAME"
    echo "Context: kind-$CLUSTER_NAME"
    echo
    echo "Resources:"
    kubectl get all -n "$NAMESPACE"
    echo
    echo "Persistent Volumes:"
    kubectl get pv | grep "$NAMESPACE" || echo "No persistent volumes found"
    echo
    echo "Access Information:"
    echo "==================="
    echo "HTTP API: http://localhost:6333"
    echo "gRPC API: localhost:6334"
    echo "Service (alternative): http://localhost:16333"
    echo
    echo "Health Check: curl http://localhost:6333/health"
    echo "Collections: curl http://localhost:6333/collections"
    echo "Web UI: http://localhost:6333/dashboard"
    echo
    print_status "Useful commands:"
    echo "- View logs: kubectl logs -f -n $NAMESPACE -l app=qdrant"
    echo "- Get pods: kubectl get pods -n $NAMESPACE"
    echo "- Describe pod: kubectl describe pod -n $NAMESPACE [pod-name]"
    echo "- Port forward cleanup: pkill -f 'kubectl.*port-forward'"
    echo
    print_status "Next steps:"
    echo "1. Run './k8s/scripts/test-qdrant.sh' to perform health checks and tests"
    echo "2. Access the Web UI at http://localhost:6333/dashboard"
    echo "3. Start developing with the API at http://localhost:6333"
}

# Cleanup function
cleanup() {
    print_status "Cleaning up..."
    
    # Kill port forwarding processes if they exist
    if [ -f /tmp/qdrant-http-pf.pid ]; then
        kill $(cat /tmp/qdrant-http-pf.pid) 2>/dev/null || true
        rm -f /tmp/qdrant-http-pf.pid
    fi
    
    if [ -f /tmp/qdrant-grpc-pf.pid ]; then
        kill $(cat /tmp/qdrant-grpc-pf.pid) 2>/dev/null || true
        rm -f /tmp/qdrant-grpc-pf.pid
    fi
    
    if [ -f /tmp/qdrant-service-pf.pid ]; then
        kill $(cat /tmp/qdrant-service-pf.pid) 2>/dev/null || true
        rm -f /tmp/qdrant-service-pf.pid
    fi
}

# Main execution
main() {
    echo "======================================"
    echo "OrianeVectorDB Local Deployment"
    echo "======================================"
    echo
    
    check_prerequisites
    check_cluster_status
    ensure_namespace
    apply_overlay
    wait_for_pods
    setup_port_forwarding
    setup_service_port_forwarding
    test_connectivity
    display_deployment_info
}

# Handle script interruption
trap 'print_error "Script interrupted"; cleanup; exit 1' INT TERM

# Run main function
main "$@"
