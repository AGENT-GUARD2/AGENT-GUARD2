export const kinds = [
  "configuration",
  "safety_input",
  "memory_restore",
  "memory_recall",
  "memory_check",
  "generation",
  "delegation",
  "model",
  "tool",
  "safety_handoff",
  "safety_tool",
  "safety_output",
  "memory_save",
  "delivery",
] as const;
export const states = [
  "running",
  "succeeded",
  "denied",
  "blocked",
  "failed",
  "cancelled",
  "timed_out",
] as const;
const agents = ["orchestrator", "research", "analysis"] as const;
const tools = {
  delegate_research: "research agent",
  delegate_analysis: "analysis agent",
  read_document: "document reader",
  list_demo_catalog: "document catalog",
  browse_page: "page browser",
  search_reports: "report search",
  execute_python: "Python sandbox",
  query_employees: "employee query",
  trace_relationships: "relationship tracer",
} as const;
export type Activity = {
  id: string;
  parentId?: string;
  kind: (typeof kinds)[number];
  state: (typeof states)[number];
  agent?: (typeof agents)[number];
  tool?: keyof typeof tools;
  elapsedMs: number;
};

export function activity(value: unknown): Activity {
  const invalid = () => {
    throw new Error("Invalid response. Please try again.");
  };
  if (!value || typeof value !== "object" || Array.isArray(value))
    return invalid();
  const v = value as Record<string, unknown>;
  if (
    Object.keys(v).some(
      (key) =>
        ![
          "id",
          "parentId",
          "kind",
          "state",
          "agent",
          "tool",
          "elapsedMs",
        ].includes(key),
    ) ||
    typeof v.id !== "string" ||
    !/^a[1-9][0-9]{0,3}$/.test(v.id) ||
    !kinds.some((kind) => kind === v.kind) ||
    !states.some((state) => state === v.state) ||
    typeof v.elapsedMs !== "number" ||
    !Number.isInteger(v.elapsedMs) ||
    v.elapsedMs < 0 ||
    v.elapsedMs > 3600000 ||
    ("parentId" in v &&
      (typeof v.parentId !== "string" ||
        !/^a[1-9][0-9]{0,3}$/.test(v.parentId))) ||
    ("agent" in v && !agents.some((agent) => agent === v.agent)) ||
    ("tool" in v &&
      (typeof v.tool !== "string" || !Object.hasOwn(tools, v.tool)))
  )
    return invalid();
  return value as Activity;
}

export function updateActivity(
  entries: Activity[],
  value: Activity,
): Activity[] {
  const previous = entries.find((item) => item.id === value.id);
  if (
    (value.parentId &&
      (value.parentId === value.id ||
        !entries.some((item) => item.id === value.parentId))) ||
    (!previous && (entries.length >= 1000 || value.state !== "running")) ||
    (previous &&
      (previous.state !== "running" ||
        value.state === "running" ||
        value.elapsedMs < previous.elapsedMs ||
        previous.kind !== value.kind ||
        previous.parentId !== value.parentId ||
        previous.agent !== value.agent ||
        previous.tool !== value.tool))
  )
    throw new Error("Invalid response. Please try again.");
  return previous
    ? entries.map((item) => (item.id === value.id ? value : item))
    : [...entries, value];
}

const labels: Record<Activity["kind"], string> = {
  configuration: "Loading configuration",
  safety_input: "Checking input safety",
  memory_restore: "Restoring conversation",
  memory_recall: "Recalling memory",
  memory_check: "Checking conversation access",
  generation: "Preparing answer",
  delegation: "Invoking specialist",
  model: "Thinking",
  tool: "Calling tool",
  safety_handoff: "Checking specialist safety",
  safety_tool: "Checking tool safety",
  safety_output: "Checking answer safety",
  memory_save: "Saving memory",
  delivery: "Delivering approved answer",
};
export const stateLabel: Record<Activity["state"], string> = {
  running: "In progress",
  succeeded: "Complete",
  denied: "Denied",
  blocked: "Blocked",
  failed: "Failed",
  cancelled: "Cancelled",
  timed_out: "Timed out",
};
export function activityLabel(item: Activity): string {
  const role =
    item.agent === "research"
      ? "Research agent"
      : item.agent === "analysis"
        ? "Analysis agent"
        : "Orchestrator";
  if (item.kind === "model") return `${role} thinking`;
  if (item.kind === "delegation") return `Invoking ${role.toLowerCase()}`;
  if (item.kind === "tool" && item.tool) return `Calling ${tools[item.tool]}`;
  return labels[item.kind];
}
export function currentActivity(entries: Activity[] | undefined): string {
  const item =
    entries
      ?.slice()
      .reverse()
      .find((entry) => entry.state === "running") ?? entries?.at(-1);
  return item ? activityLabel(item) : "Waiting for activity";
}
