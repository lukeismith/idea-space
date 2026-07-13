package config

import (
	"os"
	"strconv"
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

type Config struct {
	Addr      string
	DBPath    string
	JWTSecret string
	Domain    string
	// RatePerMin is the sustained per-user request cap; RateBurst is the
	// short-term burst allowance on top of it.
	RatePerMin int
	RateBurst  int
	APNS       APNS
}

func Load() Config {
	return Config{
		Addr:       envOr("RELAY_ADDR", ":8080"),
		DBPath:     envOr("RELAY_DB_PATH", "relay.db"),
		JWTSecret:  os.Getenv("RELAY_JWT_SECRET"),
		Domain:     envOr("RELAY_DOMAIN", "localhost"),
		RatePerMin: envInt("RELAY_RATE_PER_MIN", 120),
		RateBurst:  envInt("RELAY_RATE_BURST", 30),
		APNS: APNS{
			KeyP8Path: os.Getenv("APNS_KEY_P8_PATH"),
			KeyID:     os.Getenv("APNS_KEY_ID"),
			TeamID:    os.Getenv("APNS_TEAM_ID"),
			Topic:     envOr("APNS_TOPIC", "com.lukesmith.ideaspace"),
		},
	}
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
