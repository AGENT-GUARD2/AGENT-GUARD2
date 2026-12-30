import { act, cleanup, render, waitFor } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import type { ReactNode } from "react";
import MetalStar from "./MetalStar";

vi.mock("metal-fx", () => ({
  MetalFx: ({ children, paused }: { children: ReactNode; paused: boolean }) => (
    <div className="metal-fx-root" data-paused={String(paused)}>
      {children}
    </div>
  ),
}));

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

it("keeps compact wordmarks static without mounting an extra shader", () => {
  vi.stubGlobal("matchMedia", () => ({
    matches: false,
    addEventListener: vi.fn(),
    removeEventListener: vi.fn(),
  }));
  const view = render(<MetalStar static />);
  expect(view.container.querySelector(".metal-star-outline")).toBeTruthy();
  expect(view.container.querySelector(".metal-fx-root")).toBeNull();
});

it("keeps a hollow SVG fallback and pauses metal for reduced motion and hidden pages", async () => {
  let reduced = false;
  let change = () => {};
  const remove = vi.fn();
  vi.stubGlobal("matchMedia", () => ({
    get matches() {
      return reduced;
    },
    addEventListener: (_event: string, callback: () => void) => {
      change = callback;
    },
    removeEventListener: remove,
  }));
  const view = render(<MetalStar />);
  expect(view.container.querySelector("svg path")?.getAttribute("fill")).toBe(
    "none",
  );
  await waitFor(() =>
    expect(
      view.container
        .querySelector(".metal-fx-root")
        ?.getAttribute("data-paused"),
    ).toBe("false"),
  );
  act(() => {
    reduced = true;
    change();
  });
  expect(
    view.container.querySelector(".metal-fx-root")?.getAttribute("data-paused"),
  ).toBe("true");
  act(() => {
    reduced = false;
    change();
  });
  Object.defineProperty(document, "visibilityState", {
    configurable: true,
    value: "hidden",
  });
  act(() => document.dispatchEvent(new Event("visibilitychange")));
  expect(
    view.container.querySelector(".metal-fx-root")?.getAttribute("data-paused"),
  ).toBe("true");
  Object.defineProperty(document, "visibilityState", {
    configurable: true,
    value: "visible",
  });
  act(() => document.dispatchEvent(new Event("visibilitychange")));
  expect(
    view.container.querySelector(".metal-fx-root")?.getAttribute("data-paused"),
  ).toBe("false");
  view.unmount();
  expect(remove).toHaveBeenCalled();
});
