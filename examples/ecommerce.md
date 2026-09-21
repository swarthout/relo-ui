# Ecommerce product detail

A product page with reusable labeled sections, variant and quantity selection, an add-to-cart action, and host-owned cart/checkout navigation. Price display comes from the server; the cart service remains authoritative for price and stock.

## Data

```json
{
  "product": {"id": "mug-1", "name": "Everyday mug", "description": "A sturdy ceramic mug for slow mornings."},
  "variants": [
    {"id": "mug-oat", "label": "Oat", "priceLabel": "$24.00"},
    {"id": "mug-blue", "label": "Ocean", "priceLabel": "$26.00"}
  ],
  "quantities": [{"value": 1, "label": "1"}, {"value": 2, "label": "2"}, {"value": 3, "label": "3"}]
}
```

## Template

```xml
<UI>
  <Component name="ProductSection" props="title">
    <Column class="gap-2">
      <Text bind-text="props.title" class="font-headline text-primary" />
      <Slot />
    </Column>
  </Component>

  <Scroll class="fill">
    <Column state="{variant: data.variants[0], quantity: data.quantities[0],
                    adding: false, confirmation: null, error: null}"
            class="p-4 gap-4 bg-background">
      <Text bind-text="data.product.name" class="font-title text-primary" />
      <Text bind-text="data.product.description" class="font-body text-secondary" />
      <ProductSection title="Choose a color">
        <Row class="gap-2">
          <For each="choice" in="data.variants" key="choice.id">
            <Button bind-title="choice.label" class="button-plain"
                    bind-enabled="not adding"
                    on-press="set variant to choice; set confirmation to null" />
          </For>
        </Row>
        <Text bind-text="'Selected: ' + variant.label" class="font-body text-primary" />
      </ProductSection>
      <ProductSection title="Quantity">
        <Row class="gap-2">
          <For each="option" in="data.quantities" key="option.value">
            <Button bind-title="option.label" class="button-plain"
                    bind-enabled="not adding"
                    on-press="set quantity to option; set confirmation to null" />
          </For>
        </Row>
        <Text bind-text="'Quantity: ' + quantity.label" class="font-body text-primary" />
      </ProductSection>
      <Text bind-text="variant.priceLabel + ' each'" class="font-headline text-primary" />
      <Button title="Add to cart" class="button-prominent"
              bind-enabled="not adding" on-press.busy="adding"
              on-press="
                let selection be {productId: data.product.id, variantId: variant.id,
                                  quantity: quantity.value};
                set error to null;
                set confirmation to null;
                try
                  call cart.add with selection into result;
                  set confirmation to result.message
                catch failure
                  set error to failure.message
                end
              " />
      <Progress show="adding" label="Adding to cart" />
      <Text if="confirmation != null" bind-text="confirmation"
            class="font-body text-primary" />
      <Text if="error != null" bind-text="error" class="font-body text-danger" />
      <Button title="View cart" class="button-plain"
              bind-enabled="not adding" on-press="navigate 'cart'" />
    </Column>
  </Scroll>
</UI>
```

## Host integration

| Integration | Example values |
| --- | --- |
| `cart.add` | Input `{productId: "mug-1", variantId: "mug-blue", quantity: 2}` → output `{message: "Added 2 Ocean mugs to your cart."}` |
| `cart` route | Empty record; open the existing cart and checkout flow |

Supply at least one variant and quantity; an unavailable product should receive a separately authored unavailable page. Selection is a local draft and stays fixed during the add request. The host service owns cart state, inventory checks and retry deduplication; disabling the button does not itself guarantee exactly-once server writes. No checkout or payment credentials enter scripts.
