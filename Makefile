TF_DIR := terraform

.PHONY: init fmt validate plan apply kubeconfig argocd-bootstrap argocd-ui check test destroy

init:
	terraform -chdir=$(TF_DIR) init

fmt:
	terraform -chdir=$(TF_DIR) fmt -recursive

validate:
	terraform -chdir=$(TF_DIR) validate

plan:
	terraform -chdir=$(TF_DIR) plan

apply:
	terraform -chdir=$(TF_DIR) apply

kubeconfig:
	aws eks update-kubeconfig --region $$(terraform -chdir=$(TF_DIR) output -raw aws_region 2>/dev/null || echo us-east-1) --name $$(terraform -chdir=$(TF_DIR) output -raw cluster_name)

argocd-bootstrap:
	@test -n "$(REPO_URL)" || (echo "Usage: make argocd-bootstrap REPO_URL=https://github.com/user/repo.git" && exit 1)
	bash scripts/bootstrap-argocd.sh "$(REPO_URL)"

argocd-ui:
	kubectl port-forward svc/argocd-server -n argocd 8080:443

check:
	bash scripts/validate.sh

test:
	bash scripts/test-policy.sh

destroy:
	bash scripts/destroy.sh
