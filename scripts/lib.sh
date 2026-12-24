#!/usr/bin/env bash
# Shared helpers. Source this file; do not run it.

# Stop unless kubectl points at the intended cluster, so that nothing here can
# change an unrelated one. Override the expected name with CLUSTER_NAME.
require_cluster() {
  local expected="${CLUSTER_NAME:-eks-kyverno-demo-dev}" context
  context="$(kubectl config current-context 2>/dev/null || true)"
  case "$context" in
    "$expected" | */"$expected") echo "Using cluster: $context" ;;
    *)
      echo "ERROR: kubectl points at '${context:-no cluster}', but '$expected' was expected." >&2
      echo "Run 'make kubeconfig', or set CLUSTER_NAME if your cluster has another name." >&2
      return 1
      ;;
  esac
}
