#!/usr/bin/env bash
# Destroys a node that runs a copy of the tracker, and measures what users would
# notice. On AWS this terminates the EC2 instance, which EKS then replaces.
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$root_dir/scripts/lib.sh"
require_cluster

# The app must never be fully unavailable for longer than this, in seconds.
max_outage="${MAX_OUTAGE:-15}"
selector="app.kubernetes.io/name=job-tracker"

destroy_node() {
  local provider_id
  provider_id="$(kubectl get node "$1" -o jsonpath='{.spec.providerID}')"
  case "$provider_id" in
    aws://*)
      aws ec2 terminate-instances --instance-ids "${provider_id##*/}" \
        --region "$(terraform -chdir="$root_dir/terraform" output -raw aws_region)" >/dev/null
      ;;
    kind://*) docker kill "$1" >/dev/null ;;
    *) echo "ERROR: do not know how to destroy '$provider_id'." >&2; return 1 ;;
  esac
}

# The nodes of all copies that are ready and not being removed.
tracker_nodes() {
  kubectl get pods -n job-tracker -l "$selector" \
    -o jsonpath='{range .items[*]}{.spec.nodeName} {.metadata.deletionTimestamp} {.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' |
    awk '$NF == "True" && NF == 2 { print $1 }' | sort -u
}

echo "[1/4] Updating the app, then finding two nodes that each run a copy..."
# A fresh installation spreads its copies more easily than an update does.
kubectl rollout restart deployment/job-tracker -n job-tracker
kubectl rollout status deployment/job-tracker -n job-tracker --timeout=180s
mapfile -t nodes < <(tracker_nodes)
[[ ${#nodes[@]} -ge 2 ]] || { echo "FAIL: every copy is on ${nodes[0]:-no node}, so losing it would be an outage." >&2; exit 1; }
victim="${nodes[0]}" survivor="${nodes[1]}"
echo "Will destroy $victim. $survivor stays."
# With every replica of Kyverno on one node, losing it would stop all repairs.
guards="$(kubectl get pods -n kyverno -l app.kubernetes.io/component=admission-controller \
  -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort -u | wc -l)"
[[ "$guards" -ge 2 ]] || { echo "FAIL: every replica of Kyverno is on the same node." >&2; exit 1; }

echo "[2/4] Starting to call the app twice a second from $survivor..."
image="$(kubectl get deployment job-tracker -n job-tracker -o jsonpath='{.spec.template.spec.containers[0].image}')"
address="$(kubectl get service job-tracker -n job-tracker -o jsonpath='{.spec.clusterIP}')"
kubectl delete pod node-loss-probe -n monitoring --ignore-not-found >/dev/null
trap 'kubectl delete pod node-loss-probe -n monitoring --ignore-not-found --wait=false >/dev/null' EXIT
kubectl apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: node-loss-probe
  namespace: monitoring
spec:
  nodeName: $survivor
  restartPolicy: Never
  containers:
    - name: probe
      image: $image
      command:
        - python
        - -uc
        - |
          import time, urllib.request
          while True:
              start = time.time()
              try:
                  urllib.request.urlopen("http://$address/healthz", timeout=1).read()
                  result = "ok"
              except Exception:
                  result = "failed"
              print(int(start * 1000), result)
              time.sleep(max(0, 0.5 - (time.time() - start)))
      securityContext: {runAsNonRoot: true, allowPrivilegeEscalation: false}
      resources:
        requests: {cpu: 10m, memory: 32Mi}
        limits: {memory: 64Mi}
YAML
kubectl wait pod/node-loss-probe -n monitoring --for=condition=Ready --timeout=60s >/dev/null
sleep 10
[[ "$(kubectl logs node-loss-probe -n monitoring --tail=5)" == *ok* ]] || { echo "FAIL: the probe cannot reach the app." >&2; exit 1; }

echo "[3/4] Destroying $victim..."
start="$(date +%s)"
destroy_node "$victim"
recovered=""
for _ in $(seq 150); do
  # Pods on a lost node still count as Running, so look at where they are.
  healthy="$(kubectl get pods -n job-tracker -l "$selector" -o jsonpath='{range .items[*]}{.spec.nodeName} {.metadata.deletionTimestamp} {.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' |
    awk -v victim="$victim" '$1 != victim && $NF == "True" && NF == 2' | wc -l)"
  if [[ "$healthy" -ge 2 ]]; then recovered="$(($(date +%s) - start))"; break; fi
  sleep 2
done
[[ -n "$recovered" ]] || { echo "FAIL: the second copy did not come back within 5 minutes." >&2; exit 1; }
sleep 10

echo "[4/4] Results"
kubectl logs node-loss-probe -n monitoring | awk -v start="$start" -v limit="$max_outage" -v recovered="$recovered" '
  $1 / 1000 >= start {
    total++
    if ($2 == "ok") { good++; since = 0 }
    else { if (!since) since = $1; gap = ($1 - since) / 1000 + 1; if (gap > longest) longest = gap }
    last = $2
  }
  END {
    printf "Requests answered:        %d of %d (%.1f%%)\n", good, total, 100 * good / total
    printf "Longest full outage:      %.1f seconds\n", longest
    printf "Back to two copies after: %d seconds\n", recovered
    if (longest > limit || last != "ok") { print "FAIL: the outage was too long, or the app is still failing."; exit 1 }
    print "PASS: the app survived the loss of a node."
  }'
