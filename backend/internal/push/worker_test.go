package push

import (
	"context"
	"errors"
	"path/filepath"
	"testing"
	"time"

	"github.com/lukeismith/idea-space/backend/internal/store"
)

type recordingPusher struct {
	calls   int
	devices []Device
	note    Notification
	err     error
}

func (p *recordingPusher) Push(_ context.Context, devices []Device, n Notification) error {
	p.calls++
	p.devices = devices
	p.note = n
	return p.err
}

func openStore(t *testing.T) *store.Store {
	t.Helper()
	st, err := store.Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	t.Cleanup(func() { st.Close() })
	return st
}

// Happy path against the real durable queue: the item is delivered to the
// target's devices and then removed from the outbox.
func TestWorkerDeliversAndClears(t *testing.T) {
	st := openStore(t)
	now := time.Now()
	u, err := st.UpsertUserByAppleSub("sub-1", now)
	if err != nil {
		t.Fatalf("upsert user: %v", err)
	}
	if err := st.UpsertDevice(u.ID, "deadbeef", "sandbox", now); err != nil {
		t.Fatalf("upsert device: %v", err)
	}
	// share_id left empty here; the FK to shares(id) is only exercised through
	// the API, which always enqueues against a live share.
	if err := st.EnqueuePush(u.ID, "", "BUDDY_MILESTONE", "milestone done", map[string]string{"shareID": "sh1"}, now); err != nil {
		t.Fatalf("enqueue: %v", err)
	}

	pusher := &recordingPusher{}
	w := NewWorker(st, pusher, time.Minute, nil)
	n, err := w.ProcessDue(context.Background(), now)
	if err != nil {
		t.Fatalf("process: %v", err)
	}
	if n != 1 || pusher.calls != 1 {
		t.Fatalf("processed=%d pushed=%d, want 1/1", n, pusher.calls)
	}
	if len(pusher.devices) != 1 || pusher.devices[0].Token != "deadbeef" {
		t.Fatalf("delivered to %v, want deadbeef", pusher.devices)
	}
	if pusher.note.Category != "BUDDY_MILESTONE" || pusher.note.Custom["shareID"] != "sh1" {
		t.Fatalf("note = %+v", pusher.note)
	}
	if due, _ := st.DuePushes(now, 10); len(due) != 0 {
		t.Fatalf("queue still has %d rows after delivery", len(due))
	}
}

// A queued push to a user with no registered device is dropped, not retried.
func TestWorkerDropsWhenNoDevices(t *testing.T) {
	st := openStore(t)
	now := time.Now()
	u, err := st.UpsertUserByAppleSub("sub-2", now)
	if err != nil {
		t.Fatalf("upsert user: %v", err)
	}
	if err := st.EnqueuePush(u.ID, "", "BUDDY_REACTION", "congrats", nil, now); err != nil {
		t.Fatalf("enqueue: %v", err)
	}
	pusher := &recordingPusher{}
	w := NewWorker(st, pusher, time.Minute, nil)
	if _, err := w.ProcessDue(context.Background(), now); err != nil {
		t.Fatalf("process: %v", err)
	}
	if pusher.calls != 0 {
		t.Fatalf("pushed %d times to a deviceless user", pusher.calls)
	}
	if due, _ := st.DuePushes(now, 10); len(due) != 0 {
		t.Fatalf("deviceless push not dropped: %d rows remain", len(due))
	}
}

// fakeQueue drives the worker's retry/backoff branches deterministically.
type fakeQueue struct {
	items       []store.OutboxItem
	devices     []store.Device
	deleted     []int64
	rescheduled []int64
}

func (q *fakeQueue) DuePushes(_ time.Time, _ int) ([]store.OutboxItem, error) {
	return q.items, nil
}
func (q *fakeQueue) DeletePush(id int64) error { q.deleted = append(q.deleted, id); return nil }
func (q *fakeQueue) ReschedulePush(id int64, _ time.Time) error {
	q.rescheduled = append(q.rescheduled, id)
	return nil
}
func (q *fakeQueue) DevicesForUser(string) ([]store.Device, error) { return q.devices, nil }

func TestWorkerRetriesThenGivesUp(t *testing.T) {
	failing := &recordingPusher{err: errors.New("apns down")}

	// A fresh failure reschedules for a later attempt.
	q := &fakeQueue{
		items:   []store.OutboxItem{{ID: 7, TargetUserID: "u", Attempts: 0}},
		devices: []store.Device{{Token: "t", Environment: "production"}},
	}
	w := NewWorker(q, failing, time.Minute, nil)
	if _, err := w.ProcessDue(context.Background(), time.Now()); err != nil {
		t.Fatalf("process: %v", err)
	}
	if len(q.rescheduled) != 1 || q.rescheduled[0] != 7 || len(q.deleted) != 0 {
		t.Fatalf("first failure: rescheduled=%v deleted=%v", q.rescheduled, q.deleted)
	}

	// On the final allowed attempt a failure drops the item instead of looping.
	q = &fakeQueue{
		items:   []store.OutboxItem{{ID: 9, TargetUserID: "u", Attempts: maxAttempts - 1}},
		devices: []store.Device{{Token: "t", Environment: "production"}},
	}
	w = NewWorker(q, failing, time.Minute, nil)
	if _, err := w.ProcessDue(context.Background(), time.Now()); err != nil {
		t.Fatalf("process: %v", err)
	}
	if len(q.deleted) != 1 || q.deleted[0] != 9 || len(q.rescheduled) != 0 {
		t.Fatalf("final failure: deleted=%v rescheduled=%v", q.deleted, q.rescheduled)
	}
}
