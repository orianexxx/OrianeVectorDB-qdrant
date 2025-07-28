# OrianeVectorDB Local Development Scripts

This directory contains automation scripts for deploying and testing OrianeVectorDB with Kind (Kubernetes in Docker) for local development.

## Scripts Overview

### 1. `setup-kind.sh` - Kind Cluster Setup
Creates and configures a local Kubernetes cluster using Kind.

**Features:**
- Creates a 3-node Kind cluster (1 control-plane + 3 workers)
- Installs NGINX ingress controller
- Deploys metrics-server for resource monitoring
- Sets up necessary namespaces
- Configures port mappings for local access

**Usage:**
```bash
./k8s/scripts/setup-kind.sh
```

**Prerequisites:**
- Docker running
- Kind installed
- kubectl installed

### 2. `deploy-local.sh` - Local Deployment
Deploys OrianeVectorDB to the local Kind cluster using the development overlay.

**Features:**
- Applies development overlay configuration
- Waits for pods to be ready
- Sets up port forwarding for API access
- Tests basic connectivity
- Provides deployment status and access information

**Usage:**
```bash
./k8s/scripts/deploy-local.sh
```

**Prerequisites:**
- Kind cluster running (use `setup-kind.sh` first)
- Development overlay configured

### 3. `test-qdrant.sh` - Testing Suite
Comprehensive testing suite for the deployed OrianeVectorDB instance.

**Features:**
- Health checks and connectivity tests
- Creates test collections
- Inserts test vectors
- Tests search functionality
- Tests filtering capabilities
- Performance benchmarking
- Resource usage monitoring
- Automatic cleanup

**Usage:**
```bash
./k8s/scripts/test-qdrant.sh
```

**Prerequisites:**
- OrianeVectorDB deployed and accessible
- curl installed (jq recommended for better output)

## Quick Start Guide

1. **Setup the cluster:**
   ```bash
   ./k8s/scripts/setup-kind.sh
   ```

2. **Deploy OrianeVectorDB:**
   ```bash
   ./k8s/scripts/deploy-local.sh
   ```

3. **Run tests:**
   ```bash
   ./k8s/scripts/test-qdrant.sh
   ```

## Configuration

The scripts use configuration from `.env.k8s` file when available. Key configuration variables:

- `CLUSTER_NAME`: Name of the Kind cluster (default: "oriane-vectordb-cluster")
- `NAMESPACE`: Kubernetes namespace for deployment (default: "oriane-dev")
- `QDRANT_VECTOR_SIZE`: Vector dimension size (default: 1536)
- `QDRANT_PORT`: HTTP API port (default: 6333)
- `QDRANT_GRPC_PORT`: gRPC API port (default: 6334)

## Access Information

After successful deployment, OrianeVectorDB will be accessible at:

- **HTTP API**: http://localhost:6333
- **gRPC API**: localhost:6334
- **Web UI**: http://localhost:6333/dashboard
- **Alternative service**: http://localhost:16333

## Common Commands

### Cluster Management
```bash
# List Kind clusters
kind get clusters

# Delete cluster
kind delete cluster --name oriane-vectordb-cluster

# Check cluster status
kubectl cluster-info --context kind-oriane-vectordb-cluster
```

### Pod Management
```bash
# View pods
kubectl get pods -n oriane-dev

# View logs
kubectl logs -f -n oriane-dev -l app=qdrant

# Describe pod
kubectl describe pod -n oriane-dev <pod-name>
```

### Port Forwarding Management
```bash
# List port forwarding processes
ps aux | grep "kubectl.*port-forward"

# Kill all port forwarding
pkill -f "kubectl.*port-forward"

# Manual port forwarding
kubectl port-forward -n oriane-dev pod/<pod-name> 6333:6333
```

## Troubleshooting

### Common Issues

1. **Cluster creation fails:**
   - Ensure Docker is running
   - Check available disk space
   - Verify Kind and kubectl installation

2. **Deployment fails:**
   - Check if cluster is running: `kubectl get nodes`
   - Verify overlay configuration exists
   - Check resource availability

3. **Port forwarding issues:**
   - Kill existing port-forward processes
   - Check if ports are already in use: `netstat -tlnp | grep 6333`
   - Restart deployment script

