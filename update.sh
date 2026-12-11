#!/usr/bin/env bash
# Update Caddy dan plugin rate limit ke versi terbaru (image dibangun ulang dari Dockerfile).
# Caddyfile dicek dulu dengan image baru. Container baru diganti kalau valid; situs putus 1-2 detik.
#   ./update.sh
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

docker compose build --pull

echo "Cek Caddyfile dengan image baru..."
if ! out=$(docker compose run --rm --no-deps -T caddy caddy validate --config /etc/caddy/Caddyfile 2>&1 </dev/null); then
	echo "GAGAL: Caddyfile tidak valid untuk versi baru. Container lama tetap jalan." >&2
	echo "$out" | tail -n 3 >&2
	exit 1
fi

if [ -n "$(docker compose ps -q --status running caddy)" ]; then
	docker compose up -d caddy
	echo "OK: $(docker compose exec -T caddy caddy version </dev/null)"
else
	# Kalau Caddy sedang dihentikan (nginx yang aktif), jangan dinyalakan: port 80/443 bisa bentrok.
	echo "OK: image baru siap. Container caddy sedang tidak jalan, jadi tidak dinyalakan."
fi
