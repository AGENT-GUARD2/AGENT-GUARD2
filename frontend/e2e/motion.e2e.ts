import { expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { test, login, send } from "./fixtures";

test("metal and glass work under the retained custom Content Security Policy", async ({
  page,
  api,
}) => {
  expect(api.messages).toEqual([]);
  // The live distribution uses managed headers; also verify compatibility with the retained custom CSP.
  const policy = readFileSync("../infra/frontend.tf", "utf8")
    .match(/content_security_policy = "([^"]+)"/)?.[1]
    .replace("${var.region}", "eu-west-3");
  if (!policy)
    throw new Error("Retained custom Content Security Policy missing");
  await page.addInitScript(() => {
    const state = window as Window & { policyViolations?: string[] };
    state.policyViolations = [];
    document.addEventListener("securitypolicyviolation", (event) =>
      state.policyViolations?.push(event.violatedDirective),
    );
  });
  await page.route("http://127.0.0.1:4173/", async (route) => {
    const response = await route.fetch();
    await route.fulfill({
      response,
      headers: { ...response.headers(), "Content-Security-Policy": policy },
    });
  });
  await login(page);
  const canvas = page.locator(".empty-emblem canvas.metal-fx-canvas");
  await expect(canvas).toBeVisible({ timeout: 15000 });
  const first = await canvas.evaluate((element) =>
    (element as HTMLCanvasElement).toDataURL(),
  );
  await expect
    .poll(() =>
      canvas.evaluate((element) => (element as HTMLCanvasElement).toDataURL()),
    )
    .not.toBe(first);
  await page.getByRole("button", { name: "Account menu" }).click();
  const menu = page.getByRole("menu");
  await expect(menu.getByRole("menuitem", { name: "Log out" })).toBeVisible();
  await expect(menu.locator(":scope > canvas")).toBeVisible({ timeout: 15000 });
  await expect
    .poll(
      () => menu.evaluate((el) => el.style.getPropertyValue("--glass-out")),
      { timeout: 15000 },
    )
    .toBe("1.000");
  await expect(menu).not.toHaveAttribute("data-glass-off");
  await page.keyboard.press("Escape");
  await expect(menu).toBeHidden();
  await expect(
    page.getByRole("button", { name: "Account menu" }),
  ).toBeFocused();
  expect(
    await page.evaluate(
      () =>
        (window as Window & { policyViolations?: string[] }).policyViolations,
    ),
  ).toEqual([]);
  await page.emulateMedia({ forcedColors: "active" });
  await page.getByRole("button", { name: "Account menu" }).focus();
  await expect(page.getByRole("button", { name: "Account menu" })).toHaveCSS(
    "outline-style",
    "solid",
  );
});

test("the silver star animates, then freezes for reduced motion", async ({
  page,
  api,
}) => {
  expect(api.messages).toEqual([]);
  await login(page);
  const star = page.locator(".empty-emblem .metal-fx-root");
  const canvas = star.locator("canvas.metal-fx-canvas");
  await expect(canvas).toBeVisible({ timeout: 15000 });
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
