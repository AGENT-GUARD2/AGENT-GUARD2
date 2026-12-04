import { useEffect, useRef, useState, type FormEvent } from "react";
import { Auth, SessionExpired } from "./auth";
import { readEvents } from "./stream";
import OrbitalSecurity from "./OrbitalSecurity";

type Message = { role: "user" | "assistant"; text: string };
export function Brand() {
  return (
    <a className="brand" href="/" aria-label="AGENT-GUARD home">
      <span>
        AGENT<span className="brand-light">-GUARD</span>
      </span>
    </a>
  );
}
export function App({ auth }: { auth: Auth }) {
  const [ready, setReady] = useState(false),
    [loading, setLoading] = useState(true);
  const [notice, setNotice] = useState("");
  useEffect(() => {
    let active = true;
    auth
      .token()
      .then(() => {
        if (active) setReady(true);
      })
      .catch(() => {})
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [auth]);
  if (loading)
    return (
      <main className="loading" role="status">
        <span className="pixel-loader" aria-hidden="true">{Array.from({ length: 9 }, (_, i) => <i key={i} />)}</span>
        <span>Opening your workspace…</span>
      </main>
    );
  if (ready)
    return (
      <Chat
        auth={auth}
        onLogout={(expired = false) => {
          auth.logout();
          setReady(false);
          setNotice(
            expired
              ? "Your session has expired. Please sign in again."
              : "You have been signed out.",
          );
        }}
      />
    );
  return <Login auth={auth} notice={notice} onReady={() => setReady(true)} />;
}
function Login({
  auth,
  notice,
  onReady,
}: {
  auth: Auth;
  notice: string;
  onReady: () => void;
}) {
  const [mode, setMode] = useState<"login" | "password" | "reset" | "code">(
    "login",
  );
  const [email, setEmail] = useState(""),
    [password, setPassword] = useState(""),
    [code, setCode] = useState("");
  const [error, setError] = useState(""),
    [busy, setBusy] = useState(false);
  const [emailValid, setEmailValid] = useState(false);
  const titles = {
    login: "Welcome back.",
    password: "Make it yours.",
    reset: "Reset your password.",
    code: "Check your inbox.",
  };
  async function submit(event: FormEvent) {
    event.preventDefault();
    if (busy || (mode === "login" && (!emailValid || !password))) return;
    setBusy(true);
    setError("");
    try {
      if (mode === "login") {
        const result = await auth.login(email.trim(), password);
        setPassword("");
        if (result === "password") setMode("password");
        else onReady();
      } else if (mode === "password") {
        await auth.replacePassword(password);
        setPassword("");
        onReady();
      } else if (mode === "reset") {
        await auth.reset(email.trim());
        setMode("code");
      } else {
        await auth.confirmReset(email.trim(), code.trim(), password);
        setPassword("");
        setMode("login");
      }
    } catch (failure) {
      setError(
        failure instanceof Error
          ? failure.message
          : "Unable to sign in. Please try again.",
      );
    } finally {
      setBusy(false);
    }
  }
  return (
    <div className="login-layout">
      <a className="login-brand" href="/" aria-label="AGENT-GUARD home">
          <pre className="ascii-wordmark" aria-hidden="true">{String.raw`    /\      ____    _____    _   _    _____        ____    _   _      /\      ____     ____
   /  \    / ___|  | ____|  | \ | |  |_   _|      / ___|  | | | |    /  \    |  _ \   |  _ \
  / /\ \  | |  _   |  _|    |  \| |    | |       | |  _   | | | |   / /\ \   | |_) |  | | | |
 / ____ \ | |_| |  | |___   | |\  |    | |       | |_| |  | |_| |  / ____ \  |  _ <   | |_| |
/_/    \_\ \____|  |_____|  |_| \_|    |_|        \____|   \___/  /_/    \_\ |_| \_\  |____/`}</pre>
      </a>
      <section className="intro" aria-hidden="true">
        <OrbitalSecurity />
      </section>
      <main className="login-main">
        <div className="login-form">
          <h2>{titles[mode]}</h2>
          {mode !== "login" && (
            <p className="muted">
              {mode === "password"
                ? "Choose a new password to finish setting up your account."
                : mode === "reset"
                  ? "We’ll send a verification code to your email."
                  : "Enter your verification code and choose a new password."}
            </p>
          )}
          {notice && (
            <p role="status" className="notice">
              {notice}
            </p>
          )}
          <form onSubmit={submit}>
            {mode !== "password" && (
              <label>
                Email address
                <input
                  type="email"
                  autoComplete="username"
                  value={email}
                  onChange={(e) => {
                    const valid = e.target.value.trim() !== "" && e.target.validity.valid;
                    setEmail(e.target.value);
                    setEmailValid(valid);
                  }}
                  required
                  disabled={busy || mode === "code"}
                  placeholder="you@company.com"
                />
              </label>
            )}
            {mode === "code" && (
              <label>
                Verification code
                <input
                  autoComplete="one-time-code"
                  inputMode="numeric"
                  value={code}
                  onChange={(e) => setCode(e.target.value)}
                  required
                  disabled={busy}
                />
              </label>
            )}
            {mode !== "reset" && (
              <div
                className={`login-stage ${mode !== "login" || emailValid ? "is-visible" : ""}`}
                inert={mode === "login" && !emailValid}
                aria-hidden={mode === "login" && !emailValid}
              >
                <div>
                  <label>
                    {mode === "login" ? "Password" : "New password"}
                    <input
                      type="password"
                      autoComplete={
                        mode === "login" ? "current-password" : "new-password"
                      }
                      minLength={mode === "login" ? undefined : 12}
                      value={password}
                      onChange={(e) => setPassword(e.target.value)}
                      required
                      disabled={busy || (mode === "login" && !emailValid)}
                    />
                  </label>
                </div>
              </div>
            )}
            {(mode === "password" || mode === "code") && (
              <p className="hint">
                At least 12 characters, with upper and lowercase letters, a
                number, and a symbol.
              </p>
            )}
            {mode === "login" && (
              <button
                className="text-button forgot"
                type="button"
                onClick={() => {
                  setMode("reset");
                  setPassword("");
                  setError("");
                }}
              >
                Forgot password?
              </button>
            )}
            {error && (
              <p className="error" role="alert">
                {error}
              </p>
            )}
            <div
              className={`login-stage ${mode !== "login" || (emailValid && password) ? "is-visible" : ""}`}
              inert={mode === "login" && (!emailValid || !password)}
              aria-hidden={mode === "login" && (!emailValid || !password)}
            >
              <div>
                <button
                  className="primary full"
                  disabled={busy || (mode === "login" && (!emailValid || !password))}
                >
                  {busy
                    ? "Please wait…"
                    : mode === "login"
                      ? "Sign in"
                      : mode === "reset"
                        ? "Send reset code"
                        : mode === "password"
                          ? "Set password & continue"
                          : "Reset password"}
                </button>
              </div>
            </div>
            {mode !== "login" && (
              <button
                type="button"
                className="text-button full"
                disabled={busy}
                onClick={() => {
                  setMode("login");
                  setPassword("");
                  setError("");
                }}
              >
                Back to sign in
              </button>
            )}
          </form>
        </div>
      </main>
    </div>
  );
}
function Chat({
  auth,
  onLogout,
}: {
  auth: Auth;
  onLogout: (expired?: boolean) => void;
}) {
  const [messages, setMessages] = useState<Message[]>([]),
    [input, setInput] = useState("");
  const [busy, setBusy] = useState(false),
    [status, setStatus] = useState("");
  const controller = useRef<AbortController | null>(null),
    generation = useRef(0),
    bottom = useRef<HTMLDivElement>(null),
    composer = useRef<HTMLTextAreaElement>(null);
  function stop(clear = false) {
    generation.current++;
    controller.current?.abort();
    controller.current = null;
    setBusy(false);
    setStatus(clear ? "" : "Generation stopped.");
    if (clear) {
      setMessages([]);
      setInput("");
    }
  }
  useEffect(
    () => () => {
      generation.current++;
      controller.current?.abort();
    },
    [],
  );
  useEffect(() => {
    bottom.current?.scrollIntoView?.({ block: "end" });
  }, [messages]);
  async function send(event: FormEvent) {
    event.preventDefault();
    const message = input.trim();
    if (busy || !message || Array.from(input).length > 4000) return;
    const id = ++generation.current;
    const abort = new AbortController();
    controller.current = abort;
    setMessages((current) => [
      ...current,
      { role: "user", text: message },
      { role: "assistant", text: "" },
    ]);
    setInput("");
    setBusy(true);
    setStatus("Preparing a demonstration reply…");
    try {
      const token = await auth.token();
      if (id !== generation.current) return;
      const response = await fetch("/api/v1/chat/messages/stream", {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: token },
        body: JSON.stringify({ message }),
        signal: abort.signal,
      });
      if (response.status === 401 || response.status === 403)
        throw new SessionExpired();
      if (
        !response.ok ||
        !response.body ||
        !response.headers.get("content-type")?.includes("text/event-stream")
      )
        throw new Error("Request failed");
      await readEvents(response.body, (text) => {
        if (id === generation.current) {
          setStatus("Receiving demonstration reply…");
          setMessages((current) =>
            current.map((item, index) =>
              index === current.length - 1
                ? { ...item, text: item.text + text }
                : item,
            ),
          );
        }
      });
      if (id === generation.current) setStatus("Demonstration reply complete.");
    } catch (error) {
      if (id !== generation.current) return;
      if (error instanceof SessionExpired) {
        stop(true);
        onLogout(true);
      } else setStatus("Response interrupted. Please try again.");
    } finally {
      if (id === generation.current) {
        setBusy(false);
        controller.current = null;
        composer.current?.focus();
      }
    }
  }
  return (
    <div className="workspace">
      <header>
        <Brand />
        <span className="demo-tag">Demonstration</span>
        <div className="header-actions">
          <button
            className="secondary"
            onClick={() => {
              stop(true);
              composer.current?.focus();
            }}
          >
            New conversation
          </button>
          <button
            className="text-button"
            onClick={() => {
              stop(true);
              onLogout();
            }}
          >
            Log out
          </button>
        </div>
      </header>
      <main className="chat-main">
        <section
          className={`conversation ${messages.length ? "" : "empty"}`}
          aria-label="Conversation"
        >
          {messages.length === 0 ? (
            <div className="empty-copy">
              <span className="workspace-mark" aria-hidden="true">
                <svg width="36" height="36" viewBox="0 0 36 36" fill="none">
                  <path
                    d="M8 9h20v15H17l-7 5v-5H8Z"
                    stroke="currentColor"
                    strokeWidth="1.5"
                  />
                  <path
                    d="M13 14h10M13 19h7"
                    stroke="currentColor"
                    strokeWidth="1.5"
                  />
                </svg>
              </span>
              <h1>What’s on your mind?</h1>
              <p>
                A fresh conversation starts here.
                <br />
                Send a message to try the demonstration.
              </p>
              <button
                className="suggestion"
                onClick={() => {
                  setInput("What can I explore in this workspace?");
                  composer.current?.focus();
                }}
              >
                What can I explore here?
              </button>
            </div>
          ) : (
            messages.map((message, index) => (
              <article className={`message ${message.role}`} key={index}>
                <h2>
                  {message.role === "user" ? "You" : "AGENT-GUARD"}
                  {message.role === "assistant" && <span>Demo response</span>}
                </h2>
                <p>
                  {message.text ||
                    (busy ? "Preparing a reply…" : "No reply received.")}
                </p>
              </article>
            ))
          )}
          <div ref={bottom} />
        </section>
        <div className="composer-area">
          <p className="stream-status" role="status">
            {status}
          </p>
          <form className="composer" onSubmit={send}>
            <label className="sr-only" htmlFor="message">
              Your message
            </label>
            <textarea
              id="message"
              ref={composer}
              placeholder="Write a message…"
              value={input}
              onChange={(e) => setInput(e.target.value)}
              onKeyDown={(e) => {
                if (
                  e.key === "Enter" &&
                  !e.shiftKey &&
                  !e.nativeEvent.isComposing
                ) {
                  e.preventDefault();
                  e.currentTarget.form?.requestSubmit();
                }
              }}
              rows={3}
            />
            <div className="composer-toolbar">
              <span className={Array.from(input).length > 4000 ? "error" : ""}>
                {Array.from(input).length.toLocaleString()} / 4,000
              </span>
              {busy ? (
                <button
                  type="button"
                  className="secondary"
                  onClick={() => stop()}
                >
                  Stop generation
                </button>
              ) : (
                <button
                  className="primary"
                  disabled={!input.trim() || Array.from(input).length > 4000}
                >
                  Send message
                </button>
              )}
            </div>
          </form>
          <p className="privacy-note">
            Demo replies only. Conversations are kept in memory and cleared when
            you leave.
          </p>
        </div>
      </main>
    </div>
  );
}
