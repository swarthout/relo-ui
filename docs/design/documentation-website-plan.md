# Relo UI website and documentation plan

Status: historical plan for the first documentation site. The [website guide](../../website/README.md) and the [implemented learning overhaul](documentation-learning-overhaul-plan.md) describe the current site.
Date: 20 October 2026

## 1. Purpose and audience

Create a Docusaurus website that leads with Relo UI as a server-driven UI library
for building beautiful, dynamic apps quickly, proves its quality through editable
examples, and takes a developer
from discovery to a working native integration.

Audience: a balanced technical audience, with no primary persona. Launch scope: marketing homepage, getting started, core guides, component/style/motion reference, and playground. Demos pair editable browser previews with native recordings and run-on-device examples. Visual references: Foldkit, React, and Stripe Docs. A private Sites deployment supplies the review URL; the source remains in this repository and the static output is portable.

The visitor journey is: understand the opportunity → edit a real example → see
native execution → integrate a screen → ship and operate it.

Use **Relo UI** in editorial copy and preserve actual `ReloUI`, package, module,
and API names in code. Use the same spelling throughout the site.

## 2. Positioning and messaging

### Central thesis

Relo UI is a server-driven UI library for building beautiful, dynamic native apps
quickly. Readable documents, native components, shared authoring, polished styles,
and expressive motion make great experiences practical. Server delivery keeps
iteration moving. Those foundations also enable AI-assisted development and
agent-authored interactive responses.

After establishing the core library, explain two AI workflows with dedicated guides:

1. **AI-assisted development:** idea or bug report → agent-assisted change →
   validation → preview → backend deployment → experiment and feedback. Demonstrate
   a workflow that can take minutes for suitable changes, with a reproducible
   walkthrough rather than an unmeasured universal speed claim.
2. **AI-generated experiences:** user request → agent-authored XML and data →
   validation → native interactive response → app-owned actions and persistence.
   Show interfaces that vary by task, rather than only selecting fixed card types.

Suggested hero:

> **Beautiful, dynamic apps. Delivered faster than ever.**
>
> Build great experiences with readable UI, beautiful components, and motion that
> feels right. Deliver them from your server. Render them natively.

Primary action: **Start building**. Secondary action: **Try the playground**.

Supporting copy to develop:

- **From idea to a running app experience in minutes.** Walk through an actual
  document change and deployment; explain where a new client release is needed.
- **An interface for every task.** Agents can compose a comparison, editable list,
  or form that helps the user act on a response.
- **UI you can read, review, and change.** Keep layout, bindings, local state, and
  interaction visible in compact XML; use progressive disclosure for definitions.
- **Native components, portable documents.** UIKit and Android Views render the
  shared contract; the browser SDK makes examples immediately editable.
- **Beautiful from the first component.** Relo UI Components supplies editable
  designs, semantic styles, variants, icons, and light/dark themes.
- **Motion that follows the interaction.** Demonstrate interruptible springs,
  appearance and layout transitions, retained surfaces, and reduced-motion policy.

Keep the narrative centered on fast iteration and dynamic products. Explain
native extensibility as an advantage: the app supplies capabilities and the
document composes them. Labor savings and avoiding native implementation are not
the proposed positioning.

### Claims and product boundaries

- Explain that UI compositions using installed capabilities can be delivered
  independently of a binary update. New native capabilities require a client release.
- Keep the store-review motivation explicit, with precise wording: reducing the
  release bottleneck for supported UI changes. Do not promise universal review
  exemption or platform approval. Link current platform guidance from deployment
  documentation; Apple guidelines 2.5.2 and 2.5.19 are relevant context.
- Describe experiment selection, rollout, telemetry, and rollback as application
  and backend patterns unless an implemented framework API provides them.
- Preserve the repository's experimental/development status and checkout-based
  installation instructions. Public packages are not currently published.
- Distinguish browser rendering from native execution. A browser preview is not
  an iOS simulator and does not establish native visual or performance parity.
- Distinguish shared runtime portability from example-app coverage. The existing
  interactive generated-response assistant is demonstrated on iOS; the Android
  chat example currently uses fixed cards and simulated streaming.

## 3. Homepage narrative

| Section | What it establishes | Proof / interaction |
| --- | --- | --- |
| Hero | A server-driven UI library for beautiful, dynamic apps | Short editable source beside a working preview |
| Read it. Change it. Run it. | The document model is understandable | Layout, local state, and behavior in readable XML |
| Start with beautiful components | Defaults and editable styles support polished design | Form, card, dialog, variants, theme controls |
| One document, native surfaces | Portable source retains native integration | Browser preview, native recording, and run commands |
| Motion that feels right | Interaction and animation quality | Interrupt a spring; explore layout and lifecycle motion |
| Deliver at development speed | A short delivery loop for supported changes | Backend delivery and experiment guide |
| Build with agents | Development-time and runtime AI workflows | Interactive response example and local assistant guide |
| Explore original applications | Complex, distinct examples | Fieldtrip travel and Sidequest game-store demos |
| Start building | Incremental adoption inside an existing app | Platform quickstarts and integration guides |

