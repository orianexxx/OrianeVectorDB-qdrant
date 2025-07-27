# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Production-ready Kubernetes deployment configuration
- High availability StatefulSet with multi-replica setup
- Comprehensive monitoring with Prometheus and Grafana
- Security features including mTLS encryption and Pod Security Standards
- Horizontal Pod Autoscaler for dynamic scaling
- Environment-specific configurations (dev/prod)
- GPU support for vector operations
- Automated backup and restoration scripts
- Performance testing and benchmarking tools
- Network policies for enhanced security
- Service mesh integration with Ingress
- Documentation for deployment, scaling, and troubleshooting
- External HTTPS ingress via AWS ALB with ACM certificate
- Unified public endpoints:
  - `/` (Qdrant REST API)
  - `/dashboard` (Qdrant UI)
  - `/metrics` (Qdrant Prometheus metrics)
  - `/grafana` (Grafana dashboards)
  - `/prometheus` (Prometheus UI)
  - `/status` (healthcheck)
- Automated TLS redirect and SSL termination on ALB

### Changed
- Restructured project for Kubernetes-native deployment
- Moved from development context files to production-ready configuration
- Updated collections management for scalable operations
- Switched monitoring endpoints to sub-path routing behind single ALB
- Updated ingress manifests with certificate ARN annotations

### Removed
- Development context files and sample data
- Local development search utilities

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
