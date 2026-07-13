package api

import "net/http"

func (s *Server) handleAuthApple(w http.ResponseWriter, r *http.Request) {
	var body struct {
		IdentityToken string `json:"identityToken"`
	}
	if err := decodeJSON(w, r, &body); err != nil || body.IdentityToken == "" {
		writeError(w, http.StatusBadRequest, codeInvalidInput, "identityToken is required")
		return
	}
	sub, err := s.apple.Verify(r.Context(), body.IdentityToken)
	if err != nil {
		writeError(w, http.StatusUnauthorized, codeUnauthorized, "identity token rejected")
		return
	}
	user, err := s.store.UpsertUserByAppleSub(sub, s.now())
	if err != nil {
		s.serverError(w, "upsert user", err)
		return
	}
	token, err := s.sessions.Mint(user.ID)
	if err != nil {
		s.serverError(w, "mint session", err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{
		"sessionToken": token,
		"userID":       user.ID,
	})
}

func isHex(s string) bool {
	for _, c := range s {
		switch {
		case c >= '0' && c <= '9', c >= 'a' && c <= 'f', c >= 'A' && c <= 'F':
		default:
			return false
		}
	}
	return true
}

func (s *Server) handleRegisterDevice(w http.ResponseWriter, r *http.Request, userID string) {
	var body struct {
		APNSToken   string `json:"apnsToken"`
		Environment string `json:"environment"`
	}
	if err := decodeJSON(w, r, &body); err != nil {
		writeError(w, http.StatusBadRequest, codeInvalidInput, "malformed JSON body")
		return
	}
	if body.APNSToken == "" || len(body.APNSToken) > 200 || !isHex(body.APNSToken) {
		writeError(w, http.StatusBadRequest, codeInvalidInput, "apnsToken must be a hex string")
		return
	}
	if body.Environment != "sandbox" && body.Environment != "production" {
		writeError(w, http.StatusBadRequest, codeInvalidInput, `environment must be "sandbox" or "production"`)
		return
	}
	if err := s.store.UpsertDevice(userID, body.APNSToken, body.Environment, s.now()); err != nil {
		s.serverError(w, "upsert device", err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
