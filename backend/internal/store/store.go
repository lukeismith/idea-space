package store

import (
	"crypto/rand"
	"database/sql"
	"errors"
	"fmt"
	"time"

	_ "modernc.org/sqlite"
)

var (
	ErrNotFound      = errors.New("store: not found")
	ErrInviteUsed    = errors.New("store: invite already used")
	ErrInviteExpired = errors.New("store: invite expired")
	ErrSelfAccept    = errors.New("store: cannot accept own invite")
	ErrCodeTaken     = errors.New("store: invite code taken")
)

var migrations = []string{`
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
`}

type Store struct {
	db *sql.DB
}

func Open(path string) (*Store, error) {
	dsn := "file:" + path +
		"?_txlock=immediate" +
		"&_pragma=journal_mode(WAL)" +
		"&_pragma=busy_timeout(5000)" +
		"&_pragma=foreign_keys(ON)" +
		"&_pragma=synchronous(NORMAL)"
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	if err := migrate(db); err != nil {
		db.Close()
		return nil, err
	}
	return &Store{db: db}, nil
}

func migrate(db *sql.DB) error {
	var version int
	if err := db.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		return fmt.Errorf("store: read schema version: %w", err)
	}
	for i := version; i < len(migrations); i++ {
		tx, err := db.Begin()
		if err != nil {
			return err
		}
		if _, err := tx.Exec(migrations[i]); err != nil {
			tx.Rollback()
			return fmt.Errorf("store: migration %d: %w", i+1, err)
		}
		if _, err := tx.Exec(fmt.Sprintf("PRAGMA user_version = %d", i+1)); err != nil {
			tx.Rollback()
			return fmt.Errorf("store: migration %d: %w", i+1, err)
		}
		if err := tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

func (s *Store) Close() error { return s.db.Close() }

func (s *Store) Ping() error {
	var one int
	return s.db.QueryRow("SELECT 1").Scan(&one)
}

// DB exposes the underlying handle for test fixtures.
func (s *Store) DB() *sql.DB { return s.db }

func NewUUID() string {
	var b [16]byte
	rand.Read(b[:])
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[0:4], b[4:6], b[6:8], b[8:10], b[10:16])
}

func fmtTime(t time.Time) string {
	return t.UTC().Truncate(time.Second).Format(time.RFC3339)
}

func parseTime(s string) time.Time {
	t, _ := time.Parse(time.RFC3339, s)
	return t
}

type User struct {
	ID        string
	AppleSub  string
	CreatedAt time.Time
}

func (s *Store) UpsertUserByAppleSub(sub string, now time.Time) (User, error) {
	if _, err := s.db.Exec(
		`INSERT INTO users (id, apple_sub, created_at) VALUES (?, ?, ?)
		 ON CONFLICT(apple_sub) DO NOTHING`,
		NewUUID(), sub, fmtTime(now),
	); err != nil {
		return User{}, err
	}
	var u User
	var created string
	err := s.db.QueryRow(
		`SELECT id, apple_sub, created_at FROM users WHERE apple_sub = ?`, sub,
	).Scan(&u.ID, &u.AppleSub, &created)
	if err != nil {
		return User{}, err
	}
	u.CreatedAt = parseTime(created)
	return u, nil
}

type Device struct {
	Token       string
	Environment string
}

func (s *Store) UpsertDevice(userID, token, environment string, now time.Time) error {
	_, err := s.db.Exec(
		`INSERT INTO devices (user_id, apns_token, environment, updated_at) VALUES (?, ?, ?, ?)
		 ON CONFLICT(user_id, apns_token) DO UPDATE SET
		   environment = excluded.environment, updated_at = excluded.updated_at`,
		userID, token, environment, fmtTime(now),
	)
	return err
}

func (s *Store) DevicesForUser(userID string) ([]Device, error) {
	rows, err := s.db.Query(
		`SELECT apns_token, environment FROM devices WHERE user_id = ?`, userID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var devices []Device
	for rows.Next() {
		var d Device
		if err := rows.Scan(&d.Token, &d.Environment); err != nil {
			return nil, err
		}
		devices = append(devices, d)
	}
	return devices, rows.Err()
}

type Share struct {
	ID        string
	OwnerID   string
	BuddyID   string // empty until a buddy joins
	ProjectID string
	Title     string
	CreatedAt time.Time
}

func scanShare(row interface{ Scan(...any) error }) (Share, error) {
	var sh Share
	var buddy sql.NullString
	var created string
	if err := row.Scan(&sh.ID, &sh.OwnerID, &buddy, &sh.ProjectID, &sh.Title, &created); err != nil {
		return Share{}, err
	}
	sh.BuddyID = buddy.String
	sh.CreatedAt = parseTime(created)
	return sh, nil
}

const shareColumns = "id, owner_id, buddy_id, project_id, title, created_at"

// CountActiveShares counts shares that still occupy a slot: a buddy joined,
// or the invite is unused and unexpired. Expired unaccepted invites free up.
func (s *Store) CountActiveShares(ownerID string, now time.Time) (int, error) {
	var n int
	err := s.db.QueryRow(
		`SELECT COUNT(*) FROM shares s JOIN invites i ON i.share_id = s.id
		 WHERE s.owner_id = ?
		   AND (s.buddy_id IS NOT NULL OR (i.used_at IS NULL AND i.expires_at > ?))`,
		ownerID, fmtTime(now),
	).Scan(&n)
	return n, err
}

func (s *Store) CreateShare(ownerID, projectID, title, code string, now, expiresAt time.Time) (Share, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return Share{}, err
	}
	defer tx.Rollback()
	var exists int
	err = tx.QueryRow(`SELECT COUNT(*) FROM invites WHERE code = ?`, code).Scan(&exists)
	if err != nil {
		return Share{}, err
	}
	if exists > 0 {
		return Share{}, ErrCodeTaken
	}
	sh := Share{
		ID:        NewUUID(),
		OwnerID:   ownerID,
		ProjectID: projectID,
		Title:     title,
		CreatedAt: now.UTC().Truncate(time.Second),
	}
	if _, err := tx.Exec(
		`INSERT INTO shares (id, owner_id, project_id, title, created_at) VALUES (?, ?, ?, ?, ?)`,
		sh.ID, sh.OwnerID, sh.ProjectID, sh.Title, fmtTime(now),
	); err != nil {
		return Share{}, err
	}
	if _, err := tx.Exec(
		`INSERT INTO invites (code, share_id, created_at, expires_at) VALUES (?, ?, ?, ?)`,
		code, sh.ID, fmtTime(now), fmtTime(expiresAt),
	); err != nil {
		return Share{}, err
	}
	return sh, tx.Commit()
}

