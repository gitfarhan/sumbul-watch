# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A Garmin Connect IQ **watch face** that shows the user's claude.ai plan limits (5-hour session + weekly %) on a Forerunner 170 (`fr170`), plus a self-hosted relay that talks to Claude.

```
watch/  Connect IQ watch face (Monkey C): brutalist B/W face + 15-min background refresh
        watch/refresh/ = "Sumbul Refresh" watch app (manual refresh button); watch/common/ = code + fonts shared by both
relay/  FastAPI service (Docker): holds the Claude OAuth token, polls usage, serves /api/usage to the watch
README.md full setup/build/deploy guide written for coding agents — keep it in sync with code changes
```

Data flow: relay fetches `GET https://api.anthropic.com/api/oauth/usage` (undocumented Claude Code endpoint, needs an OAuth token with `user:profile` scope) on watch requests when the cache is older than `USAGE_MAX_AGE` (60 s, one shared fetch, failures not retried within that window) and on a `POLL_MINUTES` schedule (relay `.env`), normalizes it to `{ok, updated, session:{pct,reset}, weekly:{pct,reset}}` (epoch seconds), and caches it. The watch calls `<relayUrl>/api/usage` with header `X-Relay-Key` through the phone (Garmin Connect). The watch never holds Claude credentials.

Why a relay: a `claude setup-token` token lacks `user:profile` (403), and Claude Code's own token can't be shared because refresh tokens rotate. The relay does its own PKCE login (Claude Code's client ID, manual code-paste redirect); constants are in `relay/app/claude.py` and overridable via env.

## Commands

Watch (SDK path comes from SDK Manager; `monkeyc`/`monkeydo` are on PATH in new shells):
```
cd watch
monkeyc -f monkey.jungle -d fr170 -o bin/ClaudeUsage.prg -y ~/.garmin/developer_key.der -l 2   # build (type check level 2)
connectiq &            # start simulator first and wait for the watch to render
monkeydo bin/ClaudeUsage.prg fr170
```
For simulator tests against the local relay, build a copy whose `resources/settings/properties.xml` has the relay URL/key filled in, and untick Settings > Use Device HTTPS Requirements in the simulator.
Sideload build: `watch/tools/build_sideload.sh` bakes `RELAY_URL`/`RELAY_KEY` from the repo-root `.env` (fallback: `PUBLIC_URL` in `relay/.env`) into the `.prg`; sideloaded faces can't be configured from Garmin Connect. It builds both `watch/bin/ClaudeUsage.prg` (face) and `watch/bin/SumbulRefresh.prg`; copy both to `GARMIN/APPS/` with OpenMTP.

Relay:
```
cd relay
uv venv .venv && uv pip install -p .venv/bin/python -r requirements.txt
DATA_DIR=./data RELAY_PIN=123456 .venv/bin/uvicorn app.main:app --port 8000 --reload   # local dev
cp .env.example .env && docker compose up -d --build                                  # docker (needs RELAY_PIN in .env)
```

## Constraints worth knowing

- iPhone + Garmin Connect only allows HTTPS with a publicly trusted cert: the real watch uses the relay's public HTTPS URL (e.g. via Cloudflare Tunnel), never plain HTTP. Use placeholders like `relay.example.com` in docs; never commit a real hostname.
- The relay is internet-facing. Admin pages require the PIN session (`app/auth.py`: `RELAY_PIN` from `.env`, signed cookie, 5 fails/IP and 20 global per 15 min). `/api/usage` takes the relay key in the `X-Relay-Key` header only (no query param: it would land in CDN logs). `/healthz` is the only unauthenticated route.
- Background process memory on fr170 is 64 KB: keep `(:background)` code small. Watch faces can't take button input or make foreground web requests; all fetching happens in `UsageServiceDelegate`.
- Design: black/white only, monospace bitmap fonts (`common/resources/fonts`, generated from JetBrains Mono by `watch/tools/make_font.py`), straight segmented bars. Time/date use the same small font as labels so the usage bars stay the focus. All UI text is English.
- Manual refresh: holding the face's mascot (`FaceDelegate.onPress`) calls `Complications.exitTo` on the refresh app's private complication. Apps can't share storage, so the refresh app publishes the snapshot as that complication's string value (`common/source/UsageLink.mc`) and the face subscribes and keeps the newer one. Both apps must be signed with the same developer key. Button cooldown is 60 s (`COOLDOWN_SECONDS`). Code in `common/` is annotated `(:background)` for the face, so the refresh manifest also declares the Background permission.
- fr170 is AMOLED: in sleep with `requiresBurnInProtection`, `FaceView.drawAlwaysOn` draws only a few shifted text lines.
- Background temporal events can't be more frequent than 5 minutes (`REFRESH_MINUTES` in the repo-root `.env`, baked into the `refreshMinutes` property by `build_sideload.sh`; default in `ClaudeUsageApp.mc`).
- State (tokens, relay key, settings) lives in `$DATA_DIR/state.json` (mode 600). Don't log tokens.
