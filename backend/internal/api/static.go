package api

import (
	"io"
	"net/http"
)

func (s *Server) handleHealthz(w http.ResponseWriter, r *http.Request) {
	if err := s.store.Ping(); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "database unavailable")
		return
	}
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	io.WriteString(w, "ok")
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
