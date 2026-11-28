#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-canary-demo}"
PUBLIC_URL="${PUBLIC_URL:-}"

check_service() {
  local service="$1"
  local local_port="$2"
  local log_file="/tmp/port-forward-${service}.log"

  echo "Checking service $service through kubectl port-forward..."
  kubectl port-forward -n "$NAMESPACE" "service/$service" "${local_port}:80" >"$log_file" 2>&1 &
  local pf_pid=$!
  trap 'kill "$pf_pid" 2>/dev/null || true' RETURN

  local attempt
  for attempt in $(seq 1 20); do
    if curl --fail --silent --show-error --max-time 3 "http://127.0.0.1:${local_port}/readyz" >/dev/null; then
      echo "Service $service passed /readyz."
      kill "$pf_pid" 2>/dev/null || true
      wait "$pf_pid" 2>/dev/null || true
      trap - RETURN
      return 0
    fi
    sleep 1
  done

  echo "Service $service did not pass /readyz. port-forward output:" >&2
  cat "$log_file" >&2 || true
  kill "$pf_pid" 2>/dev/null || true
  wait "$pf_pid" 2>/dev/null || true
  trap - RETURN
  return 1
}

echo "Checking stable deployment rollout..."
kubectl rollout status deployment/podinfo-stable -n "$NAMESPACE" --timeout=120s
kubectl wait --for=condition=Available deployment/podinfo-stable -n "$NAMESPACE" --timeout=60s

echo "Checking canary deployment rollout..."
kubectl rollout status deployment/podinfo-canary -n "$NAMESPACE" --timeout=120s
kubectl wait --for=condition=Available deployment/podinfo-canary -n "$NAMESPACE" --timeout=60s

check_service podinfo-stable 18080
check_service podinfo-canary 18081

if [[ -n "$PUBLIC_URL" ]]; then
  echo "Checking public stable endpoint: $PUBLIC_URL"
  curl --fail --silent --show-error --retry 8 --retry-delay 5 --retry-connrefused --max-time 10 "$PUBLIC_URL/readyz" >/dev/null
fi

echo "All post-deployment validations passed."
