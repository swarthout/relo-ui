import React from "react";
import Layout from "@theme/Layout";
import Link from "@docusaurus/Link";
import ReloDemo from "../components/ReloDemo";
import NativeRecording from "../components/NativeRecording";
import PlatformIcon from "../components/PlatformIcon";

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
      title="Server-driven UI for iOS, Android, and web"
      description="Render XML with UIKit, Android Views, or the DOM. Build screens with editable components, shared state and layout, and built-in motion."
    >
      <main className="home">
        <section className="hero page-width">
          <div className="hero-kicker">
            <span className="live-dot" /> Server-driven UI for iOS, Android, and
            web
          </div>
          <h1>
            Build with native controls.
            <br />
            <span>Deliver screens from your server.</span>
          </h1>
          <p className="hero-description">
            Build interactive screens with editable XML components and built-in
            motion. Your backend can update documents for clients that already
            support the components and actions they use.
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
            <Link className="platform-label" to="/docs/integration/ios">
              <PlatformIcon platform="ios" /> iOS / UIKit
            </Link>
            <Link className="platform-label" to="/docs/integration/android">
              <PlatformIcon platform="android" /> Android / Views
            </Link>
            <Link className="platform-label" to="/docs/integration/web">
              <PlatformIcon platform="web" /> Web / DOM
            </Link>
          </div>
          <ReloDemo title="Edit a label and see it render" height={400} />
          <p className="demo-caption">
            Edit the XML to change the label. The preview uses Relo’s browser
            renderer.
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
            <span className="eyebrow">Readable UI</span>
            <h2>
              Read the screen.
              <br />
              Understand the behavior.
            </h2>
            <p>
              Layout, data bindings, and event handlers live in the same XML
              document. You can see what a button does alongside its label, and
              review a screen change in an ordinary code diff.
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
                {" bind-text=\"saved ? 'Trip saved' : 'Weekend trip'\" />\n  "}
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
                spacing, color, and typography. Copy the XML recipes into your app
                to customize their layout and theme. Some recipes rely on
                library-provided host adapters.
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
            <span className="eyebrow">Platform renderers</span>
            <h2>Shared XML, platform controls.</h2>
            <p>
              Relo renders shared documents with UIKit, Android Views, or DOM
              elements. The Rust engine handles document state, layout, and
              behavior. Your app registers any platform-specific components and
              supplies navigation and services.
            </p>
          </div>
          <div className="platform-cards">
            <div>
              <span className="platform-badge">
                <PlatformIcon platform="ios" />
              </span>
              <h3>iOS</h3>
              <p>UIKit rendering with SwiftUI hosting.</p>
              <ArrowLink to="/docs/integration/ios">Integrate on iOS</ArrowLink>
            </div>
            <div>
              <span className="platform-badge">
                <PlatformIcon platform="android" />
              </span>
              <h3>Android</h3>
              <p>Android View rendering with optional Compose hosting.</p>
              <ArrowLink to="/docs/integration/android">
                Integrate on Android
              </ArrowLink>
            </div>
            <div>
              <span className="platform-badge">
                <PlatformIcon platform="web" />
              </span>
              <h3>Web</h3>
              <p>DOM rendering.</p>
              <p className="platform-label">
                <PlatformIcon platform="react" /> Optional React hosting.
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
                interrupted, and motion respects the user’s reduced-motion
                setting.
              </p>
            </div>
            <ReloDemo
              example="spring-lab"
              title="Try an interruptible spring"
              height={400}
            />
            <div className="section-bottom">
              <p>
                Try a quick reversal, then turn motion off under Environment
                &amp; events.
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
              Fix a form, change an onboarding step, or test a new layout. When
              the installed app already has the components and actions you need,
              your backend can deliver the change as a new document.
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
              <span className="eyebrow">Relo and AI</span>
              <h2>
                Use AI to write your app.
                <br />
                Or make AI part of the app.
              </h2>
              <p>
                Give a coding agent the Relo source to help build screens, or
                use the example assistant to generate interactive responses with
                the components and actions your app exposes.
              </p>
            </div>
            <div className="ai-stories">
              <div>
                <span className="story-number">01 / WHILE YOU BUILD</span>
                <h3>Write Relo with AI</h3>
                <p>
                  Give your coding agent the component source and included
                  layout skills. Use verification tools to check its changes and
                  local corrections to fix recognized errors without another
                  model call. Review the result, then deploy the document.
                </p>
                <ArrowLink to="/docs/ai/development">
                  Set up your coding agent
                </ArrowLink>
              </div>
              <div>
                <span className="story-number">
                  02 / WHILE PEOPLE USE YOUR APP
                </span>
                <h3>Build AI-driven apps</h3>
                <p>
                  Let a user ask for a trip plan and receive controls to edit
                  it. The example backend verifies the generated XML and data
                  before the app renders the response. Selections update locally,
                  and saving calls host services without another model request.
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
              This response is prewritten. Follow the assistant guide to
              generate interactive responses in the native app.
            </p>
          </div>
        </section>

        <section className="page-width examples-teaser">
          <div className="section-heading">
            <span className="eyebrow">Example applications</span>
            <h2>Explore complete screens.</h2>
            <p>
              Explore a travel planner and a game store built with Relo UI
              Components. Edit their source, try the interactions in your
              browser, or run the examples in the iOS and Android hosts.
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
              <p>Browse games, manage a wishlist, and try the checkout.</p>
            </Link>
          </div>
        </section>
        <section className="closing">
          <div className="page-width">
            <span className="eyebrow">Get started</span>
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
              Relo UI is experimental. See the{" "}
              <Link to="/docs/project">project status</Link> for SDK availability.
            </p>
          </div>
        </section>
      </main>
    </Layout>
  );
}
