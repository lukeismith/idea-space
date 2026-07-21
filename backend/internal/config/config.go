package config

import (
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
)

type APNS struct {
	KeyP8Path string
	KeyID     string
	TeamID    string
	Topic     string
}

// Configured reports whether enough APNs settings are present to send real
// pushes; anything less means logger mode, never a startup failure.
func (a APNS) Configured() bool {
	return a.KeyP8Path != "" && a.KeyID != "" && a.TeamID != ""
}

// partial reports whether some — but not all — of the credential triplet is
// set. A partial set is the dangerous case: Configured() returns false, so the
// relay silently drops into logging mode when the operator plainly meant to
// send pushes. anySet is false only when the operator set none of them (the
// intended "pushes stay dark" state), which is not a warning.
func (a APNS) partial() (anySet bool, missing []string) {
	for _, f := range []struct{ name, val string }{
		{"APNS_KEY_P8_PATH", a.KeyP8Path},
		{"APNS_KEY_ID", a.KeyID},
		{"APNS_TEAM_ID", a.TeamID},
	} {
		if f.val != "" {
			anySet = true
		} else {
			missing = append(missing, f.name)
		}
	}
	return anySet, missing
}

type Config struct {
	Addr      string
	DBPath    string
	JWTSecret string
	Domain    string
	// AppleJWKSURL overrides where Sign in with Apple public keys are fetched.
	// Empty means the pinned Apple endpoint (the production default); it is set
	// only by integration tests that point the verifier at a local fixture.
	AppleJWKSURL string
	// RatePerMin is the sustained per-user request cap; RateBurst is the
	// short-term burst allowance on top of it.
	RatePerMin int
	RateBurst  int
	APNS       APNS
}

func Load() Config {
	return Config{
		Addr:         envOr("RELAY_ADDR", ":8080"),
		DBPath:       envOr("RELAY_DB_PATH", "relay.db"),
		JWTSecret:    os.Getenv("RELAY_JWT_SECRET"),
		Domain:       envOr("RELAY_DOMAIN", "localhost"),
		AppleJWKSURL: os.Getenv("RELAY_APPLE_JWKS_URL"),
		RatePerMin:   envInt("RELAY_RATE_PER_MIN", 120),
		RateBurst:    envInt("RELAY_RATE_BURST", 30),
		APNS: APNS{
			KeyP8Path: os.Getenv("APNS_KEY_P8_PATH"),
			KeyID:     os.Getenv("APNS_KEY_ID"),
			TeamID:    os.Getenv("APNS_TEAM_ID"),
			Topic:     envOr("APNS_TOPIC", "com.lukesmith.ideaspace"),
		},
	}
}

// Validate performs a startup sanity pass over the loaded configuration. It
// returns a fatal error when a setting is missing or unusable (the relay must
// refuse to start) and a list of non-fatal warnings the caller should log but
// can run past. Every message names the offending env var and the fix, so an
// operator reading journald knows exactly what to change.
func (c Config) Validate() (warnings []string, err error) {
	if c.JWTSecret == "" {
		return nil, errors.New("RELAY_JWT_SECRET is required — generate one with: openssl rand -hex 32")
	}
	if len(c.JWTSecret) < 32 {
		warnings = append(warnings, fmt.Sprintf(
			"RELAY_JWT_SECRET is only %d characters; use a 256-bit secret (openssl rand -hex 32) so sessions cannot be forged",
			len(c.JWTSecret)))
	}
	if c.RatePerMin <= 0 {
		warnings = append(warnings,
			"RELAY_RATE_PER_MIN is <= 0; per-user rate limiting is DISABLED — set it to a positive value in production")
	}

	// APNs is all-or-nothing. A partial set silently degrades to logging.
	if anySet, missing := c.APNS.partial(); anySet && len(missing) > 0 {
		warnings = append(warnings, fmt.Sprintf(
			"APNs is only partially configured (missing %s); pushes will be LOGGED, not sent — set all of APNS_KEY_P8_PATH, APNS_KEY_ID, APNS_TEAM_ID, or none of them",
			strings.Join(missing, ", ")))
	} else if c.APNS.Configured() {
		if _, statErr := os.Stat(c.APNS.KeyP8Path); statErr != nil {
			warnings = append(warnings, fmt.Sprintf(
				"APNS_KEY_P8_PATH %q is not readable (%v); real pushes will fail until the key file is in place",
				c.APNS.KeyP8Path, statErr))
		}
	}

	if c.AppleJWKSURL != "" {
		warnings = append(warnings, fmt.Sprintf(
			"RELAY_APPLE_JWKS_URL is set to %q, overriding Apple's pinned JWKS endpoint — this is for testing only and must be unset in production",
			c.AppleJWKSURL))
	}
	return warnings, nil
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func envInt(key string, fallback int) int {
	if v := os.Getenv(key); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			return n
		}
	}
	return fallback
}
