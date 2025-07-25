#!/bin/bash

# Oriane VectorDB Public Endpoint Discovery Script
# This script automatically discovers and displays all public access endpoints
# for the Oriane VectorDB deployment with connectivity testing.

set -euo pipefail

# Configuration
NAMESPACE="oriane-system"
TIMEOUT=5

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Functions
print_header() {
    echo -e "${BLUE}======================================${NC}"
    echo -e "${BLUE}Oriane VectorDB Public Access Endpoints${NC}"
    echo -e "${BLUE}======================================${NC}"
    echo
}

print_section() {
    echo -e "${YELLOW}$1${NC}"
}

print_success() {
    echo -e "${GREEN}✅ $1${NC}"
}

print_error() {
    echo -e "${RED}❌ $1${NC}"
}

print_warning() {
    echo -e "${YELLOW}⚠️  $1${NC}"
}

check_prerequisites() {
    if ! command -v kubectl &> /dev/null; then
        print_error "kubectl is not installed or not in PATH"
        exit 1
    fi
    
    if ! command -v curl &> /dev/null; then
        print_warning "curl is not installed - connectivity tests will be skipped"
        CURL_AVAILABLE=false
    else
        CURL_AVAILABLE=true
    fi
    
    # Check kubectl access
    if ! kubectl get namespace "$NAMESPACE" &> /dev/null; then
        print_error "Cannot access namespace '$NAMESPACE' or namespace does not exist"
        exit 1
    fi
}

test_endpoint() {
    local url="$1"
    local description="$2"
    local expected_status="${3:-200}"
    
    if [ "$CURL_AVAILABLE" = false ]; then
        echo "   $description: Skipped (curl not available)"
        return
    fi
    
    echo -n "   $description: "
    
    if timeout "$TIMEOUT" curl -s -k -f -o /dev/null -w "%{http_code}" "$url" 2>/dev/null | grep -q "$expected_status"; then
        print_success "OK"
        return 0
    else
        print_error "Failed"
        return 1
    fi
}

get_loadbalancer_endpoints() {
    print_section "1. Network Load Balancer (Production SSL):"
    echo "   Service: qdrant-loadbalancer"
    
    local nlb_dns
    nlb_dns=$(kubectl get service qdrant-loadbalancer -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || echo "")
    
    if [ -n "$nlb_dns" ]; then
        echo "   DNS: $nlb_dns"
        echo "   HTTPS API: https://$nlb_dns"
        echo "   HTTP API: https://$nlb_dns (redirects from port 6333)"
        echo "   gRPC: $nlb_dns:6334 (plain)"
        echo "   gRPC TLS: $nlb_dns:6335 (TLS)"
        echo "   Dashboard: https://$nlb_dns/dashboard"
        print_success "Available"
        
        # Return the DNS for testing
        echo "$nlb_dns"
    else
        print_error "Not available or pending"
        echo ""
    fi
}

get_basic_nlb_endpoints() {
    print_section "2. Basic Network Load Balancer (Development):"
    echo "   Service: qdrant-nlb-basic"
    
    local basic_nlb_dns
    basic_nlb_dns=$(kubectl get service qdrant-nlb-basic -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || echo "")
    
    if [ -n "$basic_nlb_dns" ]; then
        echo "   DNS: $basic_nlb_dns"
        echo "   HTTP API: http://$basic_nlb_dns:6333"
        echo "   gRPC: $basic_nlb_dns:6334"
        echo "   Dashboard: http://$basic_nlb_dns:6333/dashboard"
        print_success "Available"
        
        # Return the DNS for testing
        echo "$basic_nlb_dns"
    else
        print_error "Not available or pending"
        echo ""
    fi
}

