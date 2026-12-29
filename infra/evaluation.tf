/*
 * Manual evaluation campaigns.
 *
 * Purpose:
 *   Launch bounded synthetic application benchmarks from the AWS console.
 *
 * Responsibilities:
 *   - Isolate campaign captures and atomically reserve a shared spending allowance.
 *   - Invoke the signed Cognito-authenticated campaign worker sequentially.
 *   - Keep credentials and captured content out of workflow history and logs.
 */

###############################
# Private experiment storage
###############################

# Store synthetic captures separately from public deployment artifacts and ordinary logs.
resource "aws_s3_bucket" "evaluation" {
  count         = local.canary_enabled ? 1 : 0
  bucket_prefix = substr("${local.name}-evaluation-", 0, 37)
}

# Reject public bucket and object access.
resource "aws_s3_bucket_public_access_block" "evaluation" {
  count                   = local.canary_enabled ? 1 : 0
  bucket                  = aws_s3_bucket.evaluation[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Keep prior capture versions available for investigation until their retention expires.
resource "aws_s3_bucket_versioning" "evaluation" {
  count  = local.canary_enabled ? 1 : 0
  bucket = aws_s3_bucket.evaluation[0].id
  versioning_configuration { status = "Enabled" }
}

# Encrypt every capture with the existing playground test key.
resource "aws_s3_bucket_server_side_encryption_configuration" "evaluation" {
  count  = local.canary_enabled ? 1 : 0
  bucket = aws_s3_bucket.evaluation[0].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.e2e[0].arn
    }
    bucket_key_enabled = true
  }
}

# Expire current and superseded synthetic captures after thirty days.
resource "aws_s3_bucket_lifecycle_configuration" "evaluation" {
  count  = local.canary_enabled ? 1 : 0
  bucket = aws_s3_bucket.evaluation[0].id
  rule {
    id     = "expire-captures"
    status = "Enabled"
    filter {}
    expiration { days = 30 }
    noncurrent_version_expiration { noncurrent_days = 30 }
    abort_incomplete_multipart_upload { days_after_initiation = 1 }
  }
}

