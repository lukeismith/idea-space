package api

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/lukeismith/idea-space/backend/internal/store"
)

const (
	maxActiveShares  = 10
	maxTitleChars    = 200
	inviteTTL        = 7 * 24 * time.Hour
	inviteCodeLength = 8
)

// The contract alphabet (docs/backend-api.md): A–Z without the lookalikes
// I/L/O, digits 2–9 (no 0/1). 31 characters, so bytes ≥ 248 (= 8 × 31) are
// rejected to keep the modulo draw unbiased.
const inviteAlphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"

func newInviteCode() string {
	b := make([]byte, inviteCodeLength)
	var buf [1]byte
	for i := 0; i < len(b); {
		rand.Read(buf[:])
		if buf[0] >= 248 {
			continue
		}
		b[i] = inviteAlphabet[int(buf[0])%len(inviteAlphabet)]
		i++
	}
	return string(b)
}

type shareView struct {
	ShareID     string `json:"shareID"`
	ProjectID   string `json:"projectID"`
	Title       string `json:"title"`
	Role        string `json:"role"`
	CreatedAt   string `json:"createdAt"`
	BuddyJoined bool   `json:"buddyJoined"`
}

func viewShare(sh store.Share, userID string) shareView {
	role := "buddy"
	if sh.OwnerID == userID {
		role = "owner"
	}
	return shareView{
		ShareID:     sh.ID,
		ProjectID:   sh.ProjectID,
		Title:       sh.Title,
		Role:        role,
		CreatedAt:   sh.CreatedAt.UTC().Format(time.RFC3339),
		BuddyJoined: sh.BuddyID != "",
	}
}

func (s *Server) handleCreateShare(w http.ResponseWriter, r *http.Request, userID string) {
	var body struct {
		ProjectID string `json:"projectID"`
		Title     string `json:"title"`
	}
	if err := decodeJSON(w, r, &body); err != nil {
		writeError(w, http.StatusBadRequest, codeInvalidInput, "malformed JSON body")
		return
	}
	if body.ProjectID == "" {
		writeError(w, http.StatusBadRequest, codeInvalidInput, "projectID is required")
		return
	}
	if utf8.RuneCountInString(body.Title) > maxTitleChars {
		writeError(w, http.StatusBadRequest, codeInvalidInput, fmt.Sprintf("title exceeds %d characters", maxTitleChars))
		return
	}
	now := s.now()
	count, err := s.store.CountActiveShares(userID, now)
	if err != nil {
		s.serverError(w, "count shares", err)
		return
	}
	if count >= maxActiveShares {
		writeError(w, http.StatusConflict, codeShareLimit, fmt.Sprintf("at most %d active shares", maxActiveShares))
		return
	}
	var sh store.Share
	var code string
	for attempt := 0; ; attempt++ {
		code = newInviteCode()
		sh, err = s.store.CreateShare(userID, body.ProjectID, body.Title, code, now, now.Add(inviteTTL))
		if errors.Is(err, store.ErrCodeTaken) && attempt < 5 {
			continue
		}
		break
	}
	if err != nil {
		s.serverError(w, "create share", err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]string{
		"shareID":    sh.ID,
		"inviteCode": code,
		"inviteURL":  fmt.Sprintf("https://%s/invite/%s", s.domain, code),
	})
}

func (s *Server) handleListShares(w http.ResponseWriter, r *http.Request, userID string) {
	owned, joined, err := s.store.SharesForUser(userID)
	if err != nil {
		s.serverError(w, "list shares", err)
		return
	}
	ownedViews := make([]shareView, 0, len(owned))
	for _, sh := range owned {
		ownedViews = append(ownedViews, viewShare(sh, userID))
	}
	joinedViews := make([]shareView, 0, len(joined))
	for _, sh := range joined {
		joinedViews = append(joinedViews, viewShare(sh, userID))
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"owned":  ownedViews,
		"joined": joinedViews,
	})
}

func (s *Server) handleAcceptInvite(w http.ResponseWriter, r *http.Request, userID string) {
	var body struct {
		InviteCode string `json:"inviteCode"`
	}
	if err := decodeJSON(w, r, &body); err != nil || body.InviteCode == "" {
		writeError(w, http.StatusBadRequest, codeInvalidInput, "inviteCode is required")
		return
	}
	code := strings.ToUpper(strings.TrimSpace(body.InviteCode))
	sh, err := s.store.AcceptInvite(code, userID, s.now())
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeError(w, http.StatusNotFound, codeNotFound, "unknown invite code")
		return
	case errors.Is(err, store.ErrInviteExpired):
		writeError(w, http.StatusGone, codeInviteExpired, "invite has expired")
		return
	case errors.Is(err, store.ErrInviteUsed):
		writeError(w, http.StatusConflict, codeInviteUsed, "invite has already been used")
		return
	case errors.Is(err, store.ErrSelfAccept):
		writeError(w, http.StatusBadRequest, codeInvalidInput, "cannot accept your own invite")
		return
	case err != nil:
		s.serverError(w, "accept invite", err)
		return
	}
	writeJSON(w, http.StatusOK, viewShare(sh, userID))
}

// shareForParticipant loads the share and hides its existence (404) from
// anyone who is neither owner nor buddy.
func (s *Server) shareForParticipant(w http.ResponseWriter, r *http.Request, userID string) (store.Share, bool) {
	sh, err := s.store.ShareByID(r.PathValue("id"))
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusNotFound, codeNotFound, "share not found")
		return store.Share{}, false
	}
	if err != nil {
		s.serverError(w, "load share", err)
		return store.Share{}, false
	}
	if sh.OwnerID != userID && sh.BuddyID != userID {
		writeError(w, http.StatusNotFound, codeNotFound, "share not found")
		return store.Share{}, false
	}
	return sh, true
}

func (s *Server) handleGetShare(w http.ResponseWriter, r *http.Request, userID string) {
	sh, ok := s.shareForParticipant(w, r, userID)
	if !ok {
		return
	}
	var snap json.RawMessage
	body, _, err := s.store.Snapshot(sh.ID)
	switch {
	case err == nil:
		snap = body
	case !errors.Is(err, store.ErrNotFound):
		s.serverError(w, "load snapshot", err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"share":    viewShare(sh, userID),
		"snapshot": snap,
	})
}

func (s *Server) handleDeleteShare(w http.ResponseWriter, r *http.Request, userID string) {
	sh, ok := s.shareForParticipant(w, r, userID)
	if !ok {
		return
	}
	if err := s.store.DeleteShare(sh.ID); err != nil {
		s.serverError(w, "delete share", err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
