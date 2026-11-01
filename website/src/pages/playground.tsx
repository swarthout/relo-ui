import React, { useEffect, useState } from "react";
import Layout from "@theme/Layout";
import useBaseUrl from "@docusaurus/useBaseUrl";
import ReloDemo from "../components/ReloDemo";
import Link from "@docusaurus/Link";

type Demo = {
  id: string;
  title: string;
  topic: string;
  guide?: string;
  reference?: string;
};

export default function Playground() {
  const root = useBaseUrl("/");
  const [catalog, setCatalog] = useState<Demo[]>([]);
  const [example, setExample] = useState("hello");
  const [draft, setDraft] = useState<{
    source: string;
    data: string;
    definitions: string;
  }>();
  const [initialized, setInitialized] = useState(false);
  const [error, setError] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    fetch(`${root}demos/index.json`, { signal: controller.signal })
      .then((response) => {
        if (!response.ok) throw new Error("Examples could not be loaded.");
        return response.json();
      })
      .then((items) => {
        setCatalog(items);
        const params = new URLSearchParams(location.search),
          requested = params.get("example");
        if (items.some((item) => item.id === requested)) setExample(requested!);
        const key = new URLSearchParams(location.hash.slice(1)).get("draft");
        if (key) {
          try {
            const value = JSON.parse(
              sessionStorage.getItem(`relo-draft-${key}`) || "null",
            );
            if (
              value &&
              ["source", "data", "definitions"].every(
                (name) => typeof value[name] === "string",
              )
            )
              setDraft(value);
          } catch {
            setError(
              "The saved draft is unavailable. The original example is loaded.",
            );
          }
        }
        setInitialized(true);
      })
      .catch((error) => {
        if (!controller.signal.aborted) setError(error.message);
      });
    return () => controller.abort();
  }, [root]);
  const current = catalog.find((item) => item.id === example);
  return (
    <Layout
      title="Playground"
      description="Edit real Relo UI documents and preview them with the shared Rust/Wasm engine."
    >
      <main className="playground-page page-width">
        <span className="eyebrow">Live editor</span>
        <h1>Relo playground.</h1>
        <div className="playground-intro">
          <p>Edit the XML or data and try the result in the preview.</p>
          <label>
            Example
            <select
              aria-label="Choose example"
              value={example}
              onChange={(event) => {
                setDraft(undefined);
                setExample(event.target.value);
                history.replaceState(
                  null,
                  "",
                  `?example=${encodeURIComponent(event.target.value)}`,
                );
              }}
            >
              {Array.from(new Set(catalog.map((item) => item.topic))).map(
                (topic) => (
                  <optgroup key={topic} label={topic}>
                    {catalog
                      .filter((item) => item.topic === topic)
                      .map((item) => (
                        <option key={item.id} value={item.id}>
                          {item.title}
                        </option>
                      ))}
                  </optgroup>
                ),
              )}
            </select>
          </label>
        </div>
        {(current?.guide || current?.reference) && (
          <p className="playground-context">
            {current.guide && <Link to={current.guide}>Read the lesson →</Link>}{" "}
            {current.reference && (
              <Link to={current.reference}>API reference →</Link>
            )}
          </p>
        )}
        {error && <p role="alert">{error}</p>}
        {initialized && (
          <ReloDemo
            key={example}
            example={example}
            title={catalog.find((item) => item.id === example)?.title}
            height={610}
            initialDraft={draft}
            playground
          />
        )}
        <p className="small-note">
          This is the browser renderer, not a native simulator. Services are
          bundled mocks. Download a complete document to use it in a compatible
          host.
        </p>
      </main>
    </Layout>
  );
}
