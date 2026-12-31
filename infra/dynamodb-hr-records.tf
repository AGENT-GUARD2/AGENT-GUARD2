/*
 * DynamoDB table for HR records.
 *
 * Purpose:
 *   Create the table that will host mock HR records for the agent (via a dedicated lambda).
 *
 * Responsibilities:
 *   - Create a dedicated encryption key.
 *   - Create an encrypted, recoverable table keyed by employee.
 */

# Encrypt HR records separately from chat history.
resource "aws_kms_key" "hr_records" {
  description         = "${local.name} HR records"
  enable_key_rotation = true
  # Reuse the account-administration policy; it grants no service access.
  policy = data.aws_iam_policy_document.chat_memory.json
}

# Store one record per employee.
resource "aws_dynamodb_table" "hr_records" {
  name         = "${local.name}-hr-records"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "employee_id"

  attribute {
    name = "employee_id"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.hr_records.arn
  }
}