get_alb_endpoints() {
    print_section "3. Application Load Balancer (HTTP/HTTPS Ingress):"
    echo "   Ingress: qdrant-ingress"
    
    local alb_dns
    alb_dns=$(kubectl get ingress qdrant-ingress -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || echo "")
    
    if [ -n "$alb_dns" ]; then
        echo "   ALB DNS: $alb_dns"
        echo "   Direct ALB: https://$alb_dns"
        
        # Check for custom domains
        local custom_hosts
        custom_hosts=$(kubectl get ingress qdrant-ingress -n "$NAMESPACE" -o jsonpath='{.spec.rules[*].host}' 2>/dev/null || echo "")
        
        if [ -n "$custom_hosts" ]; then
            echo "   Custom Domains:"
            for host in $custom_hosts; do
                if [[ "$host" != *"yourdomain.com"* ]]; then
                    echo "     - https://$host"
                fi
            done
        fi
        
        print_success "Available"
        
        # Return the DNS for testing
        echo "$alb_dns"
    else
        print_error "Not available or pending"
        echo ""
    fi
}

get_nginx_ingress_endpoints() {
    print_section "4. NGINX Ingress Controller:"
    echo "   Service: ingress-nginx-controller"
    
    local nginx_dns
    nginx_dns=$(kubectl get service ingress-nginx-controller -n ingress-nginx -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || echo "")
    
    if [ -n "$nginx_dns" ]; then
        echo "   DNS: $nginx_dns"
        echo "   HTTPS: https://$nginx_dns"
        echo "   HTTP: http://$nginx_dns"
        
        # Check for configured hosts
        local nginx_hosts
        nginx_hosts=$(kubectl get ingress -n "$NAMESPACE" -o jsonpath='{.items[?(@.spec.ingressClassName=="nginx")].spec.rules[*].host}' 2>/dev/null || echo "")
        
        if [ -n "$nginx_hosts" ]; then
            echo "   Configured Hosts:"
            for host in $nginx_hosts; do
                echo "     - https://$host"
            done
        fi
        
        print_success "Available"
        
        # Return the DNS for testing
        echo "$nginx_dns"
    else
        print_error "Not available or pending"
        echo ""
    fi
}

run_connectivity_tests() {
    local nlb_dns="$1"
    local basic_nlb_dns="$2"
    local alb_dns="$3"
    local nginx_dns="$4"
    
    print_section "5. Connectivity Tests:"
    
    local test_count=0
    local success_count=0
    
    if [ -n "$nlb_dns" ]; then
        test_endpoint "https://$nlb_dns/health" "NLB SSL Health Check" && ((success_count++))
        test_endpoint "https://$nlb_dns/dashboard" "NLB SSL Dashboard" && ((success_count++))
        test_endpoint "https://$nlb_dns/telemetry" "NLB SSL Telemetry" && ((success_count++))
        ((test_count+=3))
    fi
    
    if [ -n "$basic_nlb_dns" ]; then
        test_endpoint "http://$basic_nlb_dns:6333/health" "Basic NLB Health Check" && ((success_count++))
        test_endpoint "http://$basic_nlb_dns:6333/dashboard" "Basic NLB Dashboard" && ((success_count++))
        ((test_count+=2))
    fi
    
    if [ -n "$alb_dns" ]; then
        test_endpoint "https://$alb_dns/" "ALB Health Check" "404" && ((success_count++))
        ((test_count+=1))
    fi
    
    if [ -n "$nginx_dns" ]; then
        # Check if there are any configured hosts for NGINX
        local configured_hosts
        configured_hosts=$(kubectl get ingress -n "$NAMESPACE" -o jsonpath='{.items[?(@.spec.ingressClassName=="nginx")].spec.rules[*].host}' 2>/dev/null || echo "")
        
        for host in $configured_hosts; do
            if [[ "$host" != *"yourdomain.com"* ]] && [[ "$host" != *".local"* ]]; then
                test_endpoint "https://$host/" "NGINX Host ($host)" && ((success_count++))
                ((test_count++))
            fi
        done
    fi
    
    if [ $test_count -gt 0 ]; then
        echo
        echo "   Test Results: $success_count/$test_count passed"
        if [ $success_count -eq $test_count ]; then
            print_success "All connectivity tests passed!"
        elif [ $success_count -gt 0 ]; then
            print_warning "Some connectivity tests failed"
        else
            print_error "All connectivity tests failed"
        fi
    else
        print_warning "No endpoints available for testing"
    fi
}

