import { compileScreen, type ComponentImport } from "../../../web/playground/authoring";
import React, { useCallback, useEffect, useId, useRef, useState } from "react";
import useBaseUrl from "@docusaurus/useBaseUrl";

type DemoDocument = {
  source: string;
  editorSource: string;
  definitions: string;
  imports?: ComponentImport[];
  data: Record<string, unknown>;
  origin?: string;
};
type Draft = { source: string; data: string; definitions: string };
export type ReloDemoProps = {
  example?: string;
  title?: string;
  height?: number;
  initialDraft?: Draft;
  playground?: boolean;
};

function randomToken(): string {
  // getRandomValues is available before a custom domain has an HTTPS certificate.
  return crypto.getRandomValues(new Uint32Array(4)).join("-");
}

export default function ReloDemo({
  example = "hello",
  title = "Make it yours",
  height = 410,
  initialDraft,
  playground = false,
}: ReloDemoProps) {
  const root = useBaseUrl("/");
  const editorId = useId();
  const host = useRef<HTMLDivElement>(null);
  const frame = useRef<HTMLIFrameElement>(null);
  const [active, setActive] = useState(false);
  const [original, setOriginal] = useState<DemoDocument>();
  const [source, setSource] = useState("");
  const [data, setData] = useState("{}");
  const [definitions, setDefinitions] = useState("");
  const [tab, setTab] = useState<"xml" | "data" | "definitions">("xml");
  const [theme, setTheme] = useState("light");
  const [motion, setMotion] = useState("system");
  const [direction, setDirection] = useState("ltr");
  const [width, setWidth] = useState("100%");
  const [status, setStatus] = useState("Ready to explore");
  const [error, setError] = useState("");
  const [logs, setLogs] = useState<string[]>([]);
  const [copied, setCopied] = useState(false);
  const [frameUrl, setFrameUrl] = useState("");
  const [resetCount, setResetCount] = useState(0);
  const channel = useRef({ nonce: "", generation: 0, ready: false });
  const current = useRef({
    source,
    data,
    definitions,
    imports: original?.imports ?? [],
    theme,
    motion,
    direction,
  });
  current.current = { source, data, definitions, imports: original?.imports ?? [], theme, motion, direction };

  useEffect(() => {
    if (!host.current) return;
    const observer = new IntersectionObserver(
      (entries) => {
        if (entries.some((entry) => entry.isIntersecting)) {
          setActive(true);
          observer.disconnect();
        }
      },
      { rootMargin: "160px" },
    );
    observer.observe(host.current);
    return () => observer.disconnect();
  }, []);

  useEffect(() => {
    if (!active) return;
    const controller = new AbortController();
    setError("");
    setStatus("Loading example…");
    setOriginal(undefined);
    channel.current.ready = false;
    setFrameUrl("");
    fetch(`${root}demos/${example}.json`, { signal: controller.signal })
      .then((response) => {
        if (!response.ok)
          throw new Error(
            "Example could not be loaded. Try reloading the page.",
          );
        return response.json();
      })
      .then((document: DemoDocument) => {
        setOriginal(document);
        setSource(initialDraft?.source ?? document.editorSource);
        setData(initialDraft?.data ?? JSON.stringify(document.data, null, 2));
        setDefinitions(initialDraft?.definitions ?? document.definitions);
        setLogs([]);
      })
      .catch((error) => {
        if (!controller.signal.aborted) {
          setStatus("Example unavailable");
          setError(error.message);
        }
      });
    return () => controller.abort();
  }, [active, example, root, initialDraft]);

  const run = useCallback((reset = false) => {
    const state = channel.current;
    if (!state.ready || !frame.current?.contentWindow) return;
    const draft = current.current;
    state.generation++;
    setStatus("Checking…");
    frame.current.contentWindow.postMessage(
      {
        channel: "relo-playground",
        version: 1,
        nonce: state.nonce,
        type: "update",
        generation: state.generation,
        source: draft.source,
        definitions: draft.definitions,
        imports: draft.imports,
        dataText: draft.data,
        reset,
        theme: draft.theme,
        motion: draft.motion,
        direction: draft.direction,
      },
      "*",
    );
  }, []);

  useEffect(() => {
    if (!original) return;
    const state = { nonce: randomToken(), generation: 0, ready: false };
    channel.current = state;
    const url = new URL(`${root}demo-runtime/preview.html`, location.origin);
    url.searchParams.set("nonce", state.nonce);
    url.searchParams.set("parentOrigin", location.origin);
    setStatus("Loading engine…");
    setFrameUrl(url.href);
    const timer = window.setTimeout(() => {
      if (!state.ready) {
        setStatus("Preview unavailable");
        setError("The engine did not load. Reset to try again.");
      }
    }, 15000);
    function receive(event: MessageEvent) {
      const value = event.data;
      if (
        event.source !== frame.current?.contentWindow ||
        event.origin !== "null" ||
        !value ||
        value.channel !== "relo-playground" ||
        value.version !== 1 ||
        value.nonce !== state.nonce
      )
        return;
      if (value.type === "ready") {
        window.clearTimeout(timer);
        state.ready = true;
        run(true);
        return;
      }
      if (value.generation !== state.generation) return;
      if (value.type === "rendered") {
        setError("");
        setStatus("Live preview");
      }
      if (value.type === "error") {
        setStatus("Last valid preview");
        setError(
          `${value.code}: ${value.message}${value.location ? ` · ${value.location}` : ""}`,
        );
      }
      if (value.type === "log")
        setLogs((previous) => [
          ...previous.slice(-19),
          JSON.stringify(value.value).slice(0, 2000),
        ]);
    }
    window.addEventListener("message", receive);
    return () => {
      window.clearTimeout(timer);
      state.ready = false;
      window.removeEventListener("message", receive);
    };
  }, [original, resetCount, root, run]);

  useEffect(() => {
    const timer = window.setTimeout(() => run(), 300);
    return () => window.clearTimeout(timer);
  }, [source, data, definitions, theme, motion, direction, run]);

  function reset() {
    if (!original) {
      setActive(false);
      window.setTimeout(() => setActive(true), 0);
      return;
    }
    setSource(original.editorSource);
    setData(JSON.stringify(original.data, null, 2));
    setDefinitions(original.definitions);
    setLogs([]);
    setError("");
    setResetCount((value) => value + 1);
  }
  async function copy() {
    try {
      await navigator.clipboard.writeText(
        tab === "xml" ? source : tab === "data" ? data : definitions,
      );
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      setError(
        "Clipboard access is unavailable. Select the editor text to copy it.",
      );
    }
  }
  function openPlayground() {
    try {
      const key = randomToken();
      sessionStorage.setItem(
        `relo-draft-${key}`,
        JSON.stringify({ source, data, definitions }),
      );
      location.assign(
        `${root}playground/?example=${encodeURIComponent(example)}#draft=${key}`,
      );
    } catch {
      setError(
        "Browser storage is unavailable. Download the document to keep your changes.",
      );
    }
  }
  function download() {
    try {
      const compiled = compileScreen(source, definitions, original?.imports ?? []);
      JSON.parse(data);
      const url = URL.createObjectURL(
        new Blob(
          [`{"format":1,"source":${JSON.stringify(compiled)},"data":${data}}`],
          { type: "application/json" },
        ),
      );
      const link = document.createElement("a");
      link.href = url;
      link.download = `${example}.json`;
      link.click();
      window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    } catch (error) {
      setError(error instanceof Error ? error.message : "Document could not be downloaded.");
    }
  }

  const tabs = [
    { id: "xml" as const, label: "Screen.xml" },
    ...(playground || (original && Object.keys(original.data).length > 0)
      ? [{ id: "data" as const, label: "Data.json" }]
      : []),
    ...(original?.definitions
      ? [{ id: "definitions" as const, label: "Definitions.xml" }]
      : []),
  ];
  return (
    <div
      className={`relo-demo ${playground ? "relo-demo-full" : ""}`}
      ref={host}
      style={{ "--demo-height": `${height}px` } as React.CSSProperties}
    >
      <div className="demo-heading">
        <span className="demo-name">
          <span className="live-dot" />
          {title}
        </span>
        <div className="demo-actions">
          <button onClick={reset} title="Restore the original example">
            ↺ Reset
          </button>
          <button onClick={copy}>{copied ? "Copied ✓" : "Copy"}</button>
          {!playground && (
            <button onClick={openPlayground}>Playground ↗</button>
          )}
          {playground && <button onClick={download}>Download</button>}
        </div>
      </div>
      <div className="demo-workspace">
        <div className="demo-code">
          <div
            className="demo-tabs"
            role="tablist"
            aria-label={`${title} editor`}
          >
            {tabs.map((item) => (
              <button
                key={item.id}
                role="tab"
                id={`${editorId}-${item.id}`}
                aria-controls={`${editorId}-panel`}
                aria-selected={tab === item.id}
                tabIndex={tab === item.id ? 0 : -1}
                onClick={() => setTab(item.id)}
                onKeyDown={(event) => {
                  if (
                    !["ArrowLeft", "ArrowRight", "Home", "End"].includes(
                      event.key,
                    )
                  )
                    return;
                  event.preventDefault();
                  const at = tabs.findIndex((item) => item.id === tab);
                  const next =
                    event.key === "Home"
                      ? 0
                      : event.key === "End"
                        ? tabs.length - 1
                        : (at +
                            (event.key === "ArrowRight" ? 1 : -1) +
                            tabs.length) %
                          tabs.length;
                  setTab(tabs[next].id);
                  document
                    .getElementById(`${editorId}-${tabs[next].id}`)
                    ?.focus();
                }}
              >
                {item.label}
              </button>
            ))}
            <span>editable</span>
          </div>
          <div
            className="demo-editor-panel"
            role="tabpanel"
            id={`${editorId}-panel`}
            aria-labelledby={`${editorId}-${tab}`}
          >
            <textarea
              className="demo-editor"
              aria-label={
                tab === "xml"
                  ? `${title} XML source`
                  : tab === "data"
                    ? `${title} JSON data`
                    : `${title} component definitions`
              }
              value={
                tab === "xml" ? source : tab === "data" ? data : definitions
              }
              onChange={(event) =>
                tab === "xml"
                  ? setSource(event.target.value)
                  : tab === "data"
                    ? setData(event.target.value)
                    : setDefinitions(event.target.value)
              }
              spellCheck={false}
              autoCapitalize="off"
              autoCorrect="off"
              wrap="off"
              placeholder="Loading shared example…"
            />
          </div>
          <div className="demo-code-footer">
            <span>
              {definitions
                ? "Shared Components included"
                : "Shared Relo UI document"}
            </span>
            <span>XML + data → UI</span>
          </div>
        </div>
        <div className="demo-output">
          <div className="demo-preview-toolbar">
            <span>Browser preview</span>
            <label>
              <span className="sr-only">Preview appearance</span>
              <select
                aria-label={`${title} appearance`}
                value={theme}
                onChange={(event) => setTheme(event.target.value)}
              >
                <option value="light">Light</option>
                <option value="dark">Dark</option>
              </select>
            </label>
          </div>
          <div className="demo-stage">
            <div className="demo-device" style={{ width }}>
              {frameUrl ? (
                <iframe
                  key={frameUrl}
                  ref={frame}
                  src={frameUrl}
                  title={`${title} live preview`}
                  sandbox="allow-scripts"
                />
              ) : (
                <div className="demo-placeholder">
                  <span className="demo-loading-mark">r</span>
                  <span>{status}</span>
                </div>
              )}
            </div>
          </div>
          <div className="demo-preview-footer">
            <span
              className={error ? "demo-state-error" : "demo-state"}
              role="status"
            >
              {status}
            </span>
            <span>Rust + Wasm</span>
          </div>
        </div>
      </div>
      {error && (
        <div className="demo-error" role="alert">
          {error}
        </div>
      )}
      <details className="demo-options">
        <summary>
          Environment & events{" "}
          {logs.length > 0 && (
            <span className="event-count">{logs.length}</span>
          )}
        </summary>
        <div className="demo-option-fields">
          <label>
            Viewport
            <select
              aria-label="Preview viewport"
              value={width}
              onChange={(event) => setWidth(event.target.value)}
            >
              <option value="100%">Fit panel</option>
              <option value="320px">320 px</option>
              <option value="390px">390 px</option>
              <option value="768px">768 px</option>
            </select>
          </label>
          <label>
            Direction
            <select
              aria-label="Preview direction"
              value={direction}
              onChange={(event) => setDirection(event.target.value)}
            >
              <option value="ltr">Left to right</option>
              <option value="rtl">Right to left</option>
            </select>
          </label>
          <label>
            Motion
            <select
              aria-label="Motion policy"
              value={motion}
              onChange={(event) => setMotion(event.target.value)}
            >
              <option value="system">System</option>
              <option value="reduced">Reduced</option>
              <option value="off">Off</option>
            </select>
          </label>
          <button onClick={download}>Download document ↓</button>
        </div>
        <p className="demo-fine-print">
          Browser rendering of the shared document. Host services are bundled
          demo mocks. XML edits reset local state; data edits preserve
          compatible state.
        </p>
        {original?.origin && (
          <a
            href={`https://github.com/swarthout/relo-ui/blob/main/${original.origin}`}
            target="_blank"
            rel="noreferrer"
          >
            View shared source ↗
          </a>
        )}
        <pre className="demo-log" aria-label="Demo events">
          {logs.length
            ? logs.join("\n")
            : "Interact with the preview to inspect emitted events and mocked service calls."}
        </pre>
      </details>
    </div>
  );
}
