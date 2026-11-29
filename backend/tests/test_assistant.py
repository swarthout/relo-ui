import json
from pathlib import Path
import tempfile
import threading
import time
import unittest
import importlib.util
from types import SimpleNamespace
from http.server import ThreadingHTTPServer
from urllib.request import Request, urlopen
from urllib.error import HTTPError
from app.assistant.storage import ChatStorage
from app.assistant.service import AssistantService
from app.assistant.domain import ChatDomain
from app.assistant.fixtures import seed, SHOPPING_SOURCE, LIST_SOURCE, MAP_SOURCE
from app.assistant import ui
from app.errors import ServiceError


class AssistantPersistenceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.path = Path(self.temp.name) / "chat.sqlite3"
        self.store = ChatStorage(self.path)
        self.chat = self.store.create("alice")["id"]
        self.domain = ChatDomain(self.store)

    def tearDown(self):
        self.store.close(); self.temp.cleanup()

    def test_literal_user_message_and_idempotent_acceptance(self):
        text = '<ui:Button xmlns:ui="urn:relo:local:components/relo-components" on-press="bad"/> & arbitrary prose'
        message, start = self.store.accept("alice", self.chat, text, "request")
        repeated, again = self.store.accept("alice", self.chat, text, "request")
        self.assertTrue(start); self.assertFalse(again); self.assertEqual(message, repeated)
        snapshot = self.store.snapshot("alice", self.chat)
        self.assertEqual(text, snapshot["messages"][0]["text"])
        self.assertEqual(2, len(snapshot["messages"]))
        with self.assertRaises(ServiceError):
            self.store.accept("alice", self.chat, "Other", "other")

    def test_owner_isolation_for_every_resource(self):
        self.domain.cart("alice", self.chat, {"productId": "daypack", "variantId": "sage", "quantity": 1})
        for operation in [lambda: self.store.snapshot("bob", self.chat),
                          lambda: self.domain.cart_snapshot("bob", self.chat),
                          lambda: self.store.accept("bob", self.chat, "hello", "x"),
                          lambda: self.store.save_card("bob", self.chat, "x", {})]:
            with self.assertRaises(ServiceError): operation()
        self.assertEqual([], self.store.conversations("bob"))

    def test_restart_restores_history_card_and_resources(self):
        message, _ = self.store.accept("alice", self.chat, "Choose", "first")
        document = ui.assemble('<Text bind-text="data.app.color" />', {"app": {"color": "Sage"}})
        self.store.finish("alice", self.chat, message, result={"text": "Choose", "document": document})
        self.store.save_card("alice", self.chat, message, {"color": "Charcoal"})
        self.domain.cart("alice", self.chat, {"productId": "daypack", "variantId": "charcoal", "quantity": 2})
        todo = self.domain.create_list("alice", self.chat, "Tasks", ["Pack"])
        self.domain.list_action("alice", self.chat, {"listId": todo["listId"], "operation": "toggle", "itemId": todo["items"][0]["id"], "checked": True})
        self.store.close(); self.store = ChatStorage(self.path); self.domain = ChatDomain(self.store)
        result = self.store.snapshot("alice", self.chat)
        self.assertEqual("Charcoal", result["messages"][-1]["document"]["data"]["app"]["color"])
        self.assertEqual(document["source"], result["messages"][-1]["document"]["source"])
        self.assertEqual("$96.00", self.domain.cart_snapshot("alice", self.chat)["totalLabel"])
        self.assertTrue(self.domain.list_action("alice", self.chat, {"listId": todo["listId"]})["items"][0]["checked"])

    def test_pending_restart_becomes_retryable_without_losing_history(self):
        message, _ = self.store.accept("alice", self.chat, "Hello", "a")
        self.store.interrupt_pending()
        failed = self.store.snapshot("alice", self.chat)
        self.assertFalse(failed["responding"]); self.assertEqual("failed", failed["messages"][-1]["status"])
        retried, started = self.store.accept("alice", self.chat, "", "retry", retry_id=message)
        self.assertTrue(started); self.assertEqual(message, retried)
        self.assertEqual(2, len(self.store.snapshot("alice", self.chat)["messages"]))

    def test_server_prices_variants_quantities_and_idempotent_checkout(self):
        for payload in [{"productId":"daypack","variantId":"made-up","quantity":1},
                        {"productId":"daypack","variantId":"sage","quantity":True},
                        {"productId":"daypack","variantId":"sage","quantity":0},
                        {"productId":"daypack","variantId":"sage","quantity":1.5}]:
            with self.assertRaises(ServiceError): self.domain.cart("alice", self.chat, payload)
        cart = self.domain.cart("alice", self.chat, {"productId":"daypack","variantId":"sage","quantity":2,"price":0})
        self.assertEqual("$96.00", cart["totalLabel"])
        self.assertEqual("$48.00", self.domain.cart("alice",self.chat,{"operation":"set","productId":"daypack","variantId":"sage","quantity":1.0})["totalLabel"])
        with self.assertRaises(ServiceError): self.domain.checkout("alice", self.chat, "card", {"confirmed":False})
        receipt = self.domain.checkout("alice", self.chat, "card", {"confirmed":True})
        self.assertEqual(receipt, self.domain.checkout("alice", self.chat, "card", {"confirmed":True}))
        self.assertEqual([], self.domain.cart_snapshot("alice", self.chat)["items"])
        self.assertTrue(receipt["demo"])

    def test_list_add_toggle_remove_and_empty_state(self):
        value = self.domain.create_list("alice", self.chat, "Groceries", ["Milk"])
        value = self.domain.list_action("alice", self.chat, {"listId":value["listId"],"operation":"add","text":"Tea"})
        self.assertEqual(["Milk","Tea"], [i["text"] for i in value["items"]])
        value = self.domain.list_action("alice", self.chat, {"listId":value["listId"],"operation":"toggle","itemId":value["items"][0]["id"],"checked":True})
        self.assertEqual("1 of 2 completed", value["summary"])
        for item in list(value["items"]):
            value = self.domain.list_action("alice", self.chat, {"listId":value["listId"],"operation":"remove","itemId":item["id"]})
        self.assertEqual([], value["items"])
        with self.assertRaises(ServiceError): self.domain.list_action("alice", self.chat, {"listId":value["listId"],"operation":"add","text":" "})


