# Qdrant Security Secrets

This directory contains the generated security credentials and TLS certificates for the Qdrant cluster deployment.

## Generated Secrets

### 1. Cluster Authentication
- **File**: `cluster-auth-token.txt`
- **Description**: 64-character hex token for Qdrant cluster authentication
- **Usage**: Used by Qdrant nodes to authenticate with each other in cluster mode
- **Kubernetes Secret**: `qdrant-secrets` (key: `cluster-auth-token`)

### 2. API Authentication
- **File**: `qdrant-api-key.txt`
- **Description**: 64-character hex API key for Qdrant REST API access
- **Usage**: Required for authenticated API calls to Qdrant
- **Kubernetes Secret**: `qdrant-secrets` (key: `qdrant-api-key`)

### 3. JWT Signing Secret
- **File**: `jwt-secret.txt`
- **Description**: Base64-encoded secret for JWT token signing
- **Usage**: Used for signing JWT tokens in authentication flows
- **Kubernetes Secret**: `qdrant-secrets` (key: `jwt-secret`)

## TLS Certificates (mTLS)

### Certificate Authority (CA)
- **Files**: `ca.key`, `ca.crt`
- **Validity**: 10 years
- **Description**: Root Certificate Authority for signing server certificates
- **Kubernetes Secret**: `qdrant-ca` (key: `ca.crt`)

### Server Certificate
- **Files**: `tls.key`, `tls.crt`, `tls.csr`
- **Validity**: 365 days
- **Subject**: `CN=qdrant-service.oriane-system.svc.cluster.local`
- **Subject Alternative Names**:
  - `qdrant-service`
  - `qdrant-service.oriane-system`
  - `qdrant-service.oriane-system.svc`
  - `qdrant-service.oriane-system.svc.cluster.local`
  - `qdrant.local`
  - `api.qdrant.local`
  - `grpc.qdrant.local`
  - `localhost`
  - `127.0.0.1`
  - `10.96.0.1`
- **Kubernetes Secret**: `qdrant-tls` (keys: `tls.crt`, `tls.key`, `ca.crt`)

## Kubernetes Secrets Created

The following secrets have been created in the `oriane-system` namespace:

1. **qdrant-secrets** (Opaque)
   - `cluster-auth-token`: Cluster authentication token
   - `qdrant-api-key`: API access key
   - `jwt-secret`: JWT signing secret

2. **qdrant-tls** (kubernetes.io/tls)
   - `tls.crt`: Server certificate
   - `tls.key`: Server private key
   - `ca.crt`: Certificate Authority certificate

3. **qdrant-ca** (Opaque)
   - `ca.crt`: Certificate Authority certificate (for easier management)

## Usage

### View Secrets
```bash
kubectl get secrets -n oriane-system | grep qdrant
kubectl describe secret qdrant-secrets -n oriane-system
kubectl describe secret qdrant-tls -n oriane-system
kubectl describe secret qdrant-ca -n oriane-system
```

### Recreate Secrets
```bash
cd k8s/secrets
./create-secrets.sh
```

### Certificate Verification
```bash
# Verify certificate
openssl x509 -in tls.crt -text -noout

# Verify certificate chain
openssl verify -CAfile ca.crt tls.crt

# Check certificate dates
openssl x509 -in tls.crt -dates -noout
```

## Security Notes

1. **File Permissions**: 
   - Private keys (`.key`, `.txt`): `600` (owner read/write only)
   - Certificates (`.crt`): `644` (world readable)
   - Script: `755` (executable)

2. **Certificate Renewal**: 
   - Server certificates expire in 365 days
   - CA certificate expires in 10 years
   - Set up monitoring for certificate expiration

3. **Secret Rotation**:
   - Cluster auth token and API keys should be rotated periodically
   - Use the `create-secrets.sh` script to generate new secrets
   - Update Kubernetes secrets and restart Qdrant pods

4. **Backup Considerations**:
   - Store CA private key securely (required for certificate renewal)
   - Backup the generated secrets in a secure location
   - Consider using external secret management systems

## Environment Variables

When used in Kubernetes deployments, reference these secrets as environment variables:

```yaml
env:
- name: QDRANT__SERVICE__API_KEY
  valueFrom:
    secretKeyRef:
      name: qdrant-secrets
      key: qdrant-api-key
- name: QDRANT__CLUSTER__AUTH_TOKEN
  valueFrom:
    secretKeyRef:
      name: qdrant-secrets
      key: cluster-auth-token
```

## Volume Mounts

Mount TLS certificates in the Qdrant container:

```yaml
volumeMounts:
- name: tls-certs
  mountPath: /etc/ssl/certs/qdrant
  readOnly: true
volumes:
- name: tls-certs
  secret:
    secretName: qdrant-tls
```

## Security Best Practices

1. **Never commit secrets to version control**
2. **Use RBAC to restrict access to secrets**
3. **Enable audit logging for secret access**
4. **Rotate secrets regularly**
5. **Monitor certificate expiration**
6. **Use network policies to restrict traffic**
7. **Enable mTLS for all inter-node communication**
