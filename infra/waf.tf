/*
 * CloudFront web application firewall.
 *
 * Purpose:
 *   Protect CloudFront and its regional API origin from unwanted requests.
 *
 * Responsibilities:
 *   - Enforce per-IP rate limits, exempting only the playground canary address, and AWS managed threat protections.
 *   - Associate the edge resources with the CloudFront Free subscription.
 *   - Require a rotating origin header and protect it in WAF telemetry.
 */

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
