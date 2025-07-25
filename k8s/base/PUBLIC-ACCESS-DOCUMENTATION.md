# Public Access URL Documentation

This document provides comprehensive information about accessing the Oriane VectorDB (Qdrant) deployment through public URLs, including security considerations and authentication setup.

## Overview

The Oriane VectorDB deployment supports multiple public access methods:
- **Network Load Balancer (NLB)**: Direct TCP access with SSL termination
- **Application Load Balancer (ALB)**: HTTP/HTTPS access through Kubernetes Ingress
- **Basic NLB**: Simplified load balancer without SSL termination

## Public Access Methods

### 1. Network Load Balancer (NLB) with SSL

The primary production-ready access method with full SSL termination and advanced configuration.

#### Service Configuration
- **Service Name**: `qdrant-loadbalancer`
- **Namespace**: `oriane-system`
- **Type**: LoadBalancer (AWS NLB)

#### Ports and Protocols
```
HTTP API:
- Port 6333: HTTP REST API (internal)
- Port 443: HTTPS REST API (SSL terminated)

gRPC API:
- Port 6334: gRPC (internal)
- Port 6335: gRPC with TLS

Health Check:
- Port 30000: Health check node port
```

#### Getting the LoadBalancer DNS Name

```bash
# Get the external IP/DNS name
kubectl get service qdrant-loadbalancer -n oriane-system

# Extract the external hostname
LOADBALANCER_DNS=$(kubectl get service qdrant-loadbalancer -n oriane-system -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
echo "LoadBalancer DNS: $LOADBALANCER_DNS"

# Test connectivity
curl -k https://$LOADBALANCER_DNS/health
```

#### Expected Output Format
```
NAME                   TYPE           CLUSTER-IP     EXTERNAL-IP                                                              PORT(S)
qdrant-loadbalancer    LoadBalancer   10.100.123.45  a1b2c3d4e5f6g7h8-1234567890.us-east-1.elb.amazonaws.com   6333:30333/TCP,443:30443/TCP,6334:30334/TCP,6335:30335/TCP
```

### 2. Basic Network Load Balancer

Simplified NLB configuration without SSL termination for development or internal use.

#### Service Configuration
- **Service Name**: `qdrant-nlb-basic`
- **Namespace**: `oriane-system`
- **Type**: LoadBalancer (AWS NLB)

#### Getting the Basic NLB DNS Name

```bash
# Get the external IP/DNS name
kubectl get service qdrant-nlb-basic -n oriane-system

# Extract the external hostname
BASIC_NLB_DNS=$(kubectl get service qdrant-nlb-basic -n oriane-system -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
echo "Basic NLB DNS: $BASIC_NLB_DNS"

# Test connectivity (HTTP only)
curl http://$BASIC_NLB_DNS:6333/health
```

### 3. Application Load Balancer (ALB) via Ingress

HTTP/HTTPS access through Kubernetes Ingress with ALB controller.

#### Ingress Configuration
- **Ingress Name**: `qdrant-ingress` (HTTP API) and `qdrant-grpc-ingress` (gRPC)
- **Namespace**: `oriane-system`
- **Ingress Class**: `alb`

#### Getting the ALB DNS Name

```bash
# Get ALB DNS from ingress
kubectl get ingress qdrant-ingress -n oriane-system

# Extract ALB hostname
ALB_DNS=$(kubectl get ingress qdrant-ingress -n oriane-system -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
echo "ALB DNS: $ALB_DNS"

# Test connectivity
curl https://$ALB_DNS/
```

#### Host-based Routing

The Ingress is configured for custom domain routing:

```yaml
# Default configuration (update these domains)
- qdrant.yourdomain.com: Main API access
- api.qdrant.yourdomain.com: API-specific access
- grpc.qdrant.yourdomain.com: gRPC access
```

#### DNS Configuration for Custom Domains

```bash
# Configure DNS records pointing to ALB
# A     qdrant.yourdomain.com      -> <ALB_DNS_NAME>
# A     api.qdrant.yourdomain.com  -> <ALB_DNS_NAME>
# A     grpc.qdrant.yourdomain.com -> <ALB_DNS_NAME>

# Or use CNAME records
# CNAME qdrant.yourdomain.com      -> <ALB_DNS_NAME>
# CNAME api.qdrant.yourdomain.com  -> <ALB_DNS_NAME>
# CNAME grpc.qdrant.yourdomain.com -> <ALB_DNS_NAME>
```

## Automated Endpoint Discovery

Two helper scripts are available to automatically discover and test your public endpoints:

### Full Endpoint Discovery
```bash
# Run comprehensive endpoint discovery with connectivity tests
./k8s/scripts/get-public-endpoints.sh
```

