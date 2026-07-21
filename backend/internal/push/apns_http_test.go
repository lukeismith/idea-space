package push

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

// mockAPNS is a stand-in for Apple's push endpoint. It speaks real HTTP/2 over
// TLS (as APNs requires), records the requests it saw, and replies with a
// caller-supplied status so tests can drive the success and error paths.
type mockAPNS struct {
	mu       sync.Mutex
	requests []*http.Request
	bodies   []string
	status   int
	reason   string
}

func newMockAPNS(t *testing.T, status int, reason string) (*mockAPNS, *httptest.Server) {
	t.Helper()
	m := &mockAPNS{status: status, reason: reason}
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		m.mu.Lock()
		m.requests = append(m.requests, r)
		m.bodies = append(m.bodies, string(body))
		m.mu.Unlock()
		if m.status != http.StatusOK {
			w.Header().Set("apns-id", "test-apns-id")
			w.WriteHeader(m.status)
			if m.reason != "" {
				io.WriteString(w, `{"reason":"`+m.reason+`"}`)
			}
			return
		}
		w.WriteHeader(http.StatusOK)
	}))
	srv.EnableHTTP2 = true
	srv.StartTLS()
	t.Cleanup(srv.Close)
	return m, srv
}

func (m *mockAPNS) count() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return len(m.requests)
}

func (m *mockAPNS) tokens() []string {
	m.mu.Lock()
	defer m.mu.Unlock()
	var out []string
	for _, r := range m.requests {
		out = append(out, strings.TrimPrefix(r.URL.Path, "/3/device/"))
	}
	return out
}

// dualTrustClient returns an HTTP client that trusts every given test server's
// self-signed cert and negotiates HTTP/2, so one APNSClient can reach both the
// production and sandbox mock hosts.
func dualTrustClient(servers ...*httptest.Server) *http.Client {
	pool := x509.NewCertPool()
	for _, s := range servers {
		pool.AddCert(s.Certificate())
	}
	return &http.Client{Transport: &http.Transport{
		TLSClientConfig:   &tls.Config{RootCAs: pool},
		ForceAttemptHTTP2: true,
	}}
}

func newTestClient(t *testing.T) *APNSClient {
	t.Helper()
	c, err := NewAPNSClient(writeP8(t), "KEY123", "TEAM456", "com.lukesmith.ideaspace", slog.New(slog.DiscardHandler))
	if err != nil {
		t.Fatalf("new client: %v", err)
	}
	return c
}

func TestAPNSPushSuccessOverHTTP2(t *testing.T) {
	m, srv := newMockAPNS(t, http.StatusOK, "")
	c := newTestClient(t)
	c.client = srv.Client()
	c.hostProduction, c.hostSandbox = srv.URL, srv.URL

	note := Notification{
		Category: "BUDDY_MILESTONE",
		Alert:    `Garden: milestone "Frame" completed`,
		Custom:   map[string]string{"shareID": "sh1", "kind": "milestone", "milestoneID": "m1"},
	}
	if err := c.Push(context.Background(), []Device{{Token: "deadbeef", Environment: "production"}}, note); err != nil {
		t.Fatalf("push: %v", err)
	}
	if m.count() != 1 {
		t.Fatalf("mock saw %d requests, want 1", m.count())
	}
	req := m.requests[0]
	if req.ProtoMajor != 2 {
		t.Fatalf("APNs requires HTTP/2; server saw HTTP/%d.%d", req.ProtoMajor, req.ProtoMinor)
	}
	if req.URL.Path != "/3/device/deadbeef" {
		t.Fatalf("path = %q, want /3/device/deadbeef", req.URL.Path)
	}
	if auth := req.Header.Get("authorization"); !strings.HasPrefix(auth, "bearer ") || len(auth) < len("bearer ")+20 {
		t.Fatalf("authorization header = %q, want a bearer provider JWT", auth)
	}
	if got := req.Header.Get("apns-topic"); got != "com.lukesmith.ideaspace" {
		t.Fatalf("apns-topic = %q", got)
	}
	if got := req.Header.Get("apns-push-type"); got != "alert" {
		t.Fatalf("apns-push-type = %q, want alert", got)
	}
	if got := req.Header.Get("apns-priority"); got != "10" {
		t.Fatalf("apns-priority = %q, want 10", got)
	}
	var payloadDoc struct {
		APS struct {
			Category string `json:"category"`
		} `json:"aps"`
		ShareID string `json:"shareID"`
	}
	if err := json.Unmarshal([]byte(m.bodies[0]), &payloadDoc); err != nil {
		t.Fatalf("body not JSON: %v (%s)", err, m.bodies[0])
	}
	if payloadDoc.APS.Category != "BUDDY_MILESTONE" || payloadDoc.ShareID != "sh1" {
		t.Fatalf("payload = %s", m.bodies[0])
	}
}

// A non-200 from APNs (here 410 Unregistered, the token-is-dead status) must
// surface as an error so the worker's retry/give-up logic engages.
func TestAPNSPushErrorSurfacesStatus(t *testing.T) {
	m, srv := newMockAPNS(t, http.StatusGone, "Unregistered")
	c := newTestClient(t)
	c.client = srv.Client()
	c.hostProduction, c.hostSandbox = srv.URL, srv.URL

	err := c.Push(context.Background(), []Device{{Token: "deadbeef", Environment: "production"}}, Notification{Category: "X", Alert: "y"})
	if err == nil {
		t.Fatal("410 from APNs must return an error")
	}
	if !strings.Contains(err.Error(), "410") || !strings.Contains(err.Error(), "Unregistered") {
		t.Fatalf("error should carry the APNs status and reason, got %v", err)
	}
	if m.count() != 1 {
		t.Fatalf("mock saw %d requests, want 1", m.count())
	}
}

// Each device's environment routes its request to the matching APNs host base:
// production tokens to the production host, sandbox tokens to the sandbox host.
func TestAPNSPushRoutesByEnvironment(t *testing.T) {
	prodMock, prodSrv := newMockAPNS(t, http.StatusOK, "")
	sandMock, sandSrv := newMockAPNS(t, http.StatusOK, "")
	c := newTestClient(t)
	c.client = dualTrustClient(prodSrv, sandSrv)
	c.hostProduction, c.hostSandbox = prodSrv.URL, sandSrv.URL

	devices := []Device{
		{Token: "prodtok", Environment: "production"},
		{Token: "sandtok", Environment: "sandbox"},
	}
	if err := c.Push(context.Background(), devices, Notification{Category: "C", Alert: "a"}); err != nil {
		t.Fatalf("push: %v", err)
	}
	if got := prodMock.tokens(); len(got) != 1 || got[0] != "prodtok" {
		t.Fatalf("production host saw %v, want [prodtok]", got)
	}
	if got := sandMock.tokens(); len(got) != 1 || got[0] != "sandtok" {
		t.Fatalf("sandbox host saw %v, want [sandtok]", got)
	}
}
