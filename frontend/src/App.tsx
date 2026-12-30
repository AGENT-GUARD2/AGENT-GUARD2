import { useCallback, useEffect, useState, type FormEvent } from "react";
import { Auth } from "./auth";
import Chat from "./Chat";
import { Dotm3x3_6 } from "./components/ui/dotm-3x3-6";

export function Brand() {
  return (
    <a className="brand" href="/" aria-label="Agent-Guard home">
      Agent<span>-Guard</span>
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
  const logout = useCallback(
    (expired = false) => {
      auth.logout();
      setReady(false);
      setNotice(
        expired
          ? "Your session has expired. Please sign in again."
          : "You have been signed out.",
      );
    },
    [auth],
  );
  if (loading)
    return (
      <main className="loading" role="status">
        <Dotm3x3_6
          size={24}
          dotSize={3}
          color="currentColor"
          ariaLabel="Loading workspace"
        />
        <span>Opening your workspace…</span>
      </main>
    );
  if (ready) return <Chat auth={auth} onLogout={logout} />;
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
    login: "Welcome back",
    password: "Make it yours",
    reset: "Reset your password",
    code: "Check your inbox",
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
      <header className="login-brand">
        <Brand />
      </header>
      <main className="login-main">
        <div className="login-form">
          <h1>{titles[mode]}</h1>
          {mode === "login" && (
            <p className="login-description">
              Your thoughts. A fresh perspective.
            </p>
          )}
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
                    const valid =
                      e.target.value.trim() !== "" && e.target.validity.valid;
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
              <div className="login-stage">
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
                      disabled={busy}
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
                disabled={busy}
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
            <div className="login-stage">
              <div>
                <button
                  className="primary full"
                  disabled={
                    busy || (mode === "login" && (!emailValid || !password))
                  }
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
      <footer className="login-footer">
        A considered space for conversation<span>Access by invitation</span>
      </footer>
    </div>
  );
}
