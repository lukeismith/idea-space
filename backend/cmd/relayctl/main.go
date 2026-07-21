// Command relayctl is a post-deploy smoke checker for the idea-space relay.
//
// It drives a running relay over plain HTTP and asserts the operational
// invariants a deploy must satisfy before the buddy client is pointed at it:
// the health probe answers, the build is reported, the Apple App Site
// Association file is served as JSON with the right applinks shape, and
// unauthenticated calls to the client API are rejected with the contract's
// 401 envelope. It reads nothing but its flags and needs no credentials, so it
// is safe to run against a live host from the deploy runbook.
//
// Usage:
//
//	relayctl -api https://api.example.com [-apex https://example.com] [-timeout 10s]
//
// Exit status: 0 if every check passed (warnings are tolerated), 1 if any
// check failed, 2 on a usage error.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"
)

const bundleID = "com.lukesmith.ideaspace"

type level int

const (
	levelPass level = iota
	levelWarn
	levelFail
)

func (l level) tag() string {
	switch l {
	case levelPass:
		return "PASS"
	case levelWarn:
		return "WARN"
	default:
		return "FAIL"
	}
}

type result struct {
	name   string
	level  level
	detail string
}

func main() {
	api := flag.String("api", "", "base URL of the relay API host, e.g. https://api.example.com (required)")
	apex := flag.String("apex", "", "base URL of the apex domain serving the AASA file (default: same as -api)")
	timeout := flag.Duration("timeout", 10*time.Second, "per-request timeout")
	flag.Parse()

	if *api == "" {
		fmt.Fprintln(os.Stderr, "relayctl: -api is required (e.g. -api https://api.example.com)")
		flag.Usage()
		os.Exit(2)
	}
	apiBase := strings.TrimRight(*api, "/")
	apexBase := strings.TrimRight(*apex, "/")
	if apexBase == "" {
		apexBase = apiBase
	}

	client := &http.Client{Timeout: *timeout}
	results := runAll(client, apiBase, apexBase)

	fmt.Printf("relay smoke check -> %s\n", apiBase)
	var passed, warned, failed int
	for _, r := range results {
		fmt.Printf("  [%s] %-12s %s\n", r.level.tag(), r.name, r.detail)
		switch r.level {
		case levelPass:
			passed++
		case levelWarn:
			warned++
		case levelFail:
			failed++
		}
	}
	fmt.Printf("%d passed, %d failed, %d warnings\n", passed, failed, warned)
	if failed > 0 {
		os.Exit(1)
	}
}

func runAll(client *http.Client, apiBase, apexBase string) []result {
	return []result{
		checkHealth(client, apiBase),
		checkVersion(client, apiBase),
		checkAASA(client, apexBase),
		checkAuthGuard(client, apiBase),
	}
}

