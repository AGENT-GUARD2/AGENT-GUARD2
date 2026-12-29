/*
 * Synthetic canary identities.
 *
 * Purpose:
 *   Provision isolated playground users for on-demand chat canaries.
 *
 * Responsibilities:
 *   - Generate independent credentials for each virtual user.
 *   - Assign tool profiles and store encrypted credentials.
 */

locals {
  # Alternate roles by number so any prefix of the accounts mixes readers and evaluators.
  canary_accounts = local.canary_enabled ? {
    for number in range(1, 101) : format("%s-%03d", number % 2 == 1 ? "reader" : "evaluator", number) => {
      group = number % 2 == 1 ? "reader" : "evaluator"
    }
  } : {}
}

###############################
# Canary accounts:
# One synthetic account per virtual user, separate from the browser acceptance accounts.
###############################

# Generate strong, independent passwords without embedding credentials in configuration.
resource "random_password" "canary" {
  for_each    = local.canary_accounts
  length      = 32
  min_lower   = 1
  min_upper   = 1
  min_numeric = 1
  min_special = 1
}

# Reserve synthetic email identities without delivering invitations to real mailboxes.
resource "aws_cognito_user" "canary" {
  for_each     = local.canary_accounts
  user_pool_id = aws_cognito_user_pool.users.id
  username     = "canary-${each.key}@example.invalid"
  attributes = {
    email = "canary-${each.key}@example.invalid"
  }
  password       = random_password.canary[each.key].result
  message_action = "SUPPRESS"
}

# Give each account exactly one existing tool permission group.
resource "aws_cognito_user_in_group" "canary" {
  for_each     = local.canary_accounts
  user_pool_id = aws_cognito_user_pool.users.id
  username     = aws_cognito_user.canary[each.key].username
  group_name   = aws_cognito_user_group.tools[each.value.group].name
}

# Store credentials encrypted with the playground test key, readable only through SSM.
resource "aws_ssm_parameter" "canary" {
  for_each   = local.canary_accounts
  name       = "/${local.name}/canary/${each.key}"
  type       = "SecureString"
  key_id     = aws_kms_key.e2e[0].arn
  depends_on = [aws_cognito_user_in_group.canary]
  value = jsonencode({
    email    = "canary-${each.key}@example.invalid"
    password = random_password.canary[each.key].result
  })
}
