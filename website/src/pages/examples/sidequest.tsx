import React from "react";
import Layout from "@theme/Layout";
import Link from "@docusaurus/Link";
import ReloDemo from "../../components/ReloDemo";
import NativeRecording from "../../components/NativeRecording";

export default function Sidequest() {
  return (
    <Layout
      title="Sidequest · game-store example"
      description="An original independent game-store experience built with Relo UI Components."
    >
      <main className="page-width example-detail">
        <Link className="text-link" to="/examples">
          ← All examples
        </Link>
        <span className="eyebrow">02 / GAMES</span>
        <h1>Sidequest</h1>
        <p className="page-lead">
          A game store with genre filters, a wishlist, and a shopping bag. It
          uses a dark purple theme, an interactive featured shelf, and custom
          artwork with Relo UI Components.
        </p>
        <ReloDemo
          example="components-sidequest"
          title="Sidequest · game store"
          height={670}
          playground
        />
        <div className="example-explanation">
          <div>
            <h2>Try the shopping flow.</h2>
            <p>
              Browse by genre, keep a wishlist, open game details, add or remove
              games from your bag, and complete a simulated checkout. Inspect
              the checkout event in Environment & events.
            </p>
          </div>
          <div>
            <h2>Run it natively.</h2>
            <pre>
              <code>
                scripts/ios examples --screen components-sidequest{"\n"}
                scripts/android examples
              </code>
            </pre>
            <p>
              On Android, choose Sidequest from the gallery. Follow the{" "}
              <Link to="/docs/getting-started#run-the-repository-examples">example setup</Link> first.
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
        <NativeRecording example="sidequest" />
        <p className="small-note">
          All games, studios, pricing, and reviews are fictional. No payment or
          game download occurs. Original Orbitfall artwork and Unsplash stock
          photography; shared XML/data live in
          backend/app/ui/screens/components-sidequest/.
        </p>
      </main>
    </Layout>
  );
}
