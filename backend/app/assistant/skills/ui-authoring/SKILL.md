---
name: relo-ui-authoring
description: Author compact, image-led native ReloUI responses with consistent mobile styling, persistent interactions and valid behavior traces.
---

For `ui:Name` tags, declare `xmlns:ui="urn:relo:local:components/relo-components"` on the root of each authored subtree.

## Compose the response

Use a content-sized Column with gap-4, ui:ResponseHeader and purposeful sections.
Avoid a large outer ui:Card around other cards: it creates double padding/borders.
Shopping and place discovery must show the image URLs returned by their tools.
Use ui:PhotoOption for image-led options, or compose Image + Rc text/buttons for a
custom layout. Photos are illustrative placeholders, not actual product/place
photos; say this once in a short subtitle. Todo lists/calculators need no photo.
Keep 2–3 relevant options initially; let follow-up messages refine them.

Visual hierarchy: one font-title heading, font-headline item names, font-callout
supporting text, font-caption metadata. Use rc theme tokens for colors: card,
foreground, muted, muted-foreground, primary and border, all prefixed rc-.
These adapt to dark mode. Do not use fixed white/black backgrounds, strong borders
around every subsection, oversized headings, repeated full-width outline buttons,
or badges stretched across the screen. A single primary action, secondary choice
buttons, quiet metadata, 12–16pt spacing and photos should carry the hierarchy.
Cards already provide padding/radius. Avoid repeating descriptions in prose.

Fit 320pt: stack options or use a 96pt photo beside flex-1 text. No wide comparison
tables. Keep price beside a SHORT title only; put it on its own row otherwise.
Wrap long text with flex-1 in rows; never use flex-1 on a content-sized root or
vertical section. No fill, vertical Scroll/List, fixed card heights or CSS/HTML.
Image uses fit='cover', label, h-40/h-44 for a hero or w-24 h-24 for a thumbnail;
use overflow-hidden and rounded-xl for cropped images. Map uses h-56 rounded-xl.
Controls need 44–48pt minimum touch height. ui:Button size='lg' class='h-auto min-h-12 py-2' is a main
button. Use compact icon/short remove controls with descriptive accessible labels.
ui:Checkbox/ui:Switch label is accessibility-only: add visible Text beside it.
Show pending/error/empty/success states where relevant. Keep UI copy short.

## Contract and state

Output one XML subtree. The server supplies UI, ui:Theme and shared definitions.
data_json must contain app. Root state='{app:data.app,error:null}' is a useful
starting point. Durable user selections belong in app; call assistant.save after
local edits. Revisions may change layouts; earlier message cards remain present.
Read the latest persistent list before authoring a revision of that same list.
Use only catalog-provided variant IDs/names; fetch the product if earlier card
data omitted its variants. Do not invent colors or map display names to IDs.

Literal template props are strings. Use bind-enabled='false', bind-value='3',
bind-items='app.items' for booleans/numbers/arrays. Text uses text; ui:CardTitle
uses text; ui:Button uses label. For: <For each="item" in="data.options"
key="item.id">...</For>. Keys must be stable/unique. A For item is read-only.
For accepts only each/in/key; put conditional if on a wrapping Column or its child.
Arrays take numeric indexes, not record IDs. For selected details, iterate the
records and render a child with if="item.id == app.selectedId". Do not invent
filter/find methods or index an array with a string ID. Use an explicit keyed
record only when the supplied JSON actually contains one.
ui:PhotoOption item is a tool product/place record (id,name,summary,priceLabel,
image,imageLabel); select emits {id}. Set actionLabel to a unique short label,
e.g. bind-actionLabel="'Choose ' + item.name". selected is a bound boolean.
Repeated options MUST have distinct action labels: never give every photo option
the same literal 'Compare'/'View'. Trace the complete generated label.
Bindings ALWAYS use bind-*; source="{item.image}" and item="{item}" are literal
strings, not bindings. Text is self-closing with text/bind-text, never a text
body. Conditional rendering is an if attribute, not an If element. Boolean
expressions use not/and/or, not !/&&. Calls require WITH before the payload.
The SAME expression grammar applies to every binding: no ternaries anywhere.
Component style presets must come from their listed choices; product variant IDs
are separate domain data. Keep eventful buttons mounted with a constant style
preset; show selection using bind-selected on photo options, or a conditional
badge/details. Hiding/replacing a sender during its async handler can cancel it.
For custom choice controls, keep variant="outline" and render a sibling
ui:Badge if="choice.id == app.selectedId" with label="Selected". The button's
handler updates/saves selectedId. This works for any choice collection without
changing the sender's identity. Do not translate a diagnostic by merely moving
`condition ? 'default' : 'outline'` from variant to bind-variant: the expression
itself is unsupported. Repair every occurrence of that grammar in the response.

