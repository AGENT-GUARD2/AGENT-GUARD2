###############################
# Lambda Runtime Configuration
###############################

locals {
  functions = {
    api = { runtime = "provided.al2023", handler = "main.lambda_handler", timeout = 25 }
  }
}

###############################
# Lambda Log Groups
###############################

resource "aws_cloudwatch_log_group" "lambda" {
  for_each          = local.functions
  name              = "/aws/lambda/${local.name}-${each.key}"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.logs.arn
}

###############################
# Lambda Execution Permissions
###############################

resource "aws_iam_role" "lambda" {
  for_each = local.functions
  name     = "${local.name}-${each.key}"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{
    Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole"
  }] })
}

resource "aws_iam_role_policy" "lambda" {
  for_each = local.functions
  role     = aws_iam_role.lambda[each.key].id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.lambda[each.key].arn}:*" },
    # X-Ray ingestion actions do not support resource-level permissions.
    { Effect = "Allow", Action = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"], Resource = "*" }
  ] })
}

resource "aws_bedrock_inference_profile" "chat" {
  name        = "${local.name}-chat-nova-micro"
  description = "Nova Micro usage for the chat application"
  model_source {
    copy_from = "arn:${data.aws_partition.current.partition}:bedrock:${var.region}:${data.aws_caller_identity.current.account_id}:inference-profile/eu.amazon.nova-micro-v1:0"
  }
}

resource "aws_iam_role_policy" "stream_bedrock" {
  role = aws_iam_role.lambda["api"].id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    {
      Effect   = "Allow"
      Action   = ["bedrock:InvokeModelWithResponseStream"]
      Resource = aws_bedrock_inference_profile.chat.arn
    },
    {
      Effect = "Allow"
      Action = ["bedrock:InvokeModelWithResponseStream"]
      Resource = [for region in ["eu-central-1", "eu-north-1", "eu-west-1", "eu-west-3"] :
        "arn:${data.aws_partition.current.partition}:bedrock:${region}::foundation-model/amazon.nova-micro-v1:0"
      ]
      Condition = { StringEquals = { "bedrock:InferenceProfileArn" = aws_bedrock_inference_profile.chat.arn } }
    }
  ] })
}

resource "aws_iam_role_policy" "stream_history" {
  role = aws_iam_role.lambda["api"].id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["dynamodb:Query", "dynamodb:UpdateItem", "dynamodb:PutItem", "dynamodb:DeleteItem", "dynamodb:BatchWriteItem"], Resource = aws_dynamodb_table.chat_memory.arn },
    { Effect = "Allow", Action = ["kms:Decrypt", "kms:DescribeKey", "kms:GenerateDataKey"], Resource = aws_kms_key.chat_memory.arn }
  ] })
}

resource "aws_s3_bucket" "lambda_packages" {
  bucket_prefix = "${local.name}-lambda-packages-"
}

