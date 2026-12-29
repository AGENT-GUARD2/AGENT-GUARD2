/*
 * Synthetic canary network.
 *
 * Purpose:
 *   Give on-demand canaries one fixed egress address with a bounded WAF exemption.
 *
 * Responsibilities:
 *   - Isolate canary interfaces behind a single NAT gateway.
 *   - Record network flows and limit the WAF exemption to the NAT address.
 */

###############################
# Canary network:
# Canary interfaces sit in private subnets whose only default route is one NAT
# gateway, so every canary request leaves from a single known address.
###############################

# Hold the canary's network interfaces and its NAT path.
resource "aws_vpc" "canary" {
  count                = local.canary_enabled ? 1 : 0
  cidr_block           = "10.43.0.0/24"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-canary" }
}

# Remove all rules from the default security group so nothing uses it implicitly.
resource "aws_default_security_group" "canary" {
  count  = local.canary_enabled ? 1 : 0
  vpc_id = aws_vpc.canary[0].id
}

# Place canary interfaces in two zones.
resource "aws_subnet" "canary" {
  for_each                = local.canary_enabled ? { a = 0, b = 1 } : {}
  vpc_id                  = aws_vpc.canary[0].id
  availability_zone       = "${var.region}${each.key}"
  cidr_block              = cidrsubnet(aws_vpc.canary[0].cidr_block, 2, each.value)
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-canary-${each.key}" }
}

# Host only the NAT gateway; nothing else is placed in the public subnet.
resource "aws_subnet" "canary_egress" {
  count                   = local.canary_enabled ? 1 : 0
  vpc_id                  = aws_vpc.canary[0].id
  availability_zone       = "${var.region}a"
  cidr_block              = cidrsubnet(aws_vpc.canary[0].cidr_block, 2, 2)
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-canary-egress" }
}

resource "aws_internet_gateway" "canary" {
  count  = local.canary_enabled ? 1 : 0
  vpc_id = aws_vpc.canary[0].id
  tags   = { Name = "${local.name}-canary" }
}

# Reserve the fixed address that the web firewall exempts from its rate limit.
resource "aws_eip" "canary_nat" {
  count  = local.canary_enabled ? 1 : 0
  domain = "vpc"
  tags   = { Name = "${local.name}-canary-nat" }
}

# Translate canary traffic so no canary interface has a public address.
resource "aws_nat_gateway" "canary" {
  count         = local.canary_enabled ? 1 : 0
  allocation_id = aws_eip.canary_nat[0].id
  subnet_id     = aws_subnet.canary_egress[0].id
  tags          = { Name = "${local.name}-canary" }
  depends_on    = [aws_internet_gateway.canary]
}

resource "aws_route_table" "canary_egress" {
  count  = local.canary_enabled ? 1 : 0
  vpc_id = aws_vpc.canary[0].id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.canary[0].id
  }
  tags = { Name = "${local.name}-canary-egress" }
}

resource "aws_route_table_association" "canary_egress" {
  count          = local.canary_enabled ? 1 : 0
  subnet_id      = aws_subnet.canary_egress[0].id
  route_table_id = aws_route_table.canary_egress[0].id
}

# Send canary traffic only through the NAT gateway.
resource "aws_route_table" "canary" {
  count  = local.canary_enabled ? 1 : 0
  vpc_id = aws_vpc.canary[0].id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.canary[0].id
  }
  tags = { Name = "${local.name}-canary" }
}

resource "aws_route_table_association" "canary" {
  for_each       = aws_subnet.canary
  subnet_id      = each.value.id
  route_table_id = aws_route_table.canary[0].id
}

# Allow HTTPS out only; DNS uses the VPC resolver, which security groups do not filter.
resource "aws_security_group" "canary" {
  #checkov:skip=CKV2_AWS_5:Attached to the canary vpc_config, which Checkov does not model.
  count       = local.canary_enabled ? 1 : 0
  name        = "${local.name}-canary"
  description = "Canary HTTPS egress only"
  vpc_id      = aws_vpc.canary[0].id
  egress {
    description = "HTTPS to the application, Cognito and AWS APIs"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# Keep a year of encrypted flow records for the only network that bypasses the rate limit.
resource "aws_cloudwatch_log_group" "canary_flow" {
  count             = local.canary_enabled ? 1 : 0
  name              = "/aws/vpc/${local.name}-canary"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.logs.arn
}

# Let VPC Flow Logs deliver only to the canary flow log group.
data "aws_iam_policy_document" "canary_flow_trust" {
  provider = aws.policy
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "canary_flow" {
  count              = local.canary_enabled ? 1 : 0
  name               = "${local.name}-canary-flow"
  assume_role_policy = data.aws_iam_policy_document.canary_flow_trust.json
}

data "aws_iam_policy_document" "canary_flow" {
  provider = aws.policy
  count    = local.canary_enabled ? 1 : 0
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
    resources = ["${aws_cloudwatch_log_group.canary_flow[0].arn}:*"]
  }
}

resource "aws_iam_role_policy" "canary_flow" {
  count  = local.canary_enabled ? 1 : 0
  role   = aws_iam_role.canary_flow[0].id
  policy = data.aws_iam_policy_document.canary_flow[0].json
}

# Record accepted and rejected canary connections.
resource "aws_flow_log" "canary" {
  count           = local.canary_enabled ? 1 : 0
  vpc_id          = aws_vpc.canary[0].id
  traffic_type    = "ALL"
  log_destination = aws_cloudwatch_log_group.canary_flow[0].arn
  iam_role_arn    = aws_iam_role.canary_flow[0].arn
}

###############################
# Rate-limit exemption:
# Only the canary NAT address skips the per-IP rate limit in waf.tf; every
# managed rule group still inspects its requests.
###############################

# Hold the single canary egress address.
resource "aws_wafv2_ip_set" "canary" {
  count              = local.canary_enabled ? 1 : 0
  region             = "us-east-1"
  name               = "${local.name}-canary"
  scope              = "CLOUDFRONT"
  ip_address_version = "IPV4"
  addresses          = ["${aws_eip.canary_nat[0].public_ip}/32"]
}