// get performs a GET and returns the status, headers, and body (capped), or a
// non-nil error only on a transport failure.
func get(client *http.Client, url string) (int, http.Header, []byte, error) {
	resp, err := client.Get(url)
	if err != nil {
		return 0, nil, nil, err
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	return resp.StatusCode, resp.Header, body, nil
}

func checkHealth(client *http.Client, apiBase string) result {
	const name = "healthz"
	status, _, body, err := get(client, apiBase+"/healthz")
	if err != nil {
		return result{name, levelFail, "unreachable: " + err.Error()}
	}
	if status != http.StatusOK {
		return result{name, levelFail, fmt.Sprintf("status %d, want 200", status)}
	}
	if strings.TrimSpace(string(body)) != "ok" {
		return result{name, levelFail, fmt.Sprintf("body %q, want ok", string(body))}
	}
	return result{name, levelPass, "200 ok"}
}

func checkVersion(client *http.Client, apiBase string) result {
	const name = "version"
	status, _, body, err := get(client, apiBase+"/version")
	if err != nil {
		return result{name, levelFail, "unreachable: " + err.Error()}
	}
	if status == http.StatusNotFound {
		return result{name, levelWarn, "no /version endpoint (pre-ops-hardening binary?)"}
	}
	if status != http.StatusOK {
		return result{name, levelFail, fmt.Sprintf("status %d, want 200", status)}
	}
	var info map[string]string
	if err := json.Unmarshal(body, &info); err != nil {
		return result{name, levelFail, "response is not JSON: " + err.Error()}
	}
	rev := info["revision"]
	if rev == "" {
		rev = "unknown"
	}
	detail := "revision " + rev
	if t := info["time"]; t != "" {
		detail += " (" + t + ")"
	}
	if info["modified"] == "true" {
		detail += " [dirty build]"
	}
	return result{name, levelPass, detail}
}

// aasaDoc is the subset of the Apple App Site Association file relayctl checks.
type aasaDoc struct {
	Applinks struct {
		Details []struct {
			AppIDs     []string         `json:"appIDs"`
			Components []map[string]any `json:"components"`
		} `json:"details"`
	} `json:"applinks"`
}

func checkAASA(client *http.Client, apexBase string) result {
	const name = "aasa"
	status, header, body, err := get(client, apexBase+"/.well-known/apple-app-site-association")
	if err != nil {
		return result{name, levelFail, "unreachable: " + err.Error()}
	}
	if status != http.StatusOK {
		return result{name, levelFail, fmt.Sprintf("status %d, want 200", status)}
	}
	// Universal links require application/json and no redirect.
	if ct := header.Get("Content-Type"); !strings.HasPrefix(ct, "application/json") {
		return result{name, levelFail, fmt.Sprintf("Content-Type %q, want application/json", ct)}
	}
	var doc aasaDoc
	if err := json.Unmarshal(body, &doc); err != nil {
		return result{name, levelFail, "response is not JSON: " + err.Error()}
	}
	var appIDs []string
	inviteComponent := false
	for _, d := range doc.Applinks.Details {
		appIDs = append(appIDs, d.AppIDs...)
		for _, comp := range d.Components {
			if path, _ := comp["/"].(string); path == "/invite/*" {
				inviteComponent = true
			}
		}
	}
	if !inviteComponent {
		return result{name, levelFail, "applinks has no /invite/* component"}
	}
	if len(appIDs) == 0 {
		return result{name, levelFail, "applinks has no appIDs"}
	}
	// The relay serves the literal "TEAMID" placeholder until APNS_TEAM_ID is
	// set; universal links will not validate against Apple with it.
	for _, id := range appIDs {
		if id == "TEAMID."+bundleID {
			return result{name, levelWarn, "appID is the placeholder " + id + " — set APNS_TEAM_ID so universal links validate"}
		}
		if !strings.HasSuffix(id, "."+bundleID) {
			return result{name, levelWarn, fmt.Sprintf("appID %q does not end in .%s", id, bundleID)}
		}
	}
	return result{name, levelPass, fmt.Sprintf("application/json, /invite/* present, appID %s", strings.Join(appIDs, ","))}
}

func checkAuthGuard(client *http.Client, apiBase string) result {
	const name = "auth guard"
	status, header, body, err := get(client, apiBase+"/v1/shares")
	if err != nil {
		return result{name, levelFail, "unreachable: " + err.Error()}
	}
	if status != http.StatusUnauthorized {
		return result{name, levelFail, fmt.Sprintf("GET /v1/shares (no token) -> %d, want 401", status)}
	}
	if ct := header.Get("Content-Type"); !strings.HasPrefix(ct, "application/json") {
		return result{name, levelFail, fmt.Sprintf("401 Content-Type %q, want application/json", ct)}
	}
	var env struct {
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	if err := json.Unmarshal(body, &env); err != nil {
		return result{name, levelFail, "401 body is not the error envelope: " + err.Error()}
	}
	if env.Error.Code != "unauthorized" {
		return result{name, levelFail, fmt.Sprintf("401 error.code = %q, want unauthorized", env.Error.Code)}
	}
	return result{name, levelPass, "GET /v1/shares -> 401 unauthorized"}
}
