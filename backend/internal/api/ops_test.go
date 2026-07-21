package api

import (
	"net/http"
	"regexp"
	"testing"
)

func TestVersionEndpoint(t *testing.T) {
	e := newEnv(t)
	resp := e.do("GET", "/version", "", nil)
	wantStatus(t, resp, http.StatusOK)
	if ct := resp.Header.Get("Content-Type"); ct != "application/json" {
		t.Fatalf("Content-Type = %q, want application/json", ct)
	}
	body := decodeInto[map[string]string](t, resp)
	if _, ok := body["go"]; !ok {
		t.Fatalf("version payload missing go version: %v", body)
	}
	if _, ok := body["revision"]; !ok {
		t.Fatalf("version payload missing revision: %v", body)
	}
}

func TestRequestIDMintedAndEchoed(t *testing.T) {
	e := newEnv(t)

	// Minted when absent: every response carries a hex request id.
	resp := e.do("GET", "/healthz", "", nil)
	wantStatus(t, resp, http.StatusOK)
	got := resp.Header.Get("X-Request-ID")
	if !regexp.MustCompile(`^[0-9a-f]{16}$`).MatchString(got) {
		t.Fatalf("X-Request-ID = %q, want 16 hex chars", got)
	}

	// Honored when supplied: an upstream id threads through unchanged.
	req, err := http.NewRequest("GET", e.ts.URL+"/healthz", nil)
	if err != nil {
		t.Fatalf("new request: %v", err)
	}
	req.Header.Set("X-Request-ID", "upstream-trace-42")
	echo, err := e.ts.Client().Do(req)
	if err != nil {
		t.Fatalf("do: %v", err)
	}
	defer echo.Body.Close()
	if echo.Header.Get("X-Request-ID") != "upstream-trace-42" {
		t.Fatalf("X-Request-ID = %q, want upstream-trace-42 echoed", echo.Header.Get("X-Request-ID"))
	}
}
