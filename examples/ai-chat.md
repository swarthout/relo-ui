# AI chat with structured response cards

A chat surface where assistant messages contain text plus product or hotel cards. A fixed, trusted template selects known components from block data; generated prose is never interpreted as XML or a command string.

## Data

```json
{
  "conversationId": "chat-1",
  "responding": false,
  "messages": [
    {
      "id": "message-1", "roleLabel": "You",
      "blocks": [{"id": "block-1", "kind": "text", "text": "Suggest a Lisbon stay and something to bring."}]
    },
    {
      "id": "message-2", "roleLabel": "Assistant",
      "blocks": [
        {"id": "block-2", "kind": "text", "text": "Here are two options to explore:"},
        {"id": "block-3", "kind": "hotel", "hotel": {"id": "hotel-1", "name": "Garden House", "summary": "A quiet courtyard near the old town."}},
        {"id": "block-4", "kind": "product", "product": {"id": "bag-1", "name": "Daypack", "priceLabel": "$48.00", "detail": "A lightweight bag for walks and day trips."}}
      ]
    }
  ]
}
```

## Template

```xml
<UI>
  <Component name="ProductSuggestion" props="product">
    <Column state="{expanded: false}" class="p-3 gap-2 bg-surface rounded-card">
      <Text bind-text="props.product.name" class="font-headline text-primary" />
      <Text bind-text="props.product.priceLabel" class="font-body text-secondary" />
      <Button title="Show / hide details" class="button-plain" on-press="toggle expanded" />
      <Text show="expanded" bind-text="props.product.detail" class="font-body text-secondary" />
      <Button title="View product" class="button-prominent"
              on-press="navigate 'product' with {id: props.product.id}" />
    </Column>
  </Component>

  <Component name="HotelSuggestion" props="hotel">
    <Column class="p-3 gap-2 bg-surface rounded-card">
      <Text bind-text="props.hotel.name" class="font-headline text-primary" />
      <Text bind-text="props.hotel.summary" class="font-body text-secondary" />
      <Button title="Explore this hotel" class="button-prominent"
              on-press="navigate 'hotel' with {id: props.hotel.id}" />
    </Column>
  </Component>

  <Column state="{draft: '', sending: false, error: null}"
          class="fill p-4 gap-3 bg-background">
    <Text text="Travel assistant" class="font-title text-primary" />
    <List bind-items="data.messages" class="flex-1">
      <Item name="message" key="message.id">
        <Column class="gap-2 p-3">
          <Text bind-text="message.roleLabel" class="font-caption text-secondary" />
          <For each="block" in="message.blocks" key="block.id">
            <Column class="gap-2">
              <Text if="block.kind == 'text'" bind-text="block.text"
                    class="font-body text-primary" />
              <ProductSuggestion if="block.kind == 'product'" bind-product="block.product" />
              <HotelSuggestion if="block.kind == 'hotel'" bind-hotel="block.hotel" />
              <Text if="block.kind != 'text' and block.kind != 'product' and block.kind != 'hotel'"
                    text="This response item cannot be displayed here."
                    class="font-body text-secondary" />
            </Column>
          </For>
        </Column>
      </Item>
      <Empty>
        <Text text="Ask about a trip to get started." class="font-body text-secondary" />
      </Empty>
    </List>
    <Progress show="sending or data.responding" label="Assistant is responding" />
    <Text if="error != null" bind-text="error" class="font-body text-danger" />
    <TextField label="Message" model="draft"
               bind-enabled="not sending and not data.responding" />
    <Button title="Send" class="button-prominent"
            bind-enabled="draft != '' and not sending and not data.responding"
            on-press.busy="sending"
            on-press="
              let request be {conversationId: data.conversationId, text: draft};
              set error to null;
              try
                call chat.send with request;
                set draft to ''
              catch failure
                set error to failure.message
              end
            " />
  </Column>
</UI>
```

## Host integration

| Integration | Example values |
| --- | --- |
| `chat.send` | Input `{conversationId: "chat-1", text: "Show more hotels"}` → output `{}` after accepting the message; failures throw a safe action error |
| `product` route | `{id: "bag-1"}`; existing product detail, with authoritative pricing |
| `hotel` route | `{id: "hotel-1"}`; existing hotel details/date selection |

The host appends the user message and sets `responding=true` through `session.updateData` before `chat.send` reports acceptance. It owns the stream, batches text updates into complete data records, and keeps the same message/block IDs as content grows. Do not send incomplete JSON or replace the document on each token. Add a structured card only when its required fields are complete; update its props under the same ID afterward.

The composer draft and each product card’s expansion survive message updates. A send failure keeps the draft; after acceptance, later stream failures belong to the host’s conversation state (for example, append a text block explaining the interruption), and the host clears `responding`. That flag disables a second turn while a response is in progress.

The host validates block kinds/fields and resolves product/hotel IDs before exposing data. Unknown kinds get the explicit text fallback; a new native capability still requires registration and a client release. All listed routes must exist at preflight, even if the initial conversation contains no cards. Cards offer navigation, not automatic purchases or bookings.

Host streaming jobs follow the conversation’s chosen lifetime and release session callbacks on close. Scroll position remains native; automatic “follow the newest message,” stop-generation, and rich Markdown rendering are omitted rather than introducing unspecified List commands or a script streaming API.
