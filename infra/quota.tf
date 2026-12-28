/*
 * Shared request coordination and Gateway quota.
 *
 * Purpose:
 *   Bound authenticated tool requests and coordinate short-lived application state.
 *
 * Responsibilities:
 *   - Store scoped coordination records with automatic expiration.
 *   - Check caller quotas before the Gateway dispatches tool requests.
 */

###############################
# Coordination storage
###############################

# Encrypt coordination state with a dedicated rotating key.
data "aws_iam_policy_document" "coordination_key" {
  provider = aws.policy
  statement {
    sid       = "AccountAdministration"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }
}

# Encrypt coordination state with a dedicated rotating key.
resource "aws_kms_key" "coordination" {
  description         = "${local.name} coordination state"
  enable_key_rotation = true
  policy              = data.aws_iam_policy_document.coordination_key.json
}

# Bound quota records by expiry while allowing atomic conditional updates.
resource "aws_dynamodb_table" "coordination" {
  name         = "${local.name}-coordination"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.coordination.arn
  }
}

###############################
# Gateway request quota
###############################

# Allow the quota interceptor to assume its dedicated execution role.
resource "aws_iam_role" "gateway_quota" {
  name               = "${local.name}-gateway-quota"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

# Retain encrypted interceptor logs without request bodies or tokens.
resource "aws_cloudwatch_log_group" "gateway_quota" {
  name              = "/aws/lambda/${local.name}-gateway-quota"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.logs.arn
}

# Restrict quota updates to the coordination table and its encryption key.
data "aws_iam_policy_document" "gateway_quota" {
  provider = aws.policy

  statement {
    actions   = ["dynamodb:UpdateItem"]
    resources = [aws_dynamodb_table.coordination.arn]
    condition {
      test     = "ForAllValues:StringLike"
      variable = "dynamodb:LeadingKeys"
      values   = ["quota#gateway#*"]
    }
  }
  statement {
    actions   = ["kms:Decrypt", "kms:DescribeKey", "kms:GenerateDataKey"]
    resources = [aws_kms_key.coordination.arn]
  }
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.gateway_quota.arn}:*"]
  }
  statement {
    actions   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
    resources = ["*"]
  }
}

# Attach the interceptor's scoped storage and logging permissions.
resource "aws_iam_role_policy" "gateway_quota" {
  role   = aws_iam_role.gateway_quota.id
  policy = data.aws_iam_policy_document.gateway_quota.json
}

# Enforce a per-user tool-call rate using the signed workbench artifact.
resource "aws_lambda_function" "gateway_quota" {
  function_name                  = "${local.name}-gateway-quota"
  role                           = aws_iam_role.gateway_quota.arn
  runtime                        = local.functions.workbench.runtime
  handler                        = "quota.lambda_handler"
  timeout                        = 10
  memory_size                    = 256
  reserved_concurrent_executions = 125
  architectures                  = ["arm64"]
  s3_bucket                      = aws_signer_signing_job.lambda["workbench"].signed_object[0].s3[0].bucket
  s3_key                         = aws_signer_signing_job.lambda["workbench"].signed_object[0].s3[0].key
  source_code_hash               = filebase64sha256("${path.module}/../artifacts/workbench.zip")
  code_signing_config_arn        = aws_lambda_code_signing_config.app.arn
  kms_key_arn                    = aws_kms_key.logs.arn
  tracing_config {
    mode = "Active"
  }
  environment {
    variables = { COORDINATION_TABLE = aws_dynamodb_table.coordination.name }
  }
  depends_on = [aws_iam_role_policy.gateway_quota, aws_cloudwatch_log_group.gateway_quota]
}
