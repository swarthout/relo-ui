import React from "react";
import Link from "@docusaurus/Link";
import examples from "../../../examples/docs/catalog.json";

export default function FocusedExamples() {
  const topics = Array.from(new Set(examples.map((item) => item.topic)));
  return (
    <div className="focused-examples">
      {topics.map((topic) => (
        <section key={topic}>
          <h3>{topic}</h3>
          <ul className="focused-example-list">
            {examples
              .filter((item) => item.topic === topic)
              .map((item) => (
                <li key={item.id}>
                  <Link to={`/playground?example=${item.id}`}>
                    {item.title}
                  </Link>
                  <span>
                    <Link to={item.guide}>Lesson</Link> ·{" "}
                    <Link to={item.reference}>API</Link>
                  </span>
                </li>
              ))}
          </ul>
        </section>
      ))}
    </div>
  );
}
