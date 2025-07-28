# Qdrant Migration and Backup Guide

This guide provides comprehensive instructions for migrating Qdrant data from Docker Compose to Kubernetes and setting up automated backup procedures.

## Overview

The migration toolkit consists of two main components:

1. **Migration Script** (`migrate-from-docker.py`) - Handles data migration from Docker to Kubernetes
2. **Backup Script** (`backup-qdrant.sh`) - Provides automated backup and recovery capabilities

## Prerequisites

### System Requirements

- **Python 3.7+** for migration script
- **Bash 4.0+** for backup script
- **kubectl** configured for target Kubernetes cluster
- **AWS CLI** configured for S3 backup operations
- **curl**, **jq** for API operations

### Python Dependencies

Install required Python packages:

```bash
pip install -r k8s/scripts/requirements.txt
```

### AWS Configuration

Set up AWS credentials for S3 backup operations:

```bash
export AWS_ACCESS_KEY_ID="your-access-key"
export AWS_SECRET_ACCESS_KEY="your-secret-key"
export AWS_REGION="us-west-2"
```

Or configure using AWS CLI:

```bash
aws configure
```

## Migration Process

### Step 1: Pre-Migration Assessment

1. **Inventory Source Collections:**
   ```bash
   curl -s http://source-host:6333/collections | jq '.result.collections'
   ```

2. **Check Available Disk Space:**
   ```bash
   df -h /tmp  # Ensure sufficient space for temporary data
   ```

3. **Verify Target Accessibility:**
   ```bash
   curl -s http://target-host:6333/health
   ```

### Step 2: Create Migration Configuration

Copy and customize the sample configuration:

```bash
cp k8s/scripts/migration-config.sample.json my-migration-config.json
```

Example configuration:

```json
{
    "source_url": "http://docker-host:6333",
    "target_url": "http://localhost:6333",
    "source_api_key": null,
    "target_api_key": null,
    "collections": ["user_images", "user_videos", "watched_frames"],
    "batch_size": 100,
    "migration_settings": {
        "verify_data_integrity": true,
        "maintain_vector_ids": true,
        "include_payload": true,
        "skip_existing_collections": false
    }
}
```

### Step 3: Pre-Migration Backup (Recommended)

Create a backup of your source data before migration:

```bash
# Backup all collections from Docker instance
./k8s/scripts/backup-qdrant.sh \
  --host docker-host \
  --port 6333 \
  --bucket my-backup-bucket \
  --prefix pre-migration
```

### Step 4: Perform Migration

#### Dry Run (Recommended)

First, perform a dry run to validate the migration plan:

```bash
python3 k8s/scripts/migrate-from-docker.py \
  --config my-migration-config.json \
  --dry-run
```

#### Execute Migration

Run the actual migration:

```bash
python3 k8s/scripts/migrate-from-docker.py \
  --config my-migration-config.json
```

#### Migration with Specific Collections

To migrate only specific collections:

```bash
python3 k8s/scripts/migrate-from-docker.py \
  --source-url http://docker-host:6333 \
  --target-url http://localhost:6333 \
  --collections user_images user_videos
```

### Step 5: Post-Migration Verification

1. **Verify Collection Count:**
   ```bash
   curl -s http://localhost:6333/collections | jq '.result.collections | length'
   ```

2. **Check Vector Counts:**
   ```bash
   for collection in user_images user_videos watched_frames; do
     echo "Collection: $collection"
     curl -s "http://localhost:6333/collections/$collection" | jq '.result.points_count'
   done
   ```

3. **Run Comprehensive Tests:**
   ```bash
   ./k8s/scripts/test-qdrant.sh
   ```

## Backup and Recovery

### Automated Backup Setup

#### Daily Backup via Cron

Add to your crontab for automated daily backups:

```bash
# Edit crontab
crontab -e

# Add this line for daily backup at 2 AM
0 2 * * * cd /path/to/project && ./k8s/scripts/backup-qdrant.sh
```

#### Weekly Full Backup

For weekly comprehensive backups:

