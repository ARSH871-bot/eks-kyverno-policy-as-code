# Job Tracker Platform

A small web app for tracking job applications, and the Kubernetes platform that runs it safely on AWS. The platform refuses badly configured apps, undoes manual changes, and can be rebuilt from code.

![The job tracker](docs/screenshots/tracker.png)

*The app with sample data.*

## How it works

```mermaid
flowchart LR
  dev[Pull request] -->|checks pass| git[main branch]
  git -->|watched by| argo[Argo CD]
  argo -->|deploys| api[Kubernetes API]
  api <-->|allowed?| kyverno[Kyverno policies]
  api --> app[Job tracker]
  app --> db[(DynamoDB)]
  tf[Terraform] -.->|builds| aws[VPC, EKS, DynamoDB, access rights]
```

| Part | What it does |
|---|---|
| **Terraform** | Builds the network, the EKS cluster, the database table and the access rights, and installs Argo CD and Kyverno |
| **Argo CD** | Keeps the cluster equal to this repository, and reverts anything changed by hand |
| **Kyverno** | Checks every workload before it is admitted |
| **Prometheus and Grafana** | Measure the app and the platform, and raise alerts |
| **GitHub Actions** | Tests every change, including on a real Kubernetes cluster, before it can be merged |

## Try the app

```bash
pip install -r app/requirements.txt
make run
```

Open http://localhost:8081. Without a `TABLE_NAME` the app keeps its data in memory.

## The rules

Every workload outside the platform namespaces must meet all of these, or it is refused:

| Policy | Why |
|---|---|
| Declare CPU and memory needs, and a memory limit | One app cannot starve the others |
| No privileged containers or access to the node | A compromised app cannot take over the server |
| Never run as root | Limits what an attacker can do |
| Name an image version, never `latest` | What was tested is what runs |
| Use images from approved places only | Nobody can run an unknown image |

New rules start in audit mode, which only reports, and move to enforce once nothing legitimate is flagged.

## Design decisions

- **The app holds no data.** Everything is in DynamoDB, so any copy can be replaced at any time. A test deletes every copy and checks that nothing is lost.
- **No stored AWS keys.** EKS Pod Identity gives the tracker's Pods, and only those, five actions on one table.
- **Database traffic stays private.** It goes through a VPC endpoint, which is free, and not over the internet.
- **The app has no login, so it is not exposed.** You reach it with `kubectl port-forward`, which needs cluster credentials.
- **Kyverno fails closed.** If it is down, new workloads are refused. The platform namespaces are exempt, so that a policy mistake can never block the components needed to repair it.
- **Image versions are published once and never overwritten**, so what was tested is what runs.

### Two environments

| | dev | prod |
|---|---|---|
| Purpose | Cheap, easy to throw away | Survives the loss of a zone |
| Zones | 2 | 3 |
| NAT gateways | 1 | 1 per zone |
| Nodes | 2 to 4 | 3 to 6 |
| Deletion protection | No | Yes |

Only `dev` has been deployed. The `prod` settings are covered by automated tests.

## Deploy

You need Terraform 1.11 or later, the AWS CLI with credentials, `kubectl`, and `make`. A running `dev` environment costs about $0.24 an hour in us-east-1.

1. **Create the state bucket**, once per AWS account:

   ```bash
   terraform -chdir=terraform/bootstrap init
   terraform -chdir=terraform/bootstrap apply
   ```

2. **Configure.** Copy the two example files, then set the bucket name in the first and your own IP address in the second:

   ```bash
   cp terraform/environments/dev.s3.tfbackend.example terraform/environments/dev.s3.tfbackend
   cp terraform/terraform.tfvars.example terraform/terraform.tfvars
   ```

3. **Build** the infrastructure and connect to it:

   ```bash
   make init plan
   make apply kubeconfig
   ```

4. **Hand over to Argo CD:**

   ```bash
   make argocd-bootstrap REPO_URL=https://github.com/ARSH871-bot/job-tracker-platform.git
   ```

5. **Test** the policies, the recovery of the tracker and the alerts on the live cluster:

   ```bash
   make test
   ```

6. **Open** the tracker with `make tracker-ui` (http://localhost:8081), Grafana with `make grafana-ui` (http://localhost:8082), or Argo CD with `make argocd-ui` (https://localhost:8080).

7. **Destroy** everything when you are done with `make destroy`.

Add `ENV=prod` to any command to use the other environment. The scripts stop if `kubectl` points at a different cluster.

## Checks

| Job | What it proves |
|---|---|
| `app` | The tracker's tests pass, and its image starts with a read-only file system |
| `terraform` | The code is valid, and the dev and prod settings do what they promise |
| `security` | No known, fixable serious problems in the image, no risky configuration, and no committed secrets |
| `policy` | The policies and alerts decide correctly, and Argo CD follows its own rules |
| `admission` | On a real cluster: each policy refuses what it should, the tracker keeps its data when every copy is deleted, and a refused workload raises an alert |

Run the offline policy checks yourself with `make check`.

## Problems found by running it

| Problem | Cause | Fix |
|---|---|---|
| Argo CD could have been locked out by its own policy | None of its seven components declared their resources | Declared them all, exempted the platform namespaces, and added a check to CI |
| The first policy install could fail | Kyverno reports ready a few seconds before it accepts requests | Argo CD retries failed syncs |
| The tracker crashed on a real cluster although its tests passed | It read its AWS region from a differently named setting | Corrected, and the live test now covers it |
| After losing a node, the cluster sometimes did not repair itself for over five minutes | Both replicas of Kyverno could be on that node, and nothing can be replaced without it | The replicas are now always on different nodes |
| After every update, both copies of the app ran on the same node | Kubernetes counted the old copies when it spread the new ones | Only copies of the same version are compared, and the rule is strict. The node-loss test now updates the app first |
| The first refused workload never raised an alert, found on AWS | The first violation creates a counter that starts at 1, and the rule only looked for an increase | The rule also looks for new counters. The old test started at 0, which never happens |
| `terraform destroy` hung for ten minutes | The network was removed while Kyverno was still uninstalling | The Helm releases now depend on the network |

## When something goes wrong

The [runbook](docs/runbook.md) covers every alert, recovering data, rebuilding, destroying and upgrading.

To change something, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Known limits

- The tracker, the monitoring and the newer policies are tested on a real Kubernetes cluster in CI, but have not run on AWS yet.
- `prod` has never been deployed, and the corrected destroy order has not been run again.
- Alerts are visible in Grafana but are not sent to anyone.
- The tracker has no login, so it is for one person with cluster access.

## It running on AWS

From the first deployment, on 24 December 2026, when the platform still ran an nginx sample instead of the tracker.

| | |
|---|---|
| ![A workload refused by the policy](docs/screenshots/invalid-workload-rejected.png) | ![Argo CD undoing a manual change](docs/screenshots/self-healing.png) |
| A workload without resource settings is refused | A manual change from 2 copies to 5 is undone |
| ![Argo CD applications](docs/screenshots/argocd-applications.png) | ![The EKS cluster](docs/screenshots/eks-cluster.png) |
| Argo CD, in sync with the repository | The EKS cluster |

## Maintainer

[ARSH871-bot](https://github.com/ARSH871-bot)
