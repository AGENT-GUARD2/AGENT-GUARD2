mock_provider "aws" {
  mock_resource "aws_wafv2_web_acl" {
    override_during = plan
    defaults        = { arn = "arn:aws:wafv2:us-east-1:000000000000:global/webacl/test/test" }
  }
  mock_resource "aws_cloudfront_distribution" {
    override_during = plan
    defaults        = { arn = "arn:aws:cloudfront::000000000000:distribution/test" }
  }
  mock_resource "aws_cloudfront_response_headers_policy" {
    override_during = plan
    defaults        = { id = "legacy-headers-policy" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "000000000000" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_cloudfront_response_headers_policy" {
    defaults = { id = "67f7725c-6f97-4210-82d7-5512b31e9d03" }
  }
}

run "dev_security_boundaries" {
  command = plan
  override_resource {
    target          = aws_kms_key.logs
    override_during = plan
    values          = { arn = "arn:aws:kms:eu-west-3:000000000000:key/test" }
  }
  override_resource {
    target          = aws_kms_key.chat_memory
    override_during = plan
    values          = { arn = "arn:aws:kms:eu-west-3:000000000000:key/chat-memory" }
  }
  override_resource {
    target          = aws_lambda_code_signing_config.app
    override_during = plan
    values          = { arn = "arn:aws:lambda:eu-west-3:000000000000:code-signing-config:test" }
  }
  override_resource {
    target          = aws_bedrock_inference_profile.chat
    override_during = plan
    values          = { arn = "arn:aws:bedrock:eu-west-3:000000000000:application-inference-profile/test" }
  }
  variables {
    environment = "dev"
  }
  assert {
    condition     = aws_cognito_user_pool.users.admin_create_user_config[0].allow_admin_create_user_only && !aws_cognito_user_pool_client.web.generate_secret
    error_message = "The user pool must be invitation-only with a public app client."
  }
  assert {
    condition     = alltrue([for fn in aws_lambda_function.app : fn.architectures == tolist(["arm64"]) && fn.tracing_config[0].mode == "Active"])
    error_message = "Both Lambdas must run on ARM64 with tracing."
  }
  assert {
    condition     = aws_lambda_function.app["api"].runtime == "provided.al2023"
    error_message = "The API Lambda must use Python 3.14."
  }
  assert {
    condition = (
      aws_dynamodb_table.chat_memory.hash_key == "user_partition_key" &&
      aws_dynamodb_table.chat_memory.range_key == "record_sort_key" &&
      aws_dynamodb_table.chat_memory.billing_mode == "PAY_PER_REQUEST" &&
      aws_dynamodb_table.chat_memory.deletion_protection_enabled &&
      aws_dynamodb_table.chat_memory.point_in_time_recovery[0].enabled &&
      aws_dynamodb_table.chat_memory.server_side_encryption[0].kms_key_arn == aws_kms_key.chat_memory.arn
    )
    error_message = "Chat history must use protected, recoverable, encrypted storage."
  }
  assert {
    condition = (
      aws_lambda_function.app["api"].environment[0].variables.CHAT_MEMORY_TABLE == aws_dynamodb_table.chat_memory.name &&
      aws_lambda_permission.history["POST"].statement_id == "Gateway-history-POST"
    )
    error_message = "History writes must target the chat table through the authenticated route."
  }
  assert {
    condition = (alltrue([
      for statement in jsondecode(aws_iam_role_policy.stream_bedrock.policy).Statement :
      statement.Action == ["bedrock:InvokeModelWithResponseStream"] && statement.Effect == "Allow"
      ]) && length(jsondecode(aws_iam_role_policy.stream_bedrock.policy).Statement[1].Resource) == 4 &&
      jsondecode(aws_iam_role_policy.stream_bedrock.policy).Statement[0].Resource == aws_bedrock_inference_profile.chat.arn &&
      jsondecode(aws_iam_role_policy.stream_bedrock.policy).Statement[1].Condition.StringEquals["bedrock:InferenceProfileArn"] == aws_bedrock_inference_profile.chat.arn &&
      aws_lambda_function.app["api"].environment[0].variables.BEDROCK_INFERENCE_PROFILE_ARN == aws_bedrock_inference_profile.chat.arn &&
    aws_bedrock_inference_profile.chat.model_source[0].copy_from == "arn:aws:bedrock:eu-west-3:000000000000:inference-profile/eu.amazon.nova-micro-v1:0")
    error_message = "The streaming Lambda must only invoke the Nova Micro profile and its four EU model destinations."
  }
  assert {
    condition     = alltrue([for fn in aws_lambda_function.app : fn.kms_key_arn == aws_kms_key.logs.arn && fn.code_signing_config_arn == aws_lambda_code_signing_config.app.arn]) && aws_lambda_code_signing_config.app.policies[0].untrusted_artifact_on_deployment == "Enforce"
    error_message = "Both Lambdas must use the customer-managed key and enforce signed packages."
  }
  assert {
    condition     = aws_api_gateway_stage.api.xray_tracing_enabled && !aws_api_gateway_method_settings.api.settings[0].data_trace_enabled
    error_message = "Keep tracing enabled and request body logging disabled."
  }
  assert {
    condition = (
      toset(jsondecode(aws_iam_role_policy.gateway_logs.policy).Statement[0].Action) == toset([
        "logs:CreateLogGroup", "logs:CreateLogStream", "logs:DescribeLogStreams",
        "logs:PutLogEvents", "logs:GetLogEvents", "logs:FilterLogEvents"
      ]) &&
      jsondecode(aws_iam_role_policy.gateway_logs.policy).Statement[0].Effect == "Allow" &&
      toset(jsondecode(aws_iam_role_policy.gateway_logs.policy).Statement[0].Resource) == toset([
        "arn:aws:logs:eu-west-3:000000000000:log-group:/aws/apigateway/agent-guard-*",
        "arn:aws:logs:eu-west-3:000000000000:log-group:/aws/apigateway/welcome",
        "arn:aws:logs:eu-west-3:000000000000:log-group:/aws/apigateway/welcome:*"
      ]) &&
      jsondecode(aws_iam_role_policy.gateway_logs.policy).Statement[1].Action == ["logs:DescribeLogGroups"] &&
      jsondecode(aws_iam_role_policy.gateway_logs.policy).Statement[1].Resource == "*"
    )
    error_message = "Allow API Gateway's welcome setup group and app log groups, including bare group ARNs used by CreateLogGroup."
  }
  assert {
    condition     = aws_s3_bucket_public_access_block.web.block_public_acls && aws_s3_bucket_public_access_block.web.block_public_policy && aws_s3_bucket_public_access_block.web.ignore_public_acls && aws_s3_bucket_public_access_block.web.restrict_public_buckets
    error_message = "The frontend origin must remain private."
  }
  assert {
    condition     = aws_s3_bucket_public_access_block.web_failover.block_public_acls && aws_s3_bucket_public_access_block.web_failover.block_public_policy && aws_s3_bucket_public_access_block.web_failover.ignore_public_acls && aws_s3_bucket_public_access_block.web_failover.restrict_public_buckets && aws_cloudfront_distribution.web.default_cache_behavior[0].target_origin_id == "web" && length(aws_cloudfront_distribution.web.origin_group) == 0
    error_message = "The backup bucket must stay private and the distribution must use the primary origin."
  }
  assert {
    condition     = aws_cloudfront_distribution.web.default_cache_behavior[0].response_headers_policy_id == "67f7725c-6f97-4210-82d7-5512b31e9d03" && aws_cloudfront_distribution.web.ordered_cache_behavior[0].response_headers_policy_id == "67f7725c-6f97-4210-82d7-5512b31e9d03"
    error_message = "Both behaviors must use the AWS-managed security headers policy."
  }
  assert {
    condition     = aws_cloudfront_response_headers_policy.web.name == "agent-guard-dev" && aws_cloudfront_distribution.web.default_cache_behavior[0].response_headers_policy_id != aws_cloudfront_response_headers_policy.web.id && aws_cloudfront_distribution.web.ordered_cache_behavior[0].response_headers_policy_id != aws_cloudfront_response_headers_policy.web.id
    error_message = "Keep the old headers policy managed while both behaviors switch away from it."
  }
  assert {
    condition     = aws_cloudfront_distribution.web.ordered_cache_behavior[0].path_pattern == "/api/*" && aws_cloudfront_distribution.web.ordered_cache_behavior[0].cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" && !aws_cloudfront_distribution.web.ordered_cache_behavior[0].compress
    error_message = "API responses must bypass caching and compression."
  }
  assert {
    condition = (
      aws_cloudfront_distribution.web.web_acl_id == aws_wafv2_web_acl.web.arn &&
      aws_cloudfront_distribution.web.price_class == "PriceClass_All" &&
      aws_wafv2_web_acl.web.region == "us-east-1" &&
      aws_wafv2_web_acl.web.scope == "CLOUDFRONT" &&
      length(aws_wafv2_web_acl.web.rule) == 4 &&
      aws_pricingplanmanager_subscription.web.plan_tier == "FREE" &&
      aws_pricingplanmanager_subscription.web.plan_family == "CloudFront" &&
      toset(aws_pricingplanmanager_subscription.web.resource_arns) == toset([aws_cloudfront_distribution.web.arn, aws_wafv2_web_acl.web.arn])
    )
    error_message = "Dev must associate its CloudFront WAF with a Free subscription."
  }
  assert {
    condition = (
      one([for r in aws_wafv2_web_acl.web.rule : r.statement[0].rate_based_statement[0].limit if r.name == "rate-limit"]) == 2000 &&
      toset([for r in aws_wafv2_web_acl.web.rule : r.statement[0].managed_rule_group_statement[0].name if length(r.statement[0].managed_rule_group_statement) > 0]) == toset(["AWSManagedRulesCommonRuleSet", "AWSManagedRulesKnownBadInputsRuleSet"])
    )
    error_message = "Dev must use the intended rate limit and managed rule groups."
  }
  assert {
    condition = one([
      for rule in aws_wafv2_web_acl.web.rule : (
        length(rule.override_action[0].none) == 1 &&
        length(rule.statement[0].managed_rule_group_statement[0].rule_action_override) == 1 &&
        rule.statement[0].managed_rule_group_statement[0].rule_action_override[0].name == "SizeRestrictions_BODY" &&
        length(rule.statement[0].managed_rule_group_statement[0].rule_action_override[0].action_to_use[0].count) == 1
      ) if rule.name == "common-rules"
    ])
    error_message = "Count only the managed body-size rule and enforce the other Common Rule Set rules."
  }
  assert {
    condition = one([
      for rule in aws_wafv2_web_acl.web.rule : (
        rule.priority > 1 && length(rule.action[0].block) == 1 &&
        alltrue([for branch in rule.statement[0].or_statement[0].statement : one([
          for item in branch.and_statement[0].statement : item.label_match_statement[0].key
          if length(item.label_match_statement) > 0
        ]) == "awswaf:managed:aws:core-rule-set:SizeRestrictions_Body"]) &&
        alltrue(flatten([for branch in rule.statement[0].or_statement[0].statement : [
          for item in branch.and_statement[0].statement : (
            item.not_statement[0].statement[0].byte_match_statement[0].positional_constraint == "EXACTLY" &&
            (item.not_statement[0].statement[0].byte_match_statement[0].search_string == "POST"
              ? length(item.not_statement[0].statement[0].byte_match_statement[0].field_to_match[0].method) == 1
            : length(item.not_statement[0].statement[0].byte_match_statement[0].field_to_match[0].uri_path) == 1)
          ) if length(item.not_statement) > 0
        ]])) &&
        toset([for branch in rule.statement[0].or_statement[0].statement :
          join(" ", sort([for item in branch.and_statement[0].statement :
            item.not_statement[0].statement[0].byte_match_statement[0].search_string
            if length(item.not_statement) > 0
          ]))
        ]) == toset(["POST", "/api/v1/chat/history /api/v1/chat/messages/stream"])
      ) if rule.name == "body-size-limit"
    ])
    error_message = "Block the managed body-size label except on POST to either exact chat route."
  }
}
run "prod_account_ownership" {
  command = plan
  variables {
    environment = "prod"
  }
  assert {
    condition     = length(aws_api_gateway_account.logs) == 0
    error_message = "Only dev may own the shared API Gateway account logging setting."
  }
  assert {
    condition     = aws_cloudfront_distribution.web.web_acl_id == aws_wafv2_web_acl.web.arn && aws_pricingplanmanager_subscription.web.plan_tier == "FREE" && length(aws_wafv2_web_acl.web.rule) == 4
    error_message = "Production must use the same WAF and Free plan configuration as dev."
  }
}