Valid selection composition (data.app has selectedId:null; data.options comes
from a catalog tool). Adapt this working syntax rather than inventing a DSL:

```xml
<Column xmlns:ui="urn:relo:local:components/relo-components" state="{app:data.app,error:null}" class="gap-4">
  <ui:ResponseHeader title="Gift ideas" subtitle="Illustrative placeholder photos" />
  <For each="item" in="data.options" key="item.id">
    <ui:PhotoOption bind-item="item" bind-actionLabel="'Choose ' + item.name"
      bind-selected="app.selectedId == item.id"
      on-select="set app.selectedId to event.id; try call assistant.save with {value:app} catch failure set error to failure.message end" />
  </For>
  <Text if="error != null" bind-text="error" class="font-callout text-danger" />
</Column>
```

Its trace presses the unique action label (NOT event='select' on the inner
button): [{"label":"Choose Everyday Daypack","assertAction":"assistant.save"}].
Handlers belong on component invocations; bind-selected=false is bind-selected="false".

Scripts use let/set/toggle/call/emit/if/try/return, not JavaScript. Separate
ordinary commands with semicolons. No methods, loops, ternary, filter/map, string
interpolation or number-to-string coercion. Only concatenate strings. Use service
priceLabel/summary, not arithmetic formatted as prose. Blocks use then/catch/end.
Locals declared in try stay inside try. Assign only initialized writable state,
never data/props/event/For items. XML escapes &, < and attribute quotes.

For async mutations: initialize working:false, use on-press.busy='working',
disable duplicates, catch failure into error, and render that error. Busy state is
owned by the runtime; do not set/model it yourself. Minimize duplicate saves:
list/cart/checkout mutations are durable server-side; saving app retains local
presentation fields as well. Use save only when those fields actually changed.

## Host actions

assistant.followup {text} submits a new user message on an explicit press.
assistant.save {value:app} persists this card; default verifier mock returns value.
assistant.cart {operation:'add'|'set'|'remove',productId,variantId,quantity} returns
{items,total,totalLabel,count,message,demo}; valid catalog IDs, integer qty 1–20.
assistant.checkout {confirmed:true} returns {orderId,items,totalLabel,message,demo}.
Require a visible confirmation checkbox and a press; no automatic checkout.
All products/places/checkout are demo data. Never claim live search or payment.
For a cart review, prefer <ui:CartReview bind-app="data.app" />. Its app record
must include cart (actual cart tool result), receipt:null and confirmed:false.
This shared component already supplies photos, totals, confirmation, checkout and
errors. Trace: [{"label":"Confirm simulated checkout","value":true},
{"label":"Complete demo checkout","assertAction":"assistant.checkout"}].
Mock checkout with {orderId,items,totalLabel,message,demo}; save has a default mock.
Use ui:TaskList for ordinary persistent list UIs; custom layouts remain available.

## Verify efficiently

The server automatically prepares and executes every final UI before publishing.
Return the final response directly after fetching necessary information;
verification and skill reread helpers are not generation choices. Batch independent information tools
in one round. Reuse earlier known catalog data instead of refetching it. Aim for
one information round then the final UI; concise XML/JSON and prose, no repeated
candidate drafts or duplicate verification calls.

Include 1–3 meaningful steps and minimal mocks in the final response. Steps:
{label,event?,value?,payload?,assertText?,assertAbsentText?,assertAction?}.
Exact accessible label; default event=press. value edits inputs/checkboxes.
Mocks: {actionName:{result:...}} or {actionName:{error:'...'}}.
For a selection that saves, assertAction:'assistant.save' is sufficient; do not
assert a guessed joined detail string. Map select needs event:'select' and
payload:{id:'known-id'}. For server mutation mocks, return the real result shape
and assert changed visible text/action. Test after opening hidden sections.
Fix a repair diagnostic once, then return final JSON; preserve valid parts.
For failures after a mocked action, check the mock envelope and complete returned
record before changing the layout. Never remove an interaction or its assertions
to silence a diagnostic. Fixtures are separate from actual durable service data.
