# AWS Network Load Balancer Configuration for Qdrant

This document describes the AWS Network Load Balancer (NLB) configuration for external access to the Qdrant vector database deployment.

## Overview

The AWS NLB provides:
- **SSL termination** with ACM certificates
- **High availability** across multiple availability zones
- **Health checks** for Qdrant endpoints
- **Security group** restrictions for controlled access
- **Performance optimization** for vector database workloads

## Architecture

```
Internet → AWS NLB → EKS Cluster → Qdrant Pods
          ↑
    ACM Certificate
    Security Groups
    Health Checks
```

## Components

### 1. Network Load Balancer Service (`service-lb.yaml`)

- **Type**: AWS Network Load Balancer (NLB)
- **Scheme**: Internet-facing
- **Cross-zone load balancing**: Enabled
- **SSL termination**: ACM certificate
- **Backend protocol**: TCP
- **Access logging**: Enabled to S3

#### Ports Configuration

| Port | Protocol | Purpose | Access |
|------|----------|---------|--------|
| 443 | HTTPS | Qdrant HTTP API (SSL terminated) | Internet |
| 6333 | HTTP | Qdrant HTTP API (direct) | VPC only |
| 6334 | TCP | Qdrant gRPC API (direct) | VPC only |
| 6335 | TCP | Qdrant gRPC API (SSL terminated) | Internet |

### 2. SSL Certificate Configuration

- **Provider**: AWS Certificate Manager (ACM)
- **Validation**: DNS validation
- **Domains**: 
  - `qdrant.yourdomain.com`
  - `api.qdrant.yourdomain.com`
  - `grpc.qdrant.yourdomain.com`
- **Algorithm**: RSA 2048-bit
- **SSL Policy**: ELBSecurityPolicy-TLS-1-2-2017-01

### 3. Security Group Rules

#### Inbound Rules
- **HTTPS (443)**: Allow from `0.0.0.0/0` (internet)
- **gRPC TLS (6335)**: Allow from `0.0.0.0/0` (internet)
- **HTTP (6333)**: Allow from VPC networks only
- **gRPC (6334)**: Allow from VPC networks only
- **Health checks**: Allow from NLB to port 6333

#### Outbound Rules
- **All traffic**: Allow to `0.0.0.0/0`

### 4. Health Check Configuration

- **Protocol**: HTTP
- **Port**: 6333
- **Path**: `/`
- **Healthy threshold**: 2
- **Unhealthy threshold**: 2
- **Timeout**: 5 seconds
- **Interval**: 30 seconds

## Deployment

### Prerequisites

1. **AWS CLI** configured with appropriate permissions
2. **kubectl** configured for your EKS cluster
3. **Domain name** registered and accessible for DNS validation
4. **EKS cluster** running with the Qdrant deployment

### Step 1: Configure Environment

Update `.env.eks` with your domain name:

```bash
# Update the domain name
DOMAIN_NAME=yourdomain.com
```

### Step 2: Run Setup Script

Execute the automated setup script:

```bash
./scripts/setup-aws-nlb.sh
```

The script will:
1. ✅ Check prerequisites and AWS credentials
2. 🔍 Get VPC ID from your EKS cluster
3. 🛡️ Create security group with appropriate rules
4. 🔐 Request SSL certificate from ACM
5. ⚙️ Update Kubernetes service configuration
6. 🚀 Deploy the configuration to your cluster

### Step 3: Validate SSL Certificate

After running the script, you'll need to validate your SSL certificate:

1. **Get validation records** from the script output
2. **Add CNAME records** to your DNS provider
3. **Wait for validation** (usually 5-10 minutes)

Check validation status:
```bash
aws acm describe-certificate \
  --certificate-arn YOUR_CERTIFICATE_ARN \
  --region us-east-1
```

### Step 4: Update DNS Records

Once the load balancer is ready, update your DNS:

```bash
# Get the load balancer hostname
kubectl get service qdrant-loadbalancer -n oriane-system \
  -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'
```

Create DNS records:
- `qdrant.yourdomain.com` → CNAME → `your-nlb-hostname`
- `api.qdrant.yourdomain.com` → CNAME → `your-nlb-hostname`
- `grpc.qdrant.yourdomain.com` → CNAME → `your-nlb-hostname`

## Manual Configuration

If you prefer to configure resources manually:

### Create Security Group

```bash
# Create security group
aws ec2 create-security-group \
  --group-name qdrant-nlb-security-group \
  --description "Security group for Qdrant Network Load Balancer" \
  --vpc-id YOUR_VPC_ID \
  --region us-east-1

# Add inbound rules
aws ec2 authorize-security-group-ingress \
  --group-id YOUR_SECURITY_GROUP_ID \
  --protocol tcp --port 443 --cidr 0.0.0.0/0

aws ec2 authorize-security-group-ingress \
  --group-id YOUR_SECURITY_GROUP_ID \
  --protocol tcp --port 6335 --cidr 0.0.0.0/0
```

### Request SSL Certificate

