# idea-space relay API — v1 contract

Contract between `backend/` (Go relay) and the iOS buddy client (`Services/Social`).
Owned by the tech lead; both sides implement THIS document. Changes go here first.

## Conventions

- Base URL: configurable (`https://api.<domain>`); the client reads it from `BuddyConfig`.
- Auth: `Authorization: Bearer <sessionToken>` (server-minted JWT, HS256, 30-day expiry) on every route except `POST /v1/auth/apple` and the AASA file.
- Bodies: JSON. Errors: HTTP status + `{"error": {"code": "<machine_code>", "message": "<human>"}}`.
  Codes: `unauthorized` (401), `not_found` (404), `forbidden` (403), `invalid_input` (400),
  `invite_expired` (410), `invite_used` (409), `share_limit` (409), `rate_limited` (429).
  Non-participants always get 404 (no existence leak); wrong-role participants get 403.
- IDs: UUID strings (client-generated for projects/milestones/steps; server-generated for users/shares).
- Timestamps: RFC 3339 UTC.

## Auth & devices

`POST /v1/auth/apple`
Body: `{"identityToken": "<SIWA JWT>"}` — server verifies signature against Apple JWKS,
`aud == com.lukesmith.ideaspace`, `iss == https://appleid.apple.com`, unexpired. The token's
`sub` is the stable user key. No email is requested or stored.
→ `200 {"sessionToken": "...", "userID": "<uuid>"}`

`POST /v1/devices`
Body: `{"apnsToken": "<hex>", "environment": "sandbox"|"production"}`
→ `204`. Idempotent upsert per (user, token).

## Shares (buddy links)

`POST /v1/shares` — owner creates a share for one project.
Body: `{"projectID": "<uuid>", "title": "<string ≤200>"}`
→ `201 {"shareID": "...", "inviteCode": "<8 chars>", "inviteURL": "https://<domain>/invite/<code>"}`
Invite codes: single-use, expire after 7 days. Max 10 active shares per owner (`share_limit`).

`POST /v1/shares/accept`
Body: `{"inviteCode": "..."}` → `200 {share object}`. Errors: `invite_expired`, `invite_used`,
`invalid_input` (self-accept is `invalid_input`). Codes are 8 chars from an unambiguous
A–Z/2–9 alphabet; acceptance is case-insensitive. "Active share" (for the limit of 10) =
buddy joined OR invite still unused and unexpired.

`GET /v1/shares` → `200 {"owned": [share], "joined": [share]}`
share object: `{"shareID", "projectID", "title", "role": "owner"|"buddy", "createdAt", "buddyJoined": bool}`

`GET /v1/shares/:id` → `200 {"share": {...}, "snapshot": {...} | null}`

`DELETE /v1/shares/:id` — owner revokes, or buddy leaves. → `204`. Removes the share row and
cascades snapshot + reactions in both cases (invites are single-use, so "leave" and "revoke"
converge on the same cleanup).

## Snapshots (owner → buddy projection)

`PUT /v1/shares/:id/snapshot` — owner only; full replacement.
Body (the projection — never photos, notes, or materials):

```json
{
  "projectID": "<uuid>",
  "title": "Build raised garden beds",
  "updatedAt": "2026-07-12T22:00:00Z",
  "milestones": [
    {"id": "<uuid>", "title": "", "steps": [
      {"id": "<uuid>", "title": "Cut the boards", "isComplete": true, "completedAt": "..."}
    ]}
  ]
}
```

A single milestone with empty title = flat checklist (same convention as the app).
Limits: ≤5 milestones, ≤15 steps each, title ≤200 chars, body ≤64 KB.
→ `204`. Server diffs against the previous snapshot: any milestone whose steps just became
all-complete, and any newly `isComplete` step count, feed the push to the buddy.
Diff semantics (pinned): the FIRST snapshot of a share never notifies; a milestone that newly
arrives already-complete does; zero-step milestones never count; the flat-checklist milestone's
completion alert reads "…: checklist completed".

## Reactions

`POST /v1/shares/:id/reactions` — buddy only.
Body: `{"kind": "congrats", "milestoneID": "<uuid>" | null}`
→ `201`. Fires a push to the owner. Rate limit: 20/day per share (`rate_limited`).

## Pushes (server → APNs, direct HTTP/2 + p8 JWT)

- To buddy on snapshot diff: category `BUDDY_MILESTONE`, alert built from tone-neutral copy
  ("<Owner's project title>: milestone \"<title>\" completed"), payload
  `{"shareID", "kind": "milestone", "milestoneID"}`.
- To owner on reaction: category `BUDDY_REACTION`, payload `{"shareID", "kind": "congrats"}`.
- APNs credentials via env: `APNS_KEY_P8_PATH`, `APNS_KEY_ID`, `APNS_TEAM_ID`,
  `APNS_TOPIC=com.lukesmith.ideaspace`. When unset (dev/test), the push worker logs instead.

## Static

`GET /.well-known/apple-app-site-association` — served JSON (no redirect, `application/json`)
for universal links: `applinks` for `/invite/*`.

## Server env

`RELAY_ADDR` (default `:8080`), `RELAY_DB_PATH`, `RELAY_JWT_SECRET`, `RELAY_DOMAIN`,
APNs vars above. SQLite WAL mode; Litestream handles replication out-of-process.
