# Collection Management Jobs

This directory contains Kubernetes Jobs and CronJobs for managing Qdrant collections in the Oriane VectorDB system.

## Components

### 1. Init Collections Job (`init-collections-job.yaml`)

**Purpose**: Initialize Qdrant collections with proper indexes during system setup.

**Features**:
- Creates `watched_frames` collection with appropriate vector size and distance metric
- Creates `user_images` collection with appropriate vector size and distance metric
- Applies payload indexes for optimized querying
- Idempotent operation - safe to run multiple times
- Automatic retry logic with backoff
- Waits for Qdrant service to be ready before proceeding

**Usage**:
```bash
# Apply the job manually
kubectl apply -f init-collections-job.yaml

# Check job status
kubectl get jobs -n oriane-system

# View logs
kubectl logs job/init-collections -n oriane-system
```

### 2. Collections Optimization CronJob (`collections-optimization-cronjob.yaml`)

**Purpose**: Perform periodic optimization of Qdrant collections for better performance.

**Features**:
- Runs daily at 2:00 AM
- Optimizes all existing collections
- Compacts segments to reduce storage usage
- Updates collection configuration for better performance
- Configurable optimization thresholds
- Automatic cleanup of old job history

**Schedule**: Daily at 2:00 AM (`0 2 * * *`)

**Configuration Environment Variables**:
- `OPTIMIZATION_THRESHOLD`: Threshold for deleted records before optimization (default: 0.1)
- `MAX_OPTIMIZATION_THREADS`: Maximum threads for optimization (default: 2)

**Usage**:
```bash
# Apply the cronjob
kubectl apply -f collections-optimization-cronjob.yaml

# Check cronjob status
kubectl get cronjobs -n oriane-system

# View recent job runs
kubectl get jobs -n oriane-system | grep optimization

# Trigger manual run
kubectl create job --from=cronjob/qdrant-collections-optimization manual-optimization -n oriane-system
```

## Configuration

### Collections Configuration

The collections are configured through ConfigMaps:

- **Collection Configs** (`collection-configs`): Contains JSON configuration files for each collection
- **Scripts** (`collections-scripts`): Contains the Python scripts for collection creation
- **Optimization Scripts** (`collections-optimization-scripts`): Contains optimization logic

### Environment Variables

Both jobs use these environment variables:

- `QDRANT_URL`: URL of the Qdrant service (default: `http://qdrant.oriane-system.svc.cluster.local:6333`)
- `QDRANT_KEY`: API key for Qdrant authentication (optional, from secret)
- `QDRANT_API_KEY`: Fallback API key (optional, for backward compatibility)

### Secrets

The jobs can optionally use API keys stored in the `qdrant-secrets` secret:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: qdrant-secrets
  namespace: oriane-system
data:
  qdrant-api-key: <base64-encoded-api-key>
```

## Collection Schemas

### watched_frames Collection

```json
{
  "collection_name": "watched_frames",
  "vector_params": {
    "size": 512,
    "distance": "Cosine"
  },
  "payload_indexes": [
    {"field_name": "id", "field_schema": "keyword"},
    {"field_name": "platform", "field_schema": "keyword"},
    {"field_name": "video_code", "field_schema": "keyword"},
    {"field_name": "created_at", "field_schema": "datetime"}
  ]
}
```

### user_images Collection

```json
{
  "collection_name": "user_images",
  "vector_params": {
    "size": 512,
    "distance": "Cosine"
  },
  "payload_indexes": [
    {"field_name": "id", "field_schema": "keyword"},
    {"field_name": "user_id", "field_schema": "keyword"},
    {"field_name": "image_id", "field_schema": "keyword"},
    {"field_name": "created_at", "field_schema": "datetime"}
  ]
}
```

## Monitoring

### Job Monitoring

Monitor the jobs using standard Kubernetes commands:

```bash
# Check init job status
kubectl describe job init-collections -n oriane-system

# Check cronjob status and schedule
kubectl describe cronjob qdrant-collections-optimization -n oriane-system

# View logs from recent optimization runs
kubectl logs -l component=optimization-cronjob -n oriane-system --tail=100
```

### Health Checks

Both jobs include health checks:
- Wait for Qdrant service availability before proceeding
- Verify connection to Qdrant before performing operations
- Detailed logging for troubleshooting

## Security

### Permissions

Jobs run with appropriate service accounts and security contexts:
- Use `qdrant-sa` service account
- Run as root initially for package installation, then switch to appropriate user
- Read-only access to configuration data
- Secret access for API keys (optional)

### Network Policies

The jobs communicate with Qdrant using internal Kubernetes service DNS:
- Service: `qdrant.oriane-system.svc.cluster.local:6333`
- No external network access required
- Secured by Kubernetes network policies

## Troubleshooting

### Common Issues

1. **Job fails to connect to Qdrant**:
   - Check if Qdrant StatefulSet is running: `kubectl get pods -n oriane-system`
   - Verify service is accessible: `kubectl get svc -n oriane-system`

2. **Collection creation fails**:
   - Check collection configuration syntax in ConfigMaps
   - Verify payload index schema types are valid

3. **Optimization job fails**:
   - Check if collections exist: Connect to Qdrant and list collections
   - Verify optimization parameters are within acceptable ranges

### Debug Commands

```bash
# Get detailed job status
kubectl describe job <job-name> -n oriane-system

# Check job logs
kubectl logs job/<job-name> -n oriane-system

# Exec into job pod (if still running)
kubectl exec -it <pod-name> -n oriane-system -- /bin/bash

# Check ConfigMap contents
kubectl describe configmap collections-scripts -n oriane-system
```

## Maintenance

### Regular Tasks

1. **Monitor job success rates**: Check for failed job runs in logs
2. **Review optimization effectiveness**: Monitor collection performance metrics
3. **Update collection configurations**: Modify ConfigMaps as needed
4. **Clean up old job history**: Jobs automatically clean up based on TTL settings

### Scaling Considerations

- **Resource limits**: Adjust CPU/memory limits based on collection sizes
- **Optimization frequency**: Modify cron schedule based on data ingestion patterns
- **Concurrent jobs**: Ensure jobs don't run concurrently to avoid conflicts