Use a distinct demonstration in each section. Avoid repeating feature-card grids
or unsupported customer, adoption, performance, and deployment statistics.

## 4. Navigation and content organization

Top-level navigation: **Docs · Components · Examples · Playground · GitHub**,
plus search and appearance controls. The logo returns to the homepage.

Use one documentation system with explicit sidebars. Components gets a first-class entry point. Motion is a subsection of Docs.
They share terminology, examples, and search.

### Getting started

1. What is Relo UI? Beautiful dynamic apps, native execution, and a readable document.
2. Try it in your browser. A working document before any toolchain installation.
3. Your first native screen. iOS and Android tabs, then dedicated platform setup.
4. Serve a document. Source + data envelope, the shared Python backend, and HTTP.
5. Make a change and deliver it. A small realistic iteration with validation.

Keep web integration available as its own path; mobile remains the lead story.
Platform setup must use the supported `scripts/ios`, `scripts/android`, and
`scripts/web` workflows and current source APIs.

### Core concepts

- Documents and delivery: XML, envelope, definitions, assembly, and compatibility.
- Layout: rows, columns, grids, scrolling, lists, and viewport constraints.
- Data, expressions, bindings, local state, controlled values, and events.
- Components, props, slots, identity, reconciliation, and session lifetime.
- Actions, host bindings, navigation, async work, cancellation, and errors.
- Styles and themes: utility classes, semantic tokens, overrides, dark mode,
  direction, text size, and accessibility.

Each guide introduces one concept, provides a runnable example, and links to
reference material. The technical design remains an engineering contract rather
than becoming the introductory tutorial.

### AI-native development

- The development loop: feature request → edit → validate → preview → deploy.
- Experiments and personalization using backend-selected source/data.
- Generating interactive responses: composition rather than fixed response types.
- Giving an agent component signatures, styling conventions, and host capabilities.
- Validation and repair: parser/preflight, interaction assertions, diagnostics,
  bounded retries, and fallback handling.
- Connecting responses to services, permissions, persistent application state,
  and explicit user actions.
- Walkthrough of the existing interactive assistant and its platform coverage.

### Relo UI Components

- Introduction and architecture: editable XML recipes over native primitives.
- Copy/install workflow, dependency assembly, icons, customization, and updates.
- Gallery grouped by task: actions, forms and selection, content and layout,
  navigation, overlays, feedback, and agent-response composition.
- One page per supported catalog family, using registry-derived names and signatures.
- Themes and design recipes: coherent forms, settings screens, commerce cards,
  and agent responses; show how styles improve a whole screen.

Component page format: live example → usage → variants → composition/anatomy →
controlled state and events → styling → accessibility → API and platform notes.
Separate native primitive reference from the `Rc*` component library.

### Motion (Docs subsection)

- Overview: motion as interaction feedback, with editable examples immediately.
- Springs: presets, response, damping, interruption, and velocity preservation.
- Appearance and transforms: colors, opacity, radius, border, shadow, translation,
  scale, rotation, and direction.
- Layout: size, spacing, retained expansion, and keyed position changes.
- Enter/exit and surfaces: retained `show`, conditional `if`, dialogs, and sheets.
- Timing, easing, delays, pulse/spin, and component defaults.
- Accessibility and lifecycle: system/reduced/off policies and cancellation.

Use implemented semantics: reduced and off currently snap channels. Do not
advertise deferred timelines, shared-element navigation, or new gesture physics.

### Integration, operations, and reference

- iOS: UIKit integration, SwiftUI hosting, custom native adapters, and lifecycle.
- Android: View integration, Compose hosting, custom adapters, and lifecycle.
- Web: DOM integration, React hosting, Wasm assets, and browser differences.
- Backend authoring and composition with one shared template/backend tree.
- Delivery: caching, compatibility, rollout selection, rollback, fallback, and
  observability patterns, with ownership clear.
- Reference: document grammar, built-ins, script commands, styles, tokens,
  diagnostics, and platform APIs.
- Examples index with platform badges, source links, prerequisites, and run commands.
- Contributing and release status. Keep internal design/testing documents linked
  from contributor material rather than exposing their full tree in the main sidebar.

## 5. Editable demo system

