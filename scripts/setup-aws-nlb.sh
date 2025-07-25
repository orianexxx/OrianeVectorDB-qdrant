#!/bin/bash
set -euo pipefail

# Load environment variables
source .env.eks

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check if required commands are available
check_requirements() {
    log_info "Checking requirements..."
    
    if ! command -v aws &> /dev/null; then
        log_error "AWS CLI not found. Please install AWS CLI."
        exit 1
    fi
    
    if ! command -v kubectl &> /dev/null; then
        log_error "kubectl not found. Please install kubectl."
        exit 1
    fi
    
    # Check AWS credentials
    if ! aws sts get-caller-identity &> /dev/null; then
        log_error "AWS credentials not configured. Please run 'aws configure'."
        exit 1
    fi
    
    log_success "All requirements met."
}

# Get VPC ID for the EKS cluster
get_vpc_id() {
    log_info "Getting VPC ID for EKS cluster..."
    
    VPC_ID=$(aws eks describe-cluster \
        --name "${EKS_CLUSTER_NAME:-qdrant-production}" \
        --region "${AWS_REGION}" \
        --query 'cluster.resourcesVpcConfig.vpcId' \
        --output text)
    
    if [ -z "$VPC_ID" ] || [ "$VPC_ID" == "None" ]; then
        log_error "Could not retrieve VPC ID. Please check your EKS cluster name."
        exit 1
    fi
    
    log_success "VPC ID: $VPC_ID"
    echo "$VPC_ID"
}

# Create security group for NLB
create_security_group() {
    local vpc_id=$1
    log_info "Creating security group for NLB..."
    
    # Check if security group already exists
    EXISTING_SG=$(aws ec2 describe-security-groups \
        --filters "Name=group-name,Values=qdrant-nlb-security-group" "Name=vpc-id,Values=$vpc_id" \
        --region "${AWS_REGION}" \
        --query 'SecurityGroups[0].GroupId' \
        --output text 2>/dev/null || echo "None")
    
    if [ "$EXISTING_SG" != "None" ] && [ -n "$EXISTING_SG" ]; then
        log_warning "Security group already exists: $EXISTING_SG"
        echo "$EXISTING_SG"
        return
    fi
    
    # Create new security group
    SECURITY_GROUP_ID=$(aws ec2 create-security-group \
        --group-name "qdrant-nlb-security-group" \
        --description "Security group for Qdrant Network Load Balancer" \
        --vpc-id "$vpc_id" \
        --region "${AWS_REGION}" \
        --tag-specifications 'ResourceType=security-group,Tags=[{Key=Name,Value=qdrant-nlb-sg},{Key=Environment,Value=production},{Key=Application,Value=qdrant},{Key=Component,Value=loadbalancer},{Key=Project,Value=oriane}]' \
        --query 'GroupId' \
        --output text)
    
    log_success "Created security group: $SECURITY_GROUP_ID"
    
    # Add inbound rules
    log_info "Adding inbound rules to security group..."
    
    # HTTPS access (port 443) from internet
    aws ec2 authorize-security-group-ingress \
        --group-id "$SECURITY_GROUP_ID" \
        --protocol tcp \
        --port 443 \
        --cidr 0.0.0.0/0 \
        --region "${AWS_REGION}" \
        --no-cli-pager
    
    # gRPC TLS access (port 6335) from internet
    aws ec2 authorize-security-group-ingress \
        --group-id "$SECURITY_GROUP_ID" \
        --protocol tcp \
        --port 6335 \
        --cidr 0.0.0.0/0 \
        --region "${AWS_REGION}" \
        --no-cli-pager
    
    # HTTP access (port 6333) from VPC networks
    for cidr in "10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16"; do
        aws ec2 authorize-security-group-ingress \
            --group-id "$SECURITY_GROUP_ID" \
            --protocol tcp \
            --port 6333 \
            --cidr "$cidr" \
            --region "${AWS_REGION}" \
            --no-cli-pager
    done
    
    # gRPC access (port 6334) from VPC networks
    for cidr in "10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16"; do
        aws ec2 authorize-security-group-ingress \
            --group-id "$SECURITY_GROUP_ID" \
            --protocol tcp \
            --port 6334 \
            --cidr "$cidr" \
            --region "${AWS_REGION}" \
            --no-cli-pager
    done
    
    log_success "Security group rules configured."
    echo "$SECURITY_GROUP_ID"
}