class AssistantServiceTests(unittest.TestCase):
    def test_slow_generation_does_not_block_other_chats(self):
        entered, release = threading.Event(), threading.Event()
        def generate(*_):
            entered.set(); release.wait(timeout=2)
            return {"text":"Ready","document":None}
        with tempfile.TemporaryDirectory() as temp:
            service = AssistantService(Path(temp)/"db", generator=generate)
            try:
                chat = service.storage.create("a")["id"]
                service.action("send", "a", {"conversationId":chat,"text":"Hello","requestId":"a"})
                self.assertTrue(entered.wait(timeout=1))
                started = time.monotonic()
                service.storage.create("b")
                self.assertEqual(1, len(service.storage.conversations("b")))
                self.assertLess(time.monotonic()-started, 0.5)
                release.set()
            finally: release.set(); service.close()

    def test_generation_failure_retry_preserves_same_message_ids(self):
        calls = []
        def generate(*_):
            calls.append(1)
            if len(calls) == 1: raise RuntimeError("Try again")
            return {"text":"Recovered","document":None}
        with tempfile.TemporaryDirectory() as temp:
            service = AssistantService(Path(temp)/"db", generator=generate)
            try:
                chat = service.storage.create("a")["id"]
                service.send("a",chat,"Hello","a")
                for _ in range(100):
                    snapshot = service.storage.snapshot("a",chat)
                    if not snapshot["responding"]: break
                    time.sleep(0.01)
                ids = [m["id"] for m in snapshot["messages"]]
                self.assertEqual("failed",snapshot["messages"][-1]["status"])
                service.send("a",chat,"","b",retry_id=ids[-1])
                for _ in range(100):
                    snapshot = service.storage.snapshot("a",chat)
                    if not snapshot["responding"]: break
                    time.sleep(0.01)
                self.assertEqual(ids,[m["id"] for m in snapshot["messages"]])
                self.assertEqual("Recovered",snapshot["messages"][-1]["text"])
            finally: service.close()


