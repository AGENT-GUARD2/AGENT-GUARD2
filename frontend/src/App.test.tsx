import {
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { App } from "./App";
import { Auth, SessionExpired } from "./auth";
import userEvent from "@testing-library/user-event";
vi.mock("./OrbitalSecurity", () => ({ default: () => null }));
vi.mock("./WatercolorBackground", () => ({ default: () => null }));
vi.mock("./components/ui/dotm-square-5", () => ({
  DotmSquare5: () => <span data-testid="prism-sweep" />,
}));
vi.mock("./components/ui/dotm-square-4", () => ({
  DotmSquare4: () => <span data-testid="twin-orbit" />,
}));
vi.mock("./components/ui/dotm-square-11", () => ({
  DotmSquare11: () => <span data-testid="echo-ring" />,
}));
vi.mock("./components/ui/dotm-square-12", () => ({
  DotmSquare12: () => <span data-testid="origin-wave" />,
}));
vi.mock("./components/ui/dotm-square-14", () => ({
  DotmSquare14: () => <span data-testid="prism-bloom" />,
}));
const identityResponse = () => ({
  ok: true,
  status: 200,
  json: async () => ({ id: "test-user" }),
});
beforeEach(() => {
  localStorage.clear();
  vi.stubGlobal("fetch", vi.fn().mockResolvedValue(identityResponse()));
});

const service = (signedIn = true) =>
  ({
    token: vi
      .fn()
      .mockImplementation(() =>
        signedIn
          ? Promise.resolve("token")
          : Promise.reject(new SessionExpired()),
      ),
    logout: vi.fn(),
    login: vi.fn().mockResolvedValue("ready"),
  }) as unknown as Auth;
afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});
it("shows login and initial password replacement", async () => {
  const auth = service(false);
  vi.mocked(auth.login).mockResolvedValue("password");
  render(<App auth={auth} />);
  await screen.findByText("Welcome back.");
  fireEvent.change(screen.getByLabelText("Email address"), {
    target: { value: "user@example.invalid" },
  });
  fireEvent.change(screen.getByLabelText("Password"), {
    target: { value: "temporary" },
  });
  fireEvent.click(screen.getByRole("button", { name: "Sign in" }));
  await screen.findByText("Make it yours.");
});
it("grows and shrinks the composer as its content changes", async () => {
  render(<App auth={service()} />);
  const input = (await screen.findByLabelText(
    "Your message",
  )) as HTMLTextAreaElement;
  Object.defineProperty(input, "scrollHeight", {
    configurable: true,
    get: () => (input.value ? 96 : 24),
  });
  fireEvent.change(input, { target: { value: "A longer message" } });
  expect(input.style.height).toBe("96px");
  fireEvent.change(input, { target: { value: "" } });
  expect(input.style.height).toBe("24px");
});
it("generates the same account avatar for the same user", async () => {
  const first = render(<App auth={service()} />);
  await screen.findByRole("heading", { name: "What’s on your mind?" });
  await userEvent.click(screen.getByRole("button", { name: "Open sidebar" }));
  await waitFor(() =>
    expect(
      screen
        .getByRole("button", { name: "Account menu" })
        .querySelector("svg metadata"),
    ).toBeTruthy(),
  );
  const avatar = screen.getByRole("button", { name: "Account menu" }).innerHTML;
  first.unmount();
  render(<App auth={service()} />);
  await screen.findByRole("heading", { name: "What’s on your mind?" });
  await userEvent.click(screen.getByRole("button", { name: "Open sidebar" }));
  await waitFor(() =>
    expect(screen.getByRole("button", { name: "Account menu" }).innerHTML).toBe(
      avatar,
    ),
  );
});
it("renders reply text safely, clears conversations, and logs out", async () => {
  const auth = service();
  const bytes = new TextEncoder().encode(
    'event: delta\ndata: {"text":"<img src=x onerror=alert(1)>"}\n\nevent: done\ndata: {}\n\n',
  );
  vi.stubGlobal(
    "fetch",
    vi.fn().mockImplementation((url) =>
      url === "/api/v1/me"
        ? Promise.resolve(identityResponse())
        : Promise.resolve({
            ok: true,
            status: 200,
            headers: new Headers({ "content-type": "text/event-stream" }),
            body: new ReadableStream({
              start(c) {
                c.enqueue(bytes);
                c.close();
              },
            }),
          }),
    ),
  );
  const { container } = render(<App auth={auth} />);
  await screen.findByRole("heading", { name: "What’s on your mind?" });
  await waitFor(() => expect(fetch).toHaveBeenCalled());
  fireEvent.change(screen.getByLabelText("Your message"), {
    target: { value: "hello" },
  });
  fireEvent.click(screen.getByRole("button", { name: "Send message" }));
  await screen.findByText("<img src=x onerror=alert(1)>");
  expect(container.querySelector(".message.assistant img")).toBeNull();
  expect(screen.getByRole("heading", { name: "Response" })).toBeTruthy();
  expect(screen.queryByRole("heading", { name: /AGENT-GUARD/ })).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: "Open sidebar" }));
  fireEvent.click(screen.getByRole("button", { name: "New conversation" }));
  expect(
    screen.getByRole("heading", { name: "What’s on your mind?" }),
  ).toBeTruthy();
  expect(screen.getByRole("button", { name: "hello" })).toBeTruthy();
  await userEvent.click(screen.getByRole("button", { name: "Account menu" }));
  await userEvent.click(
    await screen.findByRole("menuitem", { name: "Log out" }),
  );
  await screen.findByText("Welcome back.");
  expect(auth.logout).toHaveBeenCalled();
});
it("enforces input limits and stops generation", async () => {
  vi.stubGlobal(
    "fetch",
    vi.fn((url, options) =>
      url === "/api/v1/me"
        ? Promise.resolve(identityResponse())
        : new Promise((_resolve, reject) =>
            options.signal.addEventListener("abort", () =>
              reject(new DOMException("Aborted", "AbortError")),
            ),
          ),
    ),
  );
  render(<App auth={service()} />);
  await screen.findByRole("heading", { name: "What’s on your mind?" });
  await waitFor(() => expect(fetch).toHaveBeenCalled());
  fireEvent.change(screen.getByLabelText("Your message"), {
    target: { value: "a".repeat(4001) },
  });
  expect(
    (screen.getByRole("button", { name: "Send message" }) as HTMLButtonElement)
      .disabled,
  ).toBe(true);
  fireEvent.change(screen.getByLabelText("Your message"), {
    target: { value: "hello" },
  });
  fireEvent.click(screen.getByRole("button", { name: "Send message" }));
  await screen.findByRole("button", { name: "Stop generation" });
  fireEvent.click(screen.getByRole("button", { name: "Stop generation" }));
  expect(
    (await screen.findAllByText("Generation stopped.")).length,
  ).toBeGreaterThan(0);
});
it("rotates response loaders on successive requests", async () => {
  vi.stubGlobal(
    "fetch",
    vi.fn((url, options) =>
      url === "/api/v1/me"
        ? Promise.resolve(identityResponse())
        : new Promise((_resolve, reject) =>
            options.signal.addEventListener("abort", () =>
              reject(new DOMException("Aborted", "AbortError")),
            ),
          ),
    ),
  );
  render(<App auth={service()} />);
  const input = await screen.findByLabelText("Your message");
  await waitFor(() => expect(fetch).toHaveBeenCalled());
  for (const loader of [
    "prism-sweep",
    "twin-orbit",
    "echo-ring",
    "origin-wave",
    "prism-bloom",
    "prism-sweep",
  ]) {
    fireEvent.change(input, { target: { value: "hello" } });
    fireEvent.click(screen.getByRole("button", { name: "Send message" }));
    expect(await screen.findByTestId(loader)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Stop generation" }));
    await waitFor(() => expect(screen.queryByTestId(loader)).toBeNull());
  }
});
it("clears chat and returns to login after authorization expires", async () => {
  vi.stubGlobal(
    "fetch",
    vi
      .fn()
      .mockImplementation((url) =>
        Promise.resolve(
          url === "/api/v1/me" ? identityResponse() : { status: 401 },
        ),
      ),
  );
  render(<App auth={service()} />);
  await screen.findByRole("heading", { name: "What’s on your mind?" });
  await waitFor(() => expect(fetch).toHaveBeenCalled());
  fireEvent.change(screen.getByLabelText("Your message"), {
    target: { value: "hello" },
  });
  fireEvent.click(screen.getByRole("button", { name: "Send message" }));
  await screen.findByText("Your session has expired. Please sign in again.");
  expect(screen.queryByText("hello")).toBeNull();
});

it("supports keyboard access to login fields and submission", async () => {
  const auth = service(false);
  const user = userEvent.setup();
  render(<App auth={auth} />);
  await screen.findByText("Welcome back.");
  await user.tab();
  await user.tab();
  expect(document.activeElement).toBe(screen.getByLabelText("Email address"));
  await user.type(
    screen.getByLabelText("Email address"),
    "user@example.invalid",
  );
  await user.tab();
  expect(document.activeElement).toBe(screen.getByLabelText("Password"));
  vi.mocked(auth.token).mockResolvedValue("token");
  await user.type(screen.getByLabelText("Password"), "temporary{Enter}");
  await screen.findByRole("heading", { name: "What’s on your mind?" });
});

it("reveals and collapses login fields as their prerequisites change", async () => {
  render(<App auth={service(false)} />);
  await screen.findByText("Welcome back.");
  const email = screen.getByLabelText("Email address");
  const password = screen.getByLabelText("Password") as HTMLInputElement;
  expect(password.disabled).toBe(true);
  expect(password.closest(".login-stage")?.getAttribute("aria-hidden")).toBe(
    "true",
  );
  expect(screen.queryByRole("button", { name: "Sign in" })).toBeNull();
  fireEvent.change(email, { target: { value: "incomplete" } });
  expect(password.disabled).toBe(true);
  fireEvent.change(email, { target: { value: "user@example.invalid" } });
  expect(password.disabled).toBe(false);
  expect(screen.queryByRole("button", { name: "Sign in" })).toBeNull();
  fireEvent.change(password, { target: { value: "secret" } });
  expect(screen.getByRole("button", { name: "Sign in" })).toBeTruthy();
  fireEvent.change(password, { target: { value: "" } });
  expect(screen.queryByRole("button", { name: "Sign in" })).toBeNull();
  fireEvent.change(email, { target: { value: "" } });
  expect(password.disabled).toBe(true);
  expect(password.closest(".login-stage")?.getAttribute("aria-hidden")).toBe(
    "true",
  );
});

it("keeps password recovery available before entering an email", async () => {
  render(<App auth={service(false)} />);
  await screen.findByText("Welcome back.");
  fireEvent.click(screen.getByRole("button", { name: "Forgot password?" }));
  expect(screen.getByText("Reset your password.")).toBeTruthy();
  expect(screen.getByRole("button", { name: "Send reset code" })).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Back to sign in" }));
  expect(screen.queryByRole("button", { name: "Sign in" })).toBeNull();
});

it("restores history and opens simulated details for an earlier turn", async () => {
  localStorage.setItem(
    "agent-guard:history:v1:test-user",
    JSON.stringify([
      {
        id: "c1",
        title: "Previous chat",
        turns: [
          {
            id: "t1",
            prompt: "Earlier prompt",
            reply: "Earlier reply",
            state: "complete",
            stage: 3,
          },
        ],
      },
    ]),
  );
  render(<App auth={service()} />);
  fireEvent.click(await screen.findByRole("button", { name: "Open sidebar" }));
  fireEvent.click(await screen.findByRole("button", { name: "Previous chat" }));
  expect(screen.getByText("Earlier reply")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "View simulated flow" }));
  expect(screen.getByText("Simulated activity")).toBeTruthy();
  expect(
    screen.queryByRole("button", { name: "Open prompt monitor" }),
  ).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: /Safety checks/ }));
  expect(
    screen.getByText(/No guardrail or policy validation is connected/),
  ).toBeTruthy();
  await userEvent.click(
    screen.getByRole("button", { name: "Actions for Previous chat" }),
  );
  await userEvent.click(
    await screen.findByRole("menuitem", { name: "Delete" }),
  );
  expect(screen.queryByText("Earlier reply")).toBeNull();
  expect(
    JSON.parse(localStorage.getItem("agent-guard:history:v1:test-user")!),
  ).toEqual([]);
});

