# Qdrant Monitoring Stack

This directory contains the monitoring configuration for the Qdrant Vector Database deployment in the Oriane system.

## Components

### ServiceMonitor (`servicemonitor.yaml`)
- **Purpose**: Configures Prometheus to scrape metrics from Qdrant instances
- **Metrics Endpoint**: Port 9090, path `/metrics`
- **Scrape Interval**: 30 seconds
- **Features**:
  - Metric relabeling for better organization
  - Filters for relevant Qdrant metrics
  - Namespace-scoped to `oriane-system`

### Grafana Dashboard (`grafana-dashboard.json`)
- **Purpose**: Comprehensive visualization of Qdrant performance and health
- **Sections**:
  - **Overview**: Instance status and collection count
  - **Query Performance**: Request rates, latency percentiles (REST and gRPC)
  - **Resource Utilization**: CPU, memory, and storage usage
  - **Collection Statistics**: Vector counts and disk usage per collection
- **Refresh Rate**: 30 seconds
- **Time Range**: Last 1 hour by default

### Prometheus Alerts (`alerts.yaml`)
- **Purpose**: Proactive monitoring with alerting on critical conditions
- **Alert Groups**:
  - **Availability**: Instance down, cluster degradation
  - **Performance**: High latency, error rates
  - **Resources**: CPU, memory, storage thresholds
  - **Collections**: Vector count drops, missing collections
  - **Connectivity**: Metrics endpoint issues, restarts

## Metrics Exposed

### Qdrant Native Metrics
- `qdrant_collections_total`: Number of collections
- `qdrant_collection_vectors_count`: Vector count per collection
- `qdrant_collection_disk_usage`: Disk usage per collection
- `qdrant_rest_responses_total`: HTTP request counts
- `qdrant_rest_responses_duration_seconds`: HTTP request latency
- `qdrant_grpc_responses_total`: gRPC request counts
- `qdrant_app_info`: Application information

### System Metrics
- `process_cpu_seconds_total`: CPU usage
- `process_resident_memory_bytes`: Memory usage
- `process_start_time_seconds`: Process start time
- `up`: Service availability

## Alert Thresholds

### Critical Alerts
- Instance down for > 1 minute
- Cluster majority down for > 5 minutes
- Query latency > 5 seconds
- Error rate > 15%
- CPU usage > 95%
- Memory usage > 95%
- Storage usage > 90%

### Warning Alerts
- Cluster degraded (< 3 instances) for > 2 minutes
- Query latency > 1 second for > 5 minutes
- Error rate > 5% for > 3 minutes
- CPU usage > 80% for > 5 minutes
- Memory usage > 85% for > 5 minutes
- Storage usage > 80% for > 5 minutes
- No collections for > 10 minutes
- Vector count drop > 1000 in 1 hour

## Deployment

### Prerequisites
- Prometheus Operator installed in the cluster
- Grafana with Prometheus datasource configured
- ServiceMonitor CRD available

### Apply Monitoring Configuration
```bash
# Apply ServiceMonitor for metrics collection
kubectl apply -f k8s/monitoring/servicemonitor.yaml

# Apply PrometheusRule for alerts
kubectl apply -f k8s/monitoring/alerts.yaml

# Import Grafana dashboard (manual step in Grafana UI)
# Use the JSON content from grafana-dashboard.json
```

### Verify Monitoring
```bash
# Check ServiceMonitor status
kubectl get servicemonitor -n oriane-system qdrant-servicemonitor

# Check if Prometheus is scraping targets
kubectl port-forward svc/prometheus-operated 9090:9090 -n monitoring
# Visit http://localhost:9090/targets

# Check PrometheusRule status
kubectl get prometheusrule -n oriane-system qdrant-alerts

# Verify metrics endpoint
kubectl port-forward svc/qdrant-service 9090:9090 -n oriane-system
# Visit http://localhost:9090/metrics
```

## Troubleshooting

### Metrics Not Available
1. Check if Qdrant pods are running and ready
2. Verify metrics port (9090) is accessible
3. Check ServiceMonitor selector matches service labels
4. Verify Prometheus operator is watching the namespace

### Alerts Not Firing
1. Check PrometheusRule is loaded by Prometheus
2. Verify alert expressions match actual metric names
3. Check alert evaluation intervals
4. Ensure Alertmanager is configured for notifications

### Dashboard Issues
1. Verify Prometheus datasource is configured in Grafana
2. Check if metrics are available in Prometheus
3. Validate dashboard JSON syntax
4. Ensure proper time range is selected

## Configuration

### Environment Variables
The following environment variables are set in the ConfigMap to enable metrics:
- `ENABLE_PROMETHEUS_METRICS=true`
- `METRICS_PORT=9090`

### Qdrant Configuration
The `config.yaml` includes:
```yaml
metrics:
  enable: true
  port: 9090
  path: "/metrics"
```

### Service Annotations
The Qdrant service includes Prometheus discovery annotations:
```yaml
annotations:
  prometheus.io/scrape: "true"
  prometheus.io/port: "9090"
  prometheus.io/path: "/metrics"
```

## Security Considerations

- Metrics endpoint is only accessible within the cluster
- ServiceMonitor is namespace-scoped to `oriane-system`
- No authentication required for metrics (internal cluster communication)
- Consider network policies if additional security is needed

## Performance Impact

- Metrics collection adds minimal overhead (< 1% CPU)
- Scrape interval of 30 seconds balances accuracy with resource usage
- Metric retention follows Prometheus configuration
- Dashboard refresh rate can be adjusted based on needs
