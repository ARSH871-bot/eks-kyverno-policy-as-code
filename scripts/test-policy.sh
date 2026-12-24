#!/usr/bin/env bash
# Tests the live policies in a temporary namespace, which is always removed.
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$root_dir/scripts/lib.sh"
require_cluster

echo "[1/4] Checking that the policies are ready..."
kubectl wait --for=condition=Ready clusterpolicy --all --timeout=120s

namespace="$(kubectl create -o jsonpath='{.metadata.name}' -f - <<'YAML'
apiVersion: v1
kind: Namespace
metadata:
  generateName: policy-test-
YAML
)"
trap 'kubectl delete namespace "$namespace" --wait=false' EXIT

# Passes only if the named policy denied the request. Any other failure, such as
# a lost connection, is an error and not a pass.
expect_rejected() {
  local policy="$1" name="$2" output
  if output="$(kubectl apply --dry-run=server -n "$namespace" -f - 2>&1)"; then
    echo "FAIL: $name was accepted." >&2
    return 1
  elif [[ "$output" == *"denied the request"* && "$output" == *"$policy:"* ]]; then
    echo "PASS: $name was rejected by $policy."
  else
    echo "FAIL: $name failed for another reason:" >&2
    echo "$output" >&2
    return 1
  fi
}

# Prints a Pod that meets every policy. The arguments replace its image, its
# container security context, and add lines to its spec.
pod() {
  local image="${1:-ghcr.io/arsh871-bot/job-tracker:0.1.1}"
  local security="${2:-{runAsNonRoot: true, allowPrivilegeEscalation: false\}}"
  cat <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: test
spec:
  containers:
    - name: app
      image: $image
      securityContext: $security
      resources:
        requests: {cpu: 10m, memory: 16Mi}
        limits: {memory: 32Mi}
${3:-}
YAML
}

echo "[2/4] Checking that a Deployment without resources is rejected..."
expect_rejected require-pod-requests-limits "Deployment without resources" <"$root_dir/workloads/invalid-deployment.yaml"

echo "[3/4] Checking that each policy rejects a Pod with one problem..."
# If this one were refused, the rejections below would prove nothing.
pod | kubectl apply --dry-run=server -n "$namespace" -f - >/dev/null
echo "PASS: a Pod without problems is accepted."
pod "" "" "  initContainers: [{name: init, image: 'ghcr.io/arsh871-bot/job-tracker:0.1.1', securityContext: {runAsNonRoot: true, allowPrivilegeEscalation: false}}]" |
  expect_rejected require-pod-requests-limits "init container without resources"
pod "" "{runAsNonRoot: true, allowPrivilegeEscalation: true}" | expect_rejected disallow-privileged "container that may gain privileges"
pod "" "" "  hostNetwork: true" | expect_rejected disallow-privileged "Pod on the host network"
pod "" "{allowPrivilegeEscalation: false}" | expect_rejected require-non-root "container that may run as root"
pod "ghcr.io/arsh871-bot/job-tracker:latest" | expect_rejected disallow-latest-tag "image tagged latest"
pod "docker.io/library/nginx:1.30" | expect_rejected restrict-registries "image from another registry"

echo "[4/4] Checking that a compliant Deployment is admitted and starts..."
kubectl apply -n "$namespace" -f "$root_dir/workloads/valid-deployment.yaml"
kubectl rollout status deployment/valid-app -n "$namespace" --timeout=180s

echo "PASS: all policy checks succeeded."
