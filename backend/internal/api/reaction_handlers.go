package api

import (
	"fmt"
	"net/http"
	"time"
	"unicode/utf8"
)

const (
	reactionDailyLimit = 20
	reactionWindow     = 24 * time.Hour
)

func (s *Server) handlePostReaction(w http.ResponseWriter, r *http.Request, userID string) {
	sh, ok := s.shareForParticipant(w, r, userID)
	if !ok {
		return
	}
	if sh.BuddyID != userID {
		writeError(w, http.StatusForbidden, codeForbidden, "only the buddy can send reactions")
		return
	}
	var body struct {
		Kind        string  `json:"kind"`
		MilestoneID *string `json:"milestoneID"`
	}
	if err := decodeJSON(w, r, &body); err != nil {
		writeError(w, http.StatusBadRequest, codeInvalidInput, "malformed JSON body")
		return
	}
	if body.Kind != "congrats" {
		writeError(w, http.StatusBadRequest, codeInvalidInput, `kind must be "congrats"`)
		return
	}
	var milestoneID string
	if body.MilestoneID != nil {
		milestoneID = *body.MilestoneID
	}
	if utf8.RuneCountInString(milestoneID) > 64 {
		writeError(w, http.StatusBadRequest, codeInvalidInput, "milestoneID too long")
		return
	}
	now := s.now()
	count, err := s.store.CountReactionsSince(sh.ID, now.Add(-reactionWindow))
	if err != nil {
		s.serverError(w, "count reactions", err)
		return
	}
	if count >= reactionDailyLimit {
		writeError(w, http.StatusTooManyRequests, codeRateLimited, fmt.Sprintf("at most %d reactions per day per share", reactionDailyLimit))
		return
	}
	if err := s.store.InsertReaction(sh.ID, userID, body.Kind, milestoneID, now); err != nil {
		s.serverError(w, "insert reaction", err)
		return
	}
	// Notify the owner out-of-band via the push worker.
	custom := map[string]string{"shareID": sh.ID, "kind": "congrats"}
	alert := fmt.Sprintf("Your buddy sent congratulations on %q", sh.Title)
	if err := s.store.EnqueuePush(sh.OwnerID, sh.ID, "BUDDY_REACTION", alert, custom, now); err != nil {
		s.logger.Error("enqueue reaction push", "share", sh.ID, "err", err)
	}
	w.WriteHeader(http.StatusCreated)
}