# Require TLS even for otherwise authorized experiment readers.
data "aws_iam_policy_document" "evaluation_bucket" {
  provider = aws.policy
  count    = local.canary_enabled ? 1 : 0
  statement {
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.evaluation[0].arn, "${aws_s3_bucket.evaluation[0].arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

# Attach transport enforcement after blocking public access.
resource "aws_s3_bucket_policy" "evaluation" {
  count      = local.canary_enabled ? 1 : 0
  bucket     = aws_s3_bucket.evaluation[0].id
  policy     = data.aws_iam_policy_document.evaluation_bucket[0].json
  depends_on = [aws_s3_bucket_public_access_block.evaluation]
}

# Serialize phase ownership and spending independently of Step Functions redrives.
resource "aws_dynamodb_table" "evaluation" {
  count        = local.canary_enabled ? 1 : 0
  name         = "${local.name}-evaluation"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"
  attribute {
    name = "id"
    type = "S"
  }
  ttl {
    attribute_name = "expires"
    enabled        = true
  }
  point_in_time_recovery { enabled = true }
  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.coordination.arn
  }
}

###############################
# Worker permissions and deployment
###############################

# Grant only campaign storage, two CI credentials, deployment reads and one evaluator.
data "aws_iam_policy_document" "evaluation_worker" {
  provider = aws.policy
  count    = local.canary_enabled ? 1 : 0
  statement {
    actions   = ["dynamodb:PutItem", "dynamodb:GetItem", "dynamodb:UpdateItem"]
    resources = [aws_dynamodb_table.evaluation[0].arn]
  }
  statement {
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${aws_s3_bucket.evaluation[0].arn}/campaigns/*"]
  }
  statement {
    actions   = ["ssm:GetParameter"]
    resources = [for role in ["reader-4", "evaluator-4"] : aws_ssm_parameter.e2e[role].arn]
  }
  statement {
    actions   = ["kms:Decrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
    resources = [aws_kms_key.e2e[0].arn, aws_kms_key.coordination.arn]
  }
  statement {
    actions   = ["bedrock-agentcore:GetAgentRuntimeEndpoint"]
    resources = [aws_bedrockagentcore_agent_runtime.chat.agent_runtime_arn, aws_bedrockagentcore_agent_runtime_endpoint.chat.agent_runtime_endpoint_arn]
  }
  statement {
    actions   = ["appconfig:ListDeployments"]
    resources = [aws_appconfig_application.chat.arn, "${aws_appconfig_application.chat.arn}/environment/${aws_appconfig_environment.chat.environment_id}"]
  }

  # Evaluate checks the regional account ARN, unlike the global ARN returned by GetEvaluator.
  statement {
    actions   = ["bedrock-agentcore:Evaluate"]
    resources = ["arn:${data.aws_partition.current.partition}:bedrock-agentcore:${var.region}:${data.aws_caller_identity.current.account_id}:evaluator/Builtin.Helpfulness"]
  }
}

# Add campaign permissions to the existing signed-function execution role.
resource "aws_iam_role_policy" "evaluation_worker" {
  count  = local.canary_enabled ? 1 : 0
  role   = aws_iam_role.lambda["evaluation"].id
  policy = data.aws_iam_policy_document.evaluation_worker[0].json
}

# Freeze the expected deployment metadata with the signed worker package.
resource "aws_lambda_function" "evaluation" {
  count                          = local.canary_enabled ? 1 : 0
  function_name                  = "${local.name}-evaluation"
  role                           = aws_iam_role.lambda["evaluation"].arn
  runtime                        = local.functions.evaluation.runtime
  handler                        = local.functions.evaluation.handler
  timeout                        = local.functions.evaluation.timeout
  memory_size                    = 256
  architectures                  = ["arm64"]
  reserved_concurrent_executions = 1
  s3_bucket                      = aws_signer_signing_job.lambda["evaluation"].signed_object[0].s3[0].bucket
  s3_key                         = aws_signer_signing_job.lambda["evaluation"].signed_object[0].s3[0].key
  source_code_hash               = filebase64sha256("${path.module}/../artifacts/evaluation.zip")
  code_signing_config_arn        = aws_lambda_code_signing_config.app.arn
  kms_key_arn                    = aws_kms_key.logs.arn
  tracing_config { mode = "Active" }
  environment {
    variables = {
      CAMPAIGN_TABLE     = aws_dynamodb_table.evaluation[0].name
      CAPTURE_BUCKET     = aws_s3_bucket.evaluation[0].id
      CAPTURE_KEY        = aws_kms_key.e2e[0].arn
      USER_POOL_ID       = aws_cognito_user_pool.users.id
      CLIENT_ID          = aws_cognito_user_pool_client.web.id
      CREDENTIALS_PATH   = "/${local.name}/e2e"
      RUNTIME_ID         = aws_bedrockagentcore_agent_runtime.chat.agent_runtime_id
      RUNTIME_ARN        = aws_bedrockagentcore_agent_runtime.chat.agent_runtime_arn
      RUNTIME_ENDPOINT   = aws_bedrockagentcore_agent_runtime_endpoint.chat.name
      RUNTIME_VERSION    = aws_bedrockagentcore_agent_runtime.chat.agent_runtime_version
      IMAGE_SHA256       = local.chat_image.archive_sha256
      CONFIG_APPLICATION = aws_appconfig_application.chat.id
      CONFIG_ENVIRONMENT = aws_appconfig_environment.chat.environment_id
      CONFIG_DEPLOYMENT  = tostring(aws_appconfig_deployment.chat.deployment_number)
      CONFIG_SHA256      = sha256(jsonencode(local.chat_capabilities))
      CORPUS_SHA256      = filesha256("${path.module}/../backend/lambdas/mock/src/corpus.py")
      MODEL_NAME         = local.chat_model_name
      JUDGE_REGION       = var.region
    }
  }
  depends_on = [aws_iam_role_policy.evaluation_worker, aws_iam_role_policy.lambda, aws_cloudwatch_log_group.lambda, terraform_data.chat_config_ready]
}

###############################
# Manual Standard workflow
###############################

# Let only this account's campaign state machine assume its role.
data "aws_iam_policy_document" "evaluation_trust" {
  provider = aws.policy
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["states.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:states:${var.region}:${data.aws_caller_identity.current.account_id}:stateMachine:${local.name}-evaluation"]
    }
  }
}

# Separate orchestration permissions from credentials and captured content.
resource "aws_iam_role" "evaluation_workflow" {
  count              = local.canary_enabled ? 1 : 0
  name               = "${local.name}-evaluation-workflow"
  assume_role_policy = data.aws_iam_policy_document.evaluation_trust.json
}

# Retain metadata-only workflow logs under the existing encrypted logging policy.
resource "aws_cloudwatch_log_group" "evaluation_workflow" {
  count             = local.canary_enabled ? 1 : 0
  name              = "/aws/vendedlogs/states/${local.name}-evaluation"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.logs.arn
}

# Allow one worker and the AWS log-delivery and tracing APIs that have no resource scope.
data "aws_iam_policy_document" "evaluation_workflow" {
  provider = aws.policy
  count    = local.canary_enabled ? 1 : 0
  statement {
    actions   = ["lambda:InvokeFunction"]
    resources = [aws_lambda_function.evaluation[0].arn]
  }
  statement {
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.e2e[0].arn]
  }
  statement {
    actions = [
      "logs:CreateLogDelivery", "logs:GetLogDelivery", "logs:UpdateLogDelivery", "logs:DeleteLogDelivery",
      "logs:ListLogDeliveries", "logs:PutResourcePolicy", "logs:DescribeResourcePolicies", "logs:DescribeLogGroups",
      "xray:PutTraceSegments", "xray:PutTelemetryRecords", "xray:GetSamplingRules", "xray:GetSamplingTargets",
    ]
    resources = ["*"]
  }
}

# Attach metadata-only orchestration permissions before creating the state machine.
resource "aws_iam_role_policy" "evaluation_workflow" {
  count  = local.canary_enabled ? 1 : 0
  role   = aws_iam_role.evaluation_workflow[0].id
  policy = data.aws_iam_policy_document.evaluation_workflow[0].json
}

# Start manually from the console; sequential execution and durable claims bound paid work.
resource "aws_sfn_state_machine" "evaluation" {
  count      = local.canary_enabled ? 1 : 0
  name       = "${local.name}-evaluation"
  role_arn   = aws_iam_role.evaluation_workflow[0].arn
  type       = "STANDARD"
  definition = templatefile("${path.module}/evaluation/workflow.asl.json.tftpl", { worker_arn = aws_lambda_function.evaluation[0].arn })
  encryption_configuration {
    type                              = "CUSTOMER_MANAGED_KMS_KEY"
    kms_key_id                        = aws_kms_key.e2e[0].arn
    kms_data_key_reuse_period_seconds = 300
  }
  logging_configuration {
    log_destination        = "${aws_cloudwatch_log_group.evaluation_workflow[0].arn}:*"
    include_execution_data = false
    level                  = "ALL"
  }
  tracing_configuration { enabled = true }
  depends_on = [aws_iam_role_policy.evaluation_workflow]
}

output "evaluation_state_machine_arn" {
  description = "Console-launched playground benchmark workflow; null outside playground."
  value       = try(aws_sfn_state_machine.evaluation[0].arn, null)
}

output "evaluation_capture_bucket" {
  description = "Restricted synthetic campaign captures; grant read access only to reviewers."
  value       = try(aws_s3_bucket.evaluation[0].id, null)
}
