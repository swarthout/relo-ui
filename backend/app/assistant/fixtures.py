"""Explicit, deterministic UI-test documents. Never used as an AI fallback."""
from . import ui
from .domain import lookup_places, lookup_products

SHOPPING_SOURCE = '''<ui:Card xmlns:ui="urn:relo:local:components/relo-components" state="{app:data.app,error:null,adding:false,checking:false}">
  <ui:Badge label="DEMO SHOP" variant="secondary" />
  <ui:CardHeader><ui:CardTitle text="Everyday Daypack" /><ui:CardDescription text="A lightweight companion for everyday adventures." /></ui:CardHeader>
  <Image source="http://127.0.0.1:8080/images/bag.png" label="Daypack illustration" fit="contain" class="h-40 rounded-xl bg-rc-muted" />
  <Row class="justify-between items-center"><Text text="$48.00" class="font-title font-semibold" /><ui:Badge label="18L · Recycled fabric" variant="outline" /></Row>
  <Text text="Choose your color" class="font-body font-semibold" />
  <Row class="gap-2">
    <ui:Button label="Sage" variant="outline" size="lg" on-press="set app.variantId to 'sage'; set app.variantLabel to 'Sage'; try call assistant.save with {value:app} catch failure set error to failure.message end" />
    <ui:Button label="Charcoal" variant="outline" size="lg" on-press="set app.variantId to 'charcoal'; set app.variantLabel to 'Charcoal'; try call assistant.save with {value:app} catch failure set error to failure.message end" />
  </Row>
  <Text bind-text="'Selected: ' + app.variantLabel" class="font-caption text-rc-muted-foreground" />
  <Row class="gap-2 items-center">
    <Text text="Quantity" class="flex-1 font-body" />
    <ui:Button label="Decrease quantity" variant="outline" size="iconLg" class="w-12 h-12" bind-enabled="app.quantity > 1" on-press="set app.quantity to app.quantity - 1; try call assistant.save with {value:app} catch failure set error to failure.message end"><Text text="−" class="font-title" /></ui:Button>
    <Text bind-text="data.quantityLabels[app.quantity]" class="font-body" />
    <ui:Button label="Increase quantity" variant="outline" size="iconLg" class="w-12 h-12" bind-enabled="app.quantity &lt; 3" on-press="set app.quantity to app.quantity + 1; try call assistant.save with {value:app} catch failure set error to failure.message end"><Text text="+" class="font-title" /></ui:Button>
  </Row>
  <ui:Button label="Add to cart" size="lg" bind-enabled="not adding and not checking" on-press.busy="adding"
    on-press="set error to null; try call assistant.cart with {operation:'add',productId:'daypack',variantId:app.variantId,quantity:app.quantity} into cart; set app.cart to cart; call assistant.save with {value:app} catch failure set error to failure.message end" />
  <Column if="app.cart != null" class="gap-3">
    <ui:Separator />
    <Text bind-text="'Cart total: ' + app.cart.totalLabel" class="font-headline" />
    <Row class="gap-3 items-center"><ui:Checkbox label="Confirm simulated checkout" model="app.confirmed" /><Text text="This is a demo. No payment is taken." class="flex-1 font-caption text-rc-muted-foreground" /></Row>
    <ui:Button label="Complete demo checkout" size="lg" bind-enabled="app.confirmed and not checking" on-press.busy="checking"
      on-press="set error to null; try call assistant.checkout with {confirmed:app.confirmed} into receipt; set app.receipt to receipt; call assistant.save with {value:app} catch failure set error to failure.message end" />
  </Column>
  <Text if="app.receipt != null" bind-text="app.receipt.message" class="font-body text-success" live="polite" />
  <Text if="error != null" bind-text="error" class="font-callout text-danger" live="polite" />
</ui:Card>'''

LIST_SOURCE = '''<ui:Card xmlns:ui="urn:relo:local:components/relo-components" state="{app:data.app,draft:'',error:null,adding:false}">
  <ui:Badge label="YOUR MINI APP" variant="secondary" />
  <ui:CardTitle bind-text="app.title" />
  <Text bind-text="app.summary" class="font-caption text-rc-muted-foreground" live="polite" />
  <For each="item" in="app.items" key="item.id">
    <Row class="gap-3 items-center">
      <ui:Checkbox bind-label="item.text" bind-value="item.checked"
        on-change="set error to null; try call assistant.list with {listId:app.listId,operation:'toggle',itemId:item.id,checked:event.value} into updated; set app to updated; call assistant.save with {value:app} catch failure set error to failure.message end" />
      <Text if="not item.checked" bind-text="item.text" class="flex-1 font-body" />
      <Text if="item.checked" bind-text="item.text" class="flex-1 font-body line-through text-rc-muted-foreground" />
      <ui:Button bind-label="'Remove ' + item.text" variant="ghost" size="sm"
        on-press="try call assistant.list with {listId:app.listId,operation:'remove',itemId:item.id} into updated; set app to updated; call assistant.save with {value:app} catch failure set error to failure.message end"><Text text="Remove" class="font-caption" /></ui:Button>
    </Row>
  </For>
  <Text if="app.items == []" text="Your list is clear. Add something below." class="font-body text-rc-muted-foreground" />
  <ui:Separator />
  <ui:Input label="New item" placeholder="What else do you need?" model="draft" class="h-12" />
  <ui:Button label="Add item" size="lg" bind-enabled="draft != '' and not adding" on-press.busy="adding"
    on-press="set error to null; try call assistant.list with {listId:app.listId,operation:'add',text:draft} into updated; set app to updated; set draft to ''; call assistant.save with {value:app} catch failure set error to failure.message end" />
  <Text if="error != null" bind-text="error" class="font-body text-danger" live="polite" />
</ui:Card>'''

