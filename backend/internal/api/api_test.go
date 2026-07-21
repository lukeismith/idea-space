package api

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/lukeismith/idea-space/backend/internal/auth"
	"github.com/lukeismith/idea-space/backend/internal/push"
	"github.com/lukeismith/idea-space/backend/internal/ratelimit"
	"github.com/lukeismith/idea-space/backend/internal/store"
)

const testDomain = "ideaspace.example"

type stubApple struct {
	subs map[string]string
}

func (s *stubApple) Verify(_ context.Context, token string) (string, error) {
	if sub, ok := s.subs[token]; ok {
		return sub, nil
	}
	return "", errors.New("stub: unknown identity token")
}

type recordedPush struct {
	devices []push.Device
	note    push.Notification
}

type fakePusher struct {
	mu     sync.Mutex
	pushes []recordedPush
}

func (f *fakePusher) Push(_ context.Context, devices []push.Device, n push.Notification) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.pushes = append(f.pushes, recordedPush{devices: devices, note: n})
	return nil
}

func (f *fakePusher) all() []recordedPush {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]recordedPush(nil), f.pushes...)
}

func (f *fakePusher) reset() {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.pushes = nil
}

type env struct {
	t      *testing.T
	ts     *httptest.Server
	store  *store.Store
	pusher *fakePusher
	worker *push.Worker
	apple  *stubApple
}

func newEnv(t *testing.T, opts ...func(*Options)) *env {
	t.Helper()
	st, err := store.Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	t.Cleanup(func() { st.Close() })
	pusher := &fakePusher{}
	apple := &stubApple{subs: map[string]string{}}
	o := Options{
		Store:    st,
		Sessions: auth.NewSessionSigner([]byte("test-secret"), 30*24*time.Hour),
		Apple:    apple,
		Domain:   testDomain,
		TeamID:   "TEAMX",
		Logger:   slog.New(slog.DiscardHandler),
	}
	for _, opt := range opts {
		opt(&o)
	}
	server := New(o)
	ts := httptest.NewServer(server.Handler())
	t.Cleanup(ts.Close)
	// The worker shares the store, so draining it delivers whatever the
	// handlers queued to the fake pusher.
	worker := push.NewWorker(st, pusher, time.Minute, slog.New(slog.DiscardHandler))
	return &env{t: t, ts: ts, store: st, pusher: pusher, worker: worker, apple: apple}
}

// drainPushes runs the push worker once, delivering every queued notification
// to the fake pusher. Handlers enqueue asynchronously, so tests that assert on
// pushes call this first.
func (e *env) drainPushes() {
	e.t.Helper()
	if _, err := e.worker.ProcessDue(context.Background(), time.Now()); err != nil {
		e.t.Fatalf("drain pushes: %v", err)
	}
}

