#!/bin/bash

# Create Kubernetes secrets for Qdrant cluster authentication and TLS
# This script should be run from the k8s/secrets directory

set -e

SECRETS_DIR="/home/quantium/labs/oriane/OrianeVectorDB-qdrant/k8s/secrets"
cd "$SECRETS_DIR"

echo "Creating Kubernetes secrets for Qdrant cluster..."

# Read generated credentials
CLUSTER_TOKEN=$(cat cluster-auth-token.txt)
API_KEY=$(cat qdrant-api-key.txt)
JWT_SECRET=$(cat jwt-secret.txt)

# Create the main qdrant-secrets secret
echo "Creating qdrant-secrets secret..."
kubectl create secret generic qdrant-secrets \
  --namespace=oriane-system \
  --from-literal=cluster-auth-token="$CLUSTER_TOKEN" \
  --from-literal=qdrant-api-key="$API_KEY" \
  --from-literal=jwt-secret="$JWT_SECRET" \
  --dry-run=client -o yaml | kubectl apply -f -

# Add labels to the secret
kubectl label secret qdrant-secrets \
  --namespace=oriane-system \
  app=oriane-vectordb \
  component=qdrant \
  version=0.9.9 \
  --overwrite

echo "Creating qdrant-tls secret for mTLS communication..."
kubectl create secret tls qdrant-tls \
  --namespace=oriane-system \
  --cert=tls.crt \
  --key=tls.key \
  --dry-run=client -o yaml | kubectl apply -f -

# Add the CA certificate to the TLS secret
kubectl patch secret qdrant-tls \
  --namespace=oriane-system \
  --patch="{\"data\":{\"ca.crt\":\"$(base64 -w 0 ca.crt)\"}}"

# Add labels and annotations to the TLS secret
kubectl label secret qdrant-tls \
  --namespace=oriane-system \
  app=oriane-vectordb \
  component=qdrant \
  version=0.9.9 \
  --overwrite

kubectl annotate secret qdrant-tls \
  --namespace=oriane-system \
  security.oriane.io/tls-type="mtls" \
  security.oriane.io/description="mTLS certificates for Qdrant inter-node communication" \
  --overwrite

# Create a separate CA secret for easier management
echo "Creating qdrant-ca secret..."
kubectl create secret generic qdrant-ca \
  --namespace=oriane-system \
  --from-file=ca.crt=ca.crt \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl label secret qdrant-ca \
  --namespace=oriane-system \
  app=oriane-vectordb \
  component=qdrant \
  version=0.9.9 \
  security.oriane.io/type=ca-certificate \
  --overwrite

echo "✅ Successfully created all secrets:"
echo "  - qdrant-secrets (cluster auth token, API key, JWT secret)"
echo "  - qdrant-tls (TLS certificate, key, and CA for mTLS)"
echo "  - qdrant-ca (Certificate Authority for verification)"

echo ""
echo "🔐 Security Information:"
echo "  - Cluster authentication token: $(echo $CLUSTER_TOKEN | head -c 16)..."
echo "  - API key: $(echo $API_KEY | head -c 16)..."
echo "  - JWT secret: [64-character base64 encoded secret]"
echo "  - TLS certificates valid for 365 days"
echo "  - CA certificate valid for 10 years"

echo ""
echo "📋 Verify secrets:"
echo "  kubectl get secrets -n oriane-system | grep qdrant"
echo "  kubectl describe secret qdrant-secrets -n oriane-system"
echo "  kubectl describe secret qdrant-tls -n oriane-system"
