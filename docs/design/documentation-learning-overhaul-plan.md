# Documentation learning and reference overhaul

Status: implemented in the repository; production build and verification are available locally.
Date: 1 November 2026

## Goal and scope

Make the public documentation work for two common tasks: learning Relo UI one
concept at a time, and finding the exact syntax and behavior of a known API.
Use small, runnable examples throughout. Fieldtrip and Sidequest remain the
examples of how the system works together.

This plan supersedes the learning, navigation, reference, and demo organization
in `documentation-website-plan.md`. Preserve its product positioning, shared
runtime/backend architecture, and platform boundaries. This is a documentation
and example-authoring project; it does not require protocol or renderer changes.
The homepage only needs entry-point and demo adjustments to support the new paths.

## Findings from the current site

| Current material | Learning or lookup problem | Proposed change |
| --- | --- | --- |
| `first-screen.mdx` | Starts with state, handlers, bindings, and classes, then introduces components and delivery | Start with static XML; add each capability in a separate lesson |
| `concepts/state.mdx` | Combines server data, expressions, local state, controlled inputs, host bindings, and lifetime | Separate these topics and state their prerequisites |
| `concepts/layout.mdx` | Uses the complete Fieldtrip app to illustrate bounded scrolling | Demonstrate one bounded scrolling column |
| Motion sidebar | Starts with springs, then groups appearance with transforms, size with reordering, and timing with policy/lifecycle | Teach basic target changes first; split guides and API lookup |
| Motion demos | Reuses `spring-lab` on three pages; other embeds are multi-section animation galleries | Give each lesson a small example that demonstrates its own subject |
| Reference sidebar | Four broad pages; detailed grammar and utility rules often require leaving the website | Add browsable API families, dedicated pages, and stable anchors |
| Components catalog | Reuses a whole form, game store, or presence gallery across unrelated subjects | Give components individual usage/API pages and focused examples |
| Component API browser | Family selection and raw prop declarations require client-side loading | Generate static, linkable reference content; retain useful catalog filtering |
| Search | Mostly page-level text, plus component-family entries; no section-level results | Index API names, utility patterns, headings, and direct component/prop destinations |

The existing counter is already small. The problem is also how many new ideas a
lesson introduces, not simply the number of XML lines.

## What to borrow from Tailwind

