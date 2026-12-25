#!/usr/bin/env bash
# Checks on a live cluster that Prometheus reads our metrics, has loaded our
# alerts, and notices a refused workload.
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$root_dir/scripts/lib.sh"
require_cluster

port="${PORT:-19090}"
kubectl rollout status statefulset/prometheus-monitoring-kube-prometheus-prometheus -n monitoring --timeout=300s
kubectl port-forward -n monitoring service/monitoring-kube-prometheus-prometheus "$port:9090" >/dev/null &
forward=$!
trap 'kill "$forward" 2>/dev/null || true' EXIT

# Waits until a query returns at least one result. Usually that takes under two
# minutes, but after an installation Prometheus can be slow to load its targets.
expect() {
  local description="$1" query="$2" result=""
  for _ in $(seq 120); do
    result="$(curl --silent --fail --get --data-urlencode "query=$query" "http://127.0.0.1:$port/api/v1/query" || true)"
    if [[ "$result" == *'"status":"success"'* && "$result" == *'"value":'* ]]; then
      echo "PASS: $description"
      return
    fi
    sleep 3
  done
  echo "FAIL: $description" >&2
  echo "Last answer: ${result:0:300}" >&2
  echo "Loaded target groups, and targets that fail:" >&2
  curl --silent "http://127.0.0.1:$port/api/v1/targets?state=active" |
    grep -oE '"scrapePool":"[^"]*"|"lastError":"[^"]+"' | sort | uniq -c >&2 || true
  kubectl logs -n monitoring prometheus-monitoring-kube-prometheus-prometheus-0 -c config-reloader --tail=10 >&2 || true
  return 1
}

echo "[1/3] Checking that the metrics arrive..."
expect "the tracker is measured" 'tracker_http_requests_total'
expect "Kyverno is measured" 'kyverno_policy_results_total'
expect "the number of running copies is known" 'kube_deployment_status_replicas_available{namespace="job-tracker", deployment="job-tracker"} > 0'
if kubectl get namespace argocd >/dev/null 2>&1; then
  expect "Argo CD is measured" 'argocd_app_info'
fi

echo "[2/3] Sending a workload that must be refused..."
# Only once, in a new namespace, because the first violation is the hardest to see.
namespace="$(kubectl create -o jsonpath='{.metadata.name}' -f - <<'YAML'
apiVersion: v1
kind: Namespace
metadata:
  generateName: alert-test-
YAML
)"
trap 'kill "$forward" 2>/dev/null || true; kubectl delete namespace "$namespace" --wait=false >/dev/null' EXIT
kubectl apply -n "$namespace" -f "$root_dir/workloads/invalid-deployment.yaml" >/dev/null 2>&1 && { echo "FAIL: it was accepted." >&2; exit 1; }

echo "[3/3] Checking that the alert fires..."
expect "the PolicyViolation alert fires" 'ALERTS{alertname="PolicyViolation", alertstate="firing", resource_namespace="'"$namespace"'"}'
echo "PASS: monitoring works."
