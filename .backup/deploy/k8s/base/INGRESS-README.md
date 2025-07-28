# Oriane VectorDB - Ingress and External Access Configuration

This document describes the ingress configuration for Oriane VectorDB, including TLS termination, WebSocket support for gRPC, and rate limiting designed for million-request scale.

## Overview

The ingress configuration provides:
- NGINX Ingress Controller with TLS termination
- Cert-manager integration for automatic SSL certificate management
- WebSocket support for gRPC connections
- Advanced rate limiting and request size limits
- Security headers and performance optimizations
- Multiple host configurations for different access patterns

## Files Structure

- `ingress.yaml` - Main ingress configuration with HTTP and gRPC routes
- `certificate.yaml` - Cert-manager certificates for TLS
- `cluster-issuer.yaml` - ClusterIssuer configurations for Let's Encrypt
- `nginx-config.yaml` - NGINX performance and scaling configurations
- `middleware.yaml` - Rate limiting and security middleware

## Prerequisites

Before deploying the ingress configuration, ensure you have:

1. **NGINX Ingress Controller** installed in your cluster
2. **Cert-manager** installed for automatic TLS certificate management
3. **DNS records** configured for your domains
4. **kubectl** access to your Kubernetes cluster

### Installing Prerequisites

```bash
# Install NGINX Ingress Controller
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.8.2/deploy/static/provider/cloud/deploy.yaml

# Install Cert-manager
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.13.0/cert-manager.yaml

# Wait for cert-manager to be ready
kubectl wait --for=condition=Available --timeout=300s deployment/cert-manager -n cert-manager
kubectl wait --for=condition=Available --timeout=300s deployment/cert-manager-webhook -n cert-manager
kubectl wait --for=condition=Available --timeout=300s deployment/cert-manager-cainjector -n cert-manager
```

## Configuration

### Environment Variables

Update the `.env.k8s` file with your specific configuration:

```bash
# Network Configuration
INGRESS_HOST=your-domain.com
INGRESS_API_HOST=api.your-domain.com
INGRESS_GRPC_HOST=grpc.your-domain.com

# Certificate Configuration
CERT_MANAGER_EMAIL=your-email@your-domain.com
CLUSTER_ISSUER=letsencrypt-prod

# Rate Limiting (adjust based on your requirements)
RATE_LIMIT_REQUESTS_PER_MINUTE=1000
RATE_LIMIT_BURST=200
GRPC_RATE_LIMIT_REQUESTS_PER_MINUTE=500
GRPC_RATE_LIMIT_BURST=100
```

### DNS Configuration

Configure DNS records for your domains:

```
A     your-domain.com        -> <INGRESS_CONTROLLER_IP>
A     api.your-domain.com    -> <INGRESS_CONTROLLER_IP>
A     grpc.your-domain.com   -> <INGRESS_CONTROLLER_IP>
```

## Deployment

Deploy the ingress configuration in the following order:

```bash
# 1. Create the namespace (if not exists)
kubectl create namespace oriane-system

# 2. Deploy ClusterIssuer (update email address first!)
kubectl apply -f k8s/base/cluster-issuer.yaml

# 3. Deploy certificates
kubectl apply -f k8s/base/certificate.yaml

# 4. Deploy NGINX configuration
kubectl apply -f k8s/base/nginx-config.yaml

# 5. Deploy middleware (optional - for Traefik users)
kubectl apply -f k8s/base/middleware.yaml

# 6. Deploy ingress
kubectl apply -f k8s/base/ingress.yaml
```

## Verification

### Check Ingress Status

```bash
# Check ingress resources
kubectl get ingress -n oriane-system

# Check ingress details
kubectl describe ingress qdrant-ingress -n oriane-system
kubectl describe ingress qdrant-grpc-ingress -n oriane-system
```

### Check Certificate Status

```bash
# Check certificates
kubectl get certificates -n oriane-system

# Check certificate details
kubectl describe certificate qdrant-tls -n oriane-system
kubectl describe certificate qdrant-grpc-tls -n oriane-system

# Check certificate secrets
kubectl get secrets -n oriane-system | grep tls
```

### Test Connectivity

```bash
# Test HTTP endpoint
curl -k https://your-domain.com/

# Test gRPC endpoint (requires grpcurl)
grpcurl -insecure grpc.your-domain.com:443 list

# Test with proper certificates
curl https://your-domain.com/collections
```

## Rate Limiting Configuration

