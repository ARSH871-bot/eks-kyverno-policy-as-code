# Amazon EKS GitOps Governance Platform

![AWS](https://img.shields.io/badge/AWS-EKS-orange)
![Terraform](https://img.shields.io/badge/Terraform-Infrastructure%20as%20Code-7B42BC)
![Kubernetes](https://img.shields.io/badge/Kubernetes-Platform-326CE5)
![Argo CD](https://img.shields.io/badge/GitOps-Argo%20CD-EF7B4D)
![Kyverno](https://img.shields.io/badge/Policy%20as%20Code-Kyverno-3EAF7C)

A production-inspired Kubernetes governance platform built on Amazon EKS using Terraform, Argo CD, Helm, and Kyverno.

This project provisions AWS infrastructure with Terraform, deploys Kubernetes resources through GitOps, enforces container resource requirements with Kyverno, and automatically corrects configuration drift with Argo CD.

---

## Project Highlights

* Provisioned Amazon EKS and AWS networking with Terraform
* Deployed worker nodes in private subnets
* Installed Argo CD and Kyverno using Helm
* Implemented GitOps synchronization, pruning, and self-healing
* Enforced CPU and memory requirements with Kyverno
* Tested valid and invalid Kubernetes workloads
* Troubleshot Helm timeouts and EKS Pod-capacity limits
* Tested the policy offline and on a disposable cluster with GitHub Actions

---

## Architecture

```text
Developer
    |
    | git push
    v
GitHub Repository
    |
    v
Argo CD
    |
    +----------------------+
    |                      |
    v                      v
Kyverno Policies      Kubernetes Workloads
    |
    v
Admission Control
    |
    +----------------------+
    |                      |
Invalid Workload       Valid Workload
Rejected               Deployed

Terraform
    |
    v
AWS VPC
    |
    v
Amazon EKS
    |
    v
Managed Worker Nodes
```

---

## Technology Stack

| Tool           | Responsibility                               |
| -------------- | -------------------------------------------- |
| Terraform      | Provisions AWS infrastructure and Amazon EKS |
| Amazon EKS     | Managed Kubernetes platform                  |
| Argo CD        | Deploys and reconciles resources from Git    |
| Kyverno        | Enforces Kubernetes admission policies       |
| Helm           | Installs Argo CD and Kyverno                 |
| GitHub Actions | Validates Terraform and tests the policy     |
| AWS VPC CNI    | Provides networking for EKS Pods             |

---

## Business Problem

Kubernetes workloads without resource requests and limits can cause:

* Poor scheduling
* Memory exhaustion
* Noisy-neighbor issues
* Unstable worker nodes
* Inconsistent workload standards

Manual YAML review does not scale and cannot prevent configuration drift.

This project solves the problem by enforcing policies during Kubernetes admission and continuously reconciling approved resources from Git.

---

## Policy Enforcement

The Kyverno policy requires every container and init container to define the following (the values are examples):

```yaml
resources:
  requests:
    cpu: "100m"
    memory: "128Mi"
  limits:
    memory: "256Mi"
```

A workload without these values is rejected before it is stored in the cluster.

The `kube-system`, `kyverno`, and `argocd` namespaces are exempt, so that a policy mistake can never block the components needed to repair it. Argo CD still sets resources on every container, and CI checks that it would pass without the exemption.

```bash
kubectl apply -f workloads/invalid-deployment.yaml
```

Expected result:

```text
admission webhook denied the request:
CPU and memory requests and a memory limit are required for every container.
```

A compliant workload is successfully admitted:

```bash
kubectl apply -f workloads/valid-deployment.yaml
```

---

## Project Screenshots

### Worker Nodes

The managed worker nodes joined the cluster and reached the `Ready` state.

![Worker Nodes](docs/screenshots/worker-nodes.png)

---

### Kyverno Policy

The Kyverno ClusterPolicy is active and running in `Enforce` mode.

![Kyverno Policy](docs/screenshots/kyverno-policy.png)

---

### Invalid Workload Rejected

Kyverno rejected a workload that did not include the required CPU and memory configuration.

![Invalid Workload Rejected](docs/screenshots/invalid-workload-rejected.png)

---

### Valid Workload Running

A compliant workload was admitted and successfully deployed.

![Valid Workload Running](docs/screenshots/valid-workload-running.png)

---

## Repository Structure

```text
.
├── terraform/                  # AWS, EKS, Argo CD, and Kyverno
├── charts/                     # Kyverno governance policy Helm chart
├── gitops/                     # Argo CD Applications and workloads
├── tests/                      # Kyverno policy unit tests
├── workloads/                  # Valid and invalid test manifests
├── scripts/                    # Bootstrap, validation, test, and destroy scripts
├── docs/screenshots/           # Project screenshots
├── .github/workflows/          # CI checks
└── README.md
```

---

## Deployment

You need Terraform 1.11 or later, the AWS CLI with credentials, and `kubectl`.

### 1. Configure Terraform

```bash
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

Set `cluster_endpoint_public_access_cidrs` to your own public IP address. It has no default, and a range open to the whole internet is refused:

```hcl
cluster_endpoint_public_access_cidrs = ["203.0.113.10/32"]
```

For anything beyond a short demo, store the state remotely with locking: copy `terraform/backend.tf.example` to `terraform/backend.tf` and set your S3 bucket.

### 2. Deploy the Infrastructure

```bash
terraform -chdir=terraform init
terraform -chdir=terraform plan -out=tfplan
terraform -chdir=terraform apply tfplan
```

Plan files contain the full Terraform state. Git ignores them; never commit or share them.

### 3. Connect to Amazon EKS

```bash
aws eks update-kubeconfig \
  --region us-east-1 \
  --name eks-kyverno-demo-dev
```

Verify the cluster:

```bash
kubectl get nodes
kubectl get pods -n argocd
kubectl get pods -n kyverno
```

### 4. Bootstrap Argo CD Applications

```bash
bash scripts/bootstrap-argocd.sh \
  https://github.com/YOUR_USERNAME/eks-kyverno-policy-as-code.git
```

The scripts stop if `kubectl` points at a cluster other than `eks-kyverno-demo-dev`. If you changed the project name or environment, set `CLUSTER_NAME` to match.

Verify the applications:

```bash
kubectl get applications -n argocd
```

Expected status:

```text
NAME                          SYNC STATUS   HEALTH STATUS
kyverno-governance-policies   Synced        Healthy
policy-compliant-sample-app   Synced        Healthy
```

### 5. Test the Policy

```bash
bash scripts/test-policy.sh
```

This checks on the live cluster that incomplete workloads are rejected by the policy, and that a compliant one starts. It uses a temporary namespace and removes it afterwards.

### 6. Open the Argo CD UI

```bash
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

Open https://localhost:8080 and accept the self-signed certificate. Log in as `admin`; `terraform -chdir=terraform output argocd_admin_password` prints the command that shows the password.

---

## GitOps Self-Healing

Argo CD continuously compares the live cluster with the desired state stored in Git.

Create manual drift:

```bash
kubectl scale deployment policy-compliant-nginx \
  --replicas=5 \
  -n policy-demo
```

Argo CD detects the change and restores the two replicas defined in Git.

This demonstrates:

* Git as the source of truth
* Continuous reconciliation
* Drift detection
* Automated recovery

---

## Troubleshooting Experience

During deployment, Argo CD and Kyverno Pods remained in `Pending` status.

The Kubernetes scheduler reported:

```text
0/2 nodes are available: 2 Too many pods
```

The issue was not caused by CPU or memory exhaustion. The nodes were `t3.micro` instances, and the AWS VPC CNI networking model limits each of those to 4 Pods.

Changing the node group to `t3.medium`, which allows 17 Pods per node, gave the platform Pods enough room on two nodes. Terraform now refuses instance types that are too small.

This demonstrated practical experience with:

* Kubernetes scheduler events
* EKS Pod-density limits
* AWS VPC CNI networking
* Helm deployment troubleshooting
* Managed node group sizing

---

## Design Decisions

### Terraform owns infrastructure

Terraform manages:

* VPC and subnets
* NAT gateway
* IAM roles
* Amazon EKS
* Managed node groups
* Argo CD installation
* Kyverno installation

### Argo CD owns Kubernetes configuration

Argo CD manages:

* Kyverno policies
* Application namespaces
* Deployments
* Services

This separation prevents Terraform and Argo CD from managing the same resources.

### Kyverno runs in Enforce mode

Noncompliant workloads are blocked before deployment.

In a production environment, policies would normally begin in `Audit` mode before moving to `Enforce`.

---

## CI Validation

GitHub Actions runs three jobs on every pull request:

| Job         | What it checks                                                                                                  |
| ----------- | --------------------------------------------------------------------------------------------------------------- |
| `terraform` | Formatting, locked provider versions, and configuration                                                         |
| `policy`    | Shell scripts, policy unit tests, manifest schemas, and that Argo CD complies with the policy it deploys        |
| `admission` | Real admission decisions, with Kyverno and the policy installed on a disposable Kubernetes cluster              |

Run the offline policy checks yourself with `bash scripts/validate.sh`. They need `helm`, `kyverno`, and `kubeconform`.

---

## Lessons Learned

* Provisioning Amazon EKS with Terraform
* Designing ownership boundaries between Terraform and Argo CD
* Implementing GitOps reconciliation and self-healing
* Enforcing Kubernetes policies with Kyverno
* Troubleshooting failed Helm releases
* Investigating Kubernetes scheduler events
* Understanding EKS Pod-capacity limitations
* Sizing managed node groups
* Testing valid and invalid workloads
* Testing policies and Terraform in CI

---

## Future Improvements

* Add development, staging, and production environments
* Add Karpenter or Cluster Autoscaler
* Enable VPC CNI prefix delegation
* Add Prometheus and Grafana
* Add External Secrets Operator
* Block privileged containers
* Block the `latest` image tag
* Require non-root containers
* Restrict images to trusted registries

---

## Cleanup

```bash
bash scripts/destroy.sh
```

This deletes the Argo CD Applications first, while Argo CD can still clean up after them, and then runs `terraform destroy`, which asks for confirmation.

Amazon EKS, EC2 worker nodes, and NAT gateways generate AWS charges, so the environment should be destroyed when testing is complete.

---

## Resume Bullet

> Built a GitOps-based Kubernetes governance platform on Amazon EKS using Terraform, Argo CD, Helm, and Kyverno; automated infrastructure provisioning, enforced container resource requirements through admission control, implemented drift correction, and troubleshot EKS Pod-density and Helm deployment failures.

---

## Maintainer

[ARSH871-bot](https://github.com/ARSH871-bot)
