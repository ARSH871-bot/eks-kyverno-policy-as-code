#!/usr/bin/env bash
# Shared helpers. Source this file; do not run it.

# Stop unless kubectl points at the intended cluster, so that nothing here can
# change an unrelated one. The name follows ENVIRONMENT (dev unless set), or is
# given in full by CLUSTER_NAME.
ENVIRONMENT="${ENVIRONMENT:-dev}"

require_cluster() {
  local expected="${CLUSTER_NAME:-job-tracker-$ENVIRONMENT}" context
  context="$(kubectl config current-context 2>/dev/null || true)"
  case "$context" in
    "$expected" | */"$expected") echo "Using cluster: $context" ;;
    *)
      echo "ERROR: kubectl points at '${context:-no cluster}', but '$expected' was expected." >&2
      echo "Run 'make kubeconfig', or set ENVIRONMENT or CLUSTER_NAME to match your cluster." >&2
      return 1
      ;;
  esac
}
