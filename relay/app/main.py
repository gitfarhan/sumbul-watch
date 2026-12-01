"""Claude usage relay for a Garmin watch.

- Admin page (/) : PIN-protected; log in to Claude, set the poll interval, see/rotate the watch key.
- Watch API (/api/usage) : small cached JSON, protected by the relay key.
- A background loop polls Claude every `poll_minutes` and refreshes the OAuth token.
"""

from __future__ import annotations

import asyncio
import hmac
import html
import logging
import os
import secrets
import time
from contextlib import asynccontextmanager
from datetime import datetime
from pathlib import Path
from typing import Any

from fastapi import Depends, FastAPI, Form, HTTPException, Request
from fastapi.responses import HTMLResponse, JSONResponse, RedirectResponse

from . import auth, claude, store

log = logging.getLogger("relay")
logging.basicConfig(level=os.environ.get("LOG_LEVEL", "INFO"), format="%(asctime)s %(levelname)s %(message)s")

PUBLIC_URL = os.environ.get("PUBLIC_URL", "").rstrip("/")
TEMPLATES = Path(__file__).parent / "templates"
TEMPLATE = (TEMPLATES / "index.html").read_text()
LOGIN_TEMPLATE = (TEMPLATES / "login.html").read_text()

# When the watch asks and the cached data is older than this, fetch fresh data first.
# This also caps on-demand Claude requests at one per USAGE_MAX_AGE seconds.
USAGE_MAX_AGE = int(os.environ.get("USAGE_MAX_AGE", "60"))

_poll_now = asyncio.Event()
_refresh_lock = asyncio.Lock()
_fetch_lock = asyncio.Lock()
_last_attempt = 0.0


# ---------- polling ----------

async def poll_once() -> None:
    async with _fetch_lock:
        await _poll()


async def refresh_if_stale() -> None:
    """Fetch on demand when the cached snapshot is older than USAGE_MAX_AGE."""
    snap = store.load().get("usage")
    if snap and time.time() - snap.get("updated", 0) < USAGE_MAX_AGE:
        return
    if time.time() - _last_attempt < USAGE_MAX_AGE:
        return  # tried recently (maybe failed): don't hammer Claude
    async with _fetch_lock:
        # Another request may have refreshed while we waited for the lock.
        snap = store.load().get("usage")
        if snap and time.time() - snap.get("updated", 0) < USAGE_MAX_AGE:
            return
        if time.time() - _last_attempt < USAGE_MAX_AGE:
            return
        await _poll()


async def _poll() -> None:
    global _last_attempt
    state = store.load()
    oauth = state.get("oauth")
    if not oauth:
        return
    _last_attempt = time.time()  # only real attempts count toward the on-demand rate limit
    try:
        async with _refresh_lock:
            state = store.load()
            oauth = state["oauth"]
            if claude.needs_refresh(oauth):
                log.info("refreshing OAuth token")
                try:
                    oauth = await claude.refresh(oauth)
                except claude.ClaudeError as e:
                    if e.status in (400, 401):
                        # Refresh token revoked/expired: a new login is required.
                        store.update(oauth=None, last_error={"at": int(time.time()), "msg": f"Log in again. {e}"})
                        return
                    raise
                store.update(oauth=oauth)
        raw = await claude.fetch_usage(oauth["access_token"])
        snap = claude.normalize(raw)
        store.update(usage=snap, last_error=None)
        log.info("usage: session=%s weekly=%s", snap.get("session"), snap.get("weekly"))
    except claude.ClaudeError as e:
        log.warning("poll failed: %s", e)
        store.update(last_error={"at": int(time.time()), "msg": str(e)})
    except Exception as e:  # network errors etc.
        log.exception("poll error")
        store.update(last_error={"at": int(time.time()), "msg": f"{type(e).__name__}: {e}"})


async def poll_loop() -> None:
    while True:
        await poll_once()
        minutes = max(1, int(store.load()["settings"]["poll_minutes"]))
        try:
            await asyncio.wait_for(_poll_now.wait(), timeout=minutes * 60)
        except asyncio.TimeoutError:
            pass
        _poll_now.clear()


@asynccontextmanager
async def lifespan(_: FastAPI):
    store.load()  # create state + relay key on first boot
    if not auth.pin_configured():
        log.error("RELAY_PIN is not set (or shorter than 4 chars): the admin page stays locked")
    task = asyncio.create_task(poll_loop())
    yield
    task.cancel()