func (s *Store) ShareByID(id string) (Share, error) {
	sh, err := scanShare(s.db.QueryRow(
		`SELECT `+shareColumns+` FROM shares WHERE id = ?`, id,
	))
	if errors.Is(err, sql.ErrNoRows) {
		return Share{}, ErrNotFound
	}
	return sh, err
}

func (s *Store) SharesForUser(userID string) (owned, joined []Share, err error) {
	collect := func(query string) ([]Share, error) {
		rows, err := s.db.Query(query, userID)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		var shares []Share
		for rows.Next() {
			sh, err := scanShare(rows)
			if err != nil {
				return nil, err
			}
			shares = append(shares, sh)
		}
		return shares, rows.Err()
	}
	owned, err = collect(`SELECT ` + shareColumns + ` FROM shares WHERE owner_id = ? ORDER BY created_at DESC, id`)
	if err != nil {
		return nil, nil, err
	}
	joined, err = collect(`SELECT ` + shareColumns + ` FROM shares WHERE buddy_id = ? ORDER BY created_at DESC, id`)
	if err != nil {
		return nil, nil, err
	}
	return owned, joined, nil
}

func (s *Store) AcceptInvite(code, userID string, now time.Time) (Share, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return Share{}, err
	}
	defer tx.Rollback()
	var shareID, expiresAt string
	var usedAt sql.NullString
	err = tx.QueryRow(
		`SELECT share_id, expires_at, used_at FROM invites WHERE code = ?`, code,
	).Scan(&shareID, &expiresAt, &usedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return Share{}, ErrNotFound
	}
	if err != nil {
		return Share{}, err
	}
	sh, err := scanShare(tx.QueryRow(
		`SELECT `+shareColumns+` FROM shares WHERE id = ?`, shareID,
	))
	if err != nil {
		return Share{}, err
	}
	if usedAt.Valid || sh.BuddyID != "" {
		return Share{}, ErrInviteUsed
	}
	if !parseTime(expiresAt).After(now) {
		return Share{}, ErrInviteExpired
	}
	if sh.OwnerID == userID {
		return Share{}, ErrSelfAccept
	}
	if _, err := tx.Exec(`UPDATE invites SET used_at = ? WHERE code = ?`, fmtTime(now), code); err != nil {
		return Share{}, err
	}
	if _, err := tx.Exec(`UPDATE shares SET buddy_id = ? WHERE id = ?`, userID, shareID); err != nil {
		return Share{}, err
	}
	sh.BuddyID = userID
	return sh, tx.Commit()
}

// DeleteShare removes the share row; invites, snapshots, and reactions go
// with it via ON DELETE CASCADE.
func (s *Store) DeleteShare(id string) error {
	_, err := s.db.Exec(`DELETE FROM shares WHERE id = ?`, id)
	return err
}

func (s *Store) Snapshot(shareID string) ([]byte, time.Time, error) {
	var body string
	var updated string
	err := s.db.QueryRow(
		`SELECT body, updated_at FROM snapshots WHERE share_id = ?`, shareID,
	).Scan(&body, &updated)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, time.Time{}, ErrNotFound
	}
	if err != nil {
		return nil, time.Time{}, err
	}
	return []byte(body), parseTime(updated), nil
}

func (s *Store) PutSnapshot(shareID string, body []byte, now time.Time) error {
	_, err := s.db.Exec(
		`INSERT INTO snapshots (share_id, body, updated_at) VALUES (?, ?, ?)
		 ON CONFLICT(share_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at`,
		shareID, string(body), fmtTime(now),
	)
	return err
}

func (s *Store) CountReactionsSince(shareID string, since time.Time) (int, error) {
	var n int
	err := s.db.QueryRow(
		`SELECT COUNT(*) FROM reactions WHERE share_id = ? AND created_at > ?`,
		shareID, fmtTime(since),
	).Scan(&n)
	return n, err
}

func (s *Store) InsertReaction(shareID, userID, kind, milestoneID string, now time.Time) error {
	var ms any
	if milestoneID != "" {
		ms = milestoneID
	}
	_, err := s.db.Exec(
		`INSERT INTO reactions (share_id, user_id, kind, milestone_id, created_at) VALUES (?, ?, ?, ?, ?)`,
		shareID, userID, kind, ms, fmtTime(now),
	)
	return err
}
