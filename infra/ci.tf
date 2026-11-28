###############################
# Terraform Refresh Permissions
###############################

# Supplement the existing dev plan role without changing its trust or state access.
resource "aws_iam_role_policy" "plan_refresh" {
  count = var.environment == "dev" ? 1 : 0
  name  = "${local.name}-terraform-refresh"
  role  = "${local.name}-plan"
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    {
      Sid    = "FrontendBucketRefresh"
      Effect = "Allow"
      Action = [
        "s3:ListBucket", "s3:GetBucketAcl", "s3:GetBucketCORS",
        "s3:GetBucketWebsite", "s3:GetBucketLogging", "s3:GetAccelerateConfiguration",
        "s3:GetBucketRequestPayment", "s3:GetReplicationConfiguration",
        "s3:GetBucketObjectLockConfiguration"
      ]
      Resource = aws_s3_bucket.web.arn
    },
    {
      Sid      = "LambdaRefresh"
      Effect   = "Allow"
      Action   = ["lambda:ListVersionsByFunction", "lambda:GetFunctionCodeSigningConfig"]
      Resource = [for fn in aws_lambda_function.app : fn.arn]
    },
    {
      Sid      = "UserPoolRefresh"
      Effect   = "Allow"
      Action   = ["cognito-idp:GetUserPoolMfaConfig"]
      Resource = aws_cognito_user_pool.users.arn
    }
  ] })
}
