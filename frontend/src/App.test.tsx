import {
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { App } from "./App";
import { Auth, SessionExpired } from "./auth";
import userEvent from "@testing-library/user-event";
vi.mock("./OrbitalSecurity", () => ({ default: () => null }));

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
it("renders reply text safely, clears conversations, and logs out", async () => {
  const auth = service();
  const bytes = new TextEncoder().encode(
    'event: delta\ndata: {"text":"<img src=x onerror=alert(1)>"}\n\nevent: done\ndata: {}\n\n',
  );
  vi.stubGlobal(
    "fetch",
    vi.fn().mockResolvedValue({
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
  );
  const { container } = render(<App auth={auth} />);
  await screen.findByText("What’s on your mind?");
  fireEvent.change(screen.getByLabelText("Your message"), {
    target: { value: "hello" },
  });
  fireEvent.click(screen.getByRole("button", { name: "Send message" }));
  await screen.findByText("<img src=x onerror=alert(1)>");
  expect(container.querySelector("img")).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: "New conversation" }));
  expect(screen.queryByText("hello")).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: "Log out" }));
  await screen.findByText("Welcome back.");
  expect(auth.logout).toHaveBeenCalled();
});
it("enforces input limits and stops generation", async () => {
  vi.stubGlobal(
    "fetch",
    vi.fn(
      (_url, options) =>
        new Promise((_resolve, reject) =>
          options.signal.addEventListener("abort", () =>
            reject(new DOMException("Aborted", "AbortError")),
          ),
        ),
    ),
  );
  render(<App auth={service()} />);
  await screen.findByText("What’s on your mind?");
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
  await waitFor(() => expect(fetch).toHaveBeenCalled());
  fireEvent.click(screen.getByRole("button", { name: "Stop generation" }));
  await screen.findByText("Generation stopped.");
});
it("clears chat and returns to login after authorization expires", async () => {
  vi.stubGlobal("fetch", vi.fn().mockResolvedValue({ status: 401 }));
  render(<App auth={service()} />);
  await screen.findByText("What’s on your mind?");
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
  await user.type(screen.getByLabelText("Password"), "temporary{Enter}");
  await screen.findByText("What’s on your mind?");
});

it("reveals and collapses login fields as their prerequisites change", async () => {
  render(<App auth={service(false)} />);
  await screen.findByText("Welcome back.");
  const email = screen.getByLabelText("Email address");
  const password = screen.getByLabelText("Password") as HTMLInputElement;
  expect(password.disabled).toBe(true);
  expect(password.closest(".login-stage")?.getAttribute("aria-hidden")).toBe("true");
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
  expect(password.closest(".login-stage")?.getAttribute("aria-hidden")).toBe("true");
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
