/*
 * Managed observability workspace and dashboards.
 *
 * Purpose:
 *   Present Runtime telemetry through a restricted Amazon Managed Grafana workspace.
 *
 * Responsibilities:
 *   - Authenticate the designated administrator through IAM Identity Center.
 *   - Scope telemetry queries and configure data sources and investigation dashboards.
 *   - Provision reviewed dashboard content through the approved deployment workflow.
 */

###############################
# Workspace switch
# Nothing here is created until an administrator's Identity Center user ID is supplied.
###############################

locals {
  grafana_enabled = var.grafana_admin_user_id != ""
  # Managed Grafana is not offered in Paris; it queries Paris telemetry across Regions.
  grafana_region = "eu-west-1"
}

###############################
# Data-source access
###############################

# Let Managed Grafana in this account assume the data-source role.
data "aws_iam_policy_document" "grafana_trust" {
  provider = aws.policy

  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["grafana.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:grafana:${local.grafana_region}:${data.aws_caller_identity.current.account_id}:/workspaces/*"]
    }
  }
}

# Read Runtime logs, alert content, spans, metrics and traces; nothing can be written.
data "aws_iam_policy_document" "grafana_read" {
  provider = aws.policy

  statement {
    sid = "QueryRuntimeAndAlertLogs"
    actions = [
      "logs:StartQuery",
      "logs:GetQueryResults",
      "logs:StopQuery",
      "logs:GetLogGroupFields",
      "logs:GetLogRecord",
      "logs:GetLogEvents",
      "logs:FilterLogEvents",
      "logs:DescribeLogStreams",
    ]
    resources = [
      local.chat_logs_arn,
      "${local.chat_logs_arn}:*",
      "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/agent-guard/${local.name}/security-alerts",
      "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/agent-guard/${local.name}/security-alerts:*",
      "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:aws/spans",
      "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:aws/spans:*",
    ]
  }

  statement {
    sid       = "ListLogGroups"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
    # Log group discovery does not support resource-level permissions.
  }

  statement {
    sid = "ReadMetricsAlarmsAndTraces"
    actions = [
      "cloudwatch:GetMetricData",
      "cloudwatch:GetMetricStatistics",
      "cloudwatch:ListMetrics",
      "cloudwatch:DescribeAlarms",
      "xray:GetTraceSummaries",
      "xray:BatchGetTraces",
      "xray:GetTraceGraph",
      "xray:GetServiceGraph",
      "xray:GetTimeSeriesServiceStatistics",
      "xray:GetInsightSummaries",
    ]
    resources = ["*"]
    # CloudWatch metric reads and X-Ray trace reads do not support resource-level permissions.
  }
}

# Assume-role identity Grafana uses to query the data sources.
resource "aws_iam_role" "grafana" {
  count              = local.grafana_enabled ? 1 : 0
  name               = "${local.name}-grafana"
  assume_role_policy = data.aws_iam_policy_document.grafana_trust.json
}

# Attach the read-only data-source permissions.
resource "aws_iam_role_policy" "grafana" {
  count  = local.grafana_enabled ? 1 : 0
  role   = aws_iam_role.grafana[0].id
  policy = data.aws_iam_policy_document.grafana_read.json
}

###############################
# Workspace and access
###############################

# Host the dashboard behind IAM Identity Center sign-in with the read-only role.
resource "aws_grafana_workspace" "monitoring" {
  count                    = local.grafana_enabled ? 1 : 0
  provider                 = aws.grafana
  name                     = "${local.name}-monitoring"
  description              = "GenAI observability for the ${var.environment} chat Runtime"
  account_access_type      = "CURRENT_ACCOUNT"
  authentication_providers = ["AWS_SSO"]
  permission_type          = "CUSTOMER_MANAGED"
  role_arn                 = aws_iam_role.grafana[0].arn
  grafana_version          = "12.4"
  data_sources             = ["CLOUDWATCH", "XRAY"]
}

# Make the supplied Identity Center user the workspace administrator.
resource "aws_grafana_role_association" "admin" {
  count        = local.grafana_enabled ? 1 : 0
  provider     = aws.grafana
  workspace_id = aws_grafana_workspace.monitoring[0].id
  role         = "ADMIN"
  user_ids     = [var.grafana_admin_user_id]
}

# Provision data sources and dashboards through the workspace API.
resource "aws_grafana_workspace_service_account" "provisioning" {
  count        = local.grafana_enabled ? 1 : 0
  provider     = aws.grafana
  name         = "${local.name}-provisioning"
  grafana_role = "ADMIN"
  workspace_id = aws_grafana_workspace.monitoring[0].id
}

