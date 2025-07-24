# Qdrant Security Implementation

This document describes the security measures implemented for the Qdrant vector database deployment in the Oriane system.

## Security Components

### 1. ServiceAccount (`serviceaccount.yaml`)

- **Dedicated ServiceAccount**: `qdrant-sa` specifically for Qdrant pods
- **Token Management**: Automatic service account token with controlled access
- **Security Annotations**: Tracks security compliance and RBAC status

### 2. Role-Based Access Control (`rbac.yaml`)

#### Role Permissions (Principle of Least Privilege)
- **Pods**: Read access for cluster discovery and health checks
- **Services**: Read access for cluster configuration (qdrant-headless, qdrant)
- **Endpoints**: Read access for service discovery
- **ConfigMaps**: Read access for configuration updates
- **Secrets**: Read access to specific secrets only (qdrant-secrets, qdrant-tls, qdrant-sa-token)
- **Events**: Create/patch for logging and monitoring
- **ServiceAccounts**: Read access to own service account only

#### ClusterRole for Discovery
- **Nodes**: Read access for cluster-wide discovery
- **Namespaces**: Limited read access to oriane-system namespace only

### 3. Pod Security Policy (`podsecurity.yaml`)

#### Security Constraints
- **Non-Root Execution**: Enforces running as non-root user (UID 1000-2000)
- **Privilege Escalation**: Disabled
- **Capabilities**: All Linux capabilities dropped
- **Volume Restrictions**: Only safe volume types allowed
- **Network Isolation**: Host networking, IPC, and PID disabled
- **Security Profiles**: Default seccomp and AppArmor profiles

#### Pod Security Standards (Kubernetes 1.23+)
- **Namespace Labels**: Restricted security standards enforced
- **Policy Level**: Restrictive security enforcement

### 4. SecurityContext Configuration

#### Pod-Level Security
```yaml
securityContext:
  runAsNonRoot: true
  runAsUser: 1000
  runAsGroup: 1000
  fsGroup: 1000
  seccompProfile:
    type: RuntimeDefault
  supplementalGroups: [1000]
  fsGroupChangePolicy: "OnRootMismatch"
```

#### Container-Level Security
```yaml
securityContext:
  runAsNonRoot: true
  runAsUser: 1000
  runAsGroup: 1000
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: false  # Qdrant needs write access
  capabilities:
    drop: ["ALL"]
  seccompProfile:
    type: RuntimeDefault
```

### 5. mTLS Configuration

#### Inter-Node Communication Security
- **TLS Enable**: Secure communication between Qdrant nodes
- **Client Authentication**: Mutual TLS with client certificate validation
- **Certificate Management**: CA-signed certificates for verification

#### Certificate Structure
- `tls.crt`: Node certificate for identification
- `tls.key`: Private key for the node certificate
- `ca.crt`: Certificate Authority for peer verification

#### Configuration in `config.yaml`
```yaml
cluster:
  tls:
    enabled: true
    cert_file: /qdrant/tls/tls.crt
    key_file: /qdrant/tls/tls.key
    ca_file: /qdrant/tls/ca.crt
    client_auth_required: true
```

## Security Best Practices Implemented

### 1. Defense in Depth
- Multiple layers of security controls
- Pod-level and container-level restrictions
- Network policies and RBAC

### 2. Principle of Least Privilege
- Minimal required permissions only
- Resource-specific access controls
- Namespace-scoped roles where possible

### 3. Secure Communication
- mTLS for inter-node communication
- TLS termination at ingress level
- Certificate-based authentication

### 4. Security Monitoring
- Security annotations for compliance tracking
- Event logging for security incidents
- Prometheus metrics for security monitoring

## Certificate Generation

### Generate CA Certificate
```bash
# Generate CA private key
openssl genrsa -out ca.key 4096

# Generate CA certificate
openssl req -new -x509 -key ca.key -sha256 -subj "/C=US/ST=CA/O=Oriane/CN=Qdrant-CA" -days 3650 -out ca.crt
```

### Generate Node Certificates
```bash
# Generate node private key
openssl genrsa -out tls.key 4096

# Generate certificate signing request
openssl req -new -key tls.key -out node.csr -subj "/C=US/ST=CA/O=Oriane/CN=qdrant.oriane-system.svc.cluster.local" -reqexts SAN -config <(cat /etc/ssl/openssl.cnf <(printf "[SAN]\nsubjectAltName=DNS:qdrant.oriane-system.svc.cluster.local,DNS:qdrant-headless.oriane-system.svc.cluster.local,DNS:*.qdrant-headless.oriane-system.svc.cluster.local"))

# Generate node certificate
openssl x509 -req -in node.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out tls.crt -days 365 -extensions SAN -extfile <(printf "[SAN]\nsubjectAltName=DNS:qdrant.oriane-system.svc.cluster.local,DNS:qdrant-headless.oriane-system.svc.cluster.local,DNS:*.qdrant-headless.oriane-system.svc.cluster.local")
```

### Update Kubernetes Secret
```bash
# Base64 encode certificates
kubectl create secret tls qdrant-tls \
  --cert=tls.crt \
  --key=tls.key \
  --dry-run=client -o yaml | kubectl apply -f -

# Add CA certificate manually
kubectl patch secret qdrant-tls -p '{"data":{"ca.crt":"'$(base64 -w 0 ca.crt)'"}}'
```

## Security Validation

### Verify Security Configuration
```bash
# Check pod security context
kubectl get pod -n oriane-system -l app=oriane-vectordb -o jsonpath='{.items[0].spec.securityContext}'

# Verify RBAC permissions
kubectl auth can-i --list --as=system:serviceaccount:oriane-system:qdrant-sa -n oriane-system

# Test TLS connectivity
kubectl exec -n oriane-system qdrant-0 -- openssl s_client -connect qdrant-1:6335 -cert /qdrant/tls/tls.crt -key /qdrant/tls/tls.key -CAfile /qdrant/tls/ca.crt
```

### Security Audit Checklist
- [ ] ServiceAccount has minimal required permissions
- [ ] Pods run as non-root user
- [ ] No privilege escalation allowed
- [ ] All capabilities dropped
- [ ] mTLS enabled for inter-node communication
- [ ] Certificates properly configured and mounted
- [ ] Network policies restrict traffic
- [ ] Security monitoring in place

## Compliance Notes

This security implementation follows:
- **NIST Cybersecurity Framework**: Secure configuration standards
- **CIS Kubernetes Benchmark**: Security hardening guidelines
- **OWASP Container Security**: Best practices for container security
- **Pod Security Standards**: Kubernetes security policy enforcement

## Troubleshooting

### Common Security Issues
1. **Permission Denied**: Check RBAC permissions and ServiceAccount binding
2. **TLS Handshake Failed**: Verify certificate validity and CA trust chain
3. **Pod Security Violation**: Review PodSecurityPolicy and SecurityContext settings
4. **Init Container Issues**: Ensure init container has necessary permissions for setup

### Security Logs
Monitor security events in:
- Kubernetes events: `kubectl get events -n oriane-system`
- Pod logs: `kubectl logs -n oriane-system <pod-name>`
- Audit logs: Check cluster audit logging configuration
