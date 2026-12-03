# Interactive AI chat example

The iOS gallery's **AI chat · interactive responses** destination is a persistent,
general-purpose assistant. It can answer in prose or author a native ReloUI card
containing layouts, controls, state and behavior. Every card is a self-contained
Relo document, composed from shared app-owned XML components. Successive messages
can contain different UIs; previous cards retain their source and sessions.

## Run

```sh
scripts/backend setup
scripts/backend stop
scripts/ios examples
```

`setup` installs the optional pinned OpenAI/LangGraph dependencies into
`backend/.venv`. The default verifier is the prebuilt Rust CLI; install its server
archive as described in [distribution](../../rust/DISTRIBUTION.md). Set
`RELO_CHAT_ENGINE=swift` during setup to build the optional Swift verifier, or
`RELO_CHAT_ENGINE=rust-python` to use an installed Rust Python binding. The backend helper
uses that virtualenv when it exists. Open **AI chat** in the gallery. A direct
launch is `scripts/ios examples --screen ai-chat`; add `--appearance dark` for a
dark appearance preview.

Keep credentials in the ignored `backend/.env.openai`. The loader accepts a plain
API key or dotenv settings (`OPENAI_API_KEY`, optional `OPENAI_BASE_URL`,
`OPENAI_ORG_ID`, `OPENAI_PROJECT_ID`). Existing environment settings take precedence.
Credentials are read only by the backend, never included in documents or native
app resources. GPT-6 Luna uses the Responses API with **low** reasoning, as requested.

Conversation, list, cart, card state and simulated receipt data live in
`artifacts/chat/conversations.sqlite3`. The app retains its local owner ID in
UserDefaults, so reopening or relaunching resumes the same conversations.
Use Chats to reopen history and New chat to create a separate conversation.
`RELO_CHAT_DB` overrides the database path; `RELO_CHAT_VALIDATOR` overrides the
headless executable (default `artifacts/rust/server/relo` for `rust-cli`,
`artifacts/chat/relo-chat-validate` for `swift`).

For a direct Python launch with AI support:

```sh
backend/.venv/bin/python backend/server.py --host 127.0.0.1 --port 8080
```

The original Android chat demo and its endpoints continue to use their original
fixed card types and simulated streaming. The AI backend extension and component
definitions are shared; there is no iOS-specific backend/template fork.

## Examples to try

- “Help me find a gift under $60 for a friend who likes coffee and walking.”
  Follow with “Compare the coffee kit and daypack,” choose a color, add to the cart,
  request a cart review, and use the explicit simulated-checkout confirmation.
- “Build a todo app for my weekend with book tickets, pack my bag, and water plants.”
  Add/check/remove tasks. Then ask for a compact view of the same list with completed
  and remaining sections. Reopening retains the list and card application data.
- “Build a grocery list with milk, eggs, apples and coffee.”
- “Show vegetarian-friendly demo restaurants in San Francisco on an interactive map.”
  Select a pin or card. Then ask for a compact alternative layout.
- “Plan a relaxed Lisbon weekend with demo stays and walking stops on a map.”
- Ordinary writing/explanation questions receive normal prose when a UI adds little.

