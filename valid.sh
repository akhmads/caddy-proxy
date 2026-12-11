#!/usr/bin/env bash
# Cek apakah Caddyfile valid. Hanya membaca: tidak me-reload dan tidak mengubah apa pun.
# Dipakai juga oleh reload.sh dan stop-nginx.sh sebelum config baru dipakai.
#   ./valid.sh
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

if [ ! -f Caddyfile ]; then
	echo "GAGAL: Caddyfile belum ada. Buat dari template: cp Caddyfile.example Caddyfile" >&2
	exit 1
fi

# Ambil isi "msg" dari baris log JSON Caddy dengan level tertentu (error / warn).
pesan() {
	sed -n 's/.*"level":"'"$1"'".*"msg":"\(\([^"\\]\|\\.\)*\)".*/\1/p' | sed 's/\\"/"/g; s/\\t/ /g'
}

# Pakai container yang sedang jalan. Kalau mati, pakai container sementara dari image yang sama.
if [ -n "$(docker compose ps -q --status running caddy)" ]; then
	caddy=(docker compose exec -T caddy caddy)
else
	caddy=(docker compose run --rm --no-deps -T caddy caddy)
fi

if out=$("${caddy[@]}" validate --config /etc/caddy/Caddyfile 2>&1 </dev/null); then
	echo "OK: Caddyfile valid."
	# Peringatan tidak menghalangi config dipakai, tapi tetap ditampilkan.
	echo "$out" | pesan warn | while read -r baris; do
		case "$baris" in
			*"not formatted"*) echo "Catatan: indentasi Caddyfile belum rapi (spasi dan tab campur). Tidak berpengaruh." ;;
			*) echo "Peringatan: $baris" ;;
		esac
	done
else
	echo "GAGAL: Caddyfile tidak valid. Caddy yang sedang jalan tetap memakai config lama." >&2
	err=$(echo "$out" | pesan error)
	# Versi Caddy tertentu menulis error sebagai teks biasa ("Error: ..."), bukan JSON.
	[ -n "$err" ] || err=$(echo "$out" | grep -E '^Error:' || echo "$out" | tail -n 3)
	echo "$err" | sed 's#/etc/caddy/Caddyfile#Caddyfile#g; s/^/  /' >&2
	exit 1
fi
