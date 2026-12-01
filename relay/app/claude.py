"""Claude OAuth login (PKCE, manual code paste) and the usage endpoint.

These endpoints are NOT a public Anthropic API. They are the ones Claude Code
uses for `/login` and `/usage`, and may change or stop working at any time.
"""

from __future__ import annotations

import base64
import hashlib
import os
import secrets
import time
from typing import Any
from urllib.parse import urlencode

import httpx

CLIENT_ID = os.environ.get("CLAUDE_OAUTH_CLIENT_ID", "9d1c250a-e61b-44d9-88ed-5944d1962f5e")
AUTHORIZE_URL = os.environ.get("CLAUDE_OAUTH_AUTHORIZE_URL", "https://claude.com/cai/oauth/authorize")
TOKEN_URL = os.environ.get("CLAUDE_OAUTH_TOKEN_URL", "https://platform.claude.com/v1/oauth/token")
REDIRECT_URI = os.environ.get("CLAUDE_OAUTH_REDIRECT_URI", "https://platform.claude.com/oauth/code/callback")
SCOPES = os.environ.get("CLAUDE_OAUTH_SCOPES", "user:profile")
USAGE_URL = os.environ.get("CLAUDE_USAGE_URL", "https://api.anthropic.com/api/oauth/usage")

USER_AGENT = "garmin-claude-relay/0.1"
HTTP_TIMEOUT = 20.0


class ClaudeError(Exception):
    def __init__(self, message: str, status: int | None = None):
        super().__init__(message)
        self.status = status


# ---------- OAuth ----------

def start_login() -> tuple[str, dict[str, Any]]:
    """Return (authorize_url, pending) where pending must be stored until the code is pasted."""
    verifier = secrets.token_urlsafe(64)[:96]
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    state = secrets.token_urlsafe(32)
    params = {
        "code": "true",
        "client_id": CLIENT_ID,
        "response_type": "code",
        "redirect_uri": REDIRECT_URI,
        "scope": SCOPES,
        "code_challenge": challenge,
        "code_challenge_method": "S256",
        "state": state,
    }
    pending = {"verifier": verifier, "state": state, "created_at": int(time.time())}
    return f"{AUTHORIZE_URL}?{urlencode(params)}", pending


async def finish_login(pasted: str, pending: dict[str, Any]) -> dict[str, Any]:
    """Exchange the pasted `code#state` string for tokens."""
    pasted = pasted.strip()
    code, _, state = pasted.partition("#")
    if state and state != pending["state"]:
        raise ClaudeError("State mismatch. Start the login again.")
    body = {
        "grant_type": "authorization_code",
        "code": code,
        "state": pending["state"],
        "client_id": CLIENT_ID,
        "redirect_uri": REDIRECT_URI,
        "code_verifier": pending["verifier"],
    }
    return await _token_request(body)


async def refresh(oauth: dict[str, Any]) -> dict[str, Any]:
    body = {
        "grant_type": "refresh_token",
        "refresh_token": oauth["refresh_token"],
        "client_id": CLIENT_ID,
    }
    new = await _token_request(body)
    # Some servers omit a new refresh token; keep the old one in that case.
    if not new.get("refresh_token"):
        new["refresh_token"] = oauth["refresh_token"]
    return new


async def _token_request(body: dict[str, Any]) -> dict[str, Any]:
    async with httpx.AsyncClient(timeout=HTTP_TIMEOUT, headers={"User-Agent": USER_AGENT}) as client:
        r = await client.post(TOKEN_URL, json=body)
    if r.status_code != 200:
        raise ClaudeError(f"Token request failed (HTTP {r.status_code}): {_short(r.text)}", r.status_code)
    data = r.json()
    return {
        "access_token": data["access_token"],
        "refresh_token": data.get("refresh_token"),
        "expires_at": int(time.time()) + int(data.get("expires_in", 3600)),
        "scope": data.get("scope", SCOPES),
    }


def needs_refresh(oauth: dict[str, Any], margin: int = 300) -> bool:
    return oauth.get("expires_at", 0) - margin <= time.time()


# ---------- Usage ----------

async def fetch_usage(access_token: str) -> dict[str, Any]:
    headers = {
        "Authorization": f"Bearer {access_token}",
        "anthropic-beta": "oauth-2025-04-20",
        "User-Agent": USER_AGENT,
    }
    async with httpx.AsyncClient(timeout=HTTP_TIMEOUT) as client:
        r = await client.get(USAGE_URL, headers=headers)
    if r.status_code != 200:
        raise ClaudeError(f"Usage request failed (HTTP {r.status_code}): {_short(r.text)}", r.status_code)
    return r.json()


def normalize(raw: dict[str, Any]) -> dict[str, Any]:
    """Shrink the large usage payload to what a watch needs. Times are epoch seconds."""

    def window(key: str) -> dict[str, Any] | None:
        w = raw.get(key)
        if not isinstance(w, dict) or w.get("utilization") is None:
            return None
        return {"pct": round(float(w["utilization"])), "reset": _epoch(w.get("resets_at"))}

    out: dict[str, Any] = {
        "ok": True,
        "updated": int(time.time()),
        "session": window("five_hour"),
        "weekly": window("seven_day"),
    }
    # Model-specific weekly caps only appear on some plans.
    for key, name in (("seven_day_opus", "weekly_opus"), ("seven_day_sonnet", "weekly_sonnet")):
        w = window(key)
        if w:
            out[name] = w
    return out


def _epoch(iso: str | None) -> int | None:
    if not iso:
        return None
    from datetime import datetime

    return int(datetime.fromisoformat(iso).timestamp())


def _short(text: str, n: int = 300) -> str:
    return text if len(text) <= n else text[:n] + "…"