This script provides:
- All available LoadBalancer and Ingress endpoints
- Connectivity testing with health checks
- Service status summary
- Quick access commands
- DNS configuration requirements
- Color-coded status indicators

### Quick Status Check
```bash
# Run fast status overview
./k8s/scripts/quick-check.sh
```

This script provides:
- Fast overview of LoadBalancer services
- Ingress resource status
- Pod health summary
- Key endpoint URLs

### Script Features
- **Automatic Discovery**: No manual configuration needed
- **Health Testing**: Tests actual connectivity to endpoints
- **Multi-environment**: Detects all deployment types (NLB, ALB, NGINX)
- **DNS Validation**: Shows required DNS configurations
- **Error Handling**: Graceful handling of missing services

## Security Considerations

### 1. Network Security

#### Security Groups
Both LoadBalancer services use AWS Security Groups for network access control:

```yaml
# LoadBalancer security group configuration
service.beta.kubernetes.io/aws-load-balancer-security-groups: "sg-SECURITY_GROUP_ID_PLACEHOLDER"
service.beta.kubernetes.io/aws-load-balancer-manage-backend-security-group-rules: "true"
```

**Security Group Rules Needed:**
```
Inbound Rules:
- Port 443 (HTTPS): 0.0.0.0/0 - For public HTTPS access
- Port 6333 (HTTP): Internal/VPC only - For internal API access
- Port 6334 (gRPC): Internal/VPC only - For internal gRPC access
- Port 6335 (gRPC TLS): 0.0.0.0/0 - For public gRPC TLS access

Outbound Rules:
- All traffic to backend pods on appropriate ports
```

#### Source IP Restrictions
Optionally restrict access by source IP ranges:

```yaml
# In service-lb.yaml (currently commented out)
loadBalancerSourceRanges:
- "10.0.0.0/8"          # Private networks
- "172.16.0.0/12"       # Private networks
- "192.168.0.0/16"      # Private networks
- "203.0.113.0/24"      # Your office IP range
```

### 2. SSL/TLS Security

#### Certificate Management
- **SSL Certificates**: Managed through AWS Certificate Manager (ACM)
- **Certificate ARN**: Must be updated in service annotations
- **SSL Policy**: Uses `ELBSecurityPolicy-TLS-1-2-2017-01` for strong encryption

#### mTLS for Internal Communication
The deployment includes mutual TLS (mTLS) for inter-node communication:

```yaml
# Internal mTLS configuration
cluster:
  tls:
    enabled: true
    cert_file: /qdrant/tls/tls.crt
    key_file: /qdrant/tls/tls.key
    ca_file: /qdrant/tls/ca.crt
    client_auth_required: true
```

### 3. Access Logging and Monitoring

#### Load Balancer Access Logs
```yaml
# Access logging configuration
service.beta.kubernetes.io/aws-load-balancer-access-log-enabled: "true"
service.beta.kubernetes.io/aws-load-balancer-access-log-s3-bucket-name: "oriane-qdrant-backups-us-east-1"
service.beta.kubernetes.io/aws-load-balancer-access-log-s3-bucket-prefix: "nlb-access-logs"
```

#### Prometheus Metrics
```yaml
# Prometheus monitoring
prometheus.io/scrape: "true"
prometheus.io/port: "9090"
prometheus.io/path: "/metrics"
```

### 4. Rate Limiting (Ingress Only)

The ALB Ingress includes rate limiting configuration:

```yaml
# Rate limiting via ALB target group attributes
alb.ingress.kubernetes.io/target-group-attributes: |
  deregistration_delay.timeout_seconds=30,
  stickiness.enabled=false,
  load_balancing.algorithm.type=round_robin
```

For more advanced rate limiting, consider using:
- AWS WAF with ALB
- NGINX Ingress Controller with rate limiting
- API Gateway in front of the load balancer

## Authentication Setup

### 1. API Key Authentication

Qdrant supports API key authentication. Here's how to implement it:

#### Step 1: Generate API Key

```bash
# Generate a secure API key
API_KEY=$(openssl rand -hex 32)
echo "Generated API Key: $API_KEY"

# Store in Kubernetes secret
kubectl create secret generic qdrant-api-keys \
  --from-literal=api-key="$API_KEY" \
  -n oriane-system
```

#### Step 2: Configure Qdrant

Update the Qdrant configuration to enable API key authentication:

```yaml
# In configmap.yaml - add to config.yaml
service:
  enable_cors: true
  api_key: "${QDRANT_API_KEY}"
  read_timeout_ms: 60000
  write_timeout_ms: 60000
```

#### Step 3: Update Deployment

Mount the API key secret in the StatefulSet:

```yaml
# In statefulset.yaml
env:
- name: QDRANT_API_KEY
  valueFrom:
    secretKeyRef:
      name: qdrant-api-keys
      key: api-key
```