app = FastAPI(title="Claude usage relay", lifespan=lifespan, docs_url=None, redoc_url=None)


# ---------- auth ----------

admin = auth.require_admin


def watch_key(request: Request) -> None:
    # Header only: query strings end up in proxy/CDN logs.
    given = request.headers.get("x-relay-key") or ""
    if not hmac.compare_digest(given, store.load()["relay_key"]):
        raise HTTPException(401, "bad relay key")


# ---------- watch API ----------

@app.get("/api/usage", dependencies=[Depends(watch_key)])
async def api_usage() -> JSONResponse:
    if store.load().get("oauth"):
        await refresh_if_stale()
    state = store.load()
    if not state.get("oauth"):
        return JSONResponse({"ok": False, "err": "login"})
    snap = state.get("usage")
    if not snap:
        return JSONResponse({"ok": False, "err": "pending"})
    out = dict(snap)
    out["now"] = int(time.time())  # lets the watch detect clock skew
    if state.get("last_error"):
        out["stale"] = True
    return JSONResponse(out)


@app.get("/healthz")
async def healthz() -> dict[str, str]:
    return {"status": "ok"}


# ---------- PIN login ----------

@app.get("/login", response_class=HTMLResponse)
async def login_page(request: Request, error: str = "") -> HTMLResponse:
    if auth.valid_session(request.cookies.get(auth.COOKIE)):
        return RedirectResponse("/", status_code=303)
    msg = ""
    if not auth.pin_configured():
        msg = "RELAY_PIN is not set on the server. Add it to .env and restart."
    elif error == "pin":
        msg = "Wrong PIN."
    elif error.startswith("wait"):
        msg = f"Too many attempts. Try again in {error[4:]} seconds."
    page = LOGIN_TEMPLATE.replace("{{error}}", f'<p class="err">{html.escape(msg)}</p>' if msg else "")
    return HTMLResponse(page)


@app.post("/login")
async def login_submit(request: Request, pin: str = Form(...)) -> RedirectResponse:
    wait = auth.locked_out(request)
    if wait:
        log.warning("PIN locked out for %s", auth.client_id(request))
        return RedirectResponse(f"/login?error=wait{wait}", status_code=303)
    if not auth.check_pin(request, pin):
        log.warning("wrong PIN from %s", auth.client_id(request))
        await asyncio.sleep(1)  # slow down guessing
        return RedirectResponse("/login?error=pin", status_code=303)
    resp = RedirectResponse("/", status_code=303)
    secure = request.url.scheme == "https" or PUBLIC_URL.startswith("https://")
    resp.set_cookie(auth.COOKIE, auth.make_session(), max_age=auth.SESSION_DAYS * 86400,
                    httponly=True, samesite="lax", secure=secure)
    return resp


@app.post("/lock")
async def lock() -> RedirectResponse:
    resp = RedirectResponse("/login", status_code=303)
    resp.delete_cookie(auth.COOKIE)
    return resp


# ---------- admin UI ----------

