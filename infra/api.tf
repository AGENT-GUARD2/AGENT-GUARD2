###############################
# OpenAPI and REST API Deployment
###############################

locals {
  openapi = templatefile("${path.module}/../artifacts/openapi.json.tftpl", {
    region   = var.region, partition = data.aws_partition.current.partition,
    pool_arn = aws_cognito_user_pool.users.arn, client_id = aws_cognito_user_pool_client.web.id,
    api_arn  = aws_lambda_function.app["api"].arn, stream_arn = aws_lambda_function.app["stream"].arn
  })
}

resource "aws_api_gateway_rest_api" "api" {
  name              = local.name
  body              = local.openapi
  put_rest_api_mode = "overwrite"
  fail_on_warnings  = true
  lifecycle {
    create_before_destroy = true
  }
  endpoint_configuration {
    types = ["REGIONAL"]
  }
}

resource "aws_api_gateway_deployment" "api" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  triggers    = { specification = sha256(local.openapi) }
  lifecycle {
    create_before_destroy = true
  }
  depends_on = [aws_lambda_permission.api, aws_lambda_permission.stream]
}

###############################
# API Access Logs and Stage Settings
###############################

resource "aws_cloudwatch_log_group" "gateway" {
  name              = "/aws/apigateway/${local.name}"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.logs.arn
}

resource "aws_api_gateway_stage" "api" {
  rest_api_id          = aws_api_gateway_rest_api.api.id
  deployment_id        = aws_api_gateway_deployment.api.id
  stage_name           = var.environment
  xray_tracing_enabled = true
  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.gateway.arn
    format          = jsonencode({ requestId = "$context.requestId", status = "$context.status", responseLatency = "$context.responseLatency", integrationLatency = "$context.integration.latency", xrayTraceId = "$context.xrayTraceId" })
  }
  depends_on = [aws_api_gateway_account.logs]
}

resource "aws_api_gateway_method_settings" "api" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  stage_name  = aws_api_gateway_stage.api.stage_name
  method_path = "*/*"
  settings {
    metrics_enabled        = true
    logging_level          = "OFF"
    data_trace_enabled     = false
    throttling_burst_limit = 20
    throttling_rate_limit  = 10
  }
}

###############################
# API Gateway Logging Permissions
###############################

resource "aws_iam_role" "gateway_logs" {
  name               = "${local.name}-gateway-logs"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Principal = { Service = "apigateway.amazonaws.com" }, Action = "sts:AssumeRole" }] })
}

resource "aws_iam_role_policy" "gateway_logs" {
  role = aws_iam_role.gateway_logs.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    {
      Effect = "Allow"
      Action = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:DescribeLogStreams", "logs:PutLogEvents", "logs:GetLogEvents", "logs:FilterLogEvents"]
      Resource = [
        "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/apigateway/agent-guard-*",
        # API Gateway creates this group to validate the account logging role.
        "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/apigateway/welcome",
        "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/apigateway/welcome:*"
      ]
    },
    # DescribeLogGroups does not support resource-level permissions.
    { Effect = "Allow", Action = ["logs:DescribeLogGroups"], Resource = "*" }
  ] })
}
# API Gateway uses one logging role per account/region; share this across dev/prod.
resource "aws_api_gateway_account" "logs" {
  count               = var.environment == "dev" ? 1 : 0
  cloudwatch_role_arn = aws_iam_role.gateway_logs.arn
  depends_on          = [aws_iam_role_policy.gateway_logs]
}

###############################
# API Error Alarms
###############################

resource "aws_cloudwatch_metric_alarm" "gateway" {
  for_each            = toset(["4XXError", "5XXError"])
  alarm_name          = "${local.name}-${each.key}"
  namespace           = "AWS/ApiGateway"
  metric_name         = each.key
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { ApiName = aws_api_gateway_rest_api.api.name, Stage = var.environment }
}

###############################
# API Throttle Detection and Alarm
###############################

resource "aws_cloudwatch_log_metric_filter" "gateway_throttles" {
  name           = "${local.name}-gateway-throttles"
  log_group_name = aws_cloudwatch_log_group.gateway.name
  pattern        = "{ $.status = \"429\" }"
  metric_transformation {
    name          = "GatewayThrottles"
    namespace     = local.name
    value         = "1"
    default_value = 0
  }
}

resource "aws_cloudwatch_metric_alarm" "gateway_throttles" {
  alarm_name          = "${local.name}-gateway-throttles"
  namespace           = local.name
  metric_name         = aws_cloudwatch_log_metric_filter.gateway_throttles.metric_transformation[0].name
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
}
