# sumbul-watch-relay

A Garmin Connect IQ **watch face** that shows your **claude.ai plan usage** (5-hour session and weekly limits) as straight segmented bars, plus the small self-hosted **relay** service that fetches the numbers from Claude.

This README is written so that a coding agent (or a human) can set up, build, deploy and operate everything end to end. Steps that need a person (a browser login, the phone, the physical watch) are marked **[HUMAN]**. Everything else can be automated.

```
 ┌──────────────┐   OAuth + usage    ┌──────────────────────────┐   HTTPS + X-Relay-Key   ┌──────────────────┐   BLE   ┌───────┐
 │  Claude API  │ ◀───────────────── │  relay (Docker, FastAPI) │ ◀────────────────────── │ phone            │ ◀────── │ watch │
 └──────────────┘   every 15 min     │  /api/usage  admin (PIN) │                         │ (Garmin Connect) │         │ face  │
                                     └──────────────────────────┘                         └──────────────────┘         └───────┘
```

- The watch never holds Claude credentials. It only knows the relay URL and a relay key.
- The relay logs in to Claude once (OAuth, in its web admin page), refreshes its own token, and serves a tiny JSON to the watch. When the watch asks and the cached data is older than `USAGE_MAX_AGE` (60 s), the relay fetches fresh numbers first, so the watch always gets near-real-time data. A scheduled poll (`POLL_MINUTES` in `relay/.env`, default 15) keeps the admin page current.
- The usage endpoint (`GET https://api.anthropic.com/api/oauth/usage`) is the one Claude Code uses for `/usage`. It is **not a documented public API** and may change or stop working without notice.

---

## Contents

