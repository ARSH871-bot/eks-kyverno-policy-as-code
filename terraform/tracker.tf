# Everything the job tracker needs from AWS: one table, and permission for its
# Pods, and only its Pods, to use that table.

resource "aws_dynamodb_table" "tracker" {
  name                        = local.name
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "id"
  deletion_protection_enabled = var.deletion_protection

  attribute {
    name = "id"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }
}

# Free, and keeps database traffic off the NAT gateway and the internet.
resource "aws_vpc_endpoint" "dynamodb" {
  vpc_id          = module.vpc.vpc_id
  service_name    = "com.amazonaws.${var.aws_region}.dynamodb"
  route_table_ids = module.vpc.private_route_table_ids

  tags = {
    Name = "${local.name}-dynamodb"
  }
}

data "aws_iam_policy_document" "tracker_trust" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "tracker_table" {
  statement {
    actions = [
      "dynamodb:DeleteItem",
      "dynamodb:DescribeTable",
      "dynamodb:PutItem",
      "dynamodb:Scan",
      "dynamodb:UpdateItem",
    ]
    resources = [aws_dynamodb_table.tracker.arn]
  }
}

resource "aws_iam_role" "tracker" {
  name               = "${local.name}-tracker"
  assume_role_policy = data.aws_iam_policy_document.tracker_trust.json
}

resource "aws_iam_role_policy" "tracker" {
  name   = "table"
  role   = aws_iam_role.tracker.id
  policy = data.aws_iam_policy_document.tracker_table.json
}

resource "aws_eks_pod_identity_association" "tracker" {
  cluster_name    = module.eks.cluster_name
  namespace       = "job-tracker"
  service_account = "job-tracker"
  role_arn        = aws_iam_role.tracker.arn
}
