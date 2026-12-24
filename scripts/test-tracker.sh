#!/usr/bin/env bash
# Proves on a live cluster that the tracker keeps its data when every copy is
# replaced. Adds one marked entry and removes it again.
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$root_dir/scripts/lib.sh"
require_cluster

port="${PORT:-18080}"
url="http://127.0.0.1:$port"
marker="Recovery test $RANDOM$RANDOM"
forward=""

connect() {
  [[ -z "$forward" ]] || { kill "$forward" 2>/dev/null || true; wait "$forward" 2>/dev/null || true; }
  kubectl port-forward -n job-tracker service/job-tracker "$port:80" >/dev/null &
  forward=$!
  for _ in $(seq 30); do
    curl --silent --fail --output /dev/null "$url/readyz" && return
    sleep 1
  done
  echo "FAIL: the tracker is not reachable." >&2
  return 1
}

# Prints the id of the marked entry, or nothing.
find_entry() {
  curl --silent --fail "$url/" | tr '\n' ' ' | sed 's/<article>/\n&/g' | grep -F "$marker" | sed -n 's|.*/applications/\([0-9a-f]\{32\}\)/delete.*|\1|p'
}

cleanup() {
  local id
  id="$(find_entry || true)"
  [[ -z "$id" ]] || curl --silent --output /dev/null --request POST "$url/applications/$id/delete" || true
  kill "$forward" 2>/dev/null || true
}

echo "[1/3] Adding an application..."
kubectl rollout status deployment/job-tracker -n job-tracker --timeout=180s
trap cleanup EXIT
connect
curl --silent --fail --output /dev/null --data-urlencode "company=$marker" --data-urlencode "role=Tester" "$url/applications"
[[ -n "$(find_entry)" ]] || { echo "FAIL: the entry was not saved." >&2; exit 1; }

echo "[2/3] Replacing every copy of the app..."
kubectl delete pods -n job-tracker -l app.kubernetes.io/name=job-tracker --wait=true
kubectl rollout status deployment/job-tracker -n job-tracker --timeout=180s

echo "[3/3] Checking that the entry is still there..."
connect
[[ -n "$(find_entry)" ]] || { echo "FAIL: the entry was lost." >&2; exit 1; }
echo "PASS: the data survived the loss of every copy."
