package api

import (
	"encoding/json"
	"net/http"
)

const (
	codeUnauthorized  = "unauthorized"
	codeNotFound      = "not_found"
	codeForbidden     = "forbidden"
	codeInvalidInput  = "invalid_input"
	codeInviteExpired = "invite_expired"
	codeInviteUsed    = "invite_used"
	codeShareLimit    = "share_limit"
	codeRateLimited   = "rate_limited"
)

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, map[string]any{
		"error": map[string]string{"code": code, "message": message},
	})
}

func (s *Server) serverError(w http.ResponseWriter, context string, err error) {
	s.logger.Error(context, "err", err)
	writeError(w, http.StatusInternalServerError, "internal", "internal error")
}

func decodeJSON(w http.ResponseWriter, r *http.Request, dst any) error {
	r.Body = http.MaxBytesReader(w, r.Body, 1<<20)
	return json.NewDecoder(r.Body).Decode(dst)
}
