# Qdrant Vector Database - Scaling and Performance Guide

This guide provides comprehensive strategies for scaling and optimizing the performance of Qdrant vector database deployments on Kubernetes.

## Table of Contents

- [Performance Fundamentals](#performance-fundamentals)
- [Horizontal Scaling](#horizontal-scaling)
- [Vertical Scaling](#vertical-scaling)
- [Auto-Scaling Configuration](#auto-scaling-configuration)
- [Performance Tuning](#performance-tuning)
- [Resource Optimization](#resource-optimization)
- [Storage Performance](#storage-performance)
- [Network Optimization](#network-optimization)
- [Memory Management](#memory-management)
- [CPU Optimization](#cpu-optimization)
- [Monitoring and Metrics](#monitoring-and-metrics)
- [Capacity Planning](#capacity-planning)
- [Performance Testing](#performance-testing)

## Performance Fundamentals

### Key Performance Metrics

- **Throughput**: Operations per second (QPS - Queries Per Second)
- **Latency**: Response time percentiles (P50, P90, P95, P99)
- **Resource Utilization**: CPU, memory, disk, and network usage
- **Error Rate**: Percentage of failed operations
- **Availability**: Uptime and service reliability

### Performance Targets by Workload

| Workload Type | Target QPS | P95 Latency | Memory/Node | Storage/Node |
|---------------|------------|-------------|-------------|--------------|
| Small Scale   | 1,000      | <10ms       | 4-8GB       | 50-100GB     |
| Medium Scale  | 5,000      | <20ms       | 8-16GB      | 200-500GB    |
| Large Scale   | 15,000+    | <50ms       | 16-64GB     | 1-5TB        |
| Enterprise    | 50,000+    | <100ms      | 64-256GB    | 5-20TB       |

### Vector Size Impact

| Vector Dimension | Expected QPS | P95 Latency | Memory Overhead |
|------------------|--------------|-------------|-----------------|
| 128d            | 8,000+       | <5ms        | Low             |
| 384d            | 5,000+       | <10ms       | Medium          |
| 768d            | 3,000+       | <15ms       | Medium-High     |
| 1536d           | 1,500+       | <25ms       | High            |
| 3072d+          | 800+         | <50ms       | Very High       |

## Horizontal Scaling

### StatefulSet Scaling

Qdrant supports horizontal scaling through StatefulSet replicas:

```bash
# Scale to 5 replicas
kubectl scale statefulset qdrant -n oriane-system --replicas=5

# Verify scaling
kubectl get pods -n oriane-system -l app=oriane-vectordb
```

### Scaling Strategy

1. **Read Scaling**: Add replicas to distribute read load
2. **Write Scaling**: Use consistent hashing for write distribution
3. **Geographic Scaling**: Deploy across multiple regions
4. **Workload Separation**: Separate read-heavy and write-heavy workloads

### Cluster Configuration

```yaml
# StatefulSet configuration for scaling
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: qdrant
spec:
  replicas: 5  # Adjust based on load
  podManagementPolicy: Parallel  # Faster scaling
  updateStrategy:
    type: RollingUpdate
    rollingUpdate:
      maxUnavailable: 1  # Maintain availability during updates
```

### Anti-Affinity Rules

Ensure pods are distributed across nodes and zones:

```yaml
spec:
  affinity:
    podAntiAffinity:
      requiredDuringSchedulingIgnoredDuringExecution:
      - labelSelector:
          matchLabels:
            app: oriane-vectordb
        topologyKey: "kubernetes.io/hostname"
      preferredDuringSchedulingIgnoredDuringExecution:
      - weight: 100
        podAffinityTerm:
          labelSelector:
            matchLabels:
              app: oriane-vectordb
          topologyKey: "topology.kubernetes.io/zone"
```

### Load Balancing

Configure intelligent load balancing:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: qdrant-service
  annotations:
    # AWS ALB configuration
    service.beta.kubernetes.io/aws-load-balancer-type: "nlb"
    service.beta.kubernetes.io/aws-load-balancer-backend-protocol: "tcp"
    service.beta.kubernetes.io/aws-load-balancer-cross-zone-load-balancing-enabled: "true"
    # Session affinity for consistent routing
    service.beta.kubernetes.io/aws-load-balancer-target-group-attributes: "stickiness.enabled=true,stickiness.type=source_ip"
spec:
  type: LoadBalancer
  sessionAffinity: ClientIP  # For consistent connections
  sessionAffinityConfig:
    clientIP:
      timeoutSeconds: 3600
```

## Vertical Scaling

### Resource Scaling Guidelines

#### Memory Scaling

```yaml
# Small workload (up to 1M vectors)
resources:
  requests:
    memory: "2Gi"
  limits:
    memory: "4Gi"

# Medium workload (1M-10M vectors)  
resources:
  requests:
    memory: "8Gi"
  limits:
    memory: "16Gi"

# Large workload (10M+ vectors)
resources:
  requests:
    memory: "32Gi"
  limits:
    memory: "64Gi"
```

#### CPU Scaling

```yaml
# CPU-bound workloads (high search QPS)
resources:
  requests:
    cpu: "4"
  limits:
    cpu: "8"

# Memory-bound workloads (large vectors)
resources:
  requests:
    cpu: "2"
  limits:
    cpu: "4"
```

### Dynamic Resource Adjustment

```bash
# Update StatefulSet resources
kubectl patch statefulset qdrant -n oriane-system -p '{
  "spec": {
    "template": {
      "spec": {
        "containers": [{
          "name": "qdrant",
          "resources": {
            "requests": {
              "memory": "16Gi",
              "cpu": "4"
            },
            "limits": {
              "memory": "32Gi", 
              "cpu": "8"
            }
          }
        }]
      }
    }
  }
}'
```

## Auto-Scaling Configuration

### Horizontal Pod Autoscaler (HPA)

```yaml
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: qdrant-hpa
  namespace: oriane-system
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: StatefulSet
    name: qdrant
  minReplicas: 3
  maxReplicas: 20
  metrics:
  # CPU-based scaling
  - type: Resource
    resource:
      name: cpu
      target:
        type: Utilization
        averageUtilization: 70
  # Memory-based scaling  
  - type: Resource
    resource:
      name: memory
      target:
        type: Utilization
        averageUtilization: 80
  # Custom metrics scaling
  - type: Pods
    pods:
      metric:
        name: qdrant_requests_per_second
      target:
        type: AverageValue
        averageValue: "1000"
  behavior:
    scaleDown:
      stabilizationWindowSeconds: 300  # 5 minute cooldown
      policies:
      - type: Percent
        value: 50  # Scale down by 50% max
        periodSeconds: 60
    scaleUp:
      stabilizationWindowSeconds: 60   # 1 minute cooldown
      policies:
      - type: Percent
        value: 100  # Scale up by 100% max
        periodSeconds: 30
      - type: Pods
        value: 2    # Add max 2 pods at a time
        periodSeconds: 30
      selectPolicy: Max
```

### Vertical Pod Autoscaler (VPA)

```yaml
apiVersion: autoscaling.k8s.io/v1
kind: VerticalPodAutoscaler
metadata:
  name: qdrant-vpa
  namespace: oriane-system
spec:
  targetRef:
    apiVersion: apps/v1
    kind: StatefulSet
    name: qdrant
  updatePolicy:
    updateMode: "Auto"  # or "RecommendOnly" for safety
  resourcePolicy:
    containerPolicies:
    - containerName: qdrant
      minAllowed:
        cpu: "1"
        memory: "2Gi"
      maxAllowed:
        cpu: "8"
        memory: "64Gi"
      controlledResources: ["cpu", "memory"]
```

### Cluster Autoscaler Integration

```yaml
# Node group configuration for cluster autoscaler
apiVersion: v1
kind: ConfigMap
metadata:
  name: cluster-autoscaler-status
  namespace: kube-system
data:
  nodes.max: "50"
  nodes.min: "3"
  scale-down-delay-after-add: "10m"
  scale-down-unneeded-time: "10m"
  skip-nodes-with-local-storage: "false"
  skip-nodes-with-system-pods: "false"
```

## Performance Tuning

### Qdrant Configuration Optimization

#### Search Performance

```yaml
# In ConfigMap
data:
  config.yaml: |
    storage:
      performance:
        max_search_threads: 8  # Match CPU cores
        max_optimization_threads: 4
      hnsw_index:
        m: 32  # Higher for better recall, lower for speed
        ef_construct: 200  # Higher for better quality
        full_scan_threshold: 20000
        max_indexing_threads: 4
      optimizers:
        indexing_threshold: 50000  # Optimize for your data size
        max_optimization_threads: 2
        flush_interval_sec: 10
```

#### Clustering Optimization

```yaml
# Cluster configuration for performance
cluster:
  enabled: true
  consensus:
    tick_period_ms: 50    # Lower for faster consensus
    bootstrap_timeout_sec: 30
  p2p:
    connection_pool_size: 20  # Higher for more concurrent connections
    max_message_size_mb: 64
```

### Application-Level Optimizations

#### Batch Operations

```python
# Example: Batch upsert for better throughput
batch_size = 100
vectors_batch = []

for i, vector in enumerate(vectors):
    vectors_batch.append({
        "id": f"vector_{i}",
        "vector": vector,
        "payload": {"metadata": "value"}
    })
    
    if len(vectors_batch) >= batch_size:
        client.upsert(
            collection_name="my_collection",
            points=vectors_batch
        )
        vectors_batch = []
```

#### Connection Pooling

```python
# Use connection pooling for better performance
from qdrant_client import QdrantClient
from qdrant_client.http import models

client = QdrantClient(
    host="qdrant-service.oriane-system.svc.cluster.local",
    port=6333,
    timeout=30,
    # Connection pool settings
    pool_connections=20,
    pool_maxsize=30,
    max_retries=3,
    retry_backoff_factor=0.1
)
```

## Resource Optimization

### Memory Optimization

#### JVM-like Tuning for Large Deployments

```yaml
# Environment variables for memory optimization
env:
- name: QDRANT__STORAGE__ON_DISK_PAYLOAD
  value: "true"  # Store payloads on disk to save memory
- name: QDRANT__STORAGE__MMAP_THRESHOLD
  value: "10000"  # Use memory mapping for large segments
- name: QDRANT__STORAGE__WAL__WAL_CAPACITY_MB
  value: "128"   # Increase WAL size for better write performance
```

#### Memory-Mapped Files

```yaml
# Configure memory mapping
storage:
  on_disk_payload: true
  mmap_threshold: 10000  # Segments larger than this use mmap
  performance:
    max_search_threads: 0  # Auto-detect based on CPU cores
```

### CPU Optimization

#### Thread Configuration

```yaml
# Optimize thread usage based on workload
env:
- name: QDRANT__STORAGE__PERFORMANCE__MAX_SEARCH_THREADS
  value: "8"     # Match available CPU cores
- name: QDRANT__STORAGE__PERFORMANCE__MAX_OPTIMIZATION_THREADS  
  value: "4"     # Half of search threads
- name: QDRANT__STORAGE__HNSW_INDEX__MAX_INDEXING_THREADS
  value: "4"     # For index building
```

#### CPU Affinity

```yaml
# Pin containers to specific CPU cores
spec:
  containers:
  - name: qdrant
    resources:
      requests:
        cpu: "4"
      limits:
        cpu: "4"
    # CPU affinity for consistent performance
    env:
    - name: CPU_AFFINITY
      value: "0-3"  # Use cores 0-3
```

## Storage Performance

### Storage Class Optimization

#### High-Performance SSD Configuration

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: qdrant-ultra-ssd
provisioner: ebs.csi.aws.com
parameters:
  type: io2
  iops: "10000"      # High IOPS for random access
  throughput: "1000"  # High throughput for sequential access
  encrypted: "true"
  fsType: ext4
volumeBindingMode: WaitForFirstConsumer
allowVolumeExpansion: true
```

#### NVMe Local Storage

```yaml
# For extreme performance, use local NVMe
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: qdrant-local-nvme
provisioner: kubernetes.io/no-provisioner
volumeBindingMode: WaitForFirstConsumer
```

### File System Tuning

```yaml
# Init container for file system optimization
initContainers:
- name: fs-tuner
  image: busybox:1.35
  command:
  - sh
  - -c
  - |
    # Mount with optimized options
    mount -o remount,noatime,nodiratime /qdrant/storage
    # Optimize for random access
    echo mq-deadline > /sys/block/nvme0n1/queue/scheduler
    echo 1 > /sys/block/nvme0n1/queue/nomerges
    echo 128 > /sys/block/nvme0n1/queue/nr_requests
  securityContext:
    privileged: true
  volumeMounts:
  - name: qdrant-storage
    mountPath: /qdrant/storage
```

### Data Distribution

```yaml
# Optimize data placement
storage:
  storage_path: "/qdrant/storage"
  snapshots_path: "/qdrant/snapshots"  
  temp_path: "/qdrant/temp"            # Separate temp directory
  optimizers:
    default_segment_number: 8          # Distribute data across segments
    max_segment_size: 1000000         # Limit segment size
    vacuum_min_vector_number: 10000   # Optimize storage efficiency
```

## Network Optimization

### Service Mesh Integration

```yaml
# Istio service mesh for advanced traffic management
apiVersion: networking.istio.io/v1beta1
kind: DestinationRule
metadata:
  name: qdrant-destination-rule
spec:
  host: qdrant-service.oriane-system.svc.cluster.local
  trafficPolicy:
    connectionPool:
      tcp:
        maxConnections: 100
        connectTimeout: 30s
        keepAlive:
          time: 7200s
          interval: 75s
      http:
        http1MaxPendingRequests: 64
        http2MaxRequests: 1000
        maxRequestsPerConnection: 10
        maxRetries: 3
    loadBalancer:
      simple: LEAST_CONN  # Distribute load evenly
```

### gRPC Optimization

```yaml
# gRPC-specific optimizations
env:
- name: GRPC_KEEPALIVE_TIME_MS
  value: "30000"
- name: GRPC_KEEPALIVE_TIMEOUT_MS  
  value: "5000"
- name: GRPC_KEEPALIVE_PERMIT_WITHOUT_CALLS
  value: "true"
- name: GRPC_MAX_RECEIVE_MESSAGE_LENGTH
  value: "67108864"  # 64MB
```

### Network Policies for Performance

```yaml
# Optimize network policies for performance
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: qdrant-performance-policy
spec:
  podSelector:
    matchLabels:
      app: oriane-vectordb
  policyTypes:
  - Ingress
  - Egress
  ingress:
  - from: []  # Allow all ingress for maximum performance
  egress:
  - to: []    # Allow all egress
```

## Memory Management

### Memory Allocation Strategies

```yaml
# Configure memory allocation
env:
- name: QDRANT__STORAGE__PERFORMANCE__MAX_SEARCH_THREADS
  value: "8"
- name: MEMORY_LIMIT_BYTES
  valueFrom:
    resourceFieldRef:
      resource: limits.memory
      divisor: "1"
# Reserve memory for OS and other processes  
- name: QDRANT_MEMORY_LIMIT
  value: "$(expr $MEMORY_LIMIT_BYTES - 2147483648)"  # Reserve 2GB
```

### Garbage Collection Tuning

```yaml
# If using JVM-based components
env:
- name: JVM_OPTS
  value: "-Xmx8g -Xms8g -XX:+UseG1GC -XX:MaxGCPauseMillis=200 -XX:+ParallelRefProcEnabled"
```

### Memory Monitoring

```yaml
# Memory monitoring and alerting
- alert: QdrantHighMemoryUsage
  expr: container_memory_usage_bytes{pod=~"qdrant-.*"} / container_spec_memory_limit_bytes > 0.8
  for: 5m
  labels:
    severity: warning
  annotations:
    summary: "Qdrant pod {{ $labels.pod }} is using {{ $value | humanizePercentage }} of memory"
```

## CPU Optimization

### CPU Governor Settings

```yaml
# Init container to set CPU governor
initContainers:
- name: cpu-governor-setter
  image: busybox:1.35
  command:
  - sh
  - -c
  - |
    echo performance | tee /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor
  securityContext:
    privileged: true
```

### NUMA Awareness

```yaml
# NUMA-aware scheduling
spec:
  template:
    spec:
      nodeSelector:
        kubernetes.io/arch: amd64
      topologySpreadConstraints:
      - maxSkew: 1
        topologyKey: topology.kubernetes.io/zone
        whenUnsatisfiable: DoNotSchedule
        labelSelector:
          matchLabels:
            app: oriane-vectordb
```

## Monitoring and Metrics

### Performance Metrics Collection

```yaml
# Custom metrics for scaling decisions
apiVersion: v1
kind: ServiceMonitor
metadata:
  name: qdrant-performance-monitor
spec:
  selector:
    matchLabels:
      app: oriane-vectordb
  endpoints:
  - port: metrics
    interval: 15s
    path: /metrics
    honorLabels: true
    metricRelabelings:
    # Relabel metrics for better organization
    - sourceLabels: [__name__]
      regex: 'qdrant_(.*)'
      targetLabel: __name__
      replacement: 'qdrant_${1}'
```

### Key Performance Indicators

```yaml
# Grafana dashboard queries
# Throughput
rate(qdrant_rest_responses_total[5m])

# Latency  
histogram_quantile(0.95, rate(qdrant_rest_response_duration_seconds_bucket[5m]))

# Error Rate
rate(qdrant_rest_responses_total{status!~"2.."}[5m]) / rate(qdrant_rest_responses_total[5m])

# Resource Utilization
rate(container_cpu_usage_seconds_total{pod=~"qdrant-.*"}[5m])
container_memory_usage_bytes{pod=~"qdrant-.*"} / container_spec_memory_limit_bytes
```

### Alerting Rules

```yaml
groups:
- name: qdrant-performance
  rules:
  - alert: QdrantHighLatency
    expr: histogram_quantile(0.95, rate(qdrant_rest_response_duration_seconds_bucket[5m])) > 0.1
    for: 2m
    labels:
      severity: warning
    annotations:
      summary: "Qdrant P95 latency is {{ $value }}s"
      
  - alert: QdrantLowThroughput  
    expr: rate(qdrant_rest_responses_total[5m]) < 100
    for: 5m
    labels:
      severity: warning
    annotations:
      summary: "Qdrant throughput is {{ $value }} ops/sec"
```

## Capacity Planning

### Resource Estimation

#### Memory Requirements

```bash
# Calculate memory needed for vectors
vectors_count = 10000000
vector_dimension = 1536  
payload_size_bytes = 100

# Vector data: vectors * dimension * 4 bytes (float32)
vector_memory = vectors_count * vector_dimension * 4

# Payload data: vectors * average payload size  
payload_memory = vectors_count * payload_size_bytes

# Index overhead (approximately 20% of vector data)
index_memory = vector_memory * 0.2

# Total memory needed
total_memory = vector_memory + payload_memory + index_memory
memory_with_buffer = total_memory * 1.5  # 50% buffer

print(f"Estimated memory needed: {memory_with_buffer / (1024**3):.1f} GB")
```

#### Storage Requirements

```bash
# Storage calculation
vector_storage = vectors_count * vector_dimension * 4  # Vector data
payload_storage = vectors_count * payload_size_bytes   # Payload data
index_storage = vector_storage * 0.3                   # Index files
wal_storage = vector_storage * 0.1                     # WAL files
snapshot_storage = (vector_storage + payload_storage) * 0.5  # Snapshots

total_storage = (vector_storage + payload_storage + index_storage + 
                wal_storage + snapshot_storage) * 1.2  # 20% buffer

print(f"Estimated storage needed: {total_storage / (1024**3):.1f} GB")
```

### Growth Planning

```yaml
# Plan for data growth
apiVersion: v1
kind: ConfigMap
metadata:
  name: capacity-planning
data:
  # Growth projections
  monthly_vector_growth: "1000000"
  yearly_vector_growth: "12000000"
  # Resource scaling thresholds
  scale_up_cpu_threshold: "70"
  scale_up_memory_threshold: "80"
  scale_up_storage_threshold: "85"
```

## Performance Testing

### Load Testing Framework

```bash
# Run comprehensive performance tests
cd k8s/scripts

# Benchmark different vector sizes
python3 loadtest.py --config configs/benchmark-small-vectors.json
python3 loadtest.py --config configs/benchmark-medium-vectors.json  
python3 loadtest.py --config configs/benchmark-large-vectors.json

# Mixed workload testing
python3 loadtest.py --config configs/benchmark-mixed-workload.json

# Run automated performance regression tests
python3 performance-regression.py --test --config configs/benchmark-medium-vectors.json
```

### Continuous Performance Monitoring

```yaml
# CronJob for regular performance testing
apiVersion: batch/v1
kind: CronJob
metadata:
  name: qdrant-performance-test
spec:
  schedule: "0 2 * * *"  # Daily at 2 AM
  jobTemplate:
    spec:
      template:
        spec:
          containers:
          - name: performance-test
            image: python:3.9-slim
            command:
            - /bin/bash
            - -c
            - |
              cd /scripts
              python3 performance-regression.py --test --config configs/benchmark-medium-vectors.json
              if [ $? -ne 0 ]; then
                echo "Performance regression detected!"
                # Send alert to monitoring system
              fi
            volumeMounts:
            - name: scripts
              mountPath: /scripts
          volumes:
          - name: scripts
            configMap:
              name: performance-test-scripts
          restartPolicy: OnFailure
```

### Performance Baselines

```json
{
  "performance_baselines": {
    "small_vectors_128d": {
      "throughput_ops_per_second": 8000,
      "p95_latency_ms": 5,
      "p99_latency_ms": 12,
      "memory_usage_gb": 2.1
    },
    "medium_vectors_512d": {
      "throughput_ops_per_second": 5000,
      "p95_latency_ms": 10,
      "p99_latency_ms": 25,
      "memory_usage_gb": 4.2
    },
    "large_vectors_1536d": {
      "throughput_ops_per_second": 1500,
      "p95_latency_ms": 20,
      "p99_latency_ms": 45,
      "memory_usage_gb": 8.5
    }
  }
}
```

## Best Practices Summary

### Scaling Strategy

1. **Start with vertical scaling** for immediate performance gains
2. **Use horizontal scaling** for handling increased load
3. **Implement auto-scaling** for dynamic workloads
4. **Monitor continuously** and adjust based on metrics
5. **Test at scale** before production deployment

### Performance Optimization

1. **Optimize for your workload** - read-heavy vs write-heavy
2. **Use appropriate vector dimensions** and index parameters
3. **Implement proper caching** and connection pooling
4. **Monitor resource utilization** and bottlenecks
5. **Regular performance testing** and regression detection

### Resource Management

1. **Right-size resources** based on actual usage
2. **Use quality-of-service classes** appropriately
3. **Implement resource quotas** and limits
4. **Plan for growth** and capacity expansion
5. **Optimize storage performance** with appropriate storage classes

## Contributors

Alex Colls

---

This scaling guide provides comprehensive strategies for optimizing Qdrant performance on Kubernetes. Regular monitoring, testing, and adjustment based on your specific workload patterns are key to achieving optimal performance.
