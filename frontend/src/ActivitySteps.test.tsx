import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import ActivitySteps from "./ActivitySteps";
import type { Activity } from "./activity";

const running: Activity = {
  id: "a1",
  kind: "delegation",
  agent: "research",
  state: "running",
  elapsedMs: 0,
};

beforeEach(() => {
  vi.stubGlobal("matchMedia", () => ({
    matches: false,
    addEventListener: vi.fn(),
    removeEventListener: vi.fn(),
  }));
});

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

it("shows real nested steps while working, folds on completion and reopens without losing details", () => {
  const tool: Activity = {
    id: "a2",
    parentId: "a1",
    kind: "tool",
    tool: "read_document",
    state: "running",
    elapsedMs: 0,
  };
  const view = render(
    <ActivitySteps
      activities={[running, tool]}
      busy
      visible
      state="generating"
    />,
  );
  const summary = screen.getByRole("button", { name: "View activity" });
  expect(summary.getAttribute("aria-expanded")).toBe("true");
  expect(
    screen.getByRole("list", { name: "Agent activity timeline" }),
  ).toBeTruthy();
  expect(
    view.container
      .querySelector('[data-activity-id="a2"]')
      ?.getAttribute("data-parent-id"),
  ).toBe("a1");
  expect(
    screen
      .getByRole("status", { name: "Preparing reply" })
      .querySelectorAll(".dmx-dot"),
  ).toHaveLength(9);
  const completed = [running, tool].map((item) => ({
    ...item,
    state: "succeeded" as const,
    elapsedMs: 250,
  }));
  view.rerender(
    <ActivitySteps
      activities={completed}
      busy={false}
      visible
      state="complete"
    />,
  );
  expect(summary.getAttribute("aria-expanded")).toBe("false");
  expect(screen.queryByRole("list")).toBeNull();
  expect(screen.queryByRole("status", { name: "Preparing reply" })).toBeNull();
  fireEvent.click(summary);
  expect(screen.getByRole("list")).toBeTruthy();
  fireEvent.click(
    screen.getByRole("button", { name: /Calling document reader/ }),
  );
  expect(view.container.querySelector(".step-detail")?.textContent).toContain(
    "0.3s",
  );
});

it("keeps failures discoverable and distinguishes missing session activity from an empty stream", () => {
  const view = render(<ActivitySteps busy={false} visible state="complete" />);
  fireEvent.click(screen.getByRole("button", { name: "View activity" }));
  expect(screen.getByText("Activity unavailable")).toBeTruthy();
  view.rerender(
    <ActivitySteps activities={[]} busy={false} visible state="failed" />,
  );
  expect(screen.getByText("No activity received")).toBeTruthy();
  view.rerender(
    <ActivitySteps
      activities={[{ ...running, state: "denied" }]}
      busy={false}
      visible
      state="failed"
    />,
  );
  expect(screen.getByText("Activity needs attention")).toBeTruthy();
  expect(screen.getByRole("button", { name: /Denied/ })).toBeTruthy();
});

it("returns focus to the summary when completion folds a focused step", () => {
  const view = render(
    <ActivitySteps activities={[running]} busy visible state="generating" />,
  );
  screen.getByRole("button", { name: /Invoking research agent/ }).focus();
  view.rerender(
    <ActivitySteps
      activities={[{ ...running, state: "succeeded" }]}
      busy={false}
      visible
      state="complete"
    />,
  );
  expect(document.activeElement).toBe(
    screen.getByRole("button", { name: "View activity" }),
  );
});
