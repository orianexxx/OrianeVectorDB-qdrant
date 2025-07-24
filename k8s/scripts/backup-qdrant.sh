#!/bin/bash

# Qdrant Backup Script for Kubernetes Deployment
# ==============================================
# 
# This script provides automated backup functionality for Qdrant running in Kubernetes:
# - Creates snapshots of all collections
# - Uploads to S3 with timestamp and metadata
# - Manages retention policy
# - Provides point-in-time recovery capabilities
# - Monitors and logs backup operations
#
# Usage:
#   ./backup-qdrant.sh [OPTIONS]
#
# Examples:
#   ./backup-qdrant.sh                           # Full backup with default settings
#   ./backup-qdrant.sh --collection user_images # Backup specific collection
#   ./backup-qdrant.sh --restore snapshot_name  # Restore from backup
#   ./backup-qdrant.sh --list                   # List available backups

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Default Configuration
DEFAULT_NAMESPACE="oriane-system"
DEFAULT_QDRANT_HOST="localhost"
DEFAULT_QDRANT_PORT="6333"
DEFAULT_BACKUP_RETENTION_DAYS="30"
DEFAULT_S3_BUCKET="oriane-qdrant-backups"
DEFAULT_S3_PREFIX="backups"
DEFAULT_AWS_REGION="us-west-2"

# Load environment variables from .env.k8s
if [ -f ".env.k8s" ]; then
    source .env.k8s
    echo -e "${GREEN}✓${NC} Loaded configuration from .env.k8s"
else
    echo -e "${YELLOW}⚠${NC} .env.k8s not found, using default values"
fi

# Configuration with fallbacks to defaults
NAMESPACE="${NAMESPACE:-$DEFAULT_NAMESPACE}"
QDRANT_HOST="${QDRANT_HOST:-$DEFAULT_QDRANT_HOST}"
QDRANT_PORT="${QDRANT_PORT:-$DEFAULT_QDRANT_PORT}"
BACKUP_RETENTION_DAYS="${BACKUP_RETENTION_DAYS:-$DEFAULT_BACKUP_RETENTION_DAYS}"
S3_BUCKET="${S3_BUCKET:-$DEFAULT_S3_BUCKET}"
S3_PREFIX="${S3_PREFIX:-$DEFAULT_S3_PREFIX}"
AWS_REGION="${AWS_REGION:-$DEFAULT_AWS_REGION}"

# Global variables
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="/tmp/qdrant-backups"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
LOG_FILE="/tmp/qdrant-backup-${TIMESTAMP}.log"
OPERATION="backup"
SPECIFIC_COLLECTION=""
RESTORE_SNAPSHOT=""
DRY_RUN=false
VERBOSE=false

# Function to print status messages
print_status() {
    echo -e "${BLUE}[INFO]${NC} $1" | tee -a "$LOG_FILE"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1" | tee -a "$LOG_FILE"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1" | tee -a "$LOG_FILE"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1" | tee -a "$LOG_FILE"
}

print_debug() {
    if [ "$VERBOSE" = true ]; then
        echo -e "${PURPLE}[DEBUG]${NC} $1" | tee -a "$LOG_FILE"
    fi
}

# Function to print usage
usage() {
    cat << EOF
Qdrant Backup Script for Kubernetes

Usage: $0 [OPTIONS]

OPTIONS:
    -h, --help                Show this help message
    -n, --namespace NS        Kubernetes namespace (default: $DEFAULT_NAMESPACE)
    -H, --host HOST          Qdrant host (default: $DEFAULT_QDRANT_HOST)
    -p, --port PORT          Qdrant port (default: $DEFAULT_QDRANT_PORT)
    -c, --collection NAME    Backup specific collection only
    -b, --bucket BUCKET      S3 bucket name (default: $DEFAULT_S3_BUCKET)
    -r, --region REGION      AWS region (default: $DEFAULT_AWS_REGION)
    --prefix PREFIX          S3 prefix (default: $DEFAULT_S3_PREFIX)
    --retention DAYS         Backup retention in days (default: $DEFAULT_BACKUP_RETENTION_DAYS)
    --restore SNAPSHOT       Restore from specific snapshot
    --list                   List available backups
    --dry-run                Show what would be done without executing
    -v, --verbose            Enable verbose logging
    
EXAMPLES:
    $0                                    # Full backup
    $0 --collection user_images          # Backup specific collection
    $0 --restore backup_20231201_120000   # Restore from backup
    $0 --list                            # List backups
    $0 --dry-run --verbose               # Dry run with verbose output

ENVIRONMENT VARIABLES:
    AWS_ACCESS_KEY_ID       AWS access key
    AWS_SECRET_ACCESS_KEY   AWS secret key
    AWS_SESSION_TOKEN       AWS session token (optional)
    QDRANT_API_KEY         Qdrant API key (optional)

EOF
}

