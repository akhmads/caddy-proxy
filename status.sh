#!/usr/bin/env bash
# Ringkasan kondisi: siapa yang memakai port 80/443, nginx, certbot, Caddy, validasi Caddyfile,
# dan jawaban tiap domain di Caddyfile. Hanya membaca, tidak mengubah apa pun.
#   ./status.sh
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
status_unit() {
	echo "$(systemctl is-active "$1" 2>/dev/null || true), $(systemctl is-enabled "$1" 2>/dev/null || true)"
}

echo "== Port"
for port in 80 443 8080; do
	pemakai=$(pemakai_port "$port")
	case "$pemakai" in
		"") pemakai="(bebas)" ;;
		"?") pemakai="(dipakai, nama program tidak terlihat: jalankan sebagai root)" ;;
	esac
	printf '  %-5s %s\n' "$port" "$pemakai"
done

echo "== Layanan"
if ada_unit nginx.service; then
	printf '  %-26s %s\n' nginx "$(status_unit nginx)"
fi
for timer in certbot.timer snap.certbot.renew.timer; do
	if ada_unit "$timer"; then
		printf '  %-26s %s\n' "$timer" "$(status_unit "$timer")"
	fi
done
caddy_state=$(docker compose ps -a --format '{{.Status}}' caddy 2>/dev/null || true)
printf '  %-26s %s\n' "container caddy" "${caddy_state:-(belum dibuat)}"

echo "== Caddyfile"
if [ ! -f Caddyfile ]; then
	echo "  belum ada: cp Caddyfile.example Caddyfile"
	exit 1
fi
if grep -Eq '^[[:space:]]*auto_https[[:space:]]+off' Caddyfile; then
	echo "  mode: TES (auto_https off: hanya HTTP, tanpa sertifikat)"
else
	echo "  mode: PRODUKSI (HTTPS otomatis)"
fi
./valid.sh 2>&1 | sed 's/^/  /' || true

echo "== Domain (dites dari server ini ke 127.0.0.1, tanpa lewat DNS)"
# Alamat situs = baris yang tidak menjorok dan diakhiri "{", selain blok global, snippet, dan komentar.
alamat=$(awk '/^[^[:space:]#({@]/ && /\{[[:space:]]*$/ { sub(/[[:space:]]*\{[[:space:]]*$/, ""); gsub(/,/, " "); for (i = 1; i <= NF; i++) print $i }' Caddyfile)
for a in $alamat; do
	case "$a" in *'*'*|:*) continue ;; esac   # wildcard dan ":port" tidak punya satu nama untuk dites
	case "$a" in http://*|https://*) url=$a ;; *) url="https://$a" ;; esac
	hostport=${url#*://}
	host=${hostport%%:*}
	if [[ "$hostport" == *:* ]]; then port=${hostport##*:}; elif [[ "$url" == http://* ]]; then port=80; else port=443; fi

	if header=$(curl -s -o /dev/null -D - -m 8 --resolve "$host:$port:127.0.0.1" "$url/" 2>/dev/null); then
		kode=$(echo "$header" | awk 'NR == 1 { print $2 }')
		server=$(echo "$header" | tr -d '\r' | sed -n 's/^[Ss]erver: //p' | head -n 1)
		# Caddy depan membuang header Server, jadi kosong berarti dijawab Caddy.
		case "$server" in nginx*) oleh=nginx ;; "") oleh=Caddy ;; *) oleh=$server ;; esac
		printf '  %-40s %s (dijawab %s)\n' "$url" "$kode" "$oleh"
	else
		printf '  %-40s GAGAL (curl exit %s: koneksi ditolak, atau sertifikat belum siap)\n' "$url" "$?"
	fi
done
