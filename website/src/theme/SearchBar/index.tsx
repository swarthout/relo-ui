import React, { useEffect, useRef, useState } from "react";
import Link from "@docusaurus/Link";
import useBaseUrl from "@docusaurus/useBaseUrl";

import { rankEntries, type SearchEntry as Entry } from "../../utils/search";
export default function SearchBar() {
  const root = useBaseUrl("/");
  const dialog = useRef<HTMLDialogElement>(null),
    input = useRef<HTMLInputElement>(null);
  const [query, setQuery] = useState(""),
    [entries, setEntries] = useState<Entry[]>([]),
    [error, setError] = useState(""),
    [active, setActive] = useState(false);
  useEffect(() => {
    function key(event: KeyboardEvent) {
      if ((event.metaKey || event.ctrlKey) && event.key === "k") {
        event.preventDefault();
        setActive(true);
        dialog.current?.showModal();
        input.current?.focus();
      }
    }
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  }, []);
  function open() {
    setActive(true);
    dialog.current?.showModal();
    input.current?.focus();
  }
  useEffect(() => {
    if (!active) return;
    const controller = new AbortController();
    fetch(`${root}demos/search-index.json`, { signal: controller.signal })
      .then((response) => {
        if (!response.ok)
          throw new Error(
            "Search is unavailable. Browse using the documentation sidebar.",
          );
        return response.json();
      })
      .then(setEntries)
      .catch((error) => {
        if (!controller.signal.aborted) setError(error.message);
      });
    return () => controller.abort();
  }, [root, active]);
  const results = rankEntries(entries, query);
  return (
    <>
      <button
        className="search-trigger"
        onClick={open}
        aria-label="Search documentation"
      >
        <span>⌕ Search</span>
        <kbd>⌘ K</kbd>
      </button>
      <dialog
        ref={dialog}
        className="search-dialog"
        aria-label="Search Relo UI documentation"
        onClick={(event) => {
          if (event.target === dialog.current) dialog.current?.close();
        }}
      >
        <div className="search-dialog-top">
          <input
            ref={input}
            type="search"
            aria-label="Search query"
            placeholder="What would you like to build?"
            value={query}
            onChange={(event) => setQuery(event.target.value)}
          />
          <button
            onClick={() => dialog.current?.close()}
            aria-label="Close search"
          >
            Esc
          </button>
        </div>
        {error ? (
          <p className="search-empty" role="alert">
            {error}
          </p>
        ) : !entries.length ? (
          <p className="search-empty" role="status">
            Loading search…
          </p>
        ) : results.length ? (
          <ul className="search-results">
            {results.map((entry) => (
              <li key={entry.url}>
                <Link to={entry.url} onClick={() => dialog.current?.close()}>
                  <small>
                    {entry.kind} · {entry.section}
                  </small>
                  <strong>{entry.title}</strong>
                  <span>{entry.text.slice(0, 130)}…</span>
                </Link>
              </li>
            ))}
          </ul>
        ) : (
          <p className="search-empty">
            No results. Try an API name such as “model”, “duration-300”, or
            “ui:Button”.
          </p>
        )}
      </dialog>
    </>
  );
}
