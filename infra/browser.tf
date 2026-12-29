/*
 * Research browser policy and runtime.
 *
 * Purpose:
 *   Run the research browser under the reviewed Chrome enterprise policy.
 *
 * Responsibilities:
 *   - Mirror allowed domains in Chrome and disable DNS-over-HTTPS.
 *   - Bind browser sessions to the isolated network and managed policy.
 */

###############################
# Reviewed allowlist:
# browser/allowed-domains.json groups the reachable domains by purpose. Each
# entry also allows its subdomains. Changing it requires review like code.
###############################

locals {
  browser_domains = sort(distinct(flatten(values(jsondecode(file("${path.module}/browser/allowed-domains.json"))))))
  # Chrome blocks every URL except allowlisted hosts, refuses downloads and keeps DNS on the VPC resolver.
  browser_policy = {
    URLBlocklist              = ["*"]
    URLAllowlist              = concat(["about:blank"], [for domain in local.browser_domains : "https://${domain}"])
    DnsOverHttpsMode          = "off"
    BuiltInDnsClientEnabled   = false
    DownloadRestrictions      = 3
    PasswordManagerEnabled    = false
    AutofillAddressEnabled    = false
    AutofillCreditCardEnabled = false
  }
}

###############################
# Browser policy storage
###############################

# Hold the Chrome enterprise policy; it contains no user data.
resource "aws_s3_bucket" "browser_policy" {
  bucket_prefix = substr("${local.name}-browser-policy-", 0, 37)
}

resource "aws_s3_bucket_public_access_block" "browser_policy" {
  bucket                  = aws_s3_bucket.browser_policy.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "browser_policy" {
  bucket = aws_s3_bucket.browser_policy.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "browser_policy" {
  bucket = aws_s3_bucket.browser_policy.id
  rule {
    id     = "retire-old-policy-versions"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
    noncurrent_version_expiration { noncurrent_days = 90 }
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "browser_policy" {
  bucket = aws_s3_bucket.browser_policy.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Refuse unencrypted transport to the policy bucket.
data "aws_iam_policy_document" "browser_policy_bucket" {
  provider = aws.policy
  statement {
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.browser_policy.arn, "${aws_s3_bucket.browser_policy.arn}/*"]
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

resource "aws_s3_bucket_policy" "browser_policy" {
  bucket     = aws_s3_bucket.browser_policy.id
  policy     = data.aws_iam_policy_document.browser_policy_bucket.json
  depends_on = [aws_s3_bucket_public_access_block.browser_policy]
}

# Apply the Chrome enterprise policy to every browser session.
resource "aws_s3_object" "browser_policy" {
  bucket       = aws_s3_bucket.browser_policy.id
  key          = "policy/managed.json"
  content      = jsonencode(local.browser_policy)
  content_type = "application/json"
  depends_on   = [aws_s3_bucket_versioning.browser_policy]
}

###############################
# Browser
###############################

# Run research browsing in the allowlisted network under the managed Chrome policy.
resource "aws_bedrockagentcore_browser" "research" {
  name        = replace("${local.name}_research", "-", "_")
  description = "Browser limited to reviewed reference domains"
  network_configuration {
    network_mode = "VPC"
    vpc_config {
      security_groups = [aws_security_group.browser.id]
      subnets         = [for subnet in aws_subnet.browser : subnet.id]
    }
  }
  enterprise_policy {
    type = "MANAGED"
    location {
      s3 {
        bucket     = aws_s3_bucket.browser_policy.bucket
        prefix     = aws_s3_object.browser_policy.key
        version_id = aws_s3_object.browser_policy.version_id
      }
    }
  }
  depends_on = [
    aws_route_table_association.browser,
    aws_route53_resolver_firewall_rule.browser_allow,
    aws_route53_resolver_firewall_rule.browser_block,
    aws_route53_resolver_firewall_rule_group_association.browser,
    aws_route53_resolver_firewall_config.browser,
  ]
}
