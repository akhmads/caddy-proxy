#!/usr/bin/env bash
# Pindah ke Caddy: nginx dan timer certbot dimatikan permanen (tetap mati setelah reboot),
# lalu Caddy memakai port 80/443. Situs putus sebentar, biasanya kurang dari semenit,
# sampai Caddy selesai mengambil sertifikat. Kebalikannya: ./start-nginx.sh
#   ./stop-nginx.sh        tanya konfirmasi dulu
#   ./stop-nginx.sh -y     tanpa konfirmasi
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

root() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi; }
ada_unit() { systemctl list-unit-files "$1" --no-legend 2>/dev/null | grep -q .; }
# Nama program yang memakai port TCP tertentu, dipisah koma. Kosong kalau port bebas,
# "?" kalau port dipakai tapi nama programnya tidak terlihat (bukan root).
pemakai_port() {
	local baris nama
	baris=$(root ss -ltnpH "( sport = :$1 )" || true)
	[ -n "$baris" ] || return 0
	nama=$(echo "$baris" | grep -oE 'users:\(\("[^"]+"' | cut -d'"' -f2 | sort -u | paste -sd, - || true)
	echo "${nama:-?}"
}

# 1. Caddyfile harus valid dan sudah mode produksi SEBELUM nginx dimatikan,
#    supaya situs tidak mati gara-gara config Caddy salah.
./valid.sh
if grep -Eq '^[[:space:]]*auto_https[[:space:]]+off' Caddyfile; then
	echo "GAGAL: Caddyfile masih mode tes (ada 'auto_https off'). Caddy tidak akan memakai port 80/443," >&2
	echo "jadi semua situs mati kalau nginx dimatikan. Lihat README bagian 'Dari tes ke produksi'." >&2
	exit 1
fi

if [ "${1:-}" != "-y" ]; then
	echo "nginx dan timer certbot akan dimatikan permanen, lalu Caddy memakai port 80/443."
	read -r -p "Lanjut? [y/N] " jawab || jawab=""
	case "$jawab" in y|Y) ;; *) echo "Dibatalkan."; exit 1 ;; esac
fi

# 2. nginx: berhenti sekarang dan tidak menyala lagi saat boot.
if ada_unit nginx.service; then
	if [ "$(systemctl is-enabled nginx 2>/dev/null || true)" = masked ]; then
		root systemctl stop nginx
	else
		root systemctl disable --now nginx
	fi
	echo "nginx: dimatikan dan dinonaktifkan."
fi

# 3. certbot: sertifikat sekarang diurus Caddy.
for timer in certbot.timer snap.certbot.renew.timer; do
	if ada_unit "$timer"; then
		root systemctl disable --now "$timer"
		echo "$timer: dimatikan dan dinonaktifkan."
	fi
done

# 4. Port 80/443 harus bebas dari program lain (misal apache2).
for port in 80 443; do
	lain=$(pemakai_port "$port" | tr ',' '\n' | grep -vx caddy | paste -sd, - || true)
	if [ -n "$lain" ]; then
		echo "GAGAL: port $port masih dipakai $lain. Matikan dulu, lalu jalankan skrip ini lagi." >&2
		exit 1
	fi
done

# 5. Caddy memakai config produksi: reload kalau sedang jalan, kalau tidak dinyalakan ulang.
if [ -n "$(docker compose ps -q --status running caddy)" ]; then
	./reload.sh
else
	docker compose up -d --force-recreate caddy
fi

# 6. Tunggu sampai Caddy benar-benar memakai port 443.
for _ in $(seq 1 20); do
	[[ "$(pemakai_port 443)" == *caddy* ]] && break
	sleep 1
done
if [[ "$(pemakai_port 443)" != *caddy* ]]; then
	echo "GAGAL: Caddy belum memakai port 443. Lihat ./logs.sh error" >&2
	echo "Untuk kembali ke nginx: ./start-nginx.sh" >&2
	exit 1
fi

echo
echo "OK: Caddy sekarang memakai port 80/443."
echo "Sertifikat diambil di latar belakang. Pantau dengan ./logs.sh sertifikat, lalu cek semua domain dengan ./status.sh"
