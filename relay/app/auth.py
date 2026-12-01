"""PIN login for the admin pages, with signed session cookies and brute-force limits.

The relay is reachable from the internet (Cloudflare Tunnel), so the admin UI is locked
behind RELAY_PIN. The watch API uses the separate relay key, not the PIN.
"""

from __future__ import annotations

import hashlib
import hmac
import os
import secrets
import time
from collections import defaultdict, deque

from fastapi import HTTPException, Request

from . import store

PIN = os.environ.get("RELAY_PIN", "").strip()
SESSION_DAYS = int(os.environ.get("SESSION_DAYS", "30"))
COOKIE = "relay_session"

# Per-client and global failure limits inside a sliding window.
WINDOW = 15 * 60
MAX_FAILS_PER_CLIENT = 5
MAX_FAILS_GLOBAL = 20

_fails: dict[str, deque[float]] = defaultdict(deque)
_global_fails: deque[float] = deque()


def pin_configured() -> bool:
    return len(PIN) >= 4


def client_id(request: Request) -> str:
    # cloudflared sets CF-Connecting-IP; fall back to the proxy chain, then the socket.
    ip = request.headers.get("cf-connecting-ip")
    if not ip:
        fwd = request.headers.get("x-forwarded-for", "")
        ip = fwd.split(",")[0].strip() if fwd else ""
    return ip or (request.client.host if request.client else "unknown")


def _prune(q: deque[float], now: float) -> None:
    while q and q[0] < now - WINDOW:
        q.popleft()


def locked_out(request: Request) -> int:
    """Seconds until another attempt is allowed, or 0."""
    now = time.time()
    q = _fails[client_id(request)]
    _prune(q, now)
    _prune(_global_fails, now)
    if len(q) >= MAX_FAILS_PER_CLIENT:
        return int(q[0] + WINDOW - now) + 1
    if len(_global_fails) >= MAX_FAILS_GLOBAL:
        return int(_global_fails[0] + WINDOW - now) + 1
    return 0


def check_pin(request: Request, given: str) -> bool:
    ok = pin_configured() and hmac.compare_digest(given.strip().encode(), PIN.encode())
    if ok:
        _fails.pop(client_id(request), None)
    else:
        now = time.time()
        _fails[client_id(request)].append(now)
        _global_fails.append(now)
    return ok


def _key() -> bytes:
    # Changing the PIN invalidates every existing session.
    secret = store.load()["session_secret"]
    return hashlib.sha256(f"{secret}:{PIN}".encode()).digest()


def make_session() -> str:
    exp = int(time.time()) + SESSION_DAYS * 86400
    nonce = secrets.token_urlsafe(8)
    msg = f"{exp}.{nonce}"
    sig = hmac.new(_key(), msg.encode(), hashlib.sha256).hexdigest()
    return f"{msg}.{sig}"


def valid_session(value: str | None) -> bool:
    if not value or not pin_configured():
        return False
    try:
        exp, nonce, sig = value.split(".", 2)
        expected = hmac.new(_key(), f"{exp}.{nonce}".encode(), hashlib.sha256).hexdigest()
        return hmac.compare_digest(sig, expected) and int(exp) > time.time()
    except ValueError:
        return False


def require_admin(request: Request) -> None:
    """FastAPI dependency: send the browser to /login unless it has a valid session."""
    if not valid_session(request.cookies.get(COOKIE)):
        raise HTTPException(303, headers={"Location": "/login"})