# Issue a one-hour token for each publication; it is replaced whenever the content changes.
resource "aws_grafana_workspace_service_account_token" "provisioning" {
  count              = local.grafana_enabled ? 1 : 0
  provider           = aws.grafana
  name               = "${local.name}-provisioning"
  service_account_id = aws_grafana_workspace_service_account.provisioning[0].service_account_id
  seconds_to_live    = 3600
  workspace_id       = aws_grafana_workspace.monitoring[0].id
  lifecycle {
    replace_triggered_by = [terraform_data.grafana_content]
  }
}

###############################
# Published content
###############################

# Track the exact dashboard and data-source definitions so a change republishes them.
resource "terraform_data" "grafana_content" {
  count = local.grafana_enabled ? 1 : 0
  input = {
    dashboard  = local.grafana_dashboard_json
    datasource = local.grafana_datasources_json
    endpoint   = aws_grafana_workspace.monitoring[0].endpoint
  }
}

# The API is only reachable with the workspace token, so publication runs only inside approved apply.
resource "terraform_data" "grafana_publish" {
  count = local.grafana_enabled ? 1 : 0
  triggers_replace = {
    content = sha256(terraform_data.grafana_content[0].output.dashboard)
    sources = sha256(terraform_data.grafana_content[0].output.datasource)
    token   = aws_grafana_workspace_service_account_token.provisioning[0].id
  }
  provisioner "local-exec" {
    command = "python3 ../scripts/publish_grafana.py"
    environment = {
      GRAFANA_ENDPOINT    = "https://${aws_grafana_workspace.monitoring[0].endpoint}"
      GRAFANA_TOKEN       = aws_grafana_workspace_service_account_token.provisioning[0].key
      GRAFANA_DASHBOARD   = terraform_data.grafana_content[0].output.dashboard
      GRAFANA_DATASOURCES = terraform_data.grafana_content[0].output.datasource
    }
  }
  depends_on = [aws_grafana_role_association.admin, aws_iam_role_policy.grafana]
}

###############################
# Data sources
###############################

locals {
  grafana_cloudwatch = { type = "cloudwatch", uid = "agent-guard-cloudwatch" }
  grafana_xray       = { type = "grafana-x-ray-datasource", uid = "agent-guard-xray" }

  # Authenticate with the workspace role; Grafana queries Paris telemetry from Ireland.
  grafana_datasources_json = jsonencode([
    { name = "Agent Guard CloudWatch", type = local.grafana_cloudwatch.type, uid = local.grafana_cloudwatch.uid, access = "proxy", jsonData = { authType = "default", defaultRegion = var.region } },
    { name = "Agent Guard X-Ray", type = local.grafana_xray.type, uid = local.grafana_xray.uid, access = "proxy", jsonData = { authType = "default", defaultRegion = var.region } },
  ])
}

###############################
# Panels
# Each panel runs one Logs Insights query over the OpenTelemetry records described in the Runtime README.
###############################

