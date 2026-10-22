import React from "react";
import Layout from "@theme/Layout";
import Link from "@docusaurus/Link";
import ReloDemo from "../components/ReloDemo";
import NativeRecording from "../components/NativeRecording";

function ArrowLink({
  to,
  children,
}: {
  to: string;
  children: React.ReactNode;
}) {
  return (
    <Link className="text-link" to={to}>
      {children} <span aria-hidden="true">→</span>
    </Link>
  );
}

export default function Home() {
  return (
    <Layout
      title="Beautiful, dynamic apps. Delivered faster than ever."
      description="Relo UI is a server-driven UI library for building beautiful, dynamic native apps. Readable XML, portable components, and expressive motion."
    >
      <main className="home">
        <section className="hero page-width">
          <div className="hero-kicker">
            <span className="live-dot" /> Server-driven UI for iOS, Android, and web
          </div>
          <h1>
            Beautiful, dynamic apps.
            <br />
            <span>Delivered faster than ever.</span>
          </h1>
          <p className="hero-description">
            Build native apps with ready-made components, readable XML, and
            built-in animations. Serve screens from your backend and update
            them without shipping a new app binary.
          </p>
          <div className="hero-actions">
            <Link
              className="button button--primary button--lg"
              to="/docs/getting-started"
            >
              Start building <span aria-hidden="true">→</span>
            </Link>
            <Link
              className="button button--outline button--lg"
              to="/playground"
            >
              Try the playground
            </Link>
          </div>
          <div className="platform-line">
            <span>One document.</span>
            <span>iOS / UIKit</span>
            <span>Android / Views</span>
            <span>Web / DOM</span>
          </div>
          <ReloDemo title="Edit a screen and try its controls" height={400} />
          <p className="demo-caption">
            Edit the XML to change the layout, or press the button to update
            local state. The preview runs the Relo web renderer.
          </p>
        </section>

        <div className="principles page-width">
          <div>
            <span className="principle-symbol">〈/〉</span>
            <span>Readable XML</span>
          </div>
          <div>
            <span className="principle-symbol">▣</span>
            <span>Native components</span>
          </div>
          <div>
            <span className="principle-symbol">⇄</span>
            <span>Shared across platforms</span>
          </div>
          <div>
            <span className="principle-symbol">↗</span>
            <span>Server-delivered updates</span>
          </div>
        </div>

        <section className="story-section page-width">
          <div className="section-intro">
            <span className="eyebrow">
              Readable UI
            </span>
            <h2>
              Read the screen.
              <br />
              Understand the behavior.
            </h2>
            <p>
              Layout, data bindings, and event handlers live in the same XML
              document. You can see what a button does alongside its label,
              and review a screen change in an ordinary code diff.
            </p>
            <ArrowLink to="/docs/first-screen">
              Read your first screen
            </ArrowLink>
          </div>
          <div className="concept-window">
            <div className="window-label">
              <span className="file-dot" /> A button that updates local state
            </div>
            <pre>
              <code>
                <span className="syntax-tag">{"<Column"}</span>{" "}
                <span className="syntax-attribute">state</span>
                {'="{saved:false}">\n  '}
                <span className="syntax-tag">{"<Text"}</span>
                {' text="Weekend trip" />\n  '}
                <span className="syntax-tag">{"<Button"}</span>
                {
                  '\n    title="Save trip"\n    on-press="set saved to not saved" />\n'
                }
                <span className="syntax-tag">{"</Column>"}</span>
              </code>
            </pre>
            <div className="concept-notes">
              <div>
                <strong>Respond immediately.</strong>
                <span>
                  Inputs and state respond without a server round trip.
                </span>
              </div>
              <div>
                <strong>Use your existing services.</strong>
                <span>
                  Connect your native components and application services.
                </span>
              </div>
            </div>
          </div>
        </section>

        <section className="tinted-section">
          <div className="page-width">
            <div className="section-heading">
              <span className="eyebrow">Relo UI Components</span>
              <h2>
                Start with the components.
                <br />
                Make the design your own.
              </h2>
              <p>
                Build forms, cards, dialogs, and menus with shared styles for
                spacing, color, and typography. Each component is editable XML,
                so you can change its layout as well as its theme.
              </p>
            </div>
            <ReloDemo
              example="beautiful-form"
              title="A form built with Relo UI Components"
              height={450}
            />
            <div className="section-bottom">
              <p>Copy components into your project and edit their source.</p>
              <ArrowLink to="/docs/components">
                Explore the components
              </ArrowLink>
            </div>
          </div>
        </section>

        <section className="page-width native-section">
          <div className="section-heading">
            <span className="eyebrow">
              Native rendering
            </span>
            <h2>
              One document.
              <br />
              Native controls on each platform.
            </h2>
            <p>
              Relo renders the same XML with UIKit, Android Views, or browser
              elements. A shared Rust engine handles state, layout, and
              behavior. Your app supplies navigation and application services.
            </p>
          </div>
          <div className="platform-cards">
            <div>
              <span className="platform-monogram">i</span>
              <h3>iOS</h3>
              <p>
                UIKit rendering.
                <br />
                SwiftUI hosting.
              </p>
              <ArrowLink to="/docs/integration/ios">Integrate on iOS</ArrowLink>
            </div>
            <div>
              <span className="platform-monogram">a</span>
              <h3>Android</h3>
              <p>
                Android View rendering.
                <br />
                Compose hosting.
              </p>
              <ArrowLink to="/docs/integration/android">
                Integrate on Android
              </ArrowLink>
            </div>
            <div>
              <span className="platform-monogram">w</span>
              <h3>Web</h3>
              <p>
                DOM rendering.
                <br />
                Optional React hosting.
              </p>
              <ArrowLink to="/docs/integration/web">
                Build for the browser
              </ArrowLink>
            </div>
          </div>
          <NativeRecording />
        </section>

        <section className="motion-section">
          <div className="page-width">
            <div className="section-heading">
              <span className="eyebrow">Transitions and animation</span>
              <h2>
                Animate changes
                <br />
                with a few classes.
              </h2>
              <p>
                Add spring motion to a switch, animate an expanding panel, or
                transition a dialog in and out. Springs preserve momentum when
                interrupted, and motion respects the user’s reduced-motion setting.
              </p>
            </div>
            <ReloDemo
              example="spring-lab"
              title="Try an interruptible spring"
              height={400}
            />
            <div className="section-bottom">
              <p>
                Try a quick reversal. Then switch motion off in Environment.
              </p>
              <ArrowLink to="/docs/motion">Learn about motion</ArrowLink>
            </div>
          </div>
        </section>

        <section className="page-width delivery-section">
          <div className="section-intro">
            <span className="eyebrow">Server-driven delivery</span>
            <h2>
              Ship a screen change
              <br />
              with a backend deploy.
            </h2>
            <p>
              Fix a form, change an onboarding step, or test a new layout.
              When the installed app already has the components and actions
              you need, your backend can deliver the change as a new document.
            </p>
            <p className="small-note">
              New native capabilities still need an app release. Your backend
              owns targeting, rollout, and experiment measurement.
            </p>
            <ArrowLink to="/docs/integration/delivery">
              See how delivery works
            </ArrowLink>
          </div>
          <div className="delivery-flow">
            {[
              [
                "01",
                "Choose a change",
                "Start with a feature request or a reported bug.",
              ],
              [
                "02",
                "Build and test it",
                "Edit, validate, and preview the document.",
              ],
              [
                "03",
                "Deliver the change",
                "Deploy from your backend to compatible apps.",
              ],
              [
                "04",
                "Measure the result",
                "Compare outcomes and keep a version ready to roll back.",
              ],
            ].map(([number, title, copy]) => (
              <div className="flow-step" key={number}>
                <span>{number}</span>
                <div>
                  <h3>{title}</h3>
                  <p>{copy}</p>
                </div>
              </div>
            ))}
          </div>
        </section>

        <section className="tinted-section">
          <div className="page-width">
            <div className="section-heading">
              <span className="eyebrow">
                Relo and AI
              </span>
              <h2>
                Use AI to write your app.
                <br />
                Or make AI part of the app.
              </h2>
              <p>
                Relo supports two different uses of AI: a coding agent can help
                you develop screens, and an agent inside your product can
                generate interfaces in response to a user’s request.
              </p>
            </div>
            <div className="ai-stories">
              <div>
                <span className="story-number">01 / WHILE YOU BUILD</span>
                <h3>
                  Write Relo with AI
                </h3>
                <p>
                  Give your coding agent the component source and included layout
                  skills. Use verification tools to check its changes and local
                  corrections to fix recognized errors without another model
                  call. Review the result, then deploy the document.
                </p>
                <ArrowLink to="/docs/ai/development">
                  Set up your coding agent
                </ArrowLink>
              </div>
              <div>
                <span className="story-number">02 / WHILE PEOPLE USE YOUR APP</span>
                <h3>
                  Build AI-driven apps
                </h3>
                <p>
                  Let a user ask for a trip plan and receive controls to edit it.
                  The agent returns XML and data; Relo renders the response
                  natively. Selections update locally, and saving calls your
                  services without another model request.
                </p>
                <ArrowLink to="/docs/ai/responses">
                  Build an interactive assistant
                </ArrowLink>
              </div>
            </div>
            <ReloDemo
              example="task-response"
              title="A weekend checklist"
              height={410}
            />
            <p className="demo-caption">
              This response is prewritten. Follow the assistant guide to generate
              interactive responses in the native app.
            </p>
          </div>
        </section>

        <section className="page-width examples-teaser">
          <div className="section-heading">
            <span className="eyebrow">
              Example applications
            </span>
            <h2>Explore complete screens.</h2>
            <p>
              Explore a travel planner and a game store built with Relo UI
              Components. Edit their source, try the interactions, and compare
              the browser previews with native recordings.
            </p>
          </div>
          <div className="example-links">
            <Link to="/examples/fieldtrip">
              <span className="example-index">01 / TRAVEL</span>
              <h3>
                Fieldtrip <span>↗</span>
              </h3>
              <p>Filter stays, save places, and build an itinerary.</p>
            </Link>
            <Link to="/examples/sidequest">
              <span className="example-index">02 / GAMES</span>
              <h3>
                Sidequest <span>↗</span>
              </h3>
              <p>
                Browse games, manage a wishlist, and try the checkout.
              </p>
            </Link>
          </div>
        </section>
        <section className="closing">
          <div className="page-width">
            <span className="eyebrow">
              Get started
            </span>
            <h2>Build your first screen.</h2>
            <div className="hero-actions">
              <Link
                className="button button--primary button--lg"
                to="/docs/getting-started"
              >
                Get started →
              </Link>
              <Link
                className="button button--outline button--lg"
                to="/playground"
              >
                Open the playground
              </Link>
            </div>
            <p className="small-note">
              Experimental, actively developed, and available from the
              repository.
            </p>
          </div>
        </section>
      </main>
    </Layout>
  );
}
