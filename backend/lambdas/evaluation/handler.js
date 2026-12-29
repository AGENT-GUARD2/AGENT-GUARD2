// Sanitize every worker failure before Step Functions persists its cause.
const { createIO } = require("./src/aws.js");
const { createWorkflow } = require("./src/workflow.js");

exports.handler = async (event) => {
  try {
    return await createWorkflow(createIO())(event);
  } catch {
    throw new Error(
      "Campaign step failed; no paid step is retried automatically. Inspect the restricted campaign records.",
    );
  }
};
