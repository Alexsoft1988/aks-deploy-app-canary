#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-canary-demo}"
STABLE_URL="${STABLE_URL:-http://podinfo-stable.${NAMESPACE}.svc.cluster.local/readyz}"
CANARY_URL="${CANARY_URL:-http://podinfo-canary.${NAMESPACE}.svc.cluster.local/readyz}"
PUBLIC_URL="${PUBLIC_URL:-}"

echo "Checking stable deployment rollout..."
kubectl rollout status deployment/podinfo-stable -n "$NAMESPACE" --timeout=120s
kubectl wait --for=condition=Available deployment/podinfo-stable -n "$NAMESPACE" --timeout=60s

echo "Checking canary deployment rollout..."
kubectl rollout status deployment/podinfo-canary -n "$NAMESPACE" --timeout=120s
kubectl wait --for=condition=Available deployment/podinfo-canary -n "$NAMESPACE" --timeout=60s

echo "Checking stable endpoint from inside the cluster..."
kubectl run canary-check-stable -n "$NAMESPACE" --image=curlimages/curl:8.10.1 --restart=Never --rm -i --quiet -- \
  --fail --silent --show-error --max-time 10 "$STABLE_URL"

echo "Checking canary endpoint from inside the cluster..."
kubectl run canary-check-canary -n "$NAMESPACE" --image=curlimages/curl:8.10.1 --restart=Never --rm -i --quiet -- \
  --fail --silent --show-error --max-time 10 "$CANARY_URL"

if [[ -n "$PUBLIC_URL" ]]; then
  echo "Checking public endpoint: $PUBLIC_URL"
  curl --fail --silent --show-error --retry 8 --retry-delay 5 --retry-connrefused --max-time 10 "$PUBLIC_URL/"
fi

echo "All post-deployment validations passed."