Use Tailwind's [topic navigation](https://tailwindcss.com/docs),
[transition reference](https://tailwindcss.com/docs/transition-property), and
[animation examples](https://tailwindcss.com/docs/animation) as structural references:

- Group lookup pages by API family and label them with names developers search for.
- Start reference pages with a compact syntax/behavior table.
- Follow with small examples that each answer one question.
- Keep an on-page outline and direct links to related features.

Adapt these patterns to Relo's document language and native behavior. Relo does
not execute CSS and does not implement every Tailwind utility. Defaults, units,
validation, platform coverage, and motion behavior must come from implemented
Relo APIs and tests. Tailwind's reference navigation is useful for lookup; Relo
also needs an explicit ordered path for beginners.

## 1. Separate learning from reference

Proposed top navigation: **Docs · Reference · Examples · Playground · GitHub**.
Docs opens the learning path and task guides. Reference opens a searchable API
index with Components prominently listed. Existing Components URLs remain usable;
the component library stays directly accessible from the reference navigation.
Motion stays within documentation, with both lessons and reference entries.

### Docs: ordered lessons, then task guides

| Order | Lesson | New idea and example |
| --- | --- | --- |
| 1 | Your first screen | Static `Text` inside a `Column`; edit a label in the browser |
| 2 | Arrange a screen | `Row`, `Column`, spacing, and bounded sizing; two boxes and a label |
| 3 | Style a screen | Literal classes and semantic tokens; one styled panel |
| 4 | Display data | `data` and `bind-*`; a greeting from one JSON field |
| 5 | Respond to a press | Local `state`, `on-press`, and `set`; a counter |
| 6 | Edit a value | `model`; one input and a readout |
| 7 | Show conditional content | `show` first, then `if`; a reveal with a small state-lifetime comparison |
| 8 | Render a collection | `For`, item scope, and stable `key`; three rows |
| 9 | Reuse a component | Definition, invocation, and props; two instances of one small component |
| 10 | Compose components | Slots and emitted events, introduced in separate examples |
| 11 | Call your app | One registered action, then result/error handling |
| 12 | Deliver a document | `source` + `data`, one backend response, then platform integration links |

The introduction should explain the document/host relationship briefly and link
to the first lesson. Browser-first learning requires no local setup. Keep native
setup available immediately as a parallel entry point rather than a prerequisite.
Introduce prebuilt Components after the reader has seen a primitive and a binding;
do not require understanding component assembly to edit the first screen.

After the lessons, group independent task guides under layout and scrolling,
state and identity, styling and themes, motion, components, host integration,
delivery, and AI. Put async ownership, host bindings, navigation, native adapters,
and AI workflows in these guides after their prerequisites. Keep all existing
integration and AI content reachable with explicit prerequisites and cross-links.

### Reference: API names and complete contracts

Provide a reference landing page with a searchable index and a sidebar organized as:

| Group | Page granularity |
| --- | --- |
| Document format | Envelope, XML root/definitions, validation and limits |
| Attributes and control flow | `class` / `bind-class`, `bind-*`, `state`, `model`, `show`, `if`, `key`, `ref`, `For` |
| Expressions | Values, operators, scope, and supported functions |
| Events and commands | `on-*`, modifiers/concurrency, and individual command forms such as `set`, `call`, and `emit` |
| Native primitives | One page per registered built-in, grouped by purpose |
| Relo UI Components | One page per public component family; stable sections for each export, prop, event, and slot |
| Layout and style utilities | Layout, flex/grid, spacing, sizing, typography, colors, borders, shadows, and variants; split by property/family |
| Transforms | Translate, scale, rotate, and transform origin |
| Transitions and animation | Property selection, springs, tween, duration, easing, delay, layout movement, enter/exit, loops, and policy |
| Themes and environment | Native tokens, `rc-*` tokens, theme/direction scopes, and environment selectors |
| Host APIs | Existing iOS, Android, and Web session/registration/lifecycle APIs, grouped by platform |
| Diagnostics | Preparation/runtime errors, source locations, recovery, and common symptoms |

Create pages at the level of a coherent API family, with direct anchors for
individual forms. Avoid a separate page for every numeric suffix. Keep native
primitives distinct from `Rc*` XML components and host SDK APIs.

Every reference page follows a common template: purpose; quick syntax table;
types/values, units, defaults and bounds; minimal working example; interactions
and precedence; validation failures; relevant platform/accessibility notes;
related lesson and APIs. Omit sections that do not apply. Important API facts
must render as static HTML and remain useful if the interactive preview fails.

## 2. Rebuild motion as a learning sequence

State the prerequisites once: local state, `bind-class`, and classes as target
values. Then teach the following sequence. Each row has a separate minimal demo.

| Order | Lesson | Demonstration and boundary |
| --- | --- | --- |
| 1 | Animate a value change | Toggle one box between two opacity values; compare with/without `transition-opacity`; explain the default spring |
| 2 | Choose what transitions | Change opacity and color together, select one channel, then introduce the supported combined selector and selector precedence |
| 3 | Use fixed timing | Same opacity example with `tween`, then duration, easing, and delay added one at a time |
| 4 | Tune a spring | Move one box along one axis; presets first, response/damping next, then reverse while moving; link raw physics settings as advanced reference |
| 5 | Animate appearance | Separate color, radius, border, and shadow examples |
| 6 | Animate transforms | Separate translate, scale, rotate, and origin examples; then logical direction and measured `*-full` translation |
| 7 | Animate size and spacing | One explicit width change, one retained expansion, and one gap change; explain real layout versus painted transforms |
| 8 | Animate layout movement | Reorder three keyed rows with `layout-position`; identify what identity preserves |
| 9 | Animate entering and leaving | `show` with one fade first, `enter:` / `exit:` next, then a focused `show` versus `if` lifetime comparison |
| 10 | Animate a surface | One dialog, then one sheet; reuse the prior presence lesson and demonstrate reopening |
| 11 | Animate control values | One numeric control with `transition-value`; explain immediate logical updates and direct manipulation |
| 12 | Add loading effects | Separate spin/pulse examples with a usable static loading state |
| 13 | Apply motion policy | Compare system/reduced/off on one existing interaction; scoped policy and lifecycle details follow |

Introduce reduced-motion behavior in the first lesson as a short, visible note
and provide a policy control throughout. The final lesson explains the complete
policy/lifecycle contract; accessibility is not deferred until then.

Reference pages must explicitly cover common points of confusion:

- Property selection and animation response are separate choices.
- Continuous transitions default to springs, including appearance channels.
- `duration-*` / `ease-*` require effective `tween`; spring response is not duration.
- Transition selectors follow Relo's resolution rules; listing selectors does not
  necessarily combine them. Do not imply support for `transition-all`.
- `transition-none`, `layout-none`, `animate-none`, and `motion-none` have different scopes.
- `show` retains logical instances; `if` removes them.
- Reduced and off currently snap channels; documents cannot override a reduced host policy.

Confirm all details against current implementation/tests before publishing. Link
the motion engineering design from contributor material, while making the public
reference sufficient for authoring.

## 3. Replace showcase embeds with focused examples

Use shared, topic-oriented XML under `examples/` and the current assembly/export
pipeline. Prefer primitives until a library component is the subject. Target
roughly 5–20 authored lines for basic demos; allow more when the API needs it.
Keep assembled definitions available separately. Each example has one learning
objective, one primary interaction, an expected visible result, and one suggested
edit. Prerequisite code may recur; unrelated features should not.

Initial replacement inventory:

| Current embed | Replacement |
| --- | --- |
| Intro's default travel card | Static greeting with an editable label |
| First-screen counter plus delivery discussion | Static first screen; counter moves to the interaction lesson |
| Fieldtrip in layout guide | Bounded scrolling column with enough rows to scroll |
| Dynamic offer in state guide | Separate data greeting, counter, controlled input, and data-update/state-retention examples |
| Settings screen in actions guide | One Save button with a small bundled action mock and visible result |
| Beautiful form in styles/buttons/forms pages | One themed panel, button variants, input, and validation as separate demos |
| Sidequest in collections page | Three keyed cards/rows and one selection |
| Task response in feedback page | One progress or status example |
| Motion transforms/layout/presence galleries | Individual examples from the motion sequence above |
| Presence gallery in overlays page | Independent dialog and sheet examples |

Add lesson/topic metadata to the exported demo catalog so the playground can group
examples by subject and link back to their guide/reference. Reuse that metadata
for a focused-examples index. Keep Fieldtrip and Sidequest prominent as full apps
on the Examples page, with a clearly labeled collection of focused examples beside
them. Add links from the apps to relevant lessons rather than embedding the apps
in those lessons. Preserve the existing native animation studio as a comprehensive
exploration/verification tool; it need not become the beginner teaching material.

Keep XML/data editing, reset, download, error diagnostics, and open-in-playground
working. Inline lessons should foreground the relevant source and interaction;
use the existing advanced disclosure for definitions/environment/events, and show
topic-specific controls when needed. Preserve the shared preview sandbox and host
mock behavior. Display a readable static snippet before the engine loads.

## 4. Make lookup reliable

- Add a visible Reference entry, grouped sidebar, breadcrumbs, and on-page outline.
- Generate canonical pages/anchors for component exports and individual API forms.
- Index headings and API sections, not only whole pages. Include utility patterns,
  component names, props/events, commands, and supported values.
- Rank exact API-name matches ahead of body matches. Add curated aliases such as
  “animation speed” → spring response / tween duration, “hide” → `show` / `if`, and
  “padding” → spacing utilities. Show section/category context in results.
- Include focused examples and full apps in search with clear result labels.
- Keep old document routes and `?component=...` links working through redirects or
  compatibility handling. Record old anchors as well as routes during migration.
- Ensure reference facts are available without JavaScript; use client code for
  filtering and interactive examples rather than as the sole API-content source.

Continue deriving Components names, dependencies, props, slots, and events from
`components/registry/index.json` and actual XML, improving structured extraction
where needed. The current generator emits raw declarations and directly detected
events, so manually review forwarding and inherited contracts. Native primitive
props and utility grammar need their own verified sources; do not infer complete
contracts from the Components registry or historical design sketches. Generate
mechanical facts where reliable and author explanations, examples, and boundaries.

## 5. Implementation order and reviewable milestones

| Phase | Deliverable | Completion condition |
| --- | --- | --- |
| 1. Inventory and structure | Page/API coverage inventory, old-to-new route/anchor map, proposed sidebar, lesson/reference templates | Every existing page has a destination; supported API families have an owner/source |
| 2. Prove the pattern | First three beginner lessons; opacity, tween, and spring lessons; matching reference pages; small demos | A reader can follow the lessons in order and find exact syntax without reading later chapters |
| 3. Navigation and reference | Reference entry/index, static component pages, split utility/grammar pages, section search, redirects | Exact-name searches and sidebar lookup reach the correct API section |
| 4. Complete the learning content | Remaining lessons, motion sequence, task-guide edits, focused demo catalog | Each lesson states prerequisites and introduces one main concept; broad embeds are replaced |
| 5. Examples and verification | Topic-based playground/examples index, app cross-links, link/content/demo review | Acceptance checks below pass; route compatibility is preserved |

Principal files: `website/sidebars.ts`, `website/docusaurus.config.ts`,
`website/docs/`, `website/src/pages/examples/`, `website/src/pages/playground.tsx`,
`website/src/components/ReloDemo.tsx`, `website/src/components/ComponentApi.tsx`,
`website/src/theme/SearchBar/index.tsx`, `website/tools/prepare.py`,
`web/tools/export_examples.py`, and shared example sources under `examples/`.
Update `website/README.md` with the final authoring conventions. Generated pages
and assets should use an ignored generation directory; author-maintained MDX stays
under version control. Avoid editing generated `static/demos` output directly.

## 6. Acceptance and validation

Learning checks:

- A new reader can edit a static screen before encountering state, component
  definitions, host services, AI, or delivery details.
- Every lesson states its objective, uses only explained prerequisites, and ends
  with a small change the reader can make and observe.
- A reader can learn opacity transitions without first learning spring tuning,
  transforms, retained surfaces, or layout identity.
- Full app examples remain available, with source and native run instructions.

Lookup checks:

- From Reference, a reader reaches a specific API within two sidebar/index
  selections; its default/type/units and minimal example are visible on that page.
- Queries including `model`, `show`, `if`, `key`, `RcButton`, `transition-opacity`,
  `duration-300`, `spring-response`, and `motion-none` place the intended reference
  section in the top three results.
- Component props/events and utility patterns have stable direct links. Existing
  routes and component-family query links resolve to equivalent new material.
- No standard authoring question requires opening an internal design document.

Implementation checks:

- Run `scripts/docs typecheck` and `scripts/docs build`; resolve broken links.
- Validate newly authored documents using the existing assembly and runtime
  preparation paths. Exercise their primary interaction and expected result;
  XML well-formedness alone is insufficient.
- Add targeted checks for search ranking/destinations and route compatibility.
  Check the generated API inventory against its source metadata for missing entries.
- In production preview, verify editing, data updates, reset, invalid-edit recovery,
  downloads, playground handoff, and navigation teardown on representative demos.
- Review sidebar/search and code/preview layouts at narrow and desktop widths;
  check keyboard navigation, readable static content, light/dark, RTL where relevant,
  and reduced motion.
- Verify new portable examples on iOS/Android where supported using `scripts/ios`
  and `scripts/android`. Record actual platform gaps rather than implying browser
  preview establishes native parity. Use current Android behavior/tests as the
  UIKit parity baseline. Run relevant existing checks; a docs-only change does
  not require the entire native performance suite.

The planning change itself requires document/link review only. Build and runtime
checks apply when the website and examples are implemented.

## Implementation record

The implementation adds the ordered learning path, separate Reference navigation,
static reference pages for all 28 built-ins and 60 component families, focused
motion lessons, 46 shared teaching documents, topic-based playground/examples
navigation, section/API search, and legacy route/anchor checks. A local message
assignment introduces interaction before numeric formatting (expressions do not
implicitly convert numbers into strings). Definitions are editable in their own
tab. Authored snippets expand from the shared XML during content staging.

Verification commands and their scope are maintained in `website/README.md`.
The output remains local; no hosted publication is part of this implementation.
