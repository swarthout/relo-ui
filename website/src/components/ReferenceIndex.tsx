import React, { useState } from "react";
import Link from "@docusaurus/Link";
import pages from "@site/.generated/reference-index.json";

export default function ReferenceIndex({
  prefix = "/docs/reference",
}: {
  prefix?: string;
}) {
  const [query, setQuery] = useState("");
  const filtered = pages.filter(
    (page) =>
      page.url.startsWith(prefix) &&
      (page.title + " " + page.url + " " + page.terms.join(" "))
        .toLowerCase()
        .includes(query.toLowerCase()),
  );
  const groups = Array.from(new Set(filtered.map((page) => page.section)));
  return (
    <div className="reference-index">
      <label className="reference-filter">
        Find an API
        <input
          type="search"
          value={query}
          onChange={(event) => setQuery(event.target.value)}
          placeholder="model, Button, spacing, spring…"
        />
      </label>
      <p role="status" className="small-note">
        {filtered.length} reference pages
      </p>
      {groups.map((group) => (
        <section key={group} aria-label={group}>
          <h2>
            {group === "components"
              ? "Relo UI Components"
              : group === "native"
                ? "Native primitives"
                : group.replaceAll("-", " ")}
          </h2>
          <ul className="reference-links">
            {filtered
              .filter((page) => page.section === group)
              .map((page) => (
                <li key={page.url}>
                  <Link to={page.url}>{page.title}</Link>
                </li>
              ))}
          </ul>
        </section>
      ))}
      {!filtered.length && (
        <p>No matching API. Try the site search for a prop or behavior.</p>
      )}
    </div>
  );
}
