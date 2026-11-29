"""Nonblocking HTTP-facing chat application service."""
from concurrent.futures import ThreadPoolExecutor
import logging
import time
import threading
from .config import database_path
from .domain import ChatDomain
from .storage import ChatStorage
from . import ui
from ..errors import ServiceError, require

LOG = logging.getLogger(__name__)


class AssistantService:
    def __init__(self, path=None, generator=None, allow_fixtures=False):
        self.storage = ChatStorage(path or database_path())
        self.storage.interrupt_pending()
        self.domain = ChatDomain(self.storage)
        self.generator = generator
        self.allow_fixtures = allow_fixtures
        self.executor = ThreadPoolExecutor(max_workers=3, thread_name_prefix="relo-chat")
        self.jobs = set()
        self.job_lock = threading.RLock()
        self.timings = {}

    def close(self):
        self.executor.shutdown(wait=True)
        self.storage.close()

    def get(self, name, owner, query):
        if name == "conversations":
            return {"conversations": self.storage.conversations(owner)}
        if name == "snapshot":
            snapshot = self.storage.snapshot(owner, query.get("id", [""])[0])
            with self.job_lock:
                for message in snapshot["messages"]:
                    if message["id"] in self.timings:
                        message.setdefault("metrics", {}).setdefault("timings", {}).update(self.timings[message["id"]])
            return snapshot
        if name == "chrome":
            return chrome_document()
        raise ServiceError("Not found", "unavailable", 404)

    def action(self, name, owner, payload):
        if name in {"save", "cart", "checkout", "list"}:
            with self.storage.lock:
                return self._action(name, owner, payload)
        return self._action(name, owner, payload)

    def _action(self, name, owner, payload):
        if not isinstance(payload, dict):
            raise ServiceError("Expected an object")
        if name == "create":
            require(payload, {})
            return self.storage.create(owner)
        if name == "send":
            require(payload, {"conversationId": str, "text": str, "requestId": str})
            if not 0 < len(payload["text"].strip()) <= 8000 or not 1 <= len(payload["requestId"]) <= 128:
                raise ServiceError("Enter a message of at most 8,000 characters")
            return self.send(owner, payload["conversationId"], payload["text"].strip(), payload["requestId"])
        if name == "retry":
            require(payload, {"conversationId": str, "messageId": str, "requestId": str})
            if not 1 <= len(payload["requestId"]) <= 128:
                raise ServiceError("Invalid retry request")
            return self.send(owner, payload["conversationId"], "", payload["requestId"], retry_id=payload["messageId"])
        if name == "fixture" and self.allow_fixtures:
            from .fixtures import seed
            require(payload, {"case": str})
            return seed(self, owner, payload["case"])
        if name not in {"save", "cart", "checkout", "list"}:
            raise ServiceError("Unknown assistant action", "unavailable", 404)
        chat, message_id = payload.get("conversationId"), payload.get("messageId")
        if not isinstance(chat, str) or not isinstance(message_id, str) or not 1 <= len(chat) <= 128 or not 1 <= len(message_id) <= 128:
            raise ServiceError("Provide valid conversation and message IDs")
        snapshot = self.storage.snapshot(owner, chat)
        message = next((m for m in snapshot["messages"] if m["id"] == message_id and m.get("document")), None)
        if not message:
            raise ServiceError("Interactive card not found", "unavailable", 404)
        arguments = payload.get("arguments")
        if not isinstance(arguments, dict):
            raise ServiceError("Expected action arguments")
        if name == "save":
            require(arguments, {"value": dict})
            value = self.canonical_lists(owner, chat, arguments["value"])
            data = dict(message["document"]["data"], app=value)
            checked = ui.verify(message["authoredSource"], data)
            if not checked["valid"]:
                raise ServiceError("That state cannot be displayed by this card", "invalidArguments", 400)
            return self.storage.save_card(owner, chat, message_id, value)
        if name == "cart":
            result = self.domain.cart(owner, chat, arguments)
            self.persist_mutation(owner, chat, message, "cart", result)
            return result
        if name == "checkout":
            result = self.domain.checkout(owner, chat, message_id, arguments)
            self.persist_mutation(owner, chat, message, "receipt", result)
            return result
        if name == "list":
            result = self.domain.list_action(owner, chat, arguments)
            self.persist_mutation(owner, chat, message, "list", result)
            return result
        raise ServiceError("Unknown assistant action", "unavailable", 404)

    def canonical_lists(self, owner, chat, value):
        if isinstance(value, dict):
            value = {key: self.canonical_lists(owner, chat, item) for key, item in value.items()}
            if isinstance(value.get("listId"), str):
                latest = self.domain.list_action(owner, chat, {"listId": value["listId"], "operation": "snapshot"})
                value.update(latest)
        elif isinstance(value, list):
            value = [self.canonical_lists(owner, chat, item) for item in value]
        return value

    def persist_mutation(self, owner, chat, message, field, result):
        # Persist authoritative mutation results before answering the client. A
        # navigation/detachment immediately after a tap cannot cancel durability.
        app = message["document"]["data"].get("app", {})
        if field == "list":
            app = self.canonical_lists(owner, chat, app)
        elif field in app:
            app = dict(app, **{field: result})
        else:
            return
        self.storage.save_card(owner, chat, message["id"], app)

    def send(self, owner, chat, text, request_id, retry_id=None):
        started = time.perf_counter()
        with self.job_lock:
            if len(self.jobs) >= 6:
                raise ServiceError("The local assistant is busy. Try again shortly.", "busy", 503)
            message_id, start = self.storage.accept(owner, chat, text, request_id, retry_id)
            if start:
                accepted = time.perf_counter()
                future = self.executor.submit(self.generate, owner, chat, message_id, accepted, (accepted - started) * 1000)
                self.jobs.add(future)
                future.add_done_callback(self.job_finished)
        return self.storage.snapshot(owner, chat)

    def job_finished(self, future):
        with self.job_lock:
            self.jobs.discard(future)

    def generate(self, owner, chat, message_id, queued=None, accept_ms=0):
        started = time.perf_counter()
        timings = {"accept_ms": round(accept_ms, 3), "queue_ms": round((started - (queued or started)) * 1000, 3)}
        try:
            read_started = time.perf_counter()
            snapshot = self.storage.snapshot(owner, chat)
            index = next(i for i, m in enumerate(snapshot["messages"]) if m["id"] == message_id)
            history = snapshot["messages"][:index + 1]
            timings["history_ms"] = round((time.perf_counter() - read_started) * 1000, 3)
            if self.generator:
                result = self.generator(self.domain, owner, chat, history)
            else:
                initializing = time.perf_counter()
                from .graph import ChatAgent
                agent = ChatAgent(self.domain, owner, chat)
                timings["agent_init_ms"] = round((time.perf_counter() - initializing) * 1000, 3)
                result = agent.run(history)
            timings["generation_ms"] = round((time.perf_counter() - read_started) * 1000 - timings["history_ms"], 3)
            result.setdefault("metrics", {}).setdefault("timings", {}).update(timings)
            write_started = time.perf_counter()
            self.storage.finish(owner, chat, message_id, result=result)
            timings["persistence_ms"] = round((time.perf_counter() - write_started) * 1000, 3)
            timings["server_total_ms"] = round((time.perf_counter() - (queued or started)) * 1000 + accept_ms, 3)
            timings["completed_at"] = time.time()
            with self.job_lock:
                self.timings[message_id] = timings
                if len(self.timings) > 500:
                    self.timings.pop(next(iter(self.timings)))
        except Exception as error:
            LOG.warning("Assistant generation failed (%s)", type(error).__name__)
            if isinstance(error, ImportError):
                message = "AI chat dependencies are missing. Run scripts/ios chat-setup and restart the backend."
            elif isinstance(error, RuntimeError):
                message = str(error)
            else:
                message = "The assistant request failed. Check the backend's OpenAI configuration and retry."
            self.storage.finish(owner, chat, message_id, error=message)


