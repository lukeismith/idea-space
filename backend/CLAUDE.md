# CLAUDE.md — backend (idea-space relay)

Go social relay for the buddy feature (flag-off in the app until deployed). Design principle: the server is a RELAY, not a datastore — private data never leaves the device; it holds only projections of projects a user explicitly shared, plus buddy links, sessions, device tokens. Deploy runbook (Hetzner/Caddy/Litestream/APNs, founder account prerequisites): `backend/README.md`.

## Commands

```
cd backend
go vet ./... && gofmt -l .        # must be clean
go test -race ./...               # the gate; single package: go test -race ./internal/api
GOOS=linux GOARCH=arm64 go build ./cmd/relay   # static cross-compile (CGo-free)
```

## Architecture

- `cmd/relay/main.go` — single binary: HTTP server + background push worker goroutine.
- `internal/api/` — handlers (~9 endpoints: SIWA auth, GDPR `DELETE /v1/me`, devices, share lifecycle, snapshot PUT/GET ≤64KB, reactions) + auth/rate-limit/access-log middleware. Session JWTs are stateless BUT the middleware re-checks user existence per request so GDPR deletion kills tokens immediately — keep that property.
- `internal/auth/` — Sign in with Apple verification against Apple JWKS. Tests use fixture keys; NEVER call Apple in tests.
- `internal/push/` — APNs over HTTP/2 with p8 JWT, behind a transport interface (stub in tests). Pushes are queued in a durable `push_outbox` table inside the request transaction; the worker delivers with retry/backoff (drops after 5 attempts). Never send pushes inline from handlers — the outbox is what survives restarts and APNs outages.
- `internal/store/` — SQLite via modernc.org/sqlite (keep it CGo-free; static cross-compilation depends on it). Migrations are embedded SQL in `store/migrations/`, applied in lexical order, tracked by `PRAGMA user_version` — new migration = new numbered file, never edit an applied one. Deletion relies on FK cascades; extend the schema with that in mind.
- `internal/snapshot/` — projection diffing; milestone-completion diffs enqueue buddy pushes. Canonical hashing must stay injection-proof (length-prefixed fields).
- `deploy/` — systemd units, Caddyfile, Litestream config; `.github/workflows/backend.yml` runs vet+test on backend paths.

Config is env-only (`RELAY_*`, `APNS_*`); no secrets in the repo, ever. The server also serves `/.well-known/apple-app-site-association` for buddy invite universal links.
