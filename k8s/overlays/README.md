# Kustomize Overlays for Oriane VectorDB

This directory contains environment-specific configurations using Kustomize overlays for the Oriane VectorDB (Qdrant) deployment.

## Directory Structure

```
k8s/
├── base/                      # Base Kubernetes manifests
│   ├── kustomization.yaml     # Base kustomization configuration
│   └── *.yaml                 # Base resource manifests
└── overlays/
    ├── dev/                   # Development environment overlay
    │   ├── kustomization.yaml
    │   ├── statefulset-patch.yaml
    │   └── service-patch.yaml
    └── prod/                  # Production environment overlay
        ├── kustomization.yaml
        ├── statefulset-patch.yaml
        └── storageclass-patch.yaml
```

## Environment Configurations

### Development Overlay (`k8s/overlays/dev/`)

Configured for local development and testing with Kind clusters:

- **Resources**: Reduced resource requests (1Gi memory, 0.5 CPU)
- **Replicas**: Single replica for testing
- **Service**: NodePort service for Kind cluster access
- **Storage**: Generic storage class with 20Gi capacity
- **Logging**: DEBUG level for detailed troubleshooting
- **Clustering**: Disabled for single replica setup

**NodePort Access:**
- HTTP API: `localhost:30333`
- gRPC API: `localhost:30334`
- Metrics: `localhost:30090`

### Production Overlay (`k8s/overlays/prod/`)

Configured for production deployment with high availability:

- **Resources**: Enhanced resources (8Gi memory, 4 CPU)
- **Replicas**: 5 base replicas for high availability
- **Storage**: Encrypted storage class with 200Gi capacity
- **Logging**: INFO level for production
- **Clustering**: Enabled for multi-node setup
- **Node Affinity**: Prefers high-memory production nodes

## Usage

### Deploy to Development

```bash
# Apply development configuration
kubectl apply -k k8s/overlays/dev/

# Or build and preview first
kubectl kustomize k8s/overlays/dev/

# Port forward for local access (alternative to NodePort)
kubectl port-forward -n oriane-dev svc/dev-qdrant-service 6333:6333
```

### Deploy to Production

```bash
# Apply production configuration
kubectl apply -k k8s/overlays/prod/

# Or build and preview first
kubectl kustomize k8s/overlays/prod/
```

### Verify Deployments

```bash
# Check development deployment
kubectl get all -n oriane-dev -l app=oriane-vectordb

# Check production deployment
kubectl get all -n oriane-system -l app=oriane-vectordb
```

## Customization

### Adding New Environments

1. Create a new directory under `overlays/` (e.g., `staging`)
2. Create a `kustomization.yaml` file referencing the base
3. Add environment-specific patches as needed
4. Update namespace and labels accordingly

### Modifying Resources

- **Base resources**: Edit files in `k8s/base/`
- **Environment-specific**: Create or modify patch files in the respective overlay directory

### Storage Classes

The production overlay includes encrypted storage classes for multiple cloud providers:
- AWS: `qdrant-fast-ssd-encrypted`
- GCP: `qdrant-fast-ssd-encrypted-gcp`
- Azure: `qdrant-fast-ssd-encrypted-azure`

Update the KMS key IDs and encryption settings according to your cloud provider configuration.

## Best Practices

1. **Always preview changes** using `kubectl kustomize` before applying
2. **Test in development** before promoting to production
3. **Keep sensitive data** in Kubernetes secrets, not in patch files
4. **Use version tags** for container images in production
5. **Monitor resource usage** and adjust requests/limits as needed

## Troubleshooting

### Development Issues

- Ensure Kind cluster has sufficient resources allocated
- Check NodePort accessibility: `kubectl get svc -n oriane-dev`
- Review logs: `kubectl logs -n oriane-dev -l app=oriane-vectordb`

### Production Issues

- Verify node affinity rules match your cluster setup
- Check storage class availability and encryption configuration
- Monitor cluster autoscaling if using managed Kubernetes services
- Review HPA and PDB configurations for scaling behavior