```bash
# Add to crontab for Sunday backups with extended retention
0 1 * * 0 cd /path/to/project && ./k8s/scripts/backup-qdrant.sh --retention 90
```

### Manual Backup Operations

#### Full Backup

Backup all collections:

```bash
./k8s/scripts/backup-qdrant.sh
```

#### Collection-Specific Backup

Backup specific collection:

```bash
./k8s/scripts/backup-qdrant.sh --collection user_images
```

#### Custom S3 Configuration

Backup with custom S3 settings:

```bash
./k8s/scripts/backup-qdrant.sh \
  --bucket my-custom-bucket \
  --region eu-west-1 \
  --prefix backups/production \
  --retention 60
```

### Backup Management

#### List Available Backups

```bash
./k8s/scripts/backup-qdrant.sh --list
```

#### Backup Verification

```bash
# Dry run to see what would be backed up
./k8s/scripts/backup-qdrant.sh --dry-run --verbose

# Check S3 bucket contents
aws s3 ls s3://your-backup-bucket/backups/ --recursive --human-readable
```

### Recovery Procedures

#### Point-in-Time Recovery

1. **List Available Backups:**
   ```bash
   ./k8s/scripts/backup-qdrant.sh --list
   ```

2. **Download Specific Backup:**
   ```bash
   aws s3 cp s3://bucket/backups/collection/timestamp/snapshot.snapshot ./recovery/
   ```

3. **Restore Using Qdrant API:**
   ```bash
   # Upload snapshot to Qdrant for restoration
   curl -X PUT "http://localhost:6333/collections/collection_name/snapshots/upload" \
     -H "Content-Type: application/octet-stream" \
     --data-binary @recovery/snapshot.snapshot
   ```

## Configuration Options

### Migration Configuration Reference

| Parameter | Type | Description | Default |
|-----------|------|-------------|---------|
| `source_url` | string | Source Qdrant URL | Required |
| `target_url` | string | Target Qdrant URL | Required |
| `source_api_key` | string | Source API key | null |
| `target_api_key` | string | Target API key | null |
| `collections` | array | Collections to migrate | All |
| `batch_size` | integer | Points per batch | 100 |

### Backup Configuration Reference

| Parameter | Type | Description | Default |
|-----------|------|-------------|---------|
| `--bucket` | string | S3 bucket name | oriane-qdrant-backups |
| `--region` | string | AWS region | us-west-2 |
| `--retention` | integer | Retention days | 30 |
| `--prefix` | string | S3 prefix | backups |

### Environment Variables

Both scripts use these environment variables:

```bash
# Qdrant Configuration
QDRANT_HOST=localhost
QDRANT_PORT=6333
QDRANT_API_KEY=optional-api-key

# AWS Configuration
AWS_ACCESS_KEY_ID=your-key
AWS_SECRET_ACCESS_KEY=your-secret
AWS_REGION=us-west-2

# S3 Configuration
S3_BUCKET=your-backup-bucket
S3_PREFIX=backups

# Backup Settings
BACKUP_RETENTION_DAYS=30
```

## Monitoring and Logging

### Migration Logs

Migration operations generate detailed logs:

- **Location:** `migration-YYYYMMDD-HHMMSS.log`
- **Content:** Progress tracking, error details, verification results
- **Level:** INFO, WARNING, ERROR

### Backup Logs

Backup operations log to:

- **Location:** `/tmp/qdrant-backup-YYYYMMDD-HHMMSS.log`
- **Content:** S3 operations, retention cleanup, errors
- **Level:** INFO, WARNING, ERROR, DEBUG (with --verbose)

### Monitoring Backup Operations

#### Check Backup Status

```bash
# View recent backup logs
tail -f /tmp/qdrant-backup-*.log

# Check S3 backup status
aws s3 ls s3://your-bucket/backups/ --recursive | tail -10
```

#### Backup Metrics

Monitor backup operations:

