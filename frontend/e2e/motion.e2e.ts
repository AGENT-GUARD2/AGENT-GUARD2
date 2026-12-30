import { expect } from "@playwright/test";
import { test, login, send } from "./fixtures";

test("the silver star animates, then freezes for reduced motion", async ({
  page,
  api,
}) => {
  expect(api.messages).toEqual([]);
  await login(page);
  const star = page.locator(".empty-emblem .metal-fx-root");
  const canvas = star.locator("canvas.metal-fx-canvas");
  await expect(canvas).toBeVisible();
  const frame = () =>
    canvas.evaluate((element) => (element as HTMLCanvasElement).toDataURL());
  const first = await frame();
  await expect.poll(frame).not.toBe(first);
  await page.emulateMedia({ reducedMotion: "reduce" });
  await expect(star).toHaveAttribute("data-paused", "true");
  const frozen = await frame();
  const later = await canvas.evaluate(async (element) => {
    await new Promise<void>((resolve) =>
      requestAnimationFrame(() => requestAnimationFrame(() => resolve())),
    );
    return (element as HTMLCanvasElement).toDataURL();
  });
  expect(later).toBe(frozen);
  await expect(page.locator(".empty-emblem > svg path")).toHaveAttribute(
    "fill",
    "none",
  );
});

test("the hollow star survives without WebGL and decorative copy stays removed", async ({
  page,
  api,
}) => {
  await page.addInitScript(() => {
    const original = HTMLCanvasElement.prototype.getContext;
    HTMLCanvasElement.prototype.getContext = function (
      this: HTMLCanvasElement,
      ...args: Parameters<typeof original>
    ) {
      if (String(args[0]).startsWith("webgl")) return null;
      return original.apply(this, args);
    } as typeof original;
  });
  await page.goto("/");
  await expect(page.getByLabel("Email address")).toBeVisible();
  await expect(page.locator(".brand .metal-star-outline")).toBeVisible();
  await expect(page.locator(".login-footer, .login-description")).toHaveCount(
    0,
  );
  await login(page);
  await expect(page.locator(".empty-emblem .metal-fx-fallback")).toBeVisible();
  await expect(page.locator(".composer-caption, .privacy-note")).toHaveCount(0);
  await expect(page.locator(".empty-copy p")).toHaveCount(0);
  await send(page, "A synthetic fallback question");
  await expect.poll(() => api.history[0]?.turns[0]?.state).toBe("complete");
  await page.getByRole("button", { name: "Account menu" }).click();
  await expect(
    page.getByText(/Approved exchanges can inform future replies/),
  ).toBeVisible();
});

test("desktop history moves the conversation without stretching its text", async ({
  page,
  api,
}) => {
  expect(api.messages).toEqual([]);
  await login(page);
  await page.getByRole("button", { name: "Close sidebar" }).click();
  await expect
    .poll(() =>
      page
        .locator(".composer-area")
        .evaluate((element) => element.getAnimations().length),
    )
    .toBeGreaterThan(0);
  await page.locator(".composer-area").evaluate(async (element) => {
    await Promise.all(
      element.getAnimations().map((animation) => animation.finished),
    );
  });
  await expect(
    page.getByRole("button", { name: "Open sidebar" }),
  ).toBeVisible();
  await page.getByRole("button", { name: "Open sidebar" }).click();
  await expect(
    page.getByRole("navigation", { name: "Conversations" }),
  ).toBeVisible();
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.getByRole("button", { name: "Close sidebar" }).click();
  expect(
    await page
      .locator(".composer-area")
      .evaluate((element) => element.getAnimations().length),
  ).toBe(0);
});
