# Qdrant Monitoring Stack Deployment Guide

This guide provides step-by-step instructions for deploying the complete monitoring stack for the Qdrant Vector Database.

## Prerequisites

Before deploying the monitoring stack, ensure the following components are installed in your Kubernetes cluster:

### Required Components
- **Prometheus Operator**: For managing Prometheus instances and ServiceMonitors
- **Grafana**: For visualizing metrics and dashboards
- **Alertmanager**: For handling alerts (optional but recommended)

### Installation Commands
```bash
# Install Prometheus Operator using Helm
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

# Install kube-prometheus-stack (includes Prometheus, Grafana, and Alertmanager)
helm install prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --create-namespace \
  --set prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues=false \
  --set prometheus.prometheusSpec.ruleSelector.matchLabels.monitoring=prometheus
```

## Deployment Steps

### 1. Deploy Qdrant with Monitoring Configuration

First, ensure the Qdrant deployment includes the updated configuration with metrics enabled:

```bash
# Apply the base configuration (includes monitoring resources)
kubectl apply -k k8s/base/

# Or for specific environments
kubectl apply -k k8s/overlays/dev/
kubectl apply -k k8s/overlays/prod/
```

### 2. Verify Qdrant Metrics Endpoint

Check that Qdrant is exposing metrics correctly:

```bash
# Port-forward to access metrics endpoint
kubectl port-forward svc/qdrant-service 9090:9090 -n oriane-system

# In another terminal, check metrics
curl http://localhost:9090/metrics

# You should see metrics like:
# qdrant_collections_total
# qdrant_rest_responses_total
# process_cpu_seconds_total
# process_resident_memory_bytes
```

### 3. Deploy Monitoring Resources

Apply the monitoring stack:

```bash
# Deploy ServiceMonitor and PrometheusRule
kubectl apply -k k8s/monitoring/

# Verify deployment
kubectl get servicemonitor -n oriane-system
kubectl get prometheusrule -n oriane-system
```

### 4. Configure Prometheus Target Discovery

Ensure Prometheus can discover the Qdrant metrics:

```bash
# Check Prometheus targets
kubectl port-forward svc/prometheus-operated 9090:9090 -n monitoring

# Visit http://localhost:9090/targets
# Look for "qdrant-metrics" targets - they should be "UP"
```

### 5. Import Grafana Dashboard

Import the Qdrant dashboard into Grafana:

```bash
# Get Grafana admin password
kubectl get secret prometheus-grafana -n monitoring -o jsonpath="{.data.admin-password}" | base64 --decode

# Port-forward to Grafana
kubectl port-forward svc/prometheus-grafana 3000:80 -n monitoring

# Access Grafana at http://localhost:3000
# Username: admin
# Password: [from above command]
```

In Grafana UI:
1. Go to **Dashboards** → **Import**
2. Copy the content of `k8s/monitoring/grafana-dashboard.json`
3. Paste the JSON and click **Load**
4. Configure the Prometheus datasource if needed
5. Click **Import**

### 6. Configure Alerting (Optional)

If you want to receive alert notifications:

```bash
# Configure Alertmanager
kubectl edit secret alertmanager-prometheus-kube-prometheus-alertmanager -n monitoring

# Add your notification configuration (Slack, email, etc.)
```

Example Alertmanager configuration:
```yaml
global:
  smtp_smarthost: 'smtp.gmail.com:587'
  smtp_from: 'alerts@yourcompany.com'

route:
  group_by: ['alertname']
  group_wait: 10s
  group_interval: 10s
  repeat_interval: 1h
  receiver: 'web.hook'

receivers:
- name: 'web.hook'
  email_configs:
  - to: 'admin@yourcompany.com'
    subject: "Qdrant Alert: {{ range .Alerts }}{{ .Annotations.summary }}{{ end }}"
    body: |
      {{ range .Alerts }}
      Alert: {{ .Annotations.summary }}
      Description: {{ .Annotations.description }}
      {{ end }}
```

