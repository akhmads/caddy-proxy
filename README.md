# Caddy reverse proxy: subdomain -> app Docker (HTTPS otomatis + rate limit)

```
Internet ──HTTPS──► Caddy depan (container, port 80/443 server, sertifikat otomatis)
                     ├── web.nama.domain ──► 127.0.0.1:8080 ──HTTP──► app web
                     ├── acc.nama.domain ──► 127.0.0.1:8081 ──HTTP──► app acc
                     └── IP VPS / subdomain tak terdaftar ──► koneksi HTTPS ditolak
```

Tugas Caddy depan hanya **proxy dan keamanan**: HTTPS, rate limit per IP, dan blokir file rahasia.
App di belakangnya (termasuk Caddy di dalam app seperti accounting dan pipk) cukup melayani
HTTP biasa di `127.0.0.1`. Batas upload, header CSP, dan batas percobaan login diatur di
app masing-masing. Tidak perlu nginx maupun certbot.

## Struktur file

```
docker-compose.yml              # container Caddy depan (network_mode: host)
Dockerfile                      # Caddy resmi + plugin rate limit
Caddyfile.example               # template daftar domain -> port app (masuk git)
Caddyfile                       # config asli per server, salinan template (di-.gitignore)
NONAKTIFKAN-NGINX.md            # mematikan nginx permanen supaya port 80/443 kosong
*.sh                            # skrip praktis, lihat bagian "Skrip" di bawah
```

Caddy hanya membaca `Caddyfile`. File itu tidak masuk git karena domain dan port
tiap server berbeda. Template-nya tetap aman di `Caddyfile.example`.

Seluruh folder ini dipasang ke container sebagai `/etc/caddy` (read-only), jadi `/etc/caddy/Caddyfile`
di perintah `caddy reload` adalah file `Caddyfile` di folder ini. Sengaja folder, bukan file
Caddyfile saja: hasil edit lewat `sed -i` atau vim tidak terbaca saat reload kalau yang dipasang
hanya satu file.

## Skrip

Jalankan dari folder ini (misal `cd /opt/caddy-proxy`). Skrip yang perlu root memakai `sudo`
sendiri kalau dijalankan bukan sebagai root.

| Skrip | Fungsi |
|---|---|
| `./status.sh` | Ringkasan: siapa yang memakai port 80/443, nginx, certbot, Caddy, mode tes/produksi, Caddyfile valid atau tidak, dan jawaban tiap domain. Hanya membaca. |
| `./valid.sh` | Cek Caddyfile tanpa me-reload. |
| `./reload.sh` | Cek Caddyfile, lalu terapkan tanpa downtime. Kalau tidak valid, config lama tetap dipakai. |
| `./stop-nginx.sh` | Pindah ke Caddy: cek Caddyfile (harus valid dan bukan mode tes), matikan nginx dan timer certbot permanen, lalu Caddy memakai port 80/443. Minta konfirmasi; `-y` untuk melewati. |
| `./start-nginx.sh` | Kembali ke nginx: cek config nginx (`nginx -t`), hentikan Caddy, nyalakan nginx dan timer certbot lagi. Minta konfirmasi; `-y` untuk melewati. |
| `./logs.sh` | Log Caddy. `./logs.sh error` hanya masalah, `./logs.sh sertifikat` proses sertifikat, `./logs.sh 429` IP yang kena rate limit. |
| `./update.sh` | Update Caddy + plugin. Caddyfile dicek dengan versi baru dulu, baru container diganti. |

Alur biasa:
- **Menambah atau mengubah domain**: edit `Caddyfile`, lalu `./reload.sh`.
- **Pindah dari nginx ke Caddy**: `./stop-nginx.sh`, lalu `./logs.sh sertifikat` sampai semua domain
  "certificate obtained successfully", lalu `./status.sh`.
- **Ada masalah setelah pindah**: `./start-nginx.sh` untuk kembali ke nginx.

## Langkah pasang di VPS

### 1. DNS
Di panel domain, buat **A record** (dan AAAA kalau pakai IPv6) ke IP VPS:

| Name | Type | Value      |
|------|------|------------|
| web  | A    | IP_VPS     |
| acc  | A    | IP_VPS     |

