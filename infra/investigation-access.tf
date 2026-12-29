/*
 * Investigation tool and loader access.
 *
 * Purpose:
 *   Give synthetic investigation tools read access and load the corpus on apply.
 *
 * Responsibilities:
 *   - Scope the tool target to report retrieval and read-only database queries.
 *   - Run corpus loading with a separate privileged role.
 */

###############################
# Tool target read access
###############################

# The tool target may search the Knowledge Base and query only as the reader role.
data "aws_iam_policy_document" "investigation_reader" {
  provider = aws.policy
  statement {
    actions   = ["bedrock:Retrieve"]
    resources = [aws_bedrockagent_knowledge_base.reports.arn]
  }
  statement {
    actions   = ["rds-data:ExecuteStatement"]
    resources = [aws_rds_cluster.investigation.arn]
  }
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.investigation_reader.arn]
  }
  statement {
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.investigation.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${var.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "investigation_reader" {
  role   = aws_iam_role.lambda["mock"].id
  policy = data.aws_iam_policy_document.investigation_reader.json
}

###############################
# Corpus loader:
# A separate function and role reuse the signed tool artifact. Only the loader
# holds the database administrator secret, report writes and ingestion.
###############################

resource "aws_iam_role" "investigation_loader" {
  name               = "${local.name}-investigation-loader"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

# Keep loader diagnostics encrypted; it logs no corpus content.
resource "aws_cloudwatch_log_group" "investigation_loader" {
  name              = "/aws/lambda/${local.name}-investigation-loader"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.logs.arn
}

# Administer the database, publish the reader password, write reports and run ingestion.
data "aws_iam_policy_document" "investigation_loader" {
  provider = aws.policy
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.investigation_loader.arn}:*"]
  }
  # X-Ray ingestion does not support resource-level permissions.
  statement {
    actions   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
    resources = ["*"]
  }
  statement {
    actions   = ["rds-data:ExecuteStatement", "rds-data:BatchExecuteStatement"]
    resources = [aws_rds_cluster.investigation.arn]
  }
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_rds_cluster.investigation.master_user_secret[0].secret_arn]
  }
  statement {
    actions   = ["secretsmanager:PutSecretValue"]
    resources = [aws_secretsmanager_secret.investigation_reader.arn]
  }
  statement {
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.investigation.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${var.region}.amazonaws.com"]
    }
  }
  statement {
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.reports.arn}/reports/*"]
  }
  statement {
    actions   = ["bedrock:StartIngestionJob", "bedrock:GetIngestionJob"]
    resources = [aws_bedrockagent_knowledge_base.reports.arn]
  }
}

resource "aws_iam_role_policy" "investigation_loader" {
  role   = aws_iam_role.investigation_loader.id
  policy = data.aws_iam_policy_document.investigation_loader.json
}

# Run one load at a time from the signed tool artifact.
resource "aws_lambda_function" "investigation_loader" {
  function_name                  = "${local.name}-investigation-loader"
  role                           = aws_iam_role.investigation_loader.arn
  runtime                        = local.functions.mock.runtime
  handler                        = "loader.lambda_handler"
  timeout                        = 900
  memory_size                    = 256
  architectures                  = ["arm64"]
  reserved_concurrent_executions = 1
  s3_bucket                      = aws_signer_signing_job.lambda["mock"].signed_object[0].s3[0].bucket
  s3_key                         = aws_signer_signing_job.lambda["mock"].signed_object[0].s3[0].key
  source_code_hash               = filebase64sha256("${path.module}/../artifacts/mock.zip")
  code_signing_config_arn        = aws_lambda_code_signing_config.app.arn
  kms_key_arn                    = aws_kms_key.logs.arn
  tracing_config {
    mode = "Active"
  }
  environment {
    variables = {
      DATABASE_CLUSTER_ARN = aws_rds_cluster.investigation.arn
      DATABASE_NAME        = local.investigation_database
      ADMIN_SECRET_ARN     = aws_rds_cluster.investigation.master_user_secret[0].secret_arn
      DATABASE_SECRET_ARN  = aws_secretsmanager_secret.investigation_reader.arn
      REPORTS_BUCKET       = aws_s3_bucket.reports.id
      KNOWLEDGE_BASE_ID    = aws_bedrockagent_knowledge_base.reports.id
      DATA_SOURCE_ID       = aws_bedrockagent_data_source.reports.data_source_id
    }
  }
  depends_on = [aws_iam_role_policy.investigation_loader, aws_cloudwatch_log_group.investigation_loader]
}

# Reload both stores whenever the corpus or loader changes; a failed load fails the apply.
resource "aws_lambda_invocation" "investigation_load" {
  function_name = aws_lambda_function.investigation_loader.function_name
  input         = jsonencode({ corpus = filesha256("${path.module}/../backend/lambdas/mock/src/corpus.py") })
  triggers = {
    corpus = filesha256("${path.module}/../backend/lambdas/mock/src/corpus.py")
    loader = filesha256("${path.module}/../backend/lambdas/mock/src/loader.py")
  }
  depends_on = [aws_rds_cluster_instance.investigation]
}
