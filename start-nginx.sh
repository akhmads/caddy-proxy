#!/usr/bin/env bash
# Kembali ke nginx: Caddy dihentikan (termasuk tes di port 8080), lalu nginx dan timer certbot
# dinyalakan lagi, juga setelah reboot. Kebalikannya: ./stop-nginx.sh
#   ./start-nginx.sh       tanya konfirmasi dulu
#   ./start-nginx.sh -y    tanpa konfirmasi
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

root() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi; }
ada_unit() { systemctl list-unit-files "$1" --no-legend 2>/dev/null | grep -q .; }

if ! ada_unit nginx.service; then
	echo "GAGAL: nginx tidak terpasang di server ini." >&2
	exit 1
fi

# Config nginx dicek dulu, supaya Caddy tidak dihentikan kalau nginx ternyata tidak bisa jalan.
if ! root nginx -t; then
	echo "GAGAL: config nginx tidak valid. Caddy tidak dihentikan." >&2
	exit 1
fi

if [ "${1:-}" != "-y" ]; then
	echo "Caddy akan dihentikan, lalu nginx dan timer certbot dinyalakan lagi."
	read -r -p "Lanjut? [y/N] " jawab || jawab=""
	case "$jawab" in y|Y) ;; *) echo "Dibatalkan."; exit 1 ;; esac
fi

# Container tetap ada (bukan down), dan tidak menyala lagi saat reboot (restart: unless-stopped).
# Volume sertifikat tidak disentuh.
docker compose stop caddy

if [ "$(systemctl is-enabled nginx 2>/dev/null || true)" = masked ]; then
	root systemctl unmask nginx
fi
root systemctl enable --now nginx
echo "nginx: aktif dan menyala lagi saat boot."

for timer in certbot.timer snap.certbot.renew.timer; do
	if ada_unit "$timer"; then
		root systemctl enable --now "$timer"
		echo "$timer: aktif."
	fi
done

echo
echo "OK: nginx kembali memakai port 80/443. Untuk pindah ke Caddy lagi: ./stop-nginx.sh"
