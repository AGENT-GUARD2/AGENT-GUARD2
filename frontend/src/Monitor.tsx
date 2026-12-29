import {
  ArrowRightIcon,
  CheckIcon,
  XMarkIcon,
} from "@heroicons/react/24/outline";
import type { Turn } from "./history";
import { activityLabel, stateLabel, type Activity } from "./activity";

export default function Monitor({
  open,
  turn,
  activities,
  selected,
  onSelect,
  onClose,
}: {
  open: boolean;
  turn?: Turn;
  activities?: Activity[];
  selected: number;
  onSelect: (index: number) => void;
  onClose: () => void;
}) {
  const selectedActivity = activities?.[selected];
  function depth(item: Activity) {
    let level = 0;
    while (item.parentId && level < 8) {
      const parent = activities?.find((entry) => entry.id === item.parentId);
      if (!parent) break;
      item = parent;
      level++;
    }
    return level;
  }
  return (
    <aside
      className="monitor"
      data-open={open}
      inert={!open}
      aria-hidden={!open}
      aria-label="Prompt monitor"
    >
      <div className="panel-heading">
        <div>
          <h2>Prompt monitor</h2>
          <p>Live activity</p>
        </div>
        <button
          autoFocus
          className="icon-button close-panel"
          aria-label="Close prompt monitor"
          title="Close prompt monitor"
          onClick={onClose}
        >
          <XMarkIcon />
        </button>
      </div>
      {turn ? (
        activities ? (
          <>
            <ol
              className="flow activity-timeline"
              aria-label="Agent activity timeline"
            >
              {activities.map((item, index) => (
                <li
                  key={item.id}
                  data-activity-id={item.id}
                  data-parent-id={item.parentId}
                  style={{ marginInlineStart: `${depth(item) * 10}px` }}
                >
                  <button
                    className={`flow-step ${item.state === "succeeded" ? "complete" : item.state === "running" ? "active" : "failed"} ${selected === index ? "selected" : ""}`}
                    onClick={() => onSelect(index)}
                    aria-pressed={selected === index}
                  >
                    <span className="flow-symbol">
                      {item.state === "succeeded" ? (
                        <CheckIcon />
                      ) : item.state === "running" ? (
                        <ArrowRightIcon />
                      ) : (
                        <XMarkIcon />
                      )}
                    </span>
                    <span>
                      <strong>{activityLabel(item)}</strong>
                      <small>
                        {stateLabel[item.state]}
                        {item.state !== "running" &&
                          ` · ${(item.elapsedMs / 1000).toFixed(1)}s`}
                      </small>
                    </span>
                  </button>
                </li>
              ))}
            </ol>
            {!activities.length && (
              <p className="monitor-intro">
                {["pending", "checking", "generating"].includes(turn.state)
                  ? "Waiting for activity"
                  : "No activity received"}
              </p>
            )}
            {selectedActivity && (
              <div className="step-detail">
                <span>ACTIVITY DETAILS</span>
                <h3>{activityLabel(selectedActivity)}</h3>
                <p>
                  {stateLabel[selectedActivity.state]} ·{" "}
                  {(selectedActivity.elapsedMs / 1000).toFixed(1)}s
                </p>
              </div>
            )}
          </>
        ) : (
          <div className="monitor-empty">
            <h3>Activity unavailable</h3>
            <p>Activity is available for messages sent in this session.</p>
          </div>
        )
      ) : (
        <div className="monitor-empty">
          <h3>See the process unfold.</h3>
          <p>Send a message to see agent activity.</p>
        </div>
      )}
    </aside>
  );
}
