#!/bin/bash

set -e

echo "🚀 Deploying Clean Qdrant Setup for Billions of Images..."

# Apply resources in order
echo "📝 Applying ConfigMap..."
kubectl apply -f k8s/base/configmap.yaml

echo "🔧 Applying Services..."
kubectl apply -f k8s/base/service-clean.yaml

echo "📊 Applying StatefulSet..."
kubectl apply -f k8s/base/statefulset-clean.yaml

echo "🔄 Applying HPA..."
kubectl apply -f k8s/base/hpa-clean.yaml

echo "🌐 Applying Ingress..."
kubectl apply -f k8s/base/ingress-clean.yaml

echo "⏳ Waiting for pods to be ready..."
kubectl wait --for=condition=ready pod -l app=qdrant -n qdrant-prod --timeout=300s

echo "✅ Deployment complete!"
echo ""
echo "📋 Deployment Status:"
kubectl get pods,svc,ingress,hpa -n qdrant-prod

echo ""
echo "🔗 Access URLs (once DNS is configured):"
echo "  Dashboard: https://qdrant.db.admin.oriane.xyz/dashboard"
echo "  API: https://api.qdrant.db.admin.oriane.xyz"
echo "  Metrics: https://qdrant.db.admin.oriane.xyz/metrics"
echo "  gRPC: grpc.qdrant.db.admin.oriane.xyz:443"

echo ""
echo "📈 To scale manually:"
echo "  kubectl scale statefulset qdrant --replicas=5 -n qdrant-prod"

echo ""
echo "🏥 To check health:"
echo "  kubectl port-forward svc/qdrant-service 6333:6333 -n qdrant-prod"
echo "  curl http://localhost:6333"
