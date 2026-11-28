#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-canary-demo}"

echo "Rolling back the canary track only..."
kubectl scale deployment/podinfo-canary --replicas=0 -n "$NAMESPACE"

echo "Waiting for canary pods to terminate..."
kubectl wait --for=delete pod -l app=podinfo,track=canary -n "$NAMESPACE" --timeout=90s || true

echo "Confirming stable deployment remains available..."
kubectl rollout status deployment/podinfo-stable -n "$NAMESPACE" --timeout=120s
kubectl wait --for=condition=Available deployment/podinfo-stable -n "$NAMESPACE" --timeout=60s

echo "Canary rolled back; stable track was not changed."
kubectl get deployments,pods,services -n "$NAMESPACE"
