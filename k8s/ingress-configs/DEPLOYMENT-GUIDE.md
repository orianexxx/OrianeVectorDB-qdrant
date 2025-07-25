# Qdrant Ingress Deployment Guide

This directory contains ingress configurations for different deployment scenarios.

## Directory Structure

```
k8s/ingress-configs/
├── nginx-reference/          # NGINX configurations for non-AWS deployments
│   └── nginx-config.yaml     # Complete NGINX ingress setup
├── alb-aws/                  # AWS ALB configurations for EKS
│   ├── alb-ingress.yaml      # ALB ingress definitions
│   └── alb-security.yaml     # Security configurations and references
└── DEPLOYMENT-GUIDE.md       # This file
```

## Deployment Scenarios

### 1. AWS EKS with ALB (Recommended for Production)

**Use Case**: Production deployment on AWS EKS
**Configuration**: `alb-aws/`

#### Prerequisites

1. **AWS Load Balancer Controller** installed in your EKS cluster:
   ```bash
   # Install AWS Load Balancer Controller
   kubectl apply -k "github.com/aws/eks-charts/stable/aws-load-balancer-controller/crds?ref=master"
   
   # Add EKS chart repo
   helm repo add eks https://aws.github.io/eks-charts
   helm repo update
   
   # Install the controller
   helm install aws-load-balancer-controller eks/aws-load-balancer-controller \
     -n kube-system \
     --set clusterName=your-cluster-name \
     --set serviceAccount.create=false \
     --set serviceAccount.name=aws-load-balancer-controller
   ```

2. **SSL Certificate** in AWS Certificate Manager (ACM):
   ```bash
   # Request certificate for your domains
   aws acm request-certificate \
     --domain-name qdrant.db.admin.oriane.xyz \
     --subject-alternative-names api.qdrant.db.admin.oriane.xyz grpc.qdrant.db.admin.oriane.xyz \
     --validation-method DNS \
     --region us-east-1
   ```

3. **Security Groups** configured for ALB:
   ```bash
   # Create security group for ALB
   aws ec2 create-security-group \
     --group-name qdrant-alb-sg \
     --description "Security group for Qdrant ALB"
   
   # Allow HTTP/HTTPS inbound
   aws ec2 authorize-security-group-ingress \
     --group-id sg-xxxxxxxx \
     --protocol tcp \
     --port 80 \
     --cidr 0.0.0.0/0
   
   aws ec2 authorize-security-group-ingress \
     --group-id sg-xxxxxxxx \
     --protocol tcp \
     --port 443 \
     --cidr 0.0.0.0/0
   ```

#### Deployment Steps

1. **Update the ALB configuration** with your specific values:
   ```bash
   # Edit alb-aws/alb-ingress.yaml
   # Replace placeholders:
   # - ACCOUNT_ID: Your AWS account ID
   # - CERTIFICATE_ID: Your ACM certificate ID
   # - sg-xxxxxxxx: Your security group ID
   # - subnet-xxxxxxxx: Your subnet IDs
   ```

2. **Apply the ALB ingress**:
   ```bash
   kubectl apply -f k8s/ingress-configs/alb-aws/alb-ingress.yaml
   kubectl apply -f k8s/ingress-configs/alb-aws/alb-security.yaml
   ```

3. **Verify ALB creation**:
   ```bash
   kubectl get ingress -n qdrant-prod
   kubectl describe ingress qdrant-alb-ingress -n qdrant-prod
   ```

4. **Update DNS records** to point to ALB:
   ```bash
   # Get ALB DNS name
   ALB_DNS=$(kubectl get ingress qdrant-alb-ingress -n qdrant-prod -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
   echo "Point your DNS to: $ALB_DNS"
   ```

### 2. NGINX Ingress (For Non-AWS or Migration Reference)

**Use Case**: On-premises, other cloud providers, or migration planning
**Configuration**: `nginx-reference/`

#### Prerequisites

1. **NGINX Ingress Controller** installed:
   ```bash
   # Install NGINX Ingress Controller
   kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/cloud/deploy.yaml
   ```

2. **TLS Certificates** (cert-manager recommended):
   ```bash
   # Install cert-manager
   kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.13.0/cert-manager.yaml
   ```

#### Deployment Steps

1. **Apply NGINX configuration**:
   ```bash
   kubectl apply -f k8s/ingress-configs/nginx-reference/nginx-config.yaml
   ```

2. **Configure external load balancer** (if needed):
   ```bash
   # For cloud providers, create external load balancer
   # pointing to NGINX ingress controller service
   ```

## Configuration Differences

### ALB vs NGINX Feature Comparison

| Feature | ALB | NGINX |
|---------|-----|--------|
| **SSL Termination** | AWS ACM integration | cert-manager or manual |
| **Health Checks** | Native ALB health checks | NGINX upstream checks |
| **Rate Limiting** | AWS WAF integration | NGINX rate limiting |
| **Authentication** | AWS Cognito/OIDC | NGINX auth modules |
| **Logging** | CloudWatch + S3 | File-based + external |
| **Cost** | Pay per ALB + data | Infrastructure costs only |
| **Performance** | AWS native, auto-scaling | Depends on pod resources |
| **Geographic Restrictions** | AWS WAF | NGINX geo modules |

### URL Routing

Both configurations provide the same external interface:

- **Main UI**: `https://qdrant.db.admin.oriane.xyz/dashboard`
- **API**: `https://api.qdrant.db.admin.oriane.xyz/`
- **gRPC**: `https://grpc.qdrant.db.admin.oriane.xyz/`
- **Metrics**: `https://qdrant.db.admin.oriane.xyz/metrics`

## Monitoring and Troubleshooting

### ALB Monitoring

```bash
# Check ALB status
kubectl get ingress -n qdrant-prod -o wide

# View ALB events
kubectl describe ingress qdrant-alb-ingress -n qdrant-prod

# Check target group health
aws elbv2 describe-target-health --target-group-arn <target-group-arn>

# View ALB logs (if S3 logging enabled)
aws s3 ls s3://oriane-alb-logs/qdrant-prod/
```

### NGINX Monitoring

```bash
# Check NGINX ingress status
kubectl get ingress -n nginx-reference

# View NGINX controller logs
kubectl logs -n ingress-nginx deployment/ingress-nginx-controller

# Check NGINX configuration
kubectl exec -n ingress-nginx deployment/ingress-nginx-controller -- nginx -T
```

## Security Considerations

### ALB Security
- WAF v2 integration for DDoS protection
- Security groups for network-level filtering
- ACM for SSL certificate management
- CloudTrail logging for audit trail

### NGINX Security
- ModSecurity WAF (if enabled)
- Rate limiting configurations
- IP whitelisting/blacklisting
- Custom security headers

## Migration Path

To migrate from NGINX to ALB or vice versa:

1. **Deploy both configurations** in parallel
2. **Test thoroughly** with both ingress controllers
3. **Update DNS** to point to new load balancer
4. **Monitor traffic** during transition
5. **Remove old configuration** after validation

## Cost Optimization

### ALB
- Use target group sticky sessions for gRPC
- Configure appropriate health check intervals
- Enable deletion protection for production

### NGINX
- Right-size ingress controller pods
- Use horizontal pod autoscaling
- Configure resource limits appropriately

## Contact

For questions about this configuration, contact the DevOps team.
