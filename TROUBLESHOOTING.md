# Qdrant Vector Database - Troubleshooting Guide

This guide provides comprehensive solutions for common issues encountered when running Qdrant vector database on Kubernetes.

## Table of Contents

- [Quick Diagnostic Commands](#quick-diagnostic-commands)
- [Pod and Container Issues](#pod-and-container-issues)
- [Storage Problems](#storage-problems)
- [Network and Connectivity Issues](#network-and-connectivity-issues)
- [Performance Problems](#performance-problems)
- [Cluster and Scaling Issues](#cluster-and-scaling-issues)
- [Security and Authentication Problems](#security-and-authentication-problems)
- [Monitoring and Metrics Issues](#monitoring-and-metrics-issues)
- [Data and Configuration Problems](#data-and-configuration-problems)
- [Resource and Capacity Issues](#resource-and-capacity-issues)
- [Advanced Troubleshooting](#advanced-troubleshooting)

## Quick Diagnostic Commands

### Essential Status Checks

```bash
# Check all Qdrant pods
kubectl get pods -n oriane-system -l app=oriane-vectordb

# Check pod logs
kubectl logs -n oriane-system qdrant-0 --tail=100 -f

# Check StatefulSet status
kubectl describe statefulset qdrant -n oriane-system

# Check services and endpoints  
kubectl get svc,endpoints -n oriane-system

# Check persistent volumes
kubectl get pv,pvc -n oriane-system

# Quick health check
kubectl exec -n oriane-system qdrant-0 -- curl -s localhost:6333/health
```

### Resource Utilization

```bash
# Check resource usage
kubectl top pods -n oriane-system

# Check node resources
kubectl top nodes

# Describe node for detailed information
kubectl describe node <node-name>

# Check events
kubectl get events -n oriane-system --sort-by='.lastTimestamp'
```

### Network Diagnostics

```bash
# Test pod-to-pod connectivity
kubectl exec -n oriane-system qdrant-0 -- ping qdrant-1.qdrant-headless.oriane-system.svc.cluster.local

# Check DNS resolution
kubectl exec -n oriane-system qdrant-0 -- nslookup qdrant-service.oriane-system.svc.cluster.local

# Test API connectivity
kubectl exec -n oriane-system qdrant-0 -- curl -s http://qdrant-service:6333/collections
```

## Pod and Container Issues

### Pods Stuck in Pending State

**Symptoms:**
- Pods remain in `Pending` status
- Events show scheduling failures

**Common Causes and Solutions:**

#### 1. Insufficient Resources

```bash
# Check node resources
kubectl describe nodes | grep -A 5 "Allocated resources"

# Check resource requests
kubectl describe pod qdrant-0 -n oriane-system | grep -A 10 "Requests"
```

**Solution:**
```bash
# Reduce resource requests temporarily
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "containers": [{
          "name": "qdrant",
          "resources": {
            "requests": {
              "memory": "2Gi",
              "cpu": "1"
            }
          }
        }]
      }
    }
  }
}'
```

#### 2. Node Affinity/Anti-Affinity Issues

```bash
# Check affinity rules
kubectl get pod qdrant-0 -n oriane-system -o yaml | grep -A 20 affinity
```

**Solution:**
```bash
# Temporarily relax anti-affinity rules
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "affinity": {
          "podAntiAffinity": {
            "preferredDuringSchedulingIgnoredDuringExecution": [{
              "weight": 100,
              "podAffinityTerm": {
                "labelSelector": {
                  "matchLabels": {
                    "app": "oriane-vectordb"
                  }
                },
                "topologyKey": "kubernetes.io/hostname"
              }
            }]
          }
        }
      }
    }
  }
}'
```

#### 3. Storage Issues

```bash
# Check PVC status
kubectl get pvc -n oriane-system

# Check storage class
kubectl describe storageclass qdrant-fast-ssd
```

**Solution:**
```bash
# Check if storage class exists
kubectl get storageclass

# Create missing storage class (example for AWS)
cat <<EOF | kubectl apply -f -
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: qdrant-fast-ssd
provisioner: ebs.csi.aws.com
parameters:
  type: gp3
  iops: "3000"
  encrypted: "true"
volumeBindingMode: WaitForFirstConsumer
allowVolumeExpansion: true
EOF
```

### Pods Crashing (CrashLoopBackOff)

**Symptoms:**
- Pods restart continuously
- Exit codes indicating failures

**Diagnosis:**
```bash
# Check container logs
kubectl logs -n oriane-system qdrant-0 --previous

# Check container restart reason
kubectl describe pod qdrant-0 -n oriane-system | grep -A 10 "Last State"

# Check liveness/readiness probe failures
kubectl describe pod qdrant-0 -n oriane-system | grep -A 5 "Liveness\|Readiness"
```

**Common Solutions:**

#### 1. Memory Issues (OOMKilled)

```bash
# Increase memory limits
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "containers": [{
          "name": "qdrant",
          "resources": {
            "limits": {
              "memory": "8Gi"
            },
            "requests": {
              "memory": "4Gi"
            }
          }
        }]
      }
    }
  }
}'
```

#### 2. Configuration Issues

```bash
# Check ConfigMap
kubectl get configmap qdrant-config -n oriane-system -o yaml

# Validate configuration syntax
kubectl exec -n oriane-system qdrant-0 -- /bin/sh -c "cd /qdrant && ./qdrant --config-path /qdrant/config/config.yaml --dry-run"
```

#### 3. Permission Issues

```bash
# Check init container logs
kubectl logs -n oriane-system qdrant-0 -c init-permissions

# Fix permissions manually
kubectl exec -n oriane-system qdrant-0 -- chown -R 1000:1000 /qdrant/storage
```

### Container Not Ready

**Symptoms:**
- Pods running but readiness probe failing
- Service endpoints not populated

**Diagnosis:**
```bash
# Check readiness probe
kubectl describe pod qdrant-0 -n oriane-system | grep -A 5 "Readiness"

# Test readiness endpoint manually
kubectl exec -n oriane-system qdrant-0 -- curl -f http://localhost:6333/health
```

**Solutions:**

#### 1. Slow Startup

```bash
# Increase probe timeouts
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "containers": [{
          "name": "qdrant",
          "readinessProbe": {
            "initialDelaySeconds": 30,
            "timeoutSeconds": 10,
            "periodSeconds": 10
          }
        }]
      }
    }
  }
}'
```

#### 2. Port Binding Issues

```bash
# Check if port is bound
kubectl exec -n oriane-system qdrant-0 -- netstat -tulpn | grep 6333

# Check for port conflicts
kubectl exec -n oriane-system qdrant-0 -- ss -tulpn | grep :6333
```

## Storage Problems

### PVC Creation Failures

**Symptoms:**
- PVCs stuck in `Pending` state
- Storage provisioning errors

**Diagnosis:**
```bash
# Check PVC events
kubectl describe pvc qdrant-storage-qdrant-0 -n oriane-system

# Check storage class
kubectl describe storageclass qdrant-fast-ssd

# Check CSI driver
kubectl get pods -n kube-system | grep csi
```

**Solutions:**

#### 1. Missing Storage Class

```bash
# Create storage class for your provider
# AWS EBS example:
kubectl apply -f - <<EOF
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
EOF
```

#### 2. Insufficient Disk Quota

```bash
# Check available storage in the zone
kubectl get nodes -o wide

# Check storage quotas (cloud-specific)
# AWS: aws ec2 describe-account-attributes
# GCP: gcloud compute project-info describe
```

### Data Corruption or Loss

**Symptoms:**
- Collections missing after restart
- Inconsistent data responses
- Snapshot restoration failures

**Diagnosis:**
```bash
# Check data directory
kubectl exec -n oriane-system qdrant-0 -- ls -la /qdrant/storage/

# Check for corruption
kubectl exec -n oriane-system qdrant-0 -- find /qdrant/storage -name "*.log" -exec head -1 {} \;

# Verify collections
kubectl exec -n oriane-system qdrant-0 -- curl -s localhost:6333/collections
```

**Solutions:**

#### 1. Restore from Backup

```bash
# List available backups
./k8s/scripts/backup-qdrant.sh --list

# Restore from specific backup
./k8s/scripts/backup-qdrant.sh --restore --backup-date 2024-01-15 --collection user_images
```

#### 2. Data Recovery

```bash
# Scale down StatefulSet
kubectl scale statefulset qdrant -n oriane-system --replicas=0

# Attach emergency pod to PVC
kubectl apply -f - <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: qdrant-recovery
  namespace: oriane-system
spec:
  containers:
  - name: recovery
    image: busybox:1.35
    command: ["sleep", "infinity"]
    volumeMounts:
    - name: data
      mountPath: /data
  volumes:
  - name: data
    persistentVolumeClaim:
      claimName: qdrant-storage-qdrant-0
EOF

# Examine and repair data
kubectl exec -n oriane-system qdrant-recovery -- /bin/sh
```

### Volume Mount Issues

**Symptoms:**
- Pods fail to start with mount errors
- Permission denied errors

**Diagnosis:**
```bash
# Check mount status
kubectl exec -n oriane-system qdrant-0 -- mount | grep qdrant

# Check permissions
kubectl exec -n oriane-system qdrant-0 -- ls -la /qdrant/
```

**Solutions:**

#### 1. Permission Fixes

```bash
# Add init container to fix permissions
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "initContainers": [{
          "name": "fix-permissions",
          "image": "busybox:1.35",
          "command": ["sh", "-c", "chown -R 1000:1000 /qdrant/storage && chmod -R 755 /qdrant/storage"],
          "volumeMounts": [{
            "name": "qdrant-storage",
            "mountPath": "/qdrant/storage"
          }],
          "securityContext": {
            "runAsUser": 0
          }
        }]
      }
    }
  }
}'
```

## Network and Connectivity Issues

### Service Not Accessible

**Symptoms:**
- Connection timeouts to service
- DNS resolution failures
- Load balancer not responding

**Diagnosis:**
```bash
# Check service configuration
kubectl get svc qdrant-service -n oriane-system -o yaml

# Check endpoints
kubectl get endpoints qdrant-service -n oriane-system

# Test internal connectivity
kubectl run test-pod --image=busybox:1.35 --rm -it -- /bin/sh
# Then run: wget -qO- http://qdrant-service.oriane-system:6333/health
```

**Solutions:**

#### 1. Service Selector Issues

```bash
# Check if selectors match pod labels
kubectl get svc qdrant-service -n oriane-system -o jsonpath='{.spec.selector}'
kubectl get pods -n oriane-system --show-labels | grep oriane-vectordb
```

#### 2. Network Policy Blocking Traffic

```bash
# Check network policies
kubectl get networkpolicy -n oriane-system

# Temporarily allow all traffic
kubectl apply -f - <<EOF
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-all-temp
  namespace: oriane-system
spec:
  podSelector: {}
  policyTypes:
  - Ingress
  - Egress
  ingress:
  - {}
  egress:
  - {}
EOF
```

### Inter-Pod Communication Failures

**Symptoms:**
- Cluster formation fails
- Nodes cannot communicate
- Split-brain scenarios

**Diagnosis:**
```bash
# Check cluster status
kubectl exec -n oriane-system qdrant-0 -- curl -s localhost:6333/cluster

# Test pod-to-pod connectivity
kubectl exec -n oriane-system qdrant-0 -- ping qdrant-1.qdrant-headless.oriane-system.svc.cluster.local

# Check p2p port accessibility
kubectl exec -n oriane-system qdrant-0 -- telnet qdrant-1.qdrant-headless.oriane-system.svc.cluster.local 6335
```

**Solutions:**

#### 1. Headless Service Issues

```bash
# Ensure headless service exists
kubectl get svc qdrant-headless -n oriane-system

# Create if missing
kubectl apply -f - <<EOF
apiVersion: v1
kind: Service
metadata:
  name: qdrant-headless
  namespace: oriane-system
spec:
  clusterIP: None
  selector:
    app: oriane-vectordb
  ports:
  - name: http
    port: 6333
  - name: grpc
    port: 6334
  - name: p2p
    port: 6335
EOF
```

#### 2. Firewall/Security Group Issues

```bash
# Check if pods can reach each other on cluster ports
kubectl exec -n oriane-system qdrant-0 -- nc -zv qdrant-1.qdrant-headless.oriane-system.svc.cluster.local 6335

# Test from outside cluster (if needed)
kubectl port-forward -n oriane-system qdrant-0 6335:6335 &
nc -zv localhost 6335
```

### DNS Resolution Problems

**Symptoms:**
- Cannot resolve service names
- Cluster autodiscovery fails
- Inter-service communication issues

**Diagnosis:**
```bash
# Test DNS resolution
kubectl exec -n oriane-system qdrant-0 -- nslookup qdrant-service.oriane-system.svc.cluster.local

# Check DNS configuration
kubectl exec -n oriane-system qdrant-0 -- cat /etc/resolv.conf

# Test CoreDNS
kubectl get pods -n kube-system | grep coredns
kubectl logs -n kube-system -l k8s-app=kube-dns
```

**Solutions:**

#### 1. CoreDNS Issues

```bash
# Restart CoreDNS
kubectl rollout restart deployment/coredns -n kube-system

# Check CoreDNS configuration
kubectl get configmap coredns -n kube-system -o yaml
```

#### 2. Service Discovery Configuration

```bash
# Update cluster autodiscovery configuration
kubectl patch configmap qdrant-config -n oriane-system -p '{
  "data": {
    "config.yaml": "cluster:\n  enabled: true\n  p2p:\n    discovery:\n      method: \"dns\"\n      service: \"qdrant-headless.oriane-system.svc.cluster.local\"\n      port: 6335"
  }
}'
```

## Performance Problems

### High Latency

**Symptoms:**
- Slow API responses
- Query timeouts
- Client-side errors

**Diagnosis:**
```bash
# Check API response times
kubectl exec -n oriane-system qdrant-0 -- time curl -s localhost:6333/collections

# Check resource utilization
kubectl top pods -n oriane-system

# Review metrics
kubectl port-forward -n oriane-system qdrant-0 9090:9090
# Visit http://localhost:9090/metrics
```

**Solutions:**

#### 1. Resource Constraints

```bash
# Increase CPU and memory
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "containers": [{
          "name": "qdrant",
          "resources": {
            "requests": {
              "cpu": "4",
              "memory": "8Gi"
            },
            "limits": {
              "cpu": "8",
              "memory": "16Gi"
            }
          }
        }]
      }
    }
  }
}'
```

#### 2. Configuration Optimization

```bash
# Optimize search performance
kubectl patch configmap qdrant-config -n oriane-system -p '{
  "data": {
    "config.yaml": "storage:\n  performance:\n    max_search_threads: 8\n  hnsw_index:\n    ef_construct: 200\n    m: 32"
  }
}'

# Restart to apply changes
kubectl rollout restart statefulset/qdrant -n oriane-system
```

### Low Throughput

**Symptoms:**
- Poor queries per second (QPS)
- Batch operations are slow
- Client connection pooling issues

**Diagnosis:**
```bash
# Run performance test
cd k8s/scripts
python3 loadtest.py --config configs/benchmark-small-vectors.json

# Check connection limits
kubectl exec -n oriane-system qdrant-0 -- netstat -an | grep :6333 | wc -l
```

**Solutions:**

#### 1. Scale Horizontally

```bash
# Add more replicas
kubectl scale statefulset qdrant -n oriane-system --replicas=5

# Enable auto-scaling
kubectl apply -f k8s/base/hpa.yaml
```

#### 2. Optimize Client Configuration

```python
# Example client optimization
from qdrant_client import QdrantClient

client = QdrantClient(
    host="qdrant-service.oriane-system.svc.cluster.local",
    port=6333,
    timeout=30,
    # Connection pool settings
    pool_connections=20,
    pool_maxsize=30,
    max_retries=3
)
```

### Memory Leaks

**Symptoms:**
- Continuously increasing memory usage
- OOMKilled restarts
- Poor garbage collection

**Diagnosis:**
```bash
# Monitor memory usage over time
kubectl top pods -n oriane-system --sort-by=memory

# Check for memory leaks
kubectl exec -n oriane-system qdrant-0 -- ps aux | sort -k4 -nr | head

# Review memory metrics
kubectl port-forward -n monitoring svc/prometheus-operated 9090:9090
# Query: container_memory_usage_bytes{pod=~"qdrant-.*"}
```

**Solutions:**

#### 1. Adjust Memory Configuration

```bash
# Optimize memory settings
kubectl patch configmap qdrant-config -n oriane-system -p '{
  "data": {
    "config.yaml": "storage:\n  on_disk_payload: true\n  mmap_threshold: 10000\n  wal:\n    wal_capacity_mb: 64"
  }
}'
```

#### 2. Implement Memory Limits

```bash
# Set stricter memory limits
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "containers": [{
          "name": "qdrant",
          "resources": {
            "limits": {
              "memory": "8Gi"
            }
          }
        }]
      }
    }
  }
}'
```

## Cluster and Scaling Issues

### Cluster Formation Failures

**Symptoms:**
- Nodes cannot join cluster
- Split-brain scenarios
- Inconsistent cluster state

**Diagnosis:**
```bash
# Check cluster status on each node
for i in {0..2}; do
  echo "=== qdrant-$i ==="
  kubectl exec -n oriane-system qdrant-$i -- curl -s localhost:6333/cluster
done

# Check cluster authentication
kubectl get secret qdrant-secrets -n oriane-system -o yaml
```

**Solutions:**

#### 1. Reset Cluster

```bash
# Scale down to single replica
kubectl scale statefulset qdrant -n oriane-system --replicas=1

# Wait for single node to be healthy
kubectl wait --for=condition=ready pod/qdrant-0 -n oriane-system --timeout=300s

# Scale back up gradually
kubectl scale statefulset qdrant -n oriane-system --replicas=3
```

#### 2. Authentication Issues

```bash
# Regenerate cluster auth token
kubectl delete secret qdrant-secrets -n oriane-system
kubectl create secret generic qdrant-secrets \
  --namespace=oriane-system \
  --from-literal=cluster-auth-token="$(openssl rand -base64 32)"

# Restart all pods
kubectl rollout restart statefulset/qdrant -n oriane-system
```

### Auto-Scaling Not Working

**Symptoms:**
- HPA not triggering scale events
- Metrics not available
- Scaling decisions are delayed

**Diagnosis:**
```bash
# Check HPA status
kubectl get hpa -n oriane-system
kubectl describe hpa qdrant-hpa -n oriane-system

# Check metrics server
kubectl top pods -n oriane-system

# Check custom metrics
kubectl get --raw "/apis/custom.metrics.k8s.io/v1beta1" | jq .
```

**Solutions:**

#### 1. Metrics Server Issues

```bash
# Install/restart metrics server
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

# Check metrics server logs
kubectl logs -n kube-system -l k8s-app=metrics-server
```

#### 2. HPA Configuration

```bash
# Simplify HPA for testing
kubectl apply -f - <<EOF
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: qdrant-hpa-simple
  namespace: oriane-system
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: StatefulSet
    name: qdrant
  minReplicas: 3
  maxReplicas: 10
  metrics:
  - type: Resource
    resource:
      name: cpu
      target:
        type: Utilization
        averageUtilization: 70
EOF
```

### Data Inconsistency

**Symptoms:**
- Different results from different replicas
- Missing or duplicate data
- Synchronization issues

**Diagnosis:**
```bash
# Check data consistency across nodes
for i in {0..2}; do
  echo "=== qdrant-$i ==="
  kubectl exec -n oriane-system qdrant-$i -- curl -s localhost:6333/collections/my_collection | jq '.result.points_count'
done

# Check cluster consensus
kubectl exec -n oriane-system qdrant-0 -- curl -s localhost:6333/cluster | jq '.result.raft_info'
```

**Solutions:**

#### 1. Force Resynchronization

```bash
# Trigger cluster re-election
kubectl delete pod qdrant-0 -n oriane-system

# Wait for cluster to stabilize
sleep 60

# Check cluster health
kubectl exec -n oriane-system qdrant-0 -- curl -s localhost:6333/cluster
```

#### 2. Data Recovery

```bash
# Scale down problematic replicas
kubectl scale statefulset qdrant -n oriane-system --replicas=1

# Clear data on problematic nodes (if necessary)
kubectl delete pvc qdrant-storage-qdrant-1 qdrant-storage-qdrant-2 -n oriane-system

# Scale back up for fresh sync
kubectl scale statefulset qdrant -n oriane-system --replicas=3
```

## Security and Authentication Problems

### TLS/mTLS Issues

**Symptoms:**
- Certificate verification failures
- Handshake errors
- Expired certificates

**Diagnosis:**
```bash
# Check certificate validity
kubectl get secret qdrant-tls -n oriane-system -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -dates

# Test TLS connection
kubectl exec -n oriane-system qdrant-0 -- openssl s_client -connect qdrant-1.qdrant-headless.oriane-system.svc.cluster.local:6335 -verify_return_error
```

**Solutions:**

#### 1. Certificate Renewal

```bash
# Generate new certificates
./k8s/scripts/generate-tls-certs.sh

# Update secret
kubectl create secret tls qdrant-tls \
  --namespace=oriane-system \
  --cert=certs/qdrant.crt \
  --key=certs/qdrant.key \
  --dry-run=client -o yaml | kubectl apply -f -

# Restart pods
kubectl rollout restart statefulset/qdrant -n oriane-system
```

#### 2. Disable TLS Temporarily

```bash
# Disable TLS for debugging
kubectl patch configmap qdrant-config -n oriane-system -p '{
  "data": {
    "config.yaml": "cluster:\n  enabled: true\n  tls:\n    enabled: false"
  }
}'
```

### RBAC Permission Errors

**Symptoms:**
- Service account permission denied
- Cannot access Kubernetes resources
- Monitoring not working

**Diagnosis:**
```bash
# Check service account permissions
kubectl auth can-i --list --as=system:serviceaccount:oriane-system:qdrant-sa -n oriane-system

# Check role bindings
kubectl get rolebinding -n oriane-system
kubectl describe rolebinding qdrant-role-binding -n oriane-system
```

**Solutions:**

#### 1. Update RBAC

```bash
# Apply RBAC configuration
kubectl apply -f k8s/base/rbac.yaml

# Verify permissions
kubectl auth can-i get pods --as=system:serviceaccount:oriane-system:qdrant-sa -n oriane-system
```

### Pod Security Standards Issues

**Symptoms:**
- Pods rejected by admission controllers
- Security policy violations
- Init containers failing

**Diagnosis:**
```bash
# Check pod security policy violations
kubectl get events -n oriane-system | grep -i "violates\|security"

# Check pod security standards
kubectl get ns oriane-system -o yaml | grep -A 5 pod-security
```

**Solutions:**

#### 1. Adjust Security Context

```bash
# Update security context
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "securityContext": {
          "runAsNonRoot": true,
          "runAsUser": 1000,
          "fsGroup": 1000,
          "seccompProfile": {
            "type": "RuntimeDefault"
          }
        }
      }
    }
  }
}'
```

## Monitoring and Metrics Issues

### Metrics Not Available

**Symptoms:**
- Prometheus not scraping metrics
- Grafana dashboards empty
- Alerts not firing

**Diagnosis:**
```bash
# Check metrics endpoint
kubectl exec -n oriane-system qdrant-0 -- curl -s localhost:9090/metrics | head

# Check ServiceMonitor
kubectl get servicemonitor -n oriane-system
kubectl describe servicemonitor qdrant-servicemonitor -n oriane-system

# Check Prometheus targets
kubectl port-forward -n monitoring svc/prometheus-operated 9090:9090
# Visit http://localhost:9090/targets
```

**Solutions:**

#### 1. ServiceMonitor Configuration

```bash
# Fix ServiceMonitor selector
kubectl patch servicemonitor qdrant-servicemonitor -n oriane-system -p '{
  "spec": {
    "selector": {
      "matchLabels": {
        "app": "oriane-vectordb"
      }
    }
  }
}'
```

#### 2. Service Labels

```bash
# Add monitoring labels to service
kubectl patch service qdrant-service -n oriane-system -p '{
  "metadata": {
    "labels": {
      "app": "oriane-vectordb",
      "monitoring": "prometheus"
    }
  }
}'
```

### Grafana Dashboard Issues

**Symptoms:**
- No data in dashboards
- Query errors
- Datasource connection issues

**Diagnosis:**
```bash
# Check Grafana logs
kubectl logs -n monitoring -l app.kubernetes.io/name=grafana

# Test datasource connection
kubectl port-forward -n monitoring svc/prometheus-grafana 3000:80
# Visit http://localhost:3000 and test datasource
```

**Solutions:**

#### 1. Datasource Configuration

```bash
# Update Prometheus datasource URL
# Access Grafana → Configuration → Data sources → Prometheus
# URL: http://prometheus-operated.monitoring.svc.cluster.local:9090
```

#### 2. Dashboard Import

```bash
# Re-import dashboard
kubectl get configmap -n monitoring grafana-dashboards -o yaml
# Copy dashboard JSON and import manually
```

## Data and Configuration Problems

### Configuration Validation Errors

**Symptoms:**
- Qdrant fails to start with config errors
- Invalid YAML syntax
- Missing required parameters

**Diagnosis:**
```bash
# Check ConfigMap syntax
kubectl get configmap qdrant-config -n oriane-system -o yaml | yq eval '.'

# Validate configuration
kubectl exec -n oriane-system qdrant-0 -- /bin/sh -c "cd /qdrant && ./qdrant --config-path /qdrant/config/config.yaml --dry-run"
```

**Solutions:**

#### 1. Configuration Reset

```bash
# Reset to default configuration
kubectl apply -f k8s/base/configmap.yaml

# Restart pods
kubectl rollout restart statefulset/qdrant -n oriane-system
```

#### 2. Incremental Configuration Changes

```bash
# Make small, testable changes
kubectl patch configmap qdrant-config -n oriane-system -p '{
  "data": {
    "config.yaml": "log_level: DEBUG\nservice:\n  host: 0.0.0.0\n  http_port: 6333"
  }
}'
```

### Collection Creation/Access Issues

**Symptoms:**
- Cannot create collections
- Collections not found
- Permission errors on collections

**Diagnosis:**
```bash
# Test collection operations
kubectl exec -n oriane-system qdrant-0 -- curl -X GET localhost:6333/collections

# Check API key authentication
kubectl get secret qdrant-secrets -n oriane-system -o yaml

# Test with authentication
kubectl exec -n oriane-system qdrant-0 -- curl -H "api-key: your-key" localhost:6333/collections
```

**Solutions:**

#### 1. Initialize Collections

```bash
# Run collection initialization job
kubectl apply -f k8s/base/init-collections-job.yaml

# Check job status
kubectl get jobs -n oriane-system
kubectl logs -n oriane-system job/init-collections
```

#### 2. Manual Collection Creation

```bash
# Create collection manually
kubectl exec -n oriane-system qdrant-0 -- curl -X PUT localhost:6333/collections/test_collection \
  -H "Content-Type: application/json" \
  -d '{
    "vectors": {
      "size": 384,
      "distance": "Cosine"
    }
  }'
```

## Resource and Capacity Issues

### Disk Space Problems

**Symptoms:**
- Pods evicted due to disk pressure
- Write operations failing
- Snapshots cannot be created

**Diagnosis:**
```bash
# Check disk usage
kubectl exec -n oriane-system qdrant-0 -- df -h

# Check PVC capacity
kubectl get pvc -n oriane-system

# Check node disk pressure
kubectl describe nodes | grep -A 5 "Conditions"
```

**Solutions:**

#### 1. Expand PVC

```bash
# Expand persistent volume
kubectl patch pvc qdrant-storage-qdrant-0 -n oriane-system -p '{
  "spec": {
    "resources": {
      "requests": {
        "storage": "200Gi"
      }
    }
  }
}'
```

#### 2. Cleanup

```bash
# Clean up old snapshots
kubectl exec -n oriane-system qdrant-0 -- find /qdrant/snapshots -name "*.snapshot" -mtime +7 -delete

# Clean up temporary files
kubectl exec -n oriane-system qdrant-0 -- rm -rf /qdrant/temp/*
```

### CPU Throttling

**Symptoms:**
- High CPU wait times
- Performance degradation
- Slow query responses

**Diagnosis:**
```bash
# Check CPU throttling
kubectl exec -n oriane-system qdrant-0 -- cat /sys/fs/cgroup/cpu/cpu.stat | grep throttled

# Check CPU limits
kubectl describe pod qdrant-0 -n oriane-system | grep -A 5 "Limits"
```

**Solutions:**

#### 1. Increase CPU Limits

```bash
# Remove or increase CPU limits
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "containers": [{
          "name": "qdrant",
          "resources": {
            "limits": {
              "cpu": "8"
            }
          }
        }]
      }
    }
  }
}'
```

## Advanced Troubleshooting

### Deep Debugging with Debug Containers

```bash
# Create debug container
kubectl debug qdrant-0 -n oriane-system -it --image=busybox:1.35

# Or use alpine for more tools
kubectl debug qdrant-0 -n oriane-system -it --image=alpine:3.18
```

### Memory Dump Analysis

```bash
# Generate memory dump (if supported)
kubectl exec -n oriane-system qdrant-0 -- kill -USR1 $(pgrep qdrant)

# Copy dump for analysis
kubectl cp oriane-system/qdrant-0:/tmp/qdrant.dump ./qdrant.dump
```

### Network Packet Capture

```bash
# Install tcpdump in debug container
kubectl debug qdrant-0 -n oriane-system -it --image=nicolaka/netshoot

# Capture network traffic
tcpdump -i eth0 port 6333 -w /tmp/capture.pcap

# Copy capture file
kubectl cp oriane-system/qdrant-0:/tmp/capture.pcap ./capture.pcap
```

### Emergency Recovery Procedures

#### 1. Complete Cluster Recovery

```bash
# Stop all Qdrant pods
kubectl scale statefulset qdrant -n oriane-system --replicas=0

# Clean up any orphaned resources
kubectl delete pods -n oriane-system -l app=oriane-vectordb --force --grace-period=0

# Start with single replica
kubectl scale statefulset qdrant -n oriane-system --replicas=1

# Wait for healthy startup
kubectl wait --for=condition=ready pod/qdrant-0 -n oriane-system --timeout=300s

# Verify cluster is healthy
kubectl exec -n oriane-system qdrant-0 -- curl -s localhost:6333/health

# Scale back up
kubectl scale statefulset qdrant -n oriane-system --replicas=3
```

#### 2. Data Migration to New Cluster

```bash
# Create new cluster
kubectl apply -k k8s/overlays/recovery/

# Migrate data using backup/restore
./k8s/scripts/backup-qdrant.sh --source-cluster old --target-cluster new

# Switch traffic to new cluster
kubectl patch service qdrant-service -n oriane-system -p '{
  "spec": {
    "selector": {
      "cluster": "new"
    }
  }
}'
```

## Getting Help

### Collecting Diagnostic Information

```bash
# Create diagnostic bundle
kubectl cluster-info dump --namespaces oriane-system --output-directory=./cluster-dump

# Get all Qdrant resources
kubectl get all -n oriane-system -o yaml > qdrant-resources.yaml

# Get events
kubectl get events -n oriane-system --sort-by='.lastTimestamp' > events.log

# Get logs from all pods
for pod in $(kubectl get pods -n oriane-system -l app=oriane-vectordb -o name); do
  kubectl logs -n oriane-system $pod > ${pod}-logs.txt
done
```

### Performance Profiling

```bash
# Run performance diagnostic
cd k8s/scripts
python3 performance-regression.py --diagnostic --config configs/benchmark-medium-vectors.json > performance-report.json

# Generate resource usage report
kubectl top pods -n oriane-system --sort-by=cpu > cpu-usage.txt
kubectl top pods -n oriane-system --sort-by=memory > memory-usage.txt
```

## Contributors

Alex Colls

---

This troubleshooting guide covers the most common issues encountered when running Qdrant on Kubernetes. For additional support, collect the diagnostic information above and consult the project documentation or community forums.