display_service_status() {
    print_section "6. Service Status Summary:"
    
    echo "   LoadBalancer Services:"
    kubectl get services -n "$NAMESPACE" -o wide 2>/dev/null | grep -E "(LoadBalancer|TYPE)" || echo "     No LoadBalancer services found"
    
    echo
    echo "   Ingress Resources:"
    kubectl get ingress -n "$NAMESPACE" -o wide 2>/dev/null || echo "     No Ingress resources found"
    
    echo
    echo "   Pod Status:"
    kubectl get pods -n "$NAMESPACE" -l app=oriane-vectordb -o wide 2>/dev/null || echo "     No Qdrant pods found"
}

display_access_commands() {
    print_section "7. Quick Access Commands:"
    
    # Get the first available endpoint
    local primary_endpoint=""
    local nlb_dns
    nlb_dns=$(kubectl get service qdrant-loadbalancer -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || echo "")
    
    if [ -n "$nlb_dns" ]; then
        primary_endpoint="https://$nlb_dns"
    else
        local basic_nlb_dns
        basic_nlb_dns=$(kubectl get service qdrant-nlb-basic -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || echo "")
        if [ -n "$basic_nlb_dns" ]; then
            primary_endpoint="http://$basic_nlb_dns:6333"
        fi
    fi
    
    if [ -n "$primary_endpoint" ]; then
        echo "   # Health check"
        echo "   curl -k $primary_endpoint/health"
        echo
        echo "   # List collections"
        echo "   curl -k $primary_endpoint/collections"
        echo
        echo "   # View dashboard in browser"
        echo "   open $primary_endpoint/dashboard"
        echo
        echo "   # Get cluster information"
        echo "   curl -k $primary_endpoint/cluster"
        echo
        echo "   # Get telemetry"
        echo "   curl -k $primary_endpoint/telemetry"
    else
        print_warning "No accessible endpoints found - check service deployment"
    fi
}

display_dns_configuration() {
    print_section "8. DNS Configuration Needed:"
    
    # Check for custom domains that need DNS configuration
    local custom_hosts
    custom_hosts=$(kubectl get ingress -n "$NAMESPACE" -o jsonpath='{.items[*].spec.rules[*].host}' 2>/dev/null || echo "")
    
    local needs_dns=false
    local alb_dns
    alb_dns=$(kubectl get ingress qdrant-ingress -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || echo "")
    
    local nginx_dns
    nginx_dns=$(kubectl get service ingress-nginx-controller -n ingress-nginx -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || echo "")
    
    for host in $custom_hosts; do
        if [[ "$host" != *"yourdomain.com"* ]] && [[ "$host" != *".local"* ]]; then
            if [ "$needs_dns" = false ]; then
                echo "   The following custom domains need DNS configuration:"
                needs_dns=true
            fi
            
            echo "   Domain: $host"
            if [ -n "$alb_dns" ] && kubectl get ingress -n "$NAMESPACE" -o yaml | grep -q "ingressClassName.*alb"; then
                echo "     CNAME: $host -> $alb_dns"
            elif [ -n "$nginx_dns" ]; then
                echo "     CNAME: $host -> $nginx_dns"
            fi
        fi
    done
    
    if [ "$needs_dns" = false ]; then
        echo "   No custom domains requiring DNS configuration found"
        if [[ "$custom_hosts" == *"yourdomain.com"* ]]; then
            print_warning "Found placeholder domains (yourdomain.com) - update ingress configuration"
        fi
    fi
}

main() {
    print_header
    check_prerequisites
    
    echo
    local nlb_dns
    nlb_dns=$(get_loadbalancer_endpoints)
    echo
    
    local basic_nlb_dns
    basic_nlb_dns=$(get_basic_nlb_endpoints)
    echo
    
    local alb_dns
    alb_dns=$(get_alb_endpoints)
    echo
    
    local nginx_dns
    nginx_dns=$(get_nginx_ingress_endpoints)
    echo
    
    run_connectivity_tests "$nlb_dns" "$basic_nlb_dns" "$alb_dns" "$nginx_dns"
    echo
    
    display_service_status
    echo
    
    display_access_commands
    echo
    
    display_dns_configuration
    echo
    
    print_header
    echo -e "${GREEN}Endpoint discovery complete!${NC}"
    echo
}

# Handle script interruption
trap 'echo; print_error "Script interrupted"; exit 1' INT TERM

# Run main function
main "$@"
