package api

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"

	"github.com/lukeismith/idea-space/backend/internal/snapshot"
	"github.com/lukeismith/idea-space/backend/internal/store"
)

func (s *Server) handlePutSnapshot(w http.ResponseWriter, r *http.Request, userID string) {
	sh, ok := s.shareForParticipant(w, r, userID)
	if !ok {
		return
	}
	if sh.OwnerID != userID {
		writeError(w, http.StatusForbidden, codeForbidden, "only the owner can upload snapshots")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, snapshot.MaxBodyBytes)
	data, err := io.ReadAll(r.Body)
	if err != nil {
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			writeError(w, http.StatusBadRequest, codeInvalidInput, "snapshot exceeds 64 KB")
		} else {
			writeError(w, http.StatusBadRequest, codeInvalidInput, "unreadable request body")
		}
		return
	}
	var snap snapshot.Snapshot
	if err := json.Unmarshal(data, &snap); err != nil {
		writeError(w, http.StatusBadRequest, codeInvalidInput, "malformed JSON body")
		return
	}
	if err := snapshot.Validate(snap); err != nil {
		writeError(w, http.StatusBadRequest, codeInvalidInput, err.Error())
		return
	}
	if snap.ProjectID != sh.ProjectID {
		writeError(w, http.StatusBadRequest, codeInvalidInput, "projectID does not match this share")
		return
	}
	var prev *snapshot.Snapshot
	prevBody, _, err := s.store.Snapshot(sh.ID)
	switch {
	case err == nil:
		var p snapshot.Snapshot
		if json.Unmarshal(prevBody, &p) == nil {
			prev = &p
		}
	case !errors.Is(err, store.ErrNotFound):
		s.serverError(w, "load previous snapshot", err)
		return
	}
	canonical, err := json.Marshal(snap)
	if err != nil {
		s.serverError(w, "encode snapshot", err)
		return
	}
	if err := s.store.PutSnapshot(sh.ID, canonical, s.now()); err != nil {
		s.serverError(w, "store snapshot", err)
		return
	}
	s.queueMilestones(sh, snap, snapshot.NewlyCompleted(prev, snap))
	w.WriteHeader(http.StatusNoContent)
}

// queueMilestones enqueues one buddy notification per newly-completed
// milestone. Delivery (device lookup + APNs) happens later in the push worker,
// so this never blocks the owner's snapshot upload on Apple.
func (s *Server) queueMilestones(sh store.Share, snap snapshot.Snapshot, completed []snapshot.Milestone) {
	if len(completed) == 0 || sh.BuddyID == "" {
		return
	}
	title := snap.Title
	if title == "" {
		title = sh.Title
	}
	now := s.now()
	for _, m := range completed {
		alert := fmt.Sprintf("%s: milestone %q completed", title, m.Title)
		if m.Title == "" {
			alert = fmt.Sprintf("%s: checklist completed", title)
		}
		custom := map[string]string{
			"shareID":     sh.ID,
			"kind":        "milestone",
			"milestoneID": m.ID,
		}
		if err := s.store.EnqueuePush(sh.BuddyID, sh.ID, "BUDDY_MILESTONE", alert, custom, now); err != nil {
			s.logger.Error("enqueue milestone push", "share", sh.ID, "err", err)
		}
	}
}
