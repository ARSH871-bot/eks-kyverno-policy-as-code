#!/usr/bin/env bash
# Registers the Argo CD Applications and waits until they are synced.
set -euo pipefail

if [[ $# -ne 1 || ! "$1" =~ ^(https://|ssh://|git@)[A-Za-z0-9._:/@~-]+$ ]]; then
  echo "Usage: $0 <git-repository-url>" >&2
  echo "Example: $0 https://github.com/your-user/eks-kyverno-policy-as-code.git" >&2
  exit 1
fi

repo_url="$1"
root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$root_dir/scripts/lib.sh"
require_cluster

kubectl wait --for=condition=Available deployment/argocd-server -n argocd --timeout=300s

for manifest in "$root_dir"/gitops/bootstrap/*.yaml; do
  sed "s|REPLACE_WITH_GIT_REPOSITORY_URL|$repo_url|g" "$manifest" | kubectl apply -f -
done

echo "Waiting for the Applications to sync..."
if ! kubectl wait --for=jsonpath='{.status.sync.status}'=Synced --timeout=300s -n argocd \
  application/kyverno-governance-policies application/policy-compliant-sample-app; then
  echo "ERROR: not synced. Check that Argo CD can read $repo_url and that its main branch is up to date." >&2
  kubectl get applications -n argocd
  exit 1
fi

kubectl get applications -n argocd
