def action:
  .change.actions as $actions
  | if $actions == ["no-op"] then
      if .previous_address then "Move"
      elif .change.importing then "Import"
      else empty end
    else {
      create: "Create", update: "Update", delete: "Delete", read: "Read", forget: "Forget",
      "create,delete": "Replace (create first)",
      "delete,create": "Replace (delete first)",
      "create,forget": "Replace (forget old)"
    }[$actions | join(",")] // error("Unknown Terraform action")
    end;

[.resource_changes[]? | select(.mode == "managed") |
  {type: (.type | if test("^[a-zA-Z0-9_]+$") then . else error("Invalid resource type") end),
   action: action}]
| group_by([.type, .action])
| if length == 0 then "No managed resource changes."
  else "| Resource type | Action | Count |", "| --- | --- | ---: |",
    (.[] | "| `\(.[0].type)` | \(.[0].action) | \(length) |")
  end