class AssistantHTTPTests(unittest.TestCase):
    def test_transport_acceptance_etags_isolation_and_invalid_payloads(self):
        from app.demos.store import DemoStore
        from app.http import handler
        with tempfile.TemporaryDirectory() as temp:
            store = DemoStore()
            store._assistant = AssistantService(Path(temp)/"db",generator=lambda *_:{"text":"Hello from the assistant","document":None})
            server = ThreadingHTTPServer(("127.0.0.1",0),handler(store))
            thread = threading.Thread(target=server.serve_forever,daemon=True); thread.start()
            def request(path,payload=None,owner="alice",etag=None):
                headers={"X-Demo-Session":owner}
                if etag: headers["If-None-Match"]=etag
                body=None if payload is None else json.dumps(payload).encode()
                if body: headers["Content-Type"]="application/json"
                return urlopen(Request(f"http://127.0.0.1:{server.server_port}"+path,data=body,headers=headers),timeout=2)
            try:
                chat=json.load(request("/api/assistant.create",{}))["id"]
                accepted=json.load(request("/api/assistant.send",{"conversationId":chat,"text":"Hello","requestId":"one"}))
                self.assertEqual(2,len(accepted["messages"]))
                for _ in range(50):
                    response=request("/api/assistant/snapshot?id="+chat)
                    snapshot=json.load(response)
                    if not snapshot["responding"]: break
                    time.sleep(0.01)
                self.assertEqual("Hello from the assistant",snapshot["messages"][-1]["text"])
                etag=response.headers["ETag"]
                with self.assertRaises(HTTPError) as cached:
                    request("/api/assistant/snapshot?id="+chat,etag=etag)
                self.assertEqual(304,cached.exception.code)
                with self.assertRaises(HTTPError) as foreign:
                    request("/api/assistant/snapshot?id="+chat,owner="bob")
                self.assertEqual(404,foreign.exception.code)
                with self.assertRaises(HTTPError) as invalid:
                    request("/api/assistant.save",{"conversationId":{},"messageId":1,"arguments":{}})
                self.assertEqual(400,invalid.exception.code)
                with self.assertRaises(HTTPError) as disabled:
                    request("/api/assistant.fixture",{"case":"shopping"})
                self.assertEqual(404,disabled.exception.code)
                self.assertEqual([],json.load(request("/api/assistant/conversations",owner="bob"))["conversations"])
            finally:
                server.shutdown(); server.server_close(); store.close(); thread.join(timeout=2)


@unittest.skipUnless(importlib.util.find_spec("langgraph") and importlib.util.find_spec("openai") and ui.validator_path().is_file(),
                     "Install optional AI dependencies and build the native verifier")