```bash
aws acm request-certificate \
  --domain-name qdrant.yourdomain.com \
  --subject-alternative-names api.qdrant.yourdomain.com grpc.qdrant.yourdomain.com \
  --validation-method DNS \
  --region us-east-1
```

### Update Service Configuration

Replace placeholders in `k8s/base/service-lb.yaml`:
- `CERTIFICATE_ARN_PLACEHOLDER` → Your certificate ARN
- `SECURITY_GROUP_ID_PLACEHOLDER` → Your security group ID

## Testing

### HTTP API

```bash
# Test HTTPS endpoint
curl -k https://qdrant.yourdomain.com/

# Test collections endpoint
curl -k https://qdrant.yourdomain.com/collections
```

### gRPC API

```bash
# Test gRPC TLS endpoint (requires grpcurl)
grpcurl -insecure qdrant.yourdomain.com:6335 list
```

### Health Checks

```bash
# Check load balancer target health
aws elbv2 describe-target-health \
  --target-group-arn YOUR_TARGET_GROUP_ARN \
  --region us-east-1
```

## Monitoring

### CloudWatch Metrics

The NLB automatically publishes metrics to CloudWatch:
- `ActiveFlowCount`
- `NewFlowCount`
- `ProcessedBytes`
- `TargetResponseTime`
- `HealthyHostCount`
- `UnHealthyHostCount`

### Access Logs

Access logs are stored in S3 bucket: `oriane-qdrant-backups-us-east-1/nlb-access-logs/`

### Prometheus Metrics

Qdrant metrics are available at:
- Internal: `http://qdrant-service:9090/metrics`
- Load Balancer: `https://qdrant.yourdomain.com/metrics`

## Security Considerations

### Network Security
- ✅ SSL/TLS encryption for external traffic
- ✅ VPC-only access for internal protocols
- ✅ Security group restrictions
- ✅ Network policies in Kubernetes

### Certificate Management
- ✅ ACM automatic certificate renewal
- ✅ Strong encryption (RSA 2048-bit)
- ✅ Modern TLS policy (TLS 1.2+)

### Access Control
- 🔄 Consider implementing API authentication
- 🔄 IP allowlisting for sensitive operations
- 🔄 VPN or bastion host for administrative access

## Troubleshooting

### Common Issues

#### Load Balancer Not Ready
```bash
# Check service status
kubectl get service qdrant-loadbalancer -n oriane-system

# Check events
kubectl describe service qdrant-loadbalancer -n oriane-system
```

#### Health Check Failures
```bash
# Check pod health
kubectl get pods -n oriane-system -l app=oriane-vectordb

# Check pod logs
kubectl logs -n oriane-system -l app=oriane-vectordb --tail=100
```

#### SSL Certificate Issues
```bash
# Check certificate status
aws acm describe-certificate --certificate-arn YOUR_CERT_ARN --region us-east-1

# Check DNS validation records
dig YOUR_VALIDATION_RECORD
```

#### DNS Resolution Issues
```bash
# Test DNS resolution
nslookup qdrant.yourdomain.com

# Test connectivity
telnet qdrant.yourdomain.com 443
```

### Support Commands

```bash
# Get load balancer details
aws elbv2 describe-load-balancers \
  --names k8s-orianesys-qdrantlo-* \
  --region us-east-1

# Get target group health
aws elbv2 describe-target-health \
  --target-group-arn YOUR_TARGET_GROUP_ARN \
  --region us-east-1

# Check security group rules
aws ec2 describe-security-groups \
  --group-ids YOUR_SECURITY_GROUP_ID \
  --region us-east-1
```

## Performance Optimization

### Load Balancer Settings
- ✅ Cross-zone load balancing enabled
- ✅ Connection draining configured
- ✅ Proxy Protocol v2 enabled
- ✅ Optimal health check intervals

### Kubernetes Settings
- ✅ External traffic policy: Local
- ✅ Session affinity: ClientIP
- ✅ Appropriate timeouts configured

### Monitoring and Alerting
- 📊 CloudWatch dashboards
- 🚨 Health check failure alerts
- 📈 Performance metrics tracking
- 🔍 Access log analysis

## Cost Optimization

### Load Balancer Costs
- **NLB hourly charge**: ~$16.20/month
- **Data processing**: $0.006 per GB
- **Target evaluations**: Included

### Certificate Costs
- **ACM certificates**: Free for AWS resources
- **Automatic renewal**: No additional cost

### Monitoring Costs
- **CloudWatch metrics**: Standard pricing
- **S3 access logs**: Storage costs apply

## Next Steps

1. **Implement monitoring** with Prometheus and Grafana
2. **Set up alerting** for health check failures
3. **Configure backup** and disaster recovery
4. **Implement API authentication** for production use
5. **Set up CI/CD pipeline** for automated deployments

## References

- [AWS Network Load Balancer Documentation](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/)
- [AWS Certificate Manager Documentation](https://docs.aws.amazon.com/acm/)
- [Kubernetes Service Documentation](https://kubernetes.io/docs/concepts/services-networking/service/)
- [Qdrant Documentation](https://qdrant.tech/documentation/)

---

## Contributors

Alex Colls
