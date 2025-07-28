#!/bin/bash

# Quick Oriane VectorDB Endpoint Check
# This script provides a fast overview of available public endpoints

NAMESPACE="oriane-system"

echo "🔍 Oriane VectorDB Quick Endpoint Check"
echo "========================================"

# Check LoadBalancer services
echo "📡 LoadBalancer Services:"
kubectl get services -n "$NAMESPACE" --no-headers 2>/dev/null | while read -r line; do
    name=$(echo "$line" | awk '{print $1}')
    type=$(echo "$line" | awk '{print $2}')
    external_ip=$(echo "$line" | awk '{print $4}')
    ports=$(echo "$line" | awk '{print $5}')
    
    if [[ "$type" == "LoadBalancer" ]]; then
        if [[ "$external_ip" == "<pending>" ]]; then
            echo "   ❌ $name: Pending"
        else
            echo "   ✅ $name: $external_ip"
            if [[ "$name" == *"qdrant"* ]]; then
                if [[ "$external_ip" == *"amazonaws.com"* ]]; then
                    echo "      🌐 Access: https://$external_ip"
                fi
            fi
        fi
    fi
done

echo

# Check Ingress
echo "🚪 Ingress Resources:"
kubectl get ingress -n "$NAMESPACE" --no-headers 2>/dev/null | while read -r line; do
    name=$(echo "$line" | awk '{print $1}')
    hosts=$(echo "$line" | awk '{print $3}')
    address=$(echo "$line" | awk '{print $4}')
    
    if [[ "$address" == "<none>" ]] || [[ -z "$address" ]]; then
        echo "   ❌ $name: No address assigned"
    else
        echo "   ✅ $name: $address"
        echo "      🌐 Hosts: $hosts"
    fi
done

echo

# Quick pod health check
echo "🏃 Pod Status:"
ready_pods=$(kubectl get pods -n "$NAMESPACE" -l app=oriane-vectordb --no-headers 2>/dev/null | grep "Running" | wc -l)
total_pods=$(kubectl get pods -n "$NAMESPACE" -l app=oriane-vectordb --no-headers 2>/dev/null | wc -l)

if [ "$total_pods" -gt 0 ]; then
    echo "   📊 Qdrant Pods: $ready_pods/$total_pods ready"
    if [ "$ready_pods" -eq "$total_pods" ]; then
        echo "   ✅ All pods healthy"
    else
        echo "   ⚠️  Some pods not ready"
    fi
else
    echo "   ❌ No Qdrant pods found"
fi

echo
echo "💡 For detailed analysis, run:"
echo "   ./get-public-endpoints.sh"