MAP_SOURCE = '''<ui:Card xmlns:ui="urn:relo:local:components/relo-components" state="{app:data.app,error:null}">
  <ui:Badge label="EXPLORE · DEMO PLACES" variant="secondary" />
  <ui:CardHeader><ui:CardTitle bind-text="data.title" /><ui:CardDescription text="Tap a pin or a place to explore. These are curated fictional demo places." /></ui:CardHeader>
  <Map bind-latitude="data.latitude" bind-longitude="data.longitude" bind-latitudeDelta="data.latitudeDelta" bind-longitudeDelta="data.longitudeDelta"
    bind-places="data.places" bind-selectedId="app.selectedId" label="Explore demo places" class="h-56 rounded-xl"
    on-select="set app.selectedId to event.id; try call assistant.save with {value:app} catch failure set error to failure.message end" />
  <For each="place" in="data.places" key="place.id">
    <Column class="gap-2 p-3 bg-rc-muted rounded-xl">
      <Row class="gap-2 items-center"><Text bind-text="place.name" class="flex-1 font-headline" /><ui:Badge bind-label="place.priceLabel" variant="outline" /></Row>
      <ui:Button bind-label="'Explore ' + place.name" variant="outline" size="lg"
        on-press="set app.selectedId to place.id; try call assistant.save with {value:app} catch failure set error to failure.message end" />
      <Text if="app.selectedId == place.id" bind-text="place.detail" class="font-callout text-rc-muted-foreground" />
    </Column>
  </For>
  <Text if="error != null" bind-text="error" class="font-callout text-danger" />
</ui:Card>'''


def fixture(service, owner, chat, case):
    if case == "shopping":
        source = SHOPPING_SOURCE
        data = {"app": {"variantId": "sage", "variantLabel": "Sage", "quantity": 1, "cart": None, "receipt": None, "confirmed": False}, "quantityLabels": ["", "1", "2", "3"]}
        steps = [{"label": "Charcoal", "assertText": "Selected: Charcoal", "assertAction": "assistant.save"},
                 {"label": "Add to cart", "assertText": "Cart total: $48.00", "assertAction": "assistant.cart"},
                 {"label": "Confirm simulated checkout", "value": True},
                 {"label": "Complete demo checkout", "assertText": "Demo order confirmed", "assertAction": "assistant.checkout"}]
        mocks = {"assistant.cart": {"result": {"totalLabel": "$48.00", "items": [], "message": "Added"}},
                 "assistant.checkout": {"result": {"message": "Demo order confirmed. No payment was taken."}}}
    elif case in {"todo", "shopping-list"}:
        title = "Weekend tasks" if case == "todo" else "Groceries"
        names = ["Book train tickets", "Pack daypack", "Water plants"] if case == "todo" else ["Milk", "Eggs", "Apples", "Coffee"]
        app = service.domain.create_list(owner, chat, title, names)
        source, data = LIST_SOURCE, {"app": app}
        updated = dict(app, items=app["items"] + [{"id": "new", "text": "Tea", "checked": False}], summary=f"0 of {len(names)+1} completed")
        steps = [{"label": "New item", "value": "Tea"}, {"label": "Add item", "assertText": "Tea", "assertAction": "assistant.list"}]
        mocks = {"assistant.list": {"result": updated}}
    elif case in {"restaurants", "travel"}:
        travel = case == "travel"
        places = lookup_places("Lisbon" if travel else "San Francisco")["places"]
        source, data = MAP_SOURCE, {"app": {"selectedId": places[0]["id"]}, "places": places,
                                   "latitude": 38.712 if travel else 37.760, "longitude": -9.14 if travel else -122.42,
                                   "latitudeDelta": 0.03, "longitudeDelta": 0.03,
                                   "title": "A Lisbon weekend" if travel else "Dinner in San Francisco"}
        steps = [{"label": "Explore demo places", "event": "select", "payload": {"id": places[1]["id"]}, "assertText": places[1]["detail"], "assertAction": "assistant.save"}]
        mocks = {}
    else:
        raise ValueError("Unknown fixture case")
    checked = ui.verify(source, data, steps, mocks)
    if not checked["valid"]:
        raise RuntimeError(str(checked))
    return {"text": "Here is your interactive response. This conversation is a deterministic UI test fixture.",
            "document": ui.assemble(source, data), "authoredSource": source,
            "verification": {"steps": steps, "mocks": mocks, "result": checked}}


def seed(service, owner, case):
    from ..errors import ServiceError
    if case not in {"shopping", "todo", "shopping-list", "restaurants", "travel"}:
        raise ServiceError("Unknown fixture case")
    chat = service.storage.create(owner, "UI fixture · " + case)["id"]
    message_id, _ = service.storage.accept(owner, chat, "Build an interactive " + case + " example.", "fixture")
    result = fixture(service, owner, chat, case)
    service.storage.finish(owner, chat, message_id, result=result)
    return service.storage.snapshot(owner, chat)
