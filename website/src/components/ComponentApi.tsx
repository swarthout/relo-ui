import React, { useEffect, useState } from "react";
import useBaseUrl from "@docusaurus/useBaseUrl";

type Family = {
  family: string;
  dependencies: string[];
  exports: {
    name: string;
    props: string;
    events: string[];
    slots: string[];
    source: string;
  }[];
};
export default function ComponentApi() {
  const root = useBaseUrl("/");
  const [families, setFamilies] = useState<Family[]>([]);
  const [selected, setSelected] = useState("button");
  const [query, setQuery] = useState("");
  const [error, setError] = useState("");
  useEffect(() => {
    const controller = new AbortController();
    fetch(`${root}demos/component-api.json`, { signal: controller.signal })
      .then((response) => {
        if (!response.ok) throw new Error("Catalog unavailable.");
        return response.json();
      })
      .then((items) => {
        setFamilies(items);
        const requested = new URLSearchParams(location.search).get("component");
        if (items.some((item) => item.family === requested))
          setSelected(requested!);
      })
      .catch((error) => {
        if (!controller.signal.aborted) setError(error.message);
      });
    return () => controller.abort();
  }, [root]);
  const current = families.find((item) => item.family === selected);
  return (
    <div className="component-api">
      <label className="api-search">
        Find a component
        <input
          type="search"
          value={query}
          onChange={(event) => setQuery(event.target.value)}
          placeholder="Button, date picker, message…"
        />
      </label>
      {error && <p role="alert">{error}</p>}
      <div className="catalog-index" aria-label="Component families">
        {families
          .filter((item) =>
            (
              item.family +
              " " +
              item.exports.map((entry) => entry.name).join(" ")
            )
              .toLowerCase()
              .includes(query.toLowerCase()),
          )
          .map((item) => (
            <a
              key={item.family}
              href={`?component=${item.family}`}
              aria-current={item.family === selected ? "true" : undefined}
              onClick={(event) => {
                event.preventDefault();
                setSelected(item.family);
                history.replaceState(null, "", `?component=${item.family}`);
              }}
            >
              {item.family.replaceAll("-", " ")}
            </a>
          ))}
      </div>
      {!current && !error && (
        <p role="status">Loading the current XML catalog…</p>
      )}
      {current && (
        <section className="api-details" aria-live="polite">
          <h2>{current.family.replaceAll("-", " ")}</h2>
          <p className="small-note">
            Dependencies: {current.dependencies.join(", ") || "none"}. Props
            below preserve the source's exact declaration syntax.
          </p>
          {current.exports.map((entry) => (
            <article className="api-export" key={entry.name}>
              <h3>
                <code>{entry.name}</code>
              </h3>
              <div className="api-signature">
                <strong>Props</strong>
                <pre>{entry.props || "No declared props."}</pre>
              </div>
              <dl>
                <div>
                  <dt>Slots</dt>
                  <dd>{entry.slots.join(", ") || "None declared"}</dd>
                </div>
                <div>
                  <dt>Emitted events</dt>
                  <dd>{entry.events.join(", ") || "None directly emitted"}</dd>
                </div>
              </dl>
              <a
                className="text-link"
                href={`https://github.com/swarthout/relo-ui/blob/main/${entry.source}`}
                target="_blank"
                rel="noreferrer"
              >
                Read the editable XML ↗
              </a>
            </article>
          ))}
        </section>
      )}
    </div>
  );
}
