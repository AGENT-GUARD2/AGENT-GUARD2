/*
 * Synthetic canary execution.
 *
 * Purpose:
 *   Deploy on-demand flow and load canaries in the playground environment.
 *
 * Responsibilities:
 *   - Select playground-only accounts and bounded canary runs.
 *   - Grant the canary execution role and deploy unscheduled chat flows.
 */

locals {
  canary_enabled = var.environment == "playground"
  canary_runtime = "syn-nodejs-5.5"
  canaries = local.canary_enabled ? {
    # Load starts users over two minutes: Bedrock GetPrompt allows 10 requests per second per account.
    flows = { users = 2, max_prompts = 40, min_success = 100, timeout = 300, memory = 1024, ramp = 0 }
    load  = { users = 100, max_prompts = 1000, min_success = 95, timeout = 840, memory = 2048, ramp = 120 }
  } : {}
}

###############################
# Canary execution role:
# Write run artifacts, run in the VPC and read only the canary credentials.
###############################

data "aws_iam_policy_document" "canary_trust" {
  provider = aws.policy
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

# Let the canary function assume its role.
resource "aws_iam_role" "canary" {
  count              = local.canary_enabled ? 1 : 0
  name               = "${local.name}-canary"
  assume_role_policy = data.aws_iam_policy_document.canary_trust.json
}

# Grant the AWS-managed logging and network interface permissions Lambda needs inside a VPC.
resource "aws_iam_role_policy_attachment" "canary_vpc" {
  count      = local.canary_enabled ? 1 : 0
  role       = aws_iam_role.canary[0].name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

data "aws_iam_policy_document" "canary" {
  provider = aws.policy
  count    = local.canary_enabled ? 1 : 0
  statement {
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.canary[0].arn}/results/*"]
  }
  statement {
    actions   = ["s3:GetBucketLocation"]
    resources = [aws_s3_bucket.canary[0].arn]
  }
  # Synthetics resolves the artifact bucket region and requires this account-level read.
  statement {
    actions   = ["s3:ListAllMyBuckets"]
    resources = ["*"]
  }
  statement {
    actions = ["ssm:GetParametersByPath"]
    resources = [
      "arn:${data.aws_partition.current.partition}:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/${local.name}/canary",
      "arn:${data.aws_partition.current.partition}:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/${local.name}/canary/*",
    ]
  }
  statement {
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.e2e[0].arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["ssm.${var.region}.amazonaws.com"]
    }
  }
  # Synthetics publishes SuccessPercent and Duration for each run; PutMetricData has no resource ARN.
  statement {
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["CloudWatchSynthetics"]
    }
  }
}

resource "aws_iam_role_policy" "canary" {
  count  = local.canary_enabled ? 1 : 0
  role   = aws_iam_role.canary[0].id
  policy = data.aws_iam_policy_document.canary[0].json
}

###############################
# On-demand flow and load canaries
###############################

# Run the scripted chat flows once per start, from inside the canary VPC.
resource "aws_synthetics_canary" "this" {
  for_each             = local.canaries
  name                 = "${local.name}-${each.key}"
  artifact_s3_location = "s3://${aws_s3_bucket.canary[0].id}/results/${each.key}/"
  execution_role_arn   = aws_iam_role.canary[0].arn
  handler              = "index.handler"
  runtime_version      = local.canary_runtime
  s3_bucket            = aws_s3_object.canary_code[0].bucket
  s3_key               = aws_s3_object.canary_code[0].key
  s3_version           = aws_s3_object.canary_code[0].version_id
  start_canary         = false
  delete_lambda        = true

  schedule {
    expression = "rate(0 minute)"
  }
  run_config {
    timeout_in_seconds = each.value.timeout
    memory_in_mb       = each.value.memory
    environment_variables = {
      BASE_URL            = "https://${aws_cloudfront_distribution.web.domain_name}"
      USER_POOL_ID        = aws_cognito_user_pool.users.id
      CLIENT_ID           = aws_cognito_user_pool_client.web.id
      CREDENTIALS_PATH    = "/${local.name}/canary/"
      CONCURRENCY         = tostring(each.value.users)
      MAX_TOTAL_PROMPTS   = tostring(each.value.max_prompts)
      RAMP_SECONDS        = tostring(each.value.ramp)
      MIN_SUCCESS_PERCENT = tostring(each.value.min_success)
      SCENARIOS           = "all"
    }
  }
  vpc_config {
    subnet_ids         = [for subnet in aws_subnet.canary : subnet.id]
    security_group_ids = [aws_security_group.canary[0].id]
  }
  depends_on = [
    aws_iam_role_policy.canary,
    aws_iam_role_policy_attachment.canary_vpc,
    aws_route_table_association.canary,
  ]
}

output "canary_names" {
  description = "Names of the synthetic canaries deployed in this environment."
  value       = [for canary in aws_synthetics_canary.this : canary.name]
}
