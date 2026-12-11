#!/usr/bin/env bash
# Lihat log Caddy depan. Ctrl+C untuk keluar dari mode yang mengikuti log.
#   ./logs.sh              semua log, terus mengikuti
#   ./logs.sh error        hanya peringatan dan error: config salah, app mati (502), sertifikat gagal
#   ./logs.sh sertifikat   proses pengambilan sertifikat, tunggu "certificate obtained successfully"
#   ./logs.sh 429          IP yang paling sering kena rate limit, per domain
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

logs() { docker compose logs --no-log-prefix "$@" caddy; }

case "${1:-}" in
	"")
		logs -f --tail 100
		;;
	error)
		# Log akses (satu baris per request) dibuang supaya yang tersisa hanya masalah.
		logs -f --tail 2000 | grep --line-buffered -E '"level":"(warn|error)"' | grep --line-buffered -v '"logger":"http.log.access'
		;;
	sertifikat)
		logs -f --tail 2000 | grep --line-buffered -E '"logger":"tls'
		;;
	429)
		echo "jumlah  IP  domain"
		logs | grep '"status":429' \
			| sed -n 's/.*"client_ip":"\([^"]*\)".*"host":"\([^"]*\)".*/\1  \2/p' \
			| sort | uniq -c | sort -rn | head -n 20
		;;
	*)
		sed -n '2,7s/^# \{0,1\}//p' "$0"
		exit 1
		;;
esac
