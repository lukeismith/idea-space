package push

import (
	"context"
	"log/slog"
	"time"

	"github.com/lukeismith/idea-space/backend/internal/store"
)

const (
	// How many queued pushes to pull per drain pass.
	batchSize = 50
	// Give up on a notification after this many failed deliveries. A dropped
	// congratulation or milestone ping is not worth retrying forever.
	maxAttempts = 5
	// Backoff base; the nth retry waits base * 2^attempts, capped.
	backoffBase = 30 * time.Second
	backoffCap  = 30 * time.Minute
)

// Queue is the slice of the store the worker needs. Kept small so the worker is
// trivial to fake in tests.
type Queue interface {
	DuePushes(now time.Time, limit int) ([]store.OutboxItem, error)
	DeletePush(id int64) error
	ReschedulePush(id int64, nextAttemptAt time.Time) error
	DevicesForUser(userID string) ([]store.Device, error)
}

// Worker drains the durable push queue and delivers each notification through a
// Pusher (APNs in production, a logger or fake in dev/test).
type Worker struct {
	queue    Queue
	pusher   Pusher
	logger   *slog.Logger
	interval time.Duration
	now      func() time.Time
}

func NewWorker(queue Queue, pusher Pusher, interval time.Duration, logger *slog.Logger) *Worker {
	if logger == nil {
		logger = slog.New(slog.DiscardHandler)
	}
	return &Worker{
		queue:    queue,
		pusher:   pusher,
		logger:   logger,
		interval: interval,
		now:      time.Now,
	}
}

// Run polls the queue until ctx is cancelled.
func (w *Worker) Run(ctx context.Context) {
	ticker := time.NewTicker(w.interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if _, err := w.ProcessDue(ctx, w.now()); err != nil {
				w.logger.Error("push worker drain", "err", err)
			}
		}
	}
}

// ProcessDue delivers every currently-due queue item once and reports how many
// were handled. Exposed (rather than hidden inside Run) so tests can drain the
// queue deterministically without waiting on a ticker.
func (w *Worker) ProcessDue(ctx context.Context, now time.Time) (int, error) {
	items, err := w.queue.DuePushes(now, batchSize)
	if err != nil {
		return 0, err
	}
	for _, it := range items {
		w.deliver(ctx, it, now)
	}
	return len(items), nil
}

func (w *Worker) deliver(ctx context.Context, it store.OutboxItem, now time.Time) {
	devices, err := w.queue.DevicesForUser(it.TargetUserID)
	if err != nil {
		w.logger.Error("push worker load devices", "outbox", it.ID, "err", err)
		w.retry(it, now)
		return
	}
	if len(devices) == 0 {
		// Nowhere to deliver; drop it rather than retry forever.
		w.drop(it.ID)
		return
	}
	note := Notification{Category: it.Category, Alert: it.Alert, Custom: it.Custom}
	if err := w.pusher.Push(ctx, toPushDevices(devices), note); err != nil {
		w.logger.Warn("push worker delivery failed", "outbox", it.ID, "attempts", it.Attempts+1, "err", err)
		w.retry(it, now)
		return
	}
	w.drop(it.ID)
}

func (w *Worker) retry(it store.OutboxItem, now time.Time) {
	if it.Attempts+1 >= maxAttempts {
		w.logger.Error("push worker giving up", "outbox", it.ID, "attempts", it.Attempts+1)
		w.drop(it.ID)
		return
	}
	if err := w.queue.ReschedulePush(it.ID, now.Add(backoff(it.Attempts))); err != nil {
		w.logger.Error("push worker reschedule", "outbox", it.ID, "err", err)
	}
}

func (w *Worker) drop(id int64) {
	if err := w.queue.DeletePush(id); err != nil {
		w.logger.Error("push worker delete", "outbox", id, "err", err)
	}
}

func backoff(attempts int) time.Duration {
	d := backoffBase << attempts
	if d > backoffCap || d <= 0 {
		return backoffCap
	}
	return d
}

func toPushDevices(devices []store.Device) []Device {
	out := make([]Device, len(devices))
	for i, d := range devices {
		out[i] = Device{Token: d.Token, Environment: d.Environment}
	}
	return out
}
