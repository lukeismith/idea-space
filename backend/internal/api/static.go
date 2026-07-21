package api

import (
	"io"
	"net/http"
	"runtime/debug"
	"sync"
)

func (s *Server) handleHealthz(w http.ResponseWriter, r *http.Request) {
	if err := s.store.Ping(); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "database unavailable")
		return
	}
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	io.WriteString(w, "ok")
}

// buildInfo is read once from the embedded module metadata. When the binary is
// built from a git checkout (as deploy.sh does) Go records the VCS revision,
// commit time, and a dirty flag automatically — no ldflags plumbing needed.
var buildInfo = sync.OnceValue(func() map[string]string {
	info := map[string]string{"go": "unknown", "revision": "unknown"}
	bi, ok := debug.ReadBuildInfo()
	if !ok {
		return info
	}
	info["go"] = bi.GoVersion
	for _, s := range bi.Settings {
		switch s.Key {
		case "vcs.revision":
			info["revision"] = s.Value
		case "vcs.time":
			info["time"] = s.Value
		case "vcs.modified":
			info["modified"] = s.Value
		}
	}
	return info
})

// handleVersion reports what is actually running, so a post-deploy check can
// confirm the new binary landed. It is intentionally outside /v1/ — the frozen
// client contract governs that surface; this is an operator convenience.
func (s *Server) handleVersion(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, buildInfo())
}

func (s *Server) handleAASA(w http.ResponseWriter, r *http.Request) {
	teamID := s.teamID
	if teamID == "" {
		teamID = "TEAMID"
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"applinks": map[string]any{
			"apps": []string{},
			"details": []map[string]any{{
				"appIDs":     []string{teamID + "." + bundleID},
				"components": []map[string]any{{"/": "/invite/*"}},
			}},
		},
	})
}

// Fallback for invite links opened without the app installed. Static on
// purpose: nothing from the URL is echoed back.
func (s *Server) handleInvitePage(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	io.WriteString(w, `<!doctype html><html lang="en"><head><meta charset="utf-8">`+
		`<meta name="viewport" content="width=device-width, initial-scale=1">`+
		`<title>idea-space invite</title></head><body style="font-family:-apple-system,sans-serif;margin:3rem auto;max-width:26rem;padding:0 1rem">`+
		`<h1>You&rsquo;re invited</h1>`+
		`<p>A friend wants you as their project buddy. Open this link on an iPhone with idea-space installed to accept.</p>`+
		`</body></html>`)
}