The curated catalog and fictional place records are illustrative. Prices and
variant/quantity validation belong to the backend. Checkout creates an idempotent
demo receipt and clears the demo cart; it never collects a payment. MapKit renders
the map and pins, with no location permission or hidden live place-search service.
Product/place lookup and cart tools supply stable HTTPS photos from
[Lorem Picsum](https://picsum.photos/), with accessible image descriptions. They
are illustrative placeholders rather than photographs of the actual demo records.
The image loader fetches them normally and caches them; generated responses may
use only supplied catalog image URLs. Shared `ui:PhotoOption`, `ui:ResponseHeader`,
`ui:CartReview` and `ui:TaskList` components provide consistent photos, hierarchy,
checkout and list interactions without generating those scripts repeatedly.

## Implementation

`backend/app/assistant/graph.py` builds a LangGraph `StateGraph` with model, tool
and verification nodes. Generation tool calls inspect products/places,
create/read lists and update an explicitly requested cart. Development tools can
also read skills and validate UI/behavior independently.
Final responses contain prose plus an authored XML subtree, JSON data and a
behavior trace. The server assembles only the needed transitive component definitions
and the neutral theme. It validates/prepares the result in real ReloCore and runs
the interaction trace before publishing a complete card. Up to three failed
final verifications can be repaired, within an overall ten-model-call bound.

Generated cards expose only the documented assistant actions and a bounded Map
registration. No protocol changes or additional scripting grammar were introduced.
The verifier returns diagnostics, visible text/controls, action payloads and output
events. It can also inject service failures. This proves syntax/preflight and the
specified interactions; it does not exhaustively prove every possible dynamic path.
Native tests cover real actions and layout separately.

Authoring guidance lives in `backend/app/assistant/skills/`: all three skills,
`ui-authoring`, `mini-apps` and `maps`, are included in one cached instruction prefix.
`read_skill` is available to development tools; generation already has the guidance.
Component signatures and allowed style presets come from the actual shared XML. Guidance covers semantic
styling, mobile layout, visible/accessibility labels, state ownership, script scope,
handled async errors, persistence and meaningful verification traces.
The prefix has an explicit prompt-cache breakpoint; normal conversation history
stays in order and mutable card state goes at the end. Model requests use low
verbosity and a 5,000-token output budget. Guidance asks for one batched information
round followed by the final response, without redundant skill/verification calls.
Responses `allowed_tools` constrains generation to information/action tools while
keeping the full schemas stable for caching. Native verification helpers remain
available to development tools; LangGraph automatically invokes verification on
every final candidate instead of asking the model to serialize a separate draft.
These choices follow OpenAI's [prompt caching](https://developers.openai.com/api/docs/guides/prompt-caching)
and [latency optimization](https://developers.openai.com/api/docs/guides/latency-optimization) guidance.

### Local repairs before another model call

`backend/app/assistant/repairs.py` canonicalizes authoring syntax locally:

- Escape bare ampersands and less-than signs in XML attributes.
- Convert a plain `Text` body into its `text` attribute.
- Convert exact `{record.path}` literals on image/typed component props into
  explicit `bind-*` attributes; ordinary text/copy remains literal.
- Bind exact `{item.field}` display references inside their matching `For`
  scope, so names/prices render from records rather than showing brace placeholders.
- Translate `!`, `&&` and `||` outside quoted expressions into `not`, `and` and `or`;
  insert missing `with` before a known assistant call's explicit record payload.
- Bind known boolean component props written as literal `true`/`false` and compile
  a simple leaf Text ternary into two conditional Text nodes, preserving both
  branches and the existing visibility guard.
- Accept JSON-compatible literal records/arrays with single quotes, trailing
  commas or Python boolean/null spellings, then decode canonical strict JSON.
- Close missing final JSON delimiters when the existing values/strings are
  complete and strict decoding succeeds, and wrap a flat mock action result in
  its required `result` envelope. Never fill a missing value or unfinished string.
- Add the known `ui:CartReview` app wrapper when a complete demo cart was placed
  directly in app and explicit receipt/confirmation fields were supplied beside it.
  Preserve existing fields and never infer confirmation or cart values.

Every repaired UI still passes the real ReloCore parser, type/state checks and
the original behavior assertions. The server retains `authoredSource` and records
applied rules in `metrics.local_repairs`; published documents contain the verified
canonical source. It does not invent values/state, fix unknown services, remove
assertions or hide behavior failures. Duplicate keys, nonfinite numbers, calls,
operators, implicit string concatenation and ambiguous malformed JSON are rejected.
Structural or behavioral errors still use the bounded model repair loop.
Diagnostics name the actual component's allowed presets, and interaction errors
are reported before secondary text assertions. An action assertion attached to a
step must observe a new call from that step, rather than passing because an earlier
step called the same action. Guidance addresses failure classes with general
working patterns: stable choice controls, unique repeated labels, numeric array
indexes, complete result envelopes and preserved interaction assertions.

For an opt-in failure review, set `RELO_CHAT_FAILURE_LOG` to a file under
`artifacts/chat/`. Each line contains the original failed candidate, diagnostic
and applied local rules, without provider request headers or credentials. Logging
stops after roughly 2 MB; use a fresh file for each evaluation. This artifact is
local development data and is never shown in the chat transcript.

`AssistantService` accepts sends quickly and performs generation in bounded worker
threads, outside the demo store lock. SQLite stores stable message IDs and marks
interrupted responses retryable on restart. Failed generation preserves earlier
cards. Explicit retries reuse the failed placeholder and its original preceding
history. Authoritative list/cart/checkout results persist before answering a card
action, so immediately navigating away cannot cancel durable mutations. Card saves
validate their candidate data and merge the latest canonical list contents.
Pending responses are polled every 250 ms with ETags. Native scoped colors resolve
against the actual view appearance when nodes attach or traits change, including
layer border colors, so newly appended cards use the correct dark palette.

`AssistantViewController` owns transcript scrolling, navigation and keyboard layout.
The composer, message content, starter suggestions and generated cards use ReloUIKit
and assembled XML. `AssistantModel` owns logical card sessions; switching chats detaches
native controllers without replacing the retained sessions. Permanently leaving
the chat closes sessions and cancels host polling. The host never replaces the
whole transcript document to append a response.

## Verification and evaluation

```sh
scripts/backend test
scripts/ios core-test
scripts/ios chat-test -resultBundlePath artifacts/chat/native-tests.xcresult
scripts/backend evaluate --scenario all
scripts/ios chat-latency-test
scripts/ios chat-live-test -resultBundlePath artifacts/chat/live-native-tests.xcresult
```

`chat-test` owns a separate fixture backend on port 8091 and uses deterministic
shopping/list/map documents. It verifies real native actions, persistence,
switching chats, map selection and narrow/wide layout, plus UI walkthroughs.
Fixture loading is enabled only by the explicit `--assistant-fixtures` server flag;
it is never an AI-generation fallback.

`chat-eval` uses real API credits. It runs 12 turns: four shopping, three mini-app,
three map and two general-purpose turns, saving source, data, traces, latency,
tokens and repair counts to `artifacts/chat/evaluation.json`. Scenario selection
is available with `--scenario shopping|mini-apps|maps|general`. The evaluator exits
unsuccessfully if an interactive request produces no UI or a generation fails.

`chat-latency-test` uses real API credits and an isolated backend/database on port
8093. It sends the same 12 prompts through the actual native chat controller,
HTTP acceptance, polling, rendering and remote photo loading. Maps are tested in
dark appearance. Each run exports a report, database, result bundle and screenshots
under `artifacts/chat/latency-<timestamp>/`, and updates `evaluation.json` and its
database for subsequent generated-card layout tests.

The report separates acceptance, worker queue, history, agent initialization,
prompt construction, each OpenAI request, each local tool, native prepare/behavior
verification, SQLite persistence, HTTP transport/decode, completion-to-display,
rendering and photo readiness. It includes input/output/cached/cache-write tokens,
model repair counts and local repair rules. Final persistence/queue timing is
enriched in live snapshots from bounded in-memory telemetry; use the exported
report to retain the complete timing breakdown across backend restarts. These
measurements use a local simulator/backend, so production network latency will differ.

`chat-live-test` uses an isolated SQLite backup of that evaluation on port 8092.
It mounts the generated cards at 320/402/768pt and normal/accessibility text sizes,
checks control bounds and multiline text wrapping, and captures the real multi-message transcripts. It makes
no additional model requests. Focused chat tests are opt-in; ordinary examples
tests skip them unless their helper has enabled the corresponding test setting.

Export native screenshots with:

```sh
scripts/ios test-attachments artifacts/chat/live-native-tests.xcresult artifacts/chat/screenshots-live
```

Keep evaluations, databases, binaries, logs and screenshots under ignored artifacts/.

The latest October 8, 2026 native end-to-end run passed all 12 turns with Luna low.
Ten interactive responses took 5.05–14.90 seconds from send to display, with a
7.11-second median. Nine of those took 5.05–8.59 seconds; the comparison requiring
one model correction took 14.90 seconds. Both prose turns displayed in about
1.80 seconds. The initial UI baseline was 18–36 seconds.
The latest report is `artifacts/chat/latency-20261008-164927/report.json`.
OpenAI requests accounted for 96.9% of server time; input tokens were 86.4% cached.
Native verification took 103–247 ms and rendering 51–180 ms. Placeholder images
were ready 55–323 ms after display. These are local simulator measurements from
one run, not a latency or reliability guarantee.

Replaying 13 captured failed candidates through the local repair pipeline made
seven pass their original interaction traces without another model call. Remaining
failures included unsupported expressions, ambiguous controls and missing traces;
they remain rejected and are addressed by general authoring guidance. Backend,
native shopping/list/map walkthroughs, dark appearance and generated-card layout
tests cover these changes. UIKit has regression tests for narrow wrapped text,
pixel-aligned centered button labels and appearance changes on appended views.

This is a single-process local example using an installation owner ID, rather than
an account-authenticated service. A deployed application would supply its own
authentication and reachable HTTPS transport as with the other Relo examples.
