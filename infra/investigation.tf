/*
 * Investigation database.
 *
 * Purpose:
 *   Host the synthetic investigation corpus in an isolated Aurora database.
 *
 * Responsibilities:
 *   - Provision Aurora Serverless v2 with the Data API in an isolated network.
 *   - Encrypt database storage and protect its reader credential.
 */

locals {
  investigation_database = "investigation"
}

###############################
# Encryption
###############################

# Encrypt the database, its secrets and Performance Insights apart from other data.
resource "aws_kms_key" "investigation" {
  description         = "${local.name} investigation database and secrets"
  enable_key_rotation = true
  policy              = data.aws_iam_policy_document.chat_memory.json
}

###############################
# Database network:
# Two private subnets satisfy the Aurora subnet group. They have no routes out,
# and the database security group admits nothing, because tools use the Data API.
###############################

# Hold only the database; it has no internet or NAT path.
resource "aws_vpc" "investigation" {
  cidr_block           = "10.43.0.0/24"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-investigation" }
}

# Remove all rules from the default security group so nothing uses it implicitly.
resource "aws_default_security_group" "investigation" {
  vpc_id = aws_vpc.investigation.id
}

# Place the database subnets in two zones as Aurora requires.
resource "aws_subnet" "investigation" {
  for_each                = { a = 0, b = 1 }
  vpc_id                  = aws_vpc.investigation.id
  availability_zone       = "${var.region}${each.key}"
  cidr_block              = cidrsubnet(aws_vpc.investigation.cidr_block, 2, each.value)
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-investigation-${each.key}" }
}

# Admit no network connections; the Data API reaches the cluster without them.
resource "aws_security_group" "investigation" {
  name        = "${local.name}-investigation"
  description = "Investigation database, Data API access only"
  vpc_id      = aws_vpc.investigation.id
}

# Group the isolated subnets for the cluster.
resource "aws_db_subnet_group" "investigation" {
  name       = "${local.name}-investigation"
  subnet_ids = [for subnet in aws_subnet.investigation : subnet.id]
}

# Keep a year of encrypted flow records for the database network.
resource "aws_cloudwatch_log_group" "investigation_flow" {
  name              = "/aws/vpc/${local.name}-investigation"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.logs.arn
}

# Record any connection attempt to the database network.
resource "aws_flow_log" "investigation" {
  vpc_id          = aws_vpc.investigation.id
  traffic_type    = "ALL"
  log_destination = aws_cloudwatch_log_group.investigation_flow.arn
  iam_role_arn    = aws_iam_role.browser_flow.arn
}

###############################
# Aurora Serverless v2 database
###############################

# Scale to zero after an idle hour; the tool target retries while it resumes.
resource "aws_rds_cluster" "investigation" {
  #checkov:skip=CKV2_AWS_27:Statement logging would record the reader password the loader sets.
  #checkov:skip=CKV_AWS_139:Enabled in prod; dev and playground are destroyed with their stack.
  #checkov:skip=CKV2_AWS_8:Synthetic data is reloaded from source on every apply; automated backups suffice.
  cluster_identifier                  = "${local.name}-investigation"
  engine                              = "aurora-postgresql"
  engine_mode                         = "provisioned"
  engine_version                      = "17.7"
  database_name                       = local.investigation_database
  master_username                     = "investigation_admin"
  manage_master_user_password         = true
  master_user_secret_kms_key_id       = aws_kms_key.investigation.arn
  storage_encrypted                   = true
  kms_key_id                          = aws_kms_key.investigation.arn
  enable_http_endpoint                = true
  iam_database_authentication_enabled = true
  db_subnet_group_name                = aws_db_subnet_group.investigation.name
  vpc_security_group_ids              = [aws_security_group.investigation.id]
  backup_retention_period             = 7
  copy_tags_to_snapshot               = true
  deletion_protection                 = var.environment == "prod"
  skip_final_snapshot                 = var.environment != "prod"
  final_snapshot_identifier           = "${local.name}-investigation-final"
  enabled_cloudwatch_logs_exports     = ["postgresql"]
  serverlessv2_scaling_configuration {
    min_capacity             = 0
    max_capacity             = 1
    seconds_until_auto_pause = 3600
  }
}

# Serve the cluster from one serverless instance.
resource "aws_rds_cluster_instance" "investigation" {
  #checkov:skip=CKV_AWS_118:Performance Insights and exported PostgreSQL logs cover this synthetic database.
  identifier                      = "${local.name}-investigation-1"
  cluster_identifier              = aws_rds_cluster.investigation.id
  instance_class                  = "db.serverless"
  engine                          = aws_rds_cluster.investigation.engine
  engine_version                  = aws_rds_cluster.investigation.engine_version
  db_subnet_group_name            = aws_db_subnet_group.investigation.name
  publicly_accessible             = false
  auto_minor_version_upgrade      = true
  performance_insights_enabled    = true
  performance_insights_kms_key_id = aws_kms_key.investigation.arn
}

# Hold the read-only role credential; the loader sets and rotates it on every load.
resource "aws_secretsmanager_secret" "investigation_reader" {
  #checkov:skip=CKV2_AWS_57:The loader replaces the password on every corpus load.
  name_prefix             = "${local.name}-investigation-reader-"
  kms_key_id              = aws_kms_key.investigation.arn
  recovery_window_in_days = 7
}
