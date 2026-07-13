CREATE TABLE users (
	id         TEXT PRIMARY KEY,
	apple_sub  TEXT NOT NULL UNIQUE,
	created_at TEXT NOT NULL
);
CREATE TABLE devices (
	user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	apns_token  TEXT NOT NULL,
	environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production')),
	updated_at  TEXT NOT NULL,
	PRIMARY KEY (user_id, apns_token)
);
CREATE TABLE shares (
	id         TEXT PRIMARY KEY,
	owner_id   TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	buddy_id   TEXT REFERENCES users(id) ON DELETE SET NULL,
	project_id TEXT NOT NULL,
	title      TEXT NOT NULL,
	created_at TEXT NOT NULL
);
CREATE INDEX shares_owner ON shares(owner_id);
CREATE INDEX shares_buddy ON shares(buddy_id);
CREATE TABLE invites (
	code       TEXT PRIMARY KEY,
	share_id   TEXT NOT NULL UNIQUE REFERENCES shares(id) ON DELETE CASCADE,
	created_at TEXT NOT NULL,
	expires_at TEXT NOT NULL,
	used_at    TEXT
);
CREATE TABLE snapshots (
	share_id   TEXT PRIMARY KEY REFERENCES shares(id) ON DELETE CASCADE,
	body       TEXT NOT NULL,
	updated_at TEXT NOT NULL
);
CREATE TABLE reactions (
	id           INTEGER PRIMARY KEY,
	share_id     TEXT NOT NULL REFERENCES shares(id) ON DELETE CASCADE,
	user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	kind         TEXT NOT NULL,
	milestone_id TEXT,
	created_at   TEXT NOT NULL
);
CREATE INDEX reactions_share_time ON reactions(share_id, created_at);
