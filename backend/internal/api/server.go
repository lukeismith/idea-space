package api

import (
	"context"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/lukeismith/idea-space/backend/internal/auth"
	"github.com/lukeismith/idea-space/backend/internal/push"
	"github.com/lukeismith/idea-space/backend/internal/store"
)

const bundleID = "com.lukesmith.ideaspace"

type AppleVerifier interface {
	Verify(ctx context.Context, identityToken string) (sub string, err error)
}

type Options struct {
	Store    *store.Store
	Sessions *auth.SessionSigner
	Apple    AppleVerifier
	Pusher   push.Pusher
	Domain   string
	TeamID   string
	Logger   *slog.Logger
	Now      func() time.Time
}

type Server struct {
	store    *store.Store
	sessions *auth.SessionSigner
	apple    AppleVerifier
	pusher   push.Pusher
	domain   string
	teamID   string
	logger   *slog.Logger
	now      func() time.Time
}

func New(o Options) *Server {
	s := &Server{
		store:    o.Store,
		sessions: o.Sessions,
		apple:    o.Apple,
		pusher:   o.Pusher,
		domain:   o.Domain,
		teamID:   o.TeamID,
		logger:   o.Logger,
		now:      o.Now,
	}
	if s.logger == nil {
		s.logger = slog.New(slog.DiscardHandler)
	}
	if s.now == nil {
		s.now = time.Now
	}
	return s
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", s.handleHealthz)
	mux.HandleFunc("GET /.well-known/apple-app-site-association", s.handleAASA)
	mux.HandleFunc("GET /invite/{code}", s.handleInvitePage)
	mux.HandleFunc("POST /v1/auth/apple", s.handleAuthApple)
	mux.HandleFunc("POST /v1/devices", s.authed(s.handleRegisterDevice))
	mux.HandleFunc("POST /v1/shares", s.authed(s.handleCreateShare))
	mux.HandleFunc("GET /v1/shares", s.authed(s.handleListShares))
	mux.HandleFunc("POST /v1/shares/accept", s.authed(s.handleAcceptInvite))
	mux.HandleFunc("GET /v1/shares/{id}", s.authed(s.handleGetShare))
	mux.HandleFunc("DELETE /v1/shares/{id}", s.authed(s.handleDeleteShare))
	mux.HandleFunc("PUT /v1/shares/{id}/snapshot", s.authed(s.handlePutSnapshot))
	mux.HandleFunc("POST /v1/shares/{id}/reactions", s.authed(s.handlePostReaction))
	return s.recovered(mux)
}

func (s *Server) authed(h func(http.ResponseWriter, *http.Request, string)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		const prefix = "Bearer "
		header := r.Header.Get("Authorization")
		if !strings.HasPrefix(header, prefix) {
			writeError(w, http.StatusUnauthorized, codeUnauthorized, "missing bearer token")
			return
		}
		userID, err := s.sessions.Verify(strings.TrimSpace(header[len(prefix):]))
		if err != nil {
			writeError(w, http.StatusUnauthorized, codeUnauthorized, "invalid session token")
			return
		}
		h(w, r, userID)
	}
}

func (s *Server) recovered(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		defer func() {
			if rec := recover(); rec != nil {
				if rec == http.ErrAbortHandler {
					panic(rec)
				}
				s.logger.Error("handler panic", "path", r.URL.Path, "panic", rec)
				writeError(w, http.StatusInternalServerError, "internal", "internal error")
			}
		}()
		next.ServeHTTP(w, r)
	})
}
