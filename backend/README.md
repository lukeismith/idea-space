# idea-space relay

The social-relay backend for idea-space's accountability-buddy feature (charter
§6, v2 plan §W1). A single Go binary: Sign in with Apple, buddy links, an
owner→buddy project *projection* (title + milestones + completion flags, **never
photos or notes**), canned reactions, and APNs pushes. Private data stays on the
device; only a project a user explicitly shares ever reaches this server.

Designed to run **dark**: deploy it, point the app's `BuddyConfig` at it later,
flip the client feature flag when the buddy client ships. Running cost ≈ $6/mo
(one Hetzner VPS + Cloudflare R2 free tier).

The wire contract the iOS client implements lives in `../docs/backend-api.md`.
That file is the source of truth for request/response shapes; this README is the
build-and-operate runbook.

---

## Architecture at a glance

```
iPhone ──HTTPS──▶ Caddy (:443, auto-TLS) ──▶ relay (127.0.0.1:8080)
                                                 │
                                                 ├─ SQLite (WAL)  /var/lib/idea-space/relay.db
                                                 │      └─ Litestream ──▶ Cloudflare R2 (continuous backup)
                                                 └─ push worker ──HTTP/2 + p8 JWT──▶ APNs
```

- **stdlib `net/http`**, no web framework. Routing via `http.ServeMux` patterns.
- **SQLite** through `modernc.org/sqlite` (pure Go, **no CGo**) — the whole thing
  cross-compiles to a static binary. Schema is applied from `embed.FS`
  migrations at boot (`internal/store/migrations/*.sql`, tracked in
  `PRAGMA user_version`).
- **Auth**: `POST /v1/auth/apple` verifies a Sign in with Apple identity token
  against Apple's JWKS (signature + `iss` + `aud` + expiry), then mints a
  30-day HS256 session JWT. No email, no password, nothing PII is stored — only
  Apple's opaque `sub`.
- **Push worker**: milestone-completion diffs and reactions are written to a
  durable `push_outbox` table inside the request, then delivered out-of-band by
  a background worker. A push survives a restart or a transient APNs outage, and
  the HTTP response never blocks on Apple. Retries with backoff, drops after 5
  attempts. Until APNs is configured the worker logs pushes instead of sending.
- **Rate limiting**: in-process per-user token bucket on every authenticated
  route (`RELAY_RATE_PER_MIN` / `RELAY_RATE_BURST`).
- **GDPR**: `DELETE /v1/me` erases the account; foreign-key cascades take
  devices, owned shares (and their invites/snapshots/reactions), authored
  reactions, and queued pushes with it. Shares the user only *joined* keep the
  owner's data but release the buddy slot. The stateless session token stops
  working immediately because the auth middleware re-checks that the account
  still exists on every request.
- **Structured logs** via `slog` (text handler to stderr → journald).

### Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| POST | `/v1/auth/apple` | — | Verify SIWA identity token, mint session JWT |
| DELETE | `/v1/me` | ✓ | GDPR account erase (cascades everything) |
| POST | `/v1/devices` | ✓ | Register/refresh an APNs device token |
| POST | `/v1/shares` | ✓ | Owner creates a buddy link (invite code + URL) |
| GET | `/v1/shares` | ✓ | List `owned` + `joined` shares |
| POST | `/v1/shares/accept` | ✓ | Buddy redeems an invite code |
| GET | `/v1/shares/{id}` | ✓ | Read a share + its latest snapshot |
| DELETE | `/v1/shares/{id}` | ✓ | Owner revokes / buddy leaves |
| PUT | `/v1/shares/{id}/snapshot` | ✓ | Owner uploads the project projection (≤64 KB) |
| POST | `/v1/shares/{id}/reactions` | ✓ | Buddy sends a canned congratulation |
| GET | `/healthz` | — | Liveness (pings the DB) |
| GET | `/.well-known/apple-app-site-association` | — | Universal-link association (team ID from config) |
| GET | `/invite/{code}` | — | Fallback web page when the app isn't installed |

Errors are `{"error": {"code", "message"}}` with codes `unauthorized` (401),
`not_found` (404), `forbidden` (403), `invalid_input` (400), `invite_expired`
(410), `invite_used` (409), `share_limit` (409), `rate_limited` (429).
Non-participants always get 404 (no existence leak); wrong-role participants 403.

---

## Local development