@app.get("/", response_class=HTMLResponse, dependencies=[Depends(admin)])
async def index(request: Request) -> HTMLResponse:
    s = store.load()
    oauth = s.get("oauth")
    usage = s.get("usage")
    err = s.get("last_error")
    pending = s.get("pending_login")

    if oauth:
        login_html = (
            f'<p class="ok">Connected to Claude. Token valid until {_fmt(oauth["expires_at"])} '
            f'(refreshed automatically).</p>'
            '<form method="post" action="/logout"><button class="secondary">Disconnect Claude</button></form>'
        )
    elif pending and pending.get("url"):
        login_html = (
            '<ol>'
            f'<li><a class="btn" href="{html.escape(pending["url"])}" target="_blank" rel="noopener">'
            'Open Claude login ↗</a></li>'
            '<li>Log in, then copy the code shown on the Claude page.</li>'
            '<li>Paste it here and save:</li>'
            '</ol>'
            '<form method="post" action="/login/complete" class="block">'
            '<input name="code" placeholder="code#state" autocomplete="off" required>'
            '<button>Save</button></form>'
            '<p class="muted">Codes only work for this login link. "Start over" makes a new link and '
            'invalidates older codes.</p>'
            '<form method="post" action="/login/start"><button class="secondary">Start over</button></form>'
        )
    else:
        login_html = (
            '<p>Not connected.</p>'
            '<form method="post" action="/login/start"><button>Log in to Claude</button></form>'
        )
    login_err = s.get("login_error")
    if login_err and not oauth:
        login_html += f'<p class="err">{html.escape(login_err["msg"])}</p>'

    if usage:
        usage_html = "".join(
            _bar(label, usage.get(k))
            for k, label in (
                ("session", "5-hour session"),
                ("weekly", "Weekly"),
                ("weekly_opus", "Weekly Opus"),
                ("weekly_sonnet", "Weekly Sonnet"),
            )
            if usage.get(k)
        ) + f'<p class="muted">Fetched {_fmt(usage["updated"])}</p>'
    else:
        usage_html = '<p class="muted">No data yet.</p>'

    err_html = (
        f'<p class="err">Last error ({_fmt(err["at"])}): {html.escape(err["msg"])}</p>' if err else ""
    )

    base = PUBLIC_URL or str(request.base_url).rstrip("/")
    page = (
        TEMPLATE.replace("{{login}}", login_html)
        .replace("{{usage}}", usage_html + err_html)
        .replace("{{poll}}", str(s["settings"]["poll_minutes"]))
        .replace("{{relay_url}}", html.escape(base))
        .replace("{{relay_key}}", html.escape(s["relay_key"]))
    )
    return HTMLResponse(page)


@app.post("/login/start", dependencies=[Depends(admin)])
async def login_start() -> RedirectResponse:
    url, pending = claude.start_login()
    pending["url"] = url
    # The page then shows a real link: browsers block tabs opened by script.
    store.update(pending_login=pending, login_error=None)
    return RedirectResponse("/", status_code=303)


@app.post("/login/complete", dependencies=[Depends(admin)])
async def login_complete(code: str = Form(...)) -> RedirectResponse:
    s = store.load()
    pending = s.get("pending_login")
    if not pending:
        raise HTTPException(400, "No login in progress.")
    try:
        oauth = await claude.finish_login(code, pending)
    except claude.ClaudeError as e:
        hint = ""
        if "invalid_grant" in str(e):
            hint = " The code may be from an older login link or already used. Click Start over and use the new link."
        store.update(login_error={"at": int(time.time()), "msg": f"Login failed: {e}.{hint}"})
        return RedirectResponse("/", status_code=303)
    store.update(oauth=oauth, pending_login=None, login_error=None, last_error=None, usage=None)
    _poll_now.set()
    await asyncio.sleep(1.5)  # usually enough for the first poll to land
    return RedirectResponse("/", status_code=303)


@app.post("/logout", dependencies=[Depends(admin)])
async def logout() -> RedirectResponse:
    store.update(oauth=None, usage=None, pending_login=None, login_error=None, last_error=None)
    return RedirectResponse("/", status_code=303)


@app.post("/settings", dependencies=[Depends(admin)])
async def save_settings(poll_minutes: int = Form(...)) -> RedirectResponse:
    s = store.load()
    s["settings"]["poll_minutes"] = min(max(poll_minutes, 5), 120)
    store.save(s)
    _poll_now.set()
    return RedirectResponse("/", status_code=303)


@app.post("/refresh", dependencies=[Depends(admin)])
async def refresh_now() -> RedirectResponse:
    _poll_now.set()
    await asyncio.sleep(1.5)
    return RedirectResponse("/", status_code=303)


@app.post("/rotate-key", dependencies=[Depends(admin)])
async def rotate_key() -> RedirectResponse:
    store.update(relay_key=secrets.token_urlsafe(24))
    return RedirectResponse("/", status_code=303)


# ---------- helpers ----------

def _fmt(ts: int | None) -> str:
    if not ts:
        return "-"
    return datetime.fromtimestamp(ts).strftime("%d %b %H:%M")


def _bar(label: str, w: dict[str, Any]) -> str:
    pct = max(0, min(100, int(w["pct"])))
    cls = "hi" if pct >= 80 else "mid" if pct >= 50 else ""
    return (
        f'<div class="row"><span>{label}</span><span>{pct}%</span></div>'
        f'<div class="bar"><div class="fill {cls}" style="width:{pct}%"></div></div>'
        f'<p class="muted">Resets {_fmt(w.get("reset"))}</p>'
    )

