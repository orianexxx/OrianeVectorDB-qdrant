# OrianeVectorDB Deployment

This directory contains all Kubernetes deployment configurations for the OrianeVectorDB Qdrant vector database, organized using Kustomize for environment-specific customizations.

## 📁 Directory Structure

```
.deploy/
├── k8s/                          # Main Kubernetes configurations
│   ├── base/                     # Shared base configurations
│   │   ├── statefulset.yaml      # Qdrant StatefulSet
│   │   ├── service.yaml          # Qdrant services (headless + ClusterIP)
│   │   ├── configmap.yaml        # Application configuration
│   │   ├── secret.yaml           # Secrets (API keys, TLS certs)
│   │   ├── hpa.yaml             # Horizontal Pod Autoscaler
│   │   ├── rbac.yaml            # Role-based access control
│   │   ├── serviceaccount.yaml   # Service account
│   │   ├── storageclass.yaml     # Storage class definitions
│   │   ├── networkpolicy.yaml    # Network policies
│   │   ├── pdb.yaml             # Pod Disruption Budget
│   │   ├── health-check.yaml     # Health check configurations
│   │   ├── init-collections-job.yaml      # Collection initialization
│   │   ├── collections-optimization-cronjob.yaml  # Optimization jobs
│   │   └── kustomization.yaml   # Base kustomization
│   ├── overlays/                 # Environment-specific customizations
│   │   ├── dev/                  # Development environment
│   │   │   ├── kustomization.yaml
│   │   │   ├── dev-qdrant-service.yaml
│   │   │   ├── statefulset-patch.yaml
│   │   │   ├── hpa-patch.yaml
│   │   │   └── alb-production-ingress.yaml
│   │   └── prod/                 # Production environment
│   │       ├── kustomization.yaml
│   │       ├── statefulset-patch.yaml
│   │       ├── hpa-patch.yaml
│   │       ├── namespace-patch.yaml
│   │       ├── networkpolicy-patch.yaml
│   │       ├── pdb-patch.yaml
│   │       └── storageclass-patch.yaml
│   ├── monitoring/               # Monitoring stack
│   │   ├── alerts.yaml          # Prometheus alerting rules
│   │   ├── dashboard-configmap.yaml  # Grafana dashboard config
│   │   ├── grafana-dashboard.json    # Dashboard definition
│   │   ├── grafana-import-payload.json
│   │   ├── servicemonitor.yaml  # Service monitoring
│   │   ├── status-proxy.yaml    # Status proxy service
│   │   └── kustomization.yaml
│   └── ingress/                 # Ingress configurations (empty)
├── env/                          # Environment-specific configs (empty)
├── certs/                        # Certificate management
│   ├── oriane-cert.sh           # Certificate generation script
│   ├── oriane-certificate.conf  # Certificate configuration
│   └── generated/               # Generated certificates
├── install.sh                    # System dependency installer
└── README.md                    # This file
```

## 🏗️ Architecture Overview

### Kustomize Structure

This deployment follows the Kustomize pattern with:

- **Base**: Shared, environment-agnostic configurations
- **Overlays**: Environment-specific customizations (dev/prod)

### Key Components

#### Base Resources (`k8s/base/`)

- **StatefulSet**: Qdrant database with persistent storage
- **Services**: Headless service for StatefulSet + ClusterIP for API access
- **RBAC**: Role-based access control for security
- **Storage**: Storage classes for different cloud providers
- **Monitoring**: Health checks and metrics collection
- **Jobs**: Collection initialization and optimization

#### Environment Overlays

##### Development (`k8s/overlays/dev/`)

- **Replicas**: 1 instance
- **Resources**: Lower limits (250m CPU, 512Mi memory)
- **Scaling**: 1-2 replicas
- **Service**: Simple ClusterIP service
- **Ingress**: ALB with dev domain

##### Production (`k8s/overlays/prod/`)

- **Replicas**: 5 instances
- **Resources**: Higher limits (500m CPU, 1Gi memory)
- **Scaling**: 3-10 replicas
- **Security**: Enhanced network policies
- **Availability**: Pod Disruption Budget
- **Storage**: Production storage classes

## 🚀 Quick Start

### Prerequisites