func (e *env) do(method, path, token string, body any) *http.Response {
	e.t.Helper()
	var reader io.Reader
	switch b := body.(type) {
	case nil:
	case []byte:
		reader = bytes.NewReader(b)
	default:
		data, err := json.Marshal(body)
		if err != nil {
			e.t.Fatalf("marshal body: %v", err)
		}
		reader = bytes.NewReader(data)
	}
	req, err := http.NewRequest(method, e.ts.URL+path, reader)
	if err != nil {
		e.t.Fatalf("new request: %v", err)
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := e.ts.Client().Do(req)
	if err != nil {
		e.t.Fatalf("%s %s: %v", method, path, err)
	}
	e.t.Cleanup(func() { resp.Body.Close() })
	return resp
}

func decodeInto[T any](t *testing.T, resp *http.Response) T {
	t.Helper()
	var v T
	if err := json.NewDecoder(resp.Body).Decode(&v); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	return v
}

func wantStatus(t *testing.T, resp *http.Response, want int) {
	t.Helper()
	if resp.StatusCode != want {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		t.Fatalf("status = %d, want %d; body: %s", resp.StatusCode, want, body)
	}
}

func wantErrorCode(t *testing.T, resp *http.Response, status int, code string) {
	t.Helper()
	wantStatus(t, resp, status)
	if ct := resp.Header.Get("Content-Type"); ct != "application/json" {
		t.Fatalf("error Content-Type = %q, want application/json", ct)
	}
	envelope := decodeInto[struct {
		Error struct {
			Code    string `json:"code"`
			Message string `json:"message"`
		} `json:"error"`
	}](t, resp)
	if envelope.Error.Code != code {
		t.Fatalf("error code = %q, want %q", envelope.Error.Code, code)
	}
	if envelope.Error.Message == "" {
		t.Fatal("error message is empty")
	}
}

// signup runs the SIWA endpoint against the stub verifier and returns a live
// session token plus the server-assigned userID.
func (e *env) signup(name string) (token, userID string) {
	e.t.Helper()
	identityToken := "identity-" + name
	e.apple.subs[identityToken] = "apple-sub-" + name
	resp := e.do("POST", "/v1/auth/apple", "", map[string]string{"identityToken": identityToken})
	wantStatus(e.t, resp, http.StatusOK)
	out := decodeInto[struct {
		SessionToken string `json:"sessionToken"`
		UserID       string `json:"userID"`
	}](e.t, resp)
	if out.SessionToken == "" || out.UserID == "" {
		e.t.Fatal("auth response missing sessionToken or userID")
	}
	return out.SessionToken, out.UserID
}

func (e *env) registerDevice(token, apnsToken string) {
	e.t.Helper()
	resp := e.do("POST", "/v1/devices", token, map[string]string{
		"apnsToken":   apnsToken,
		"environment": "sandbox",
	})
	wantStatus(e.t, resp, http.StatusNoContent)
}

type createdShare struct {
	ShareID    string `json:"shareID"`
	InviteCode string `json:"inviteCode"`
	InviteURL  string `json:"inviteURL"`
}

func (e *env) createShare(token, projectID, title string) createdShare {
	e.t.Helper()
	resp := e.do("POST", "/v1/shares", token, map[string]string{"projectID": projectID, "title": title})
	wantStatus(e.t, resp, http.StatusCreated)
	return decodeInto[createdShare](e.t, resp)
}

func step(id, title string, complete bool) map[string]any {
	s := map[string]any{"id": id, "title": title, "isComplete": complete}
	if complete {
		s["completedAt"] = "2026-07-12T21:00:00Z"
	}
	return s
}

func snapshotBody(projectID string, milestones ...map[string]any) map[string]any {
	if milestones == nil {
		milestones = []map[string]any{}
	}
	return map[string]any{
		"projectID":  projectID,
		"title":      "Build raised garden beds",
		"updatedAt":  "2026-07-12T22:00:00Z",
		"milestones": milestones,
	}
}

func TestFullShareLifecycle(t *testing.T) {
	e := newEnv(t)
	aliceToken, _ := e.signup("alice")
	bobToken, _ := e.signup("bob")
	e.registerDevice(aliceToken, "a1cef00d")
	e.registerDevice(bobToken, "b0bfeed1")

	projectID := store.NewUUID()
	created := e.createShare(aliceToken, projectID, "Build raised garden beds")
	if len(created.InviteCode) != 8 {
		t.Fatalf("invite code %q, want 8 chars", created.InviteCode)
	}
	if want := fmt.Sprintf("https://%s/invite/%s", testDomain, created.InviteCode); created.InviteURL != want {
		t.Fatalf("inviteURL = %q, want %q", created.InviteURL, want)
	}

	// Accept.
	resp := e.do("POST", "/v1/shares/accept", bobToken, map[string]string{"inviteCode": created.InviteCode})
	wantStatus(t, resp, http.StatusOK)
	accepted := decodeInto[map[string]any](t, resp)
	if accepted["shareID"] != created.ShareID || accepted["role"] != "buddy" || accepted["buddyJoined"] != true {
		t.Fatalf("accept response = %v", accepted)
	}

	// Listing: owner sees owned, buddy sees joined.
	resp = e.do("GET", "/v1/shares", aliceToken, nil)
	wantStatus(t, resp, http.StatusOK)
	aliceList := decodeInto[struct{ Owned, Joined []map[string]any }](t, resp)
	if len(aliceList.Owned) != 1 || len(aliceList.Joined) != 0 || aliceList.Owned[0]["role"] != "owner" {
		t.Fatalf("alice list = %+v", aliceList)
	}
	resp = e.do("GET", "/v1/shares", bobToken, nil)
	wantStatus(t, resp, http.StatusOK)
	bobList := decodeInto[struct{ Owned, Joined []map[string]any }](t, resp)
	if len(bobList.Owned) != 0 || len(bobList.Joined) != 1 {
		t.Fatalf("bob list = %+v", bobList)
	}

	// First snapshot: one milestone, partially complete. Never notifies.
	m1 := store.NewUUID()
	base := snapshotBody(projectID, map[string]any{
		"id": m1, "title": "Frame", "steps": []map[string]any{
			step("s1", "Cut the boards", true),
			step("s2", "Screw the frame", false),
		},
	})
	resp = e.do("PUT", "/v1/shares/"+created.ShareID+"/snapshot", aliceToken, base)
	wantStatus(t, resp, http.StatusNoContent)
	e.drainPushes()
	if got := e.pusher.all(); len(got) != 0 {
		t.Fatalf("first snapshot pushed %d notifications, want 0", len(got))
	}

	// Second snapshot completes the milestone: exactly one BUDDY_MILESTONE
	// push to the buddy's device.
	done := snapshotBody(projectID, map[string]any{
		"id": m1, "title": "Frame", "steps": []map[string]any{
			step("s1", "Cut the boards", true),
			step("s2", "Screw the frame", true),
		},
	})
	resp = e.do("PUT", "/v1/shares/"+created.ShareID+"/snapshot", aliceToken, done)
	wantStatus(t, resp, http.StatusNoContent)
	e.drainPushes()
	pushes := e.pusher.all()
	if len(pushes) != 1 {
		t.Fatalf("got %d pushes, want 1", len(pushes))
	}
	p := pushes[0]
	if p.note.Category != "BUDDY_MILESTONE" {
		t.Fatalf("category = %q", p.note.Category)
	}
	if len(p.devices) != 1 || p.devices[0].Token != "b0bfeed1" {
		t.Fatalf("push devices = %v, want bob's", p.devices)
	}
	wantCustom := map[string]string{"shareID": created.ShareID, "kind": "milestone", "milestoneID": m1}
	for k, v := range wantCustom {
		if p.note.Custom[k] != v {
			t.Fatalf("payload[%s] = %q, want %q", k, p.note.Custom[k], v)
		}
	}
	if !strings.Contains(p.note.Alert, `milestone "Frame" completed`) || !strings.Contains(p.note.Alert, "Build raised garden beds") {
		t.Fatalf("alert = %q", p.note.Alert)
	}

	// Idempotent re-upload of the same snapshot must not re-notify.
	e.pusher.reset()
	resp = e.do("PUT", "/v1/shares/"+created.ShareID+"/snapshot", aliceToken, done)
	wantStatus(t, resp, http.StatusNoContent)
	e.drainPushes()
	if got := e.pusher.all(); len(got) != 0 {
		t.Fatalf("unchanged snapshot pushed %d notifications, want 0", len(got))
	}

	// Buddy reads share + snapshot.
	resp = e.do("GET", "/v1/shares/"+created.ShareID, bobToken, nil)
	wantStatus(t, resp, http.StatusOK)
	detail := decodeInto[struct {
		Share    map[string]any `json:"share"`
		Snapshot map[string]any `json:"snapshot"`
	}](t, resp)
	if detail.Share["role"] != "buddy" || detail.Snapshot == nil || detail.Snapshot["title"] != "Build raised garden beds" {
		t.Fatalf("share detail = %+v", detail)
	}

	// Reaction: buddy -> owner push.
	e.pusher.reset()
	resp = e.do("POST", "/v1/shares/"+created.ShareID+"/reactions", bobToken, map[string]any{
		"kind": "congrats", "milestoneID": m1,
	})
	wantStatus(t, resp, http.StatusCreated)
	e.drainPushes()
	pushes = e.pusher.all()
	if len(pushes) != 1 {
		t.Fatalf("got %d pushes, want 1", len(pushes))
	}
	p = pushes[0]
	if p.note.Category != "BUDDY_REACTION" {
		t.Fatalf("category = %q", p.note.Category)
	}
	if len(p.devices) != 1 || p.devices[0].Token != "a1cef00d" {
		t.Fatalf("push devices = %v, want alice's", p.devices)
	}
	if p.note.Custom["shareID"] != created.ShareID || p.note.Custom["kind"] != "congrats" {
		t.Fatalf("payload = %v", p.note.Custom)
	}

	// Revoke: share, snapshot, reactions, invite all disappear.
	resp = e.do("DELETE", "/v1/shares/"+created.ShareID, aliceToken, nil)
	wantStatus(t, resp, http.StatusNoContent)
	resp = e.do("GET", "/v1/shares/"+created.ShareID, bobToken, nil)
	wantErrorCode(t, resp, http.StatusNotFound, "not_found")
	for _, table := range []string{"snapshots", "reactions", "invites"} {
		var n int
		if err := e.store.DB().QueryRow("SELECT COUNT(*) FROM " + table).Scan(&n); err != nil {
			t.Fatalf("count %s: %v", table, err)
		}
		if n != 0 {
			t.Fatalf("%s still has %d rows after revoke", table, n)
		}
	}
}

func (e *env) expireInvite(code string) {
	e.t.Helper()
	past := time.Now().Add(-time.Hour).UTC().Format(time.RFC3339)
	if _, err := e.store.DB().Exec("UPDATE invites SET expires_at = ? WHERE code = ?", past, code); err != nil {
		e.t.Fatalf("expire invite: %v", err)
	}
}

func TestInviteExpiry(t *testing.T) {
	e := newEnv(t)
	aliceToken, _ := e.signup("alice")
	bobToken, _ := e.signup("bob")
	created := e.createShare(aliceToken, store.NewUUID(), "Project")
	e.expireInvite(created.InviteCode)
	resp := e.do("POST", "/v1/shares/accept", bobToken, map[string]string{"inviteCode": created.InviteCode})
	wantErrorCode(t, resp, http.StatusGone, "invite_expired")
}

func TestInviteReuse(t *testing.T) {
	e := newEnv(t)
	aliceToken, _ := e.signup("alice")
	bobToken, _ := e.signup("bob")
	carolToken, _ := e.signup("carol")
	created := e.createShare(aliceToken, store.NewUUID(), "Project")

	resp := e.do("POST", "/v1/shares/accept", bobToken, map[string]string{"inviteCode": created.InviteCode})
	wantStatus(t, resp, http.StatusOK)
	resp = e.do("POST", "/v1/shares/accept", carolToken, map[string]string{"inviteCode": created.InviteCode})
	wantErrorCode(t, resp, http.StatusConflict, "invite_used")
}

func TestInviteSelfAcceptAndUnknownCode(t *testing.T) {
	e := newEnv(t)
	aliceToken, _ := e.signup("alice")
	created := e.createShare(aliceToken, store.NewUUID(), "Project")

	resp := e.do("POST", "/v1/shares/accept", aliceToken, map[string]string{"inviteCode": created.InviteCode})
	wantErrorCode(t, resp, http.StatusBadRequest, "invalid_input")

	resp = e.do("POST", "/v1/shares/accept", aliceToken, map[string]string{"inviteCode": "ZZZZZZZZ"})
	wantErrorCode(t, resp, http.StatusNotFound, "not_found")
}

func TestShareLimit(t *testing.T) {
	e := newEnv(t)
	aliceToken, _ := e.signup("alice")
	var first createdShare
	for i := 0; i < 10; i++ {
		created := e.createShare(aliceToken, store.NewUUID(), fmt.Sprintf("Project %d", i))
		if i == 0 {
			first = created
		}
	}
	resp := e.do("POST", "/v1/shares", aliceToken, map[string]string{"projectID": store.NewUUID(), "title": "One too many"})
	wantErrorCode(t, resp, http.StatusConflict, "share_limit")

	// An expired, unaccepted invite frees its slot.
	e.expireInvite(first.InviteCode)
	created := e.createShare(aliceToken, store.NewUUID(), "Fits again")

	// Deleting an active share frees a slot too.
	resp = e.do("POST", "/v1/shares", aliceToken, map[string]string{"projectID": store.NewUUID(), "title": "Over"})
	wantErrorCode(t, resp, http.StatusConflict, "share_limit")
	resp = e.do("DELETE", "/v1/shares/"+created.ShareID, aliceToken, nil)
	wantStatus(t, resp, http.StatusNoContent)
	e.createShare(aliceToken, store.NewUUID(), "Back under the limit")
}

func TestSnapshotValidation(t *testing.T) {
	e := newEnv(t)
	aliceToken, _ := e.signup("alice")
	bobToken, _ := e.signup("bob")
	carolToken, _ := e.signup("carol")
	projectID := store.NewUUID()
	created := e.createShare(aliceToken, projectID, "Project")
	resp := e.do("POST", "/v1/shares/accept", bobToken, map[string]string{"inviteCode": created.InviteCode})
	wantStatus(t, resp, http.StatusOK)
	path := "/v1/shares/" + created.ShareID + "/snapshot"

	t.Run("six milestones", func(t *testing.T) {
		milestones := make([]map[string]any, 6)
		for i := range milestones {
			milestones[i] = map[string]any{"id": store.NewUUID(), "title": "m", "steps": []map[string]any{}}
		}
		resp := e.do("PUT", path, aliceToken, snapshotBody(projectID, milestones...))
		wantErrorCode(t, resp, http.StatusBadRequest, "invalid_input")
	})

	t.Run("sixteen steps", func(t *testing.T) {
		steps := make([]map[string]any, 16)
		for i := range steps {
			steps[i] = step(store.NewUUID(), "s", false)
		}
		body := snapshotBody(projectID, map[string]any{"id": store.NewUUID(), "title": "m", "steps": steps})
		resp := e.do("PUT", path, aliceToken, body)
		wantErrorCode(t, resp, http.StatusBadRequest, "invalid_input")
	})

	t.Run("long title", func(t *testing.T) {
		body := snapshotBody(projectID)
		body["title"] = strings.Repeat("a", 201)
		resp := e.do("PUT", path, aliceToken, body)
		wantErrorCode(t, resp, http.StatusBadRequest, "invalid_input")
	})

	t.Run("oversized body", func(t *testing.T) {
		body := snapshotBody(projectID)
		body["padding"] = strings.Repeat("x", 70_000)
		resp := e.do("PUT", path, aliceToken, body)
		wantErrorCode(t, resp, http.StatusBadRequest, "invalid_input")
	})

	t.Run("project mismatch", func(t *testing.T) {
		resp := e.do("PUT", path, aliceToken, snapshotBody(store.NewUUID()))
		wantErrorCode(t, resp, http.StatusBadRequest, "invalid_input")
	})

	t.Run("buddy cannot upload", func(t *testing.T) {
		resp := e.do("PUT", path, bobToken, snapshotBody(projectID))
		wantErrorCode(t, resp, http.StatusForbidden, "forbidden")
	})

	t.Run("stranger sees 404", func(t *testing.T) {
		resp := e.do("PUT", path, carolToken, snapshotBody(projectID))
		wantErrorCode(t, resp, http.StatusNotFound, "not_found")
	})

	t.Run("exact limits accepted", func(t *testing.T) {
		milestones := make([]map[string]any, 5)
		for i := range milestones {
			steps := make([]map[string]any, 15)
			for j := range steps {
				steps[j] = step(store.NewUUID(), strings.Repeat("t", 200), false)
			}
			milestones[i] = map[string]any{"id": store.NewUUID(), "title": strings.Repeat("m", 200), "steps": steps}
		}
		resp := e.do("PUT", path, aliceToken, snapshotBody(projectID, milestones...))
		wantStatus(t, resp, http.StatusNoContent)
	})
}

func TestReactionRules(t *testing.T) {
	e := newEnv(t)
	aliceToken, _ := e.signup("alice")
	bobToken, _ := e.signup("bob")
	created := e.createShare(aliceToken, store.NewUUID(), "Project")
	resp := e.do("POST", "/v1/shares/accept", bobToken, map[string]string{"inviteCode": created.InviteCode})
	wantStatus(t, resp, http.StatusOK)
	path := "/v1/shares/" + created.ShareID + "/reactions"

	resp = e.do("POST", path, aliceToken, map[string]any{"kind": "congrats"})
	wantErrorCode(t, resp, http.StatusForbidden, "forbidden")

	resp = e.do("POST", path, bobToken, map[string]any{"kind": "boo"})
	wantErrorCode(t, resp, http.StatusBadRequest, "invalid_input")

	for i := 0; i < 20; i++ {
		resp = e.do("POST", path, bobToken, map[string]any{"kind": "congrats", "milestoneID": nil})
		wantStatus(t, resp, http.StatusCreated)
	}
	resp = e.do("POST", path, bobToken, map[string]any{"kind": "congrats"})
	wantErrorCode(t, resp, http.StatusTooManyRequests, "rate_limited")
}

func TestDeviceValidationAndIdempotency(t *testing.T) {
	e := newEnv(t)
	token, _ := e.signup("alice")

	resp := e.do("POST", "/v1/devices", token, map[string]string{"apnsToken": "abc123", "environment": "prod"})
	wantErrorCode(t, resp, http.StatusBadRequest, "invalid_input")

	resp = e.do("POST", "/v1/devices", token, map[string]string{"apnsToken": "not-hex!", "environment": "sandbox"})
	wantErrorCode(t, resp, http.StatusBadRequest, "invalid_input")

	e.registerDevice(token, "abc123")
	e.registerDevice(token, "abc123")
	var n int
	if err := e.store.DB().QueryRow("SELECT COUNT(*) FROM devices").Scan(&n); err != nil {
		t.Fatalf("count devices: %v", err)
	}
	if n != 1 {
		t.Fatalf("devices rows = %d, want 1 after duplicate registration", n)
	}
}

func TestAuthRequiredAndStableUserID(t *testing.T) {
	e := newEnv(t)

	resp := e.do("GET", "/v1/shares", "", nil)
	wantErrorCode(t, resp, http.StatusUnauthorized, "unauthorized")

	resp = e.do("GET", "/v1/shares", "garbage.token.here", nil)
	wantErrorCode(t, resp, http.StatusUnauthorized, "unauthorized")

	resp = e.do("POST", "/v1/auth/apple", "", map[string]string{"identityToken": "unknown"})
	wantErrorCode(t, resp, http.StatusUnauthorized, "unauthorized")

	resp = e.do("POST", "/v1/auth/apple", "", map[string]string{})
	wantErrorCode(t, resp, http.StatusBadRequest, "invalid_input")

	// Same Apple sub twice -> same userID.
	_, first := e.signup("alice")
	resp = e.do("POST", "/v1/auth/apple", "", map[string]string{"identityToken": "identity-alice"})
	wantStatus(t, resp, http.StatusOK)
	again := decodeInto[struct {
		UserID string `json:"userID"`
	}](t, resp)
	if again.UserID != first {
		t.Fatalf("userID changed across sign-ins: %q vs %q", first, again.UserID)
	}
}

func TestListSharesEmptyArrays(t *testing.T) {
	e := newEnv(t)
	token, _ := e.signup("alice")
	resp := e.do("GET", "/v1/shares", token, nil)
	wantStatus(t, resp, http.StatusOK)
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	if !strings.Contains(string(body), `"owned":[]`) || !strings.Contains(string(body), `"joined":[]`) {
		t.Fatalf("empty lists must be [] not null; body: %s", body)
	}
}

func TestAASA(t *testing.T) {
	e := newEnv(t)
	resp := e.do("GET", "/.well-known/apple-app-site-association", "", nil)
	wantStatus(t, resp, http.StatusOK)
	if ct := resp.Header.Get("Content-Type"); ct != "application/json" {
		t.Fatalf("Content-Type = %q, want application/json", ct)
	}
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	for _, want := range []string{`"applinks"`, `"TEAMX.com.lukesmith.ideaspace"`, `"/invite/*"`} {
		if !strings.Contains(string(body), want) {
			t.Fatalf("AASA missing %s; body: %s", want, body)
		}
	}
}

func TestHealthz(t *testing.T) {
	e := newEnv(t)
	resp := e.do("GET", "/healthz", "", nil)
	wantStatus(t, resp, http.StatusOK)
}

func (e *env) count(table string) int {
	e.t.Helper()
	var n int
	if err := e.store.DB().QueryRow("SELECT COUNT(*) FROM " + table).Scan(&n); err != nil {
		e.t.Fatalf("count %s: %v", table, err)
	}
	return n
}

// Owner deletes their account: the owned share and everything under it vanish,
// and the owner's session token stops working immediately.
func TestDeleteMeOwnerCascades(t *testing.T) {
	e := newEnv(t)
	aliceToken, _ := e.signup("alice")
	bobToken, _ := e.signup("bob")
	e.registerDevice(aliceToken, "a1cef00d")
	created := e.createShare(aliceToken, store.NewUUID(), "Project")
	resp := e.do("POST", "/v1/shares/accept", bobToken, map[string]string{"inviteCode": created.InviteCode})
	wantStatus(t, resp, http.StatusOK)

	resp = e.do("DELETE", "/v1/me", aliceToken, nil)
	wantStatus(t, resp, http.StatusNoContent)

	// Session invalidated: the deleted account's token no longer authenticates.
	resp = e.do("GET", "/v1/shares", aliceToken, nil)
	wantErrorCode(t, resp, http.StatusUnauthorized, "unauthorized")

	// Owner row, her device, the owned share and its invite all cascade away.
	if n := e.count("users"); n != 1 { // only bob remains
		t.Fatalf("users = %d, want 1", n)
	}
	for _, table := range []string{"devices", "shares", "invites"} {
		if n := e.count(table); n != 0 {
			t.Fatalf("%s = %d after owner delete, want 0", table, n)
		}
	}

	// Bob is untouched and can still act.
	resp = e.do("GET", "/v1/shares", bobToken, nil)
	wantStatus(t, resp, http.StatusOK)
}

// Buddy deletes their account: the owner keeps the share, but its buddy slot is
// released (buddyJoined flips back to false).
func TestDeleteMeBuddyReleasesSlot(t *testing.T) {
	e := newEnv(t)
	aliceToken, _ := e.signup("alice")
	bobToken, _ := e.signup("bob")
	created := e.createShare(aliceToken, store.NewUUID(), "Project")
	resp := e.do("POST", "/v1/shares/accept", bobToken, map[string]string{"inviteCode": created.InviteCode})
	wantStatus(t, resp, http.StatusOK)

	resp = e.do("DELETE", "/v1/me", bobToken, nil)
	wantStatus(t, resp, http.StatusNoContent)

	// Alice still owns the share, now with no buddy.
	resp = e.do("GET", "/v1/shares/"+created.ShareID, aliceToken, nil)
	wantStatus(t, resp, http.StatusOK)
	detail := decodeInto[struct {
		Share map[string]any `json:"share"`
	}](t, resp)
	if detail.Share["buddyJoined"] != false {
		t.Fatalf("buddyJoined = %v after buddy delete, want false", detail.Share["buddyJoined"])
	}

	// Bob's token is dead.
	resp = e.do("GET", "/v1/shares", bobToken, nil)
	wantErrorCode(t, resp, http.StatusUnauthorized, "unauthorized")
}

// The per-user limiter throttles a single account once its burst is spent.
func TestPerUserRateLimit(t *testing.T) {
	e := newEnv(t, func(o *Options) {
		// 1/min sustained, burst of 3: the 4th rapid request is throttled.
		o.Limiter = ratelimit.New(1, 3)
	})
	token, _ := e.signup("alice")
	for i := 0; i < 3; i++ {
		resp := e.do("GET", "/v1/shares", token, nil)
		wantStatus(t, resp, http.StatusOK)
	}
	resp := e.do("GET", "/v1/shares", token, nil)
	wantErrorCode(t, resp, http.StatusTooManyRequests, "rate_limited")

	// A different user has their own bucket and is unaffected.
	other, _ := e.signup("bob")
	resp = e.do("GET", "/v1/shares", other, nil)
	wantStatus(t, resp, http.StatusOK)
}
