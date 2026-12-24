#!/usr/bin/env bash
# Removes the Argo CD Applications first, while Argo CD can still process their
# finalizers, then destroys the AWS infrastructure.
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$root_dir/scripts/lib.sh"
require_cluster

kubectl delete applications -n argocd --ignore-not-found --timeout=300s \
  policy-compliant-sample-app kyverno-governance-policies

terraform -chdir="$root_dir/terraform" destroy