locals {
  # The Runtime writes its records to the log group of each endpoint.
  grafana_runtime_groups = [for group in aws_cloudwatch_log_group.chat_runtime : { arn = group.arn, name = group.name, accountId = data.aws_caller_identity.current.account_id }]
  grafana_alert_groups   = [{ arn = aws_cloudwatch_log_group.security_alerts.arn, name = aws_cloudwatch_log_group.security_alerts.name, accountId = data.aws_caller_identity.current.account_id }]

  # Open the alert's prompt on this dashboard and its trace in X-Ray.
  grafana_alert_links = [
    { title = "Show prompt and flagged content", url = "/d/agent-guard-genai?var-alert=$${__data.fields[\"attributes.alert.id\"]}&$${__url_time_range}" },
    { title = "Open trace", url = "/explore?left=%7B%22datasource%22:%22${local.grafana_xray.uid}%22,%22queries%22:%5B%7B%22refId%22:%22A%22,%22queryType%22:%22getTrace%22,%22query%22:%22$${__data.fields[\"traceId\"]}%22%7D%5D%7D" },
  ]

  grafana_panels = [
    { title = "Estimated cost (USD)", type = "stat", x = 0, y = 0, w = 6, h = 4, query = "filter body = \"agent_guard.request\" | stats sum(attributes.cost.estimated_usd) as cost" },
    { title = "Requests", type = "stat", x = 6, y = 0, w = 6, h = 4, query = "filter body = \"agent_guard.request\" | stats count(*) as requests" },
    { title = "Request timeouts", type = "stat", x = 12, y = 0, w = 6, h = 4, query = "filter body = \"agent_guard.request\" and attributes.outcome = \"timeout\" | stats count(*) as timeouts" },
    { title = "Security alerts", type = "stat", x = 18, y = 0, w = 6, h = 4, query = "filter body = \"agent_guard.security_alert\" | stats count(*) as alerts" },

    { title = "Cost and tokens", type = "timeseries", x = 0, y = 4, w = 12, h = 8, query = "filter body = \"agent_guard.request\" | stats sum(attributes.cost.estimated_usd) as cost_usd, sum(attributes.gen_ai.usage.input_tokens) as input_tokens, sum(attributes.gen_ai.usage.output_tokens) as output_tokens by bin(15m)" },
    { title = "Answer delay (ms)", type = "timeseries", x = 12, y = 4, w = 12, h = 8, query = "filter body = \"agent_guard.request\" and attributes.outcome = \"ok\" | stats pct(attributes.duration_ms, 50) as p50, pct(attributes.duration_ms, 95) as p95 by bin(15m)" },

    { title = "Sessions: cost and duration", type = "table", x = 0, y = 12, w = 24, h = 8, query = "filter body = \"agent_guard.request\" and attributes.session.id != \"none\" | stats sum(attributes.cost.estimated_usd) as cost_usd, count(*) as requests, (max(toMillis(@timestamp)) - min(toMillis(@timestamp))) / 1000 as duration_s by attributes.session.id | sort cost_usd desc | limit 25" },

    { title = "Tool calls by outcome", type = "table", x = 0, y = 20, w = 8, h = 8, query = "filter body = \"agent_guard.tool_call\" | stats count(*) as calls by attributes.tool.name, attributes.tool.outcome | sort calls desc" },
    { title = "Tool delay (ms)", type = "table", x = 8, y = 20, w = 8, h = 8, query = "filter body = \"agent_guard.tool_call\" | stats count(*) as calls, pct(attributes.duration_ms, 50) as p50, pct(attributes.duration_ms, 95) as p95 by attributes.tool.name | sort p95 desc" },

    { title = "Tool calls per request", type = "table", x = 16, y = 20, w = 8, h = 8, query = "filter body = \"agent_guard.request\" | stats count(*) as requests, avg(attributes.tool.calls) as avg_tool_calls, sum(attributes.tool.calls) as tool_calls, sum(attributes.tool.failures) as tool_failures, sum(attributes.tool.timeouts) as tool_timeouts" },

    { title = "Guardrail checks by phase and stage", type = "table", x = 0, y = 28, w = 12, h = 8, query = "filter body = \"agent_guard.guardrail\" | stats count(*) as checks by attributes.guardrail.phase, attributes.guardrail.stage, attributes.guardrail.decision | sort checks desc" },
    { title = "Guardrail blocks and failures", type = "timeseries", x = 12, y = 28, w = 12, h = 8, query = "filter body = \"agent_guard.guardrail\" and attributes.guardrail.decision != \"allowed\" | stats count(*) as not_allowed by bin(15m)" },

    { title = "Security alerts (select a row for its prompt or trace)", type = "table", x = 0, y = 36, w = 24, h = 9, links = local.grafana_alert_links, query = "filter body = \"agent_guard.security_alert\" | fields @timestamp, attributes.alert.kind, attributes.alert.stage, attributes.alert.id, attributes.session.id, traceId | sort @timestamp desc | limit 50" },
    { title = "Alert content for the selected alert ID", type = "table", x = 0, y = 45, w = 24, h = 9, restricted = true, query = "filter attributes.alert.id = \"$alert\" | fields @timestamp, attributes.alert.kind, attributes.alert.stage, body.prompt, body.content, attributes.conversation.id, traceId" },
  ]

  grafana_dashboard_json = jsonencode({
    uid           = "agent-guard-genai"
    title         = "Agent Guard GenAI monitoring"
    tags          = ["agent-guard", "genai"]
    schemaVersion = 39
    refresh       = "1m"
    time          = { from = "now-24h", to = "now" }
    templating = {
      list = [{ name = "alert", label = "Alert ID", type = "textbox", query = "", current = { text = "", value = "" } }]
    }
    panels = [for index, panel in local.grafana_panels : {
      id         = index + 1
      title      = panel.title
      type       = panel.type
      datasource = local.grafana_cloudwatch
      gridPos    = { x = panel.x, y = panel.y, w = panel.w, h = panel.h }
      fieldConfig = {
        defaults  = { noValue = "No data", links = try(panel.links, []) }
        overrides = []
      }
      targets = [{
        refId       = "A"
        datasource  = local.grafana_cloudwatch
        queryMode   = "Logs"
        region      = var.region
        id          = ""
        expression  = panel.query
        logGroups   = try(panel.restricted, false) ? local.grafana_alert_groups : local.grafana_runtime_groups
        statsGroups = []
      }]
    }]
  })
}
