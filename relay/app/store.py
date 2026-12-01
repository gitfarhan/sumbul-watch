"""Tiny JSON-file store for tokens, settings and the cached usage snapshot."""

from __future__ import annotations

import json
import os
import secrets
import threading
from pathlib import Path
from typing import Any

DATA_DIR = Path(os.environ.get("DATA_DIR", "/data"))
STATE_FILE = DATA_DIR / "state.json"

DEFAULT_SETTINGS: dict[str, Any] = {
    "poll_minutes": 15,
}

_lock = threading.Lock()


def _default_state() -> dict[str, Any]:
    return {
        "settings": dict(DEFAULT_SETTINGS),
        "relay_key": secrets.token_urlsafe(24),
        "session_secret": secrets.token_urlsafe(32),
        "oauth": None,  # {access_token, refresh_token, expires_at, scope}
        "pending_login": None,  # {verifier, state, created_at}
        "usage": None,  # normalized snapshot served to the watch
        "last_error": None,
        "login_error": None,
    }


def load() -> dict[str, Any]:
    with _lock:
        if not STATE_FILE.exists():
            state = _default_state()
            _write(state)
            return state
        state = json.loads(STATE_FILE.read_text())
        # Fill in keys added by newer versions, and persist them (secrets must stay stable).
        changed = False
        for k, v in _default_state().items():
            if k not in state:
                state[k] = v
                changed = True
        for k, v in DEFAULT_SETTINGS.items():
            if k not in state["settings"]:
                state["settings"][k] = v
                changed = True
        if changed:
            _write(state)
        return state


def save(state: dict[str, Any]) -> None:
    with _lock:
        _write(state)


def update(**changes: Any) -> dict[str, Any]:
    state = load()
    state.update(changes)
    save(state)
    return state


def _write(state: dict[str, Any]) -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=2))
    os.chmod(tmp, 0o600)
    tmp.replace(STATE_FILE)
