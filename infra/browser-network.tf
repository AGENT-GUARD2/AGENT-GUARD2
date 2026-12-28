/*
 * Research browser network controls.
 *
 * Purpose:
 *   Route browser sessions through private subnets and reviewed DNS destinations.
 *
 * Responsibilities:
 *   - Limit egress to HTTPS and approved DNS resolution.
 *   - Record network flows and DNS queries for investigation.
 */

###############################
# Browser network:
# Browser interfaces use private subnets with one NAT egress path.
###############################

# Hold the browser's network interfaces and its NAT path.
resource "aws_vpc" "browser" {
  cidr_block           = "10.42.0.0/24"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-browser" }
}

# Remove all rules from the default security group so nothing uses it implicitly.
resource "aws_default_security_group" "browser" {
  vpc_id = aws_vpc.browser.id
}

# Place browser interfaces in two zones for session placement.
resource "aws_subnet" "browser" {
  for_each                = { a = 0, b = 1 }
  vpc_id                  = aws_vpc.browser.id
  availability_zone       = "${var.region}${each.key}"
  cidr_block              = cidrsubnet(aws_vpc.browser.cidr_block, 2, each.value)
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-browser-${each.key}" }
}

# Host only the NAT gateway; nothing else is placed in the public subnet.
resource "aws_subnet" "browser_egress" {
  vpc_id                  = aws_vpc.browser.id
  availability_zone       = "${var.region}a"
  cidr_block              = cidrsubnet(aws_vpc.browser.cidr_block, 2, 2)
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-browser-egress" }
}

resource "aws_internet_gateway" "browser" {
  vpc_id = aws_vpc.browser.id
  tags   = { Name = "${local.name}-browser" }
}

resource "aws_eip" "browser_nat" {
  domain = "vpc"
  tags   = { Name = "${local.name}-browser-nat" }
}

# Translate browser traffic so no browser interface has a public address.
resource "aws_nat_gateway" "browser" {
  allocation_id = aws_eip.browser_nat.id
  subnet_id     = aws_subnet.browser_egress.id
  tags          = { Name = "${local.name}-browser" }
  depends_on    = [aws_internet_gateway.browser]
}

resource "aws_route_table" "browser_egress" {
  vpc_id = aws_vpc.browser.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.browser.id
  }
  tags = { Name = "${local.name}-browser-egress" }
}

resource "aws_route_table_association" "browser_egress" {
  subnet_id      = aws_subnet.browser_egress.id
  route_table_id = aws_route_table.browser_egress.id
}

# Send browser traffic only through the NAT gateway.
resource "aws_route_table" "browser" {
  vpc_id = aws_vpc.browser.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.browser.id
  }
  tags = { Name = "${local.name}-browser" }
}

resource "aws_route_table_association" "browser" {
  for_each       = aws_subnet.browser
  subnet_id      = each.value.id
  route_table_id = aws_route_table.browser.id
}

# Allow HTTPS out and DNS to the VPC resolver only; no inbound traffic.
resource "aws_security_group" "browser" {
  #checkov:skip=CKV2_AWS_5:Attached to the AgentCore Browser vpc_config, which Checkov does not model.
  name        = "${local.name}-browser"
  description = "AgentCore Browser HTTPS egress and VPC DNS only"
  vpc_id      = aws_vpc.browser.id
  egress {
    description = "HTTPS to allowlisted sites resolved by DNS Firewall"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    description = "DNS to the VPC resolver"
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["${cidrhost(aws_vpc.browser.cidr_block, 2)}/32"]
  }
  egress {
    description = "DNS over TCP to the VPC resolver"
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["${cidrhost(aws_vpc.browser.cidr_block, 2)}/32"]
  }
}

###############################
# DNS allowlist:
# Allowlisted domains resolve, including the CNAME chain their owners publish;
# every other query is answered NXDOMAIN, and a DNS Firewall outage blocks
# resolution instead of failing open.
###############################