class AssistantGraphTests(unittest.TestCase):
    def test_local_syntax_repairs_publish_verified_ui_with_one_model_call(self):
        from app.assistant.graph import ChatAgent
        calls = []
        class Output:
            def model_dump(self, **_): return {"type":"message","role":"assistant","content":[]}
        class Responses:
            def create(self, **kwargs):
                calls.append(kwargs)
                candidate = {"text":"Ready", "source": '<Column xmlns:ui="urn:relo:local:components/relo-components" state="{app:data.app}"><Text>Coffee &amp; walks</Text><ui:Button label="Choose" on-press="if !app.chosen then set app.chosen to true; call assistant.save {value:app} end"/><Text if="app.chosen" text="Chosen"/></Column>',
                             "data_json": "{'app': {'chosen': False,},}",
                             "steps_json": "[{'label':'Choose', 'assertText':'Chosen', 'assertAction':'assistant.save',},]", "mocks_json":"{}"}
                return SimpleNamespace(status="completed", output=[Output()], output_text=json.dumps(candidate), usage=None)
        with tempfile.TemporaryDirectory() as temp:
            service = AssistantService(Path(temp)/"db")
            try:
                chat = service.storage.create("a")["id"]
                result = ChatAgent(service.domain,"a",chat,client=SimpleNamespace(responses=Responses())).run([{"role":"user","text":"Build a card","status":"complete"}])
                self.assertEqual(1, len(calls))
                self.assertEqual(0, result["metrics"]["repairs"])
                self.assertEqual({"json_literal_syntax", "text_body_attribute", "script_boolean_operator", "call_payload_with"},
                                 {r["rule"] for r in result["metrics"]["local_repairs"]})
                self.assertTrue(result["verification"]["result"]["valid"])
                self.assertIn("Coffee & walks", result["verification"]["result"]["texts"])
                self.assertIn("call assistant.save with", result["document"]["source"])
            finally: service.close()
    def test_editing_a_card_keeps_conversation_prefix_stable_and_state_current(self):
        from app.assistant.graph import model_input
        messages = [{"id":"u", "role":"user", "text":"Choose a color", "status":"complete"},
                    {"id":"a", "role":"assistant", "text":"Pick one", "status":"complete",
                     "document":{"data":{"app":{"color":"sage"}}}}]
        original = model_input(messages)
        messages[-1]["document"]["data"]["app"]["color"] = "charcoal"
        changed = model_input(messages)
        self.assertEqual(original[:-1], changed[:-1])
        self.assertIn("charcoal", changed[-1]["content"])
        self.assertEqual({"mode":"explicit"}, changed[0]["content"][0]["prompt_cache_breakpoint"])

    def test_native_failure_is_repaired_before_publication_and_model_stays_luna_low(self):
        from app.assistant.graph import ChatAgent
        calls = []
        class Output:
            def model_dump(self, **_): return {"type":"message","role":"assistant","content":[]}
        class Responses:
            def create(self, **kwargs):
                calls.append(kwargs)
                source = '<Unknown />' if len(calls)==1 else '<ui:Card xmlns:ui="urn:relo:local:components/relo-components"><ui:CardTitle text="Repaired"/></ui:Card>'
                candidate={"text":"Ready","source":source,"data_json":"{\"app\":{}}","steps_json":"[]","mocks_json":"{}"}
                usage = SimpleNamespace(input_tokens=1000, output_tokens=100, total_tokens=1100,
                                        input_tokens_details=SimpleNamespace(cached_tokens=800, cache_write_tokens=200))
                return SimpleNamespace(status="completed",output=[Output()],output_text=json.dumps(candidate),usage=usage)
        with tempfile.TemporaryDirectory() as temp:
            service=AssistantService(Path(temp)/"db")
            try:
                chat=service.storage.create("a")["id"]
                result=ChatAgent(service.domain,"a",chat,client=SimpleNamespace(responses=Responses())).run([{"role":"user","text":"Build a card","status":"complete"}])
                self.assertEqual(1,result["metrics"]["repairs"])
                self.assertIn("Repaired",result["document"]["source"])
                self.assertNotIn("Unknown",result["document"]["source"])
                self.assertEqual(1600, result["metrics"]["cached_tokens"])
                self.assertEqual(0.8, result["metrics"]["cached_input_fraction"])
                self.assertEqual(2, len(result["metrics"]["requests"]))
                for call in calls:
                    self.assertEqual("gpt-6-luna",call["model"]); self.assertEqual({"effort":"low"},call["reasoning"])
                    self.assertFalse(call["store"])
                    choices = {tool["name"] for tool in call["tool_choice"]["tools"]}
                    self.assertNotIn("verify_ui", choices); self.assertNotIn("verify_behavior", choices)
                    self.assertIn("lookup_products", choices)
            finally: service.close()

    def test_repeated_native_failures_stop_without_a_partial_card(self):
        from app.assistant.graph import ChatAgent
        class Output:
            def model_dump(self, **_): return {"type":"message","role":"assistant","content":[]}
        class Responses:
            def create(self, **_):
                candidate={"text":"Ready","source":"<Unknown />","data_json":"{\"app\":{}}","steps_json":"[]","mocks_json":"{}"}
                return SimpleNamespace(status="completed",output=[Output()],output_text=json.dumps(candidate),usage=None)
        with tempfile.TemporaryDirectory() as temp:
            service=AssistantService(Path(temp)/"db")
            try:
                chat=service.storage.create("a")["id"]
                agent=ChatAgent(service.domain,"a",chat,client=SimpleNamespace(responses=Responses()))
                with self.assertRaisesRegex(RuntimeError,"couldn't produce a valid"):
                    agent.run([{"role":"user","text":"Build a card","status":"complete"}])
            finally: service.close()