Create a reusable MDX component, provisionally `ReloDemo`, backed by the production
browser SDK and shared example exporter. Docusaurus supports React components in
MDX. Its stock live-code theme targets React code; Relo documents need an XML/data
editor connected to the Relo runtime.

Reuse the existing playground's opaque sandbox and validated message protocol.
Assess extraction of a small reusable host before adapting it; avoid duplicating
the runtime, interpreter, component library, or security model.

Every live example should provide:

- Editable XML and JSON data, working preview, reset, and copy/download.
- Helpful source diagnostics and last-valid-preview retention after invalid edits.
- Light/dark, useful viewport sizes, LTR/RTL, and motion-policy controls where relevant.
- A way to open the example in the full playground with edits preserved.
- Clear host-action output and labels for mocked services.
- Readable code before the engine loads, keyboard-accessible controls, and a
  usable small-screen layout with code/preview tabs.

Progressive disclosure keeps the authored screen readable: show the main example
first, with assembled definitions and the complete downloadable document available.
Library definitions come from the actual registry/CLI rather than hidden bespoke
documentation components.

Lazy-load the editor and Wasm near the viewport or on interaction. Limit active
previews per page, reuse cacheable assets, and dispose sessions/frames on navigation.
Keep static content useful if preview initialization fails.

### Launch demo inventory

| Demo | Visitor action | Existing foundation / work needed |
| --- | --- | --- |
| Readable first screen | Edit a label and toggle local state | `examples/playground/counter.xml` |
| Data-driven settings | Change data and edit a controlled field | Shared settings assembly and playground export |
| Beautiful form | Change theme, variants, validation, and dialog | Components controls gallery and registry |
| Portable screen | Inspect shared source and native presentation | Shared backend examples; add labeled captures |
| Fast iteration / experiment | Switch a proposed variant and inspect the changed document | Reuse shared screen; author a walkthrough and label simulated selection |
| Task-specific AI response | Choose a task, interact with its response, inspect source/data | Adapt verified assistant responses into credential-free deterministic examples |
| Spring laboratory | Retarget a moving element and adjust spring settings | Shared motion sources |
| Layout and lifecycle | Expand, reorder, hide, and reveal retained content | Shared layout/presence motion sources |
| Dialog and sheet | Reopen while closing and retain a draft | Shared components and motion examples |

Use deterministic generated-response examples for the initial public site by
default, explicitly labeled. Offer the existing live assistant as a local
walkthrough. A publicly hosted model endpoint is a separate scope decision with
cost, abuse controls, and secret management; no browser credentials belong in demos.

## 6. Visual direction

Proposed direction pending brand input: an editorial developer site with strong
typography, generous spacing, a restrained accent, and excellent code contrast.
Give real app interfaces more visual weight than decorative diagrams. Use light
and dark themes and consistent device framing only where it communicates platform.

The homepage should feel designed for Relo UI rather than resemble an unchanged
Docusaurus starter. Keep documentation familiar: clear sidebar, page outline,
search, readable prose, and demos beside the relevant explanation.

## 7. Docusaurus implementation and maintenance

- Add a TypeScript Docusaurus site under `website/`, separate from internal `docs/`
  and the existing `web/` SDK workspace. Confirm compatible dependency versions
  during implementation; retain the repository's supported web toolchain.
- Use MDX for guides and React for the homepage and reusable demo chrome.
- Keep authored public content in `website/docs/`; keep generated assets, exports,
  captures, caches, and build output in ignored build directories or `artifacts/`.
- Source examples from `examples/`, the shared backend, and the Components CLI.
  Extend the current exporter as needed; never create platform-specific templates.
- Derive reference facts from registries/contracts where practical, with manually
  written explanations and tested usage examples. Do not publish design sketches
  as verified SDK APIs.
- Add build-time search unless an external search service is selected. Resolve the
  search implementation with the chosen dependency versions.
- Build static pages with client-only runtime initialization, lazy Wasm assets,
  appropriate sandbox CSP/CORS, correct Wasm MIME type, and compression.
- Add supported documentation build/preview commands without changing native
  module boundaries or introducing a SwiftUI renderer.
- Target portable static hosting. Hosting destination, domain, public visibility,
  and publishing workflow remain decisions for the implementation phase.

## 8. Delivery sequence and acceptance

1. **Resolve direction:** audience, wording, visual identity, first-launch coverage,
   demo expectations, and hosting. Update this plan before implementation.
2. **Build the foundation:** Docusaurus structure and navigation, shared demo
   integration, source export, accessible styling, and an initial editable example.
3. **Build the narrative:** homepage with both AI workflows, components, portability,
   and motion proof; browser and native quickstarts.
