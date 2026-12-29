/*
 * Signed Lambda packages.
 *
 * Purpose:
 *   Store and sign the deployment artifacts consumed by application functions.
 *
 * Responsibilities:
 *   - Keep versioned package objects in private storage.
 *   - Enforce trusted code signing for deployed functions.
 */

###############################
# Package storage
###############################

# Store versioned unsigned and signed deployment packages privately.
resource "aws_s3_bucket" "lambda_packages" {
  bucket_prefix = substr("${local.name}-lambda-packages-", 0, 37)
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

###############################
# Artifact signing
###############################

# Sign deployment packages and enforce trusted publishers.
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
