/*
 * Authenticated web application infrastructure.
 *
 * Purpose:
 *   Serve the web application and its authenticated API behind shared edge protection.
 *
 * Responsibilities:
 *   - Configure Cognito users, the public client and REST API routes.
 *   - Deliver private frontend assets through CloudFront and scoped origin policies.
 *   - Protect the edge and regional API with WAF and monitor API behavior.
 */

###############################
# User Directory and Password Policies
###############################

resource "aws_cognito_user_pool" "users" {
  name                     = local.name
  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]
  deletion_protection      = "ACTIVE"
  username_configuration {
    case_sensitive = false
  }
  admin_create_user_config {
    allow_admin_create_user_only = true
  }
  password_policy {
    minimum_length                   = 12
    require_lowercase                = true
    require_uppercase                = true
    require_numbers                  = true
    require_symbols                  = true
    temporary_password_validity_days = 3
  }
  account_recovery_setting {
    recovery_mechanism {
      name     = "verified_email"
      priority = 1
    }
  }
}

###############################
# Browser Authentication Client
###############################

resource "aws_cognito_user_pool_client" "web" {
  name                          = "${local.name}-web"
  user_pool_id                  = aws_cognito_user_pool.users.id
  generate_secret               = false
  explicit_auth_flows           = ["ALLOW_USER_SRP_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"]
  prevent_user_existence_errors = "ENABLED"
  enable_token_revocation       = true
  access_token_validity         = 15
  id_token_validity             = 15
  refresh_token_validity        = 1
  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }
  read_attributes  = ["email", "email_verified", "sub"]
  write_attributes = ["email"]
}

###############################
# OpenAPI and REST API Deployment
###############################

