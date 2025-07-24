# Qdrant Vector Database - Kubernetes Deployment Guide

This guide provides comprehensive step-by-step instructions for deploying the Qdrant vector database on Kubernetes with high availability, security, and monitoring.

## Table of Contents

- [Prerequisites](#prerequisites)
- [Quick Start](#quick-start)
- [Environment-Specific Deployments](#environment-specific-deployments)
- [Configuration](#configuration)
- [Security Setup](#security-setup)
- [Monitoring Setup](#monitoring-setup)
- [Storage Configuration](#storage-configuration)
- [Network Configuration](#network-configuration)
- [Post-Deployment Verification](#post-deployment-verification)
- [Maintenance and Updates](#maintenance-and-updates)

## Prerequisites

### Kubernetes Cluster Requirements

- **Kubernetes version**: 1.24 or higher
- **Node resources**: Minimum 3 nodes with 8GB RAM and 4 CPU cores each
- **Storage**: SSD-backed persistent volumes with at least 500 IOPS
- **Network**: CNI plugin supporting NetworkPolicies (Calico, Cilium, etc.)

### Required Tools

```bash
# Install kubectl (if not already installed)
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl

# Install Helm (for monitoring stack)
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# Install Kustomize (if not included with kubectl)
curl -s "https://raw.githubusercontent.com/kubernetes-sigs/kustomize/master/hack/install_kustomize.sh" | bash
```

### Cluster Preparation

```bash
# Verify cluster access
kubectl cluster-info
kubectl get nodes

# Create necessary namespaces
kubectl create namespace oriane-system
kubectl create namespace oriane-dev
kubectl create namespace monitoring

# Label nodes for scheduling (optional)
kubectl label nodes <node-name> node-role.kubernetes.io/vector-db=true
```

## Quick Start

### 1. Clone Repository

```bash
git clone https://github.com/your-org/OrianeVectorDB-qdrant.git
cd OrianeVectorDB-qdrant
```

### 2. Development Deployment

```bash
# Deploy to development environment
kubectl apply -k k8s/overlays/dev/

# Wait for deployment
kubectl rollout status statefulset/qdrant -n oriane-dev

# Verify pods are running
kubectl get pods -n oriane-dev -l app=oriane-vectordb
```

### 3. Access the Service

```bash
# Port forward for local access
kubectl port-forward -n oriane-dev svc/dev-qdrant-service 6333:6333

# Test the API
curl http://localhost:6333/collections
```

## Environment-Specific Deployments

### Development Environment

The development environment is optimized for local testing with Kind clusters or resource-constrained environments.

**Features:**
- Single replica for testing
- Reduced resource requirements (1Gi RAM, 0.5 CPU)
- NodePort service for easy access
- Debug logging enabled
- Generic storage class

```bash
# Deploy development environment
kubectl apply -k k8s/overlays/dev/

# Access via NodePort (if using Kind)
kubectl get svc -n oriane-dev dev-qdrant-service

# Or use port-forward
kubectl port-forward -n oriane-dev svc/dev-qdrant-service 6333:6333
```

### Production Environment

The production environment provides high availability, enhanced security, and optimized performance.

**Features:**
- 3+ replicas with anti-affinity
- Enhanced resources (4Gi RAM, 2 CPU per pod)
- Encrypted storage with high IOPS
- mTLS encryption between nodes
- Comprehensive monitoring
- Pod Disruption Budgets
- Horizontal Pod Autoscaler

```bash
# Deploy production environment
kubectl apply -k k8s/overlays/prod/

# Verify deployment
kubectl get statefulset -n oriane-system
kubectl get pods -n oriane-system -l app=oriane-vectordb
```

### Custom Environment

To create a custom environment (e.g., staging):

1. **Create overlay directory:**
   ```bash
   mkdir -p k8s/overlays/staging
   ```

2. **Create kustomization.yaml:**
   ```yaml
   apiVersion: kustomize.config.k8s.io/v1beta1
   kind: Kustomization
   
   namespace: oriane-staging
   namePrefix: staging-
   
   resources:
   - ../../base
   
   patchesStrategicMerge:
   - statefulset-patch.yaml
   - service-patch.yaml
   
   replicas:
   - name: qdrant
     count: 2
   ```

3. **Create environment-specific patches:**
   ```yaml
   # statefulset-patch.yaml
   apiVersion: apps/v1
   kind: StatefulSet
   metadata:
     name: qdrant
   spec:
     template:
       spec:
         containers:
         - name: qdrant
           resources:
             requests:
               memory: "2Gi"
               cpu: "1"
             limits:
               memory: "2Gi"
               cpu: "1"
   ```

## Configuration

### Environment Variables

Key configuration options are managed through the ConfigMap (`k8s/base/configmap.yaml`):

```yaml
# Core Qdrant settings
QDRANT_HOST: "0.0.0.0"
QDRANT_PORT: "6333"
QDRANT_GRPC_PORT: "6334"
LOG_LEVEL: "info"

# Cluster settings
QDRANT__CLUSTER__ENABLED: "true"
QDRANT__CLUSTER__P2P__PORT: "6335"

# Performance tuning
QDRANT__STORAGE__PERFORMANCE__MAX_SEARCH_THREADS: "0"
QDRANT__STORAGE__HNSW_INDEX__M: "16"
QDRANT__STORAGE__HNSW_INDEX__EF_CONSTRUCT: "100"

# Monitoring
ENABLE_PROMETHEUS_METRICS: "true"
METRICS_PORT: "9090"
```

### Secrets Management

Sensitive configuration is stored in Kubernetes secrets:

```bash
# Create cluster authentication token
kubectl create secret generic qdrant-secrets \
  --namespace=oriane-system \
  --from-literal=cluster-auth-token="$(openssl rand -base64 32)"

# Create TLS certificates for mTLS
./k8s/scripts/generate-tls-certs.sh

# Create TLS secret
kubectl create secret tls qdrant-tls \
  --namespace=oriane-system \
  --cert=certs/qdrant.crt \
  --key=certs/qdrant.key
```

### Resource Limits

Configure appropriate resource limits based on your workload:

| Environment | Memory Request | Memory Limit | CPU Request | CPU Limit | Storage |
|-------------|----------------|--------------|-------------|-----------|---------|
| Development | 1Gi           | 1Gi          | 0.5         | 0.5       | 20Gi    |
| Staging     | 2Gi           | 2Gi          | 1           | 1         | 50Gi    |
| Production  | 4Gi           | 4Gi          | 2           | 2         | 100Gi   |

## Security Setup

### Pod Security Standards

The deployment enforces Pod Security Standards (restricted profile):

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: oriane-system
  labels:
    pod-security.kubernetes.io/enforce: restricted
    pod-security.kubernetes.io/audit: restricted
    pod-security.kubernetes.io/warn: restricted
```

### RBAC Configuration

Service accounts have minimal required permissions:

```bash
# Verify RBAC setup
kubectl auth can-i --list --as=system:serviceaccount:oriane-system:qdrant-sa -n oriane-system
```

### Network Policies

Network access is restricted by default:

```yaml
# Only allow traffic between Qdrant pods and monitoring
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: qdrant-network-policy
spec:
  podSelector:
    matchLabels:
      app: oriane-vectordb
  policyTypes:
  - Ingress
  - Egress
  ingress:
  - from:
    - podSelector:
        matchLabels:
          app: oriane-vectordb
    - namespaceSelector:
        matchLabels:
          name: monitoring
```

### mTLS Configuration

Inter-node communication uses mutual TLS:

```bash
# Generate certificates
openssl genrsa -out ca.key 4096
openssl req -new -x509 -days 365 -key ca.key -out ca.crt -subj "/CN=Qdrant-CA"

# Configure in ConfigMap
QDRANT__CLUSTER__TLS__ENABLED: "true"
QDRANT__CLUSTER__TLS__CERT_FILE: "/qdrant/tls/tls.crt"
QDRANT__CLUSTER__TLS__KEY_FILE: "/qdrant/tls/tls.key"
QDRANT__CLUSTER__TLS__CA_FILE: "/qdrant/tls/ca.crt"
```

## Monitoring Setup

### Prerequisites

Install the Prometheus stack:

```bash
# Add Prometheus Helm repository
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

# Install kube-prometheus-stack
helm install prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --create-namespace \
  --set prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues=false
```

### Deploy Monitoring Resources

```bash
# Deploy ServiceMonitor and PrometheusRule
kubectl apply -k k8s/monitoring/

# Verify monitoring setup
kubectl get servicemonitor -n oriane-system
kubectl get prometheusrule -n oriane-system
```

### Access Monitoring

```bash
# Access Prometheus
kubectl port-forward -n monitoring svc/prometheus-operated 9090:9090

# Access Grafana (get admin password first)
kubectl get secret -n monitoring prometheus-grafana -o jsonpath="{.data.admin-password}" | base64 --decode
kubectl port-forward -n monitoring svc/prometheus-grafana 3000:80
```

### Import Grafana Dashboard

1. Access Grafana at http://localhost:3000
2. Login with admin credentials
3. Go to Dashboards → Import
4. Copy content from `k8s/monitoring/grafana-dashboard.json`
5. Configure Prometheus datasource

## Storage Configuration

### Storage Classes

Configure appropriate storage classes for your cloud provider:

#### AWS EBS

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: qdrant-fast-ssd
provisioner: ebs.csi.aws.com
parameters:
  type: gp3
  iops: "3000"
  throughput: "125"
  encrypted: "true"
volumeBindingMode: WaitForFirstConsumer
allowVolumeExpansion: true
```

#### Google Cloud Persistent Disk

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: qdrant-fast-ssd
provisioner: pd.csi.storage.gke.io
parameters:
  type: pd-ssd
  provisioned-iops-on-create: "3000"
  disk-encryption-key: projects/PROJECT_ID/locations/LOCATION/keyRings/RING_ID/cryptoKeys/KEY_ID
volumeBindingMode: WaitForFirstConsumer
allowVolumeExpansion: true
```

#### Azure Disk

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: qdrant-fast-ssd
provisioner: disk.csi.azure.com
parameters:
  skuName: Premium_LRS
  cachingmode: ReadOnly
  diskEncryptionSetID: /subscriptions/SUB_ID/resourceGroups/RG/providers/Microsoft.Compute/diskEncryptionSets/DES_NAME
volumeBindingMode: WaitForFirstConsumer
allowVolumeExpansion: true
```

### Volume Expansion

```bash
# Check current PVC sizes
kubectl get pvc -n oriane-system

# Expand a volume (edit the PVC)
kubectl patch pvc qdrant-storage-qdrant-0 -n oriane-system \
  -p '{"spec":{"resources":{"requests":{"storage":"200Gi"}}}}'

# Verify expansion
kubectl describe pvc qdrant-storage-qdrant-0 -n oriane-system
```

## Network Configuration

### Ingress Setup

#### NGINX Ingress

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: qdrant-ingress
  namespace: oriane-system
  annotations:
    nginx.ingress.kubernetes.io/rewrite-target: /
    nginx.ingress.kubernetes.io/ssl-redirect: "true"
    cert-manager.io/cluster-issuer: "letsencrypt-prod"
spec:
  tls:
  - hosts:
    - qdrant.yourdomain.com
    secretName: qdrant-tls-secret
  rules:
  - host: qdrant.yourdomain.com
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: qdrant-service
            port:
              number: 6333
```

#### Traefik Ingress

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: qdrant-ingress
  namespace: oriane-system
  annotations:
    traefik.ingress.kubernetes.io/router.entrypoints: websecure
    traefik.ingress.kubernetes.io/router.tls: "true"
    cert-manager.io/cluster-issuer: "letsencrypt-prod"
spec:
  tls:
  - hosts:
    - qdrant.yourdomain.com
    secretName: qdrant-tls-secret
  rules:
  - host: qdrant.yourdomain.com
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: qdrant-service
            port:
              number: 6333
```

### Load Balancer Configuration

For cloud providers, configure load balancer annotations:

#### AWS Application Load Balancer

```yaml
apiVersion: v1
kind: Service
metadata:
  name: qdrant-service-lb
  namespace: oriane-system
  annotations:
    service.beta.kubernetes.io/aws-load-balancer-type: "nlb"
    service.beta.kubernetes.io/aws-load-balancer-scheme: "internet-facing"
    service.beta.kubernetes.io/aws-load-balancer-ssl-cert: "arn:aws:acm:region:account:certificate/cert-id"
spec:
  type: LoadBalancer
  ports:
  - name: http
    port: 443
    targetPort: 6333
    protocol: TCP
  selector:
    app: oriane-vectordb
```

## Post-Deployment Verification

### 1. Check Pod Status

```bash
# Verify all pods are running
kubectl get pods -n oriane-system -l app=oriane-vectordb

# Check pod logs
kubectl logs -n oriane-system qdrant-0 -f

# Describe pod for detailed information
kubectl describe pod -n oriane-system qdrant-0
```

### 2. Test API Connectivity

```bash
# Port forward to test API
kubectl port-forward -n oriane-system svc/qdrant-service 6333:6333

# Test health endpoint
curl -s http://localhost:6333/health

# List collections
curl -s http://localhost:6333/collections

# Check cluster status
curl -s http://localhost:6333/cluster
```

### 3. Run Comprehensive Tests

```bash
# Run the test suite
./k8s/scripts/test-qdrant.sh

# Run performance tests
./k8s/scripts/run-performance-tests.sh --type benchmark
```

### 4. Verify Monitoring

```bash
# Check metrics endpoint
kubectl port-forward -n oriane-system qdrant-0 9090:9090
curl -s http://localhost:9090/metrics | grep qdrant

# Verify Prometheus is scraping
kubectl port-forward -n monitoring svc/prometheus-operated 9090:9090
# Visit http://localhost:9090/targets
```

### 5. Test High Availability

```bash
# Delete one pod to test failover
kubectl delete pod -n oriane-system qdrant-0

# Verify cluster automatically recovers
kubectl get pods -n oriane-system -w
```

## Maintenance and Updates

### Rolling Updates

```bash
# Update container image
kubectl patch statefulset qdrant -n oriane-system \
  -p '{"spec":{"template":{"spec":{"containers":[{"name":"qdrant","image":"qdrant/qdrant:v1.8.0"}]}}}}'

# Monitor rollout
kubectl rollout status statefulset/qdrant -n oriane-system
```

### Backup Procedures

```bash
# Create manual backup
./k8s/scripts/backup-qdrant.sh --bucket my-backups --prefix production

# Schedule automated backups (add to cron)
0 2 * * * cd /path/to/project && ./k8s/scripts/backup-qdrant.sh
```

### Scaling Operations

```bash
# Scale horizontally
kubectl scale statefulset qdrant -n oriane-system --replicas=5

# Configure auto-scaling
kubectl apply -f k8s/base/hpa.yaml

# Check HPA status
kubectl get hpa -n oriane-system
```

### Certificate Renewal

```bash
# Check certificate expiration
kubectl get secret qdrant-tls -n oriane-system -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -dates

# Renew certificates (if using cert-manager)
kubectl delete certificate qdrant-certificate -n oriane-system
kubectl apply -f k8s/base/certificate.yaml
```

## Advanced Configuration

### GPU Support

For GPU-accelerated vector operations:

```yaml
# Add to StatefulSet spec
resources:
  limits:
    nvidia.com/gpu: 1
nodeSelector:
  gpu: "true"
tolerations:
- key: nvidia.com/gpu
  operator: Exists
  effect: NoSchedule
```

### Multi-Cluster Setup

For cross-region deployments:

```bash
# Configure cluster federation
kubectl apply -f k8s/advanced/federation/

# Setup cross-cluster networking
kubectl apply -f k8s/advanced/submariner/
```

### Performance Tuning

#### Kernel Parameters

```yaml
# Add init container to tune kernel parameters
initContainers:
- name: sysctl-tuner
  image: busybox:1.35
  command:
  - sh
  - -c
  - |
    sysctl -w vm.max_map_count=262144
    sysctl -w vm.swappiness=1
    sysctl -w net.core.somaxconn=65535
  securityContext:
    privileged: true
```

#### Resource Optimization

```yaml
# Optimize for high-throughput workloads
env:
- name: QDRANT__STORAGE__PERFORMANCE__MAX_SEARCH_THREADS
  value: "8"
- name: QDRANT__STORAGE__HNSW_INDEX__EF_CONSTRUCT
  value: "200"
- name: QDRANT__STORAGE__OPTIMIZERS__MAX_OPTIMIZATION_THREADS
  value: "4"
```

## Troubleshooting

For common issues and solutions, see [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

## Contributors

Alex Colls

---

This deployment guide covers the complete setup process for the Qdrant vector database on Kubernetes. For additional support or advanced configurations, consult the specific documentation files or reach out to the development team.