```bash
# Install dependencies
sudo ./install.sh

# Ensure kubectl is configured
kubectl cluster-info
```

### Render Manifests (dry-run)

```bash
# Development overlay
kustomize build .deploy/k8s/overlays/dev

# Production overlay
kustomize build .deploy/k8s/overlays/prod
```

### Development Deployment

```bash
# Deploy to development environment
kubectl apply -k k8s/overlays/dev/

# Check deployment status
kubectl get pods -n qdrant-dev
kubectl get services -n qdrant-dev
```

### Production Deployment

```bash
# Deploy to production environment
kubectl apply -k k8s/overlays/prod/

# Check deployment status
kubectl get pods -n qdrant-prod
kubectl get services -n qdrant-prod
```

## 🔧 Configuration

### Environment Variables

Key environment variables are sourced from the environment-specific `.env` files located under `./env/`.
These files are turned into a ConfigMap **qdrant-env** and a Secret **qdrant-env** by the `configMapGenerator` and `secretGenerator` blocks in each overlay’s `kustomization.yaml`.
The StatefulSet then imports them via `envFrom`, so you only need to edit the corresponding `.env` files per environment.

### Secrets

Required secrets (configured in `base/secret.yaml`):

- `qdrant-secrets`: API keys and authentication
- `qdrant-tls`: TLS certificates
- `qdrant-ca`: Certificate authority

### Storage

- **Development**: Uses default storage class
- **Production**: Uses fast SSD storage class with replication

## 📊 Monitoring

### Metrics

- **Prometheus**: Service monitoring via ServiceMonitor
- **Grafana**: Pre-configured dashboards for Qdrant metrics
- **Alerts**: CPU, memory, and availability alerts

### Health Checks

- **Liveness**: HTTP probe on `/api` endpoint
- **Readiness**: HTTP probe on `/api` endpoint
- **Startup**: HTTP probe on `/api` endpoint

## 🔒 Security

### Network Policies

- **Development**: Basic network isolation
- **Production**: Enhanced network policies with ingress/egress rules

### RBAC

- **Service Account**: `qdrant-sa` with minimal required permissions
- **Roles**: Namespace-scoped roles for Qdrant operations
- **Cluster Roles**: Cross-namespace service discovery

### Pod Security

- **Non-root**: Runs as user 1000
- **Read-only**: Root filesystem is read-only where possible
- **Capabilities**: Dropped all capabilities

## 🛠️ Maintenance

### Scaling

```bash
# Scale development environment
kubectl scale statefulset dev-qdrant -n qdrant-dev --replicas=2

# Scale production environment
kubectl scale statefulset prod-qdrant -n qdrant-prod --replicas=7
```

### Updates

```bash
# Update image version in kustomization.yaml
# Then apply changes
kubectl apply -k k8s/overlays/dev/
kubectl apply -k k8s/overlays/prod/
```

### Troubleshooting

```bash
# Check pod logs
kubectl logs -n qdrant-dev dev-qdrant-0

# Check service endpoints
kubectl get endpoints -n qdrant-dev

# Check events
kubectl get events -n qdrant-dev --sort-by='.lastTimestamp'
```

## 📝 Notes

### Recent Changes

- **Reorganized**: Moved from separate dev/prod directories to proper Kustomize structure
- **Cleaned**: Removed duplicate and unused files
- **Fixed**: Resolved namespace conflicts in base resources
- **Optimized**: Environment-specific resource configurations

### Best Practices

- Base resources contain no hardcoded namespaces
- Environment-specific configurations are in overlays
- Monitoring is shared across environments
- Security policies are environment-appropriate

### Dependencies

- **Kubernetes**: 1.20+
- **Kustomize**: 4.0+
- **kubectl**: Latest version
- **AWS Load Balancer Controller**: For ALB ingress
- **cert-manager**: For TLS certificates

## 🤝 Contributing

When making changes:

1. Update base resources for shared changes
2. Update overlay resources for environment-specific changes
3. Test both dev and prod overlays
4. Update this README if structure changes

## 📞 Support

For deployment issues:

1. Check pod logs and events
2. Verify secrets and configmaps
3. Test Kustomize builds: `kustomize build .deploy/k8s/overlays/dev` `kustomize build .deploy/k8s/overlays/prod`
4. Review network policies and RBAC