#### Step 4: Use API Key in Requests

```bash
# Example API requests with authentication
API_KEY="your-generated-api-key-here"
ENDPOINT="https://your-loadbalancer-dns"

# Health check with API key
curl -H "api-key: $API_KEY" "$ENDPOINT/health"

# List collections with API key
curl -H "api-key: $API_KEY" "$ENDPOINT/collections"

# Create collection with API key
curl -X PUT \
  -H "api-key: $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"vectors": {"size": 1536, "distance": "Cosine"}}' \
  "$ENDPOINT/collections/my_collection"
```

### 2. Network-Level Authentication (VPN/IP Restrictions)

#### VPN Access
For enhanced security, consider requiring VPN access:

1. **AWS VPN**: Set up AWS Client VPN for secure access
2. **IP Whitelisting**: Restrict LoadBalancer source ranges to VPN gateway IPs
3. **Private Load Balancer**: Use internal-facing load balancer with VPN access

```yaml
# Internal load balancer configuration
service.beta.kubernetes.io/aws-load-balancer-scheme: "internal"
loadBalancerSourceRanges:
- "10.0.0.0/8"  # Your VPN IP range
```

#### IP Whitelist Implementation

```bash
#!/bin/bash
# Script to update IP whitelist for load balancer

ALLOWED_IPS=(
    "203.0.113.0/24"    # Office network
    "198.51.100.0/24"   # Partner network
    "192.0.2.0/24"      # Home office
)

# Update service with IP restrictions
kubectl patch service qdrant-loadbalancer -n oriane-system -p '{
  "spec": {
    "loadBalancerSourceRanges": ["'$(IFS=,; echo "${ALLOWED_IPS[*]}")'""]
  }
}'
```

### 3. OAuth2/OIDC Integration (Advanced)

For enterprise-grade authentication, consider integrating OAuth2/OIDC:

#### Option 1: OAuth2 Proxy

Deploy OAuth2 Proxy in front of Qdrant:

```yaml
# oauth2-proxy deployment
apiVersion: apps/v1
kind: Deployment
metadata:
  name: qdrant-oauth2-proxy
  namespace: oriane-system
spec:
  replicas: 2
  selector:
    matchLabels:
      app: qdrant-oauth2-proxy
  template:
    metadata:
      labels:
        app: qdrant-oauth2-proxy
    spec:
      containers:
      - name: oauth2-proxy
        image: quay.io/oauth2-proxy/oauth2-proxy:latest
        args:
        - --provider=oidc
        - --upstream=http://qdrant-service:6333
        - --oidc-issuer-url=https://your-oidc-provider.com
        - --client-id=your-client-id
        - --client-secret=your-client-secret
        - --cookie-secret=your-cookie-secret
        - --email-domain=yourdomain.com
        ports:
        - containerPort: 4180
```

#### Option 2: AWS ALB with OIDC

Configure ALB Ingress for OIDC authentication:

```yaml
# OIDC authentication annotations
alb.ingress.kubernetes.io/auth-type: oidc
alb.ingress.kubernetes.io/auth-idp-oidc: |
  {
    "issuer": "https://your-oidc-provider.com",
    "authorizationEndpoint": "https://your-oidc-provider.com/auth",
    "tokenEndpoint": "https://your-oidc-provider.com/token",
    "userInfoEndpoint": "https://your-oidc-provider.com/userinfo",
    "secretName": "oidc-client-secret"
  }
```

## Client Connection Examples

### Python Client with Authentication

```python
#!/usr/bin/env python3
import requests
from qdrant_client import QdrantClient

# Configuration
QDRANT_HOST = "your-loadbalancer-dns"
QDRANT_PORT = 443  # HTTPS port
API_KEY = "your-api-key"

# HTTP Client with API Key
def test_http_api():
    headers = {"api-key": API_KEY}
    
    # Health check
    response = requests.get(f"https://{QDRANT_HOST}/health", 
                          headers=headers, verify=False)
    print(f"Health check: {response.json()}")
    
    # List collections
    response = requests.get(f"https://{QDRANT_HOST}/collections", 
                          headers=headers, verify=False)
    print(f"Collections: {response.json()}")

# gRPC Client with TLS
def test_grpc_client():
    client = QdrantClient(
        host=QDRANT_HOST,
        port=6335,  # gRPC TLS port
        api_key=API_KEY,
        https=True,
        verify=False  # For self-signed certificates
    )
    
    # Test connection
    collections = client.get_collections()
    print(f"Collections via gRPC: {collections}")

if __name__ == "__main__":
    print("Testing HTTP API...")
    test_http_api()
    
    print("\nTesting gRPC API...")
    test_grpc_client()
```

### cURL Examples

