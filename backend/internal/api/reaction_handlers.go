package api

import (
	"fmt"
	"net/http"
	"time"
	"unicode/utf8"

	"github.com/lukeismith/idea-space/backend/internal/push"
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
	devices, err := s.store.DevicesForUser(sh.OwnerID)
	if err != nil {
		s.logger.Error("load owner devices", "share", sh.ID, "err", err)
	} else if len(devices) > 0 {
		n := push.Notification{
			Category: "BUDDY_REACTION",
			Alert:    fmt.Sprintf("Your buddy sent congratulations on %q", sh.Title),
			Custom: map[string]string{
				"shareID": sh.ID,
				"kind":    "congrats",
			},
		}
		if err := s.pusher.Push(r.Context(), toPushDevices(devices), n); err != nil {
			s.logger.Error("reaction push", "share", sh.ID, "err", err)
		}
	}
	w.WriteHeader(http.StatusCreated)
}
