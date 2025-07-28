import yaml
import re
import os

repo_root = "/home/quantium/labs/oriane/OrianeVectorDB-qdrant"
kustomize_build_path = os.path.join(repo_root, "tmp/kustomize_prod_build.yaml")
file_dates_path = os.path.join(repo_root, "tmp/file_last_commit_dates.csv")
used_paths_raw_path = os.path.join(repo_root, "tmp/used_paths.raw")

# Load file last commit dates (not used in this step, but kept for consistency)
file_dates = {}
with open(file_dates_path, "r") as f:
    for line in f:
        parts = line.strip().split(",", 1)
        if len(parts) == 2:
            file_dates[parts[0]] = parts[1]

used_files = set()

# Add explicitly known Kustomize files
used_files.add(os.path.join(repo_root, "k8s/overlays/prod/kustomization.yaml"))
used_files.add(os.path.join(repo_root, "k8s/base/kustomization.yaml"))

# Parse kustomize_prod_build.yaml
with open(kustomize_build_path, "r") as f:
    docs = yaml.safe_load_all(f)
    for doc in docs:
        if not doc:
            continue

        kind = doc.get("kind")
        metadata = doc.get("metadata", {})
        name = metadata.get("name")

        # Mark the base K8s YAML files as USED if they appear in the build output
        # This is a heuristic, assuming a direct mapping from base to built output
        if kind and name:
            base_file_map = {
                "ServiceAccount": "serviceaccount.yaml",
                "Role": "rbac.yaml",
                "ClusterRole": "rbac.yaml",
                "RoleBinding": "rbac.yaml",
                "ClusterRoleBinding": "rbac.yaml",
                "StorageClass": "storageclass.yaml",
                "Service": "service.yaml",
                "StatefulSet": "statefulset.yaml",
                "PodDisruptionBudget": "pdb.yaml",
                "HorizontalPodAutoscaler": "hpa.yaml",
                "CronJob": "collections-optimization-cronjob.yaml",
                "Job": "init-collections-job.yaml",
                "NetworkPolicy": "networkpolicy.yaml",
                "PrometheusRule": "alerts.yaml",
                "ServiceMonitor": "servicemonitor.yaml",
            }
            if kind in base_file_map:
                used_files.add(os.path.join(repo_root, "k8s/base", base_file_map[kind]))
            
            # Special handling for ConfigMaps and Secrets that embed file content
            if kind == "ConfigMap":
                if name == "prod-qdrant-config":
                    used_files.add(os.path.join(repo_root, "k8s/base/configmap.yaml"))
                elif name == "prod-collections-optimization-scripts":
                    used_files.add(os.path.join(repo_root, "k8s/base/collections-optimization-cronjob.yaml"))
                    used_files.add(os.path.join(repo_root, "collections/create_collections.py")) 
                elif name == "prod-collections-scripts":
                    used_files.add(os.path.join(repo_root, "k8s/base/init-collections-job.yaml"))
                    used_files.add(os.path.join(repo_root, "collections/create.py"))
                elif name == "prod-qdrant-health-check-config":
                    used_files.add(os.path.join(repo_root, "k8s/base/health-check.yaml"))
            elif kind == "Secret":
                if name == "prod-qdrant-secrets":
                    used_files.add(os.path.join(repo_root, "k8s/base/secret.yaml"))
                elif name == "prod-qdrant-tls":
                    used_files.add(os.path.join(repo_root, "k8s/base/secret.yaml"))
                    used_files.add(os.path.join(repo_root, "certs/oriane-certificate.pem"))
                    used_files.add(os.path.join(repo_root, "certs/oriane-private-key.pem"))
                    used_files.add(os.path.join(repo_root, "certs/oriane-certificate.conf"))
                elif name == "prod-qdrant-ca":
                    used_files.add(os.path.join(repo_root, "k8s/base/secret.yaml"))
                    used_files.add(os.path.join(repo_root, "certs/oriane-certificate.conf"))

        # Check for collection JSON files referenced in init job
        if kind == "Job" and name == "prod-init-collections":
            containers = doc.get("spec", {}).get("template", {}).get("spec", {}).get("containers", [])
            for container in containers:
                command = " ".join(container.get("command", []))
                if "create.py" in command:
                    json_files = re.findall(r'/configs/([a-zA-Z_]+\.json)', command)
                    for json_file in json_files:
                        used_files.add(os.path.join(repo_root, "collections", json_file))

# Add root-level files that are always "USED" as per user request
used_files.add(os.path.join(repo_root, ".env.eks"))
used_files.add(os.path.join(repo_root, ".env.k8s"))
used_files.add(os.path.join(repo_root, ".env.sample"))
used_files.add(os.path.join(repo_root, "CHANGELOG.md"))
used_files.add(os.path.join(repo_root, "README.md"))
used_files.add(os.path.join(repo_root, "cli.sh"))
used_files.add(os.path.join(repo_root, "deploy-prod.sh"))
used_files.add(os.path.join(repo_root, "deploy-dev.sh"))

# Add monitoring files explicitly as per user request
used_files.add(os.path.join(repo_root, "k8s/monitoring/alerts.yaml"))
used_files.add(os.path.join(repo_root, "k8s/monitoring/servicemonitor.yaml"))
used_files.add(os.path.join(repo_root, "k8s/monitoring/grafana-dashboard.json"))
used_files.add(os.path.join(repo_root, "k8s/monitoring/grafana-import-payload.json"))
used_files.add(os.path.join(repo_root, "k8s/monitoring/kustomization.yaml"))
used_files.add(os.path.join(repo_root, "k8s/monitoring/status-proxy.yaml"))
used_files.add(os.path.join(repo_root, "k8s/monitoring/DEPLOYMENT.md"))
used_files.add(os.path.join(repo_root, "k8s/monitoring/README.md"))
used_files.add(os.path.join(repo_root, "grafana-values.yaml"))
used_files.add(os.path.join(repo_root, "prometheus-values.yaml"))
used_files.add(os.path.join(repo_root, "prometheus-proxy.yaml"))
used_files.add(os.path.join(repo_root, "monitoring-ingress.yaml"))
used_files.add(os.path.join(repo_root, "monitoring-ingress-fixed.yaml"))
used_files.add(os.path.join(repo_root, "monitoring-ingress-nginx.yaml"))


# Write the raw list of identified used files
with open(used_paths_raw_path, "w") as f:
    for fpath in sorted(list(used_files)):
        f.write(f"{fpath}\n")

print(f"Identified {len(used_files)} potential USED files. Raw list saved to {used_paths_raw_path}")