# Parse command line arguments
parse_args() {
    while [[ $# -gt 0 ]]; do
        key="$1"
        case $key in
            -h|--help)
                usage
                exit 0
                ;;
            -n|--namespace)
                NAMESPACE="$2"
                shift 2
                ;;
            -H|--host)
                QDRANT_HOST="$2"
                shift 2
                ;;
            -p|--port)
                QDRANT_PORT="$2"
                shift 2
                ;;
            -c|--collection)
                SPECIFIC_COLLECTION="$2"
                shift 2
                ;;
            -b|--bucket)
                S3_BUCKET="$2"
                shift 2
                ;;
            -r|--region)
                AWS_REGION="$2"
                shift 2
                ;;
            --prefix)
                S3_PREFIX="$2"
                shift 2
                ;;
            --retention)
                BACKUP_RETENTION_DAYS="$2"
                shift 2
                ;;
            --restore)
                OPERATION="restore"
                RESTORE_SNAPSHOT="$2"
                shift 2
                ;;
            --list)
                OPERATION="list"
                shift
                ;;
            --dry-run)
                DRY_RUN=true
                shift
                ;;
            -v|--verbose)
                VERBOSE=true
                shift
                ;;
            *)
                echo -e "${RED}Unknown option: $1${NC}"
                usage
                exit 1
                ;;
        esac
    done
}

