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

resource "aws_s3_bucket" "tf-hr-files" {
  bucket_prefix = "${local.name}-hr-files"
}
