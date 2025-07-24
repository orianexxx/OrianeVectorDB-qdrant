#!/bin/bash

# Convenience script to run all local development scripts in sequence
# This script sets up Kind cluster, deploys OrianeVectorDB, and runs tests

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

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

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Main execution
main() {
    echo "================================================"
    echo "OrianeVectorDB Complete Local Development Setup"
    echo "================================================"
    echo
    print_status "This script will:"
    echo "1. Setup Kind cluster with 3 nodes"
    echo "2. Install NGINX ingress controller and metrics-server"
    echo "3. Deploy OrianeVectorDB using development overlay"
    echo "4. Run comprehensive tests and benchmarks"
    echo
    
    # Confirmation prompt
    read -p "Do you want to continue? (y/N): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        print_status "Setup cancelled."
        exit 0
    fi
    
    # Step 1: Setup Kind cluster
    echo
    print_status "Step 1/3: Setting up Kind cluster..."
    echo "==========================================="
    if ! "$SCRIPT_DIR/setup-kind.sh"; then
        print_error "Kind cluster setup failed"
        exit 1
    fi
    print_success "Kind cluster setup completed"
    
    # Wait a moment before proceeding
    sleep 2
    
    # Step 2: Deploy OrianeVectorDB
    echo
    print_status "Step 2/3: Deploying OrianeVectorDB..."
    echo "======================================"
    if ! "$SCRIPT_DIR/deploy-local.sh"; then
        print_error "OrianeVectorDB deployment failed"
        exit 1
    fi
    print_success "OrianeVectorDB deployment completed"
    
    # Wait a moment for services to stabilize
    sleep 5
    
    # Step 3: Run tests
    echo
    print_status "Step 3/3: Running tests and benchmarks..."
    echo "=========================================="
    if ! "$SCRIPT_DIR/test-qdrant.sh"; then
        print_error "Tests failed"
        exit 1
    fi
    print_success "All tests completed successfully"
    
    # Final summary
    echo
    echo "================================================"
    print_success "OrianeVectorDB local development environment is ready!"
    echo "================================================"
    echo
    echo "Access Information:"
    echo "- HTTP API: http://localhost:6333"
    echo "- gRPC API: localhost:6334"
    echo "- Web UI: http://localhost:6333/dashboard"
    echo
    echo "Quick commands:"
    echo "- View pods: kubectl get pods -n oriane-dev"
    echo "- View logs: kubectl logs -f -n oriane-dev -l app=qdrant"
    echo "- Health check: curl http://localhost:6333/health"
    echo "- Collections: curl http://localhost:6333/collections"
    echo
    print_status "Happy developing! 🚀"
}

# Handle script interruption
trap 'print_error "Setup interrupted"; exit 1' INT TERM

# Run main function
main "$@"