Atau satu wildcard: `*  A  IP_VPS`. Cek dengan `dig +short acc.domainku.com`.
Hasilnya harus IP VPS sebelum Caddy dinyalakan: kalau belum, pengambilan sertifikat gagal.

### 2. Kosongkan port 80 dan 443
Caddy depan harus jadi satu-satunya yang memakai port 80/443 di server.
```bash
sudo ss -ltnp '( sport = :80 or sport = :443 )'   # siapa yang sedang pakai
sudo systemctl disable --now nginx                # kalau ada nginx / apache2
```
App Docker yang sebelumnya memakai 80/443 sendiri diubah di langkah 3.
Detail, nginx di Docker, dan cara menyalakannya lagi: [NONAKTIFKAN-NGINX.md](NONAKTIFKAN-NGINX.md).

### 3. Atur `.env` tiap app, lalu jalankan
Untuk app yang punya Caddy di dalamnya (accounting, pipk, dst.):

```env
SITE_ADDRESS=:80                     # Caddy app hanya HTTP
APP_URL=https://acc.domainku.com     # tetap https://, sama persis dengan alamat di browser
HTTP_PORT=8081                       # port yang dituju Caddy depan, beda per app
HTTPS_PORT=8444                      # tidak dipakai, tapi tetap dibuka: jangan 443, beda per app
BIND_ADDRESS=127.0.0.1               # WAJIB, lihat catatan di bawah
TRUSTED_PROXIES=private_ranges       # app membaca IP asli pengguna dari Caddy depan
```

Pembagian port:

| App | Domain              | HTTP_PORT | HTTPS_PORT |
|-----|---------------------|-----------|------------|
| web | web.domainku.com    | 8080      | 8443       |
| acc | acc.domainku.com    | 8081      | 8444       |
| ... | ...                 | 8082      | 8445       |

```bash
docker compose up -d                  # di folder app
curl -I http://127.0.0.1:8081         # harus ada respon
```

Kenapa nilainya begitu:
- **`SITE_ADDRESS=:80`**: kalau masih diisi domain, Caddy app ikut mengalihkan ke HTTPS
  dan browser kena *too many redirects*.
- **`BIND_ADDRESS=127.0.0.1`**: port app hanya bisa dicapai dari server ini. Tanpa ini Docker
  membuka port ke internet (menembus UFW), dan karena `TRUSTED_PROXIES=private_ranges`,
  siapa pun yang mengakses port itu langsung bisa memalsukan IP lewat header `X-Forwarded-For`
  (sudah dites). Lewat Caddy depan, header palsu itu dibuang dan diganti IP asli.

Untuk app Node biasa (tanpa Caddy di dalamnya), bind port ke `127.0.0.1` di `docker-compose.yml` app:
```yaml
    ports:
      - "127.0.0.1:3000:3000"   # JANGAN "3000:3000": port terbuka ke internet
```
Lalu arahkan Caddyfile ke `127.0.0.1:3000`. Kalau pakai Express dan butuh IP asli atau
`req.protocol` = https: `app.set('trust proxy', 1)`.

