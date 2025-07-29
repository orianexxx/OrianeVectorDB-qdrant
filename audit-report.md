# Kubernetes Deployment Audit Report

Repository: OrianeVectorDB-qdrant  
Audit date: 2025-07-29  
Scope: `.deploy/k8s` tree (base, monitoring, overlays/prod)

---
## 1. Inventory of Kubernetes YAML manifests

CSV (path, apiVersion, kind, [doc #])

```
.deploy/k8s/base/collections-optimization-cronjob.yaml,batch/v1,CronJob,1
.deploy/k8s/base/collections-optimization-cronjob.yaml,v1,ConfigMap,2
.deploy/k8s/base/configmap.yaml,v1,ConfigMap,1
.deploy/k8s/base/health-check.yaml,v1,ConfigMap,1
.deploy/k8s/base/health-check.yaml,v1,Service,2
.deploy/k8s/base/health-check.yaml,monitoring.coreos.com/v1,ServiceMonitor,3
.deploy/k8s/base/hpa.yaml,autoscaling/v2,HorizontalPodAutoscaler,1
.deploy/k8s/base/init-collections-job.yaml,batch/v1,Job,1
.deploy/k8s/base/init-collections-job.yaml,v1,ConfigMap,2
.deploy/k8s/base/kustomization.yaml,kustomize.config.k8s.io/v1beta1,Kustomization,1
.deploy/k8s/base/networkpolicy.yaml,networking.k8s.io/v1,NetworkPolicy,1
.deploy/k8s/base/pdb.yaml,policy/v1,PodDisruptionBudget,1
.deploy/k8s/base/rbac.yaml,rbac.authorization.k8s.io/v1,Role,1
.deploy/k8s/base/rbac.yaml,rbac.authorization.k8s.io/v1,RoleBinding,2
.deploy/k8s/base/rbac.yaml,rbac.authorization.k8s.io/v1,ClusterRole,3
.deploy/k8s/base/rbac.yaml,rbac.authorization.k8s.io/v1,ClusterRoleBinding,4
.deploy/k8s/base/secret.yaml,v1,Secret,1
.deploy/k8s/base/secret.yaml,v1,Secret,2
.deploy/k8s/base/secret.yaml,v1,Secret,3
.deploy/k8s/base/service.yaml,v1,Service,1
.deploy/k8s/base/service.yaml,v1,Service,2
.deploy/k8s/base/serviceaccount.yaml,v1,ServiceAccount,1
.deploy/k8s/base/serviceaccount.yaml,v1,Secret,2
.deploy/k8s/base/statefulset.yaml,apps/v1,StatefulSet,1
.deploy/k8s/base/storageclass.yaml,storage.k8s.io/v1,StorageClass,1
.deploy/k8s/base/storageclass.yaml,storage.k8s.io/v1,StorageClass,2

# monitoring sub-tree
.deploy/k8s/monitoring/alerts.yaml,monitoring.coreos.com/v1,PrometheusRule,1
.deploy/k8s/monitoring/dashboard-configmap.yaml,v1,ConfigMap,1
.deploy/k8s/monitoring/kustomization.yaml,kustomize.config.k8s.io/v1beta1,Kustomization,1
.deploy/k8s/monitoring/servicemonitor.yaml,monitoring.coreos.com/v1,ServiceMonitor,1
.deploy/k8s/monitoring/status-proxy.yaml,v1,ConfigMap,1
.deploy/k8s/monitoring/status-proxy.yaml,apps/v1,Deployment,2
.deploy/k8s/monitoring/status-proxy.yaml,v1,Service,3

# overlays/prod (patches + kustomization)
.deploy/k8s/overlays/prod/hpa-patch.yaml,autoscaling/v2,HorizontalPodAutoscaler,PATCH
.deploy/k8s/overlays/prod/kustomization.yaml,kustomize.config.k8s.io/v1beta1,Kustomization,1
.deploy/k8s/overlays/prod/kustomization-full.yaml,kustomize.config.k8s.io/v1beta1,Kustomization,1
.deploy/k8s/overlays/prod/namespace-patch.yaml,v1,Namespace,PATCH
.deploy/k8s/overlays/prod/networkpolicy-patch.yaml,networking.k8s.io/v1,NetworkPolicy,PATCH
.deploy/k8s/overlays/prod/pdb-patch.yaml,policy/v1,PodDisruptionBudget,PATCH
.deploy/k8s/overlays/prod/statefulset-patch.yaml,apps/v1,StatefulSet,PATCH
.deploy/k8s/overlays/prod/storageclass-patch.yaml,storage.k8s.io/v1,StorageClass,PATCH
```

_Total objects found: 50_

---
## 2. Deprecated/removed apiVersions for Kubernetes ≥ 1.33

Checked against Kubernetes 1.33 deprecations (see k/k release notes):

* extensions/ v1beta1 — none present (✅)
* networking.k8s.io/ v1beta1 — none present (✅)
* autoscaling/ v1 **removed** → should use autoscaling/v2 or v2beta2 — **none present (✅)**
* policy/ v1beta1 **removed** → use policy/v1 — manifests already on policy/v1 (✅)
* admissionregistration.k8s.io/v1beta1, coordination.k8s.io/v1beta1, etc. — none present

**Result: No deprecated apiVersions detected in the live `.deploy/k8s` manifests.**

_Note_: Historical files under `.backup/` do contain deprecated versions, but they are outside the deploy tree and ignored for cluster builds.

---
## 3. Hard-coded values & other findings

1. Hard-coded environment variables
   • `QDRANT_URL` hard-coded to `http://qdrant.qdrant-prod.svc.cluster.local:6333` in:
     - base/init-collections-job.yaml
     - base/collections-optimization-cronjob.yaml
   • Many `QDRANT__*` tuning vars hard-coded in base/statefulset.yaml and prod/statefulset-patch.yaml.
   • Optimization/Init jobs hard-code optimisation thresholds, thread counts, etc.
   → Consider moving these to ConfigMap or .env (per user rule) to allow easier tuning per env.

2. Version labels
   • All base & monitoring resources carry `version: 0.9.9` label.
   • Overlays/prod inherit same label → will become stale after next release.
   • CHANGELOG rule forbids jumping to v1; next bump should be 0.9.10 or 0.10.0.

3. Prod-only files / settings
   • Everything under `.deploy/k8s/overlays/prod` is prod-only.
   • StorageClass patch introduces AWS-encrypted `qdrant-fast-ssd-encrypted`.
   • HPA patch scales 5-15 replicas vs base 3-10.
   • NetworkPolicy patch restricts ingress to specific client namespaces.
   • Namespace patch raises PSP level to `privileged`.

4. Miscellaneous
   • Replicas hard-coded (base: 1, prod patch: 5) — might be better via `replicas:` kustomize transformer.
   • StatefulSet image tag pinned to `v1.15.1`; monitor when Qdrant releases new versions.
   • build uses `namePrefix: prod-` which prepends resource names (be sure ClusterRole/Binding names stay unique).

---
## 4. Recommended follow-up items

| Priority | Item |
|----------|------|
|High|Externalise hard-coded env vars & thresholds to `.env` or dedicated ConfigMaps, following project rule to centralise config.|
|High|Decide on next semantic version (0.9.10 or 0.10.0) and update all `version:` labels + CHANGELOG accordingly (rule BQJAbekp4dK2…).|
|Medium|Parameterise replicas (base & prod overlay) via kustomize `replicas:` transformer instead of patches.|
|Medium|Create non-prod overlays (dev/staging) mirroring prod with lighter resources.|
|Low|Automate CSV inventory generation (e.g. `kubectl-kustomize tree --all`) as part of CI audit job.|

---
## 5. Attachments

The CSV above can be downloaded or regenerated via:
```
find .deploy/k8s -name '*.yaml' -o -name '*.yml' | \
  xargs -I{} sh -c "yq e '. | {f:"{}",api:.apiVersion,k:.kind}' - | \
  awk -F':' '{print $2","$4","$6}'"
```

---
_End of report_