## Verification and Testing

### 1. Check ServiceMonitor Status
```bash
kubectl describe servicemonitor qdrant-servicemonitor -n oriane-system
```

### 2. Verify Prometheus is Scraping
```bash
# Query Prometheus for Qdrant metrics
kubectl port-forward svc/prometheus-operated 9090:9090 -n monitoring

# Visit http://localhost:9090/graph
# Try queries like:
# - up{job="qdrant-metrics"}
# - qdrant_collections_total
# - rate(qdrant_rest_responses_total[5m])
```

### 3. Test Alerts
```bash
# Simulate high CPU usage (example)
kubectl exec -it qdrant-0 -n oriane-system -- /bin/sh -c "yes > /dev/null &"

# Check if alerts fire in Prometheus
# Visit http://localhost:9090/alerts
```

### 4. Validate Dashboard
```bash
# Access Grafana dashboard
kubectl port-forward svc/prometheus-grafana 3000:80 -n monitoring

# Visit http://localhost:3000
# Go to the "Qdrant Vector Database - Oriane System" dashboard
# Verify all panels show data
```

## Troubleshooting

### Metrics Not Appearing
1. **Check Qdrant pods are running**:
   ```bash
   kubectl get pods -n oriane-system -l app=oriane-vectordb
   ```

2. **Verify metrics endpoint**:
   ```bash
   kubectl port-forward qdrant-0 9090:9090 -n oriane-system
   curl http://localhost:9090/metrics
   ```

3. **Check ServiceMonitor selector**:
   ```bash
   kubectl get svc -n oriane-system -l app=oriane-vectordb --show-labels
   ```

### Prometheus Not Scraping
1. **Check Prometheus configuration**:
   ```bash
   kubectl port-forward svc/prometheus-operated 9090:9090 -n monitoring
   # Visit http://localhost:9090/config
   ```

2. **Verify ServiceMonitor is selected**:
   ```bash
   kubectl get prometheus -n monitoring -o yaml | grep -A5 serviceMonitorSelector
   ```

3. **Check Prometheus logs**:
   ```bash
   kubectl logs -n monitoring prometheus-prometheus-kube-prometheus-prometheus-0
   ```

### Alerts Not Firing
1. **Check PrometheusRule is loaded**:
   ```bash
   kubectl port-forward svc/prometheus-operated 9090:9090 -n monitoring
   # Visit http://localhost:9090/rules
   ```

2. **Verify alert expressions**:
   ```bash
   # Test alert queries in Prometheus
   # Visit http://localhost:9090/graph
   ```

3. **Check Alertmanager**:
   ```bash
   kubectl port-forward svc/prometheus-kube-prometheus-alertmanager 9093:9093 -n monitoring
   # Visit http://localhost:9093
   ```

### Dashboard Issues
1. **Check Grafana datasource**:
   - Go to Grafana → Configuration → Data sources
   - Verify Prometheus URL is correct

2. **Validate queries**:
   - Use Grafana's query editor to test individual queries
   - Check Prometheus for metric names

3. **Check time range**:
   - Ensure the dashboard time range includes data

## Maintenance

### Regular Tasks
- Monitor storage usage for Prometheus data retention
- Update alert thresholds based on actual usage patterns
- Review and update dashboard based on operational needs
- Test alert notifications periodically

### Scaling Considerations
- Adjust Prometheus retention based on cluster size
- Consider using Prometheus federation for multi-cluster setups
- Scale Grafana horizontally if needed for multiple users

### Security
- Configure RBAC for Prometheus and Grafana access
- Use TLS for metrics endpoints in production
- Regular security updates for monitoring components

## Resources

- [Prometheus Operator Documentation](https://prometheus-operator.dev/)
- [Grafana Documentation](https://grafana.com/docs/)
- [Qdrant Metrics Documentation](https://qdrant.tech/documentation/telemetry/)
- [Kubernetes Monitoring Best Practices](https://kubernetes.io/docs/concepts/cluster-administration/monitoring/)
