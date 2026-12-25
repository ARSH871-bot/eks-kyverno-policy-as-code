# Runbook

What to do when something goes wrong. Set `ENVIRONMENT` or `CLUSTER_NAME` if you are not working on `dev`.

## First look

```bash
kubectl get nodes
kubectl get applications -n argocd
kubectl get pods -A | grep -vE 'Running|Completed'
make grafana-ui     # http://localhost:8082, dashboard "Job tracker platform"
```

Alerts are visible in Grafana and Alertmanager. They are not sent anywhere yet: add a receiver, such as email or Slack, before relying on them.

## Alerts

### TrackerUnavailable

No copy of the app is running.

1. `kubectl describe pods -n job-tracker` and read the events at the bottom.
2. Act on what they say:
   - **ImagePullBackOff:** the version in `gitops/apps/job-tracker/base/kustomization.yaml` is not published. Revert to the last good one through a pull request.
   - **Pending, too many pods or insufficient memory:** the nodes are full. Add one with `aws eks update-nodegroup-config`.
   - **Running but not ready:** the app cannot reach its table. Check `kubectl logs -n job-tracker deployment/job-tracker`.

### TrackerErrors

More than 5% of requests fail, but the app runs. Read the logs. Access denied points to the role in `terraform/tracker.tf`; timeouts point to the VPC endpoint or to DynamoDB itself.

If it started with a new version, revert the pull request that changed it. Argo CD rolls back once that is merged.

### KyvernoUnavailable

The cluster refuses new workloads, but what is already running keeps running. Check `kubectl get pods,events -n kyverno`. Its Pods are exempt from the policies, so they can always restart.

If workloads must start before Kyverno can be repaired, remove its hold on admission. **Nothing is checked until it is back.**

```bash
kubectl delete validatingwebhookconfiguration,mutatingwebhookconfiguration -l webhook.kyverno.io/managed-by=kyverno
```

Kyverno creates them again when it restarts.

### PolicyViolation

A workload broke a rule. In enforce mode it was refused, and in audit mode it was let in. `kubectl get policyreports -A` lists what is running and does not comply. Fix the workload, not the policy. If the policy is wrong, change it in `charts/governance-policies` with a test that shows the case.

### ApplicationOutOfSync

The cluster has differed from Git for 15 minutes. `kubectl describe application <name> -n argocd` gives the reason. Argo CD waits longer each time it repeats the same repair, so look for something else that keeps changing the resource back.

## A node is lost

The cluster handles this by itself: the lost copies are replaced on the remaining nodes, and EKS starts a new node. `kubectl get nodes` shows the progress.

- **One Kyverno replica stays Pending** until the new node is ready. That is intended: two replicas on one node would both be lost with it.
- **Both copies of the tracker may now be on the same node.** Spread them again once the new node is ready:

  ```bash
  kubectl rollout restart deployment/job-tracker -n job-tracker
  ```

## Recover the data

DynamoDB keeps every change of the last 35 days, up to about five minutes ago. A restore always creates a new table. In a test it took under four minutes, for a very small table. `make test-restore` repeats that test.

```bash
aws dynamodb restore-table-to-point-in-time \
  --source-table-name job-tracker-dev \
  --target-table-name job-tracker-dev-restored \
  --restore-date-time 2026-12-24T09:00:00Z
```

Check the restored table first. Then either copy the missing items back, which needs no change to the app, or bring the new table under Terraform and point the app at it.

## Rebuild everything

The cluster holds nothing that cannot be rebuilt. Follow "Deploy" in the README; the first build took under 16 minutes. The table is separate: destroying the environment deletes it too, unless deletion protection is on.

## Destroy an environment

Run `make destroy`. It removes the applications first, while Argo CD can still clean up after them.

`prod` refuses to be destroyed. To do it on purpose, set `deletion_protection = false`, apply, and then destroy.

If a Helm release hangs because the cluster cannot reach the internet, take it off Terraform's list and run destroy again. It disappears with the cluster:

```bash
terraform -chdir=terraform state rm helm_release.kyverno
```

## Upgrade Kubernetes

EKS upgrades one minor version at a time, and cannot go back.

1. Check that Argo CD, Kyverno and the monitoring chart support the new version.
2. Raise `cluster_version`, and the test cluster image in the CI workflow, in one pull request.
3. Apply to `dev`, then run `make test`.
4. Apply to `prod`.
