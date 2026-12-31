/*
 * AgentCore agent runtime infrastructure.
 *
 * Purpose:
 *   Deploy the Strands agent to AgentCore Runtime behind Cognito JWT authentication.
 *
 * Responsibilities:
 *   - Publish the agent container image and define the runtime execution role.
 *   - Configure inbound JWT authentication and forward the caller's token to the agent.
 *   - Retain and encrypt the runtime's CloudWatch logs.
 */

###############################
# Runtime inputs:
# AgentCore runtime names allow only letters, digits, and underscores.
###############################

locals {
  agent_runtime_name = "agent_guard_${var.environment}_agent"
  agent_image        = jsondecode(file("${path.module}/../artifacts/agentcore/agent/image.json"))
}

###############################
# Agent image
###############################

# Keep every published agent image under its own immutable tag.
resource "aws_ecr_repository" "agent" {
  name                 = "${local.name}-agent"
  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration {
    scan_on_push = true
  }
  encryption_configuration {
    encryption_type = "KMS"
  }
}

# The AWS provider cannot upload images, so the approved apply pushes the exact image built for the plan.
resource "terraform_data" "agent_image" {
  triggers_replace = {
    image_id       = local.agent_image.image_id
    archive_sha256 = local.agent_image.archive_sha256
    repository     = aws_ecr_repository.agent.repository_url
  }
  provisioner "local-exec" {
    command = "python3 ../scripts/publish_runtime.py"
    environment = {
      RUNTIME_REPOSITORY     = self.triggers_replace.repository
      RUNTIME_IMAGE_ID       = self.triggers_replace.image_id
      RUNTIME_ARCHIVE_SHA256 = self.triggers_replace.archive_sha256
    }
  }
  lifecycle {
    precondition {
      condition     = local.agent_image.platform == "linux/arm64" && can(regex("^sha256:[0-9a-f]{64}$", local.agent_image.image_id)) && can(regex("^[0-9a-f]{64}$", local.agent_image.archive_sha256))
      error_message = "The deployment build must contain a verified Linux ARM64 agent image."
    }
  }
}

###############################
# Execution role:
# Allow the runtime to pull its image, log, trace, and invoke the chat model.
###############################

# Only AgentCore in this account may assume the runtime role.
data "aws_iam_policy_document" "agent_runtime_trust" {
  provider = aws.policy

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["bedrock-agentcore.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:bedrock-agentcore:${var.region}:${data.aws_caller_identity.current.account_id}:*"]
    }
  }
}

# Image, logging, tracing, metrics, and workload identity permissions.
data "aws_iam_policy_document" "agent_runtime" {
  provider = aws.policy

  statement {
    effect    = "Allow"
    actions   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
    resources = [aws_ecr_repository.agent.arn]
  }

  statement {
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
    # Registry login does not support resource-level permissions.
  }

  statement {
    effect    = "Allow"
    actions   = ["logs:CreateLogGroup", "logs:DescribeLogStreams"]
    resources = ["arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/bedrock-agentcore/runtimes/${local.agent_runtime_name}-*"]
  }

  statement {
    effect    = "Allow"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:*"]
  }

  statement {
    effect    = "Allow"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/bedrock-agentcore/runtimes/${local.agent_runtime_name}-*:log-stream:*"]
  }

  statement {
    effect = "Allow"
    actions = [
      "xray:PutTraceSegments",
      "xray:PutTelemetryRecords",
      "xray:GetSamplingRules",
      "xray:GetSamplingTargets",
    ]
    resources = ["*"]
    # X-Ray ingestion does not support resource-level permissions.
  }

  statement {
    effect    = "Allow"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["bedrock-agentcore"]
    }
  }

  statement {
    effect = "Allow"
    actions = [
      "bedrock-agentcore:GetWorkloadAccessToken",
      "bedrock-agentcore:GetWorkloadAccessTokenForJWT",
      "bedrock-agentcore:GetWorkloadAccessTokenForUserId",
    ]
    resources = [
      "arn:${data.aws_partition.current.partition}:bedrock-agentcore:${var.region}:${data.aws_caller_identity.current.account_id}:workload-identity-directory/default",
      "arn:${data.aws_partition.current.partition}:bedrock-agentcore:${var.region}:${data.aws_caller_identity.current.account_id}:workload-identity-directory/default/workload-identity/${local.agent_runtime_name}-*",
    ]
  }
}

# Allow AgentCore to assume the runtime role.
resource "aws_iam_role" "agent_runtime" {
  name               = "${local.name}-agent-runtime"
  assume_role_policy = data.aws_iam_policy_document.agent_runtime_trust.json
}

resource "aws_iam_role_policy" "agent_runtime" {
  role   = aws_iam_role.agent_runtime.id
  policy = data.aws_iam_policy_document.agent_runtime.json
}

# Reuse the chat model permissions scoped to the application inference profile.
resource "aws_iam_role_policy" "agent_runtime_bedrock" {
  role   = aws_iam_role.agent_runtime.id
  policy = data.aws_iam_policy_document.stream_bedrock.json
}

###############################
# Agent runtime:
# The CLI calls the runtime with a Cognito JWT, which the agent forwards to Gateway.
###############################

# Run the agent image in an isolated AgentCore microVM.
resource "aws_bedrockagentcore_agent_runtime" "agent" {
  agent_runtime_name = local.agent_runtime_name
  description        = "${local.name} Strands agent"
  role_arn           = aws_iam_role.agent_runtime.arn
  agent_runtime_artifact {
    container_configuration {
      container_uri = "${aws_ecr_repository.agent.repository_url}:${replace(local.agent_image.image_id, ":", "-")}"
    }
  }
  authorizer_configuration {
    custom_jwt_authorizer {
      discovery_url   = "https://cognito-idp.${var.region}.amazonaws.com/${aws_cognito_user_pool.users.id}/.well-known/openid-configuration"
      allowed_clients = [aws_cognito_user_pool_client.web.id]
    }
  }
  network_configuration {
    network_mode = "PUBLIC"
  }
  request_header_configuration {
    request_header_allowlist = ["Authorization"]
  }
  environment_variables = {
    BEDROCK_INFERENCE_PROFILE_ARN = aws_bedrock_inference_profile.chat.arn

    # Strands and the AWS OpenTelemetry distribution record prompts and replies by default.
    OTEL_SEMCONV_STABILITY_OPT_IN                      = "gen_ai_unredacted_attributes="
    OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT = "false"
  }
  depends_on = [terraform_data.agent_image, aws_iam_role_policy.agent_runtime, aws_iam_role_policy.agent_runtime_bedrock]
}

###############################
# Observability:
# Prompts must stay out of logs and traces, so request-payload log delivery stays disabled.
###############################

# Retain and encrypt the runtime log group before the first invocation creates it.
resource "aws_cloudwatch_log_group" "agent_runtime" {
  name              = "/aws/bedrock-agentcore/runtimes/${aws_bedrockagentcore_agent_runtime.agent.agent_runtime_id}-DEFAULT"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.logs.arn
}
