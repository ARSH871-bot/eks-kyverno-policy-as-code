resource "helm_release" "kyverno" {
  name       = "kyverno"
  repository = "https://kyverno.github.io/kyverno/"
  chart      = "kyverno"
  version    = var.kyverno_chart_version

  namespace        = "kyverno"
  create_namespace = true

  wait    = true
  timeout = 600

  values = [file("${path.module}/values/kyverno.yaml")]

  # The VPC keeps internet access until the uninstall hooks have pulled their images.
  depends_on = [module.eks, module.vpc]
}