# Check if required commands exist
check_prerequisites() {
    print_status "Checking prerequisites..."
    
    local missing_commands=()
    
    # Check for required commands
    for cmd in curl jq kubectl aws; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing_commands+=("$cmd")
        fi
    done
    
    if [ ${#missing_commands[@]} -ne 0 ]; then
        print_error "Missing required commands: ${missing_commands[*]}"
        print_error "Please install the missing commands and try again"
        exit 1
    fi
    
    # Check AWS credentials
    if [ -z "${AWS_ACCESS_KEY_ID:-}" ] || [ -z "${AWS_SECRET_ACCESS_KEY:-}" ]; then
        print_error "AWS credentials not found. Please set AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY"
        exit 1
    fi
    
    # Check if Qdrant is accessible
    local max_attempts=10
    local attempt=1
    
    while [ $attempt -le $max_attempts ]; do
        if curl -s -f "http://$QDRANT_HOST:$QDRANT_PORT/health" >/dev/null 2>&1; then
            print_success "Qdrant is accessible at http://$QDRANT_HOST:$QDRANT_PORT"
            break
        fi
        
        if [ $attempt -eq $max_attempts ]; then
            print_error "Qdrant is not accessible after $max_attempts attempts"
            print_error "Please ensure Qdrant is running and accessible"
            exit 1
        fi
        
        print_debug "Attempt $attempt/$max_attempts: Waiting for Qdrant..."
        sleep 2
        ((attempt++))
    done
    
    print_success "Prerequisites check completed"
}

# Setup backup directory
setup_backup_dir() {
    print_status "Setting up backup directory..."
    
    if [ "$DRY_RUN" = false ]; then
        mkdir -p "$BACKUP_DIR"
        chmod 755 "$BACKUP_DIR"
    fi
    
    print_debug "Backup directory: $BACKUP_DIR"
    print_success "Backup directory ready"
}

# Get list of all collections
get_collections() {
    print_debug "Fetching collections list..."
    
    local collections_response
    collections_response=$(curl -s "http://$QDRANT_HOST:$QDRANT_PORT/collections")
    
    if ! echo "$collections_response" | jq -e . >/dev/null 2>&1; then
        print_error "Failed to get collections list or invalid JSON response"
        return 1
    fi
    
    echo "$collections_response" | jq -r '.result.collections[].name'
}

# Create snapshot for a collection
create_snapshot() {
    local collection_name="$1"
    local snapshot_name="${collection_name}_${TIMESTAMP}"
    
    print_status "Creating snapshot for collection '$collection_name'..."
    
    if [ "$DRY_RUN" = true ]; then
        print_debug "[DRY RUN] Would create snapshot: $snapshot_name"
        echo "$snapshot_name"
        return 0
    fi
    
    # Create snapshot via Qdrant API
    local response
    response=$(curl -s -X POST "http://$QDRANT_HOST:$QDRANT_PORT/collections/$collection_name/snapshots" \
        -H "Content-Type: application/json" \
        -d "{}")
    
    if ! echo "$response" | jq -e '.result.name' >/dev/null 2>&1; then
        print_error "Failed to create snapshot for collection '$collection_name'"
        print_debug "Response: $response"
        return 1
    fi
    
    local actual_snapshot_name
    actual_snapshot_name=$(echo "$response" | jq -r '.result.name')
    
    print_success "Created snapshot: $actual_snapshot_name"
    echo "$actual_snapshot_name"
}

# Download snapshot from Qdrant
download_snapshot() {
    local collection_name="$1"
    local snapshot_name="$2"
    local output_path="$BACKUP_DIR/${collection_name}_${snapshot_name}.snapshot"
    
    print_status "Downloading snapshot '$snapshot_name' for collection '$collection_name'..."
    
    if [ "$DRY_RUN" = true ]; then
        print_debug "[DRY RUN] Would download to: $output_path"
        return 0
    fi
    
    # Download snapshot
    if curl -s -f "http://$QDRANT_HOST:$QDRANT_PORT/collections/$collection_name/snapshots/$snapshot_name" \
            -o "$output_path"; then
        print_success "Downloaded snapshot to: $output_path"
        
        # Verify download
        if [ -f "$output_path" ] && [ -s "$output_path" ]; then
            local file_size
            file_size=$(du -h "$output_path" | cut -f1)
            print_debug "Snapshot file size: $file_size"
        else
            print_error "Downloaded snapshot file is empty or missing"
            return 1
        fi
    else
        print_error "Failed to download snapshot '$snapshot_name'"
        return 1
    fi
}

# Upload snapshot to S3
upload_to_s3() {
    local local_path="$1"
    local collection_name="$2"
    local snapshot_name="$3"
    
    local s3_key="${S3_PREFIX}/${collection_name}/${TIMESTAMP}/${snapshot_name}.snapshot"
    local s3_path="s3://$S3_BUCKET/$s3_key"
    
    print_status "Uploading snapshot to S3: $s3_path"
    
    if [ "$DRY_RUN" = true ]; then
        print_debug "[DRY RUN] Would upload to: $s3_path"
        return 0
    fi
    
    # Upload to S3 with metadata
    if aws s3 cp "$local_path" "$s3_path" \
            --region "$AWS_REGION" \
            --metadata "collection=$collection_name,timestamp=$TIMESTAMP,snapshot_name=$snapshot_name" \
            --storage-class STANDARD_IA; then
        print_success "Uploaded to S3: $s3_path"
        
        # Create metadata file
        local metadata_file="/tmp/${snapshot_name}_metadata.json"
        cat > "$metadata_file" << EOF
{
    "collection_name": "$collection_name",
    "snapshot_name": "$snapshot_name",
    "timestamp": "$TIMESTAMP",
    "backup_date": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")",
    "file_size": "$(stat -f%z "$local_path" 2>/dev/null || stat -c%s "$local_path")",
    "s3_path": "$s3_path",
    "created_by": "backup-qdrant.sh"
}
EOF
        
        # Upload metadata
        local metadata_s3_path="s3://$S3_BUCKET/${S3_PREFIX}/${collection_name}/${TIMESTAMP}/${snapshot_name}_metadata.json"
        aws s3 cp "$metadata_file" "$metadata_s3_path" --region "$AWS_REGION"
        rm -f "$metadata_file"
        
    else
        print_error "Failed to upload snapshot to S3"
        return 1
    fi
}

# Cleanup old backups based on retention policy
cleanup_old_backups() {
    print_status "Cleaning up backups older than $BACKUP_RETENTION_DAYS days..."
    
    if [ "$DRY_RUN" = true ]; then
        print_debug "[DRY RUN] Would clean up backups older than $BACKUP_RETENTION_DAYS days"
        return 0
    fi
    
    local cutoff_date
    if command -v gdate >/dev/null 2>&1; then
        # macOS with GNU coreutils
        cutoff_date=$(gdate -d "$BACKUP_RETENTION_DAYS days ago" +%Y-%m-%d)
    else
        # Linux
        cutoff_date=$(date -d "$BACKUP_RETENTION_DAYS days ago" +%Y-%m-%d)
    fi
    
    print_debug "Cutoff date for cleanup: $cutoff_date"
    
    # List and delete old backups
    local old_backups
    old_backups=$(aws s3 ls "s3://$S3_BUCKET/$S3_PREFIX/" --recursive --region "$AWS_REGION" | \
                  awk -v cutoff="$cutoff_date" '$1 < cutoff { print $4 }')
    
    if [ -n "$old_backups" ]; then
        local count=0
        while IFS= read -r backup_key; do
            if [ -n "$backup_key" ]; then
                print_debug "Deleting old backup: s3://$S3_BUCKET/$backup_key"
                aws s3 rm "s3://$S3_BUCKET/$backup_key" --region "$AWS_REGION"
                ((count++))
            fi
        done <<< "$old_backups"
        
        print_success "Cleaned up $count old backup files"
    else
        print_success "No old backups to clean up"
    fi
}

# Backup single collection
backup_collection() {
    local collection_name="$1"
    
    print_status "Starting backup for collection: $collection_name"
    
    # Create snapshot
    local snapshot_name
    if ! snapshot_name=$(create_snapshot "$collection_name"); then
        print_error "Failed to create snapshot for collection '$collection_name'"
        return 1
    fi
    
    # Download snapshot
    if ! download_snapshot "$collection_name" "$snapshot_name"; then
        print_error "Failed to download snapshot for collection '$collection_name'"
        return 1
    fi
    
    # Upload to S3
    local local_snapshot_path="$BACKUP_DIR/${collection_name}_${snapshot_name}.snapshot"
    if ! upload_to_s3 "$local_snapshot_path" "$collection_name" "$snapshot_name"; then
        print_error "Failed to upload snapshot to S3 for collection '$collection_name'"
        return 1
    fi
    
    # Cleanup local file
    if [ "$DRY_RUN" = false ]; then
        rm -f "$local_snapshot_path"
    fi
    
    print_success "Successfully backed up collection: $collection_name"
}

# Main backup function
perform_backup() {
    print_status "Starting Qdrant backup process..."
    print_status "Timestamp: $TIMESTAMP"
    print_status "S3 Bucket: $S3_BUCKET"
    print_status "S3 Prefix: $S3_PREFIX"
    
    if [ -n "$SPECIFIC_COLLECTION" ]; then
        print_status "Backing up specific collection: $SPECIFIC_COLLECTION"
        if ! backup_collection "$SPECIFIC_COLLECTION"; then
            print_error "Backup failed for collection: $SPECIFIC_COLLECTION"
            exit 1
        fi
    else
        print_status "Backing up all collections..."
        
        local collections
        if ! collections=$(get_collections); then
            print_error "Failed to get collections list"
            exit 1
        fi
        
        if [ -z "$collections" ]; then
            print_warning "No collections found to backup"
            return 0
        fi
        
        local total_collections=0
        local successful_backups=0
        
        while IFS= read -r collection_name; do
            if [ -n "$collection_name" ]; then
                ((total_collections++))
                if backup_collection "$collection_name"; then
                    ((successful_backups++))
                else
                    print_error "Failed to backup collection: $collection_name"
                fi
            fi
        done <<< "$collections"
        
        print_status "Backup summary: $successful_backups/$total_collections collections backed up successfully"
        
        if [ $successful_backups -lt $total_collections ]; then
            print_error "Some backups failed"
            exit 1
        fi
    fi
    
    # Cleanup old backups
    cleanup_old_backups
    
    print_success "Backup process completed successfully!"
}

# List available backups
list_backups() {
    print_status "Listing available backups from S3..."
    
    local backups
    backups=$(aws s3 ls "s3://$S3_BUCKET/$S3_PREFIX/" --recursive --region "$AWS_REGION" --human-readable)
    
    if [ -z "$backups" ]; then
        print_warning "No backups found in S3 bucket: $S3_BUCKET"
        return 0
    fi
    
    echo -e "${CYAN}Available Backups:${NC}"
    echo -e "${CYAN}==================${NC}"
    
    # Parse and display backups in a readable format
    echo "$backups" | grep "\.snapshot$" | while read -r line; do
        local date_time=$(echo "$line" | awk '{print $1, $2}')
        local size=$(echo "$line" | awk '{print $3, $4}')
        local path=$(echo "$line" | awk '{print $5}')
        local collection=$(echo "$path" | cut -d'/' -f2)
        local backup_id=$(echo "$path" | cut -d'/' -f3)
        
        echo -e "  ${GREEN}Collection:${NC} $collection"
        echo -e "  ${GREEN}Backup ID:${NC} $backup_id"
        echo -e "  ${GREEN}Date:${NC} $date_time"
        echo -e "  ${GREEN}Size:${NC} $size"
        echo -e "  ${GREEN}Path:${NC} $path"
        echo "  ---"
    done
}

# Restore from backup
restore_backup() {
    local snapshot_identifier="$RESTORE_SNAPSHOT"
    
    print_status "Starting restore process for: $snapshot_identifier"
    
    if [ "$DRY_RUN" = true ]; then
        print_debug "[DRY RUN] Would restore from snapshot: $snapshot_identifier"
        return 0
    fi
    
    # This is a simplified restore function
    # In a production environment, you would implement more sophisticated restore logic
    print_warning "Restore functionality is not fully implemented in this version"
    print_status "To restore manually:"
    print_status "1. Download the snapshot from S3"
    print_status "2. Use Qdrant's restore API to restore the collection"
    print_status "3. Verify the restored data"
    
    # TODO: Implement full restore functionality
    # This would involve:
    # 1. Finding the backup in S3
    # 2. Downloading the snapshot
    # 3. Using Qdrant's recovery API to restore
    # 4. Verifying the restore
}

# Cleanup function
cleanup() {
    print_debug "Cleaning up temporary files..."
    if [ -d "$BACKUP_DIR" ] && [ "$DRY_RUN" = false ]; then
        rm -rf "$BACKUP_DIR"
    fi
}

# Signal handlers
trap cleanup EXIT
trap 'print_error "Script interrupted"; exit 1' INT TERM

# Main execution
main() {
    # Initialize log file
    echo "Qdrant Backup Script - $(date)" > "$LOG_FILE"
    
    print_status "Starting Qdrant backup script..."
    print_debug "Log file: $LOG_FILE"
    
    # Parse arguments
    parse_args "$@"
    
    # Check prerequisites
    check_prerequisites
    
    # Setup backup directory
    setup_backup_dir
    
    # Execute operation
    case "$OPERATION" in
        backup)
            perform_backup
            ;;
        list)
            list_backups
            ;;
        restore)
            restore_backup
            ;;
        *)
            print_error "Unknown operation: $OPERATION"
            exit 1
            ;;
    esac
    
    print_success "Script completed successfully!"
}

# Run main function with all arguments
main "$@"
