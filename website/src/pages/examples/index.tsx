import React from "react";
import Heading from "@theme/Heading";
import Layout from "@theme/Layout";
import Link from "@docusaurus/Link";
import FocusedExamples from "../../components/FocusedExamples";
import useBaseUrl from "@docusaurus/useBaseUrl";

export default function Examples() {
  const root = useBaseUrl("/");
  return (
    <Layout
      title="Examples"
      description="Explore original Relo UI travel and game-store examples with editable source and native run instructions."
    >
      <main className="page-width examples-page">
        <span className="eyebrow">Example applications</span>
        <h1>See Relo in use.</h1>
        <p className="page-lead">
          Try a travel planner and a game store. Both include editable source,
          working controls, and instructions for running in the native example apps.
        </p>
        <p>
          <Link to="#focused-examples">Browse focused API examples ↓</Link>
        </p>
        <div className="example-gallery">
          {[
            {
              slug: "fieldtrip",
              name: "Fieldtrip",
              kind: "TRAVEL PLANNER",
              copy: "Filter stays by region, save places, and choose nights and guests for an itinerary.",
              image: "fieldtrip-coast.jpg",
              alt: "Stock photograph of a coastal town in Sicily",
            },
            {
              slug: "sidequest",
              name: "Sidequest",
              kind: "GAME STORE",
              copy: "Browse by genre, add games to a wishlist, and complete a simulated checkout.",
              image: "orbitfall.png",
              alt: "Original fictional science-fiction game world",
            },
          ].map((item) => (
            <Link
              className={`example-tile ${item.slug}`}
              to={`/examples/${item.slug}`}
              key={item.slug}
            >
              <img
                src={`${root}demo-runtime/images/documentation/${item.image}`}
                alt={item.alt}
              />
              <div>
                <span className="eyebrow">{item.kind}</span>
                <h2>{item.name} ↗</h2>
                <p>{item.copy}</p>
                <span className="example-badges">
                  Editable XML · Web preview · Native run guide
                </span>
              </div>
            </Link>
          ))}
        </div>
        <section className="focused-examples-section">
          <Heading as="h2" id="focused-examples">
            Learn one API at a time.
          </Heading>
          <p>
            Small editable documents, grouped by topic. Each has a lesson and an
            API reference.
          </p>
          <FocusedExamples />
        </section>
        <div className="example-footnote">
          <h2>Shared source across platforms.</h2>
          <p>
            Both examples live in the shared backend and use Relo UI Components.
            Browser previews bundle local data and interactions. Native examples
            load the same documents from the Python backend.
          </p>
          <Link className="text-link" to="/docs/getting-started#run-the-repository-examples">
            Run the native galleries →
          </Link>
        </div>
      </main>
    </Layout>
  );
}