4. **Build the learning path:** concepts, component and motion guides/reference,
   AI workflows, integration and delivery guides, and examples gallery.
5. **Verify and preview:** production build and broken-link checks; validate example
   documents using existing tooling; check editing/error recovery/reset, route
   disposal, responsive layout, keyboard access, reduced motion, and deployed asset
   headers. Run relevant existing native checks only if native code changes.
6. **Publish to the chosen host:** confirm the generated site and sandbox assets
   work under its actual base URL and headers, then return the deployed preview.

Launch acceptance: visitors can understand both AI workflows, edit a meaningful
screen without installing tools, find evidence of native rendering, build a native
integration from current instructions, explore Components and motion interactively,
and understand the boundaries of document deployment and platform support.

## 9. Confirmed direction and remaining choices

- Balanced technical audience; no primary persona.
- Launch with the homepage, getting started, core guides, component/style/motion
  reference, examples, and playground.
- Editable browser previews plus native recordings and device run instructions.
- Visual references: Foldkit, React, and Stripe Docs.
- Lead with beautiful, dynamic native apps and rapid server-driven delivery.
  Present both AI workflows after the core library's advantages.
- Use original Fieldtrip and Sidequest examples, excluding the older branded
  reference applications from the public website.
- Keep motion in the Docs sidebar, without a top-level navigation item.
- Explain the included agent skills, structure/behavior verification, conservative
  local corrections, and the reduction of avoidable model round trips.
- Prefer stock images for houses and scenery; retain the original game-world art.
- Use retained detail panels in the original apps for portable native interactions.

A custom domain and long-term hosting destination remain optional future choices.
The initial site is ready for local review. Private hosted publication is prepared
but has not occurred: automatic approval review requires explicit authorization
to upload the website source and build to the external Sites repository. Public
live model generation is outside the initial site; deterministic demos and a
local live-assistant guide cover the initial experience.

## Sources

Repository evidence: root and package READMEs; `docs/design/native-ui-technical-design.md`;
`docs/design/relo-ui-components-design.md`; `docs/design/relo-ui-motion-design.md`;
`components/COVERAGE.md`; `docs/testing/web-parity-matrix.md`;
`docs/examples/authoring.md`; `docs/examples/ai-chat.md`; `examples/README.md`;
`examples/motion/README.md`; `web/playground/README.md`; and playground sources.

External implementation and wording references:

- [Docusaurus installation](https://docusaurus.io/docs/installation)
- [Docusaurus MDX and React](https://docusaurus.io/docs/markdown-features/react)
- [Docusaurus live-code theme](https://docusaurus.io/docs/api/themes/@docusaurus/theme-live-codeblock)
- [Apple App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)



## Editorial revision — October 21, 2026

Use concrete feature descriptions, complete sentences, and examples before claims.
Replace decorative headings and vague promises with the action or concept a reader
will learn. Keep the approved homepage headline. Describe platform limits where
relevant, without repeating internal release-gate language throughout the guides.

The AI section has two paths: **Write Relo with AI** (source context, authoring skills,
review, checks, and delivery) and **Build AI-driven apps** (generated native interfaces,
local interaction, app services, and persistent data). The task-list tutorial follows
the included assistant from tool output through XML, verification, native sessions,
and saved changes. Verification is shared reference material. Experiments belong
under Integrate & ship, because they do not require AI.

Tone references reviewed: [React Native](https://reactnative.dev/),
[Cloudflare developer platform](https://www.cloudflare.com/developer-platform/), and
[Cloudflare's Agent Lee article](https://blog.cloudflare.com/introducing-agent-lee/).
The development guidance draws on the source-context approach in
[Foldkit's AI guide](https://foldkit.dev/ai/overview) and
[Effect's coding-agent article](https://effect.website/blog/the-one-weird-git-trick-that-makes-coding-agents-more-effect-ive).
Claims about Relo tools and behavior are checked against this repository's code.


## Demo art direction — October 22, 2026

Bring the original apps closer to the Airbnb and Steam references while retaining
Fieldtrip and Sidequest names, palettes, and fictional content. Fieldtrip uses a
search-first header, category navigation, horizontal listing and destination shelves,
photo overlays, swipeable galleries, saved collections, and detailed stay planning.
Sidequest uses its dark purple palette for a sale-led storefront, interactive
featured games, artwork cards, discount prices, genre tiles, compact catalog rows,
product details, wishlists, and a bag with an item-derived total.

The shared backend remains the source for browser and native demos. No platform
forks or custom native per-screen renderers are introduced. New stock-photo uses
are documented with the existing image provenance. Local native recordings are
recaptured from the updated walkthroughs.
