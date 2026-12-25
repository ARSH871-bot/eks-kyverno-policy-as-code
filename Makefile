# Choose the environment with ENV=prod. The default is dev.
ENV ?= dev
TF := terraform -chdir=terraform
VARS := -var-file=environments/$(ENV).tfvars
export ENVIRONMENT := $(ENV)

.PHONY: init plan apply kubeconfig argocd-bootstrap argocd-ui tracker-ui grafana-ui check test test-node-loss test-restore destroy run

init:
	$(TF) init -reconfigure -backend-config=environments/$(ENV).s3.tfbackend

plan:
	$(TF) plan $(VARS) -out=tfplan

apply:
	$(TF) apply tfplan

kubeconfig:
	aws eks update-kubeconfig --region $$($(TF) output -raw aws_region) --name $$($(TF) output -raw cluster_name)

argocd-bootstrap:
	@test -n "$(REPO_URL)" || (echo "Usage: make argocd-bootstrap REPO_URL=https://github.com/user/repo.git" && exit 1)
	bash scripts/bootstrap-argocd.sh "$(REPO_URL)"

argocd-ui:
	kubectl port-forward svc/argocd-server -n argocd 8080:443

tracker-ui:
	kubectl port-forward svc/job-tracker -n job-tracker 8081:80

grafana-ui:
	kubectl port-forward svc/monitoring-grafana -n monitoring 8082:80

check:
	bash scripts/validate.sh

test:
	bash scripts/test-policy.sh
	bash scripts/test-tracker.sh
	bash scripts/test-monitoring.sh

# Terminates one server. Not part of "make test".
test-node-loss:
	bash scripts/test-node-loss.sh

# Recovers a deleted entry into a temporary table. Takes about ten minutes.
test-restore:
	bash scripts/test-restore.sh

destroy:
	bash scripts/destroy.sh

run:
	cd app && uvicorn --factory tracker.main:create_app --port 8081