Requires Go (see `go.mod`; built with the toolchain in CI). No CGo, no system
libs.

```bash
cd backend
go test ./...            # full suite
go test -race ./...      # what CI runs
go vet ./...
gofmt -l .               # must print nothing

# Run it locally (APNs unset → pushes are logged, not sent):
RELAY_JWT_SECRET=$(openssl rand -hex 32) RELAY_DOMAIN=localhost go run ./cmd/relay
curl -s localhost:8080/healthz     # -> ok
```

CI: `.github/workflows/backend.yml` runs gofmt + `go vet` + build + `go test
-race` on any change under `backend/**`.

### Configuration (environment)

| Var | Default | Notes |
|---|---|---|
| `RELAY_ADDR` | `:8080` | Bind address. In production set `127.0.0.1:8080` (Caddy fronts it). |
| `RELAY_DB_PATH` | `relay.db` | SQLite file. Production: `/var/lib/idea-space/relay.db`. |
| `RELAY_JWT_SECRET` | — | **Required.** Session-signing secret; `openssl rand -hex 32`. |
| `RELAY_DOMAIN` | `localhost` | Apex domain; used to build invite URLs. |
| `RELAY_RATE_PER_MIN` | `120` | Sustained per-user request cap. |
| `RELAY_RATE_BURST` | `30` | Per-user burst allowance. |
| `APNS_KEY_P8_PATH` | — | Path to the APNs auth key. Unset ⇒ pushes are logged. |
| `APNS_KEY_ID` | — | 10-char key ID from Apple. |
| `APNS_TEAM_ID` | — | Apple Team ID. Also fills the AASA `appID`. |
| `APNS_TOPIC` | `com.lukesmith.ideaspace` | App bundle ID (the APNs topic). |

---

## Deploy dark in under an hour

Target: **one** Hetzner VPS in a US-East location (Ashburn) behind Caddy, with
Litestream streaming the DB to Cloudflare R2. CAX11 (arm64/Ampere, ~€3.79/mo)
is the cheapest fit; CX22 (amd64/Intel) works identically — just set
`DEPLOY_ARCH=amd64`.

All server-side files referenced below live in `backend/deploy/`. Deploys are
driven from your laptop by `deploy/deploy.sh` (it cross-compiles, rsyncs the
binary + unit files, and restarts services). **No secrets live in the repo.**

### 1. Provision the VPS (~10 min)

1. Hetzner Cloud console → new project → **Add Server**.
   - Location: **Ashburn (us-east)**.
   - Image: **Ubuntu 24.04**.
   - Type: **CAX11** (arm64) or **CX22** (amd64).
   - Add your SSH public key.
2. SSH in as root, patch, and create the service user + directories:
   ```bash
   apt update && apt -y upgrade
   adduser --system --home /var/lib/idea-space --shell /usr/sbin/nologin relay
   mkdir -p /var/lib/idea-space /etc/idea-space
   chown relay:relay /var/lib/idea-space
   chmod 700 /etc/idea-space
   ```
3. Firewall (Hetzner Cloud Firewall or ufw): allow inbound **22, 80, 443** only.
   The relay itself binds to loopback, so nothing else is exposed.

### 2. DNS (~5 min, do this early so TLS can issue)

Point two records at the VPS IPv4 (and AAAA at its IPv6 if you want it):

| Type | Name | Value |
|---|---|---|
| A | `<domain>` | VPS IP |
| A | `api.<domain>` | VPS IP |

`api.<domain>` is the client's API base URL. The apex `<domain>` serves only the
universal-link surface (AASA + `/invite/*`). Universal links require the AASA to
be reachable over HTTPS at the apex with a valid cert — which the next step
handles automatically.

### 3. Config files on the server (~10 min)

Create `/etc/idea-space/relay.env` (chmod 600, owner relay):

```ini
RELAY_ADDR=127.0.0.1:8080
RELAY_DB_PATH=/var/lib/idea-space/relay.db
RELAY_JWT_SECRET=<openssl rand -hex 32>
RELAY_DOMAIN=<domain>
# APNs — add when the .p8 is ready; until then the relay logs pushes.
# APNS_KEY_P8_PATH=/etc/idea-space/apns.p8
# APNS_KEY_ID=<key id>
# APNS_TEAM_ID=<team id>
# APNS_TOPIC=com.lukesmith.ideaspace
```

Create `/etc/idea-space/litestream.env` (chmod 600) with the R2 credentials
consumed by `deploy/litestream.yml`:

