resource "helm_release" "argocd" {
  name       = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = var.argocd_chart_version

  namespace        = "argocd"
  create_namespace = true

  wait    = true
  timeout = 600

  values = [file("${path.module}/values/argocd.yaml")]

  # The VPC keeps internet access until the uninstall hooks have pulled their images.
  depends_on = [module.eks, module.vpc]
}