4. **Tests fail:**
   - Ensure OrianeVectorDB is fully started
   - Check connectivity: `curl http://localhost:6333/health`
   - Review pod logs for errors

### Logs and Debugging

- **Setup logs**: Check terminal output during cluster creation
- **Deployment logs**: `kubectl logs -n oriane-dev -l app=qdrant`
- **Port forwarding logs**: Check `/tmp/qdrant-*-port-forward.log`
- **Kind logs**: `kind export logs --name oriane-vectordb-cluster`

## Development Workflow

1. **Initial setup:**
   ```bash
   ./k8s/scripts/setup-kind.sh
   ./k8s/scripts/deploy-local.sh
   ```

2. **Development cycle:**
   - Make changes to configuration or code
   - Redeploy: `./k8s/scripts/deploy-local.sh`
   - Test: `./k8s/scripts/test-qdrant.sh`

3. **Cleanup:**
   ```bash
   kind delete cluster --name oriane-vectordb-cluster
   ```

## Performance Considerations

- **Resource allocation**: Adjust CPU/memory limits in development overlay
- **Storage**: Use appropriate storage class for your environment
- **Network**: Port forwarding adds latency; use services for internal communication
- **Scaling**: Development overlay uses single replica; adjust for load testing

### 4. `migrate-from-docker.py` - Docker to Kubernetes Migration
Migration utility for transitioning Qdrant data from Docker Compose to Kubernetes deployment.

**Features:**
- Exports data from existing Docker-based Qdrant instance
- Imports collections maintaining vector IDs and metadata
- Verifies data integrity during migration
- Supports batch processing for large collections
- Provides detailed logging and error handling
- Configurable via JSON configuration file

**Usage:**
```bash
# Basic migration with command line arguments
python3 ./k8s/scripts/migrate-from-docker.py \
  --source-url http://localhost:6333 \
  --target-url http://localhost:6333

# Migration using configuration file
python3 ./k8s/scripts/migrate-from-docker.py \
  --config migration-config.json

# Migrate specific collections only
python3 ./k8s/scripts/migrate-from-docker.py \
  --source-url http://localhost:6333 \
  --target-url http://localhost:6333 \
  --collections user_images user_videos

# Dry run to see what would be migrated
python3 ./k8s/scripts/migrate-from-docker.py \
  --config migration-config.json \
  --dry-run
```

**Prerequisites:**
- Python 3.7+
- Required packages: `qdrant-client`, `requests`, `python-dotenv`
- Access to both source and target Qdrant instances
- Sufficient disk space for temporary data storage

**Configuration File Example:**
```json
{
    "source_url": "http://localhost:6333",
    "target_url": "http://localhost:6333",
    "collections": ["user_images", "user_videos"],
    "batch_size": 100
}
```

### 5. `backup-qdrant.sh` - Automated Backup Solution
Comprehensive backup solution for Qdrant running in Kubernetes with S3 integration.

**Features:**
- Creates snapshots of all or specific collections
- Uploads to S3 with timestamp and metadata
- Automated retention policy management
- Point-in-time recovery capabilities
- Monitoring and detailed logging
- Dry-run mode for testing
- Configurable via command line or environment variables

**Usage:**
```bash
# Full backup with default settings
./k8s/scripts/backup-qdrant.sh

# Backup specific collection
./k8s/scripts/backup-qdrant.sh --collection user_images

# List available backups
./k8s/scripts/backup-qdrant.sh --list

# Restore from backup (manual process)
./k8s/scripts/backup-qdrant.sh --restore backup_20231201_120000

# Dry run with verbose output
./k8s/scripts/backup-qdrant.sh --dry-run --verbose

# Custom S3 configuration
./k8s/scripts/backup-qdrant.sh \
  --bucket my-backup-bucket \
  --region us-east-1 \
  --retention 60
```

**Prerequisites:**
- AWS CLI installed and configured
- S3 bucket with appropriate permissions
- Access to Qdrant instance
- Required commands: `curl`, `jq`, `kubectl`, `aws`

