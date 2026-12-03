import React from "react";
import Layout from "@theme/Layout";
import Link from "@docusaurus/Link";
import ReloDemo from "../../components/ReloDemo";
import NativeRecording from "../../components/NativeRecording";

export default function Fieldtrip() {
  return (
    <Layout
      title="Fieldtrip · travel example"
      description="An original travel experience built with shared Relo UI documents."
    >
      <main className="page-width example-detail">
        <Link className="text-link" to="/examples">
          ← All examples
        </Link>
        <span className="eyebrow">01 / TRAVEL</span>
        <h1>Fieldtrip</h1>
        <p className="page-lead">
          A travel planner with search, swipeable listing photos, saved stays,
          and itinerary controls. It uses a custom green theme over the shared
          Relo UI Components.
        </p>
        <ReloDemo
          example="components-fieldtrip"
          title="Fieldtrip · travel planner"
          height={670}
          playground
        />
        <div className="example-explanation">
          <div>
            <h2>Try the travel flow.</h2>
            <p>
              Search regions, switch between discovery and your saved
              collection, inspect a stay in an animated detail panel, choose
              nights and guests, and build an illustrative itinerary. Your
              choices stay local to the session.
            </p>
          </div>
          <div>
            <h2>Run it natively.</h2>
            <pre>
              <code>
                scripts/ios examples --screen components-fieldtrip{"\n"}
                scripts/android examples
              </code>
            </pre>
            <p>
              On Android, choose Fieldtrip from the gallery. Start with the{" "}
              <Link to="/docs/getting-started#run-the-repository-examples">example setup</Link> if this is
              your first run.
            </p>
          </div>
        </div>
        <p>
          Explore the pieces:{" "}
          <Link to="/docs/concepts/layout">bounded scrolling</Link>
          {" · "}
          <Link to="/docs/learn/collections">keyed collections</Link>
          {" · "}
          <Link to="/docs/motion/surfaces">surfaces</Link>
          {" · "}
          <Link to="/docs/learn/actions">host actions</Link>.
        </p>
        <NativeRecording />
        <p className="small-note">
          Fictional places and pricing. No real booking occurs. Stock
          photographs by Polina Kuzovkova, Thomas K, Rafael Peier, and Anastase
          Maragos on Unsplash; shared XML and data are in
          backend/app/ui/screens/components-fieldtrip/.
        </p>
      </main>
    </Layout>
  );
}