resource "aws_route53_resolver_firewall_domain_list" "browser_allowed" {
  name    = "${local.name}-browser-allowed"
  domains = flatten([for domain in local.browser_domains : ["${domain}.", "*.${domain}."]])
}

resource "aws_route53_resolver_firewall_domain_list" "browser_everything" {
  name    = "${local.name}-browser-everything"
  domains = ["*."]
}

resource "aws_route53_resolver_firewall_rule_group" "browser" {
  name = "${local.name}-browser"
}

# Resolve reviewed reference domains through their CDN aliases, such as en.wikipedia.org to dyna.wikimedia.org.
resource "aws_route53_resolver_firewall_rule" "browser_allow" {
  name                               = "allow-reviewed-domains"
  action                             = "ALLOW"
  firewall_domain_redirection_action = "TRUST_REDIRECTION_DOMAIN"
  firewall_domain_list_id            = aws_route53_resolver_firewall_domain_list.browser_allowed.id
  firewall_rule_group_id             = aws_route53_resolver_firewall_rule_group.browser.id
  priority                           = 100
}

# Refuse every other domain.
resource "aws_route53_resolver_firewall_rule" "browser_block" {
  name                    = "block-everything-else"
  action                  = "BLOCK"
  block_response          = "NXDOMAIN"
  firewall_domain_list_id = aws_route53_resolver_firewall_domain_list.browser_everything.id
  firewall_rule_group_id  = aws_route53_resolver_firewall_rule_group.browser.id
  priority                = 200
}

resource "aws_route53_resolver_firewall_rule_group_association" "browser" {
  name                   = "${local.name}-browser"
  firewall_rule_group_id = aws_route53_resolver_firewall_rule_group.browser.id
  vpc_id                 = aws_vpc.browser.id
  priority               = 101
}

# Block resolution if DNS Firewall cannot evaluate a query.
resource "aws_route53_resolver_firewall_config" "browser" {
  resource_id        = aws_vpc.browser.id
  firewall_fail_open = "DISABLED"
}

###############################
# Network audit trail
###############################

# Keep a year of encrypted flow and DNS query records for the browser network.
resource "aws_cloudwatch_log_group" "browser_flow" {
  name              = "/aws/vpc/${local.name}-browser"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.logs.arn
}

resource "aws_cloudwatch_log_group" "browser_dns" {
  name              = "/aws/route53resolver/${local.name}-browser"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.logs.arn
}

# Let VPC Flow Logs deliver only to the browser and investigation flow log groups.
data "aws_iam_policy_document" "browser_flow_trust" {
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

resource "aws_iam_role" "browser_flow" {
  name               = "${local.name}-browser-flow"
  assume_role_policy = data.aws_iam_policy_document.browser_flow_trust.json
}

data "aws_iam_policy_document" "browser_flow" {
  provider = aws.policy
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
    resources = ["${aws_cloudwatch_log_group.browser_flow.arn}:*", "${aws_cloudwatch_log_group.investigation_flow.arn}:*"]
  }
}

resource "aws_iam_role_policy" "browser_flow" {
  role   = aws_iam_role.browser_flow.id
  policy = data.aws_iam_policy_document.browser_flow.json
}

# Record accepted and rejected browser connections.
resource "aws_flow_log" "browser" {
  vpc_id          = aws_vpc.browser.id
  traffic_type    = "ALL"
  log_destination = aws_cloudwatch_log_group.browser_flow.arn
  iam_role_arn    = aws_iam_role.browser_flow.arn
}

# Record every browser DNS query, including blocked ones.
resource "aws_route53_resolver_query_log_config" "browser" {
  name            = "${local.name}-browser"
  destination_arn = aws_cloudwatch_log_group.browser_dns.arn
}

resource "aws_route53_resolver_query_log_config_association" "browser" {
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.browser.id
  resource_id                  = aws_vpc.browser.id
}
