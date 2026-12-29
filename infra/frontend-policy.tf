/*
 * Private frontend origin policies.
 *
 * Purpose:
 *   Restrict CloudFront access to the primary and failover asset buckets.
 *
 * Responsibilities:
 *   - Authorize distribution-scoped object reads.
 *   - Deny unencrypted requests to either bucket.
 */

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
