import { expect } from "@playwright/test";
import { test, login, send, delta, done } from "./fixtures";

for (const colorScheme of ["light", "dark"] as const) {
  test(`${colorScheme}: coherent authentication, stable composer, history and readable long content`, async ({
    page,
    api,
  }, info) => {
    await page.emulateMedia({ colorScheme });
    await page.goto("/");
    await expect(
      page.getByRole("link", { name: "Agent-Guard home" }),
    ).toHaveText("Agent-Guard");
    await expect(page.getByLabel("Password", { exact: true })).toBeVisible();
    await expect(
      page.getByRole("button", { name: "Sign in", exact: true }),
    ).toBeDisabled();
    await page.screenshot({
      path: info.outputPath(`${colorScheme}-sign-in.png`),
      fullPage: true,
    });
    await login(page);
    await expect(
      page.getByRole("navigation", { name: "Conversations" }),
    ).toBeVisible();
    await expect(
      page.locator("canvas, .ascii-wordmark, .watercolor-background"),
    ).toHaveCount(0);
    const composer = page.locator(".composer-area");
    const before = await composer.boundingBox();
    await send(page, "What makes an interface feel considered?");
    await expect.poll(() => api.history[0]?.turns[0]?.state).toBe("complete");
    const after = await composer.boundingBox();
    expect(after?.y).toBe(before?.y);
    expect(after?.width).toBe(before?.width);
    await page.getByRole("button", { name: "Close sidebar" }).click();
    await expect(
      page.getByRole("navigation", { name: "Conversations" }),
    ).not.toBeVisible();
    const trigger = page.getByRole("button", { name: "Open sidebar" });
    await expect(trigger.locator("svg rect").first()).toBeVisible();
    await trigger.click();
    await expect(
      page.getByRole("navigation", { name: "Conversations" }),
    ).toBeVisible();
    api.stream = (route) =>
      route.fulfill({
        contentType: "text/event-stream",
        body:
          delta(
            "### A second perspective\n\n" +
              "Readable content deserves room to breathe. ".repeat(80) +
              "\n\n```text\n" +
              "unbroken".repeat(80) +
              "\n```",
          ) + done,
      });
    await send(page, "A second perspective");
    await expect.poll(() => api.history[0]?.turns.length).toBe(2);
    expect(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
    ).toBe(true);
    await page.screenshot({
      path: info.outputPath(`${colorScheme}-conversation.png`),
      fullPage: true,
    });
  });
}

test("the theme follows system changes without reloading or losing the draft", async ({
  page,
  api,
}) => {
  await page.emulateMedia({ colorScheme: "light" });
  await login(page);
  const input = page.getByRole("textbox", { name: "Your message" });
  await input.fill("An unfinished thought");
  const background = () =>
    page.evaluate(
      () => getComputedStyle(document.documentElement).backgroundColor,
    );
  const light = await background();
  await page.emulateMedia({ colorScheme: "dark" });
  await expect.poll(background).not.toBe(light);
  await expect(input).toHaveValue("An unfinished thought");
  expect(api.messages).toEqual([]);
});

test("mobile history keeps keyboard focus inside, then returns it to its trigger", async ({
  page,
  api,
}) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await login(page);
  const trigger = page.getByRole("button", { name: "Open sidebar" });
  await trigger.click();
  await expect(page.locator(".chat-main")).toHaveAttribute("inert", "");
  const account = page.getByRole("button", { name: "Account menu" });
  await account.focus();
  await page.keyboard.press("Tab");
  await expect(
    page.getByRole("link", { name: "Agent-Guard home" }),
  ).toBeFocused();
  await page.keyboard.press("Escape");
  await expect(trigger).toBeFocused();
  await trigger.click();
  await page
    .locator(".sidebar")
    .getByRole("button", { name: "Close sidebar", exact: true })
    .click();
  await expect(trigger).toBeFocused();
  await trigger.click();
  await page
    .locator(".sidebar")
    .getByRole("button", { name: "Close sidebar", exact: true })
    .press("Enter");
  await expect(trigger).toBeFocused();
  await trigger.click();
  await page.locator(".sidebar-scrim").click({ position: { x: 380, y: 400 } });
  await expect(trigger).toBeFocused();
  expect(api.messages).toEqual([]);
  await expect(
    page.getByRole("textbox", { name: "Your message" }),
  ).toBeVisible();
});

test("configuration failure offers a themed recovery state", async ({
  page,
  api,
}) => {
  expect(api.messages).toEqual([]);
  await page.route("**/runtime-config.json", (route) =>
    route.fulfill({ status: 503, json: {} }),
  );
  await page.goto("/");
  await expect(
    page.getByRole("heading", { name: "Workspace unavailable" }),
  ).toBeVisible();
  await expect(page.getByRole("button", { name: "Reload" })).toBeVisible();
  await expect(page.locator(".configuration-error")).toBeVisible();
});