it("renames conversations and preserves the saved title when editing is cancelled or empty", async () => {
  localStorage.setItem(
    "agent-guard:history:v1:test-user",
    JSON.stringify([{ id: "c1", title: "Previous chat", turns: [] }]),
  );
  const user = userEvent.setup();
  render(<App auth={service()} />);
  await user.click(await screen.findByRole("button", { name: "Open sidebar" }));
  await user.click(
    await screen.findByRole("button", { name: "Previous chat" }),
  );
  await user.click(
    screen.getByRole("button", { name: "Actions for Previous chat" }),
  );
  await user.click(await screen.findByRole("menuitem", { name: "Rename" }));
  const name = screen.getByRole("textbox", { name: "Conversation name" });
  await user.clear(name);
  await user.type(name, "  Project notes  {Enter}");
  expect(screen.getByRole("button", { name: "Project notes" })).toBeTruthy();
  expect(
    JSON.parse(localStorage.getItem("agent-guard:history:v1:test-user")!)[0]
      .title,
  ).toBe("Project notes");
  await user.click(
    screen.getByRole("button", { name: "Actions for Project notes" }),
  );
  await user.click(await screen.findByRole("menuitem", { name: "Rename" }));
  await user.clear(screen.getByRole("textbox", { name: "Conversation name" }));
  await user.keyboard("{Enter}");
  expect(screen.getByRole("button", { name: "Project notes" })).toBeTruthy();
  await user.click(
    screen.getByRole("button", { name: "Actions for Project notes" }),
  );
  await user.click(await screen.findByRole("menuitem", { name: "Rename" }));
  await user.clear(screen.getByRole("textbox", { name: "Conversation name" }));
  await user.keyboard("{Escape}");
  expect(screen.getByRole("button", { name: "Project notes" })).toBeTruthy();
});