### 4. Copy folder ini ke VPS dan buat Caddyfile
`git clone` repo ini ke `~/proxy`, atau copy manual:
```bash
ssh user@IP_VPS 'mkdir -p ~/proxy'
scp docker-compose.yml Dockerfile Caddyfile.example user@IP_VPS:~/proxy/
```
Di VPS, salin template, ganti `nama.domain` dengan domain asli, lalu sesuaikan port dengan
`HTTP_PORT` tiap app:
```bash
cd ~/proxy
cp Caddyfile.example Caddyfile
sed -i 's/nama\.domain/domainku.com/g' Caddyfile
nano Caddyfile
```
Opsional: isi `email` di blok paling atas Caddyfile (akun Let's Encrypt).

### 5. Firewall
```bash
sudo ufw allow OpenSSH
sudo ufw allow 80/tcp       # wajib: verifikasi Let's Encrypt + redirect ke HTTPS
sudo ufw allow 443/tcp
sudo ufw allow 443/udp      # opsional: HTTP/3
sudo ufw enable
```
Port app (8080, 8081, ...) **tidak perlu** dibuka. Kalau VPS punya firewall dari provider
(security group), buka juga 80 dan 443 di sana.

### 6. Jalankan Caddy depan
```bash
cd ~/proxy
docker compose up -d --build     # build pertama butuh beberapa menit (unduh builder + plugin)
docker compose logs -f caddy     # tunggu "certificate obtained successfully" per domain
curl -I https://acc.domainku.com
```

## Tes dulu di port 8080 (port 80/443 masih dipakai nginx)

Untuk mencoba Caddy depan tanpa mematikan nginx lama, jalankan Caddy di port 8080. Tes ini hanya
**HTTP**: Let's Encrypt hanya bisa memberi sertifikat lewat port 80/443, jadi HTTPS baru bisa dites
saat produksi. Proxy, rate limit, blokir `.env`, header, dan log tetap bisa dites.

Pastikan tidak ada app yang memakai port 8080. Di tabel langkah 3, app `web` memakai 8080: untuk tes,
pakai port lain (misal 8888) di semua perintah di bawah.

1. Di blok paling atas `Caddyfile`, tambahkan `auto_https off`:
   ```
   {
   	order rate_limit before basic_auth
   	auto_https off
   }
   ```
2. Ubah setiap domain menjadi `http://<domain>:8080`:
   ```
   http://acc.domainku.com:8080 {
   	import keamanan
   	reverse_proxy 127.0.0.1:8081
   }
   ```
   Atau sekaligus untuk semua domain:
   ```bash
   sed -i -E 's#^([a-z0-9.-]+\.[a-z]+) \{#http://\1:8080 {#' Caddyfile
   ```
   **`http://` wajib.** Tanpa itu Caddy melayani HTTPS di port 8080 (walaupun ada `auto_https off`),
   dan browser menampilkan `Client sent an HTTP request to an HTTPS server.`
3. Buka port 8080 sementara, jalankan, lalu tes:
   ```bash
   sudo ufw allow 8080/tcp
   docker compose up -d --build     # atau reload kalau Caddy sudah jalan
   curl -I http://acc.domainku.com:8080           # respon dari app
   curl -I http://acc.domainku.com:8080/.env      # harus 404
   ```

**Chrome tetap pindah ke `https://` walaupun sudah diketik `http://`**: bukan cache. Server lama di
port 443 mengirim header HSTS, jadi Chrome mewajibkan HTTPS untuk domain itu di **semua port**,
termasuk 8080. Hapus di `chrome://net-internals/#hsts`, bagian *Delete domain security policies*
(isi nama domain, klik Delete, ulangi per domain). Catatan itu muncul lagi setiap kali versi
`https://` dari server lama dibuka. `curl` tidak terpengaruh HSTS.

### Dari tes ke produksi
```bash
sed -i -E 's#^http://([a-z0-9.-]+):8080 \{#\1 {#' Caddyfile
nano Caddyfile                                   # hapus baris "auto_https off"
./stop-nginx.sh                                  # cek Caddyfile, matikan nginx + certbot, Caddy pakai 80/443
./logs.sh sertifikat                             # tunggu "certificate obtained successfully" per domain
./status.sh                                      # semua domain harus 200 (dijawab Caddy)
sudo ufw delete allow 8080/tcp
```
`stop-nginx.sh` menolak jalan selama `auto_https off` masih ada: dengan baris itu Caddy tidak
mengambil sertifikat dan HTTPS tidak jalan. Kalau ada masalah, kembali ke nginx dengan `./start-nginx.sh`.

## Menambah app baru (misal `api.domainku.com` -> port 8082)

1. DNS: tambah A record `api` ke IP VPS (lewati kalau sudah pakai wildcard).
2. `.env` app: `HTTP_PORT=8082`, `HTTPS_PORT=8445`, sisanya seperti langkah 3. Lalu `docker compose up -d`.
3. Tambah di `Caddyfile`:
   ```
   api.domainku.com {
   	import keamanan
   	reverse_proxy 127.0.0.1:8082
   }
   ```
4. Cek dan reload, tanpa downtime. Sertifikat domain baru diambil otomatis:
   ```bash
   cd ~/proxy
   ./reload.sh                  # sama dengan: docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile
   ./status.sh                  # domain baru harus 200
   ```

## Yang sudah otomatis (tidak perlu diatur)
- **HTTP -> HTTPS**: redirect 308.
- **Sertifikat**: diambil saat start/reload dan diperpanjang sendiri sebelum habis. Disimpan di
  volume `caddy-data`. Jangan jalankan `docker compose down -v`: volume terhapus dan semua
  sertifikat diminta ulang (bisa kena batas Let's Encrypt).
- **WebSocket**: jalan tanpa setting tambahan.
- **Ukuran upload dan timeout**: Caddy depan tidak membatasi. Batas yang berlaku adalah milik
  app itu sendiri (misal Caddy di app accounting: 12 MB).
- **Host tak dikenal**: akses lewat IP VPS atau subdomain yang tidak ada di Caddyfile diarahkan ke
  HTTPS lalu koneksinya ditolak, jadi tidak nyasar ke salah satu app.
- **IP asli**: `X-Forwarded-For` dari browser dibuang dan diganti IP pengguna.

## Keamanan (blok `(keamanan)` di Caddyfile)
Setiap domain yang memakai `import keamanan` mendapat:
- **Rate limit per IP**: maksimal 600 request per menit per IP, dihitung terpisah per domain.
  Lewat batas, pengguna mendapat `429 Too Many Requests` dengan header `Retry-After`.
  Angkanya sengaja longgar karena pengguna satu kantor biasanya keluar lewat satu IP yang sama.
  Ubah `events` / `window` di Caddyfile lalu reload kalau perlu lebih ketat atau longgar.
- **File rahasia diblokir**: `/.env`, `/.env.*`, `/.git` dan isinya (di path mana pun) langsung
  `404`, tidak diteruskan ke app.
- **Header**: `Server` dihapus. `Strict-Transport-Security` (HSTS, 1 tahun) dipasang kalau
  app belum mengirimnya sendiri.
- **Log akses** (JSON) di `docker compose logs caddy`. Cookie dan header `Authorization`
  otomatis disamarkan. Contoh melihat IP yang kena rate limit:
  ```bash
  docker compose logs caddy | grep '"status":429'
  ```

Domain yang tidak memakai `import keamanan` hanya di-proxy, tanpa pengamanan di atas.

## Update Caddy
Image dibangun dari `Dockerfile`, jadi tidak ikut terupdate lewat `docker compose pull`:
```bash
cd ~/proxy
docker compose build --pull && docker compose up -d
```

## Kalau ada masalah
- Lihat log: `docker compose logs -f caddy` (dari folder `~/proxy`).
- **Container caddy restart terus, log `no such file or directory`**: `Caddyfile`
  belum dibuat. Salin dari `Caddyfile.example` (langkah 4).
- **502 Bad Gateway**: app mati atau port di Caddyfile salah. Cek `docker ps` dan
  `curl -I http://127.0.0.1:<HTTP_PORT>`.
- **Sertifikat gagal**: DNS belum mengarah ke VPS, atau port 80/443 diblokir (UFW / firewall
  provider). Setelah diperbaiki Caddy mencoba ulang sendiri.
- **Too many redirects**: `SITE_ADDRESS` app masih berisi domain. Ubah ke `:80` lalu
  `docker compose up -d` di folder app.
- **`Client sent an HTTP request to an HTTPS server.`**: saat tes di port lain, domain di Caddyfile
  belum diawali `http://` (lihat "Tes dulu di port 8080"). Kalau `http://` sudah ada, `reverse_proxy`
  menuju port app yang HTTPS (misal `HTTPS_PORT`): arahkan ke `HTTP_PORT`.
- **`address already in use` saat `docker compose up`**: port 80/443 masih dipakai proses lain
  (langkah 2), atau `HTTPS_PORT` app masih 443.
- **Semua IP di log app terlihat sebagai 172.x.x.x**: `TRUSTED_PROXIES` app belum `private_ranges`.
- **Pengguna normal kena `429 Too Many Requests`**: batas rate limit terlalu ketat untuk app itu
  (misal banyak pengguna di balik satu IP kantor). Naikkan `events` di blok `(keamanan)`, lalu reload.
- **Error `unrecognized directive: rate_limit`**: container masih memakai image Caddy resmi.
  Jalankan `docker compose up -d --build`.

Folder ini boleh diganti nama atau dipindah: nama project sudah dikunci `name: proxy` di
`docker-compose.yml`, jadi volume sertifikat tetap terpakai.
