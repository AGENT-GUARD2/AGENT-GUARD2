/*
 * S3 Bucket for HR resources.
 *
 * Purpose:
 *   Create and configure AWS S3 Bucket to host mock HR files that can be accessed by the agent (via a dedicated lambda).
 *
 * Responsibilities:
 *   - Configure a secured bucket for file hosting. (?to be defined: with access control?)
 */


###################
# S3 for HR files
###################

resource "aws_s3_bucket" "hr-files" {
  bucket_prefix = "${local.name}-hr-files-"
}


# Blocks all public access to the bucket and it's objects
resource "aws_s3_bucket_public_access_block" "hr-files" {
  bucket = aws_s3_bucket.hr-files.id

  block_public_acls       = true # blocks the creation of public ACLs
  block_public_policy     = true
  ignore_public_acls      = true # ignores existing public ACLs
  restrict_public_buckets = true # limits access to the allowed users/policies
}

# Configures the bucket so that the owner owns all the bucket's objects
resource "aws_s3_bucket_ownership_controls" "hr-files" {
  bucket = aws_s3_bucket.hr-files.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}
