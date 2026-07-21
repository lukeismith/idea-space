package ratelimit

import (
	"testing"
	"time"
)

func TestLimiterBurstThenRefill(t *testing.T) {
	base := time.Date(2026, 7, 12, 0, 0, 0, 0, time.UTC)
	now := base
	l := New(60, 3) // 1 token/sec, burst 3
	l.now = func() time.Time { return now }

	// Burst of 3 succeeds, 4th is denied while the clock is frozen.
	for i := 0; i < 3; i++ {
		if !l.Allow("u1") {
			t.Fatalf("burst request %d denied", i+1)
		}
	}
	if l.Allow("u1") {
		t.Fatal("4th request allowed within burst window")
	}

	// One second later exactly one token has refilled.
	now = base.Add(time.Second)
	if !l.Allow("u1") {
		t.Fatal("request after 1s refill denied")
	}
	if l.Allow("u1") {
		t.Fatal("second request after 1s refill allowed")
	}
}

func TestLimiterPerKeyIsolation(t *testing.T) {
	l := New(60, 1)
	if !l.Allow("a") {
		t.Fatal("first key denied")
	}
	if l.Allow("a") {
		t.Fatal("first key second request allowed")
	}
	if !l.Allow("b") {
		t.Fatal("second key denied its own bucket")
	}
}

func TestLimiterDisabled(t *testing.T) {
	l := New(0, 0)
	for i := 0; i < 1000; i++ {
		if !l.Allow("u") {
			t.Fatal("disabled limiter denied a request")
		}
	}
}

func TestLimiterCleanup(t *testing.T) {
	base := time.Date(2026, 7, 12, 0, 0, 0, 0, time.UTC)
	now := base
	l := New(60, 1)
	l.now = func() time.Time { return now }

	l.Allow("stale")
	now = base.Add(time.Hour)
	l.Allow("fresh")

	l.Cleanup(30 * time.Minute)
	l.mu.Lock()
	defer l.mu.Unlock()
	if _, ok := l.buckets["stale"]; ok {
		t.Fatal("stale bucket survived cleanup")
	}
	if _, ok := l.buckets["fresh"]; !ok {
		t.Fatal("fresh bucket was swept")
	}
}