```ini
R2_BUCKET=idea-space-relay
R2_ENDPOINT=https://<account-id>.r2.cloudflarestorage.com
R2_ACCESS_KEY_ID=<r2 access key>
R2_SECRET_ACCESS_KEY=<r2 secret>
```

```bash
chmod 600 /etc/idea-space/*.env
chown relay:relay /etc/idea-space/relay.env
```

### 4. Install Caddy and Litestream (~10 min)

```bash
# Caddy (official apt repo)
apt install -y debian-keyring debian-archive-keyring apt-transport-https curl
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
  | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
  | tee /etc/apt/sources.list.d/caddy-stable.list
apt update && apt install -y caddy

# Litestream (deb from GitHub releases — pick the arch matching the VPS)
#   CAX11 -> arm64, CX22 -> amd64
curl -sL https://github.com/benbjohnson/litestream/releases/latest/download/litestream-linux-arm64.deb -o /tmp/ls.deb
apt install -y /tmp/ls.deb
```

Tell Caddy the domain (the `Caddyfile` reads `{$RELAY_DOMAIN}`):

```bash
systemctl edit caddy
# In the drop-in editor add:
#   [Service]
#   Environment=RELAY_DOMAIN=<domain>
```

### 5. First deploy from your laptop (~5 min)

```bash
cd backend
# arm64 CAX11 (default):
DEPLOY_HOST=root@<vps-ip> ./deploy/deploy.sh
# amd64 CX22:
DEPLOY_HOST=root@<vps-ip> DEPLOY_ARCH=amd64 ./deploy/deploy.sh
```

`deploy.sh` cross-compiles a static binary, rsyncs it to
`/usr/local/bin/relay`, drops `relay.service` + `litestream.service` into
`/etc/systemd/system/`, installs `litestream.yml` and the `Caddyfile`, then does
an atomic swap + restart and curls `/healthz`. Enable everything to start on
boot:

```bash
ssh root@<vps-ip> 'systemctl enable relay litestream caddy'
```

### 6. Verify (~5 min)

The repo ships a smoke checker that asserts every operational invariant in one
shot — health probe, build info, AASA served as JSON with the right applinks
shape, and the contract's 401 envelope on unauthenticated API calls:

```bash
go run ./cmd/relayctl -api https://api.<domain> -apex https://<domain>
```

Exit 0 means every check passed (WARN lines are tolerated); exit 1 lists what
failed. It needs no credentials and is safe against a live host. Manual
fallback if you'd rather eyeball it:

```bash
curl -s https://api.<domain>/healthz                                   # -> ok
curl -s https://<domain>/.well-known/apple-app-site-association | jq   # applinks JSON
```

