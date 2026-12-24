# Run with: terraform test -test-directory=tests/prod -var-file=environments/prod.tfvars
mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }
}
mock_provider "helm" {}

override_module {
  target = module.eks
  outputs = {
    cluster_name                       = "job-tracker-prod"
    cluster_endpoint                   = "https://example.com"
    cluster_certificate_authority_data = "dGVzdA=="
  }
}

override_data {
  target = data.aws_iam_policy_document.tracker_trust
  values = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
}

override_data {
  target = data.aws_iam_policy_document.tracker_table
  values = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
}

variables {
  cluster_endpoint_public_access_cidrs = ["203.0.113.10/32"]
}

run "prod_survives_a_zone_and_a_mistake" {
  command = plan

  assert {
    condition     = length(module.vpc.natgw_ids) == 3 && length(module.vpc.private_subnets) == 3
    error_message = "prod must have a NAT gateway and a private subnet in each of three zones."
  }

  assert {
    condition     = aws_dynamodb_table.tracker.deletion_protection_enabled && aws_dynamodb_table.tracker.point_in_time_recovery[0].enabled
    error_message = "prod data must be protected from deletion and recoverable."
  }

  assert {
    condition     = var.node_min_size >= 3
    error_message = "prod must keep a node in every zone."
  }
}