def chrome_document():
    source = """<Column xmlns:ui="urn:relo:local:components/relo-components" state="{draft:'', sending:false, error:null}" class="p-3 gap-2">
      <Text if="data.status != ''" bind-text="data.status" class="font-caption text-rc-muted-foreground" live="polite" />
      <Text if="error != null" bind-text="error" class="font-callout text-danger" live="polite" />
      <Row class="gap-2 items-center">
        <ui:Input label="Message" placeholder="Ask anything or build something…" model="draft" class="flex-1 h-12"
          bind-enabled="not sending and not data.responding"
          on-submit="if draft != '' and not sending and not data.responding then set error to null; try call assistant.send with {text:draft}; set draft to '' catch failure set error to failure.message end end" />
        <ui:Button label="Send" size="lg" class="h-12"
          bind-enabled="draft != '' and not sending and not data.responding" on-press.busy="sending"
          on-press="set error to null; try call assistant.send with {text:draft}; set draft to '' catch failure set error to failure.message end" />
      </Row>
      <Text text="Relo can make interactive tools. Shopping and places use demo data." class="font-caption text-rc-muted-foreground" />
    </Column>"""
    document = ui.assemble(source, {"app": {}, "responding": False, "status": ""})
    document["messageSource"] = ui.assemble('''<Column xmlns:ui="urn:relo:local:components/relo-components" class="gap-2 py-2">
      <Text bind-text="data.role" class="font-caption font-semibold text-rc-muted-foreground" />
      <ui:Card if="data.role == 'You'" class="bg-rc-muted border-0 p-3">
        <Text bind-text="data.text" class="font-body" />
      </ui:Card>
      <Text if="data.role != 'You'" bind-text="data.text" class="font-body" />
    </Column>''', {})["source"]
    document["welcomeSource"] = ui.assemble('''<Column xmlns:ui="urn:relo:local:components/relo-components" class="gap-4 py-4">
      <ui:Badge label="CHAT + INTERACTIVE TOOLS" variant="secondary" />
      <Text text="What can we make together?" class="font-title font-semibold" />
      <Text text="Ask a question, compare options, or turn an idea into a small app you can use right here." class="font-body text-rc-muted-foreground" />
      <ui:Card>
        <ui:CardTitle text="A few ideas to get started" />
        <ui:Button label="Find a thoughtful gift" variant="outline" size="lg" on-press="call assistant.followup with {text:'Help me choose a thoughtful gift under $60. Show a few options I can compare.'}" />
        <ui:Button label="Build a shopping list" variant="outline" size="lg" on-press="call assistant.followup with {text:'Build an interactive grocery shopping list with milk, eggs, apples and coffee. Let me add and check off items.'}" />
        <ui:Button label="Explore restaurants on a map" variant="outline" size="lg" on-press="call assistant.followup with {text:'Show vegetarian-friendly demo restaurants in San Francisco on an interactive map with selectable cards.'}" />
        <ui:Button label="Plan a Lisbon weekend" variant="outline" size="lg" on-press="call assistant.followup with {text:'Plan a relaxed Lisbon weekend with demo stays and walking stops on a map.'}" />
      </ui:Card>
    </Column>''', {})["source"]
    return document
