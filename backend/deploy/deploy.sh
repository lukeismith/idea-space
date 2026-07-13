#!/usr/bin/env bash
# Build + deploy the idea-space relay to a single arm64 Linux VPS (Hetzner).
#
# Usage: DEPLOY_HOST=root@<vps-ip-or-hostname> ./deploy/deploy.sh
# Arch:  DEPLOY_ARCH=arm64 (default, Hetzner CAX11/Ampere) or amd64 (CX22/Intel).
#
# One-time VPS setup (manual, before the first deploy):
#   1. DNS: A/AAAA records for <domain> AND api.<domain> -> VPS IP.
#   2. useradd --system --home /var/lib/idea-space --shell /usr/sbin/nologin relay
#      mkdir -p /var/lib/idea-space /etc/idea-space && chown relay:relay /var/lib/idea-space
#   3. /etc/idea-space/relay.env (chmod 600), at minimum:
#        RELAY_ADDR=127.0.0.1:8080
#        RELAY_DB_PATH=/var/lib/idea-space/relay.db
#        RELAY_JWT_SECRET=<openssl rand -hex 32>
#        RELAY_DOMAIN=<domain>
#      APNs (add when the p8 is ready; relay logs pushes until then):
#        APNS_KEY_P8_PATH=/etc/idea-space/apns.p8   (chmod 600, owner relay)
#        APNS_KEY_ID=<key id>  APNS_TEAM_ID=<team id>  APNS_TOPIC=com.lukesmith.ideaspace
#   4. /etc/idea-space/litestream.env (chmod 600) with the R2 vars named in
#      deploy/litestream.yml; create the R2 bucket + an API token scoped to it.
#   5. Install Caddy (apt, official repo) and litestream (deb from GitHub).
#      Put RELAY_DOMAIN=<domain> in Caddy's environment (systemd drop-in:
#      systemctl edit caddy -> [Service] Environment=RELAY_DOMAIN=<domain>).
#   6. systemctl enable relay litestream caddy
#   7. Point UptimeRobot at https://api.<domain>/healthz.
#
# Restore drill (know it before you need it):
#   litestream restore -config /etc/idea-space/litestream.yml -o /var/lib/idea-space/relay.db /var/lib/idea-space/relay.db
set -euo pipefail

HOST="${DEPLOY_HOST:?set DEPLOY_HOST, e.g. DEPLOY_HOST=root@203.0.113.7}"
ARCH="${DEPLOY_ARCH:-arm64}"
cd "$(dirname "$0")/.."

GOOS=linux GOARCH="$ARCH" CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o "deploy/relay-linux-$ARCH" ./cmd/relay

rsync -az "deploy/relay-linux-$ARCH" "$HOST:/usr/local/bin/relay.new"
rsync -az deploy/relay.service deploy/litestream.service "$HOST:/etc/systemd/system/"
rsync -az deploy/litestream.yml "$HOST:/etc/idea-space/litestream.yml"
rsync -az deploy/Caddyfile "$HOST:/etc/caddy/Caddyfile"

# Atomic swap, then restart; systemd + Litestream pick everything back up.
ssh "$HOST" 'mv /usr/local/bin/relay.new /usr/local/bin/relay \
  && chmod 755 /usr/local/bin/relay \
  && systemctl daemon-reload \
  && systemctl restart relay litestream \
  && systemctl reload caddy \
  && sleep 1 && curl -fsS http://127.0.0.1:8080/healthz && echo " relay healthy"'
