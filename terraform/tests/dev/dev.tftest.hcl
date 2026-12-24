# Run with: terraform test -test-directory=tests/dev -var-file=environments/dev.tfvars
mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }
}
mock_provider "helm" {}

override_module {
  target = module.eks
  outputs = {
    cluster_name                       = "job-tracker-dev"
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

run "dev_is_cheap_and_disposable" {
  command = plan

  assert {
    condition     = length(module.vpc.natgw_ids) == 1
    error_message = "dev must share one NAT gateway."
  }

  assert {
    condition     = !aws_dynamodb_table.tracker.deletion_protection_enabled
    error_message = "dev must be easy to destroy."
  }
}

run "open_api_is_refused" {
  command = plan

  variables {
    cluster_endpoint_public_access_cidrs = ["0.0.0.0/0"]
  }

  expect_failures = [var.cluster_endpoint_public_access_cidrs]
}

run "tiny_nodes_are_refused" {
  command = plan

  variables {
    node_instance_types = ["t3.micro"]
  }

  expect_failures = [var.node_instance_types]
}
