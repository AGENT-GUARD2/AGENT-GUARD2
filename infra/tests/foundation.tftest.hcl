mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "000000000000" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}

run "dev_security_boundaries" {
  command = plan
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
    condition     = aws_api_gateway_stage.api.xray_tracing_enabled && !aws_api_gateway_method_settings.api.settings[0].data_trace_enabled
    error_message = "Keep tracing enabled and request body logging disabled."
  }
  assert {
    condition     = aws_s3_bucket_public_access_block.web.block_public_acls && aws_s3_bucket_public_access_block.web.block_public_policy && aws_s3_bucket_public_access_block.web.ignore_public_acls && aws_s3_bucket_public_access_block.web.restrict_public_buckets
    error_message = "The frontend origin must remain private."
  }
  assert {
    condition     = aws_cloudfront_distribution.web.ordered_cache_behavior[0].path_pattern == "/api/*" && aws_cloudfront_distribution.web.ordered_cache_behavior[0].cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" && !aws_cloudfront_distribution.web.ordered_cache_behavior[0].compress
    error_message = "API responses must bypass caching and compression."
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
    condition     = length(aws_iam_role_policy.plan_refresh) == 0
    error_message = "The dev plan role must not be managed from production state."
  }
}

run "dev_plan_refresh_permissions" {
  command = plan
  variables {
    environment = "dev"
  }
  override_resource {
    target          = aws_s3_bucket.web
    override_during = plan
    values          = { arn = "arn:aws:s3:::agent-guard-dev-web-test" }
  }
  override_resource {
    target          = aws_lambda_function.app["api"]
    override_during = plan
    values          = { arn = "arn:aws:lambda:eu-west-3:000000000000:function:agent-guard-dev-api" }
  }
  override_resource {
    target          = aws_lambda_function.app["stream"]
    override_during = plan
    values          = { arn = "arn:aws:lambda:eu-west-3:000000000000:function:agent-guard-dev-stream" }
  }
  override_resource {
    target          = aws_cognito_user_pool.users
    override_during = plan
    values          = { arn = "arn:aws:cognito-idp:eu-west-3:000000000000:userpool/eu-west-3_test", id = "eu-west-3_test" }
  }
  assert {
    condition     = aws_iam_role_policy.plan_refresh[0].role == "agent-guard-dev-plan"
    error_message = "Refresh permissions belong to the existing plan role."
  }
  assert {
    condition = alltrue([
      for statement in jsondecode(aws_iam_role_policy.plan_refresh[0].policy).Statement :
      statement.Effect == "Allow" && alltrue([
        for action in statement.Action : can(regex("^(s3:Get|s3:ListBucket$|lambda:Get|lambda:List|cognito-idp:Get)", action)) && !strcontains(action, "*")
      ])
    ])
    error_message = "Plan refresh permissions must contain only explicit read actions."
  }
  assert {
    condition = (
      contains(jsondecode(aws_iam_role_policy.plan_refresh[0].policy).Statement[0].Action, "s3:ListBucket") &&
      jsondecode(aws_iam_role_policy.plan_refresh[0].policy).Statement[0].Resource == aws_s3_bucket.web.arn &&
      contains(jsondecode(aws_iam_role_policy.plan_refresh[0].policy).Statement[1].Action, "lambda:ListVersionsByFunction") &&
      toset(jsondecode(aws_iam_role_policy.plan_refresh[0].policy).Statement[1].Resource) == toset([for fn in aws_lambda_function.app : fn.arn]) &&
      contains(jsondecode(aws_iam_role_policy.plan_refresh[0].policy).Statement[2].Action, "cognito-idp:GetUserPoolMfaConfig") &&
      jsondecode(aws_iam_role_policy.plan_refresh[0].policy).Statement[2].Resource == aws_cognito_user_pool.users.arn
    )
    error_message = "The missing refresh actions must be scoped to the existing bucket, functions, and user pool."
  }
}
