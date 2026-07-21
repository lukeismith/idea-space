package config

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestValidateFatalOnMissingSecret(t *testing.T) {
	_, err := Config{}.Validate()
	if err == nil {
		t.Fatal("empty JWT secret must be a fatal error")
	}
	if !strings.Contains(err.Error(), "RELAY_JWT_SECRET") {
		t.Fatalf("error should name the env var, got %v", err)
	}
}

func TestValidateWarnsShortSecret(t *testing.T) {
	warnings, err := Config{JWTSecret: "tooshort", RatePerMin: 120}.Validate()
	if err != nil {
		t.Fatalf("short secret is a warning, not fatal: %v", err)
	}
	if !hasWarning(warnings, "RELAY_JWT_SECRET") {
		t.Fatalf("expected a short-secret warning, got %v", warnings)
	}
}

func TestValidateWarnsRateLimitDisabled(t *testing.T) {
	longSecret := strings.Repeat("a", 64)
	warnings, err := Config{JWTSecret: longSecret, RatePerMin: 0}.Validate()
	if err != nil {
		t.Fatalf("unexpected fatal: %v", err)
	}
	if !hasWarning(warnings, "rate limiting is DISABLED") {
		t.Fatalf("expected a disabled-rate-limit warning, got %v", warnings)
	}
}

func TestValidatePartialAPNSWarns(t *testing.T) {
	longSecret := strings.Repeat("a", 64)
	cfg := Config{
		JWTSecret:  longSecret,
		RatePerMin: 120,
		APNS:       APNS{KeyP8Path: "/etc/idea-space/apns.p8", KeyID: "KEY123"}, // TeamID missing
	}
	warnings, err := cfg.Validate()
	if err != nil {
		t.Fatalf("partial APNs is a warning, not fatal: %v", err)
	}
	if !hasWarning(warnings, "APNS_TEAM_ID") || !hasWarning(warnings, "partially configured") {
		t.Fatalf("expected a partial-APNs warning naming the missing var, got %v", warnings)
	}
}

func TestValidateFullyUnsetAPNSIsSilent(t *testing.T) {
	longSecret := strings.Repeat("a", 64)
	warnings, err := Config{JWTSecret: longSecret, RatePerMin: 120}.Validate()
	if err != nil {
		t.Fatalf("unexpected fatal: %v", err)
	}
	if hasWarning(warnings, "APNs") || hasWarning(warnings, "APNS_") {
		t.Fatalf("no APNs vars set is the intended dark state; want no APNs warning, got %v", warnings)
	}
}

func TestValidateWarnsMissingKeyFile(t *testing.T) {
	longSecret := strings.Repeat("a", 64)
	cfg := Config{
		JWTSecret:  longSecret,
		RatePerMin: 120,
		APNS: APNS{
			KeyP8Path: filepath.Join(t.TempDir(), "does-not-exist.p8"),
			KeyID:     "KEY123",
			TeamID:    "TEAM456",
		},
	}
	warnings, err := cfg.Validate()
	if err != nil {
		t.Fatalf("unexpected fatal: %v", err)
	}
	if !hasWarning(warnings, "not readable") {
		t.Fatalf("expected an unreadable-key warning, got %v", warnings)
	}
}

func TestValidateFullyConfiguredAPNSWithRealFileIsClean(t *testing.T) {
	longSecret := strings.Repeat("a", 64)
	keyPath := filepath.Join(t.TempDir(), "apns.p8")
	if err := os.WriteFile(keyPath, []byte("stub"), 0o600); err != nil {
		t.Fatalf("write key: %v", err)
	}
	cfg := Config{
		JWTSecret:  longSecret,
		RatePerMin: 120,
		APNS:       APNS{KeyP8Path: keyPath, KeyID: "KEY123", TeamID: "TEAM456"},
	}
	warnings, err := cfg.Validate()
	if err != nil {
		t.Fatalf("unexpected fatal: %v", err)
	}
	if len(warnings) != 0 {
		t.Fatalf("fully configured APNs with a present key file should be clean, got %v", warnings)
	}
}

func TestValidateWarnsJWKSOverride(t *testing.T) {
	longSecret := strings.Repeat("a", 64)
	cfg := Config{
		JWTSecret:    longSecret,
		RatePerMin:   120,
		AppleJWKSURL: "http://127.0.0.1:9999/keys",
	}
	warnings, err := cfg.Validate()
	if err != nil {
		t.Fatalf("unexpected fatal: %v", err)
	}
	if !hasWarning(warnings, "RELAY_APPLE_JWKS_URL") {
		t.Fatalf("expected a JWKS-override warning, got %v", warnings)
	}
}

func TestLoadDefaults(t *testing.T) {
	for _, k := range []string{
		"RELAY_ADDR", "RELAY_DB_PATH", "RELAY_JWT_SECRET", "RELAY_DOMAIN",
		"RELAY_APPLE_JWKS_URL", "RELAY_RATE_PER_MIN", "RELAY_RATE_BURST",
		"APNS_KEY_P8_PATH", "APNS_KEY_ID", "APNS_TEAM_ID", "APNS_TOPIC",
	} {
		t.Setenv(k, "")
		os.Unsetenv(k)
	}
	cfg := Load()
	if cfg.Addr != ":8080" || cfg.DBPath != "relay.db" || cfg.Domain != "localhost" {
		t.Fatalf("unexpected defaults: %+v", cfg)
	}
	if cfg.RatePerMin != 120 || cfg.RateBurst != 30 {
		t.Fatalf("unexpected rate defaults: %+v", cfg)
	}
	if cfg.APNS.Topic != "com.lukesmith.ideaspace" {
		t.Fatalf("unexpected APNs topic default: %q", cfg.APNS.Topic)
	}
	if cfg.AppleJWKSURL != "" {
		t.Fatalf("AppleJWKSURL should default to empty (pinned Apple endpoint), got %q", cfg.AppleJWKSURL)
	}
}

func hasWarning(warnings []string, substr string) bool {
	for _, w := range warnings {
		if strings.Contains(w, substr) {
			return true
		}
	}
	return false
}
