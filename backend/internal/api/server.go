package api

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/lukeismith/idea-space/backend/internal/auth"
	"github.com/lukeismith/idea-space/backend/internal/ratelimit"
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
	Limiter  *ratelimit.Limiter
	Domain   string
	TeamID   string
	Logger   *slog.Logger
	Now      func() time.Time
}

type Server struct {
	store    *store.Store
	sessions *auth.SessionSigner
	apple    AppleVerifier
	limiter  *ratelimit.Limiter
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
		limiter:  o.Limiter,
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
	if s.limiter == nil {
		// A disabled limiter (perMinute <= 0) always allows; keeps the zero
		// value usable in tests that don't care about throttling.
		s.limiter = ratelimit.New(0, 0)
	}
	return s
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", s.handleHealthz)
	mux.HandleFunc("GET /version", s.handleVersion)
	mux.HandleFunc("GET /.well-known/apple-app-site-association", s.handleAASA)
	mux.HandleFunc("GET /invite/{code}", s.handleInvitePage)
	mux.HandleFunc("POST /v1/auth/apple", s.handleAuthApple)
	mux.HandleFunc("DELETE /v1/me", s.authed(s.handleDeleteMe))
	mux.HandleFunc("POST /v1/devices", s.authed(s.handleRegisterDevice))
	mux.HandleFunc("POST /v1/shares", s.authed(s.handleCreateShare))
	mux.HandleFunc("GET /v1/shares", s.authed(s.handleListShares))
	mux.HandleFunc("POST /v1/shares/accept", s.authed(s.handleAcceptInvite))
	mux.HandleFunc("GET /v1/shares/{id}", s.authed(s.handleGetShare))
	mux.HandleFunc("DELETE /v1/shares/{id}", s.authed(s.handleDeleteShare))
	mux.HandleFunc("PUT /v1/shares/{id}/snapshot", s.authed(s.handlePutSnapshot))
	mux.HandleFunc("POST /v1/shares/{id}/reactions", s.authed(s.handlePostReaction))
	return s.logged(s.recovered(mux))
}

// authed wraps a handler that needs an authenticated user. It verifies the
// bearer session token, confirms the account still exists (so a deleted user's
// token stops working immediately — there is no server-side session table), and
// applies the per-user rate limit before dispatching.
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
		exists, err := s.store.UserExists(userID)
		if err != nil {
			s.serverError(w, "check user", err)
			return
		}
		if !exists {
			writeError(w, http.StatusUnauthorized, codeUnauthorized, "session no longer valid")
			return
		}
		if !s.limiter.Allow(userID) {
			writeError(w, http.StatusTooManyRequests, codeRateLimited, "too many requests")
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

// statusRecorder captures the response status for the access log.
type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (r *statusRecorder) WriteHeader(code int) {
	r.status = code
	r.ResponseWriter.WriteHeader(code)
}

// logged emits one structured access-log line per request, tagged with a
// request ID. An upstream X-Request-ID (e.g. from Caddy) is honored so a single
// ID threads through the whole chain; otherwise one is minted here. The ID is
// echoed in the response header so a client hitting an error can quote it.
func (s *Server) logged(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := s.now()
		reqID := r.Header.Get("X-Request-ID")
		if reqID == "" {
			reqID = newRequestID()
		}
		w.Header().Set("X-Request-ID", reqID)
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)
		s.logger.Info("request",
			"request_id", reqID,
			"method", r.Method,
			"path", r.URL.Path,
			"status", rec.status,
			"duration_ms", time.Since(start).Milliseconds(),
		)
	})
}

// newRequestID returns a short random hex token for request correlation. On the
// vanishingly unlikely rand failure it returns a fixed sentinel rather than
// panicking — a log tag is not worth taking a request down for.
func newRequestID() string {
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "reqid-unavailable"
	}
	return hex.EncodeToString(b[:])
}