resource "aws_s3_bucket_public_access_block" "lambda_packages" {
  bucket                  = aws_s3_bucket.lambda_packages.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "lambda_packages" {
  bucket = aws_s3_bucket.lambda_packages.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "lambda_packages" {
  bucket = aws_s3_bucket.lambda_packages.id
  rule {
    id     = "retire-old-package-versions"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
    noncurrent_version_expiration { noncurrent_days = 90 }
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "lambda_packages" {
  bucket = aws_s3_bucket.lambda_packages.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_object" "lambda_package" {
  for_each    = local.functions
  bucket      = aws_s3_bucket.lambda_packages.id
  key         = "unsigned/${each.key}.zip"
  source      = "${path.module}/../artifacts/${each.key}.zip"
  source_hash = filebase64sha256("${path.module}/../artifacts/${each.key}.zip")
  depends_on  = [aws_s3_bucket_versioning.lambda_packages]
}

resource "aws_signer_signing_profile" "lambda" {
  platform_id = "AWSLambda-SHA384-ECDSA"
  name_prefix = "agent_guard_${var.environment}_"
}

resource "aws_signer_signing_job" "lambda" {
  for_each     = local.functions
  profile_name = aws_signer_signing_profile.lambda.name
  source {
    s3 {
      bucket  = aws_s3_bucket.lambda_packages.id
      key     = aws_s3_object.lambda_package[each.key].key
      version = aws_s3_object.lambda_package[each.key].version_id
    }
  }
  destination {
    s3 {
      bucket = aws_s3_bucket.lambda_packages.id
      prefix = "signed/${each.key}/"
    }
  }
}

resource "aws_lambda_code_signing_config" "app" {
  allowed_publishers {
    signing_profile_version_arns = [aws_signer_signing_profile.lambda.version_arn]
  }
  policies {
    untrusted_artifact_on_deployment = "Enforce"
  }
}

###############################
# API and Streaming Functions
###############################

resource "aws_lambda_function" "app" {
  for_each                       = local.functions
  function_name                  = "${local.name}-${each.key}"
  role                           = aws_iam_role.lambda[each.key].arn
  runtime                        = each.value.runtime
  handler                        = each.value.handler
  timeout                        = each.value.timeout
  memory_size                    = 256
  architectures                  = ["arm64"]
  reserved_concurrent_executions = 10
  s3_bucket                      = aws_signer_signing_job.lambda[each.key].signed_object[0].s3[0].bucket
  s3_key                         = aws_signer_signing_job.lambda[each.key].signed_object[0].s3[0].key
  source_code_hash               = filebase64sha256("${path.module}/../artifacts/${each.key}.zip")
  code_signing_config_arn        = aws_lambda_code_signing_config.app.arn
  kms_key_arn                    = aws_kms_key.logs.arn
  tracing_config {
    mode = "Active"
  }
  environment {
    variables = merge({
      POWERTOOLS_SERVICE_NAME            = "${local.name}-${each.key}"
      POWERTOOLS_LOG_LEVEL               = "INFO"
      POWERTOOLS_LOGGER_LOG_EVENT        = "false"
      POWERTOOLS_TRACER_CAPTURE_RESPONSE = "false"
      POWERTOOLS_TRACER_CAPTURE_ERROR    = "false"
    }, each.key == "api" ? { BEDROCK_INFERENCE_PROFILE_ARN = aws_bedrock_inference_profile.chat.arn, CHAT_MEMORY_TABLE = aws_dynamodb_table.chat_memory.name } : {})
  }
  depends_on = [aws_iam_role_policy.lambda]
}

###############################
# API Gateway Invocation Permissions
###############################

resource "aws_lambda_permission" "api" {
  for_each       = toset(["healthz", "me"])
  statement_id   = "Gateway-${each.key}"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.app["api"].function_name
  principal      = "apigateway.amazonaws.com"
  source_account = data.aws_caller_identity.current.account_id
  source_arn     = "${aws_api_gateway_rest_api.api.execution_arn}/${var.environment}/GET/api/v1/${each.key}"
}

resource "aws_lambda_permission" "stream" {
  statement_id   = "Gateway-stream"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.app["api"].function_name
  principal      = "apigateway.amazonaws.com"
  source_account = data.aws_caller_identity.current.account_id
  source_arn     = "${aws_api_gateway_rest_api.api.execution_arn}/${var.environment}/POST/api/v1/chat/messages/stream"
}

resource "aws_lambda_permission" "history" {
  for_each       = toset(["GET", "POST"])
  statement_id   = "Gateway-history-${each.key}"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.app["api"].function_name
  principal      = "apigateway.amazonaws.com"
  source_account = data.aws_caller_identity.current.account_id
  source_arn     = "${aws_api_gateway_rest_api.api.execution_arn}/${var.environment}/${each.key}/api/v1/chat/history"
}

###############################
# Application Log Encryption
###############################

resource "aws_kms_key" "logs" {
  description         = "${local.name} application logs"
  enable_key_rotation = true
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Sid = "AccountAdministration", Effect = "Allow", Principal = { AWS = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root" }, Action = "kms:*", Resource = "*" },
    { Sid = "LogEncryption", Effect = "Allow", Principal = { Service = "logs.${var.region}.amazonaws.com" }, Action = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:DescribeKey"], Resource = "*", Condition = { ArnLike = { "kms:EncryptionContext:aws:logs:arn" = "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:*${local.name}*" } } }
  ] })
}

###############################
# Lambda Error and Throttle Alarms
###############################

resource "aws_cloudwatch_metric_alarm" "lambda" {
  for_each            = { for pair in setproduct(keys(local.functions), ["Errors", "Throttles"]) : "${pair[0]}-${pair[1]}" => pair }
  alarm_name          = "${local.name}-${each.key}"
  namespace           = "AWS/Lambda"
  metric_name         = each.value[1]
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { FunctionName = aws_lambda_function.app[each.value[0]].function_name }
}
