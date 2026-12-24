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

  depends_on = [module.eks]
}
