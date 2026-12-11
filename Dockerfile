# Caddy resmi + plugin rate limit (github.com/mholt/caddy-ratelimit).
# Caddy resmi tidak punya rate limiter bawaan, jadi binary-nya dibangun ulang dengan xcaddy.
#
# Update Caddy dan plugin ke versi terbaru (dari folder yang berisi docker-compose.yml):
#   docker compose build --pull && docker compose up -d

FROM caddy:2-builder AS builder
RUN xcaddy build --with github.com/mholt/caddy-ratelimit

FROM caddy:2-alpine
COPY --from=builder /usr/bin/caddy /usr/bin/caddy