```bash
#!/bin/bash
# Complete cURL examples for all endpoints

API_KEY="your-api-key"
NLB_DNS="your-nlb-dns"
ALB_DNS="your-alb-dns"

echo "=== Network Load Balancer (HTTPS) ==="
# Health check
curl -H "api-key: $API_KEY" -k "https://$NLB_DNS/health"

# List collections
curl -H "api-key: $API_KEY" -k "https://$NLB_DNS/collections"

# Create collection
curl -X PUT \
  -H "api-key: $API_KEY" \
  -H "Content-Type: application/json" \
  -k "https://$NLB_DNS/collections/test" \
  -d '{"vectors": {"size": 1536, "distance": "Cosine"}}'

echo -e "\n\n=== Application Load Balancer (HTTPS) ==="
# Health check via ALB
curl -H "api-key: $API_KEY" -k "https://$ALB_DNS/"

# API access via custom domain (if configured)
curl -H "api-key: $API_KEY" "https://qdrant.yourdomain.com/collections"
```

## Monitoring and Troubleshooting

### Health Check Endpoints

```bash
# Primary health endpoints
curl -k https://your-endpoint/health          # Basic health
curl -k https://your-endpoint/readiness      # Readiness check
curl -k https://your-endpoint/cluster        # Cluster status
curl -k https://your-endpoint/telemetry      # System metrics
```

### Service Status Monitoring

```bash
#!/bin/bash
# Monitor all public services

NAMESPACE="oriane-system"

echo "Checking LoadBalancer Services..."
kubectl get services -n $NAMESPACE -o wide

echo -e "\nChecking Ingress Resources..."
kubectl get ingress -n $NAMESPACE -o wide

echo -e "\nChecking Pod Status..."
kubectl get pods -n $NAMESPACE -l app=oriane-vectordb

echo -e "\nChecking Service Endpoints..."
kubectl get endpoints -n $NAMESPACE
```

### Common Issues and Solutions

#### 0. Quick Diagnostics
```bash
# Run comprehensive endpoint discovery for detailed diagnostics
./k8s/scripts/get-public-endpoints.sh

# Quick status overview
./k8s/scripts/quick-check.sh
```

#### 1. LoadBalancer Pending State
```bash
# Check AWS Load Balancer Controller
kubectl get pods -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller

# Check service events
kubectl describe service qdrant-loadbalancer -n oriane-system
```

#### 2. SSL Certificate Issues
```bash
# Verify certificate ARN in service
kubectl get service qdrant-loadbalancer -n oriane-system -o yaml | grep certificate

# Check AWS Certificate Manager
aws acm list-certificates --region us-east-1
```

#### 3. Ingress Not Working
```bash
# Check ALB Ingress Controller
kubectl get pods -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller

# Check ingress events
kubectl describe ingress qdrant-ingress -n oriane-system
```

#### 4. Authentication Failures
```bash
# Verify API key secret
kubectl get secret qdrant-api-keys -n oriane-system -o yaml

# Check if API key is properly mounted
kubectl exec -n oriane-system qdrant-0 -- env | grep QDRANT_API_KEY
```

## Best Practices

### Production Deployment
1. **Use SSL/TLS**: Always use the full LoadBalancer with SSL termination
2. **API Keys**: Implement API key authentication for all production access
3. **IP Restrictions**: Limit access to known IP ranges when possible
4. **Monitoring**: Set up comprehensive monitoring and alerting
5. **Access Logs**: Enable and monitor access logs for security

### Development/Testing
1. **Basic NLB**: Use the basic NLB for development environments
2. **Port Forwarding**: Consider kubectl port-forward for local development
3. **Test Scripts**: Use the provided test scripts for validation

### Security Hardening
1. **Regular Updates**: Keep certificates and API keys updated
2. **Access Review**: Regularly review and audit access patterns
3. **Network Policies**: Implement Kubernetes NetworkPolicies
4. **WAF Integration**: Consider AWS WAF for additional protection

## Access URL Quick Reference

| Access Method | URL Format | Port | Protocol | Use Case |
|---------------|------------|------|----------|----------|
| NLB SSL API | `https://nlb-dns` | 443 | HTTPS | Production API |
| NLB gRPC TLS | `nlb-dns:6335` | 6335 | gRPC/TLS | Production gRPC |
| Basic NLB API | `http://basic-nlb-dns:6333` | 6333 | HTTP | Development |
| Basic NLB gRPC | `basic-nlb-dns:6334` | 6334 | gRPC | Development |
| ALB Direct | `https://alb-dns` | 443 | HTTPS | Web access |
| ALB Custom | `https://qdrant.domain.com` | 443 | HTTPS | Production web |

---

**Note**: Replace placeholder values (DNS names, API keys, domains) with your actual configuration values before use.

Contributors: Alex Colls