The ingress is configured with the following rate limits for million-request scale:

### HTTP API Limits
- **Global Rate**: 1000 requests per minute per IP
- **Burst**: 200 requests
- **Connection Limit**: 200 concurrent connections per IP
- **Request Size**: Maximum 100MB

### gRPC Limits
- **Rate**: 500 requests per minute per IP
- **Burst**: 100 requests
- **Connection Limit**: 100 concurrent connections per IP

### Whitelisted Networks
Private networks are whitelisted from rate limiting:
- `10.0.0.0/8`
- `172.16.0.0/12`
- `192.168.0.0/16`

## Performance Optimizations

### NGINX Optimizations
- **Worker Processes**: Auto-scaled based on CPU cores
- **Worker Connections**: 16,384 per worker
- **Keep-Alive**: Enabled with 1000 requests per connection
- **HTTP/2**: Enabled for improved performance
- **Compression**: gzip enabled for JSON, JavaScript, CSS, XML

### Buffer Optimizations
- **Proxy Buffers**: 8 × 128KB
- **Client Body Buffer**: 128KB
- **Large Client Headers**: 4 × 64KB

## Security Features

### TLS Configuration
- **Protocols**: TLSv1.2 and TLSv1.3 only
- **Ciphers**: Modern, secure cipher suites
- **HSTS**: Enabled with 1-year max-age
- **SSL Session Cache**: Optimized for performance

### Security Headers
- `X-Frame-Options: DENY`
- `X-Content-Type-Options: nosniff`
- `X-XSS-Protection: 1; mode=block`
- `Referrer-Policy: strict-origin-when-cross-origin`
- `Content-Security-Policy: default-src 'self'`
- `Strict-Transport-Security: max-age=31536000`

## WebSocket and gRPC Support

### WebSocket Configuration
- **Connection Upgrade**: Automatic HTTP to WebSocket upgrade
- **Proxy Headers**: Properly forwarded for WebSocket connections
- **Timeouts**: Extended for long-lived connections (600s)

### gRPC Configuration
- **Protocol**: HTTP/2 with gRPC backend support
- **Streaming**: Full support for bidirectional streaming
- **Load Balancing**: Round-robin with session affinity

## Monitoring and Logging

### Access Logs
- **Path**: `/var/log/nginx/access.log`
- **Format**: Extended format with upstream information
- **Rotation**: Automatic log rotation configured

### Metrics
- **NGINX VTS**: Virtual host traffic status enabled
- **Prometheus**: Metrics endpoint available at `/metrics`
- **Custom Metrics**: Request rate, connection count, response times

### Health Checks
- **Readiness Probe**: Available at `/health`
- **Liveness Probe**: NGINX status page
- **Circuit Breaker**: Automatic failover on 30% error rate

## Troubleshooting

### Common Issues

1. **Certificate Not Ready**
   ```bash
   kubectl describe certificate qdrant-tls -n oriane-system
   kubectl logs -n cert-manager deployment/cert-manager
   ```

2. **DNS Resolution Issues**
   ```bash
   nslookup your-domain.com
   dig your-domain.com
   ```

3. **Rate Limiting Too Aggressive**
   - Adjust rate limits in `ingress.yaml` annotations
   - Add IPs to whitelist if needed

4. **gRPC Connection Issues**
   - Verify HTTP/2 is enabled
   - Check gRPC backend configuration
   - Ensure proper headers are set

### Debug Commands

```bash
# Check ingress controller logs
kubectl logs -n ingress-nginx deployment/ingress-nginx-controller

# Check certificate challenges
kubectl get challenges -n oriane-system

# Test internal connectivity
kubectl run debug --image=nicolaka/netshoot -it --rm -- /bin/bash
```

## Production Considerations

### Scaling
- Monitor connection pools and adjust limits
- Scale ingress controller replicas based on load
- Use horizontal pod autoscaler for dynamic scaling

### Security
- Regularly update TLS certificates
- Monitor rate limiting effectiveness
- Review and update security headers
- Implement WAF rules if needed

### Performance
- Monitor response times and adjust timeouts
- Optimize buffer sizes based on request patterns
- Consider CDN integration for static content
- Implement caching strategies

## Support

For issues related to this configuration:

1. Check the logs and status as described in troubleshooting
2. Verify DNS and certificate configuration
3. Test connectivity step by step
4. Review rate limiting and security policies

Contributors: Alex Colls