1. [Repository layout](#1-repository-layout)
2. [Prerequisites](#2-prerequisites)
3. [Deploy the relay](#3-deploy-the-relay)
4. [Expose the relay over HTTPS](#4-expose-the-relay-over-https)
5. [Connect Claude [HUMAN]](#5-connect-claude-human)
6. [Build the watch face](#6-build-the-watch-face)
7. [Install on the watch [HUMAN]](#7-install-on-the-watch-human)
8. [Operations](#8-operations)
9. [Troubleshooting](#9-troubleshooting)
10. [Reference](#10-reference)

---

## 1. Repository layout

```
relay/                      FastAPI service, runs in Docker
  app/main.py               routes: admin UI, PIN login, /api/usage, /healthz, background poller
  app/auth.py               PIN check, signed session cookie, brute-force limits
  app/claude.py             Claude OAuth (PKCE, manual code paste), token refresh, usage fetch + normalize
  app/store.py              JSON state file ($DATA_DIR/state.json, mode 600)
  app/templates/            admin and login pages
  Dockerfile, docker-compose.yml, requirements.txt
  .env.example              relay config (copy to relay/.env)
watch/                      Connect IQ apps (Monkey C)
  manifest.xml              Sumbul Watch: app type "watchface", target devices, permissions
  source/                   face only: FaceView (drawing), FaceDelegate (hold mascot, reads the refresh link),
                            background service delegate
  resources/                face strings, settings, launcher icon
  refresh/                  Sumbul Refresh: app type "watch-app" with a REFRESH button (own manifest + jungle)
  common/source/            shared by both: UsageFetcher (HTTP), UsageStore, UsageLink (complication codec), Ui
  common/resources/fonts/   bitmap fonts (JetBrains Mono, OFL)
  tools/build_sideload.sh   build both .prg files with relay URL + key baked in (reads ../.env)
  tools/make_font.py        regenerate the bitmap fonts from a TTF
.env.example                watch build config (copy to .env at repo root)
CLAUDE.md                   short developer notes
```

## 2. Prerequisites

Relay host:
- Docker with the Compose plugin.
- A way to serve it over **HTTPS with a publicly trusted certificate**. iPhones (Garmin Connect on iOS) reject plain HTTP and self-signed certificates. This guide uses a Cloudflare Tunnel; any reverse proxy with a valid certificate works.
- A claude.ai account (Pro/Max) whose usage you want to show.

Build machine (macOS, Linux or Windows; commands below are for macOS/Linux):
- [Connect IQ SDK Manager](https://developer.garmin.com/connect-iq/sdk/). Use it to install the latest SDK and the device files for your watch, and set that SDK as current.
- Java 17+ (the Monkey C compiler runs on the JVM).
- A Connect IQ developer key (created below).
- An MTP file transfer tool for copying the app to the watch, e.g. [OpenMTP](https://openmtp.ganeshrvel.com/) on macOS (`brew install --cask openmtp`).

Watch: any Connect IQ device with API level 3.2+. The manifest targets the Forerunner 170 (`fr170`). See [Adding a device](#adding-a-device).

## 3. Deploy the relay

```bash
git clone <this repo> sumbul-watch-relay
cd sumbul-watch-relay/relay
cp .env.example .env
chmod 600 .env
```

Edit `relay/.env`:

| Variable | Required | Meaning |
|---|---|---|
| `RELAY_PIN` | yes | PIN for the admin web page. Use 6+ digits: the page is reachable from the internet. If it's empty or shorter than 4 characters, the admin page stays locked and the log says `RELAY_PIN is not set`. Generate one: `python3 -c "import secrets; print(f'{secrets.randbelow(10**8):08d}')"` |
| `PUBLIC_URL` | recommended | The public HTTPS URL of the relay, e.g. `https://relay.example.com`. Shown on the admin page as the value to give the watch. |
| `RELAY_BIND` | no | Host interface for the published port. Default `127.0.0.1` (right when the tunnel/proxy runs on the same host). |
| `RELAY_PORT` | no | Host port. Default `8000`. |
| `TZ` | no | Time zone for the admin page timestamps. Default `UTC`. |
| `SESSION_DAYS` | no | How long an admin login lasts. Default `30`. |
| `USAGE_MAX_AGE` | no | Seconds. When the watch requests data older than this, the relay fetches fresh data from Claude first. Also caps on-demand Claude calls at one per this many seconds. Default `60`. |
| `LOG_LEVEL` | no | Default `INFO`. |

Start it:

```bash
docker compose up -d --build
docker compose ps                         # wait until STATUS is "healthy" (about 1 min)
curl -fsS http://127.0.0.1:8000/healthz   # -> {"status":"ok"}
docker compose logs --tail=50 relay       # must not contain "RELAY_PIN is not set"
```

State (Claude tokens, relay key, settings) lives in the Docker volume `relay-data` at `/data/state.json`. Back it up and never commit it.

Local development without Docker:

```bash
cd relay
uv venv .venv && uv pip install -p .venv/bin/python -r requirements.txt   # or: python -m venv .venv && .venv/bin/pip install -r requirements.txt
DATA_DIR=./data RELAY_PIN=123456 .venv/bin/uvicorn app.main:app --port 8000 --reload
```

## 4. Expose the relay over HTTPS

The watch reaches the relay through the phone, so the relay needs a public HTTPS hostname with a valid certificate. Below, `relay.example.com` stands for your hostname.

### Option A: Cloudflare Tunnel

Locally managed tunnel (`config.yml`): add a rule above the final catch-all.

```yaml
ingress:
  - hostname: relay.example.com
    service: http://localhost:8000
  # ...other rules...
  - service: http_status:404
```

```bash
cloudflared tunnel route dns <TUNNEL_NAME_OR_ID> relay.example.com
sudo systemctl restart cloudflared        # or restart the cloudflared container
```

Remotely managed tunnel (Zero Trust dashboard): Networks → Tunnels → your tunnel → Public Hostname → add `relay.example.com`, type `HTTP`, URL `localhost:8000`.

If cloudflared runs in a container, `localhost` is the cloudflared container itself. Use `http://host.docker.internal:8000`, or put both containers on one Docker network and use `http://sumbul-watch-relay:8000`.

Cloudflare settings that matter:
- Don't put Cloudflare Access (an interactive login wall) in front of `/api/*`. The watch can't log in. The admin page is already protected by the PIN.
- Bot Fight Mode can challenge the phone's requests. If the watch shows `! FAILED: NET ...` while `curl` works, add a WAF skip rule for `http.request.uri.path eq "/api/usage"`.
- Leave caching off for `/api/usage` (the default for JSON).

### Option B: any reverse proxy

Proxy `https://relay.example.com` → `http://127.0.0.1:8000` with a publicly trusted certificate (Caddy, nginx + Let's Encrypt, Tailscale Funnel, etc.). The relay trusts `X-Forwarded-*` and `CF-Connecting-IP` headers for client IPs and the scheme.

### Verify

```bash
curl -fsS https://relay.example.com/healthz                                        # {"status":"ok"}
curl -s -o /dev/null -w '%{http_code}\n' https://relay.example.com/api/usage       # 401 (no key) is correct
curl -s -o /dev/null -w '%{http_code}\n' https://relay.example.com/                # 303 (redirect to /login) is correct
```

Also check that the hostname resolves on the network the phone uses. A home router or local DNS server (Pi-hole, AdGuard, split-horizon zones) may not know a newly created record. From the phone's browser on home Wi-Fi, `https://relay.example.com/healthz` should load.

## 5. Connect Claude [HUMAN]

1. Open `https://relay.example.com` and enter the PIN.
2. Click **Log in to Claude**, then **Open Claude login ↗**. Log in with the Claude account and copy the code the Claude page shows.
3. Paste it into the relay page and click **Save**. The page should show "Connected to Claude" and the 5-hour and weekly usage within a few seconds.
4. In **For the Garmin watch**, copy the **Relay key**. You need it in step 6.

Each **Start over** creates a new login link and invalidates codes from older links. The relay refreshes its token by itself. If the page ever shows "Log in again", repeat this step.

## 6. Build the watch face

### 6.1 One-time: developer key

```bash
mkdir -p ~/.garmin && chmod 700 ~/.garmin
openssl genrsa -out ~/.garmin/developer_key.pem 4096
openssl pkcs8 -topk8 -inform PEM -outform DER -in ~/.garmin/developer_key.pem -out ~/.garmin/developer_key.der -nocrypt
chmod 600 ~/.garmin/developer_key.*
```

Back this key up. Every later build of the app must be signed with the same key. The build script uses `~/.garmin/developer_key.der`; override it with `DEV_KEY=/path/to/key.der`.

### 6.2 Configure

Sideloaded apps usually can't be configured from the Garmin Connect app, so the relay URL and key are compiled into the build.

```bash
cd <repo root>
cp .env.example .env && chmod 600 .env
# edit .env:
#   RELAY_URL=https://relay.example.com
#   RELAY_KEY=<relay key from step 5>
```

`build_sideload.sh` takes values from, in order: the environment (`RELAY_URL`, `RELAY_KEY`), then `./.env`, then `PUBLIC_URL` in `relay/.env` as a fallback for the URL. It reads `.env` as text and never executes it. It warns if the URL isn't `https://`.

### 6.3 Build

```bash
watch/tools/build_sideload.sh            # default device: fr170
watch/tools/build_sideload.sh fenix8pro47mm   # any device listed in manifest.xml
```

Output, both git-ignored and both **containing the relay key** (don't share them). The committed `properties.xml` files stay empty.

| File | App | Type |
|---|---|---|
| `watch/bin/ClaudeUsage.prg` | Sumbul Watch | watch face |
| `watch/bin/SumbulRefresh.prg` | Sumbul Refresh | watch app (optional, for manual refresh) |

The script finds `monkeyc` on `PATH`, or else in the SDK selected in SDK Manager (`~/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg` on macOS). Plain build without baked settings:

```bash
cd watch
monkeyc -f monkey.jungle -d fr170 -o bin/ClaudeUsage.prg -y ~/.garmin/developer_key.der -l 2
cd refresh
monkeyc -f monkey.jungle -d fr170 -o ../bin/SumbulRefresh.prg -y ~/.garmin/developer_key.der -l 2
```

Both apps must be signed with the **same developer key**: the refresh app publishes its data as a `private` complication, which only apps with the same key can read.

### 6.4 Optional: try it in the simulator

```bash
connectiq &                                   # start the simulator; wait until the watch image renders
monkeydo watch/bin/ClaudeUsage.prg fr170
monkeydo watch/bin/SumbulRefresh.prg fr170    # the refresh app; click REFRESH
```

- In the simulator menu, untick **Settings → Use Device HTTPS Requirements** if you point it at a local `http://` relay.
- A watch face fetches only from its background service. Trigger it from the simulator's background-event menu instead of waiting 15 minutes.
- Use the low-power / sleep option to see the always-on layout.

## 7. Install on the watch [HUMAN]

1. On the watch: **Settings → System → USB Mode → MTP**. In "Garmin" USB mode the watch shows up as a vendor-specific device and MTP tools see nothing.
2. Connect the watch by USB. Quit anything else that grabs USB devices: Garmin Express, Android File Transfer, the Connect IQ simulator, and Preview/Image Capture.
3. With OpenMTP (Kalam mode), open `GARMIN/Apps` on the watch and copy `watch/bin/ClaudeUsage.prg` and `watch/bin/SumbulRefresh.prg` into it. Replace files that already exist.
4. **Unplug the watch.** It installs new apps after disconnecting. If the face doesn't show up, restart the watch.
5. On the watch: long-press UP → **Watch Face** → select **Sumbul Watch**.
6. Keep the phone paired with Garmin Connect running. On iOS, allow Background App Refresh for Garmin Connect.

Manual refresh: **hold the mascot** on the face to open Sumbul Refresh, then tap **REFRESH** (or press START). The relay fetches fresh numbers, the app returns to the face, and the footer reads `UPDATED NOW`. The button allows one press per 60 s (it shows `WAIT 42S` meanwhile), and the relay itself caps Claude calls at one per `USAGE_MAX_AGE`. Sumbul Refresh is also in the app list. Open it once after installing so the face can find it.

The face first shows `WAITING FOR DATA`. Data arrives within 15 minutes (the background interval). Then the footer reads `UPDATED xM AGO`: the age of the numbers when the watch last fetched them plus the time since. Errors appear in the footer as `! ...`.

Timing notes: Connect IQ runs background events roughly, not exactly. A 15-minute interval often fires after 15–20 minutes, and runs are delayed while the watch is connected by USB or the phone is unreachable. The watch's own interval is `REFRESH_MINUTES` in the repo-root `.env`, baked in by `watch/tools/build_sideload.sh` (default 15, minimum 5, which costs more battery). Rebuild and re-copy the `.prg` after changing it.

## 8. Operations

Run these in `relay/`:

| Task | Command |
|---|---|
| Update | `git pull && docker compose up -d --build` |
| Logs | `docker compose logs -f relay` |
| Restart | `docker compose restart relay` |
| Change PIN | edit `RELAY_PIN` in `.env`, then `docker compose up -d` (all admin sessions are invalidated) |
| Rotate watch key | admin page → **Rotate key**, update `RELAY_KEY` in the root `.env`, rebuild (step 6.3), reinstall (step 7) |
| Change poll interval | `POLL_MINUTES` in `relay/.env` (1–120), then `docker compose up -d`. This only affects the admin page and the cache; watch requests trigger a fresh fetch anyway (see `USAGE_MAX_AGE`). |
| Change watch refresh interval | `REFRESH_MINUTES` in the repo-root `.env` (min 5), then rebuild with `watch/tools/build_sideload.sh` and re-copy the `.prg` |
| Back up state | `docker run --rm -v <volume>:/d -v "$PWD":/b alpine cp /d/state.json /b/state.backup.json` (find `<volume>` with `docker volume ls`, usually `relay_relay-data`) |
| Disconnect Claude | admin page → **Disconnect Claude** (deletes the relay's tokens) |

## 9. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Watch: `! RELAY MUST USE HTTPS` | The relay URL is `http://`, or the certificate isn't trusted. Use the public HTTPS URL. |
| Watch: `! WRONG RELAY KEY` | Key rotated or mistyped. Fix `RELAY_KEY`, rebuild, reinstall. |
| Watch: `! LOG IN TO CLAUDE ON RELAY` | The relay has no Claude session. Do step 5. |
| Watch: `! RELAY HAS NO DATA YET` | The relay just logged in. Wait for its first poll, or click **Fetch now**. |
| Watch: `! PHONE NOT CONNECTED` | The watch isn't connected to the phone over Bluetooth. |
| Watch: `! FAILED: NET -xxx` | Connect IQ network error. Check the phone can open `/healthz` on the same network (DNS), Cloudflare bot protection, and the phone's connectivity. |
| Watch stuck on `WAITING FOR DATA` | No background run has succeeded yet. Wait 15 min with the phone connected. |
| Holding the mascot does nothing | Sumbul Refresh isn't installed, wasn't signed with the same developer key, or has never run: open it once from the app list. The face looks for it at start, so switch faces or restart afterwards. |
| Face not in the watch face list | Unplug, then restart the watch. Check `GARMIN/Apps/LOGS/CIQ_LOG.YML` for errors. Make sure the build targets your device id and the `.prg` sits directly in `GARMIN/Apps`. |
| OpenMTP doesn't see the watch | Set USB Mode to MTP on the watch, quit other USB apps (step 7.2), and replug. |
| Admin: `Login failed ... invalid_grant` | The code came from an older login link or was already used. Click **Start over** and use the new link. |
| Admin: "Too many attempts" | 5 wrong PINs from one IP lock that IP for 15 min, and 20 in total lock everyone. Wait, or restart the container. |
| Admin: `Usage request failed (HTTP 401/403)` | The Claude session was revoked. Disconnect Claude and log in again. If it persists, the undocumented endpoint changed: see `relay/app/claude.py`. |
| `claude setup-token` tokens | Don't work: they lack the `user:profile` scope the usage endpoint needs (HTTP 403). That's why the relay does its own login. |

## 10. Reference

### Relay HTTP API

| Route | Auth | Purpose |
|---|---|---|
| `GET /healthz` | none | Liveness: `{"status":"ok"}` |
| `GET /api/usage` | header `X-Relay-Key: <key>` (query params are rejected) | Usage snapshot for the watch |
| `GET /login`, `POST /login` | PIN | Admin login (sets an HttpOnly, SameSite=Lax session cookie) |
| `GET /` and the admin `POST`s | admin session | Claude login, settings, key rotation |

`/api/usage` response:

```json
{
  "ok": true,
  "updated": 1796114057,
  "session": {"pct": 30, "reset": 1796125199},
  "weekly":  {"pct": 16, "reset": 1796461199},
  "now": 1796114432
}
```

- `updated`, `reset` and `now` are Unix epoch seconds. `pct` is an integer from 0 to 100.
- `weekly_opus` and `weekly_sonnet` are included only when the plan has those caps.
- `"stale": true` is present when the latest poll failed and the data is the last good snapshot.
- If the cached snapshot is older than `USAGE_MAX_AGE`, the request waits for a fresh fetch (usually under 1 s). Concurrent requests share one fetch. After a failed attempt, the relay doesn't retry until `USAGE_MAX_AGE` has passed.
- When the relay isn't ready: `{"ok": false, "err": "login" | "pending"}`.

### Claude endpoints used by the relay

Overridable via env (`relay/app/claude.py`):

| Env | Default |
|---|---|
| `CLAUDE_OAUTH_CLIENT_ID` | Claude Code's public OAuth client id |
| `CLAUDE_OAUTH_AUTHORIZE_URL` | `https://claude.com/cai/oauth/authorize` |
| `CLAUDE_OAUTH_TOKEN_URL` | `https://platform.claude.com/v1/oauth/token` |
| `CLAUDE_OAUTH_REDIRECT_URI` | `https://platform.claude.com/oauth/code/callback` (shows a code to paste) |
| `CLAUDE_OAUTH_SCOPES` | `user:profile` |
| `CLAUDE_USAGE_URL` | `https://api.anthropic.com/api/oauth/usage` |

### Security model

- The admin page requires a PIN session. Limits: 5 failures per client IP and 20 global failures per 15 minutes, plus a 1 s delay on each failure. Changing the PIN invalidates all sessions.
- The watch API uses a separate random relay key, accepted only in a header so it doesn't land in proxy or CDN logs.
- Claude tokens live only in the relay's state file (mode 600, in a Docker volume). The relay never logs tokens.
- A sideload `.prg` contains the relay key. Treat it like a password.

### Watch face design

- Black and white only. Monospace bitmap fonts (JetBrains Mono, rasterized without anti-aliasing by `watch/tools/make_font.py`). Straight segmented bars. A pixel mascot in place of a title.
- Time and date use the same small font as every other label, so the usage bars stay the focal point.
- Hold to launch: `FaceDelegate.onPress` (touch devices, API 4.2+) checks the mascot area and calls `Complications.exitTo` on Sumbul Refresh's complication. Connect IQ apps can't share storage, so the refresh app publishes the snapshot as its complication value (`UsageLink`: `v1,<updated>,<s pct>,<s reset>,<w pct>,<w reset>`) and the face subscribes to it, keeping whichever snapshot is newer.
- AMOLED always-on mode (`requiresBurnInProtection`): only a few text lines, shifted every minute.
- All UI text is English.

### Adding a device

1. Install the device in SDK Manager.
2. Add `<iq:product id="DEVICE_ID"/>` to `watch/manifest.xml` and `watch/refresh/manifest.xml` (the refresh app needs API 4.2+; hold-to-launch needs a touchscreen). Device ids are the folder names under `~/Library/Application Support/Garmin/ConnectIQ/Devices/`.
3. Build with `watch/tools/build_sideload.sh DEVICE_ID`.

The layout scales with screen size, but it is tuned for 390×390 round screens. Check other shapes in the simulator.

### Regenerating fonts

```bash
uv run --with pillow python watch/tools/make_font.py JetBrainsMono-Bold.ttf 22 watch/common/resources/fonts/mono_s " %-./0123456789:?ABCDEFGHIJKLMNOPQRSTUVWXYZ[]_|>!"
uv run --with pillow python watch/tools/make_font.py JetBrainsMono-ExtraBold.ttf 44 watch/common/resources/fonts/mono_l " %0123456789-"
```

## License notes

- Fonts: JetBrains Mono, SIL Open Font License 1.1 (`watch/common/resources/fonts/JetBrainsMono-OFL.txt`).
- "Claude" is a trademark of Anthropic. This project is unofficial and not affiliated with Anthropic or Garmin. The pixel mascot is a fan-made drawing; replace it before publishing to the Connect IQ Store.
