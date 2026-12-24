#!/usr/bin/env bash
# Tests the live policy in a temporary namespace, which is always removed.
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$root_dir/scripts/lib.sh"
require_cluster

policy="require-pod-requests-limits"

echo "[1/4] Checking that the policy is ready..."
kubectl wait --for=condition=Ready "clusterpolicy/$policy" --timeout=120s

namespace="$(kubectl create -o jsonpath='{.metadata.name}' -f - <<'YAML'
apiVersion: v1
kind: Namespace
metadata:
  generateName: policy-test-
YAML
)"
trap 'kubectl delete namespace "$namespace" --wait=false' EXIT

# Passes only if this policy denied the request. Any other failure, such as a
# lost connection, is an error and not a pass.
expect_rejected() {
  local name="$1" output
  if output="$(kubectl apply --dry-run=server -n "$namespace" -f - 2>&1)"; then
    echo "FAIL: $name was accepted." >&2
    return 1
  elif [[ "$output" == *"denied the request"* && "$output" == *"$policy"* ]]; then
    echo "PASS: $name was rejected by $policy."
  else
    echo "FAIL: $name failed for another reason:" >&2
    echo "$output" >&2
    return 1
  fi
}

echo "[2/4] Checking that a Deployment without resources is rejected..."
expect_rejected "Deployment without resources" <"$root_dir/workloads/invalid-deployment.yaml"

echo "[3/4] Checking that an init container without resources is rejected..."
expect_rejected "Pod with an incomplete init container" <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: init-invalid
spec:
  initContainers:
    - name: init
      image: busybox:1.37
  containers:
    - name: app
      image: busybox:1.37
      resources:
        requests: {cpu: 10m, memory: 16Mi}
        limits: {memory: 32Mi}
YAML

echo "[4/4] Checking that a compliant Deployment is admitted and starts..."
kubectl apply -n "$namespace" -f "$root_dir/workloads/valid-deployment.yaml"
kubectl rollout status deployment/nginx-valid -n "$namespace" --timeout=180s

echo "PASS: all policy checks succeeded."
