import { createRoot } from "react-dom/client";
import { App } from "./App";
import { Auth, type Config } from "./auth";
import "./style.css";
const rootElement = document.getElementById("root");
if (!rootElement) throw new Error("Workspace root missing");
const root = createRoot(rootElement);
fetch("/runtime-config.json", { cache: "no-store" })
  .then(async (response) => {
    if (!response.ok) throw new Error("Configuration unavailable");
    const config = (await response.json()) as Config;
    if (!config.region || !config.userPoolId || !config.clientId)
      throw new Error("Configuration incomplete");
    root.render(<App auth={new Auth(config)} />);
  })
  .catch(() =>
    root.render(
      <main className="configuration-error">
        <h1>Workspace unavailable</h1>
        <p>
          Configuration could not be loaded. Please reload or contact your
          administrator.
        </p>
        <button className="primary" onClick={() => location.reload()}>
          Reload
        </button>
      </main>,
    ),
  );