```bash
# Backup size trends
aws s3api list-objects-v2 --bucket your-bucket --prefix backups/ \
  --query 'Contents[].{Size:Size,Key:Key,LastModified:LastModified}' \
  --output table

# Storage costs
aws s3api list-objects-v2 --bucket your-bucket --prefix backups/ \
  --query 'sum(Contents[].Size)' --output text
```

## Troubleshooting

### Common Migration Issues

#### Connection Failures

**Symptom:** Unable to connect to source or target
**Solutions:**
- Verify URLs and ports
- Check network connectivity
- Validate API keys
- Ensure services are running

#### Memory Issues During Migration

**Symptom:** Out of memory errors
**Solutions:**
- Reduce batch size in configuration
- Migrate collections individually
- Monitor system resources
- Increase available RAM

#### Data Integrity Failures

**Symptom:** Verification fails after migration
**Solutions:**
- Check source data consistency
- Verify vector dimensions match
- Review payload schema compatibility
- Re-run migration with smaller batches

### Common Backup Issues

#### S3 Upload Failures

**Symptom:** Cannot upload to S3
**Solutions:**
- Verify AWS credentials
- Check S3 bucket permissions
- Ensure bucket exists in correct region
- Validate S3 bucket policy

#### Snapshot Creation Failures

**Symptom:** Cannot create Qdrant snapshots
**Solutions:**
- Check Qdrant health status
- Verify sufficient disk space
- Ensure collection is accessible
- Review Qdrant logs for errors

#### Retention Policy Issues

**Symptom:** Old backups not being cleaned up
**Solutions:**
- Verify AWS delete permissions
- Check date command compatibility
- Review retention policy configuration
- Monitor backup storage usage

### Performance Optimization

#### Migration Performance

- **Batch Size:** Start with 100, increase for better performance
- **Parallel Collections:** Migrate collections separately in parallel
- **Network:** Use high-bandwidth connections
- **Storage:** Use fast SSD for temporary data

#### Backup Performance

- **Collection Size:** Large collections take longer to snapshot
- **S3 Upload:** Use appropriate S3 storage class
- **Compression:** Qdrant snapshots are already compressed
- **Timing:** Run backups during low-usage periods

## Security Considerations

### API Keys and Authentication

- Store API keys in environment variables
- Use IAM roles when possible
- Rotate keys regularly
- Audit access logs

### S3 Security

- Use least-privilege IAM policies
- Enable S3 bucket encryption
- Configure bucket policies appropriately
- Monitor S3 access logs

### Network Security

- Use VPN or private networks when possible
- Implement firewall rules
- Consider TLS/SSL for data in transit
- Monitor network traffic

## Best Practices

### Migration Best Practices

1. **Always test in non-production first**
2. **Create backups before migration**
3. **Verify data integrity after migration**
4. **Monitor resource usage during migration**
5. **Document the migration process**
6. **Have rollback procedures ready**

### Backup Best Practices

1. **Automate backup processes**
2. **Test restore procedures regularly**
3. **Monitor backup completeness**
4. **Implement retention policies**
5. **Use appropriate storage classes**
6. **Document recovery procedures**

### Operational Best Practices

1. **Monitor disk space on Qdrant servers**
2. **Set up alerts for backup failures**
3. **Regular testing of migration scripts**
4. **Keep documentation updated**
5. **Train team on procedures**
6. **Maintain emergency contacts**

## Support and Maintenance

### Regular Maintenance Tasks

- **Weekly:** Review backup logs and success rates
- **Monthly:** Test restore procedures
- **Quarterly:** Review and update retention policies
- **Annually:** Update migration documentation

### Updates and Patches

Keep the migration tools updated:

```bash
# Update Python dependencies
pip install -r k8s/scripts/requirements.txt --upgrade

# Update AWS CLI
pip install awscli --upgrade

# Update kubectl
# Follow Kubernetes documentation for updates
```

## Conclusion

This migration and backup toolkit provides comprehensive solutions for:

- Seamless migration from Docker Compose to Kubernetes
- Automated backup with S3 integration
- Point-in-time recovery capabilities
- Comprehensive monitoring and logging

For additional support or feature requests, refer to the project documentation or contact the development team.