**Environment Variables:**
```bash
# AWS Configuration
AWS_ACCESS_KEY_ID=your_access_key
AWS_SECRET_ACCESS_KEY=your_secret_key
AWS_REGION=us-west-2

# S3 Configuration
S3_BUCKET=oriane-qdrant-backups
S3_PREFIX=backups

# Qdrant Configuration
QDRANT_HOST=localhost
QDRANT_PORT=6333

# Backup Configuration
BACKUP_RETENTION_DAYS=30
```

## Migration Workflow

### Docker to Kubernetes Migration Process

1. **Pre-migration setup:**
   ```bash
   # Ensure both source and target are accessible
   curl http://localhost:6333/health  # Docker instance
   kubectl port-forward -n oriane-system svc/qdrant-service 6333:6333  # K8s instance
   ```

2. **Create migration configuration:**
   ```bash
   cp k8s/scripts/migration-config.sample.json migration-config.json
   # Edit configuration as needed
   ```

3. **Perform backup of source (recommended):**
   ```bash
   ./k8s/scripts/backup-qdrant.sh --host source-docker-host --collection all
   ```

4. **Run migration:**
   ```bash
   python3 k8s/scripts/migrate-from-docker.py --config migration-config.json
   ```

5. **Verify migration:**
   ```bash
   ./k8s/scripts/test-qdrant.sh  # Run existing tests
   ```

6. **Setup automated backups:**
   ```bash
   # Add to crontab for automated backups
   0 2 * * * /path/to/backup-qdrant.sh --collection all
   ```

### Backup and Recovery Procedures

**Daily Backup (Automated):**
```bash
# Add to crontab
0 2 * * * cd /path/to/project && ./k8s/scripts/backup-qdrant.sh
```

**Manual Backup:**
```bash
# Full backup
./k8s/scripts/backup-qdrant.sh

# Specific collection
./k8s/scripts/backup-qdrant.sh --collection user_images
```

**Point-in-time Recovery:**
```bash
# List available backups
./k8s/scripts/backup-qdrant.sh --list

# Download and restore specific backup
# (Manual process - see script documentation)
```

## Configuration Files

### Migration Configuration
The migration script supports configuration via JSON file:

- `migration-config.sample.json` - Template configuration file
- Copy and customize for your specific migration needs
- Supports batch size configuration, collection filtering, and more

### Environment Configuration
Both scripts use `.env.k8s` for environment-specific settings:

- Qdrant connection details
- AWS/S3 configuration
- Backup retention policies
- Resource limits and namespaces

## Monitoring and Logging

### Migration Logs
- Detailed logs written to `migration-TIMESTAMP.log`
- Progress tracking with collection and point counts
- Error reporting with specific failure details
- Data integrity verification results

### Backup Logs
- Operation logs written to `/tmp/qdrant-backup-TIMESTAMP.log`
- S3 upload progress and metadata
- Retention policy cleanup results
- Error handling and retry information

## Troubleshooting

### Common Migration Issues

1. **Connection failures:**
   - Verify both source and target Qdrant instances are accessible
   - Check API keys and authentication
   - Ensure network connectivity between environments

2. **Memory issues:**
   - Reduce batch size in configuration
   - Monitor disk space during migration
   - Consider migrating collections individually

3. **Data integrity failures:**
   - Check for corrupted source data
   - Verify vector dimensions match
   - Review payload schema compatibility

### Common Backup Issues

1. **S3 upload failures:**
   - Verify AWS credentials and permissions
   - Check S3 bucket exists and is accessible
   - Monitor disk space for temporary files

2. **Snapshot creation failures:**
   - Ensure Qdrant instance is healthy
   - Check for sufficient disk space on Qdrant server
   - Verify collection exists and is accessible

3. **Retention policy issues:**
   - Verify AWS CLI has delete permissions
   - Check date command compatibility (Linux vs macOS)
   - Monitor backup costs and storage usage

## Contributing

When modifying scripts:
1. Maintain the existing error handling patterns
2. Update this README with any new features
3. Test scripts thoroughly before committing
4. Follow the established coding style and conventions
5. Add appropriate logging for new functionality
6. Update configuration templates as needed

---

For more information about the overall project architecture, see the main project README.md.
