/*
 * Synthetic canary artifacts.
 *
 * Purpose:
 *   Store approved canary code and expiring run results privately.
 *
 * Responsibilities:
 *   - Encrypt and retain the canary package and result objects.
 *   - Deny public access and unencrypted transport.
 */

###############################
# Canary code and results storage
###############################

# Hold canary code and run artifacts; results expire and nothing is public.
resource "aws_s3_bucket" "canary" {
  count         = local.canary_enabled ? 1 : 0
  bucket_prefix = substr("${local.name}-canary-", 0, 37)
}

resource "aws_s3_bucket_public_access_block" "canary" {
  count                   = local.canary_enabled ? 1 : 0
  bucket                  = aws_s3_bucket.canary[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "canary" {
  count  = local.canary_enabled ? 1 : 0
  bucket = aws_s3_bucket.canary[0].id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "canary" {
  count  = local.canary_enabled ? 1 : 0
  bucket = aws_s3_bucket.canary[0].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Expire run artifacts after a month and retire superseded code versions.
resource "aws_s3_bucket_lifecycle_configuration" "canary" {
  count  = local.canary_enabled ? 1 : 0
  bucket = aws_s3_bucket.canary[0].id
  rule {
    id     = "expire-results"
    status = "Enabled"
    filter {
      prefix = "results/"
    }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
    expiration { days = 30 }
  }
  rule {
    id     = "retire-old-code"
    status = "Enabled"
    filter {
      prefix = "code/"
    }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
    noncurrent_version_expiration { noncurrent_days = 30 }
  }
}

# Refuse unencrypted transport to the canary bucket.
data "aws_iam_policy_document" "canary_bucket" {
  provider = aws.policy
  count    = local.canary_enabled ? 1 : 0
  statement {
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.canary[0].arn, "${aws_s3_bucket.canary[0].arn}/*"]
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

resource "aws_s3_bucket_policy" "canary" {
  count      = local.canary_enabled ? 1 : 0
  bucket     = aws_s3_bucket.canary[0].id
  policy     = data.aws_iam_policy_document.canary_bucket[0].json
  depends_on = [aws_s3_bucket_public_access_block.canary]
}

# Upload the approved canary package built from infra/canary.
resource "aws_s3_object" "canary_code" {
  count       = local.canary_enabled ? 1 : 0
  bucket      = aws_s3_bucket.canary[0].id
  key         = "code/canary.zip"
  source      = "${path.module}/../artifacts/canary.zip"
  source_hash = filebase64sha256("${path.module}/../artifacts/canary.zip")
  depends_on  = [aws_s3_bucket_versioning.canary]
}
