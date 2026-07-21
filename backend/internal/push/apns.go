package push

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"os"
	"sync"
	"time"

	"github.com/lukeismith/idea-space/backend/internal/auth"
)

const (
	hostProduction = "https://api.push.apple.com"
	hostSandbox    = "https://api.sandbox.push.apple.com"
	// APNs accepts provider tokens between 0 and 60 minutes old; refresh at
	// 50 to stay clear of the edge.
	providerTokenLifetime = 50 * time.Minute
)

type APNSClient struct {
	key    *ecdsa.PrivateKey
	keyID  string
	teamID string
	topic  string
	client *http.Client
	logger *slog.Logger
	now    func() time.Time

	// APNs host bases, keyed by device environment. Fixed to Apple's endpoints
	// in production; overridden by tests to point at a mock APNs server.
	hostProduction string
	hostSandbox    string

	mu          sync.Mutex
	cachedToken string
	tokenIssued time.Time
}

func NewAPNSClient(p8Path, keyID, teamID, topic string, logger *slog.Logger) (*APNSClient, error) {
	raw, err := os.ReadFile(p8Path)
	if err != nil {
		return nil, fmt.Errorf("push: read p8: %w", err)
	}
	block, _ := pem.Decode(raw)
	if block == nil {
		return nil, errors.New("push: no PEM block in p8 file")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, fmt.Errorf("push: parse p8: %w", err)
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("push: p8 key is not an ECDSA key")
	}
	return &APNSClient{
		key:            key,
		keyID:          keyID,
		teamID:         teamID,
		topic:          topic,
		client:         &http.Client{Timeout: 15 * time.Second},
		logger:         logger,
		now:            time.Now,
		hostProduction: hostProduction,
		hostSandbox:    hostSandbox,
	}, nil
}

func (c *APNSClient) providerToken() (string, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	now := c.now()
	if c.cachedToken != "" && now.Sub(c.tokenIssued) < providerTokenLifetime {
		return c.cachedToken, nil
	}
	token, err := auth.SignES256(auth.Claims{"iss": c.teamID, "iat": now.Unix()}, c.key, c.keyID)
	if err != nil {
		return "", err
	}
	c.cachedToken = token
	c.tokenIssued = now
	return token, nil
}

func (c *APNSClient) Push(ctx context.Context, devices []Device, n Notification) error {
	if len(devices) == 0 {
		return nil
	}
	body, err := json.Marshal(payload(n))
	if err != nil {
		return err
	}
	token, err := c.providerToken()
	if err != nil {
		return err
	}
	var firstErr error
	for _, d := range devices {
		if err := c.pushOne(ctx, token, body, d); err != nil {
			c.logger.Warn("apns push failed", "device", d.Token, "err", err)
			if firstErr == nil {
				firstErr = err
			}
		}
	}
	return firstErr
}

func (c *APNSClient) pushOne(ctx context.Context, token string, body []byte, d Device) error {
	host := c.hostProduction
	if d.Environment == "sandbox" {
		host = c.hostSandbox
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, host+"/3/device/"+d.Token, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("authorization", "bearer "+token)
	req.Header.Set("apns-topic", c.topic)
	req.Header.Set("apns-push-type", "alert")
	req.Header.Set("apns-priority", "10")
	req.Header.Set("content-type", "application/json")
	resp, err := c.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		reason, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return fmt.Errorf("push: apns status %d: %s", resp.StatusCode, reason)
	}
	return nil
}

func payload(n Notification) map[string]any {
	m := map[string]any{
		"aps": map[string]any{
			"alert":    map[string]any{"body": n.Alert},
			"category": n.Category,
			"sound":    "default",
		},
	}
	for k, v := range n.Custom {
		m[k] = v
	}
	return m
}