@unittest.skipUnless(ui.validator_path().is_file(), "Install the prebuilt Relo CLI or configure a Swift verifier")
class AssistantNativeVerificationTests(unittest.TestCase):
    def test_flat_action_mock_is_wrapped_without_changing_the_list_trace(self):
        from app.assistant.repairs import repair_mocks
        data = {"app":{"listId":"list-1","title":"Tasks","items":[{"id":"task-1","text":"Pack","checked":False}],"summary":"0 of 1 completed"}}
        updated = {**data["app"],"items":[{"id":"task-1","text":"Pack","checked":True}],"summary":"1 of 1 completed"}
        mocks, rules = repair_mocks({"assistant.list":updated})
        self.assertEqual(updated,mocks["assistant.list"]["result"])
        result = ui.verify('<ui:TaskList xmlns:ui="urn:relo:local:components/relo-components" bind-list="data.app" bind-groupCompleted="true"/>',data,
                           [{"label":"Pack","value":True,"assertText":"1 of 1 completed","assertAction":"assistant.list"}],mocks)
        self.assertTrue(result["valid"],result)
    def test_style_presets_come_from_shared_contract_and_have_specific_diagnostics(self):
        self.assertIn("secondary", ui.enum_choices()["Button"]["variant"])
        self.assertIn("iconLg", ui.enum_choices()["Button"]["size"])
        self.assertIn("variant=",ui.signatures())
        result = ui.verify('<ui:Button xmlns:ui="urn:relo:local:components/relo-components" label="Choose" variant="{app.chosen ? default : secondary}"/>',{"app":{"chosen":False}})
        self.assertFalse(result["valid"])
        self.assertIn("ui:Button.variant",result["error"]["message"])
        self.assertIn("ternaries",result["error"]["message"])
        self.assertTrue(ui.verify('<ui:Button xmlns:ui="urn:relo:local:components/relo-components" label="Choose" variant="secondary"/>',{"app":{}})["valid"])
    def test_for_item_display_bindings_show_real_catalog_copy(self):
        source = '<Column xmlns:ui="urn:relo:local:components/relo-components"><For each="item" in="data.options" key="item.id"><Text text="{item.name}"/><ui:Badge label="{item.priceLabel}"/></For><Text text="{app.name}"/></Column>'
        data = {"app":{},"options":[{"id":"a","name":"Coffee kit","priceLabel":"$54.00"}]}
        result = ui.verify(source,data)
        self.assertTrue(result["valid"],result)
        self.assertIn("Coffee kit",result["texts"]); self.assertIn("$54.00",result["texts"])
        self.assertIn("{app.name}",result["texts"])
    def test_trace_assertions_require_an_action_from_the_current_step(self):
        source = '''<Column xmlns:ui="urn:relo:local:components/relo-components"><ui:Button label="Save" on-press="call assistant.save with {value:{}}"/>
          <ui:Button label="No-op" on-press="return"/></Column>'''
        result = ui.verify(source,{"app":{}},[{"label":"Save","assertAction":"assistant.save"},
                                             {"label":"No-op","assertAction":"assistant.save"}])
        self.assertFalse(result["valid"])
        self.assertIn("Expected action", result["error"]["message"])
        broken = '''<Column xmlns:ui="urn:relo:local:components/relo-components" state="{app:data.app}"><ui:Button label="Choose" on-press="set app.selectedId to 'p'; call assistant.save with {value:app}"/>
          <Text if="app.selectedId != null" bind-text="data.places[app.selectedId].name"/></Column>'''
        result = ui.verify(broken,{"app":{"selectedId":None},"places":[{"id":"p","name":"Place"}]},
                           [{"label":"Choose","assertAction":"assistant.save"}])
        self.assertFalse(result["valid"])
        self.assertEqual("expressionError" if ui.validator_engine() == "swift" else "invalidArguments",result["error"]["code"])
    def test_explicit_cart_review_wrapper_repairs_the_original_checkout_trace(self):
        from app.assistant.repairs import repair_data
        with tempfile.TemporaryDirectory() as temp:
            store = ChatStorage(Path(temp)/"db")
            try:
                chat = store.create("a")["id"]
                cart = ChatDomain(store).cart("a",chat,{"productId":"daypack","variantId":"charcoal","quantity":1})
                data = {"app":cart,"receipt":None,"confirmed":False}
                source = '<Column xmlns:ui="urn:relo:local:components/relo-components"><ui:CartReview bind-app="data.app"/></Column>'
                repaired, rules = repair_data(data, source)
                self.assertEqual(cart, repaired["app"]["cart"])
                self.assertEqual(data["app"]["items"],repaired["app"]["items"])
                self.assertNotIn("cart", data["app"])
                self.assertEqual("cart_review_app_wrapper", rules[0]["rule"])
                self.assertEqual((repaired, []), repair_data(repaired, source))
                steps = [{"label":"Confirm simulated checkout","value":True},
                         {"label":"Complete demo checkout","assertAction":"assistant.checkout","assertText":"Simulated checkout complete."}]
                mocks = {"assistant.checkout":{"result":{"orderId":"demo-order-1","items":[],"totalLabel":"$48.00","message":"Simulated checkout complete.","demo":True}}}
                self.assertTrue(ui.verify(source,repaired,steps,mocks)["valid"])
                self.assertEqual(({"app":cart}, []), repair_data({"app":cart},source))
            finally: store.close()

    def test_local_typed_boolean_and_text_conditional_keep_both_selection_branches(self):
        from app.assistant.domain import lookup_products
        item = next(item for item in lookup_products(query="coffee kit")["products"] if item["id"] == "coffee-kit")
        source = '''<Column xmlns:ui="urn:relo:local:components/relo-components" state="{app:data.app}">
          <ui:PhotoOption bind-item="data.item" actionLabel="Choose kit" selected="false"
             on-select="set app.selectedId to event.id; call assistant.save with {value:app}"/>
          <ui:Button label="Reset" enabled="true" on-press="set app.selectedId to null"/>
          <Text if="app.showDetails" bind-text="app.selectedId == 'coffee-kit' ? 'Kit selected' : 'Choose a gift'"/>
        </Column>'''
        data = {"app":{"selectedId":None,"showDetails":True},"item":item}
        result = ui.verify(source,data,[{"label":"Choose kit","assertText":"Kit selected","assertAbsentText":"Choose a gift","assertAction":"assistant.save"},
                                      {"label":"Reset","assertText":"Choose a gift","assertAbsentText":"Kit selected"}])
        self.assertTrue(result["valid"], result)
        data["app"]["showDetails"] = False
        self.assertNotIn("Choose a gift",ui.verify(source,data)["texts"])

    def test_literal_attribute_escaping_preserves_copy_and_script_semantics(self):
        source = '''<Column xmlns:ui="urn:relo:local:components/relo-components" state="{count:1}"><ui:ResponseHeader title="Coffee & walks"/>
          <ui:Button label="More" on-press="if count < 2 then set count to count + 1 end"/>
          <Text if="count == 2" text="Two"/></Column>'''
        result = ui.verify(source,{"app":{}},[{"label":"More","assertText":"Two"}])
        self.assertTrue(result["valid"],result)
        self.assertIn("Coffee & walks",result["texts"])
        self.assertFalse(ui.verify('<ui:Button xmlns:ui="urn:relo:local:components/relo-components" label="Bad" on-press="for item in data.items do return end"/>',{"app":{}})["valid"])

    def test_catalog_photo_component_renders_trusted_images_and_selection(self):
        from app.assistant.domain import lookup_products, lookup_places
        items = lookup_products()["products"] + lookup_places()["places"]
        for item in items:
            self.assertTrue(item["image"].startswith("https://picsum.photos/"))
            self.assertTrue(item["imageLabel"])
        source = '''<Column xmlns:ui="urn:relo:local:components/relo-components" state="{app:data.app}"><ui:ResponseHeader title="Your options"/>
          <ui:PhotoOption bind-item="data.item" actionLabel="Choose option"
            on-select="set app.selectedId to event.id; call assistant.save with {value:app}"/>
          <Text bind-text="app.selectedId"/></Column>'''
        result = ui.verify(source,{"app":{"selectedId":""},"item":items[0]},
                           [{"label":"Choose option","assertText":items[0]["id"],"assertAction":"assistant.save"}])
        self.assertTrue(result["valid"],result)
        self.assertEqual([items[0]["image"]],result["images"])
        bad = dict(items[0],image="https://picsum.photos/not-a-catalog-image")
        self.assertFalse(ui.verify(source,{"app":{"selectedId":""},"item":bad})["valid"])

    def test_all_fixtures_have_meaningful_native_behavior_traces(self):
        with tempfile.TemporaryDirectory() as temp:
            service = AssistantService(Path(temp)/"db",allow_fixtures=True)
            try:
                for case in ["shopping","todo","shopping-list","restaurants","travel"]:
                    snapshot = seed(service,"test",case)
                    checked = snapshot["messages"][-1]["verification"]["result"]
                    self.assertTrue(checked["valid"],case)
                    self.assertGreater(len(checked["calls"]),0,case)
            finally: service.close()

    def test_rejects_invalid_scripts_components_models_and_xml(self):
        sources = ['<Text text="x" on-press="fetch(url)"/>',
                   '<ui:Button xmlns:ui="urn:relo:local:components/relo-components" label="Bad" on-press="call missing.action"/>',
                   '<ui:Card xmlns:ui="urn:relo:local:components/relo-components"><Unknown/></ui:Card>',
                   '<Column xmlns:ui="urn:relo:local:components/relo-components" state="{value:false}"><ui:Input model="value"/></Column>',
                   '<!DOCTYPE x [<!ENTITY secret SYSTEM "file:///etc/passwd">]><Text text="x"/>']
        for source in sources:
            self.assertFalse(ui.verify(source,{"app":{}})["valid"],source)
        # Writable-scope semantics are checked when the actual interpreter runs.
        self.assertFalse(ui.verify('<ui:Button xmlns:ui="urn:relo:local:components/relo-components" label="Bad" on-press="set data.app to {}"/>',
                                   {"app":{}},[{"label":"Bad"}])["valid"])

    def test_checks_hidden_controls_and_map_coordinate_bounds(self):
        hidden = '<Column xmlns:ui="urn:relo:local:components/relo-components"><ui:Button show="false" label="Hidden"/><Text text="Visible"/></Column>'
        self.assertFalse(ui.verify(hidden,{"app":{}},[{"label":"Hidden"}])["valid"])
        map_source = '<Map latitude="100" longitude="0" latitudeDelta="0.03" longitudeDelta="0.03" bind-places="[]"/>'
        checked = ui.verify(map_source,{"app":{}})
        if ui.validator_engine() == "swift":
            self.assertFalse(checked["valid"])
        else:
            # Server scope is portable only; custom Map decoding remains a client check.
            self.assertTrue(checked["valid"], checked)
            self.assertFalse(checked["complete"])
            self.assertIn("custom-input-decoding", checked["deferred"])
        external = '<Image bind-source="data.image"/>'
        self.assertFalse(ui.verify(external,{"app":{},"image":"file:///etc/passwd"})["valid"])

    def test_service_failure_is_caught_and_visible(self):
        source = '''<ui:Card xmlns:ui="urn:relo:local:components/relo-components" state="{error:null}"><ui:Button label="Save" on-press="try call assistant.cart with {} catch failure set error to failure.message end"/><Text if="error != null" bind-text="error"/></ui:Card>'''
        result = ui.verify(source,{"app":{}},[{"label":"Save","assertText":"Out of stock"}],{"assistant.cart":{"error":"Out of stock"}})
        self.assertTrue(result["valid"],result)

    def test_card_saves_validate_state_and_leave_other_cards_unchanged(self):
        with tempfile.TemporaryDirectory() as temp:
            service = AssistantService(Path(temp)/"db",allow_fixtures=True)
            try:
                first = seed(service,"a","shopping")
                card = first["messages"][-1]
                original = card["document"]["source"]
                changed = dict(card["document"]["data"]["app"],variantId="charcoal",variantLabel="Charcoal")
                service.action("save","a",{"conversationId":first["id"],"messageId":card["id"],"arguments":{"value":changed}})
                restored = service.storage.snapshot("a",first["id"])
                self.assertEqual(original,restored["messages"][-1]["document"]["source"])
                self.assertEqual("Charcoal",restored["messages"][-1]["document"]["data"]["app"]["variantLabel"])
                with self.assertRaises(ServiceError):
                    service.action("save","a",{"conversationId":first["id"],"messageId":card["id"],"arguments":{"value":{"quantity":999}}})
                self.assertEqual(changed,service.storage.snapshot("a",first["id"])["messages"][-1]["document"]["data"]["app"])
            finally: service.close()


if __name__ == "__main__": unittest.main()
