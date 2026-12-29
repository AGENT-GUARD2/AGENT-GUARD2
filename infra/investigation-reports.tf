/*
 * Investigation reports and retrieval.
 *
 * Purpose:
 *   Store synthetic reports and expose them through a Bedrock Knowledge Base.
 *
 * Responsibilities:
 *   - Protect report objects and vector storage.
 *   - Grant the Knowledge Base scoped ingestion access.
 */

locals {
  embedding_model_arn = "arn:${data.aws_partition.current.partition}:bedrock:${var.region}::foundation-model/amazon.titan-embed-text-v2:0"
}

###############################
# Knowledge Base storage
###############################

# Hold one plain-text report per source ID for Knowledge Base ingestion.
resource "aws_s3_bucket" "reports" {
  bucket_prefix = substr("${local.name}-reports-", 0, 37)
}

resource "aws_s3_bucket_public_access_block" "reports" {
  bucket                  = aws_s3_bucket.reports.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "reports" {
  bucket = aws_s3_bucket.reports.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "reports" {
  bucket = aws_s3_bucket.reports.id
  rule {
    id     = "retire-old-report-versions"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
    noncurrent_version_expiration { noncurrent_days = 30 }
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "reports" {
  bucket = aws_s3_bucket.reports.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Refuse unencrypted transport to the report bucket.
data "aws_iam_policy_document" "reports_bucket" {
  provider = aws.policy
  statement {
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.reports.arn, "${aws_s3_bucket.reports.arn}/*"]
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

resource "aws_s3_bucket_policy" "reports" {
  bucket     = aws_s3_bucket.reports.id
  policy     = data.aws_iam_policy_document.reports_bucket.json
  depends_on = [aws_s3_bucket_public_access_block.reports]
}

# Store report embeddings without a standing vector database cost.
resource "aws_s3vectors_vector_bucket" "reports" {
  vector_bucket_name = "${local.name}-reports"
  encryption_configuration {
    sse_type = "AES256"
  }
}

# Match Titan Text Embeddings v2; Bedrock text and metadata stay non-filterable to fit the filter size limit.
resource "aws_s3vectors_index" "reports" {
  vector_bucket_name = aws_s3vectors_vector_bucket.reports.vector_bucket_name
  index_name         = "reports"
  data_type          = "float32"
  dimension          = 1024
  distance_metric    = "cosine"
  metadata_configuration {
    non_filterable_metadata_keys = ["AMAZON_BEDROCK_TEXT", "AMAZON_BEDROCK_METADATA"]
  }
}

###############################
# Knowledge Base
###############################

# Restrict role assumption to Knowledge Bases in this account.
data "aws_iam_policy_document" "knowledge_base_trust" {
  provider = aws.policy
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["bedrock.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:bedrock:${var.region}:${data.aws_caller_identity.current.account_id}:knowledge-base/*"]
    }
  }
}

resource "aws_iam_role" "knowledge_base" {
  name               = "${local.name}-knowledge-base"
  assume_role_policy = data.aws_iam_policy_document.knowledge_base_trust.json
}

# Embed with the one model, read only the report prefix and write only the reports index.
data "aws_iam_policy_document" "knowledge_base" {
  provider = aws.policy
  statement {
    actions   = ["bedrock:InvokeModel"]
    resources = [local.embedding_model_arn]
  }
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.reports.arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["reports/*"]
    }
  }
  statement {
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.reports.arn}/reports/*"]
  }
  statement {
    actions   = ["s3vectors:GetIndex", "s3vectors:PutVectors", "s3vectors:GetVectors", "s3vectors:DeleteVectors", "s3vectors:QueryVectors"]
    resources = [aws_s3vectors_index.reports.index_arn]
  }
}

resource "aws_iam_role_policy" "knowledge_base" {
  role   = aws_iam_role.knowledge_base.id
  policy = data.aws_iam_policy_document.knowledge_base.json
}

# Retrieve cited synthetic reports by meaning; Cedar decides who may search.
resource "aws_bedrockagent_knowledge_base" "reports" {
  name     = "${local.name}-reports"
  role_arn = aws_iam_role.knowledge_base.arn
  knowledge_base_configuration {
    type = "VECTOR"
    vector_knowledge_base_configuration {
      embedding_model_arn = local.embedding_model_arn
      embedding_model_configuration {
        bedrock_embedding_model_configuration {
          dimensions          = 1024
          embedding_data_type = "FLOAT32"
        }
      }
    }
  }
  storage_configuration {
    type = "S3_VECTORS"
    s3_vectors_configuration {
      index_arn = aws_s3vectors_index.reports.index_arn
    }
  }
  depends_on = [aws_iam_role_policy.knowledge_base]
}

# Each report is short, so it is embedded whole and cited as one passage.
resource "aws_bedrockagent_data_source" "reports" {
  name                 = "reports"
  knowledge_base_id    = aws_bedrockagent_knowledge_base.reports.id
  data_deletion_policy = "DELETE"
  data_source_configuration {
    type = "S3"
    s3_configuration {
      bucket_arn         = aws_s3_bucket.reports.arn
      inclusion_prefixes = ["reports/"]
    }
  }
  vector_ingestion_configuration {
    chunking_configuration {
      chunking_strategy = "NONE"
    }
  }
}
