# Docker Compose to Kubernetes Migration Guide

This guide provides step-by-step instructions for migrating your Qdrant vector database deployment from Docker Compose to Kubernetes, ensuring data integrity and minimal downtime.

## Table of Contents

- [Overview](#overview)
- [Pre-Migration Planning](#pre-migration-planning)
- [Migration Prerequisites](#migration-prerequisites)
- [Data Migration Process](#data-migration-process)
- [Configuration Migration](#configuration-migration)
- [Service Migration](#service-migration)
- [Testing and Validation](#testing-and-validation)
- [Rollback Procedures](#rollback-procedures)
- [Post-Migration Optimization](#post-migration-optimization)
- [Common Migration Scenarios](#common-migration-scenarios)

## Overview

### Why Migrate to Kubernetes?

**Benefits of Kubernetes Deployment:**
- **High Availability**: Multi-replica deployments with automatic failover
- **Scalability**: Horizontal and vertical scaling with auto-scaling capabilities
- **Resource Management**: Efficient resource allocation and limits
- **Monitoring**: Built-in metrics and observability
- **Security**: Pod Security Standards, RBAC, and network policies
- **Maintenance**: Rolling updates with zero downtime
- **Cloud Integration**: Native cloud provider integrations

### Migration Strategy

This guide follows a **blue-green migration** approach to minimize downtime:

1. **Preparation**: Assess current setup and plan migration
2. **Backup**: Create comprehensive backups of existing data
3. **Parallel Deployment**: Deploy Kubernetes cluster alongside Docker Compose
4. **Data Migration**: Transfer data to Kubernetes deployment
5. **Traffic Switch**: Redirect traffic to Kubernetes cluster
6. **Validation**: Verify functionality and performance
7. **Cleanup**: Decommission Docker Compose setup

## Pre-Migration Planning

### Current Environment Assessment

#### 1. Document Docker Compose Setup

```bash
# Save current Docker Compose configuration
cp docker-compose.yml docker-compose.backup.yml

# Document current volumes and data locations
docker-compose config --volumes

# Check current resource usage
docker stats --no-stream

# List current environment variables
docker-compose config | grep -A 10 environment:
```

#### 2. Data Inventory

```bash
# Check collections and data size
curl -s http://localhost:6333/collections | jq '.result.collections'

# Get detailed collection information
for collection in $(curl -s http://localhost:6333/collections | jq -r '.result.collections[].name'); do
  echo "=== Collection: $collection ==="
  curl -s "http://localhost:6333/collections/$collection" | jq '.result'
done

# Check disk usage
docker-compose exec qdrant du -sh /qdrant/storage/
```

#### 3. Performance Baseline

```bash
# Document current performance metrics
cd k8s/scripts
python3 loadtest.py --target-url http://localhost:6333 \
                    --iterations 10000 \
                    --concurrent-workers 5 \
                    --output baseline-docker-compose.json
```

### Migration Planning Checklist

- [ ] Current data size and growth rate documented
- [ ] Performance baseline established  
- [ ] Downtime window scheduled
- [ ] Backup and recovery procedures tested
- [ ] Rollback plan prepared
- [ ] Team roles and responsibilities defined
- [ ] Communication plan for users established

## Migration Prerequisites

### Infrastructure Requirements

#### Kubernetes Cluster

```bash
# Verify Kubernetes cluster readiness
kubectl cluster-info
kubectl get nodes
kubectl version --client --server

# Check available resources
kubectl describe nodes | grep -A 5 "Allocated resources"

# Ensure required storage classes exist
kubectl get storageclass
```

#### Required Kubernetes Resources

- **CPU**: Minimum 8 cores across nodes (12+ recommended)
- **Memory**: Minimum 32GB across nodes (64GB+ recommended)  
- **Storage**: High-performance SSD with 500+ IOPS
- **Network**: CNI with NetworkPolicy support

#### Tools Installation

```bash
# Install required tools
# kubectl (if not already installed)
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl

# Helm (for monitoring stack)
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# Migration scripts dependencies
pip install -r k8s/scripts/requirements.txt
```

### Docker Compose Environment Preparation

#### 1. Enable Metrics (if not already enabled)

```yaml
# Add to docker-compose.yml
services:
  qdrant:
    image: qdrant/qdrant:v1.7.4
    ports:
      - "6333:6333"
      - "6334:6334"
      - "9090:9090"  # Metrics port
    environment:
      QDRANT__TELEMETRY__DISABLED: false
      QDRANT__SERVICE__ENABLE_CORS: true
    volumes:
      - ./qdrant_storage:/qdrant/storage
```

#### 2. Create Migration Configuration

```bash
# Copy sample migration configuration
cp k8s/scripts/migration-config.sample.json migration-config.json

# Edit configuration for your environment
cat > migration-config.json <<EOF
{
  "source": {
    "url": "http://localhost:6333",
    "api_key": null
  },
  "target": {
    "url": "http://qdrant-service.oriane-system.svc.cluster.local:6333",
    "api_key": null
  },
  "migration": {
    "collections": "all",
    "batch_size": 100,
    "parallel_collections": 2,
    "verify_data_integrity": true,
    "cleanup_target": false
  }
}
EOF
```

## Data Migration Process

### Step 1: Create Comprehensive Backup

```bash
# Create backup of Docker Compose data
./k8s/scripts/backup-qdrant.sh \
  --host localhost \
  --port 6333 \
  --output-dir ./migration-backup \
  --include-snapshots \
  --compress

# Verify backup integrity
./k8s/scripts/backup-qdrant.sh --verify ./migration-backup
```

### Step 2: Deploy Kubernetes Cluster

```bash
# Deploy development environment first for testing
kubectl apply -k k8s/overlays/dev/

# Wait for deployment to be ready
kubectl rollout status statefulset/qdrant -n oriane-dev --timeout=600s

# Verify Kubernetes deployment
kubectl get pods -n oriane-dev -l app=oriane-vectordb
kubectl exec -n oriane-dev qdrant-0 -- curl -s localhost:6333/health
```

### Step 3: Configure Network Access

#### Option A: Port Forwarding (Simple)

```bash
# Forward Kubernetes service to local port
kubectl port-forward -n oriane-dev svc/dev-qdrant-service 6334:6333 &
PORT_FORWARD_PID=$!

# Update migration config to use forwarded port
sed -i 's|http://qdrant-service.oriane-system.svc.cluster.local:6333|http://localhost:6334|g' migration-config.json
```

#### Option B: Ingress/LoadBalancer (Production)

```bash
# Get LoadBalancer external IP
kubectl get svc -n oriane-system qdrant-service-lb

# Update migration config with external endpoint
EXTERNAL_IP=$(kubectl get svc -n oriane-system qdrant-service-lb -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
sed -i "s|http://localhost:6334|http://$EXTERNAL_IP:6333|g" migration-config.json
```

### Step 4: Pre-Migration Validation

```bash
# Test connectivity to both source and target
python3 k8s/scripts/migrate-from-docker.py \
  --config migration-config.json \
  --dry-run \
  --verbose

# Verify target cluster is empty (if desired)
kubectl exec -n oriane-dev qdrant-0 -- curl -s localhost:6333/collections
```

### Step 5: Execute Data Migration

#### Small Dataset (< 1GB)

```bash
# Migrate all data in single operation
python3 k8s/scripts/migrate-from-docker.py \
  --config migration-config.json \
  --log-level INFO
```

#### Large Dataset (> 1GB)

```bash
# Migrate collections one by one for better control
COLLECTIONS=$(curl -s http://localhost:6333/collections | jq -r '.result.collections[].name')

for collection in $COLLECTIONS; do
  echo "Migrating collection: $collection"
  python3 k8s/scripts/migrate-from-docker.py \
    --config migration-config.json \
    --collections $collection \
    --log-level INFO
  
  # Verify collection migration
  kubectl exec -n oriane-dev qdrant-0 -- curl -s "localhost:6333/collections/$collection" | jq '.result.points_count'
done
```

#### Production with Minimal Downtime

```bash
# 1. Migrate historical data (read-only)
python3 k8s/scripts/migrate-from-docker.py \
  --config migration-config.json \
  --exclude-recent-data 1h

# 2. Put source in read-only mode (application-specific)
# curl -X POST http://localhost:6333/cluster/readonly/enable

# 3. Migrate remaining recent data
python3 k8s/scripts/migrate-from-docker.py \
  --config migration-config.json \
  --recent-data-only 1h

# 4. Switch traffic to Kubernetes
```

### Step 6: Data Verification

```bash
# Compare collection counts
echo "Source collections:"
curl -s http://localhost:6333/collections | jq '.result.collections[] | {name: .name, points: .points_count}'

echo "Target collections:"
kubectl exec -n oriane-dev qdrant-0 -- curl -s localhost:6333/collections | jq '.result.collections[] | {name: .name, points: .points_count}'

# Run comprehensive verification
python3 k8s/scripts/migrate-from-docker.py \
  --config migration-config.json \
  --verify-only \
  --sample-size 1000
```

## Configuration Migration

### Environment Variables Mapping

| Docker Compose | Kubernetes ConfigMap | Notes |
|---------------|---------------------|--------|
| `QDRANT_HOST` | `QDRANT__SERVICE__HOST` | Usually `0.0.0.0` |
| `QDRANT_PORT` | `QDRANT__SERVICE__HTTP_PORT` | Default `6333` |
| `QDRANT_GRPC_PORT` | `QDRANT__SERVICE__GRPC_PORT` | Default `6334` |
| `QDRANT_LOG_LEVEL` | `QDRANT__LOG_LEVEL` | `INFO`, `DEBUG`, etc. |
| Custom API keys | Kubernetes Secrets | Stored securely |

### Configuration Migration Script

```bash
# Extract Docker Compose environment variables
docker-compose config | grep -A 50 environment: > docker-env.txt

# Generate Kubernetes ConfigMap
cat > migration-configmap.yaml <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: qdrant-migrated-config
  namespace: oriane-system
data:
EOF

# Convert environment variables to ConfigMap format
grep -E "QDRANT_|LOG_LEVEL" docker-env.txt | sed 's/- /  /' >> migration-configmap.yaml

# Apply migrated configuration
kubectl apply -f migration-configmap.yaml

# Update StatefulSet to use migrated config
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "containers": [{
          "name": "qdrant",
          "envFrom": [{
            "configMapRef": {
              "name": "qdrant-migrated-config"
            }
          }]
        }]
      }
    }
  }
}'
```

### Volume Mapping

```bash
# Docker Compose volumes -> Kubernetes PVCs
docker-compose config --volumes

# Map to Kubernetes persistent storage
kubectl get pvc -n oriane-system

# Verify volume mounts in pods
kubectl describe pod qdrant-0 -n oriane-system | grep -A 10 "Mounts:"
```

## Service Migration

### Network Configuration

#### Docker Compose Network

```yaml
# Original docker-compose.yml
services:
  qdrant:
    ports:
      - "6333:6333"    # HTTP API
      - "6334:6334"    # gRPC API  
      - "9090:9090"    # Metrics
```

#### Kubernetes Service

```bash
# Verify Kubernetes service configuration
kubectl get svc -n oriane-system qdrant-service -o yaml

# Test service accessibility
kubectl run test-pod --image=busybox:1.35 --rm -it -- wget -qO- http://qdrant-service.oriane-system:6333/health
```

### Load Balancer Configuration

```bash
# For external access, create LoadBalancer service
kubectl apply -f - <<EOF
apiVersion: v1
kind: Service
metadata:
  name: qdrant-external
  namespace: oriane-system
spec:
  type: LoadBalancer
  ports:
  - name: http
    port: 6333
    targetPort: 6333
  - name: grpc
    port: 6334
    targetPort: 6334
  selector:
    app: oriane-vectordb
EOF

# Get external IP
kubectl get svc qdrant-external -n oriane-system
```

### DNS and Service Discovery

```bash
# Update application configuration to use Kubernetes DNS
# Old: http://localhost:6333
# New: http://qdrant-service.oriane-system.svc.cluster.local:6333

# For external applications, use LoadBalancer or Ingress
# kubectl get svc qdrant-external -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
```

## Testing and Validation

### Functional Testing

```bash
# Run comprehensive test suite
./k8s/scripts/test-qdrant.sh

# Test basic operations
kubectl exec -n oriane-system qdrant-0 -- curl -X GET localhost:6333/collections

# Create test collection
kubectl exec -n oriane-system qdrant-0 -- curl -X PUT localhost:6333/collections/migration_test \
  -H "Content-Type: application/json" \
  -d '{
    "vectors": {
      "size": 384,
      "distance": "Cosine"
    }
  }'

# Insert test vectors
kubectl exec -n oriane-system qdrant-0 -- curl -X PUT localhost:6333/collections/migration_test/points \
  -H "Content-Type: application/json" \
  -d '{
    "points": [
      {
        "id": 1,
        "vector": [0.1, 0.2, 0.3, 0.4],
        "payload": {"test": "migration"}
      }
    ]
  }'

# Search test
kubectl exec -n oriane-system qdrant-0 -- curl -X POST localhost:6333/collections/migration_test/points/search \
  -H "Content-Type: application/json" \
  -d '{
    "vector": [0.1, 0.2, 0.3, 0.4],
    "limit": 5
  }'
```

### Performance Testing

```bash
# Run performance comparison
cd k8s/scripts

# Test Docker Compose performance
python3 loadtest.py --target-url http://localhost:6333 \
                    --output performance-docker.json

# Test Kubernetes performance  
python3 loadtest.py --target-url http://qdrant-service.oriane-system.svc.cluster.local:6333 \
                    --output performance-kubernetes.json

# Compare results
python3 performance-regression.py --compare performance-docker.json performance-kubernetes.json
```

### High Availability Testing

```bash
# Test pod failure recovery
kubectl delete pod qdrant-0 -n oriane-system

# Verify automatic recovery
kubectl get pods -n oriane-system -w

# Test service continuity during pod restart
while true; do
  kubectl exec -n oriane-system qdrant-1 -- curl -s localhost:6333/health >/dev/null && echo "OK" || echo "FAIL"
  sleep 1
done
```

## Rollback Procedures

### Immediate Rollback (Emergency)

```bash
# 1. Switch traffic back to Docker Compose
# Update application configuration or load balancer

# 2. Start Docker Compose (if stopped)
docker-compose up -d

# 3. Verify Docker Compose is working
curl -s http://localhost:6333/health

# 4. Scale down Kubernetes deployment
kubectl scale statefulset qdrant -n oriane-system --replicas=0
```

### Planned Rollback with Data Sync

```bash
# 1. Sync recent data back to Docker Compose
python3 k8s/scripts/migrate-from-docker.py \
  --config migration-config.json \
  --reverse \
  --recent-data-only 1h

# 2. Verify data consistency
curl -s http://localhost:6333/collections | jq '.result.collections[] | {name: .name, points: .points_count}'

# 3. Switch traffic back to Docker Compose
# 4. Stop Kubernetes deployment
```

### Data Recovery from Backup

```bash
# Restore from backup if needed
./k8s/scripts/backup-qdrant.sh \
  --restore ./migration-backup \
  --target-url http://localhost:6333

# Verify restoration
curl -s http://localhost:6333/collections
```

## Post-Migration Optimization

### Performance Tuning

```bash
# Apply production configuration
kubectl apply -k k8s/overlays/prod/

# Enable auto-scaling
kubectl apply -f k8s/base/hpa.yaml

# Optimize resource allocation based on actual usage
kubectl top pods -n oriane-system
kubectl describe hpa -n oriane-system
```

### Monitoring Setup

```bash
# Install monitoring stack
helm install prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --create-namespace

# Deploy Qdrant monitoring resources
kubectl apply -k k8s/monitoring/

# Import Grafana dashboard
kubectl port-forward -n monitoring svc/prometheus-grafana 3000:80
# Import dashboard from k8s/monitoring/grafana-dashboard.json
```

### Security Hardening

```bash
# Apply network policies
kubectl apply -f k8s/base/networkpolicy.yaml

# Configure RBAC
kubectl apply -f k8s/base/rbac.yaml

# Enable Pod Security Standards
kubectl label namespace oriane-system \
  pod-security.kubernetes.io/enforce=restricted \
  pod-security.kubernetes.io/audit=restricted \
  pod-security.kubernetes.io/warn=restricted
```

### Backup Automation

```bash
# Setup automated backups
kubectl apply -f - <<EOF
apiVersion: batch/v1
kind: CronJob
metadata:
  name: qdrant-backup
  namespace: oriane-system
spec:
  schedule: "0 2 * * *"  # Daily at 2 AM
  jobTemplate:
    spec:
      template:
        spec:
          containers:
          - name: backup
            image: alpine:3.18
            command:
            - /bin/sh
            - -c
            - |
              apk add --no-cache curl aws-cli
              /scripts/backup-qdrant.sh --bucket production-backups
            volumeMounts:
            - name: backup-scripts
              mountPath: /scripts
          volumes:
          - name: backup-scripts
            configMap:
              name: backup-scripts
              defaultMode: 0755
          restartPolicy: OnFailure
EOF
```

## Common Migration Scenarios

### Scenario 1: Single Instance to High Availability

**Before (Docker Compose):**
```yaml
services:
  qdrant:
    image: qdrant/qdrant:v1.7.4
    ports:
      - "6333:6333"
    volumes:
      - ./data:/qdrant/storage
```

**After (Kubernetes):**
```bash
# Deploy with 3 replicas for HA
kubectl apply -k k8s/overlays/prod/

# Verify cluster formation
kubectl exec -n oriane-system qdrant-0 -- curl -s localhost:6333/cluster
```

### Scenario 2: Development to Production Migration

```bash
# 1. Export development data
docker-compose exec qdrant qdrant-cli export --output /tmp/dev-export.json

# 2. Deploy production cluster
kubectl apply -k k8s/overlays/prod/

# 3. Import data to production
kubectl cp dev-export.json oriane-system/qdrant-0:/tmp/
kubectl exec -n oriane-system qdrant-0 -- qdrant-cli import --input /tmp/dev-export.json
```

### Scenario 3: Multi-Service Docker Compose Migration

```yaml
# Original docker-compose.yml with multiple services
services:
  qdrant:
    image: qdrant/qdrant:v1.7.4
  app:
    image: myapp:latest
    depends_on:
      - qdrant
  nginx:
    image: nginx:alpine
    depends_on:
      - app
```

**Migration Strategy:**
1. Migrate Qdrant first (this guide)
2. Update app configuration to use Kubernetes Qdrant service
3. Deploy application to Kubernetes
4. Migrate nginx/load balancer

### Scenario 4: Zero-Downtime Migration

```bash
# 1. Setup replication between Docker and Kubernetes
# (Implementation depends on application architecture)

# 2. Gradual traffic shift using load balancer weights
# Route 90% to Docker, 10% to Kubernetes initially

# 3. Monitor and gradually increase Kubernetes traffic

# 4. Complete cutover when confident
```

## Migration Checklist

### Pre-Migration

- [ ] Current environment documented
- [ ] Performance baseline established
- [ ] Backup procedures tested
- [ ] Kubernetes cluster prepared and tested
- [ ] Migration tools installed and configured
- [ ] Rollback procedures documented
- [ ] Downtime window scheduled
- [ ] Stakeholders notified

### During Migration

- [ ] Comprehensive backup created
- [ ] Kubernetes deployment verified
- [ ] Data migration completed successfully
- [ ] Data integrity verified
- [ ] Performance testing completed
- [ ] Service endpoints updated
- [ ] Application configurations updated
- [ ] Monitoring and alerting configured

### Post-Migration

- [ ] All functionality tested
- [ ] Performance meets requirements
- [ ] Monitoring dashboards show healthy metrics
- [ ] Backup automation configured
- [ ] Security policies applied
- [ ] Documentation updated
- [ ] Team trained on new procedures
- [ ] Docker Compose environment cleaned up (after verification period)

## Troubleshooting Migration Issues

### Common Problems

#### Data Migration Failures

```bash
# Check migration logs
tail -f migration-*.log

# Verify network connectivity
curl -s http://localhost:6333/health
kubectl exec -n oriane-system qdrant-0 -- curl -s localhost:6333/health

# Check for space issues
df -h ./qdrant_storage/
kubectl exec -n oriane-system qdrant-0 -- df -h /qdrant/storage/
```

#### Performance Degradation

```bash
# Compare resource allocation
docker stats --no-stream
kubectl top pods -n oriane-system

# Check for resource constraints
kubectl describe pod qdrant-0 -n oriane-system | grep -A 5 "Limits\|Requests"

# Review configuration differences
diff <(docker-compose config) <(kubectl get configmap qdrant-config -n oriane-system -o yaml)
```

#### Network Issues

```bash
# Test service discovery
kubectl exec -n oriane-system qdrant-0 -- nslookup qdrant-service.oriane-system.svc.cluster.local

# Check service endpoints
kubectl get endpoints -n oriane-system

# Verify ingress/load balancer
kubectl get ingress,svc -n oriane-system
```

### Recovery Procedures

If migration fails at any point:

1. **Stop the migration process**
2. **Assess the failure point**
3. **Verify Docker Compose is still operational**
4. **Review logs and error messages**
5. **Execute rollback if necessary**
6. **Fix identified issues**
7. **Retry migration with lessons learned**

## Contributors

Alex Colls

---

This migration guide provides a comprehensive path from Docker Compose to Kubernetes deployment. The key to successful migration is thorough testing, comprehensive backups, and careful validation at each step. Take your time and don't hesitate to perform the migration in stages to minimize risk.
