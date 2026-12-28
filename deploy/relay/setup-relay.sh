#!/usr/bin/env bash
# Zero-disk stateless HTTPS relay for Zhidi (works on GCP $300 VM, Tencent/Alibaba Lighthouse, or any Ubuntu/Debian VPS).
# Usage: sudo bash setup-relay.sh relay.yourdomain.com
set -euo pipefail

DOMAIN="${1:-}"
if [[ -z "$DOMAIN" ]]; then
    echo "Usage: sudo bash setup-relay.sh <your-domain>" >&2
    echo "Example: sudo bash setup-relay.sh zhidi.duckdns.org" >&2
    exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
    curl -fsSL https://get.docker.com | sh
    systemctl enable --now docker
fi

DIR="/opt/zhidi-relay"
mkdir -p "$DIR"
cd "$DIR"

cat > Caddyfile <<EOF
$DOMAIN {
    reverse_proxy piping-server:8080 {
        flush_interval -1
    }
}
EOF

cat > docker-compose.yml <<'EOF'
services:
  piping-server:
    image: nwtgck/piping-server:latest
    container_name: zhidi-piping
    restart: unless-stopped
    networks:
      - relay

  caddy:
    image: caddy:latest
    container_name: zhidi-caddy
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
    depends_on:
      - piping-server
    networks:
      - relay

volumes:
  caddy_data:
  caddy_config:

networks:
  relay:
    driver: bridge
EOF

docker compose up -d
echo ""
echo "Zhidi stateless relay is running!"
echo "Relay URL to enter in Zhidi Settings: https://$DOMAIN"
echo "Disk storage used for transferred files: 0 bytes (RAM stream only)."
