# AWS Application Load Balancer Ingress Configuration

## Changes Made

The Ingress configuration has been updated to use AWS Application Load Balancer (ALB) instead of nginx. Here are the key changes:

### 1. ALB Annotations Added
- `kubernetes.io/ingress.class: alb` - Specifies ALB as the ingress controller
- `alb.ingress.kubernetes.io/scheme: internet-facing` - Makes the ALB internet-facing for public access
- `alb.ingress.kubernetes.io/target-type: ip` - Uses IP targeting mode for better performance with pods

### 2. SSL/TLS Configuration
- `alb.ingress.kubernetes.io/ssl-redirect: "443"` - Redirects HTTP to HTTPS
- `alb.ingress.kubernetes.io/certificate-arn` - Uses ACM certificate for SSL termination
- `alb.ingress.kubernetes.io/listen-ports` - Configures both HTTP (80) and HTTPS (443) listeners

### 3. Health Check Configuration
- Configured appropriate health check settings for each service
- HTTP health checks on the main service port (6333) and gRPC port (6334)

### 4. Domain Changes
- Replaced `.local` domains with `yourdomain.com` placeholders
- Updated hosts: `qdrant.yourdomain.com`, `api.qdrant.yourdomain.com`, `grpc.qdrant.yourdomain.com`

## Required Customizations

### 1. Update Certificate ARN
Replace the placeholder certificate ARN in both ingresses:
```yaml
alb.ingress.kubernetes.io/certificate-arn: "arn:aws:acm:REGION:ACCOUNT:certificate/CERTIFICATE_ID"
```

**To get your certificate ARN:**
```bash
aws acm list-certificates --region YOUR_REGION
```

### 2. Update Security Groups
Replace the placeholder security group:
```yaml
alb.ingress.kubernetes.io/security-groups: "sg-xxxxxxxxx"
```

**To get your security group ID:**
```bash
aws ec2 describe-security-groups --region YOUR_REGION
```

### 3. Update Subnets
Replace the placeholder subnets:
```yaml
alb.ingress.kubernetes.io/subnets: "subnet-xxxxxxxxx,subnet-yyyyyyyyy"
```

**To get your subnet IDs:**
```bash
aws ec2 describe-subnets --region YOUR_REGION --filters "Name=state,Values=available"
```

### 4. Update Domain Names
Replace `yourdomain.com` with your actual domain:
- `qdrant.yourdomain.com` → `qdrant.youractualdomain.com`
- `api.qdrant.yourdomain.com` → `api.qdrant.youractualdomain.com`  
- `grpc.qdrant.yourdomain.com` → `grpc.qdrant.youractualdomain.com`

## Prerequisites

### 1. AWS Load Balancer Controller
Ensure the AWS Load Balancer Controller is installed in your cluster:
```bash
kubectl apply -k "github.com/aws/eks-charts/stable/aws-load-balancer-controller/crds?ref=master"
helm repo add eks https://aws.github.io/eks-charts
helm install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName=YOUR_CLUSTER_NAME \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller
```

### 2. DNS Configuration
Configure your DNS to point the domains to the ALB:
1. Deploy the ingress
2. Get the ALB DNS name: `kubectl get ingress qdrant-ingress -n oriane-system`
3. Create CNAME records in your DNS provider pointing your domains to the ALB DNS name

### 3. ACM Certificate
Create or import an SSL certificate in AWS Certificate Manager for your domains:
```bash
aws acm request-certificate \
  --domain-name "*.yourdomain.com" \
  --subject-alternative-names "yourdomain.com" \
  --validation-method DNS \
  --region YOUR_REGION
```

## Testing the Configuration

1. Apply the updated ingress:
```bash
kubectl apply -f k8s/base/ingress.yaml
```

2. Check the ingress status:
```bash
kubectl get ingress -n oriane-system
kubectl describe ingress qdrant-ingress -n oriane-system
```

3. Test the endpoints:
```bash
curl -k https://qdrant.yourdomain.com/
curl -k https://api.qdrant.yourdomain.com/
```

## Security Considerations

1. **Security Groups**: Ensure your security group allows traffic on ports 80 and 443 from the internet
2. **Network ACLs**: Verify that your subnet's network ACLs allow the required traffic
3. **WAF**: Consider adding AWS WAF for additional protection
4. **Access Logging**: Enable ALB access logging for monitoring and troubleshooting

## Troubleshooting

1. **Ingress not creating ALB**: Check AWS Load Balancer Controller logs
2. **SSL certificate issues**: Verify the certificate ARN and ensure it covers your domains
3. **503 errors**: Check that target groups are healthy and pods are running
4. **DNS resolution**: Verify DNS records point to the correct ALB DNS name
