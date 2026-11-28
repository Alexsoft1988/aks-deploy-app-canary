#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-canary-demo-agc}"

if ! kubectl get deployment rollouts-demo-stable -n "$NAMESPACE" >/dev/null 2>&1; then
  echo "Stable deployment does not exist in namespace $NAMESPACE; nothing to roll back."
  exit 0
fi

echo "Routing 100% of traffic to stable..."
if kubectl get traefikservice rollouts-demo-split -n "$NAMESPACE" >/dev/null 2>&1; then
  kubectl patch traefikservice rollouts-demo-split -n "$NAMESPACE" --type=merge \
    -p '{"spec":{"weighted":{"services":[{"name":"rollouts-demo-stable","kind":"Service","port":80,"weight":100},{"name":"rollouts-demo-canary","kind":"Service","port":80,"weight":0}]}}}'
else
  echo "TraefikService is not present; skipping traffic weight patch."
fi

if kubectl get deployment rollouts-demo-canary -n "$NAMESPACE" >/dev/null 2>&1; then
  echo "Scaling canary down..."
  kubectl scale deployment/rollouts-demo-canary --replicas=0 -n "$NAMESPACE"
fi

echo "Confirming stable deployment remains available..."
kubectl rollout status deployment/rollouts-demo-stable -n "$NAMESPACE" --timeout=120s
kubectl wait --for=condition=Available deployment/rollouts-demo-stable -n "$NAMESPACE" --timeout=60s

echo "Rollback complete: stable=100%, canary=0%."
kubectl get deployments,pods,services -n "$NAMESPACE"
kubectl get traefikservice rollouts-demo-split -n "$NAMESPACE" || true
