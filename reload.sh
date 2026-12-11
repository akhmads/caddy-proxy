#!/usr/bin/env bash
# Terapkan perubahan Caddyfile tanpa downtime. Dicek dulu dengan valid.sh: kalau tidak valid,
# tidak di-reload dan Caddy tetap memakai config lama. Sertifikat domain baru diambil otomatis.
#   ./reload.sh
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

if [ -z "$(docker compose ps -q --status running caddy)" ]; then
	echo "GAGAL: container caddy tidak jalan, tidak ada yang bisa di-reload." >&2
	echo "Kalau port 80/443 masih dipakai nginx: ./stop-nginx.sh. Kalau tidak: docker compose up -d" >&2
	exit 1
fi

./valid.sh

if out=$(docker compose exec -T caddy caddy reload --config /etc/caddy/Caddyfile 2>&1 </dev/null); then
	echo "OK: config baru sudah dipakai."
	echo "Domain baru? Pantau sertifikatnya dengan ./logs.sh sertifikat, lalu cek dengan ./status.sh"
else
	echo "GAGAL reload. Caddy tetap memakai config lama:" >&2
	echo "$out" | sed -n 's/.*"level":"error".*"msg":"\(\([^"\\]\|\\.\)*\)".*/  \1/p; s/^Error: /  /p' | sed 's/\\"/"/g; s/\\n$//' >&2
	if grep -q 'address already in use' <<<"$out"; then
		echo "Port dipakai program lain. Cek dengan ./status.sh. Kalau nginx: ./stop-nginx.sh" >&2
	fi
	exit 1
fi
