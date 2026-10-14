import os
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parents[2]
REPO_ROOT = BACKEND_ROOT.parent


def load_openai_environment():
    """Load only provider settings, without shell evaluation or credential logging."""
    path = BACKEND_ROOT / ".env.openai"
    if path.is_file():
        for line in path.read_text().splitlines():
            line = line.strip().removeprefix("export ")
            if line.startswith("sk-") and "=" not in line:
                os.environ.setdefault("OPENAI_API_KEY", line)
                continue
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            if key.strip() in {"OPENAI_API_KEY", "OPENAI_BASE_URL", "OPENAI_ORG_ID", "OPENAI_PROJECT_ID"}:
                os.environ.setdefault(key.strip(), value.strip().strip("\"'"))


def database_path():
    return Path(os.environ.get("RELO_CHAT_DB", REPO_ROOT / "artifacts/chat/conversations.sqlite3"))


def validator_engine():
    return os.environ.get("RELO_CHAT_ENGINE", "rust-cli")


def validator_path():
    default = REPO_ROOT / ("artifacts/chat/relo-chat-validate" if validator_engine() == "swift" else "artifacts/rust/server/relo")
    return Path(os.environ.get("RELO_CHAT_VALIDATOR", default))
