package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/lukeismith/idea-space/backend/internal/api"
	"github.com/lukeismith/idea-space/backend/internal/auth"
	"github.com/lukeismith/idea-space/backend/internal/config"
	"github.com/lukeismith/idea-space/backend/internal/push"
	"github.com/lukeismith/idea-space/backend/internal/ratelimit"
	"github.com/lukeismith/idea-space/backend/internal/store"
)

const (
	// How often the push worker drains the durable queue.
	pushWorkerInterval = 3 * time.Second
	// How often idle per-user rate-limit buckets are swept.
	limiterCleanupInterval = 10 * time.Minute
	limiterIdleTTL         = 15 * time.Minute
)

func main() {
	logger := slog.New(slog.NewTextHandler(os.Stderr, nil))
	if err := run(logger); err != nil {
		logger.Error("relay exited", "err", err)
		os.Exit(1)
	}
}

func run(logger *slog.Logger) error {
	cfg := config.Load()
	warnings, err := cfg.Validate()
	if err != nil {
		return err
	}
	for _, w := range warnings {
		logger.Warn("config", "issue", w)
	}

	jwksURL := cfg.AppleJWKSURL
	if jwksURL == "" {
		jwksURL = auth.AppleJWKSURL
	}

	st, err := store.Open(cfg.DBPath)
	if err != nil {
		return fmt.Errorf("open store: %w", err)
	}
	defer st.Close()

	var pusher push.Pusher
	if cfg.APNS.Configured() {
		client, err := push.NewAPNSClient(cfg.APNS.KeyP8Path, cfg.APNS.KeyID, cfg.APNS.TeamID, cfg.APNS.Topic, logger)
		if err != nil {
			logger.Error("APNs init failed; falling back to push logging", "err", err)
			pusher = push.NewLogPusher(logger)
		} else {
			logger.Info("APNs configured", "topic", cfg.APNS.Topic)
			pusher = client
		}
	} else {
		logger.Info("APNs not configured; pushes will be logged")
		pusher = push.NewLogPusher(logger)
	}

	limiter := ratelimit.New(cfg.RatePerMin, cfg.RateBurst)

	server := api.New(api.Options{
		Store:    st,
		Sessions: auth.NewSessionSigner([]byte(cfg.JWTSecret), 30*24*time.Hour),
		Apple:    auth.NewAppleVerifier(jwksURL, auth.AppleIssuer, "com.lukesmith.ideaspace"),
		Limiter:  limiter,
		Domain:   cfg.Domain,
		TeamID:   cfg.APNS.TeamID,
		Logger:   logger,
	})

	httpServer := &http.Server{
		Addr:              cfg.Addr,
		Handler:           server.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       2 * time.Minute,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	// Drain the durable push queue out-of-band.
	worker := push.NewWorker(st, pusher, pushWorkerInterval, logger)
	go worker.Run(ctx)

	// Keep the per-user rate-limiter's memory bounded.
	go runLimiterCleanup(ctx, limiter)

	serveErr := make(chan error, 1)
	go func() {
		logger.Info("relay listening", "addr", cfg.Addr, "domain", cfg.Domain)
		if err := httpServer.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			serveErr <- err
		}
	}()

	select {
	case err := <-serveErr:
		return err
	case <-ctx.Done():
	}

	logger.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return httpServer.Shutdown(shutdownCtx)
}

func runLimiterCleanup(ctx context.Context, limiter *ratelimit.Limiter) {
	ticker := time.NewTicker(limiterCleanupInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			limiter.Cleanup(limiterIdleTTL)
		}
	}
}
