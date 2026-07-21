package push

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"log/slog"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func writeP8(t *testing.T) string {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatalf("generate key: %v", err)
	}
	der, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		t.Fatalf("marshal key: %v", err)
	}
	path := filepath.Join(t.TempDir(), "apns.p8")
	data := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatalf("write p8: %v", err)
	}
	return path
}

func decodeSegment(t *testing.T, seg string, dst any) {
	t.Helper()
	raw, err := base64.RawURLEncoding.DecodeString(seg)
	if err != nil {
		t.Fatalf("decode segment: %v", err)
	}
	if err := json.Unmarshal(raw, dst); err != nil {
		t.Fatalf("unmarshal segment: %v", err)
	}
}

func TestProviderTokenMintAndCache(t *testing.T) {
	client, err := NewAPNSClient(writeP8(t), "KEY123", "TEAM456", "com.lukesmith.ideaspace", slog.New(slog.DiscardHandler))
	if err != nil {
		t.Fatalf("new client: %v", err)
	}
	base := time.Date(2026, 7, 12, 12, 0, 0, 0, time.UTC)
	client.now = func() time.Time { return base }

	token, err := client.providerToken()
	if err != nil {
		t.Fatalf("provider token: %v", err)
	}
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		t.Fatalf("token is not a JWT: %q", token)
	}
	var header struct{ Alg, Kid string }
	decodeSegment(t, parts[0], &header)
	if header.Alg != "ES256" || header.Kid != "KEY123" {
		t.Fatalf("header = %+v", header)
	}
	var claims struct {
		Iss string  `json:"iss"`
		Iat float64 `json:"iat"`
	}
	decodeSegment(t, parts[1], &claims)
	if claims.Iss != "TEAM456" || int64(claims.Iat) != base.Unix() {
		t.Fatalf("claims = %+v", claims)
	}

	// Reused within the lifetime window, re-minted after it.
	client.now = func() time.Time { return base.Add(49 * time.Minute) }
	cached, err := client.providerToken()
	if err != nil {
		t.Fatalf("provider token (cached): %v", err)
	}
	if cached != token {
		t.Fatal("token re-minted inside the cache window")
	}
	client.now = func() time.Time { return base.Add(51 * time.Minute) }
	refreshed, err := client.providerToken()
	if err != nil {
		t.Fatalf("provider token (refresh): %v", err)
	}
	if refreshed == token {
		t.Fatal("token not refreshed after 50 minutes")
	}
}

func TestNewAPNSClientRejectsGarbage(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bad.p8")
	if err := os.WriteFile(path, []byte("not a key"), 0o600); err != nil {
		t.Fatalf("write file: %v", err)
	}
	if _, err := NewAPNSClient(path, "K", "T", "topic", slog.New(slog.DiscardHandler)); err == nil {
		t.Fatal("garbage p8 accepted")
	}
	if _, err := NewAPNSClient(filepath.Join(t.TempDir(), "missing.p8"), "K", "T", "topic", slog.New(slog.DiscardHandler)); err == nil {
		t.Fatal("missing p8 accepted")
	}
}

func TestPayloadShape(t *testing.T) {
	body, err := json.Marshal(payload(Notification{
		Category: "BUDDY_MILESTONE",
		Alert:    `Garden: milestone "Frame" completed`,
		Custom:   map[string]string{"shareID": "sh1", "kind": "milestone", "milestoneID": "m1"},
	}))
	if err != nil {
		t.Fatalf("marshal payload: %v", err)
	}
	var decoded struct {
		APS struct {
			Alert    struct{ Body string }
			Category string
		} `json:"aps"`
		ShareID     string `json:"shareID"`
		Kind        string `json:"kind"`
		MilestoneID string `json:"milestoneID"`
	}
	if err := json.Unmarshal(body, &decoded); err != nil {
		t.Fatalf("unmarshal payload: %v", err)
	}
	if decoded.APS.Category != "BUDDY_MILESTONE" || decoded.APS.Alert.Body == "" {
		t.Fatalf("aps = %+v", decoded.APS)
	}
	if decoded.ShareID != "sh1" || decoded.Kind != "milestone" || decoded.MilestoneID != "m1" {
		t.Fatalf("custom keys = %+v", decoded)
	}
}