# Request SSL certificate
request_ssl_certificate() {
    log_info "Requesting SSL certificate..."
    
    # Prompt for domain name if not set
    if [ -z "${DOMAIN_NAME:-}" ]; then
        read -p "Enter your domain name (e.g., example.com): " DOMAIN_NAME
        if [ -z "$DOMAIN_NAME" ]; then
            log_error "Domain name is required."
            exit 1
        fi
    fi
    
    # Check if certificate already exists
    EXISTING_CERT=$(aws acm list-certificates \
        --certificate-statuses ISSUED PENDING_VALIDATION \
        --region "${AWS_REGION}" \
        --query "CertificateSummaryList[?DomainName=='qdrant.$DOMAIN_NAME'].CertificateArn" \
        --output text 2>/dev/null || echo "")
    
    if [ -n "$EXISTING_CERT" ] && [ "$EXISTING_CERT" != "None" ]; then
        log_warning "Certificate already exists: $EXISTING_CERT"
        echo "$EXISTING_CERT"
        return
    fi
    
    # Request new certificate
    CERTIFICATE_ARN=$(aws acm request-certificate \
        --domain-name "qdrant.$DOMAIN_NAME" \
        --subject-alternative-names "api.qdrant.$DOMAIN_NAME" "grpc.qdrant.$DOMAIN_NAME" \
        --validation-method DNS \
        --key-algorithm RSA_2048 \
        --tags Key=Environment,Value=production Key=Application,Value=qdrant Key=Component,Value=ssl Key=Project,Value=oriane \
        --region "${AWS_REGION}" \
        --query 'CertificateArn' \
        --output text)
    
    log_success "Requested SSL certificate: $CERTIFICATE_ARN"
    
    # Get validation records
    log_info "Getting DNS validation records..."
    aws acm describe-certificate \
        --certificate-arn "$CERTIFICATE_ARN" \
        --region "${AWS_REGION}" \
        --query 'Certificate.DomainValidationOptions[*].[DomainName,ResourceRecord.Name,ResourceRecord.Value]' \
        --output table
    
    log_warning "Please add the above CNAME records to your DNS provider to validate the certificate."
    log_info "You can check the validation status with: aws acm describe-certificate --certificate-arn $CERTIFICATE_ARN --region ${AWS_REGION}"
    
    echo "$CERTIFICATE_ARN"
}

# Update Kubernetes service configuration
update_k8s_service() {
    local security_group_id=$1
    local certificate_arn=$2
    
    log_info "Updating Kubernetes service configuration..."
    
    # Update placeholders in the service manifest
    sed -i.bak \
        -e "s/CERTIFICATE_ARN_PLACEHOLDER/${certificate_arn//\//\\/}/g" \
        -e "s/SECURITY_GROUP_ID_PLACEHOLDER/$security_group_id/g" \
        k8s/base/service-lb.yaml
    
    log_success "Updated service configuration with security group and certificate."
}

# Deploy the configuration
deploy_configuration() {
    log_info "Deploying Kubernetes configuration..."
    
    # Apply the configuration
    kubectl apply -k k8s/base/
    
    log_success "Kubernetes configuration deployed."
    
    # Wait for load balancer to be ready
    log_info "Waiting for load balancer to be ready..."
    kubectl wait --for=condition=Ready pod -l app=oriane-vectordb -n oriane-system --timeout=300s
    
    # Get load balancer endpoint
    LB_HOSTNAME=$(kubectl get service qdrant-loadbalancer -n oriane-system -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
    if [ -n "$LB_HOSTNAME" ]; then
        log_success "Load balancer ready at: $LB_HOSTNAME"
        log_info "HTTPS endpoint: https://$LB_HOSTNAME"
        log_info "gRPC TLS endpoint: $LB_HOSTNAME:6335"
    else
        log_warning "Load balancer hostname not yet available. Check again in a few minutes."
    fi
}

# Main execution
main() {
    log_info "Starting AWS NLB setup for Qdrant..."
    
    check_requirements
    
    VPC_ID=$(get_vpc_id)
    SECURITY_GROUP_ID=$(create_security_group "$VPC_ID")
    CERTIFICATE_ARN=$(request_ssl_certificate)
    
    update_k8s_service "$SECURITY_GROUP_ID" "$CERTIFICATE_ARN"
    deploy_configuration
    
    log_success "AWS NLB setup completed successfully!"
    
    # Print summary
    echo ""
    echo "=== SETUP SUMMARY ==="
    echo "VPC ID: $VPC_ID"
    echo "Security Group: $SECURITY_GROUP_ID"
    echo "Certificate ARN: $CERTIFICATE_ARN"
    echo "Load Balancer Service: qdrant-loadbalancer"
    echo ""
    echo "Next steps:"
    echo "1. Validate your SSL certificate by adding DNS records"
    echo "2. Wait for certificate validation to complete"
    echo "3. Test the load balancer endpoints"
    echo "4. Update your DNS to point to the load balancer"
}

# Run main function
main "$@"
