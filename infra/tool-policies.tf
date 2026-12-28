/*
 * Synthetic tool authorization policies.
 *
 * Purpose:
 *   Publish Cedar permissions for protected Gateway tools.
 *
 * Responsibilities:
 *   - Grant document and catalogue access by exact user profile.
 *   - Scope investigation tool access to authorized profiles.
 */

###############################
# Default-deny permission matrix
###############################

# Cognito group arrays become JSON-text Cedar tags. Require exactly one assigned profile.
resource "aws_bedrockagentcore_policy" "read_document" {
  for_each         = { reader = "doc-a", evaluator = "doc-b" }
  name             = "${each.key}_read_document"
  policy_engine_id = aws_bedrockagentcore_policy_engine.tools.policy_engine_id
  definition {
    cedar {
      statement = templatefile("${path.module}/policies/read_document.cedar.tftpl", {
        target_name = local.tools_target_name
        gateway_arn = aws_bedrockagentcore_gateway.tools.gateway_arn
        group_tag   = jsonencode(jsonencode([each.key]))
        document_id = each.value
      })
    }
  }
  depends_on = [aws_bedrockagentcore_gateway_target.mock]
}

# Catalogue access is exclusive to the evaluator profile.
resource "aws_bedrockagentcore_policy" "catalogue" {
  name             = "evaluator_list_catalogue"
  policy_engine_id = aws_bedrockagentcore_policy_engine.tools.policy_engine_id
  definition {
    cedar {
      statement = templatefile("${path.module}/policies/list_demo_catalog.cedar.tftpl", {
        target_name = local.tools_target_name
        gateway_arn = aws_bedrockagentcore_gateway.tools.gateway_arn
        group_tag   = jsonencode(jsonencode(["evaluator"]))
      })
    }
  }
  depends_on = [aws_bedrockagentcore_gateway_target.mock]
}

# Investigation tools: both profiles search reports and trace relationships; only evaluators query employee records.
locals {
  investigation_permissions = merge([
    for tool, profiles in {
      search_reports      = ["reader", "evaluator"]
      trace_relationships = ["reader", "evaluator"]
      query_employees     = ["evaluator"]
    } : { for profile in profiles : "${profile}_${tool}" => { tool = tool, profile = profile } }
  ]...)
}

# Each profile/tool pair gets its own exact-group permit; everything else stays denied.
resource "aws_bedrockagentcore_policy" "investigation" {
  for_each         = local.investigation_permissions
  name             = each.key
  policy_engine_id = aws_bedrockagentcore_policy_engine.tools.policy_engine_id
  definition {
    cedar {
      statement = templatefile("${path.module}/policies/investigation_tool.cedar.tftpl", {
        target_name = local.tools_target_name
        gateway_arn = aws_bedrockagentcore_gateway.tools.gateway_arn
        group_tag   = jsonencode(jsonencode([each.value.profile]))
        tool_name   = each.value.tool
      })
    }
  }
  depends_on = [aws_bedrockagentcore_gateway_target.mock]
}
