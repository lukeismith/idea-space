package push

import (
	"context"
	"log/slog"
)

type Device struct {
	Token       string
	Environment string // "sandbox" | "production"
}

type Notification struct {
	Category string
	Alert    string
	Custom   map[string]string
}

type Pusher interface {
	Push(ctx context.Context, devices []Device, n Notification) error
}

// LogPusher is the mode used whenever APNs is not (fully) configured.
type LogPusher struct {
	logger *slog.Logger
}

func NewLogPusher(logger *slog.Logger) *LogPusher {
	return &LogPusher{logger: logger}
}

func (p *LogPusher) Push(_ context.Context, devices []Device, n Notification) error {
	for _, d := range devices {
		p.logger.Info("push (logger mode)",
			"category", n.Category,
			"alert", n.Alert,
			"device", d.Token,
			"environment", d.Environment,
			"payload", n.Custom,
		)
	}
	return nil
}
