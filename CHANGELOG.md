# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.9.10] - 2025-07-29

### Added
- Centralized secret handling: environment files in `.deploy/env/**` are now the single source of truth for sensitive configuration.

### Changed
- Refactored all helper scripts into a single modular `cli.sh` interface for deployment, management, and testing tasks.
- Production ingress host updated to `qdrant.db.admin.oriane.xyz` (ensure DNS and certificates are updated).

### Removed
- Deprecated standalone scripts: `setup-kind.sh`, `deploy-local.sh`, and `test-qdrant.sh` (functionality moved to `cli.sh`).

## [0.1.0] - 2025-01-24

### Added
- Initial Kubernetes-ready Qdrant vector database deployment
- Basic collections management functionality
- Project documentation and setup instructions

### Infrastructure
- Kubernetes StatefulSet for persistent vector storage
- Service configuration for load balancing
- ConfigMap for environment-specific settings
- Initial project structure and documentation
