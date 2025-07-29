# OrianeVectorDB-qdrant

Oriane's Vector DB with Kubernetes and optional GPU configuration for scaling massive datasets. A production-ready Qdrant vector database deployment with comprehensive monitoring, security, and high availability features.

## Features

- **High Availability**: Multi-replica StatefulSet with pod anti-affinity
- **Scalability**: Horizontal Pod Autoscaler and performance tuning
- **Security**: mTLS encryption, Pod Security Standards, and RBAC
- **Monitoring**: Prometheus metrics with Grafana dashboards
- **Persistence**: Fast SSD storage with automated backups
- **Multi-Environment**: Development and production configurations
- **GPU Support**: Optional GPU acceleration for vector operations

## Quick Start

### Prerequisites

- Kubernetes cluster (1.24+)
- kubectl configured
- Helm (for monitoring stack)
- At least 16GB RAM and 8 CPU cores across nodes

### Deployment Options

#### 1. Quick Development Setup

```bash
# Clone the repository
git clone https://github.com/your-org/OrianeVectorDB-qdrant.git
cd OrianeVectorDB-qdrant

# Deploy to development environment
kubectl apply -k .deploy/k8s/overlays/dev/

# Access via port-forward
kubectl port-forward -n oriane-dev svc/dev-qdrant-service 6333:6333
```

#### 2. Production Deployment

```bash
# Deploy to production environment
kubectl apply -k .deploy/k8s/overlays/prod/

# Verify deployment
kubectl get pods -n oriane-system -l app=oriane-vectordb
```

<!-- Removed outdated Kind cluster scripts section -->

```bash
# Setup local Kind cluster with optimized configuration
./k8s/scripts/setup-kind.sh

# Deploy and test
./k8s/scripts/deploy-local.sh
./k8s/scripts/test-qdrant.sh
```

#### Migration (0.9.x → 0.9.10)

> **Why?** The 0.9.10 release introduces a streamlined script layout, revamped secret management, and a new production host name. Follow the steps below when upgrading an existing deployment.

1. **Scripts** – Replace any direct calls to legacy shell helpers (`setup-kind.sh`, `deploy-local.sh`, `test-qdrant.sh`, etc.) with the new unified `./cli.sh` interface.  All previous functionality is available through sub-commands (run `./cli.sh --help`).
2. **Secrets** – Kubernetes Secrets are now generated from the consolidated `.deploy/env/**` files.  Remove any pre-existing `k8s/secrets/*.yaml` from your cluster or overlays to prevent drift.
3. **Ingress Host** – The production host moved to `qdrant.db.admin.oriane.xyz`.  Update:
   - DNS A/AAAA records or CNAME
   - TLS certificates/Issuer configuration
   - Client applications pointing to the old host
4. **Helm/CRDs** – No changes required; chart values remain backward-compatible.

After applying the updates, run a rolling restart to pick up the new configuration:

```bash
kubectl rollout restart statefulset/qdrant -n oriane-system
```

## Access the Service

#### Local (port-forward)

- **REST API**: `http://localhost:6333`
- **gRPC API**: `localhost:6334`
- **Web UI**: `http://localhost:6333/dashboard`
- **Metrics**: `http://localhost:6333/metrics`

#### Production (public HTTPS)

- **REST API**: `https://qdrant.db.admin.oriane.xyz/`
- **Web UI**: `https://qdrant.db.admin.oriane.xyz/dashboard`
- **Metrics**: `https://qdrant.db.admin.oriane.xyz/metrics`
- **Grafana**: `https://qdrant.db.admin.oriane.xyz/grafana`
- **Prometheus**: `https://qdrant.db.admin.oriane.xyz/prometheus`
- **Status**: `https://qdrant.db.admin.oriane.xyz/status`

## Further Documentation

See `.deploy/README.md` for complete deployment, scaling, and troubleshooting guides specific to the current Kustomize-based layout.

- **[Deployment Guide](DEPLOYMENT.md)** - Complete deployment instructions
- **[Scaling Guide](SCALING.md)** - Performance tuning and scaling
- **[Troubleshooting](TROUBLESHOOTING.md)** - Common issues and solutions
- **[Migration Guide](MIGRATION.md)** - Migration from Docker Compose
- **[Monitoring](k8s/monitoring/README.md)** - Monitoring and alerting setup
- **[Security](k8s/base/SECURITY.md)** - Security configuration details

## Development Overlay

The repository now ships with a lightweight development overlay located at `/home/quantium/labs/oriane/OrianeVectorDB-qdrant/.deploy/k8s/overlays/dev`. It is tuned for local clusters with:

- 1 replica
- 256 Mi memory / 100 m CPU per pod
- 5 Gi persistent volume claim

Environment variables reside in `.deploy/env/dev/` and are split into the same files as production:

- `.env` – shared defaults
- `.env.k8s` – Kubernetes-specific settings
- `.env.eks` – AWS-specific settings

Apply the development overlay with:

```bash
kubectl apply -k .deploy/k8s/overlays/dev
```

## Architecture

```
┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐
│   qdrant-0      │  │   qdrant-1      │  │   qdrant-2      │
│   (Primary)     │  │   (Replica)     │  │   (Replica)     │
└─────────────────┘  └─────────────────┘  └─────────────────┘
         │                     │                     │
         └─────────────────────┼─────────────────────┘
                               │
                    ┌─────────────────┐
                    │   Load Balancer │
                    │   (Service)     │
                    └─────────────────┘
                               │
                    ┌─────────────────┐
                    │   Ingress       │
                    │   (SSL/TLS)     │
                    └─────────────────┘
```

## Performance

**Expected Performance (3-node cluster)**:
- **Search**: 5000+ ops/sec (1536d vectors)
- **Insert**: 2000+ ops/sec with batching
- **P95 Latency**: <20ms for search operations
- **Storage**: Up to 10M+ vectors per node

### Render Manifests (dry-run)

```bash
# Development overlay
kustomize build .deploy/k8s/overlays/dev

# Production overlay
kustomize build .deploy/k8s/overlays/prod
```

<!-- Removed Quick Commands section referencing legacy scripts -->

```bash
# Scale deployment
kubectl scale statefulset qdrant -n oriane-system --replicas=5

# Check cluster status
kubectl exec -n oriane-system qdrant-0 -- curl -s localhost:6333/cluster

# View logs
kubectl logs -n oriane-system -l app=oriane-vectordb -f

# Backup data

# Run performance tests
```

## Development

```bash
# One-line dev deployment
NONINTERACTIVE=1 ./cli.sh --env=dev
```

## Contributors

Contributors: Alex Colls