it("keeps a reply visible and reports when browser storage fails", async () => {
  vi.stubGlobal(
    "fetch",
    vi.fn().mockImplementation((url) =>
      url === "/api/v1/me"
        ? Promise.resolve(identityResponse())
        : Promise.resolve({
            ok: true,
            status: 200,
            headers: new Headers({ "content-type": "text/event-stream" }),
            body: new ReadableStream({
              start(c) {
                c.enqueue(
                  new TextEncoder().encode(
                    'event: delta\ndata: {"text":"reply"}\n\nevent: done\ndata: {}\n\n',
                  ),
                );
                c.close();
              },
            }),
          }),
    ),
  );
  const storage = vi
    .spyOn(Storage.prototype, "setItem")
    .mockImplementation(() => {
      throw new Error("storage full");
    });
  render(<App auth={service()} />);
  await screen.findByRole("heading", { name: "What’s on your mind?" });
  await waitFor(() => expect(fetch).toHaveBeenCalled());
  fireEvent.change(screen.getByLabelText("Your message"), {
    target: { value: "hello" },
  });
  fireEvent.click(screen.getByRole("button", { name: "Send message" }));
  expect(await screen.findByText("reply")).toBeTruthy();
  expect(screen.getByText(/History could not be saved/)).toBeTruthy();
  storage.mockRestore();
});
