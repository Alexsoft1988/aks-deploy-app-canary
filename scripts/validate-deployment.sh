#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-canary-demo-agc}"

check_service() {
  local service="$1"
  local local_port="$2"
  local log_file="/tmp/port-forward-${service}.log"

  echo "Checking ${service} through kubectl port-forward..."
  kubectl port-forward -n "$NAMESPACE" "service/$service" "${local_port}:80" >"$log_file" 2>&1 &
  local pf_pid=$!
  trap 'kill "$pf_pid" 2>/dev/null || true' RETURN

  for attempt in $(seq 1 20); do
    if curl --fail --silent --show-error --max-time 3 "http://127.0.0.1:${local_port}/" >/dev/null; then
      echo "Service $service returned HTTP 2xx."
      kill "$pf_pid" 2>/dev/null || true
      wait "$pf_pid" 2>/dev/null || true
      trap - RETURN
      return 0
    fi
    sleep 1
  done

  echo "Service $service did not pass validation. port-forward output:" >&2
  cat "$log_file" >&2 || true
  kill "$pf_pid" 2>/dev/null || true
  wait "$pf_pid" 2>/dev/null || true
  trap - RETURN
  return 1
}

echo "Checking stable and canary rollouts..."
kubectl rollout status deployment/rollouts-demo-stable -n "$NAMESPACE" --timeout=120s
kubectl wait --for=condition=Available deployment/rollouts-demo-stable -n "$NAMESPACE" --timeout=60s
kubectl rollout status deployment/rollouts-demo-canary -n "$NAMESPACE" --timeout=120s
kubectl wait --for=condition=Available deployment/rollouts-demo-canary -n "$NAMESPACE" --timeout=60s

check_service rollouts-demo-stable 18080
check_service rollouts-demo-canary 18081

kubectl get traefikservice rollouts-demo-split -n "$NAMESPACE"
kubectl get ingressroute rollouts-demo -n "$NAMESPACE"

echo "Internal service and Traefik routing resources passed validation."