The AASA `appID` reads `<TEAM_ID>.com.lukesmith.ideaspace`. It shows the
placeholder `TEAMID` until `APNS_TEAM_ID` is set in `relay.env` — set it (it's
the same Team ID you'll use for APNs) so universal links validate.

### 7. Monitoring

Point UptimeRobot (or any HTTP monitor) at `https://api.<domain>/healthz`,
5-minute interval, alert on non-200.

---

## APNs setup (Apple Developer, do when ready to send real pushes)

The relay talks to APNs directly with a **token-based (.p8) auth key** — one key
works for every app under the team, sandbox and production.

1. [developer.apple.com](https://developer.apple.com) → Certificates, IDs &
   Profiles → **Keys** → **+**.
2. Name it (e.g. "idea-space APNs"), tick **Apple Push Notifications service
   (APNs)**, Continue → Register.
3. **Download the `.p8` once** (Apple never lets you download it again). Note the
   **Key ID** (10 chars) shown on the key page, and your **Team ID** (top-right
   of the portal / Membership page).
4. Copy the key to the server and lock it down:
   ```bash
   scp AuthKey_XXXXXXXXXX.p8 root@<vps-ip>:/etc/idea-space/apns.p8
   ssh root@<vps-ip> 'chown relay:relay /etc/idea-space/apns.p8 && chmod 600 /etc/idea-space/apns.p8'
   ```
5. Fill the `APNS_*` lines in `/etc/idea-space/relay.env`
   (`APNS_TOPIC=com.lukesmith.ideaspace`) and `systemctl restart relay`.
   The log line `APNs configured` confirms it; otherwise it logs `APNs not
   configured; pushes will be logged` and keeps queuing safely.

Device tokens carry an `environment` (`sandbox` for debug/TestFlight-dev builds,
`production` for App Store / TestFlight); the worker routes each token to the
matching APNs host automatically.

---

## Sign in with Apple config

Native (in-app) Sign in with Apple issues an identity token whose **audience is
the app's bundle ID**. The relay is pinned to verify `aud ==
com.lukesmith.ideaspace` and `iss == https://appleid.apple.com` against Apple's
live JWKS. So the only setup is on the app's identifier:

1. Apple Developer → Identifiers → your App ID (`com.lukesmith.ideaspace`) →
   enable the **Sign in with Apple** capability.
2. In Xcode, add the *Sign in with Apple* entitlement to the app target.

No Services ID, no return URLs, and no private key are needed for the native
flow — the relay never calls Apple's token endpoint, it only verifies the
identity token's signature and claims. (If the bundle ID ever changes, update
the audience in `cmd/relay/main.go` and the `APNS_TOPIC`.)

---

## Litestream restore drill

**Know this before you need it.** Litestream continuously ships the WAL to R2.
Two things to verify periodically:

Non-destructive drill (safe to run anytime — restores to a temp path):

```bash
litestream restore -config /etc/idea-space/litestream.yml \
  -o /tmp/relay-restore-test.db /var/lib/idea-space/relay.db
sqlite3 /tmp/relay-restore-test.db 'PRAGMA integrity_check; SELECT count(*) FROM users;'
rm -f /tmp/relay-restore-test.db
```

Real recovery (disk lost / DB corrupt): restore *over* a clean path, then start.

```bash
systemctl stop relay litestream
mv /var/lib/idea-space/relay.db{,.corrupt} 2>/dev/null || true
rm -f /var/lib/idea-space/relay.db-wal /var/lib/idea-space/relay.db-shm
litestream restore -config /etc/idea-space/litestream.yml /var/lib/idea-space/relay.db
chown relay:relay /var/lib/idea-space/relay.db
systemctl start litestream relay
curl -s https://api.<domain>/healthz
```

Litestream refuses to overwrite an existing file, so the `mv`/`rm` above is
required. On a brand-new server with an empty R2 bucket there is nothing to
restore — the relay just creates a fresh DB and Litestream begins replicating it
on first write.

---

## Day-to-day operations

- **Logs**: `journalctl -u relay -f` (structured slog lines: one per request
  plus push/worker events). Caddy: `journalctl -u caddy -f`. Litestream:
  `journalctl -u litestream -f`.
- **Upgrade / redeploy**: re-run `deploy/deploy.sh`. Schema migrations apply
  automatically at boot (idempotent via `user_version`); they only ever add,
  never rewrite.
- **Rotate the session secret**: change `RELAY_JWT_SECRET` and restart — this
  invalidates every existing session (all users re-sign-in silently on next
  launch). Do it if the secret is ever exposed.
- **GDPR erase**: the app calls `DELETE /v1/me`; nothing manual is needed.
- **Backups**: Litestream *is* the backup. No cron, no snapshots to babysit;
  just keep the R2 credentials valid.

---

## Open items — need Luke's accounts (nothing here can be done without them)

1. **Domain** — register/choose `<domain>`; create the `A`/`AAAA` records for
   `<domain>` and `api.<domain>`. Blocks TLS and the client base URL.
2. **Hetzner Cloud account** — create the CAX11/CX22 in Ashburn; grab its IP.
   Blocks every server step.
3. **Cloudflare R2** — create an account, a bucket (`idea-space-relay`), and an
   API token scoped to it; fill `litestream.env`. Blocks off-box backups (the
   relay still runs without it, just unreplicated).
4. **Apple Developer Program** — (a) enable *Sign in with Apple* on the
   `com.lukesmith.ideaspace` App ID (needed before any real sign-in works);
   (b) create the APNs `.p8` key and note Key ID + Team ID (needed before real
   pushes send — the relay queues and logs them safely until then). Also set
   `APNS_TEAM_ID` so the AASA `appID` is correct.
5. **UptimeRobot** (optional) — free account; monitor `/healthz`.

Until 1–2 exist the server can't come up; until 4 exists sign-in and pushes are
inert but the binary runs and stays green. Everything else (the binary, units,
Caddy, Litestream config, CI) is committed and ready. **No deploys have been run
and no credentials exist in this repo.**