locals {
  openapi = templatefile("${path.module}/../artifacts/openapi.json.tftpl", {
    region   = var.region, partition = data.aws_partition.current.partition,
    pool_arn = aws_cognito_user_pool.users.arn, client_id = aws_cognito_user_pool_client.web.id,
    api_arn  = aws_lambda_function.app["api"].arn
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
  depends_on = [aws_lambda_permission.api, aws_lambda_permission.stream, aws_lambda_permission.history]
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
  assume_role_policy = data.aws_iam_policy_document.gateway_trust.json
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

###############################
# Private Frontend Storage
###############################

resource "aws_s3_bucket" "web" {
  bucket_prefix = "${local.name}-web-"
}

resource "aws_s3_bucket_public_access_block" "web" {
  bucket                  = aws_s3_bucket.web.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "web" {
  bucket = aws_s3_bucket.web.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "web" {
  bucket = aws_s3_bucket.web.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "web" {
  bucket = aws_s3_bucket.web.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "web" {
  bucket = aws_s3_bucket.web.id
  rule {
    id     = "retire-replaced-assets"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
    noncurrent_version_expiration { noncurrent_days = 30 }
  }
}

resource "aws_s3_bucket" "web_failover" {
  bucket_prefix = "${local.name}-web-failover-"
}

resource "aws_s3_bucket_public_access_block" "web_failover" {
  bucket                  = aws_s3_bucket.web_failover.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "web_failover" {
  bucket = aws_s3_bucket.web_failover.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "web_failover" {
  bucket = aws_s3_bucket.web_failover.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "web_failover" {
  bucket = aws_s3_bucket.web_failover.id
  rule {
    id     = "retire-replaced-assets"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
    noncurrent_version_expiration { noncurrent_days = 30 }
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "web_failover" {
  bucket = aws_s3_bucket.web_failover.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

###############################
# CloudFront Origin Access
###############################

resource "aws_cloudfront_origin_access_control" "web" {
  name                              = local.name
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

###############################
# Frontend Navigation and Security Headers
###############################

resource "aws_cloudfront_function" "navigation" {
  name    = "${local.name}-navigation"
  runtime = "cloudfront-js-2.0"
  publish = true
  code    = file("${path.module}/navigation.js")
}

# Retain the old policy until both environments have detached it.
resource "aws_cloudfront_response_headers_policy" "web" {
  name = local.name
  security_headers_config {
    content_security_policy {
      content_security_policy = "default-src 'self'; script-src 'self'; style-src 'self' 'sha256-iAGIZ2xU8tbmsTX6aVyErAahXRuh1mb0u3OJRgcG6XY=' 'sha256-wrTJ3KbYm8BEspy5fhe/M37ufqzrYZ2e1kTyI3tdU4Y='; connect-src 'self' https://cognito-idp.${var.region}.amazonaws.com; img-src 'self' data:; font-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'; object-src 'none'"
      override                = true
    }
    content_type_options { override = true }
    frame_options {
      frame_option = "DENY"
      override     = true
    }
    referrer_policy {
      referrer_policy = "no-referrer"
      override        = true
    }
    strict_transport_security {
      access_control_max_age_sec = 31536000
      preload                    = true
      include_subdomains         = true
      override                   = true
    }
  }
  custom_headers_config {
    items {
      header   = "Permissions-Policy"
      value    = "camera=(), microphone=(), geolocation=()"
      override = true
    }
  }
}

data "aws_cloudfront_response_headers_policy" "web" {
  name = "Managed-SecurityHeadersPolicy"
}

###############################
# Frontend and API Distribution
###############################

resource "aws_cloudfront_distribution" "web" {
  enabled             = true
  is_ipv6_enabled     = true
  default_root_object = "index.html"
  price_class         = "PriceClass_All"
  web_acl_id          = aws_wafv2_web_acl.web.arn
  origin {
    domain_name              = aws_s3_bucket.web.bucket_regional_domain_name
    origin_id                = "web"
    origin_access_control_id = aws_cloudfront_origin_access_control.web.id
  }
  origin {
    domain_name = "${aws_api_gateway_rest_api.api.id}.execute-api.${var.region}.amazonaws.com"
    origin_id   = "api"
    origin_path = "/${var.environment}"
    custom_header {
      name  = "X-Origin-Verify"
      value = sensitive(random_password.api_origin[var.api_origin_active_slot].result)
    }
    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
      origin_read_timeout    = 60
    }
  }
  default_cache_behavior {
    target_origin_id           = "web"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD"]
    cached_methods             = ["GET", "HEAD"]
    cache_policy_id            = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.web.id
    compress                   = true
    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.navigation.arn
    }
  }
  ordered_cache_behavior {
    path_pattern               = "/api/*"
    target_origin_id           = "api"
    viewer_protocol_policy     = "https-only"
    allowed_methods            = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods             = ["GET", "HEAD"]
    cache_policy_id            = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
    origin_request_policy_id   = "b689b0a8-53d0-40ab-baf2-68738e2966ac"
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.web.id
    compress                   = false
  }
  restrictions {
    geo_restriction { restriction_type = "none" }
  }
  viewer_certificate { cloudfront_default_certificate = true }
}

###############################
# Frontend Assets and Runtime Configuration
###############################

locals {
  mime = { html = "text/html", js = "text/javascript", css = "text/css", svg = "image/svg+xml", json = "application/json", woff2 = "font/woff2" }
}

resource "aws_s3_object" "frontend" {
  for_each      = fileset("${path.module}/../artifacts/frontend", "**")
  bucket        = aws_s3_bucket.web.id
  key           = each.value
  source        = "${path.module}/../artifacts/frontend/${each.value}"
  source_hash   = filesha256("${path.module}/../artifacts/frontend/${each.value}")
  content_type  = lookup(local.mime, reverse(split(".", each.value))[0], "application/octet-stream")
  cache_control = "no-cache"
}

resource "aws_s3_object" "config" {
  bucket        = aws_s3_bucket.web.id
  key           = "runtime-config.json"
  content_type  = "application/json"
  cache_control = "no-store"
  content       = jsonencode({ region = var.region, userPoolId = aws_cognito_user_pool.users.id, clientId = aws_cognito_user_pool_client.web.id })
}

resource "aws_s3_object" "frontend_failover" {
  for_each      = fileset("${path.module}/../artifacts/frontend", "**")
  bucket        = aws_s3_bucket.web_failover.id
  key           = each.value
  source        = "${path.module}/../artifacts/frontend/${each.value}"
  source_hash   = filesha256("${path.module}/../artifacts/frontend/${each.value}")
  content_type  = lookup(local.mime, reverse(split(".", each.value))[0], "application/octet-stream")
  cache_control = "no-cache"
}

resource "aws_s3_object" "config_failover" {
  bucket        = aws_s3_bucket.web_failover.id
  key           = "runtime-config.json"
  content_type  = "application/json"
  cache_control = "no-store"
  content       = jsonencode({ region = var.region, userPoolId = aws_cognito_user_pool.users.id, clientId = aws_cognito_user_pool_client.web.id })
}

###############################
# Deployment Outputs
###############################

output "website_url" {
  description = "HTTPS URL of the CloudFront distribution serving the web application."
  value       = "https://${aws_cloudfront_distribution.web.domain_name}"
}

output "user_pool_id" {
  description = "Cognito user pool ID for invited application users."
  value       = aws_cognito_user_pool.users.id
}

###############################
# Private frontend origins:
# CloudFront origin access and HTTPS enforcement.
###############################

data "aws_iam_policy_document" "web" {
  provider = aws.policy

  statement {
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.web.arn}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.web.arn]
    }
  }

  statement {
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.web.arn,
      "${aws_s3_bucket.web.arn}/*",
    ]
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

# Backup origin access and HTTPS enforcement.
data "aws_iam_policy_document" "web_failover" {
  provider = aws.policy

  statement {
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.web_failover.arn}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.web.arn]
    }
  }

  statement {
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.web_failover.arn,
      "${aws_s3_bucket.web_failover.arn}/*",
    ]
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

# Enforce distribution-scoped origin access and deny unencrypted requests.
resource "aws_s3_bucket_policy" "web" {
  bucket     = aws_s3_bucket.web.id
  policy     = data.aws_iam_policy_document.web.json
  depends_on = [aws_s3_bucket_public_access_block.web]
}

resource "aws_s3_bucket_policy" "web_failover" {
  bucket     = aws_s3_bucket.web_failover.id
  policy     = data.aws_iam_policy_document.web_failover.json
  depends_on = [aws_s3_bucket_public_access_block.web_failover]
}

resource "aws_wafv2_web_acl" "web" {
  #checkov:skip=CKV2_AWS_31:WAF request logging is not included in the CloudFront Free plan.
  region = "us-east-1"
  name   = local.name
  scope  = "CLOUDFRONT"

  default_action {
    allow {}
  }

  # Block IP addresses exceeding 2,000 requests in five minutes, except the playground canary address.
  rule {
    name     = "rate-limit"
    priority = 0
    action {
      block {}
    }
    statement {
      rate_based_statement {
        aggregate_key_type    = "IP"
        evaluation_window_sec = 300
        limit                 = 2000
        dynamic "scope_down_statement" {
          for_each = aws_wafv2_ip_set.canary
          content {
            not_statement {
              statement {
                ip_set_reference_statement {
                  arn = scope_down_statement.value.arn
                }
              }
            }
          }
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = false
      metric_name                = "rate-limit"
      sampled_requests_enabled   = false
    }
  }

  # Apply AWS managed protection against common web attacks.
  rule {
    name     = "common-rules"
    priority = 1
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = false
      metric_name                = "common-rules"
      sampled_requests_enabled   = false
    }
  }

  # Block known malicious request patterns with AWS managed rules.
  rule {
    name     = "known-bad-inputs"
    priority = 2
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = false
      metric_name                = "known-bad-inputs"
      sampled_requests_enabled   = false
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = false
    metric_name                = local.name
    sampled_requests_enabled   = false
  }
}

resource "aws_pricingplanmanager_subscription" "web" {
  plan_family   = "CloudFront"
  plan_tier     = "FREE"
  resource_arns = [aws_cloudfront_distribution.web.arn, aws_wafv2_web_acl.web.arn]
}

###############################
# Regional API origin protection
###############################

# Maintain two secret slots so a replacement can be staged before CloudFront uses it.
resource "random_password" "api_origin" {
  for_each = var.api_origin_generations
  length   = 48
  special  = false
  keepers  = { generation = tostring(each.value) }
}

# Require the CloudFront origin header before accepting regional API requests.
resource "aws_wafv2_web_acl" "api" {
  #checkov:skip=CKV2_AWS_31:The origin header must not be captured in WAF logs.
  name  = "${local.name}-api-origin"
  scope = "REGIONAL"

  default_action {
    block {}
  }

  data_protection_config {
    data_protection {
      action = "SUBSTITUTION"
      field {
        field_type = "SINGLE_HEADER"
        field_keys = ["x-origin-verify"]
      }
    }
  }

  # Block known malicious request patterns, including Log4j exploits.
  rule {
    name     = "known-bad-inputs"
    priority = 0
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "api-known-bad-inputs"
      sampled_requests_enabled   = false
    }
  }

  # Block anonymizers while counting hosting networks used by legitimate API clients.
  rule {
    name     = "anonymous-ip"
    priority = 1
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesAnonymousIpList"
        vendor_name = "AWS"

        # Cloud-hosted clients, including acceptance runners, still need the origin header.
        rule_action_override {
          name = "HostingProviderIPList"
          action_to_use {
            count {}
          }
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "api-anonymous-ip"
      sampled_requests_enabled   = false
    }
  }

  # Allow either staged origin secret while CloudFront propagates an update.
  rule {
    name     = "origin-header"
    priority = 2
    action {
      allow {}
    }
    statement {
      or_statement {
        dynamic "statement" {
          for_each = random_password.api_origin
          content {
            byte_match_statement {
              field_to_match {
                single_header {
                  name = "x-origin-verify"
                }
              }
              positional_constraint = "EXACTLY"
              search_string         = sensitive(statement.value.result)
              text_transformation {
                priority = 0
                type     = "NONE"
              }
            }
          }
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "api-origin-header"
      sampled_requests_enabled   = false
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name}-api-origin"
    sampled_requests_enabled   = false
  }
}

# Attach the origin guard after CloudFront has deployed its header.
resource "aws_wafv2_web_acl_association" "api" {
  resource_arn = aws_api_gateway_stage.api.arn
  web_acl_arn  = aws_wafv2_web_acl.api.arn
  depends_on   = [aws_cloudfront_distribution.web]
}
