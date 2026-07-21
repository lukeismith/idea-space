-- Durable push queue. The API handlers enqueue rows here inside the request;
-- the push worker drains them out-of-band and delivers to APNs. Persisting the
-- queue (rather than pushing inline) means a milestone or reaction survives a
-- process restart or a transient APNs outage, and the HTTP response never
-- blocks on Apple. Rows are deleted on success; retried with backoff on
-- failure; dropped after a few attempts. FK cascades keep the queue clean when
-- an account (target_user_id) or a share is deleted.
CREATE TABLE push_outbox (
	id              INTEGER PRIMARY KEY,
	target_user_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	share_id        TEXT REFERENCES shares(id) ON DELETE CASCADE,
	category        TEXT NOT NULL,
	alert           TEXT NOT NULL,
	custom          TEXT NOT NULL,
	attempts        INTEGER NOT NULL DEFAULT 0,
	next_attempt_at TEXT NOT NULL,
	created_at      TEXT NOT NULL
);
CREATE INDEX push_outbox_due ON push_outbox(next_attempt_at);
