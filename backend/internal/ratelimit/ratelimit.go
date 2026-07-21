// Package ratelimit provides a small in-memory, per-key token-bucket limiter.
// It is used to cap how fast a single authenticated user can hit the relay.
// State is per-process (the relay is a single VPS binary), so no shared store
// is needed; buckets for idle keys are swept periodically to bound memory.
package ratelimit

import (
	"sync"
	"time"
)

type bucket struct {
	tokens   float64
	lastFill time.Time
	lastSeen time.Time
}

// Limiter is a thread-safe token-bucket keyed by an arbitrary string (a user
// ID, here). Each key refills at `rate` tokens per second up to `burst`.
type Limiter struct {
	mu      sync.Mutex
	buckets map[string]*bucket
	rate    float64
	burst   float64
	now     func() time.Time
}

// New builds a limiter allowing perMinute requests per key on average, with a
// short burst allowance of `burst` requests. A non-positive perMinute disables
// limiting (Allow always returns true).
func New(perMinute, burst int) *Limiter {
	return &Limiter{
		buckets: make(map[string]*bucket),
		rate:    float64(perMinute) / 60.0,
		burst:   float64(burst),
		now:     time.Now,
	}
}

// Allow reports whether a request for key may proceed, consuming a token if so.
func (l *Limiter) Allow(key string) bool {
	if l.rate <= 0 {
		return true
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	b, ok := l.buckets[key]
	if !ok {
		b = &bucket{tokens: l.burst, lastFill: now}
		l.buckets[key] = b
	}
	// Refill for the elapsed time, capped at burst.
	elapsed := now.Sub(b.lastFill).Seconds()
	if elapsed > 0 {
		b.tokens += elapsed * l.rate
		if b.tokens > l.burst {
			b.tokens = l.burst
		}
		b.lastFill = now
	}
	b.lastSeen = now
	if b.tokens >= 1 {
		b.tokens--
		return true
	}
	return false
}

// Cleanup drops buckets untouched for at least idle, keeping memory bounded on
// a long-running process. Call it periodically from the caller's own ticker.
func (l *Limiter) Cleanup(idle time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()
	cutoff := l.now().Add(-idle)
	for key, b := range l.buckets {
		if b.lastSeen.Before(cutoff) {
			delete(l.buckets, key)
		}
	}
}
