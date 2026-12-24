#!/usr/bin/env bash
# Offline checks; no cluster or AWS account needed.
# Requires helm, kyverno, kubeconform and kubectl.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
chart="charts/governance-policies"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

chart_version() {
  sed -n "/variable \"$1\"/,/^}/s/.*default *= *\"\(.*\)\"/\1/p" terraform/variables.tf
}

echo "[1/4] Linting the policy chart..."
helm lint --strict "$chart"

echo "[2/4] Running the policy tests..."
cp tests/kyverno/*.yaml "$work/"
helm template governance-policies "$chart" >"$work/policy.yaml"
(cd "$work" && kyverno test . --detailed-results)

# Argo CD has its own registries, so only that policy is relaxed here.
echo "[3/4] Checking that Argo CD complies with the policies without its exemption..."
helm template governance-policies "$chart" \
  --set-json 'excludedNamespaces=[]' --set-json 'allowedImages=["*"]' >"$work/strict-policy.yaml"
helm template argocd argo-cd --repo https://argoproj.github.io/argo-helm \
  --version "$(chart_version argocd_chart_version)" --namespace argocd \
  -f terraform/values/argocd.yaml >"$work/argocd.yaml"
(cd "$work" && kyverno apply strict-policy.yaml --resource argocd.yaml)

echo "[4/4] Validating the manifests against the Kubernetes schemas..."
kubeconform -strict -summary -kubernetes-version 1.35.0 \
  -schema-location default \
  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
  gitops/bootstrap workloads
for overlay in gitops/apps/job-tracker/overlays/*/; do
  kubectl kustomize "$overlay" | kubeconform -strict -summary -kubernetes-version 1.35.0
done

echo "PASS: all offline checks succeeded."
