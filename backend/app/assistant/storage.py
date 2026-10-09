"""Small transactional local store. Every lookup enforces the native host's owner ID."""
from contextlib import contextmanager
from copy import deepcopy
import json
import sqlite3
import threading
import time
import uuid
from ..errors import ServiceError


def encode(value):
    return json.dumps(value, ensure_ascii=False, allow_nan=False, separators=(",", ":"))


class ChatStorage:
    def __init__(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        self.lock = threading.RLock()
        self.db = sqlite3.connect(path, check_same_thread=False, timeout=10)
        self.db.row_factory = sqlite3.Row
        self.db.executescript("""
            PRAGMA journal_mode=WAL;
            PRAGMA foreign_keys=ON;
            CREATE TABLE IF NOT EXISTS chats(id TEXT PRIMARY KEY, owner TEXT NOT NULL, title TEXT NOT NULL, updated REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS messages(id TEXT PRIMARY KEY, chat TEXT NOT NULL REFERENCES chats(id), body TEXT NOT NULL, request_id TEXT, UNIQUE(chat,request_id));
            CREATE TABLE IF NOT EXISTS card_states(message TEXT PRIMARY KEY REFERENCES messages(id), value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS resources(chat TEXT NOT NULL REFERENCES chats(id), key TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY(chat,key));
        """)
        self.db.commit()

    @contextmanager
    def transaction(self):
        with self.lock, self.db:
            yield self.db

    def close(self):
        with self.lock:
            self.db.close()

    def owned(self, db, owner, chat):
        row = db.execute("SELECT * FROM chats WHERE id=? AND owner=?", (chat, owner)).fetchone()
        if row is None:
            raise ServiceError("Conversation not found", "unavailable", 404)
        return row

    def create(self, owner, title="New chat"):
        if not isinstance(owner, str) or not 1 <= len(owner) <= 128:
            raise ServiceError("Invalid chat owner")
        chat = uuid.uuid4().hex
        with self.transaction() as db:
            db.execute("INSERT INTO chats VALUES(?,?,?,?)", (chat, owner, title[:80], time.time()))
        return self.snapshot(owner, chat)

    def conversations(self, owner):
        with self.transaction() as db:
            return [dict(row) for row in db.execute("SELECT id,title,updated FROM chats WHERE owner=? ORDER BY updated DESC LIMIT 100", (owner,))]

    def snapshot(self, owner, chat):
        with self.transaction() as db:
            row = self.owned(db, owner, chat)
            messages = []
            for item in db.execute("SELECT m.body,s.value FROM messages m LEFT JOIN card_states s ON s.message=m.id WHERE m.chat=? ORDER BY m.rowid", (chat,)):
                message = json.loads(item["body"])
                if item["value"] is not None and message.get("document"):
                    message["document"]["data"]["app"] = json.loads(item["value"])
                messages.append(message)
            return {"id": chat, "title": row["title"], "messages": messages,
                    "responding": any(m["status"] == "pending" for m in messages)}

    def accept(self, owner, chat, text, request_id, retry_id=None):
        with self.transaction() as db:
            self.owned(db, owner, chat)
            previous = db.execute("SELECT body FROM messages WHERE chat=? AND request_id=?", (chat, request_id)).fetchone()
            if previous:
                return json.loads(previous["body"])["id"], False
            rows = [json.loads(r[0]) for r in db.execute("SELECT body FROM messages WHERE chat=? ORDER BY rowid", (chat,))]
            if any(m["status"] == "pending" for m in rows):
                raise ServiceError("A response is already in progress", "busy", 409)
            if retry_id:
                message = next((m for m in rows if m["id"] == retry_id and m["status"] == "failed"), None)
                if not message or message["role"] != "assistant":
                    raise ServiceError("Only a failed assistant response can be retried")
                message.update(status="pending", error=None, text="")
                db.execute("UPDATE messages SET body=? WHERE id=?", (encode(message), retry_id))
                return retry_id, True
            if len(rows) >= 100:
                raise ServiceError("Start a new chat to continue; this conversation has 100 messages", "limitExceeded", 409)
            user = {"id": uuid.uuid4().hex, "role": "user", "text": text, "status": "complete"}
            assistant = {"id": uuid.uuid4().hex, "role": "assistant", "text": "", "status": "pending", "error": None}
            db.execute("INSERT INTO messages VALUES(?,?,?,NULL)", (user["id"], chat, encode(user)))
            db.execute("INSERT INTO messages VALUES(?,?,?,?)", (assistant["id"], chat, encode(assistant), request_id))
            title = text[:60] if not rows else self.owned(db, owner, chat)["title"]
            db.execute("UPDATE chats SET title=?,updated=? WHERE id=?", (title, time.time(), chat))
            return assistant["id"], True

    def finish(self, owner, chat, message_id, *, result=None, error=None):
        with self.transaction() as db:
            self.owned(db, owner, chat)
            row = db.execute("SELECT body FROM messages WHERE id=? AND chat=?", (message_id, chat)).fetchone()
            if row is None:
                raise ServiceError("Message not found")
            message = json.loads(row[0])
            if message["status"] != "pending":
                return
            if error:
                message.update(status="failed", error=error, text="")
            else:
                message.update(deepcopy(result), status="complete", error=None)
            db.execute("UPDATE messages SET body=? WHERE id=?", (encode(message), message_id))
            db.execute("UPDATE chats SET updated=? WHERE id=?", (time.time(), chat))

    def interrupt_pending(self):
        with self.transaction() as db:
            for row in db.execute("SELECT id,body FROM messages").fetchall():
                message = json.loads(row["body"])
                if message["status"] == "pending":
                    message.update(status="failed", error="The backend restarted before the response finished. Retry to continue.")
                    db.execute("UPDATE messages SET body=? WHERE id=?", (encode(message), row["id"]))

    def save_card(self, owner, chat, message_id, value):
        serialized = encode(value)
        if not isinstance(value, dict) or len(serialized.encode()) > 32_000:
            raise ServiceError("Mini-app state must be a record of at most 32 KiB")
        with self.transaction() as db:
            self.owned(db, owner, chat)
            row = db.execute("SELECT body FROM messages WHERE chat=? AND id=?", (chat, message_id)).fetchone()
            if not row or not json.loads(row[0]).get("document"):
                raise ServiceError("Interactive card not found")
            db.execute("INSERT INTO card_states VALUES(?,?) ON CONFLICT(message) DO UPDATE SET value=excluded.value", (message_id, serialized))
        return value

    def resource(self, owner, chat, key, default):
        with self.transaction() as db:
            self.owned(db, owner, chat)
            row = db.execute("SELECT value FROM resources WHERE chat=? AND key=?", (chat, key)).fetchone()
            return json.loads(row[0]) if row else deepcopy(default)

    def put_resource(self, owner, chat, key, value):
        with self.transaction() as db:
            self.owned(db, owner, chat)
            db.execute("INSERT INTO resources VALUES(?,?,?) ON CONFLICT(chat,key) DO UPDATE SET value=excluded.value", (chat, key, encode(value)))
        return value
